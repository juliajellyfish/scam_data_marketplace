-- =====================================================================
-- marketplace_data_fix.sql : แก้ความไม่สอดคล้องของข้อมูลจำลอง (จากผลทดสอบ 8 ธ.ค. 2569)
--   D2) ชุดข้อมูลที่เผยแพร่และขายแล้วแต่ไม่มีเคส -> เพิ่มรายงานที่ verified + ยินยอม แล้วเติม dataset_records
--   D4) scam_reports.tactics ว่างเกือบทั้งหมด -> ใส่รูปแบบกลโกงตามหมวด
--   D3) download_logs.rows_returned เกินจำนวนเคสจริง -> ปรับให้เท่ากับจำนวนเคสในชุดข้อมูล
--   D5) คอมเมนต์รีวิวไม่ตรงกับชุดข้อมูล -> แก้ข้อความ
-- รันใน Supabase SQL Editor ได้ทั้งไฟล์ รันซ้ำได้ (ไม่สร้างแถวซ้ำ)
-- รันหลัง marketplace_seed_data.sql / marketplace_form_update.sql
-- =====================================================================
BEGIN;

-- ---------- D2: รายงานใหม่ในหมวดที่ยังไม่มีเคสที่นำไปขายได้ ----------
INSERT INTO scam_reports (user_id, category_id, scammer_phone, scammer_account_no, scammer_bank, incident_date,
                          description, loss_amount, status, source_type, consent_to_share, consent_at, created_at, tactics)
SELECT u.id, c.id, v.phone, v.account, v.bank, v.incident::timestamptz, v.description, v.loss::numeric,
       'verified', v.source_type, true, v.created::timestamptz, v.created::timestamptz, v.tactics
FROM (VALUES
  ('surveyor', 0, 'หลอกให้รักแล้วโอนเงิน', NULL, '0123456789', 'KBANK', '2026-09-02 20:00:00+07',
   'ลงพื้นที่สัมภาษณ์ผู้เสียหาย คุยกับชายอ้างเป็นวิศวกรแท่นขุดเจาะน้ำมันผ่าน Facebook 2 เดือน ขอยืมเงินค่ารักษาพยาบาลฉุกเฉิน', '65000.00', 'field_survey', '2026-09-05 10:00:00+07',
   ARRAY['สร้างโปรไฟล์ปลอม', 'สร้างความสัมพันธ์ระยะยาว', 'อ้างเหตุฉุกเฉินขอเงิน', 'เลี่ยงวิดีโอคอล']),
  ('user', 0, 'หลอกให้รักแล้วโอนเงิน', '0640001234', NULL, NULL, '2026-09-18 21:00:00+07',
   'รู้จักกันในแอปหาคู่ อีกฝ่ายอ้างว่าจะบินมาหาแต่ติดด่านศุลกากร ให้โอนค่าปรับผ่านบัญชีของ "เจ้าหน้าที่"', '38000.00', 'user_shared', '2026-09-20 09:00:00+07',
   ARRAY['สร้างโปรไฟล์ปลอม', 'อ้างติดด่านศุลกากร', 'ให้โอนเงินก่อน', 'เร่งให้ตัดสินใจทันที']),
  ('surveyor', 1, 'แอบอ้างเป็นคนรู้จักยืมเงิน', NULL, '0234567891', 'SCB', '2026-10-15 18:00:00+07',
   'ลงพื้นที่ชุมชน ผู้เสียหายได้ข้อความจาก LINE ที่ใช้รูปและชื่อของลูกชาย ขอยืมเงินค่าเทอมด่วน บอกว่าโทรศัพท์เสียโทรไม่ได้', '12000.00', 'field_survey', '2026-10-17 11:00:00+07',
   ARRAY['ปลอมบัญชีคนรู้จัก', 'อ้างเหตุฉุกเฉินขอเงิน', 'อ้างว่าโทรไม่ได้', 'เร่งให้ตัดสินใจทันที']),
  ('user', 1, 'แอบอ้างเป็นคนรู้จักยืมเงิน', NULL, '0345678912', 'KTB', '2026-11-03 13:00:00+07',
   'Facebook ของหัวหน้าที่ทำงานถูกแฮก ทักมาขอให้โอนเงินสำรองจ่ายค่าของให้ลูกค้าก่อน จะคืนพรุ่งนี้', '9500.00', 'user_shared', '2026-11-04 08:00:00+07',
   ARRAY['ปลอมบัญชีคนรู้จัก', 'สัญญาว่าจะคืนเงิน', 'ให้โอนเงินก่อน'])
) AS v(role, pick, category, phone, account, bank, incident, description, loss, source_type, created, tactics)
JOIN LATERAL (SELECT id FROM users WHERE role = v.role ORDER BY id OFFSET v.pick LIMIT 1) u ON true
JOIN LATERAL (SELECT id FROM scam_categories WHERE name = v.category ORDER BY id LIMIT 1) c ON true
WHERE NOT EXISTS (SELECT 1 FROM scam_reports r WHERE r.description = v.description);

