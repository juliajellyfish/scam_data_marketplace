-- =====================================================================
-- marketplace_fill_to_30.sql : เติมตารางของ Marketplace ที่ยังมีไม่ถึง 30 แถว
--   marketplace_datasets         12 -> 30  (เพิ่ม 18 ชุด: ชุดวิจัย/เชิงพาณิชย์/ฉบับร่าง ในหมวดที่มีเคสจริง)
--   marketplace_dataset_records  ~27 -> 30+ (ชุดใหม่ได้เคส verified + ยินยอม ของหมวดเดียวกันอัตโนมัติ)
--   marketplace_api_keys         -> 30     (ลูกค้าหมุนเวียน key: มีทั้งที่ใช้งานและที่ยกเลิกแล้ว)
--   scam_evidences               15 -> 32  (หลักฐานของเคสที่ยังไม่มีไฟล์แนบ)
-- ไม่แตะ scam_categories (ตารางอ้างอิงที่ใช้ร่วมกับเกมของเพื่อน)
-- รันหลัง marketplace_data_fix.sql ได้ทั้งไฟล์ และรันซ้ำได้ (ไม่สร้างแถวซ้ำ)
-- =====================================================================
BEGIN;

-- ---------- marketplace_datasets +18 (ผู้สร้าง = admin หมุนตามลำดับ; ฐานข้อมูลเก่าที่ยังมี analyst ก็นับรวม) ----------
INSERT INTO marketplace_datasets (dataset_title, category_id, description, file_format, license_type, price,
                                  version, is_published, created_by, created_at)
SELECT v.title, c.id, v.description, v.file_format, v.license_type, v.price::numeric,
       v.version, v.is_published, a.id, v.created::timestamptz
