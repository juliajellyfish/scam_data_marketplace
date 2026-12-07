-- =====================================================================
-- marketplace_remove_analyst.sql : ยกเลิก role analyst ให้ admin ทำงานแทน
--   (หน้า company/analyst.html ถูกรวมเข้า company/admin.html แล้ว)
--   1) บัญชี analyst ทุกคน -> admin (ข้อมูลที่สร้างไว้ เช่น ชุดข้อมูล/บทความ ยังอยู่ครบ เพราะอ้างด้วย id)
--   2) คำขอเป็น analyst ที่ยังรออนุมัติ -> ล้างคำขอ (ยังเป็น user)
--   3) สมัครขอเป็นเจ้าหน้าที่ได้แค่ surveyor
-- ไม่แตะ is_staff() / RLS (ยังนับ admin เป็น staff เหมือนเดิม) และไม่กระทบเกม (เกมใช้แค่ user กับ admin)
-- รันซ้ำได้
-- =====================================================================
BEGIN;

UPDATE public.users SET role = 'admin' WHERE role = 'analyst';
UPDATE public.users SET requested_role = NULL WHERE requested_role = 'analyst';

ALTER TABLE public.users DROP CONSTRAINT IF EXISTS users_requested_role_check;
ALTER TABLE public.users ADD CONSTRAINT users_requested_role_check CHECK (requested_role IN ('surveyor'));
COMMENT ON COLUMN public.users.requested_role IS 'role ที่ขอตอนสมัคร (surveyor) รอ admin อนุมัติ; ระหว่างรอ role = user';

-- ตรวจค่าตอนสมัคร (เหมือนใน marketplace_form_update.sql แต่ขอได้แค่ surveyor)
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

COMMIT;

-- ตรวจผล: ไม่ควรเหลือ analyst
SELECT role, COUNT(*) AS users FROM public.users GROUP BY role ORDER BY role;