-- เติมเคสที่ verified + ยินยอม ลงชุดข้อมูลหมวดเดียวกัน (ตรรกะเดียวกับ seed ข้อ 6)
INSERT INTO marketplace_dataset_records (dataset_id, report_id, added_at)
SELECT d.dataset_id, r.report_id, GREATEST(d.created_at, r.created_at) + interval '1 day'
FROM marketplace_datasets d
JOIN scam_reports r ON r.category_id = d.category_id
WHERE r.status = 'verified' AND r.consent_to_share
ON CONFLICT DO NOTHING;

-- ---------- D4: tactics ตามหมวด (เฉพาะแถวที่ยังว่าง) ----------
-- ทุกเคสได้รูปแบบหลักของหมวด + รูปแบบรองอีก 1-2 ข้อ หมุนตาม report_id ให้กระจายตัว
UPDATE scam_reports r
SET tactics = ARRAY[t.arr[1], t.arr[2 + (r.report_id % 3)::int]]
              || CASE WHEN r.report_id % 2 = 0 THEN ARRAY['เร่งให้ตัดสินใจทันที'] ELSE ARRAY[]::text[] END
FROM scam_categories c
JOIN (VALUES
  ('แก๊งคอลเซ็นเตอร์แอบอ้างเจ้าหน้าที่รัฐ', ARRAY['แอบอ้างเจ้าหน้าที่รัฐ', 'ข่มขู่ว่าพัวพันคดี', 'ให้โอนเงินไปตรวจสอบ', 'วิดีโอคอลในชุดเจ้าหน้าที่']),
  ('พัสดุตกค้าง/ขนส่งปลอม',               ARRAY['แอบอ้างบริษัทขนส่ง', 'ส่งลิงก์ชำระค่าจัดส่ง', 'อ้างพัสดุผิดกฎหมาย', 'ขอข้อมูลบัตรประชาชน']),
  ('หลอกลงทุน',                           ARRAY['อ้างผลตอบแทนสูงผิดปกติ', 'ให้ถอนกำไรได้ช่วงแรก', 'ชวนเข้ากลุ่ม LINE VIP', 'เรียกภาษีก่อนถอนเงิน']),
  ('เงินกู้ออนไลน์ปลอม',                  ARRAY['อนุมัติง่ายไม่ต้องค้ำ', 'เรียกค่าธรรมเนียมล่วงหน้า', 'อ้างเลขบัญชีผิดต้องจ่ายค่าแก้ไข', 'โฆษณาผ่านโซเชียล']),
  ('ซื้อขายสินค้าออนไลน์',                ARRAY['ขายราคาถูกกว่าตลาด', 'ให้โอนเงินก่อน', 'ปิดเพจหลังได้เงิน', 'ใช้รูปสินค้าจากร้านอื่น']),
  ('หลอกให้รักแล้วโอนเงิน',               ARRAY['สร้างโปรไฟล์ปลอม', 'สร้างความสัมพันธ์ระยะยาว', 'อ้างเหตุฉุกเฉินขอเงิน', 'ชวนลงทุนร่วมกัน']),
  ('หลอกทำงานออนไลน์',                    ARRAY['จ้างทำภารกิจง่าย ๆ', 'จ่ายค่าคอมช่วงแรก', 'ให้โอนเงินเพื่อปลดล็อกค่าคอม', 'ชวนเข้ากลุ่ม Telegram']),
  ('SMS/ลิงก์ปลอมขโมยข้อมูล',             ARRAY['ส่งลิงก์เว็บปลอม', 'แอบอ้างธนาคาร', 'ขอรหัส OTP', 'อ้างบัญชีถูกระงับ']),
  ('แอปดูดเงิน/รีโมตมือถือ',              ARRAY['ให้ติดตั้งแอปนอก Store', 'ขอสิทธิ์ควบคุมเครื่อง', 'แอบอ้างหน่วยงานรัฐ', 'โอนเงินออกตอนกลางคืน']),
  ('แอบอ้างเป็นคนรู้จักยืมเงิน',          ARRAY['ปลอมบัญชีคนรู้จัก', 'อ้างเหตุฉุกเฉินขอเงิน', 'อ้างว่าโทรไม่ได้', 'สัญญาว่าจะคืนเงิน'])
) AS t(name, arr) ON t.name = c.name
WHERE c.id = r.category_id
  AND (r.tactics IS NULL OR cardinality(r.tactics) = 0);

