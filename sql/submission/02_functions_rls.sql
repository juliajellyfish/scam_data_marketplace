-- =====================================================================
-- AIE313 Scam Data Marketplace : 02_functions_rls.sql
-- ฟังก์ชัน, trigger และ Row Level Security (RLS) ของทุกตาราง ตาม role
--   user     = ประชาชน/ผู้เสียหาย : แจ้งรายงานของตัวเอง เล่นเกม อ่านบทความ
--   surveyor = เจ้าหน้าที่ลงพื้นที่ : บันทึกรายงานที่ตัวเองเก็บมา
--   client   = บริษัทลูกค้า : ดูแคตตาล็อก ซื้อ จ่ายเงิน รีวิว ใช้ API key ของตัวเอง
--   admin    = ตรวจรายงาน จัดชุดข้อมูล เขียนบทความ ดูยอดขาย จัดการผู้ใช้ (ทำได้ทุกอย่าง)
--   (role analyst ถูกรวมเข้า admin แล้ว is_staff() ยังนับ analyst ไว้ให้ตรงกับฐานข้อมูลจริง แต่ไม่มีผู้ใช้ role นี้)
--
-- รันหลัง 01_create_tables.sql และ game_scam_update.sql (ต้องมี users.auth_id และตารางเกมของเพื่อนแล้ว)
-- SQL Editor และ service_role key ไม่โดน RLS จึงยังแก้ข้อมูลจาก Dashboard ได้ตามปกติ
-- =====================================================================
BEGIN;

-- ---------------------------------------------------------------------
-- 1) ฟังก์ชันช่วย: คนที่ล็อกอินอยู่คือ users.id ไหน และ role อะไร
--    SECURITY DEFINER เพื่ออ่านตาราง users ได้โดยไม่ติด RLS ของตัวเอง
-- ---------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.app_user_id() RETURNS bigint
LANGUAGE sql STABLE SECURITY DEFINER SET search_path = public AS $$
  SELECT id FROM public.users WHERE auth_id = auth.uid()
$$;

CREATE OR REPLACE FUNCTION public.app_role() RETURNS text
LANGUAGE sql STABLE SECURITY DEFINER SET search_path = public AS $$
  SELECT role FROM public.users WHERE auth_id = auth.uid()
$$;

CREATE OR REPLACE FUNCTION public.is_staff() RETURNS boolean
LANGUAGE sql STABLE SECURITY DEFINER SET search_path = public AS $$
  SELECT coalesce(public.app_role() IN ('analyst', 'admin'), false)
$$;

CREATE OR REPLACE FUNCTION public.is_admin() RETURNS boolean
LANGUAGE sql STABLE SECURITY DEFINER SET search_path = public AS $$
  SELECT coalesce(public.app_role() = 'admin', false)
$$;

-- ลูกค้าคนนี้จ่ายเงินซื้อชุดข้อมูลนี้แล้ว และ license ยังไม่หมดอายุ
CREATE OR REPLACE FUNCTION public.has_paid_dataset(p_dataset_id bigint) RETURNS boolean
LANGUAGE sql STABLE SECURITY DEFINER SET search_path = public AS $$
  SELECT EXISTS (
    SELECT 1 FROM public.marketplace_purchases
    WHERE dataset_id = p_dataset_id
      AND client_user_id = public.app_user_id()
      AND status = 'paid'
      AND (license_expires_at IS NULL OR license_expires_at > now())
  )
$$;

-- เป็นเจ้าของคำสั่งซื้อนี้ไหม
CREATE OR REPLACE FUNCTION public.owns_purchase(p_purchase_id bigint) RETURNS boolean
LANGUAGE sql STABLE SECURITY DEFINER SET search_path = public AS $$
  SELECT EXISTS (SELECT 1 FROM public.marketplace_purchases
                 WHERE purchase_id = p_purchase_id AND client_user_id = public.app_user_id())
$$;

-- เป็นเจ้าของรายงานนี้ไหม
CREATE OR REPLACE FUNCTION public.owns_report(p_report_id bigint) RETURNS boolean
LANGUAGE sql STABLE SECURITY DEFINER SET search_path = public AS $$
  SELECT EXISTS (SELECT 1 FROM public.scam_reports
                 WHERE report_id = p_report_id AND user_id = public.app_user_id())
$$;

-- เป็นเจ้าของผลการเล่นเกมนี้ไหม (ใช้กับตารางเกมของเพื่อน)
CREATE OR REPLACE FUNCTION public.owns_result(p_result_id bigint) RETURNS boolean
LANGUAGE sql STABLE SECURITY DEFINER SET search_path = public AS $$
  SELECT EXISTS (SELECT 1 FROM public.simulation_results
                 WHERE id = p_result_id AND user_id = public.app_user_id())
