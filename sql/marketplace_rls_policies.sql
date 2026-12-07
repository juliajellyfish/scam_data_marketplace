-- =====================================================================
-- AIE313 : เปิด RLS และสร้าง policy ทุกตาราง ตาม 5 role
--   user     = ประชาชน/ผู้เสียหาย : แจ้งรายงานของตัวเอง เล่นเกม อ่านบทความ
--   surveyor = เจ้าหน้าที่ลงพื้นที่ : เหมือน user (บันทึกรายงานที่ตัวเองเก็บมา)
--   analyst  = ตรวจรายงาน จัดชุดข้อมูล เขียนบทความ ดูยอดขาย
--   client   = บริษัทลูกค้า : ดูแคตตาล็อก ซื้อ จ่ายเงิน รีวิว ใช้ API key ของตัวเอง
--   admin    = ทำได้ทุกอย่าง
--
-- รันหลัง: game_scam -> marketplace_schema -> game_scam_update -> marketplace_seed_data
-- แล้วค่อยรัน marketplace_chat_agent_update -> marketplace_form_update -> marketplace_dashboard_views
-- !! ไฟล์นี้ลบ policy เดิมของตารางเหล่านี้ทิ้งก่อนสร้างใหม่ ถ้ารันซ้ำทีหลัง ต้องรัน 3 ไฟล์ข้างบนซ้ำด้วย
--    (ไม่อย่างนั้น policy ที่ 3 ไฟล์นั้นเพิ่มไว้จะหายไป)
-- SQL Editor และ service_role key ไม่โดน RLS จึงยังแก้ข้อมูลจาก Dashboard ได้ตามปกติ
-- =====================================================================

BEGIN;

-- ---------------------------------------------------------------------
-- 1) ฟังก์ชันช่วย: รู้ว่าคนที่ล็อกอินอยู่คือ users.id ไหน และ role อะไร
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

-- ลูกค้าคนนี้จ่ายเงินซื้อชุดข้อมูลนี้แล้วหรือยัง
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

-- เป็นเจ้าของผลการเล่นเกมนี้ไหม (ใช้กับตารางของเพื่อน)
CREATE OR REPLACE FUNCTION public.owns_result(p_result_id bigint) RETURNS boolean
LANGUAGE sql STABLE SECURITY DEFINER SET search_path = public AS $$
  SELECT EXISTS (SELECT 1 FROM public.simulation_results
                 WHERE id = p_result_id AND user_id = public.app_user_id())
$$;


-- ---------------------------------------------------------------------
-- 2) สมัครสมาชิกแล้วสร้าง/ผูกแถวใน users ให้อัตโนมัติ
--    - ถ้าอีเมลมีอยู่ใน users แล้ว (เช่นบัญชีจาก seed) จะผูก auth_id ให้แถวเดิม role เดิม
--    - ถ้าเป็นอีเมลใหม่ สร้างแถวใหม่ role = 'user'
--      (เลือกเป็น 'client' ได้ผ่าน options.data.role ตอน signUp ส่วน role อื่นต้องให้ admin ตั้ง)
-- ---------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.handle_new_auth_user() RETURNS trigger
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public AS $$
DECLARE
  wanted text := coalesce(NEW.raw_user_meta_data ->> 'role', 'user');
BEGIN
  UPDATE public.users SET auth_id = NEW.id
  WHERE lower(email) = lower(NEW.email) AND auth_id IS NULL;

  IF NOT FOUND THEN
    INSERT INTO public.users (email, full_name, phone, role, auth_id)
    VALUES (
      NEW.email,
      coalesce(NEW.raw_user_meta_data ->> 'full_name', split_part(NEW.email, '@', 1)),
      NEW.raw_user_meta_data ->> 'phone',
      CASE WHEN wanted IN ('user', 'client') THEN wanted ELSE 'user' END,
      NEW.id)
    ON CONFLICT (email) DO NOTHING;
  END IF;
  RETURN NEW;
END $$;

