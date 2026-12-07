-- =====================================================================
-- AIE313 : อัปเดตฟอร์ม + การสมัครสมาชิก
--   (อัปเดต: ยกเลิก role analyst แล้ว ขอเป็นเจ้าหน้าที่ได้แค่ surveyor ดู marketplace_remove_analyst.sql)
--   1) หมวด "อื่น ๆ" + ช่องให้ระบุประเภทเอง        (scam_reports.category_other)
--   2) ธนาคาร/วอลเล็ทของบัญชีมิจฉาชีพ               (scam_reports.scammer_bank)
--   3) ตรวจเบอร์/เลขบัญชี/ความเสียหาย/วันที่ ในฐานข้อมูล (กันข้อมูลผิด แม้ส่งมาทาง AI หรือ API)
--      ตรวจเฉพาะรายงานของเจ้าหน้าที่ลงพื้นที่ (source_type = field_survey) ไม่ยุ่งกับรายงานจากเว็บเกม
--   4) สมัครสมาชิก: เก็บชื่อบริษัท + เบอร์โทร, คำขอเป็นเจ้าหน้าที่ (requested_role)
--      และกันไม่ให้ใครตั้ง role เป็น admin/analyst/surveyor เองตอนสมัคร
-- รันหลัง marketplace_chat_agent_update.sql (รันซ้ำได้)
-- Supabase > SQL Editor > New query > วางทั้งไฟล์ > Run
-- =====================================================================
BEGIN;

-- ---------------------------------------------------------------- 1-2) คอลัมน์ใหม่ใน scam_reports
ALTER TABLE public.scam_reports ADD COLUMN IF NOT EXISTS category_other text;
ALTER TABLE public.scam_reports ADD COLUMN IF NOT EXISTS scammer_bank text;
COMMENT ON COLUMN public.scam_reports.category_other IS 'ประเภทกลโกงที่ผู้บันทึกพิมพ์เอง เมื่อเลือกหมวด "อื่น ๆ"';
COMMENT ON COLUMN public.scam_reports.scammer_bank IS 'รหัสธนาคาร/วอลเล็ทของบัญชีมิจฉาชีพ เช่น KBANK, SCB, GSB, PROMPTPAY';

-- หมวด "อื่น ๆ" (ถ้ายังไม่มี)
DO $$
DECLARE seq text := pg_get_serial_sequence('public.scam_categories', 'id');
BEGIN
  IF EXISTS (SELECT 1 FROM public.scam_categories WHERE replace(name, ' ', '') = 'อื่นๆ') THEN RETURN; END IF;
  -- ข้อมูลตัวอย่างมักใส่ id เอง ทำให้ตัวนับ id ค้างที่ 1 => เลื่อนตัวนับไปต่อจาก id สูงสุดก่อน
  IF seq IS NOT NULL THEN
    PERFORM setval(seq, greatest((SELECT coalesce(max(id), 0) FROM public.scam_categories), 1));
  END IF;
  BEGIN
    INSERT INTO public.scam_categories (name, description, created_at)
    VALUES ('อื่น ๆ', 'กลโกงรูปแบบอื่นที่ยังไม่มีหมวด ผู้บันทึกระบุประเภทเองในช่อง "อื่น ๆ"', now());
  EXCEPTION WHEN not_null_violation THEN
    -- คอลัมน์ id ไม่มีค่าเริ่มต้น (ไม่ใช่ serial/identity) => ใส่ id ถัดไปเอง
    INSERT INTO public.scam_categories (id, name, description, created_at)
    SELECT coalesce(max(id), 0) + 1, 'อื่น ๆ', 'กลโกงรูปแบบอื่นที่ยังไม่มีหมวด ผู้บันทึกระบุประเภทเองในช่อง "อื่น ๆ"', now()
    FROM public.scam_categories;
  END;
END $$;

-- ---------------------------------------------------------------- 3) ตรวจข้อมูลรายงานภาคสนาม
-- ใช้ trigger แทน CHECK constraint: ตรวจเฉพาะค่าที่เพิ่ม/แก้ใหม่ (ข้อมูลเก่าที่รูปแบบไม่ตรงจะไม่ทำให้กดยืนยันรายงานไม่ได้)
CREATE OR REPLACE FUNCTION public.validate_field_report()
RETURNS trigger LANGUAGE plpgsql SET search_path = public AS $$
DECLARE
  d text;
  ins boolean := TG_OP = 'INSERT';
  cat_name text;
BEGIN
  -- รายงานจากเว็บเกม (user_shared) ไม่ตรวจ เพื่อไม่ให้กระทบระบบของเพื่อน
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