$$;


-- ---------------------------------------------------------------------
-- 2) สมัครสมาชิก (Supabase Auth) แล้วสร้างแถวใน users ให้อัตโนมัติ
--    role ได้แค่ user หรือ client (ส่งมาใน options.data.role ตอน signUp) role อื่นต้องให้ admin ตั้ง
--    ไม่ผูกกับแถวเดิมที่อีเมลตรงกัน: โปรเจกต์ปิดการยืนยันอีเมล ถ้าผูกด้วยอีเมล ใครก็สมัครสวมแถว admin ได้
--    อีเมลซ้ำกับแถวที่มีอยู่ = ไม่สร้างแถว ไม่ได้สิทธิ์อะไร
-- ---------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.handle_new_auth_user() RETURNS trigger
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public AS $$
DECLARE
  wanted text := coalesce(NEW.raw_user_meta_data ->> 'role', 'user');
BEGIN
  INSERT INTO public.users (email, full_name, phone, role, auth_id)
  VALUES (
    NEW.email,
    coalesce(NEW.raw_user_meta_data ->> 'full_name', split_part(NEW.email, '@', 1)),
    NEW.raw_user_meta_data ->> 'phone',
    CASE WHEN wanted IN ('user', 'client') THEN wanted ELSE 'user' END,
    NEW.id)
  ON CONFLICT (email) DO NOTHING;
  RETURN NEW;
END $$;

DROP TRIGGER IF EXISTS on_auth_user_created ON auth.users;
CREATE TRIGGER on_auth_user_created
  AFTER INSERT ON auth.users
  FOR EACH ROW EXECUTE FUNCTION public.handle_new_auth_user();

-- ตรวจค่าก่อนเพิ่มแถวที่มาจากการสมัคร: ขอเป็นเจ้าหน้าที่ลงพื้นที่ได้ (รอ admin อนุมัติ) แต่ตั้ง role staff เองไม่ได้
-- และเก็บเบอร์โทร / ชื่อบริษัทจากข้อมูลตอนสมัคร
CREATE OR REPLACE FUNCTION public.guard_signup_user()
RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER SET search_path = public AS $$
DECLARE meta jsonb;
BEGIN
  -- แถวที่ไม่ได้มาจากการสมัคร (เช่น admin เพิ่มเองใน SQL Editor หรือผู้ใช้ที่ล็อกอินอยู่) ไม่ยุ่ง
  IF NEW.auth_id IS NULL OR auth.uid() IS NOT NULL THEN RETURN NEW; END IF;
  SELECT raw_user_meta_data INTO meta FROM auth.users
  WHERE id = NEW.auth_id AND created_at > now() - interval '10 minutes';
  IF NOT FOUND THEN RETURN NEW; END IF;

  -- สมัครเองได้แค่ client (ลูกค้า) หรือ user (ผู้เล่นเกม / รออนุมัติเป็นเจ้าหน้าที่ลงพื้นที่)
  IF meta->>'requested_role' = 'surveyor' THEN
    NEW.role := 'user';
    NEW.requested_role := 'surveyor';
  ELSIF NEW.role IN ('admin', 'analyst', 'surveyor') THEN
    NEW.role := 'client';
  END IF;
  NEW.full_name    := coalesce(NEW.full_name, nullif(trim(meta->>'full_name'), ''));
  NEW.phone        := coalesce(NEW.phone, nullif(trim(meta->>'phone'), ''));
  NEW.company_name := coalesce(NEW.company_name, nullif(trim(meta->>'company_name'), ''));
  RETURN NEW;
END $$;

DROP TRIGGER IF EXISTS guard_signup_user ON public.users;
CREATE TRIGGER guard_signup_user BEFORE INSERT ON public.users
  FOR EACH ROW EXECUTE FUNCTION public.guard_signup_user();

-- กันผู้ใช้แก้ role / auth_id / email ของตัวเองผ่านหน้าเว็บ (admin และ SQL Editor แก้ได้)
CREATE OR REPLACE FUNCTION public.protect_user_columns() RETURNS trigger
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public AS $$
BEGIN
  IF auth.uid() IS NOT NULL AND NOT public.is_admin() THEN
    IF NEW.role IS DISTINCT FROM OLD.role
       OR NEW.auth_id IS DISTINCT FROM OLD.auth_id
       OR NEW.email IS DISTINCT FROM OLD.email THEN
      RAISE EXCEPTION 'แก้ role, auth_id หรือ email เองไม่ได้ ต้องให้ admin แก้';
    END IF;
  END IF;
  RETURN NEW;