DROP TRIGGER IF EXISTS on_auth_user_created ON auth.users;
CREATE TRIGGER on_auth_user_created
  AFTER INSERT ON auth.users
  FOR EACH ROW EXECUTE FUNCTION public.handle_new_auth_user();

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
-- 3) ลูกค้าดึงข้อมูลชุดที่ซื้อแล้ว (ปิดข้อมูลผู้แจ้งไว้ ไม่ส่ง user_id)
--    เรียกจากเว็บ: db.rpc('get_dataset_rows', { p_dataset_id: 3 })
-- ---------------------------------------------------------------------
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


-- ---------------------------------------------------------------------
-- 4) เปิด RLS ทุกตาราง และลบ policy เดิม (ทำให้รันซ้ำได้)
-- ---------------------------------------------------------------------
DO $$
DECLARE t text; p record;
BEGIN
  FOREACH t IN ARRAY ARRAY[
    'users','scam_categories','scam_reports','scam_evidences','marketplace_datasets','marketplace_dataset_records',
    'marketplace_purchases','marketplace_payments','marketplace_dataset_reviews','warning_articles','marketplace_api_keys','marketplace_download_logs',
    'scam_scenarios','scenario_source_reports','simulation_results','simulation_chat_logs']
  LOOP
    EXECUTE format('ALTER TABLE public.%I ENABLE ROW LEVEL SECURITY', t);
    FOR p IN SELECT policyname FROM pg_policies WHERE schemaname = 'public' AND tablename = t LOOP
      EXECUTE format('DROP POLICY %I ON public.%I', p.policyname, t);
    END LOOP;
  END LOOP;
END $$;


-- ---------------------------------------------------------------------
-- 5) policy ตารางที่ใช้ร่วมกัน
-- ---------------------------------------------------------------------

-- users: เห็น/แก้แถวตัวเอง, analyst/admin เห็นทุกคน, admin จัดการได้ทั้งหมด
CREATE POLICY users_select ON public.users FOR SELECT TO authenticated
  USING (auth_id = auth.uid() OR public.is_staff());
CREATE POLICY users_update ON public.users FOR UPDATE TO authenticated
  USING (auth_id = auth.uid() OR public.is_admin())
  WITH CHECK (auth_id = auth.uid() OR public.is_admin());
CREATE POLICY users_insert ON public.users FOR INSERT TO authenticated
  WITH CHECK (public.is_admin());
CREATE POLICY users_delete ON public.users FOR DELETE TO authenticated
  USING (public.is_admin());

-- scam_categories: ทุกคนอ่านได้ (รวมคนที่ยังไม่ล็อกอิน), analyst/admin แก้
CREATE POLICY categories_select ON public.scam_categories FOR SELECT TO anon, authenticated
  USING (true);
CREATE POLICY categories_write ON public.scam_categories FOR ALL TO authenticated
  USING (public.is_staff()) WITH CHECK (public.is_staff());

-- warning_articles: ทุกคนอ่านได้, analyst/admin เขียน, admin ลบ
CREATE POLICY articles_select ON public.warning_articles FOR SELECT TO anon, authenticated
  USING (true);
CREATE POLICY articles_insert ON public.warning_articles FOR INSERT TO authenticated
  WITH CHECK (public.is_staff());
CREATE POLICY articles_update ON public.warning_articles FOR UPDATE TO authenticated
  USING (public.is_staff()) WITH CHECK (public.is_staff());
CREATE POLICY articles_delete ON public.warning_articles FOR DELETE TO authenticated
  USING (public.is_admin());


-- ---------------------------------------------------------------------
-- 6) policy ฝั่งรายงานผู้เสียหาย
-- ---------------------------------------------------------------------

-- scam_reports: เจ้าของเห็นของตัวเอง, analyst/admin เห็นทั้งหมด
CREATE POLICY reports_select ON public.scam_reports FOR SELECT TO authenticated
  USING (user_id = public.app_user_id() OR public.is_staff());
