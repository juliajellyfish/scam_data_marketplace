-- =====================================================================
-- AIE313 Scam Data Marketplace : 03_views.sql
-- 12 Views สำหรับแดชบอร์ด (หน้า admin + ผลงานของฉันหน้า surveyor) และหน้าประวัติแชท
--   * ทุก view ชื่อขึ้นต้นด้วย marketplace_v_ แยกจากของเว็บเกมได้ง่าย
--   * สรุปผลด้วย COUNT / COUNT DISTINCT / SUM / AVG / MAX / MIN / STDDEV_POP และ FILTER (WHERE ...)
--   * ทุก view ใช้ security_invoker = true => RLS ของตารางจริงยังทำงาน
--     (คนที่อ่าน scam_reports / marketplace_purchases ไม่ได้ ก็อ่าน view ไม่ได้)
-- รันหลัง 02_functions_rls.sql (view กลุ่ม "ผลงานของฉัน" ใช้ฟังก์ชัน app_user_id())
--
--   รายงานกลโกง : marketplace_v_report_kpi, marketplace_v_report_by_category,
--                 marketplace_v_reports_monthly, marketplace_v_tactic_summary
--   ยอดขาย      : marketplace_v_sales_kpi, marketplace_v_sales_by_dataset, marketplace_v_sales_monthly
--   ผู้ใช้        : marketplace_v_users_by_role
--   ผลงานของฉัน : marketplace_v_my_report_kpi, marketplace_v_my_report_by_category, marketplace_v_my_reports_monthly
--   ประวัติแชท   : marketplace_v_chat_conversations
-- =====================================================================
BEGIN;

-- ---------------------------------------------------------------- รายงานกลโกง
-- ตัวเลขเงิน (SUM/AVG/MAX/MIN/SD) คิดเฉพาะเคสที่ "ยืนยันแล้ว"
CREATE OR REPLACE VIEW public.marketplace_v_report_kpi WITH (security_invoker = true) AS
SELECT
  COUNT(*)                                                   AS total_reports,
  COUNT(*) FILTER (WHERE status = 'pending')                 AS pending,
  COUNT(*) FILTER (WHERE status = 'verified')                AS verified,
  COUNT(*) FILTER (WHERE status = 'rejected')                AS rejected,
  COUNT(*) FILTER (WHERE source_type = 'field_survey')       AS field_reports,
  COUNT(*) FILTER (WHERE consent_to_share)                   AS consented,
  COALESCE(SUM(loss_amount) FILTER (WHERE status = 'verified'), 0)            AS total_loss,
  ROUND(AVG(loss_amount) FILTER (WHERE status = 'verified'), 2)               AS avg_loss,
  MAX(loss_amount) FILTER (WHERE status = 'verified')                         AS max_loss,
  MIN(loss_amount) FILTER (WHERE status = 'verified')                         AS min_loss,
  ROUND(STDDEV_POP(loss_amount) FILTER (WHERE status = 'verified')::numeric, 2) AS sd_loss
FROM public.scam_reports;

-- แยกตามหมวด (LEFT JOIN => หมวดที่ยังไม่มีรายงานก็แสดงเป็น 0)
CREATE OR REPLACE VIEW public.marketplace_v_report_by_category WITH (security_invoker = true) AS
SELECT
  c.id   AS category_id,
  c.name AS category_name,
  c.description,
  COUNT(r.report_id)                                          AS total_reports,
  COUNT(r.report_id) FILTER (WHERE r.status = 'pending')      AS pending,
  COUNT(r.report_id) FILTER (WHERE r.status = 'verified')     AS verified,
  COALESCE(SUM(r.loss_amount) FILTER (WHERE r.status = 'verified'), 0)              AS total_loss,
  ROUND(AVG(r.loss_amount) FILTER (WHERE r.status = 'verified'), 2)                 AS avg_loss,
  MAX(r.loss_amount) FILTER (WHERE r.status = 'verified')                           AS max_loss,
  MIN(r.loss_amount) FILTER (WHERE r.status = 'verified')                           AS min_loss,
  ROUND(STDDEV_POP(r.loss_amount) FILTER (WHERE r.status = 'verified')::numeric, 2) AS sd_loss,
  (SELECT COUNT(*) FROM public.marketplace_datasets d WHERE d.category_id = c.id)               AS datasets
FROM public.scam_categories c
LEFT JOIN public.scam_reports r ON r.category_id = c.id
GROUP BY c.id, c.name, c.description;

