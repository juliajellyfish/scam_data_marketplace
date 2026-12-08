-- =====================================================================
-- marketplace_fix_signup_binding.sql : ปิดช่องโหว่ "สมัครด้วยอีเมลที่มีอยู่แล้ว ได้สิทธิ์ของแถวนั้น"
--
-- ปัญหา: handle_new_auth_user() เดิมผูกบัญชีที่สมัครใหม่เข้ากับแถว users ที่อีเมลตรงกันและยังไม่ผูก (auth_id IS NULL)
--   โปรเจกต์นี้ปิดการยืนยันอีเมล (mailer_autoconfirm = true) และอีเมลใน seed เปิดเผยอยู่บน GitHub
--   => ใครก็สมัครด้วยอีเมล admin/surveyor ที่ยังไม่ผูก แล้วล็อกอินได้สิทธิ์นั้นทันที
--      (หรือสมัครด้วยอีเมลลูกค้าใน seed แล้วเห็นคำสั่งซื้อ/API key ของลูกค้าคนนั้น)
-- แก้: เลิกผูกด้วยอีเมล สมัครใหม่ = สร้างแถวใหม่เสมอ (role ได้แค่ user/client)
--   ถ้าอีเมลซ้ำกับแถวที่มีอยู่ ไม่สร้าง ไม่ผูก => ล็อกอินแล้วหน้าเว็บขึ้น "ยังไม่ได้ผูกกับตาราง users" และไม่ได้สิทธิ์อะไร
--   บัญชีทดสอบที่ผูกไว้แล้ว (admin@, client@, julia@ ฯลฯ) ใช้ได้เหมือนเดิม
--   ถ้าจะเปิดบัญชีให้แถว seed ที่ยังไม่ผูกในอนาคต ให้ admin ผูกเองใน SQL Editor (ตัวอย่างท้ายไฟล์)
-- รันซ้ำได้ ไม่แก้ข้อมูลเดิม
-- =====================================================================

-- ก่อนรัน (ถ้าอยากดู): ฟังก์ชันที่ใช้งานจริงตอนนี้
-- SELECT pg_get_functiondef('public.handle_new_auth_user'::regproc);

CREATE OR REPLACE FUNCTION public.handle_new_auth_user() RETURNS trigger
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public AS $$
DECLARE
  wanted text := coalesce(NEW.raw_user_meta_data ->> 'role', 'user');
BEGIN
  -- ไม่ผูกกับแถวเดิมตามอีเมลแล้ว (กันสมัครสวมสิทธิ์ของแถว seed)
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

-- ---------------------------------------------------------------- ตรวจผล
-- 1) trigger บน auth.users ทั้งหมด: ควรมี on_auth_user_created -> handle_new_auth_user
--    ถ้ามี trigger อื่น (เช่นของเกม) ที่ผูกแถวด้วยอีเมลเหมือนกัน ให้แจ้งเพื่อนแก้ด้วย
SELECT tgname AS trigger_name, tgfoid::regproc AS function_name
FROM pg_trigger WHERE tgrelid = 'auth.users'::regclass AND NOT tgisinternal;

-- 2) แถว staff ที่ผูกบัญชีอยู่: เช็กว่าไม่มีบัญชีแปลกที่เพิ่งสมัครแล้วได้สิทธิ์ admin/surveyor
SELECT u.id, u.email, u.role, a.created_at AS auth_created, a.last_sign_in_at
FROM public.users u JOIN auth.users a ON a.id = u.auth_id
WHERE u.role IN ('admin', 'surveyor', 'analyst')
ORDER BY a.created_at DESC;

-- 3) จำนวนแถวที่ยังไม่ผูกบัญชี (หลังแก้ แถวพวกนี้สมัครสวมไม่ได้แล้ว)
SELECT role, COUNT(*) FILTER (WHERE auth_id IS NULL) AS not_linked, COUNT(*) AS total
FROM public.users GROUP BY role ORDER BY role;

-- ผูกบัญชีให้แถว seed เอง (admin ทำใน SQL Editor เท่านั้น) เช่น
-- UPDATE public.users SET auth_id = (SELECT id FROM auth.users WHERE email = 'someone@example.com')
-- WHERE email = 'someone@example.com' AND auth_id IS NULL;