END $$;

DROP TRIGGER IF EXISTS trg_protect_user_columns ON public.users;
CREATE TRIGGER trg_protect_user_columns
  BEFORE UPDATE ON public.users
  FOR EACH ROW EXECUTE FUNCTION public.protect_user_columns();


-- ---------------------------------------------------------------------
-- 3) trigger ฝั่งรายงานและการขาย
-- ---------------------------------------------------------------------

-- ตรวจรายงานภาคสนาม (field_survey): เบอร์โทร, เลขบัญชีตามธนาคาร, ความเสียหาย, วันที่, หมวด "อื่น ๆ"
-- ใช้ trigger แทน CHECK constraint: ตรวจเฉพาะค่าที่เพิ่ม/แก้ใหม่ และไม่กระทบรายงานจากเว็บเกม (user_shared)
CREATE OR REPLACE FUNCTION public.validate_field_report()
RETURNS trigger LANGUAGE plpgsql SET search_path = public AS $$
DECLARE
  d text;
  ins boolean := TG_OP = 'INSERT';
  cat_name text;
BEGIN
  IF NEW.source_type IS DISTINCT FROM 'field_survey' THEN RETURN NEW; END IF;

  -- เบอร์โทร: ไทย = มือถือ 10 หลัก (06/08/09) หรือเบอร์บ้าน 9 หลัก (02-05, 07) / ต่างประเทศ (+xx) = 8-15 หลัก
  IF NEW.scammer_phone IS NOT NULL AND (ins OR NEW.scammer_phone IS DISTINCT FROM OLD.scammer_phone) THEN
    d := regexp_replace(NEW.scammer_phone, '\D', '', 'g');
    IF NEW.scammer_phone LIKE '+%' THEN
      IF length(d) NOT BETWEEN 8 AND 15 THEN
        RAISE EXCEPTION 'เบอร์โทรต่างประเทศต้องมี 8-15 หลัก รวมรหัสประเทศ (ได้ "%")', NEW.scammer_phone;
      END IF;
    ELSIF d !~ '^0[689][0-9]{8}$' AND d !~ '^0[2-57][0-9]{7}$' THEN
      RAISE EXCEPTION 'เบอร์โทรไทยต้องเป็นมือถือ 10 หลัก หรือเบอร์บ้าน 9 หลัก (ได้ "%")', NEW.scammer_phone;
    END IF;
  END IF;

  -- ธนาคาร + เลขบัญชี: จำนวนหลักต้องตรงกับธนาคาร
  IF NEW.scammer_bank IS NOT NULL AND NEW.scammer_bank NOT IN
     ('KBANK','SCB','BBL','KTB','BAY','TTB','CIMB','UOB','GSB','BAAC','GHB','PROMPTPAY','TRUEMONEY','OTHER') THEN
    RAISE EXCEPTION 'ไม่รู้จักรหัสธนาคาร "%"', NEW.scammer_bank;
  END IF;
  IF NEW.scammer_account_no IS NOT NULL AND (ins OR NEW.scammer_account_no IS DISTINCT FROM OLD.scammer_account_no
                                              OR NEW.scammer_bank IS DISTINCT FROM OLD.scammer_bank) THEN
    d := regexp_replace(NEW.scammer_account_no, '\D', '', 'g');
    IF NEW.scammer_bank IN ('KBANK','SCB','BBL','KTB','BAY','TTB','CIMB','UOB','TRUEMONEY') AND length(d) <> 10 THEN
      RAISE EXCEPTION 'เลขบัญชีของ % ต้องมี 10 หลัก (ได้ % หลัก)', NEW.scammer_bank, length(d);
    ELSIF NEW.scammer_bank IN ('GSB','BAAC','GHB') AND length(d) <> 12 THEN
      RAISE EXCEPTION 'เลขบัญชีของ % ต้องมี 12 หลัก (ได้ % หลัก)', NEW.scammer_bank, length(d);
    ELSIF NEW.scammer_bank = 'PROMPTPAY' AND length(d) NOT IN (10, 13, 15) THEN
      RAISE EXCEPTION 'พร้อมเพย์ต้องเป็น 10, 13 หรือ 15 หลัก (ได้ % หลัก)', length(d);
    ELSIF length(d) NOT BETWEEN 6 AND 15 THEN
      RAISE EXCEPTION 'เลขบัญชีต้องมี 6-15 หลัก (ได้ % หลัก)', length(d);
    END IF;
  END IF;

  IF (ins OR NEW.loss_amount IS DISTINCT FROM OLD.loss_amount)
     AND (NEW.loss_amount < 0 OR NEW.loss_amount > 1000000000) THEN
    RAISE EXCEPTION 'มูลค่าความเสียหายต้องอยู่ระหว่าง 0 ถึง 1,000,000,000 บาท';
  END IF;
  IF (ins OR NEW.incident_date IS DISTINCT FROM OLD.incident_date)
     AND NEW.incident_date > now() + interval '1 day' THEN
    RAISE EXCEPTION 'วันที่เกิดเหตุต้องไม่เป็นวันในอนาคต';
  END IF;

  -- เลือกหมวด "อื่น ๆ" ต้องระบุประเภท
  IF ins OR NEW.category_id IS DISTINCT FROM OLD.category_id OR NEW.category_other IS DISTINCT FROM OLD.category_other THEN
    SELECT name INTO cat_name FROM public.scam_categories WHERE id = NEW.category_id;
    IF replace(coalesce(cat_name, ''), ' ', '') = 'อื่นๆ' AND coalesce(trim(NEW.category_other), '') = '' THEN
      RAISE EXCEPTION 'เลือกหมวด "อื่น ๆ" แล้วต้องระบุประเภทกลโกงด้วย';
    END IF;
  END IF;
  RETURN NEW;