-- ---------------------------------------------------------------- 4) สมัครสมาชิก
ALTER TABLE public.users ADD COLUMN IF NOT EXISTS company_name text;
ALTER TABLE public.users ADD COLUMN IF NOT EXISTS requested_role text;
ALTER TABLE public.users DROP CONSTRAINT IF EXISTS users_requested_role_check;
ALTER TABLE public.users ADD CONSTRAINT users_requested_role_check CHECK (requested_role IN ('surveyor'));
COMMENT ON COLUMN public.users.company_name IS 'ชื่อบริษัท/องค์กร (ลูกค้าองค์กร)';
COMMENT ON COLUMN public.users.requested_role IS 'role ที่ขอตอนสมัคร (surveyor) รอ admin อนุมัติ; ระหว่างรอ role = user';

-- ทำงานก่อนเพิ่มแถวใน users ทุกครั้ง แต่จะแก้ค่าเฉพาะแถวที่เกิดจาก "การสมัครสมาชิก"
-- (trigger handle_new_auth_user เดิมเป็นคนเพิ่มแถว => ไฟล์นี้ไม่แก้ trigger เดิม แค่ตรวจค่าก่อนบันทึก)
CREATE OR REPLACE FUNCTION public.guard_signup_user()
RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER SET search_path = public AS $$
DECLARE meta jsonb;
BEGIN
  -- แถวที่ไม่ได้มาจากการสมัคร (เช่น admin เพิ่มเองใน SQL Editor หรือผู้ใช้ที่ล็อกอินอยู่) ไม่ยุ่ง
  IF NEW.auth_id IS NULL OR auth.uid() IS NOT NULL THEN RETURN NEW; END IF;
  SELECT raw_user_meta_data INTO meta FROM auth.users
  WHERE id = NEW.auth_id AND created_at > now() - interval '10 minutes';
  IF NOT FOUND THEN RETURN NEW; END IF;

  -- สมัครเองได้แค่ client (ลูกค้า) หรือ user (ผู้เล่นเกม / รออนุมัติเป็นเจ้าหน้าที่)
  IF meta->>'requested_role' = 'surveyor' THEN
    NEW.role := 'user';
    NEW.requested_role := meta->>'requested_role';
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

-- บัญชีที่สมัครไว้ก่อนรันไฟล์นี้: ดึงคำขอเป็นเจ้าหน้าที่ + เบอร์ + ชื่อบริษัท จากข้อมูลตอนสมัครกลับมา
UPDATE public.users u
SET requested_role = CASE WHEN u.role = 'user' AND a.raw_user_meta_data->>'requested_role' = 'surveyor'
                          THEN a.raw_user_meta_data->>'requested_role' ELSE u.requested_role END,
    phone          = coalesce(u.phone, nullif(trim(a.raw_user_meta_data->>'phone'), '')),
    company_name   = coalesce(u.company_name, nullif(trim(a.raw_user_meta_data->>'company_name'), ''))
FROM auth.users a
WHERE a.id = u.auth_id
  AND (a.raw_user_meta_data ? 'requested_role' OR a.raw_user_meta_data ? 'phone' OR a.raw_user_meta_data ? 'company_name');

COMMIT;

-- ให้ API เห็นคอลัมน์ใหม่ทันที
NOTIFY pgrst, 'reload schema';

-- เช็กผล: ควรเห็นคอลัมน์ใหม่ 4 ตัว, หมวด "อื่น ๆ" และ trigger 2 ตัว
SELECT table_name, column_name FROM information_schema.columns
WHERE table_schema = 'public'
  AND ((table_name = 'scam_reports' AND column_name IN ('category_other', 'scammer_bank'))
    OR (table_name = 'users' AND column_name IN ('company_name', 'requested_role')));
SELECT id, name FROM public.scam_categories WHERE replace(name, ' ', '') = 'อื่นๆ';
SELECT tgname, tgrelid::regclass FROM pg_trigger WHERE tgname IN ('validate_field_report', 'guard_signup_user');

-- (แนะนำ) ดูว่า trigger สมัครสมาชิกเดิมทำอะไร: ถ้ามันผูกบัญชีใหม่เข้ากับแถว users เดิมที่อีเมลตรงกัน
-- ใครสมัครด้วยอีเมลเจ้าหน้าที่ที่ยังไม่ผูก (ล็อกอินได้ = —) จะได้ role นั้นไปเลย เพราะตอนนี้ไม่ต้องยืนยันอีเมล
-- SELECT pg_get_functiondef('public.handle_new_auth_user'::regproc);