-- รายเดือน (ใช้วันที่เกิดเหตุ ถ้าไม่มีใช้วันที่แจ้ง)
CREATE OR REPLACE VIEW public.marketplace_v_reports_monthly WITH (security_invoker = true) AS
SELECT
  to_char(date_trunc('month', COALESCE(incident_date, created_at)), 'YYYY-MM') AS month,
  COUNT(*)                                                    AS total_reports,
  COUNT(*) FILTER (WHERE status = 'verified')                 AS verified,
  COALESCE(SUM(loss_amount) FILTER (WHERE status = 'verified'), 0) AS total_loss
FROM public.scam_reports
GROUP BY 1;

-- กลวิธีที่พบบ่อย (แตก array tactics ออกเป็นแถว)
CREATE OR REPLACE VIEW public.marketplace_v_tactic_summary WITH (security_invoker = true) AS
SELECT t AS tactic, COUNT(*) AS total_reports
FROM public.scam_reports r CROSS JOIN LATERAL unnest(r.tactics) AS t
GROUP BY t;

-- ---------------------------------------------------------------- ยอดขาย
CREATE OR REPLACE VIEW public.marketplace_v_sales_kpi WITH (security_invoker = true) AS
SELECT
  COUNT(*) FILTER (WHERE status = 'paid')                     AS paid_orders,
  COUNT(*) FILTER (WHERE status = 'pending')                  AS pending_orders,
  COUNT(DISTINCT client_user_id) FILTER (WHERE status = 'paid') AS clients,
  COALESCE(SUM(price_paid) FILTER (WHERE status = 'paid'), 0) AS revenue,
  ROUND(AVG(price_paid) FILTER (WHERE status = 'paid'), 2)    AS avg_order,
  MAX(price_paid) FILTER (WHERE status = 'paid')              AS max_order,
  MIN(price_paid) FILTER (WHERE status = 'paid')              AS min_order
FROM public.marketplace_purchases;

-- แยกตามชุดข้อมูล (รีวิว/จำนวนเคสใช้ subquery เพื่อไม่ให้ JOIN แล้วยอดเงินซ้ำ)
CREATE OR REPLACE VIEW public.marketplace_v_sales_by_dataset WITH (security_invoker = true) AS
SELECT
  d.dataset_id,
  d.dataset_title,
  c.name AS category_name,
  d.price,
  d.is_published,
  COUNT(p.purchase_id)                  AS orders,
  COALESCE(SUM(p.price_paid), 0)        AS revenue,
  ROUND(AVG(p.price_paid), 2)           AS avg_price,
  MAX(p.price_paid)                     AS max_price,
  MIN(p.price_paid)                     AS min_price,
  (SELECT ROUND(AVG(rv.rating), 2) FROM public.marketplace_dataset_reviews rv WHERE rv.dataset_id = d.dataset_id) AS avg_rating,
  (SELECT COUNT(*) FROM public.marketplace_dataset_records dr WHERE dr.dataset_id = d.dataset_id)               AS records
FROM public.marketplace_datasets d
LEFT JOIN public.scam_categories c ON c.id = d.category_id
LEFT JOIN public.marketplace_purchases p ON p.dataset_id = d.dataset_id AND p.status = 'paid'
GROUP BY d.dataset_id, d.dataset_title, c.name, d.price, d.is_published;

CREATE OR REPLACE VIEW public.marketplace_v_sales_monthly WITH (security_invoker = true) AS
SELECT
  to_char(date_trunc('month', purchase_date), 'YYYY-MM') AS month,
  COUNT(*)                 AS orders,
  SUM(price_paid)          AS revenue
FROM public.marketplace_purchases
WHERE status = 'paid'
GROUP BY 1;

-- ---------------------------------------------------------------- ผู้ใช้ (admin)
CREATE OR REPLACE VIEW public.marketplace_v_users_by_role WITH (security_invoker = true) AS
SELECT
  role,
  COUNT(*)              AS total_users,
  COUNT(auth_id)        AS can_login,
  COUNT(requested_role) AS pending_requests
FROM public.users
GROUP BY role;