END $$;

DROP TRIGGER IF EXISTS validate_field_report ON public.scam_reports;
CREATE TRIGGER validate_field_report
  BEFORE INSERT OR UPDATE OF scammer_phone, scammer_account_no, scammer_bank, loss_amount, incident_date, category_id, category_other
  ON public.scam_reports FOR EACH ROW EXECUTE FUNCTION public.validate_field_report();

-- จ่ายเงินสำเร็จแล้ว ให้คำสั่งซื้อเป็น paid และได้ license 1 ปี
-- (ลูกค้าแก้สถานะคำสั่งซื้อเองไม่ได้ จึงให้ trigger ทำแทน)
CREATE OR REPLACE FUNCTION public.mark_purchase_paid() RETURNS trigger
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public AS $$
BEGIN
  IF NEW.status = 'success' THEN
    UPDATE public.marketplace_purchases
    SET status = 'paid',
        license_expires_at = coalesce(license_expires_at, NEW.paid_at + interval '1 year')
    WHERE purchase_id = NEW.purchase_id AND status = 'pending';
  END IF;
  RETURN NEW;
END $$;

DROP TRIGGER IF EXISTS trg_mark_purchase_paid ON public.marketplace_payments;
CREATE TRIGGER trg_mark_purchase_paid
  AFTER INSERT ON public.marketplace_payments
  FOR EACH ROW EXECUTE FUNCTION public.mark_purchase_paid();


-- ---------------------------------------------------------------------
-- 4) ฟังก์ชันที่หน้าเว็บ / แชท AI เรียกผ่าน RPC
-- ---------------------------------------------------------------------

-- ลูกค้าดึงข้อมูลชุดที่ซื้อแล้ว (ไม่ส่ง user_id ของผู้แจ้ง) เรียกจากเว็บ: db.rpc('get_dataset_rows', { p_dataset_id: 3 })
CREATE OR REPLACE FUNCTION public.get_dataset_rows(p_dataset_id bigint)
RETURNS TABLE (report_id bigint, category text, incident_date timestamptz, description text,
               loss_amount numeric, scammer_phone text, scammer_account_no text)
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path = public AS $$
BEGIN
  IF NOT (public.has_paid_dataset(p_dataset_id) OR public.is_staff()) THEN
    RAISE EXCEPTION 'ยังไม่ได้ซื้อชุดข้อมูลนี้ หรือ license หมดอายุแล้ว';
  END IF;
  RETURN QUERY
    SELECT r.report_id, c.name::text, r.incident_date, r.description,
           r.loss_amount, r.scammer_phone, r.scammer_account_no
    FROM public.marketplace_dataset_records dr
    JOIN public.scam_reports r ON r.report_id = dr.report_id
    JOIN public.scam_categories c ON c.id = r.category_id
    WHERE dr.dataset_id = p_dataset_id
      AND r.status = 'verified' AND r.consent_to_share;
END $$;

-- เช็กว่าเบอร์/เลขบัญชีนี้เคยถูกแจ้งมาแล้วกี่ครั้ง (คืนเฉพาะตัวเลขสรุป ไม่คืนข้อมูลผู้แจ้ง)
-- เทียบเฉพาะตัวเลข: 081-000-1234 กับ 0810001234 ถือว่าเป็นเบอร์เดียวกัน
CREATE OR REPLACE FUNCTION public.scammer_report_count(p_phone text DEFAULT NULL, p_account text DEFAULT NULL)
RETURNS TABLE (matched_by text, reports bigint, verified bigint, total_loss numeric,
               categories text[], first_seen timestamptz, last_seen timestamptz)
