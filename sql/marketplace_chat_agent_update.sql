-- =====================================================================
-- AIE313 : เพิ่มสำหรับแชท AI ฝั่งคลังข้อมูล
--   1-2) โหมด Agent (เล่าเรื่องแล้ว AI ร่างรายงานให้)
--   3)   ตาราง marketplace_chat_logs เก็บประวัติแชท (งานพิเศษตามโจทย์)
-- ถ้าฐานข้อมูลมีตาราง company_chat_logs (ชื่อเดิม) อยู่แล้ว ให้รัน marketplace_rename_tables.sql แทนการรันไฟล์นี้ซ้ำ
-- รันหลัง marketplace_rls_policies.sql  (รันซ้ำได้)
-- =====================================================================
BEGIN;

-- 1) เก็บ "รูปแบบกลโกง" ที่ AI แกะได้จากเรื่องเล่า และบอกว่ารายงานนี้ AI ช่วยร่าง
ALTER TABLE public.scam_reports ADD COLUMN IF NOT EXISTS tactics text[];
ALTER TABLE public.scam_reports ADD COLUMN IF NOT EXISTS ai_drafted boolean NOT NULL DEFAULT false;
COMMENT ON COLUMN public.scam_reports.tactics IS 'รูปแบบ/มุกที่มิจฉาชีพใช้ (AI แกะจากเรื่องเล่า แล้วคนตรวจก่อนบันทึก)';
COMMENT ON COLUMN public.scam_reports.ai_drafted IS 'true = รายงานนี้ร่างโดย AI จากแชท';

-- 2) เช็กว่าเบอร์/เลขบัญชีนี้เคยถูกแจ้งมาแล้วกี่ครั้ง
--    คืนเฉพาะตัวเลขสรุป ไม่คืนข้อมูลผู้แจ้ง จึงให้ทุกคนที่ล็อกอินเรียกได้ (SECURITY DEFINER ข้าม RLS อย่างปลอดภัย)
--    เทียบเฉพาะตัวเลข: 081-000-1234 กับ 0810001234 ถือว่าเป็นเบอร์เดียวกัน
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

-- 3) marketplace_chat_logs: เก็บประวัติแชท AI (ชื่อเดิม marketplace_chat_logs เปลี่ยนชื่อด้วย marketplace_rename_tables.sql)
--    ไม่ใช้ chat_logs เพราะในฐานข้อมูลมีตาราง chat_logs อยู่แล้ว (คอลัมน์คนละแบบ) ไม่ไปยุ่งกับตารางเดิม ทุกข้อความ พร้อม Tool และ SQL ที่ AI ใช้ (หลักฐาน)
CREATE TABLE IF NOT EXISTS public.marketplace_chat_logs (
  log_id          bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
  user_id         bigint NOT NULL REFERENCES public.users(id) ON DELETE CASCADE,
  conversation_id uuid   NOT NULL,                       -- 1 บทสนทนา = หลายข้อความ
  role            text   NOT NULL CHECK (role IN ('user', 'assistant')),
  content         text   NOT NULL,
  tools_used      text[],                                -- ชื่อ Tool ที่ AI เรียกในคำตอบนี้
  evidence        jsonb,                                 -- Tool, args, SQL และตัวอย่างผลลัพธ์
  pending_action  jsonb,                                 -- คำสั่งแก้ข้อมูลที่รอผู้ใช้ยืนยัน (ถ้ามี)
  user_role       text,                                  -- role ตอนที่ถาม
  created_at      timestamptz NOT NULL DEFAULT now()
);
CREATE INDEX IF NOT EXISTS company_company_chat_logs_user_conv_idx ON public.marketplace_chat_logs (user_id, conversation_id, created_at);
COMMENT ON TABLE public.marketplace_chat_logs IS 'ประวัติแชท AI ฝั่งคลังข้อมูล/Marketplace';

ALTER TABLE public.marketplace_chat_logs ENABLE ROW LEVEL SECURITY;
DROP POLICY IF EXISTS company_chatlog_select ON public.marketplace_chat_logs;
DROP POLICY IF EXISTS company_chatlog_insert ON public.marketplace_chat_logs;
DROP POLICY IF EXISTS company_chatlog_delete ON public.marketplace_chat_logs;
-- เห็นเฉพาะแชทของตัวเอง, admin เห็นทั้งหมด
CREATE POLICY company_chatlog_select ON public.marketplace_chat_logs FOR SELECT TO authenticated
  USING (user_id = public.app_user_id() OR public.is_admin());
-- บันทึกได้เฉพาะในชื่อตัวเอง
CREATE POLICY company_chatlog_insert ON public.marketplace_chat_logs FOR INSERT TO authenticated
  WITH CHECK (user_id = public.app_user_id());
-- ลบบทสนทนาของตัวเองได้, admin ลบได้ทั้งหมด (ไม่มี policy UPDATE = แก้ประวัติไม่ได้)
CREATE POLICY company_chatlog_delete ON public.marketplace_chat_logs FOR DELETE TO authenticated
  USING (user_id = public.app_user_id() OR public.is_admin());

-- View สรุปรายบทสนทนา (ใช้ทำหน้า "ประวัติแชท" และนับเป็น View ได้)
-- security_invoker = ใช้สิทธิ์ของคนที่เรียก => RLS ของ marketplace_chat_logs ยังทำงาน
CREATE OR REPLACE VIEW public.marketplace_v_chat_conversations WITH (security_invoker = true) AS
SELECT l.conversation_id,
       l.user_id,
       u.full_name,
       (array_agg(l.content ORDER BY l.created_at) FILTER (WHERE l.role = 'user'))[1] AS first_question,
       count(*) FILTER (WHERE l.role = 'user')                                       AS questions,
       count(*) FILTER (WHERE cardinality(l.tools_used) > 0)                          AS answers_with_tools,
       min(l.created_at) AS started_at,
       max(l.created_at) AS last_at
FROM public.marketplace_chat_logs l
JOIN public.users u ON u.id = l.user_id
GROUP BY l.conversation_id, l.user_id, u.full_name;

COMMIT;

-- ให้ API เห็นคอลัมน์/ฟังก์ชันใหม่ทันที
NOTIFY pgrst, 'reload schema';

-- เช็กผล: ควรเห็นคอลัมน์ tactics, ai_drafted และตาราง marketplace_chat_logs
SELECT table_name, column_name, data_type FROM information_schema.columns
WHERE table_schema = 'public'
  AND ((table_name = 'scam_reports' AND column_name IN ('tactics', 'ai_drafted')) OR table_name = 'marketplace_chat_logs')
ORDER BY table_name, ordinal_position;