-- ---------------------------------------------------------------- ผลงานของฉัน (หน้า surveyor)
-- กรองด้วย app_user_id() => แต่ละคนเห็นเฉพาะรายงานที่ตัวเองบันทึก (admin เปิดดูก็เห็นของตัวเอง)
-- ตัวเลขเงินคิดจากทุกรายงานที่บันทึก (ยกเว้นที่ "ไม่ผ่าน")
CREATE OR REPLACE VIEW public.marketplace_v_my_report_kpi WITH (security_invoker = true) AS
SELECT
  COUNT(*)                                                   AS total_reports,
  COUNT(*) FILTER (WHERE status = 'pending')                 AS pending,
  COUNT(*) FILTER (WHERE status = 'verified')                AS verified,
  COUNT(*) FILTER (WHERE status = 'rejected')                AS rejected,
  COUNT(*) FILTER (WHERE consent_to_share)                   AS consented,
  COUNT(*) FILTER (WHERE ai_drafted)                         AS ai_drafted,
  COALESCE(SUM(loss_amount) FILTER (WHERE status <> 'rejected'), 0)            AS total_loss,
  ROUND(AVG(loss_amount) FILTER (WHERE status <> 'rejected'), 2)               AS avg_loss,
  MAX(loss_amount) FILTER (WHERE status <> 'rejected')                         AS max_loss,
  MIN(loss_amount) FILTER (WHERE status <> 'rejected')                         AS min_loss,
  ROUND(STDDEV_POP(loss_amount) FILTER (WHERE status <> 'rejected')::numeric, 2) AS sd_loss
FROM public.scam_reports
WHERE user_id = public.app_user_id();

CREATE OR REPLACE VIEW public.marketplace_v_my_report_by_category WITH (security_invoker = true) AS
SELECT
  c.id   AS category_id,
  c.name AS category_name,
  COUNT(*)                                                    AS total_reports,
  COUNT(*) FILTER (WHERE r.status = 'verified')               AS verified,
  COUNT(*) FILTER (WHERE r.status = 'pending')                AS pending,
  COALESCE(SUM(r.loss_amount) FILTER (WHERE r.status <> 'rejected'), 0)              AS total_loss,
  ROUND(AVG(r.loss_amount) FILTER (WHERE r.status <> 'rejected'), 2)                 AS avg_loss,
  MAX(r.loss_amount) FILTER (WHERE r.status <> 'rejected')                           AS max_loss,
  MIN(r.loss_amount) FILTER (WHERE r.status <> 'rejected')                           AS min_loss,
  ROUND(STDDEV_POP(r.loss_amount) FILTER (WHERE r.status <> 'rejected')::numeric, 2) AS sd_loss
FROM public.scam_reports r
JOIN public.scam_categories c ON c.id = r.category_id
WHERE r.user_id = public.app_user_id()
GROUP BY c.id, c.name;

CREATE OR REPLACE VIEW public.marketplace_v_my_reports_monthly WITH (security_invoker = true) AS
SELECT
  to_char(date_trunc('month', COALESCE(incident_date, created_at)), 'YYYY-MM') AS month,
  COUNT(*)                                                    AS total_reports,
  COUNT(*) FILTER (WHERE status = 'verified')                 AS verified,
  COALESCE(SUM(loss_amount) FILTER (WHERE status <> 'rejected'), 0) AS total_loss
FROM public.scam_reports
WHERE user_id = public.app_user_id()
GROUP BY 1;

-- ---------------------------------------------------------------- ประวัติแชท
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

-- สิทธิ์: เฉพาะคนที่ล็อกอินแล้ว (RLS ของตารางจริงกรองต่ออีกชั้น)
DO $$
DECLARE v text;
BEGIN
  FOREACH v IN ARRAY ARRAY['marketplace_v_report_kpi','marketplace_v_report_by_category','marketplace_v_reports_monthly',
                           'marketplace_v_tactic_summary','marketplace_v_sales_kpi','marketplace_v_sales_by_dataset',
                           'marketplace_v_sales_monthly','marketplace_v_users_by_role','marketplace_v_my_report_kpi',
                           'marketplace_v_my_report_by_category','marketplace_v_my_reports_monthly',
                           'marketplace_v_chat_conversations'] LOOP
    EXECUTE format('REVOKE ALL ON public.%I FROM anon', v);
    EXECUTE format('GRANT SELECT ON public.%I TO authenticated', v);
  END LOOP;
END $$;

COMMIT;
NOTIFY pgrst, 'reload schema';

-- ตรวจผล (ใน SQL Editor ฟังก์ชัน app_user_id() เป็น NULL view กลุ่ม "ผลงานของฉัน" จึงว่าง ต้องล็อกอินในเว็บถึงเห็นค่า)
SELECT table_name AS view_name FROM information_schema.views
WHERE table_schema = 'public' AND table_name LIKE 'marketplace\_v\_%' ORDER BY 1;
SELECT * FROM public.marketplace_v_report_kpi;
SELECT * FROM public.marketplace_v_sales_kpi;