LANGUAGE sql STABLE SECURITY DEFINER SET search_path = public AS $$
  SELECT m.k, count(*), count(*) FILTER (WHERE r.status = 'verified'), coalesce(sum(r.loss_amount), 0),
         array_agg(DISTINCT c.name), min(r.incident_date), max(r.incident_date)
  FROM (VALUES ('phone'), ('account')) AS m(k)
  JOIN public.scam_reports r ON
       (m.k = 'phone'   AND length(regexp_replace(coalesce(p_phone, ''), '\D', '', 'g')) >= 6
                        AND regexp_replace(coalesce(r.scammer_phone, ''), '\D', '', 'g') = regexp_replace(p_phone, '\D', '', 'g'))
    OR (m.k = 'account' AND length(regexp_replace(coalesce(p_account, ''), '\D', '', 'g')) >= 6
                        AND regexp_replace(coalesce(r.scammer_account_no, ''), '\D', '', 'g') = regexp_replace(p_account, '\D', '', 'g'))
  JOIN public.scam_categories c ON c.id = r.category_id
  WHERE auth.uid() IS NOT NULL
  GROUP BY m.k
$$;
REVOKE ALL ON FUNCTION public.scammer_report_count(text, text) FROM public, anon;
GRANT EXECUTE ON FUNCTION public.scammer_report_count(text, text) TO authenticated;


-- ---------------------------------------------------------------------
-- 5) เปิด RLS ทุกตาราง และลบ policy เดิม (ทำให้รันซ้ำได้)
-- ---------------------------------------------------------------------
DO $$
DECLARE t text; p record;
BEGIN
  FOREACH t IN ARRAY ARRAY[
    'users','scam_categories','warning_articles','scam_reports','scam_evidences',
    'marketplace_datasets','marketplace_dataset_records','marketplace_purchases','marketplace_payments',
    'marketplace_dataset_reviews','marketplace_api_keys','marketplace_download_logs','marketplace_chat_logs',
    'scam_scenarios','scenario_source_reports','simulation_results','simulation_chat_logs']
  LOOP
    EXECUTE format('ALTER TABLE public.%I ENABLE ROW LEVEL SECURITY', t);
    FOR p IN SELECT policyname FROM pg_policies WHERE schemaname = 'public' AND tablename = t LOOP
      EXECUTE format('DROP POLICY %I ON public.%I', p.policyname, t);
    END LOOP;
  END LOOP;
END $$;


-- ---------------------------------------------------------------------
-- 6) policy ตารางที่ใช้ร่วมกับเว็บเกม
-- ---------------------------------------------------------------------

-- users: เห็น/แก้แถวตัวเอง, admin เห็นและจัดการได้ทั้งหมด
CREATE POLICY users_select ON public.users FOR SELECT TO authenticated
  USING (auth_id = auth.uid() OR public.is_staff());
CREATE POLICY users_update ON public.users FOR UPDATE TO authenticated
  USING (auth_id = auth.uid() OR public.is_admin())
  WITH CHECK (auth_id = auth.uid() OR public.is_admin());
CREATE POLICY users_insert ON public.users FOR INSERT TO authenticated
  WITH CHECK (public.is_admin());
CREATE POLICY users_delete ON public.users FOR DELETE TO authenticated
  USING (public.is_admin());

-- scam_categories: ทุกคนอ่านได้ (รวมคนที่ยังไม่ล็อกอิน), admin เพิ่ม/แก้/ลบหมวด
CREATE POLICY categories_select ON public.scam_categories FOR SELECT TO anon, authenticated
  USING (true);
CREATE POLICY categories_write ON public.scam_categories FOR ALL TO authenticated
  USING (public.is_staff()) WITH CHECK (public.is_staff());
CREATE POLICY marketplace_categories_read_all ON public.scam_categories FOR SELECT
  USING (true);
CREATE POLICY marketplace_categories_admin_insert ON public.scam_categories
  FOR INSERT TO authenticated WITH CHECK (public.is_admin());
CREATE POLICY marketplace_categories_admin_update ON public.scam_categories
  FOR UPDATE TO authenticated USING (public.is_admin()) WITH CHECK (public.is_admin());
CREATE POLICY marketplace_categories_admin_delete ON public.scam_categories
  FOR DELETE TO authenticated USING (public.is_admin());

-- warning_articles: ทุกคนอ่านได้, admin เขียน/แก้/ลบ
CREATE POLICY articles_select ON public.warning_articles FOR SELECT TO anon, authenticated
  USING (true);
