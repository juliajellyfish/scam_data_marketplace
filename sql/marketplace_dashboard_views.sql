-- =====================================================================
-- AIE313 : แดชบอร์ดวิเคราะห์ข้อมูล (หน้า analyst + admin + ผลงานของฉันหน้า surveyor)
--   * ทุก view ชื่อขึ้นต้นด้วย marketplace_v_ (อยู่ใน public เรียงติดกับตาราง marketplace_*) แยกจากของเว็บเกมได้ง่าย
--   * View สรุปผลด้วย COUNT / SUM / AVG / MAX / MIN / STDDEV_POP
--   * ทุก view ใช้ security_invoker = true => RLS ของตารางจริงยังทำงาน
--     (คนที่อ่าน scam_reports / purchases ไม่ได้ ก็อ่าน view ไม่ได้)
--   * admin เพิ่ม / แก้ / ลบ หมวดกลโกง (scam_categories) ได้
-- รันหลัง marketplace_rename_tables.sql (รันซ้ำได้)
-- Supabase > SQL Editor > New query > วางทั้งไฟล์ > Run
-- =====================================================================
BEGIN;

-- ---------------------------------------------------------------- เก็บกวาดชื่อ/ที่อยู่เดิมของ view (ถ้าเคยรันไฟล์นี้เวอร์ชันก่อน)
DROP VIEW IF EXISTS public.v_report_kpi, public.v_report_by_category, public.v_reports_monthly, public.v_tactic_summary, public.v_sales_kpi, public.v_sales_by_dataset, public.v_sales_monthly, public.v_users_by_role, public.v_my_report_kpi, public.v_my_report_by_category, public.v_my_reports_monthly;
DROP VIEW IF EXISTS marketplace.v_report_kpi, marketplace.v_report_by_category, marketplace.v_reports_monthly, marketplace.v_tactic_summary, marketplace.v_sales_kpi, marketplace.v_sales_by_dataset, marketplace.v_sales_monthly, marketplace.v_users_by_role, marketplace.v_my_report_kpi, marketplace.v_my_report_by_category, marketplace.v_my_reports_monthly;
-- ไม่ลบสคีมา marketplace ในไฟล์นี้: ถ้ายังมีชื่อ marketplace ใน Exposed schemas แล้วสคีมาหายไป API ทั้งโปรเจกต์จะล่ม (PGRST002)
-- ถ้าอยากลบ: เอา marketplace ออกจาก Integrations > Data API > Settings > Exposed schemas แล้ว Save ก่อน จากนั้นค่อยรัน
--   DROP SCHEMA IF EXISTS marketplace;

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

-- สิทธิ์: เฉพาะคนที่ล็อกอินแล้ว (RLS ของตารางจริงกรองต่ออีกชั้น)
DO $$
DECLARE v text;
BEGIN
  FOREACH v IN ARRAY ARRAY['marketplace_v_report_kpi','marketplace_v_report_by_category','marketplace_v_reports_monthly',
                           'marketplace_v_tactic_summary','marketplace_v_sales_kpi','marketplace_v_sales_by_dataset',
                           'marketplace_v_sales_monthly','marketplace_v_users_by_role','marketplace_v_my_report_kpi',
                           'marketplace_v_my_report_by_category','marketplace_v_my_reports_monthly'] LOOP
    EXECUTE format('REVOKE ALL ON public.%I FROM anon', v);
    EXECUTE format('GRANT SELECT ON public.%I TO authenticated', v);
  END LOOP;
END $$;