FROM (VALUES
  (0, 'แก๊งคอลเซ็นเตอร์: ชุดวิจัย', 'แก๊งคอลเซ็นเตอร์แอบอ้างเจ้าหน้าที่รัฐ', 'บทสนทนาถอดความ ลบชื่อและเลขบัญชีผู้เสียหาย สำหรับงานวิจัย', 'CSV', 'research', '6000.00', 'v1.0', true, '2026-09-14 09:00:00+07'),
  (1, 'วิดีโอคอลแอบอ้างตำรวจ', 'แก๊งคอลเซ็นเตอร์แอบอ้างเจ้าหน้าที่รัฐ', 'ลักษณะฉาก ชุด และบทพูดในวิดีโอคอลปลอม', 'JSON', 'commercial', '14000.00', 'v1.0', true, '2026-09-16 10:00:00+07'),
  (2, 'ขนส่งปลอม: ชุดวิจัย', 'พัสดุตกค้าง/ขนส่งปลอม', 'ข้อความแจ้งพัสดุตกค้างพร้อมช่องทางที่ติดต่อ', 'CSV', 'research', '3500.00', 'v1.0', true, '2026-09-18 11:00:00+07'),
  (3, 'โดเมนขนส่งปลอม', 'พัสดุตกค้าง/ขนส่งปลอม', 'รายชื่อโดเมนและรูปแบบ URL ที่แอบอ้างบริษัทขนส่ง', 'JSON', 'commercial', '9500.00', 'v1.0', true, '2026-09-20 12:00:00+07'),
  (0, 'กลุ่ม LINE หุ้น VIP', 'หลอกลงทุน', 'ข้อความชวนเข้ากลุ่มและขั้นตอนดึงเงินเพิ่มของกลุ่มลงทุนปลอม', 'JSON', 'commercial', '16000.00', 'v1.0', true, '2026-09-22 13:00:00+07'),
  (1, 'โฆษณาเงินกู้ปลอมบนโซเชียล', 'เงินกู้ออนไลน์ปลอม', 'ข้อความโฆษณาและเงื่อนไขค่าธรรมเนียมล่วงหน้า', 'JSON', 'commercial', '7500.00', 'v1.0', true, '2026-09-24 14:00:00+07'),
  (2, 'เงินกู้ออนไลน์ปลอม (ฉบับร่าง)', 'เงินกู้ออนไลน์ปลอม', 'ฉบับปรับปรุงที่รอตรวจสอบคุณภาพ', 'CSV', 'research', '4500.00', 'v1.1-beta', false, '2026-09-26 15:00:00+07'),
  (3, 'ร้านค้าออนไลน์ปลอม', 'ซื้อขายสินค้าออนไลน์', 'ลักษณะเพจร้านปลอม ราคา และวิธีปิดเพจหลังได้เงิน', 'JSON', 'commercial', '6500.00', 'v1.0', true, '2026-09-28 16:00:00+07'),
  (0, 'ซื้อขายออนไลน์: ชุดวิจัย 2026', 'ซื้อขายสินค้าออนไลน์', 'เคสโอนเงินไม่ได้ของ แยกตามประเภทสินค้าและช่องทาง', 'CSV', 'research', '2500.00', 'v1.0', true, '2026-09-30 17:00:00+07'),
  (1, 'Romance Scam: ข้อความเปิดบทสนทนา', 'หลอกให้รักแล้วโอนเงิน', 'ข้อความทักครั้งแรกและโปรไฟล์ปลอมที่พบบ่อย', 'CSV', 'research', '7000.00', 'v1.0', true, '2026-10-02 09:00:00+07'),
  (2, 'Romance Scam ภาษาไทย (ฉบับร่าง)', 'หลอกให้รักแล้วโอนเงิน', 'ฉบับถัดไปที่เพิ่มเคสชวนลงทุนร่วมกัน', 'JSON', 'commercial', '15000.00', 'v1.1-beta', false, '2026-10-04 10:00:00+07'),
  (3, 'Task Scam: ชุดวิจัย', 'หลอกทำงานออนไลน์', 'ภารกิจและจำนวนเงินที่ถูกเรียกในแต่ละขั้น', 'CSV', 'research', '4000.00', 'v1.0', true, '2026-10-06 11:00:00+07'),
  (0, 'กลุ่ม Telegram หลอกทำงาน', 'หลอกทำงานออนไลน์', 'ข้อความในกลุ่มและสคริปต์ของแอดมินปลอม', 'JSON', 'commercial', '11000.00', 'v1.0', true, '2026-10-08 12:00:00+07'),
  (1, 'SMS ฟิชชิงภาษาไทย', 'SMS/ลิงก์ปลอมขโมยข้อมูล', 'ข้อความ SMS แอบอ้างธนาคารและหน่วยงาน สำหรับเทรนตัวกรอง SMS', 'CSV', 'commercial', '12000.00', 'v1.0', true, '2026-10-10 13:00:00+07'),
  (2, 'ฟิชชิง: ชุดวิจัย', 'SMS/ลิงก์ปลอมขโมยข้อมูล', 'ชุดย่อยของ URL ฟิชชิงสำหรับงานวิจัย', 'CSV', 'research', '5000.00', 'v1.0', true, '2026-10-12 14:00:00+07'),
  (3, 'แอปดูดเงิน: ชื่อแอปและสิทธิ์ที่ขอ', 'แอปดูดเงิน/รีโมตมือถือ', 'ชื่อแอปปลอมและสิทธิ์ที่ขอหลังติดตั้ง', 'CSV', 'research', '8000.00', 'v1.0', true, '2026-10-14 15:00:00+07'),
  (0, 'แอปดูดเงินและรีโมตมือถือ (ฉบับร่าง)', 'แอปดูดเงิน/รีโมตมือถือ', 'ฉบับถัดไปที่เพิ่มขั้นตอนหลังโอนเงินออก', 'JSON', 'commercial', '24000.00', 'v1.1-beta', false, '2026-10-16 16:00:00+07'),
  (1, 'บัญชีโซเชียลปลอม: เชิงพาณิชย์', 'แอบอ้างเป็นคนรู้จักยืมเงิน', 'ข้อความขอยืมเงินและเหตุผลที่อ้าง สำหรับระบบตรวจจับของธนาคาร', 'JSON', 'commercial', '6000.00', 'v1.0', true, '2026-10-18 17:00:00+07')
) AS v(pick, title, category, description, file_format, license_type, price, version, is_published, created)
JOIN LATERAL (SELECT id FROM scam_categories WHERE name = v.category ORDER BY id LIMIT 1) c ON true
JOIN LATERAL (SELECT id FROM users WHERE role IN ('admin', 'analyst') ORDER BY id
              OFFSET v.pick % GREATEST((SELECT COUNT(*) FROM users WHERE role IN ('admin', 'analyst')), 1) LIMIT 1) a ON true