CREATE POLICY articles_insert ON public.warning_articles FOR INSERT TO authenticated
  WITH CHECK (public.is_staff());
CREATE POLICY articles_update ON public.warning_articles FOR UPDATE TO authenticated
  USING (public.is_staff()) WITH CHECK (public.is_staff());
CREATE POLICY articles_delete ON public.warning_articles FOR DELETE TO authenticated
  USING (public.is_admin());


-- ---------------------------------------------------------------------
-- 7) policy ฝั่งรายงานผู้เสียหาย
-- ---------------------------------------------------------------------

-- scam_reports: เจ้าของเห็นของตัวเอง, admin เห็นทั้งหมด
CREATE POLICY reports_select ON public.scam_reports FOR SELECT TO authenticated
  USING (user_id = public.app_user_id() OR public.is_staff());
-- user/surveyor แจ้งได้ในชื่อตัวเอง และต้องเป็นสถานะ pending
CREATE POLICY reports_insert ON public.scam_reports FOR INSERT TO authenticated
  WITH CHECK (
    public.is_staff()
    OR (public.app_role() IN ('user', 'surveyor')
        AND user_id = public.app_user_id() AND status = 'pending'));
-- เจ้าของแก้ได้เฉพาะตอนยัง pending, admin แก้ได้ทั้งหมด (เช่นเปลี่ยนเป็น verified)
CREATE POLICY reports_update ON public.scam_reports FOR UPDATE TO authenticated
  USING (public.is_staff() OR (user_id = public.app_user_id() AND status = 'pending'))
  WITH CHECK (public.is_staff() OR (user_id = public.app_user_id() AND status = 'pending'));
CREATE POLICY reports_delete ON public.scam_reports FOR DELETE TO authenticated
  USING (public.is_admin() OR (user_id = public.app_user_id() AND status = 'pending'));

-- scam_evidences: ตามสิทธิ์ของรายงานที่แนบ
CREATE POLICY evidences_select ON public.scam_evidences FOR SELECT TO authenticated
  USING (public.owns_report(report_id) OR public.is_staff());
CREATE POLICY evidences_insert ON public.scam_evidences FOR INSERT TO authenticated
  WITH CHECK (public.owns_report(report_id) OR public.is_staff());
CREATE POLICY evidences_update ON public.scam_evidences FOR UPDATE TO authenticated
  USING (public.is_staff()) WITH CHECK (public.is_staff());
CREATE POLICY evidences_delete ON public.scam_evidences FOR DELETE TO authenticated
  USING (public.owns_report(report_id) OR public.is_admin());


-- ---------------------------------------------------------------------
-- 8) policy ฝั่ง Marketplace
-- ---------------------------------------------------------------------

-- marketplace_datasets: ชุดที่เผยแพร่แล้วทุกคนเห็น (หน้าแคตตาล็อก), ฉบับร่างเห็นเฉพาะ admin
CREATE POLICY datasets_select ON public.marketplace_datasets FOR SELECT TO anon, authenticated
  USING (is_published OR public.is_staff());
CREATE POLICY datasets_insert ON public.marketplace_datasets FOR INSERT TO authenticated
  WITH CHECK (public.is_staff());
CREATE POLICY datasets_update ON public.marketplace_datasets FOR UPDATE TO authenticated
  USING (public.is_staff()) WITH CHECK (public.is_staff());
CREATE POLICY datasets_delete ON public.marketplace_datasets FOR DELETE TO authenticated
  USING (public.is_admin());
-- ลบได้เฉพาะชุดที่ยังไม่มีคนซื้อ (FK จาก purchases กันไว้) หน้าเว็บลบเคสในชุดก่อนแล้วค่อยลบชุด
CREATE POLICY marketplace_datasets_staff_delete ON public.marketplace_datasets
  FOR DELETE TO authenticated USING (public.app_role() IN ('analyst', 'admin'));

-- marketplace_dataset_records: admin จัดการ, ลูกค้าที่จ่ายแล้วเห็นว่าชุดนั้นมีรายงานไหนบ้าง
CREATE POLICY records_select ON public.marketplace_dataset_records FOR SELECT TO authenticated
  USING (public.is_staff() OR public.has_paid_dataset(dataset_id));
CREATE POLICY records_write ON public.marketplace_dataset_records FOR ALL TO authenticated
  USING (public.is_staff()) WITH CHECK (public.is_staff());

-- marketplace_purchases: ลูกค้าเห็น/สั่งซื้อของตัวเอง (เริ่มที่ pending), ยกเลิกได้ตอนยัง pending
CREATE POLICY purchases_select ON public.marketplace_purchases FOR SELECT TO authenticated
  USING (client_user_id = public.app_user_id() OR public.is_staff());