-- user/surveyor แจ้งได้ในชื่อตัวเอง และต้องเป็นสถานะ pending
CREATE POLICY reports_insert ON public.scam_reports FOR INSERT TO authenticated
  WITH CHECK (
    public.is_staff()
    OR (public.app_role() IN ('user', 'surveyor')
        AND user_id = public.app_user_id() AND status = 'pending'));
-- เจ้าของแก้ได้เฉพาะตอนยัง pending, analyst/admin แก้ได้ทั้งหมด (เช่นเปลี่ยนเป็น verified)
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
-- 7) policy ฝั่ง Marketplace
-- ---------------------------------------------------------------------

-- marketplace_datasets: ชุดที่เผยแพร่แล้วทุกคนเห็น (หน้าแคตตาล็อก), ฉบับร่างเห็นเฉพาะ analyst/admin
CREATE POLICY datasets_select ON public.marketplace_datasets FOR SELECT TO anon, authenticated
  USING (is_published OR public.is_staff());
CREATE POLICY datasets_insert ON public.marketplace_datasets FOR INSERT TO authenticated
  WITH CHECK (public.is_staff());
CREATE POLICY datasets_update ON public.marketplace_datasets FOR UPDATE TO authenticated
  USING (public.is_staff()) WITH CHECK (public.is_staff());
CREATE POLICY datasets_delete ON public.marketplace_datasets FOR DELETE TO authenticated
  USING (public.is_admin());

-- marketplace_dataset_records: analyst/admin จัดการ, ลูกค้าที่จ่ายแล้วเห็นว่าชุดนั้นมีรายงานไหนบ้าง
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

-- marketplace_download_logs: ลูกค้าเห็น/บันทึกของคำสั่งซื้อตัวเอง (ต้องจ่ายแล้ว), analyst/admin เห็นทั้งหมด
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


-- ---------------------------------------------------------------------
-- 8) ตารางเกมของเพื่อน: policy พื้นฐานพอให้เกมใช้งานได้
--    *** ให้เพื่อนตรวจอีกรอบ ว่าตรงกับวิธีที่เกมบันทึกข้อมูลจริงไหม ***
--    - เกมต้องให้ผู้เล่นล็อกอินก่อน ผลการเล่นถึงจะบันทึกได้ (user_id = คนที่ล็อกอิน)
--    - ถ้าเกมสร้างโจทย์ด้วย GenAI ผ่าน Edge Function ที่ใช้ service_role จะไม่ติด policy เหล่านี้
-- ---------------------------------------------------------------------

-- scam_scenarios: ทุกคนอ่านได้ (เลือกฉากก่อนเล่น), analyst/admin สร้าง/แก้
CREATE POLICY scenarios_select ON public.scam_scenarios FOR SELECT TO anon, authenticated
  USING (true);
CREATE POLICY scenarios_write ON public.scam_scenarios FOR ALL TO authenticated
  USING (public.is_staff()) WITH CHECK (public.is_staff());

-- scenario_source_reports: ผู้ที่ล็อกอินอ่านได้, analyst/admin ผูกโจทย์กับรายงาน
CREATE POLICY ssr_select ON public.scenario_source_reports FOR SELECT TO authenticated
  USING (true);
CREATE POLICY ssr_write ON public.scenario_source_reports FOR ALL TO authenticated
  USING (public.is_staff()) WITH CHECK (public.is_staff());

-- simulation_results: ผู้เล่นเห็น/บันทึกผลของตัวเอง, analyst/admin เห็นทั้งหมด (ทำ Dashboard)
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

COMMIT;

-- เช็กผล: ทุกตารางควรเป็น rls_on = true และมี policy อย่างน้อย 1 อัน
SELECT c.relname AS table_name, c.relrowsecurity AS rls_on,
       (SELECT count(*) FROM pg_policies p WHERE p.schemaname = 'public' AND p.tablename = c.relname) AS policies
FROM pg_class c JOIN pg_namespace n ON n.oid = c.relnamespace
WHERE n.nspname = 'public' AND c.relkind = 'r'
ORDER BY 1;