WHERE NOT EXISTS (SELECT 1 FROM marketplace_datasets d WHERE d.dataset_title = v.title);

-- เติมเคส verified + ยินยอม ลงชุดข้อมูลหมวดเดียวกัน (ชุดใหม่จะได้เคสตรงนี้)
INSERT INTO marketplace_dataset_records (dataset_id, report_id, added_at)
SELECT d.dataset_id, r.report_id, GREATEST(d.created_at, r.created_at) + interval '1 day'
FROM marketplace_datasets d
JOIN scam_reports r ON r.category_id = d.category_id
WHERE r.status = 'verified' AND r.consent_to_share
ON CONFLICT DO NOTHING;

-- ---------- marketplace_api_keys เติมจนครบ 30 (sk_demo_11..30 เก็บเฉพาะ hash, ลูกค้าหมุนตามลำดับ, ทุก 3 อันถูกยกเลิก) ----------
--   ฐานข้อมูลจริงมี key ที่ลูกค้าสร้างจากหน้าเว็บอีก 1 อัน จึงใช้แค่ 11..29; ฐานข้อมูลใหม่จาก seed จะได้ 11..30
INSERT INTO marketplace_api_keys (user_id, key_prefix, key_hash, is_active, created_at, revoked_at)
SELECT u.id, 'sk_demo_' || n, encode(sha256(convert_to('demo-secret-' || n, 'UTF8')), 'hex'),
       n % 3 <> 0,
       '2026-09-05 10:00:00+07'::timestamptz + (n - 11) * interval '4 days',
       CASE WHEN n % 3 = 0 THEN '2026-09-05 10:00:00+07'::timestamptz + (n - 11) * interval '4 days' + interval '20 days' END
FROM generate_series(11, 30) AS n
JOIN LATERAL (SELECT id FROM users WHERE role = 'client' ORDER BY id
              OFFSET n % GREATEST((SELECT COUNT(*) FROM users WHERE role = 'client'), 1) LIMIT 1) u ON true
WHERE NOT EXISTS (SELECT 1 FROM marketplace_api_keys k WHERE k.key_prefix = 'sk_demo_' || n)
ORDER BY n
LIMIT (SELECT GREATEST(0, 30 - COUNT(*)) FROM marketplace_api_keys)
ON CONFLICT (key_hash) DO NOTHING;

-- ---------- scam_evidences: เติมให้เคสที่ยังไม่มีไฟล์แนบ จนรวมได้ 32 ----------
INSERT INTO scam_evidences (report_id, file_path, file_type, uploaded_at)
SELECT x.report_id,
       format('evidences/report-%s/%s', x.report_id, (ARRAY['screenshot.jpg', 'bank-slip.pdf', 'call-recording.m4a', 'chat-capture.jpg'])[x.rn % 4 + 1]),
       (ARRAY['image', 'pdf', 'audio', 'image'])[x.rn % 4 + 1],
       x.created_at + interval '2 hours'
FROM (SELECT r.report_id, r.created_at, row_number() OVER (ORDER BY r.report_id) AS rn
      FROM scam_reports r
      WHERE NOT EXISTS (SELECT 1 FROM scam_evidences e WHERE e.report_id = r.report_id)) x
ORDER BY x.report_id
LIMIT (SELECT GREATEST(0, 32 - COUNT(*)) FROM scam_evidences);

COMMIT;

-- ---------- ตรวจผล: ทุกแถวควร >= 30 ----------
SELECT 'marketplace_datasets' AS table_name, COUNT(*) FROM marketplace_datasets
UNION ALL SELECT 'marketplace_dataset_records', COUNT(*) FROM marketplace_dataset_records
UNION ALL SELECT 'marketplace_api_keys', COUNT(*) FROM marketplace_api_keys
UNION ALL SELECT 'scam_evidences', COUNT(*) FROM scam_evidences
UNION ALL SELECT 'datasets_without_cases', COUNT(*) FROM marketplace_datasets d
          WHERE NOT EXISTS (SELECT 1 FROM marketplace_dataset_records dr WHERE dr.dataset_id = d.dataset_id);