CREATE POLICY purchases_insert ON public.marketplace_purchases FOR INSERT TO authenticated
  WITH CHECK (
    public.is_admin()
    OR (public.app_role() = 'client' AND client_user_id = public.app_user_id() AND status = 'pending'));
CREATE POLICY purchases_update ON public.marketplace_purchases FOR UPDATE TO authenticated
  USING (public.is_admin() OR (client_user_id = public.app_user_id() AND status = 'pending'))
  WITH CHECK (public.is_admin() OR (client_user_id = public.app_user_id() AND status IN ('pending', 'cancelled')));
CREATE POLICY purchases_delete ON public.marketplace_purchases FOR DELETE TO authenticated
  USING (public.is_admin());

-- marketplace_payments: ลูกค้าเห็น/จ่ายคำสั่งซื้อของตัวเอง, แก้/ลบได้เฉพาะ admin
CREATE POLICY payments_select ON public.marketplace_payments FOR SELECT TO authenticated
  USING (public.owns_purchase(purchase_id) OR public.is_staff());
CREATE POLICY payments_insert ON public.marketplace_payments FOR INSERT TO authenticated
  WITH CHECK (public.owns_purchase(purchase_id) OR public.is_admin());
CREATE POLICY payments_update ON public.marketplace_payments FOR UPDATE TO authenticated
  USING (public.is_admin()) WITH CHECK (public.is_admin());
CREATE POLICY payments_delete ON public.marketplace_payments FOR DELETE TO authenticated
  USING (public.is_admin());

-- marketplace_dataset_reviews: ทุกคนอ่านได้, รีวิวได้เฉพาะลูกค้าที่จ่ายเงินซื้อชุดนั้นแล้ว
CREATE POLICY reviews_select ON public.marketplace_dataset_reviews FOR SELECT TO anon, authenticated
  USING (true);
CREATE POLICY reviews_insert ON public.marketplace_dataset_reviews FOR INSERT TO authenticated
  WITH CHECK (user_id = public.app_user_id() AND public.has_paid_dataset(dataset_id));
CREATE POLICY reviews_update ON public.marketplace_dataset_reviews FOR UPDATE TO authenticated
  USING (user_id = public.app_user_id()) WITH CHECK (user_id = public.app_user_id());
CREATE POLICY reviews_delete ON public.marketplace_dataset_reviews FOR DELETE TO authenticated
  USING (user_id = public.app_user_id() OR public.is_admin());

-- marketplace_api_keys: ลูกค้าจัดการ key ของตัวเอง (สร้าง/ยกเลิก), admin เห็นทั้งหมด
CREATE POLICY keys_select ON public.marketplace_api_keys FOR SELECT TO authenticated
  USING (user_id = public.app_user_id() OR public.is_admin());
CREATE POLICY keys_insert ON public.marketplace_api_keys FOR INSERT TO authenticated
  WITH CHECK (public.is_admin() OR (public.app_role() = 'client' AND user_id = public.app_user_id()));
CREATE POLICY keys_update ON public.marketplace_api_keys FOR UPDATE TO authenticated
  USING (user_id = public.app_user_id() OR public.is_admin())
  WITH CHECK (user_id = public.app_user_id() OR public.is_admin());
CREATE POLICY keys_delete ON public.marketplace_api_keys FOR DELETE TO authenticated
  USING (public.is_admin());

-- marketplace_download_logs: ลูกค้าเห็น/บันทึกของคำสั่งซื้อตัวเอง (ต้องจ่ายแล้ว และ key ต้องยังใช้ได้), admin เห็นทั้งหมด
CREATE POLICY logs_select ON public.marketplace_download_logs FOR SELECT TO authenticated
  USING (public.owns_purchase(purchase_id) OR public.is_staff());
CREATE POLICY logs_insert ON public.marketplace_download_logs FOR INSERT TO authenticated
  WITH CHECK (public.is_admin() OR (
    public.owns_purchase(purchase_id)
    AND EXISTS (SELECT 1 FROM public.marketplace_purchases p WHERE p.purchase_id = marketplace_download_logs.purchase_id AND p.status = 'paid')
    AND (key_id IS NULL OR EXISTS (SELECT 1 FROM public.marketplace_api_keys k
                                   WHERE k.key_id = marketplace_download_logs.key_id
                                     AND k.user_id = public.app_user_id() AND k.is_active))));
CREATE POLICY logs_delete ON public.marketplace_download_logs FOR DELETE TO authenticated
  USING (public.is_admin());