-- ---------------------------------------------------------------- admin จัดการหมวดกลโกง (ชื่อ policy ขึ้นต้นด้วย marketplace_)
-- ให้ id สร้างเองได้ (ถ้าตารางสร้างแบบไม่มี serial) และเลื่อนตัวนับให้ต่อจาก id สูงสุด
DO $$
DECLARE seq text := pg_get_serial_sequence('public.scam_categories', 'id');
BEGIN
  IF seq IS NULL AND (SELECT column_default FROM information_schema.columns
                      WHERE table_schema = 'public' AND table_name = 'scam_categories' AND column_name = 'id') IS NULL THEN
    CREATE SEQUENCE IF NOT EXISTS public.scam_categories_id_seq OWNED BY public.scam_categories.id;
    ALTER TABLE public.scam_categories ALTER COLUMN id SET DEFAULT nextval('public.scam_categories_id_seq');
    seq := 'public.scam_categories_id_seq';
  END IF;
  IF seq IS NOT NULL THEN
    PERFORM setval(seq, greatest((SELECT coalesce(max(id), 0) FROM public.scam_categories), 1));
    EXECUTE format('GRANT USAGE, SELECT ON SEQUENCE %s TO authenticated', seq);
  END IF;
END $$;

ALTER TABLE public.scam_categories ENABLE ROW LEVEL SECURITY;
GRANT SELECT, INSERT, UPDATE, DELETE ON public.scam_categories TO authenticated;

DROP POLICY IF EXISTS scam_categories_admin_insert ON public.scam_categories;
DROP POLICY IF EXISTS marketplace_categories_admin_insert ON public.scam_categories;
CREATE POLICY marketplace_categories_admin_insert ON public.scam_categories
  FOR INSERT TO authenticated WITH CHECK (public.is_admin());
DROP POLICY IF EXISTS scam_categories_admin_update ON public.scam_categories;
DROP POLICY IF EXISTS marketplace_categories_admin_update ON public.scam_categories;
CREATE POLICY marketplace_categories_admin_update ON public.scam_categories
  FOR UPDATE TO authenticated USING (public.is_admin()) WITH CHECK (public.is_admin());
DROP POLICY IF EXISTS scam_categories_admin_delete ON public.scam_categories;
DROP POLICY IF EXISTS marketplace_categories_admin_delete ON public.scam_categories;
CREATE POLICY marketplace_categories_admin_delete ON public.scam_categories
  FOR DELETE TO authenticated USING (public.is_admin());
-- ทุกคนยังอ่านหมวดได้เหมือนเดิม (ถ้ามี policy อ่านอยู่แล้ว อันนี้ไม่ทำให้ซ้ำซ้อนผิด)
DROP POLICY IF EXISTS scam_categories_read_all ON public.scam_categories;
DROP POLICY IF EXISTS marketplace_categories_read_all ON public.scam_categories;
CREATE POLICY marketplace_categories_read_all ON public.scam_categories FOR SELECT USING (true);

-- ---------------------------------------------------------------- analyst/admin ลบชุดข้อมูลได้ (ครบ CRUD)
-- ลบได้เฉพาะชุดที่ยังไม่มีคนซื้อ (FK จาก purchases กันไว้อยู่แล้ว) หน้าเว็บลบเคสในชุดก่อนแล้วค่อยลบชุด
GRANT DELETE ON public.marketplace_datasets TO authenticated;
DROP POLICY IF EXISTS datasets_staff_delete ON public.marketplace_datasets;
DROP POLICY IF EXISTS marketplace_datasets_staff_delete ON public.marketplace_datasets;
CREATE POLICY marketplace_datasets_staff_delete ON public.marketplace_datasets
  FOR DELETE TO authenticated USING (public.app_role() IN ('analyst', 'admin'));

COMMIT;
NOTIFY pgrst, 'reload schema';

-- ---------------------------------------------------------------- ตรวจผล (ล็อกอินเป็น analyst/admin ในเว็บจะเห็นค่าจริง)
SELECT * FROM public.marketplace_v_report_kpi;
SELECT category_name, total_reports, verified, total_loss, avg_loss, max_loss, min_loss, sd_loss, datasets
FROM public.marketplace_v_report_by_category ORDER BY total_reports DESC;
SELECT * FROM public.marketplace_v_sales_kpi;
