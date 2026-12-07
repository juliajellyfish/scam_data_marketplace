-- =====================================================================
-- AIE313 : เปลี่ยนชื่อตารางของ Marketplace ให้ขึ้นต้นด้วย marketplace_
--   เพื่อแยกให้ออกว่าตารางไหนเป็นของ Marketplace ตารางไหนเป็นของเว็บเกม (อยู่ใน public เหมือนกัน)
--
--   เปลี่ยน (ของ Marketplace อย่างเดียว):
--     api_keys            -> marketplace_api_keys
--     company_chat_logs   -> marketplace_chat_logs
--     dataset_records     -> marketplace_dataset_records
--     dataset_reviews     -> marketplace_dataset_reviews
--     datasets            -> marketplace_datasets
--     download_logs       -> marketplace_download_logs
--     payments            -> marketplace_payments
--     purchases           -> marketplace_purchases
--     v_company_chat_conversations (view) -> marketplace_v_chat_conversations
--
--   ไม่แตะ (ใช้ร่วมกัน / ของเว็บเกม):
--     users, scam_categories, scam_reports, scam_evidences, warning_articles, chat_logs,
--     scam_scenarios, scenario_source_reports, simulation_chat_logs, simulation_results, v_risk_*, v_scenario_*, v_user_*
--
--   สิ่งที่ตามชื่อใหม่ให้เอง: ข้อมูลทุกแถว, FK, index, RLS policy, trigger, view ที่อ้างถึงตาราง
--   สิ่งที่ไฟล์นี้แก้ให้เพิ่ม: ฟังก์ชันใน public ที่เขียนชื่อตารางเดิมไว้ในโค้ด (เช่น get_dataset_rows)
--
-- ลำดับการรัน: marketplace_chat_agent_update.sql -> marketplace_form_update.sql
--               -> ไฟล์นี้ -> marketplace_dashboard_views.sql   (รันซ้ำได้)
-- หลังรัน: deploy Edge Function company-chat ใหม่ (โค้ดใช้ชื่อใหม่แล้ว)
-- =====================================================================
BEGIN;

-- ---------------------------------------------------------------- 1) เปลี่ยนชื่อตาราง
DO $$
DECLARE
  m text[] := ARRAY[
    'api_keys',          'marketplace_api_keys',
    'company_chat_logs', 'marketplace_chat_logs',
    'dataset_records',   'marketplace_dataset_records',
    'dataset_reviews',   'marketplace_dataset_reviews',
    'datasets',          'marketplace_datasets',
    'download_logs',     'marketplace_download_logs',
    'payments',          'marketplace_payments',
    'purchases',         'marketplace_purchases'];
  o text; n text; cnt bigint;
BEGIN
  FOR i IN 1 .. array_length(m, 1) / 2 LOOP
    o := m[i * 2 - 1]; n := m[i * 2];
    IF to_regclass('public.' || o) IS NULL THEN
      RAISE NOTICE '% : ไม่มีตารางชื่อเดิม (เปลี่ยนไปแล้ว) ข้าม', o; CONTINUE;
    END IF;
    -- ถ้ามีตารางชื่อใหม่อยู่แล้ว (เช่นเผลอรันไฟล์ chat ฉบับใหม่ก่อน) และว่างเปล่า => ลบตัวว่างทิ้ง
    IF to_regclass('public.' || n) IS NOT NULL THEN
      EXECUTE format('SELECT count(*) FROM public.%I', n) INTO cnt;
      IF cnt > 0 THEN
        RAISE EXCEPTION 'มีทั้ง public.% และ public.% และตารางใหม่มีข้อมูล % แถว ตรวจดูก่อน', o, n, cnt;
      END IF;
      EXECUTE format('DROP TABLE public.%I CASCADE', n);
    END IF;
    EXECUTE format('ALTER TABLE public.%I RENAME TO %I', o, n);
    RAISE NOTICE '% -> %', o, n;
  END LOOP;

  -- view ประวัติแชท
  IF to_regclass('public.v_company_chat_conversations') IS NOT NULL THEN
    DROP VIEW IF EXISTS public.marketplace_v_chat_conversations;
    ALTER VIEW public.v_company_chat_conversations RENAME TO marketplace_v_chat_conversations;
    RAISE NOTICE 'v_company_chat_conversations -> marketplace_v_chat_conversations';
  END IF;
END $$;

-- ---------------------------------------------------------------- 2) แก้ชื่อตารางในโค้ดของฟังก์ชัน
-- ฟังก์ชัน plpgsql/sql เก็บโค้ดเป็นข้อความ จึงไม่เปลี่ยนตามชื่อตารางเอง => สร้างใหม่ด้วยชื่อใหม่
-- (\m...\M = ทั้งคำเท่านั้น: dataset_id / marketplace_datasets จะไม่โดนแทน รันซ้ำได้)
DO $$
DECLARE
  m text[] := ARRAY[
    'v_company_chat_conversations', 'marketplace_v_chat_conversations',
    'company_chat_logs', 'marketplace_chat_logs',
    'api_keys',          'marketplace_api_keys',
    'dataset_records',   'marketplace_dataset_records',
    'dataset_reviews',   'marketplace_dataset_reviews',
    'datasets',          'marketplace_datasets',
    'download_logs',     'marketplace_download_logs',
    'payments',          'marketplace_payments',
    'purchases',         'marketplace_purchases'];
  f record; def text; nd text;
BEGIN
  FOR f IN
    SELECT p.oid
    FROM pg_proc p
    JOIN pg_namespace ns ON ns.oid = p.pronamespace
    JOIN pg_language l   ON l.oid = p.prolang
    WHERE ns.nspname = 'public' AND p.prokind IN ('f', 'p') AND l.lanname IN ('sql', 'plpgsql')
      AND NOT EXISTS (SELECT 1 FROM pg_depend d WHERE d.objid = p.oid AND d.deptype = 'e')   -- ข้ามฟังก์ชันของ extension
  LOOP
    def := pg_get_functiondef(f.oid); nd := def;
    FOR i IN 1 .. array_length(m, 1) / 2 LOOP
      nd := regexp_replace(nd, '\m' || m[i * 2 - 1] || '\M', m[i * 2], 'g');
    END LOOP;
    IF nd <> def THEN
      EXECUTE nd;
      RAISE NOTICE 'อัปเดตฟังก์ชัน %', f.oid::regprocedure;
    END IF;
  END LOOP;
END $$;

COMMIT;
NOTIFY pgrst, 'reload schema';

-- ---------------------------------------------------------------- ตรวจผล
-- ควรเห็น 8 ตาราง + 1 view ขึ้นต้นด้วย marketplace_ และไม่มีชื่อเดิมเหลือ
SELECT table_name, table_type FROM information_schema.tables
WHERE table_schema = 'public'
  AND (table_name LIKE 'marketplace\_%'
       OR table_name IN ('api_keys','company_chat_logs','dataset_records','dataset_reviews','datasets',
                         'download_logs','payments','purchases','v_company_chat_conversations'))
ORDER BY table_name;