-- marketplace_chat_logs: เห็นเฉพาะแชทของตัวเอง (admin เห็นทั้งหมด), บันทึกได้ในชื่อตัวเอง
-- ไม่มี policy UPDATE = แก้ประวัติแชทไม่ได้
CREATE POLICY company_chatlog_select ON public.marketplace_chat_logs FOR SELECT TO authenticated
  USING (user_id = public.app_user_id() OR public.is_admin());
CREATE POLICY company_chatlog_insert ON public.marketplace_chat_logs FOR INSERT TO authenticated
  WITH CHECK (user_id = public.app_user_id());
CREATE POLICY company_chatlog_delete ON public.marketplace_chat_logs FOR DELETE TO authenticated
  USING (user_id = public.app_user_id() OR public.is_admin());


-- ---------------------------------------------------------------------
-- 9) ตารางเกมของเพื่อน: policy พื้นฐานให้เกมใช้งานได้
-- ---------------------------------------------------------------------

-- scam_scenarios: ทุกคนอ่านได้ (เลือกฉากก่อนเล่น), admin สร้าง/แก้
CREATE POLICY scenarios_select ON public.scam_scenarios FOR SELECT TO anon, authenticated
  USING (true);
CREATE POLICY scenarios_write ON public.scam_scenarios FOR ALL TO authenticated
  USING (public.is_staff()) WITH CHECK (public.is_staff());

-- scenario_source_reports: ผู้ที่ล็อกอินอ่านได้, admin ผูกโจทย์กับรายงาน
CREATE POLICY ssr_select ON public.scenario_source_reports FOR SELECT TO authenticated
  USING (true);
CREATE POLICY ssr_write ON public.scenario_source_reports FOR ALL TO authenticated
  USING (public.is_staff()) WITH CHECK (public.is_staff());

-- simulation_results: ผู้เล่นเห็น/บันทึกผลของตัวเอง, admin เห็นทั้งหมด
CREATE POLICY results_select ON public.simulation_results FOR SELECT TO authenticated
  USING (user_id = public.app_user_id() OR public.is_staff());
CREATE POLICY results_insert ON public.simulation_results FOR INSERT TO authenticated
  WITH CHECK (user_id = public.app_user_id());
CREATE POLICY results_update ON public.simulation_results FOR UPDATE TO authenticated
  USING (user_id = public.app_user_id()) WITH CHECK (user_id = public.app_user_id());
CREATE POLICY results_delete ON public.simulation_results FOR DELETE TO authenticated
  USING (user_id = public.app_user_id() OR public.is_admin());

-- simulation_chat_logs: ตามเจ้าของผลการเล่น
CREATE POLICY chatlogs_select ON public.simulation_chat_logs FOR SELECT TO authenticated
  USING (public.owns_result(result_id) OR public.is_staff());
CREATE POLICY chatlogs_insert ON public.simulation_chat_logs FOR INSERT TO authenticated
  WITH CHECK (public.owns_result(result_id));
CREATE POLICY chatlogs_delete ON public.simulation_chat_logs FOR DELETE TO authenticated
  USING (public.owns_result(result_id) OR public.is_admin());


-- ---------------------------------------------------------------------
-- 10) สิทธิ์ระดับตารางที่หน้า admin ใช้
-- ---------------------------------------------------------------------
GRANT SELECT, INSERT, UPDATE, DELETE ON public.scam_categories TO authenticated;
GRANT DELETE ON public.marketplace_datasets TO authenticated;
-- admin เพิ่มหมวดจากหน้าเว็บได้: ให้สิทธิ์ใช้ตัวนับ id (ถ้ามีหมวดที่ใส่ id เองไว้แล้ว เลื่อนตัวนับไปต่อจาก id สูงสุด)
DO $$
DECLARE seq text := pg_get_serial_sequence('public.scam_categories', 'id');
        max_id bigint := (SELECT max(id) FROM public.scam_categories);
BEGIN
  IF seq IS NOT NULL THEN
    IF max_id IS NOT NULL THEN PERFORM setval(seq, max_id); END IF;
    EXECUTE format('GRANT USAGE, SELECT ON SEQUENCE %s TO authenticated', seq);
  END IF;
END $$;

COMMIT;
NOTIFY pgrst, 'reload schema';

-- ตรวจผล: ทุกตารางควรเป็น rls_on = true และมี policy อย่างน้อย 1 อัน
SELECT c.relname AS table_name, c.relrowsecurity AS rls_on,
       (SELECT count(*) FROM pg_policies p WHERE p.schemaname = 'public' AND p.tablename = c.relname) AS policies
FROM pg_class c JOIN pg_namespace n ON n.oid = c.relnamespace
WHERE n.nspname = 'public' AND c.relkind = 'r'
ORDER BY 1;
