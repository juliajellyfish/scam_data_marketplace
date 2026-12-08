-- =====================================================================
-- marketplace_check.sql : อ่านอย่างเดียว ไม่แก้ข้อมูลอะไร
-- ส่วนที่ 1 นับจำนวนแถวแต่ละตาราง (ตารางหลักต้อง >= 30 แถว)
-- ส่วนที่ 2 สร้างคำสั่ง CREATE TABLE + Constraint จากโครงสร้างจริงในฐานข้อมูล
-- รันทีละส่วน (เลือกข้อความแล้วกด Run) แล้วคัดลอกผลไปใช้
-- =====================================================================

-- ส่วนที่ 1: จำนวนแถว
SELECT 'users' AS table_name, COUNT(*) AS row_count FROM public.users
UNION ALL SELECT 'scam_categories',             COUNT(*) FROM public.scam_categories
UNION ALL SELECT 'scam_reports',                COUNT(*) FROM public.scam_reports
UNION ALL SELECT 'scam_evidences',              COUNT(*) FROM public.scam_evidences
UNION ALL SELECT 'warning_articles',            COUNT(*) FROM public.warning_articles
UNION ALL SELECT 'marketplace_datasets',        COUNT(*) FROM public.marketplace_datasets
UNION ALL SELECT 'marketplace_dataset_records', COUNT(*) FROM public.marketplace_dataset_records
UNION ALL SELECT 'marketplace_purchases',       COUNT(*) FROM public.marketplace_purchases
UNION ALL SELECT 'marketplace_payments',        COUNT(*) FROM public.marketplace_payments
UNION ALL SELECT 'marketplace_dataset_reviews', COUNT(*) FROM public.marketplace_dataset_reviews
UNION ALL SELECT 'marketplace_download_logs',   COUNT(*) FROM public.marketplace_download_logs
UNION ALL SELECT 'marketplace_api_keys',        COUNT(*) FROM public.marketplace_api_keys
UNION ALL SELECT 'marketplace_chat_logs',       COUNT(*) FROM public.marketplace_chat_logs;

-- ส่วนที่ 2: DDL ของ 8 ตาราง marketplace_* (ได้ 1 แถว คอลัมน์ ddl ให้คัดลอกทั้งก้อน)
SELECT string_agg(ddl, E'\n\n' ORDER BY ord) AS ddl
FROM (
  SELECT t.ord,
         -- แยกคำ 'CREATE ' || 'TABLE' ไว้ เพื่อไม่ให้ SQL Editor เข้าใจผิดว่าคำสั่งนี้สร้างตาราง
         format('CREATE ' || 'TABLE' || E' IF NOT EXISTS public.%I (\n%s%s\n);',
           t.name,
           (SELECT string_agg(format('  %I %s%s%s', a.attname, format_type(a.atttypid, a.atttypmod),
                     CASE WHEN a.attidentity IN ('a','d') THEN ' GENERATED ' || CASE a.attidentity WHEN 'a' THEN 'ALWAYS' ELSE 'BY DEFAULT' END || ' AS IDENTITY' ELSE '' END,
                     COALESCE(' DEFAULT ' || pg_get_expr(d.adbin, d.adrelid), '')
                     || CASE WHEN a.attnotnull THEN ' NOT NULL' ELSE '' END), E',\n' ORDER BY a.attnum)
            FROM pg_attribute a LEFT JOIN pg_attrdef d ON d.adrelid = a.attrelid AND d.adnum = a.attnum
            WHERE a.attrelid = t.oid AND a.attnum > 0 AND NOT a.attisdropped),
           COALESCE((SELECT E',\n' || string_agg(format('  CONSTRAINT %I %s', c.conname, pg_get_constraintdef(c.oid)), E',\n'
                                         ORDER BY CASE c.contype WHEN 'p' THEN 1 WHEN 'u' THEN 2 WHEN 'c' THEN 3 ELSE 4 END, c.conname)
                     FROM pg_constraint c WHERE c.conrelid = t.oid AND c.contype IN ('p','u','c','f')), '')
         ) AS ddl
  FROM (SELECT x.ord, x.name, ('public.' || x.name)::regclass::oid AS oid
        FROM unnest(ARRAY['marketplace_datasets','marketplace_dataset_records','marketplace_purchases','marketplace_payments',
                          'marketplace_dataset_reviews','marketplace_download_logs','marketplace_api_keys','marketplace_chat_logs'])
             WITH ORDINALITY AS x(name, ord)) t
) s;