-- ---------- D3: rows_returned = จำนวนเคสจริงในชุดข้อมูลที่ซื้อ ----------
UPDATE marketplace_download_logs l
SET rows_returned = x.n
FROM (SELECT p.purchase_id, COUNT(dr.report_id)::int AS n
      FROM marketplace_purchases p
      LEFT JOIN marketplace_dataset_records dr ON dr.dataset_id = p.dataset_id
      GROUP BY p.purchase_id) x
WHERE x.purchase_id = l.purchase_id AND l.rows_returned <> x.n;

-- ---------- D5: คอมเมนต์รีวิวที่ไม่ตรงกับชุดข้อมูล ----------
UPDATE marketplace_dataset_reviews rv
SET comment = v.new_comment
FROM (VALUES
  ('หลอกลงทุน: ข้อมูลวิจัย',      'ช่วยให้โมเดลตรวจจับ SMS ปลอมแม่นขึ้นมาก', 'ข้อมูลตรงหัวข้อ แต่จำนวนเคสยังน้อยสำหรับงานวิจัย'),
  ('รูปแบบการหลอกลงทุนออนไลน์',   'ช่วยให้โมเดลตรวจจับ SMS ปลอมแม่นขึ้นมาก', 'มุกชวนลงทุนครบ แต่อยากให้มีช่วงเวลาที่พบเพิ่ม'),
  ('SMS และลิงก์ขนส่งปลอม',       'รูปแบบไฟล์ JSON ใช้งานง่าย',             'ไฟล์ CSV นำเข้าระบบกรอง SMS ได้ทันที'),
  ('การโกงซื้อขายออนไลน์',        'รูปแบบไฟล์ JSON ใช้งานง่าย',             'ไฟล์ CSV เปิดใน Excel วิเคราะห์ต่อได้ง่าย')
) AS v(dataset_title, old_comment, new_comment)
JOIN marketplace_datasets d ON d.dataset_title = v.dataset_title
WHERE rv.dataset_id = d.dataset_id AND rv.comment = v.old_comment;

COMMIT;

-- ---------- ตรวจผล ----------
-- ทุกชุดที่เผยแพร่ควรมีเคส > 0, rows_returned ไม่เกินจำนวนเคส, tactics ว่างควรเป็น 0
SELECT d.dataset_title, d.is_published, COUNT(dr.report_id) AS cases
FROM marketplace_datasets d LEFT JOIN marketplace_dataset_records dr ON dr.dataset_id = d.dataset_id
GROUP BY d.dataset_id, d.dataset_title, d.is_published ORDER BY cases, d.dataset_title;

SELECT (SELECT COUNT(*) FROM scam_reports WHERE tactics IS NULL OR cardinality(tactics) = 0) AS reports_without_tactics,
       (SELECT MAX(rows_returned) FROM marketplace_download_logs)                           AS max_rows_returned,
       (SELECT COUNT(*) FROM marketplace_v_tactic_summary)                                  AS tactic_kinds;
