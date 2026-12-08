-- =====================================================================
-- analysis_queries.sql : SQL วิเคราะห์ข้อมูล ส่วน Scam Data Marketplace
-- ฐานข้อมูล PostgreSQL บน Supabase (รันใน SQL Editor ได้ทีละคำสั่ง)
-- 4 กลุ่ม x 5 คำสั่ง = 20 คำสั่ง
--   กลุ่ม 1 Join | กลุ่ม 2 Aggregate | กลุ่ม 3 Grouping | กลุ่ม 4 Statistical/Mathematical
-- ทุกคำสั่งมี "คำถามทางธุรกิจ" กำกับ ส่วน "แปลความหมาย" ให้เขียนในรายงานจากผลที่ได้จริง
-- ตารางที่ใช้: users, scam_categories, scam_reports (ใช้ร่วมกับเว็บเกม)
--             marketplace_datasets, marketplace_purchases, marketplace_payments,
--             marketplace_dataset_reviews, marketplace_download_logs
-- =====================================================================


-- =====================================================================
-- กลุ่ม 1 : SQL Select Join Tables
-- =====================================================================

-- Q1.1 [INNER JOIN 4 ตาราง] รายการคำสั่งซื้อที่ชำระแล้ว: ใครซื้อชุดข้อมูลอะไร หมวดไหน ราคาเท่าไร
SELECT p.purchase_id,
       p.purchase_date::date        AS purchase_date,
       u.full_name                  AS client,
       d.dataset_title,
       c.name                       AS category,
       p.price_paid
FROM marketplace_purchases p
INNER JOIN users                 u ON u.id          = p.client_user_id
INNER JOIN marketplace_datasets  d ON d.dataset_id  = p.dataset_id
INNER JOIN scam_categories       c ON c.id          = d.category_id
WHERE p.status = 'paid'
ORDER BY p.purchase_date DESC;

-- Q1.2 [INNER JOIN 3 ตาราง] เคสที่ยืนยันแล้วและเสียหายเกิน 10,000 บาท ใครเป็นผู้บันทึก หมวดอะไร
SELECT r.report_id,
       r.incident_date::date        AS incident_date,
       c.name                       AS category,
       u.full_name                  AS recorded_by,
       u.role,
       r.loss_amount
FROM scam_reports r
INNER JOIN scam_categories c ON c.id = r.category_id
INNER JOIN users           u ON u.id = r.user_id
WHERE r.status = 'verified' AND r.loss_amount > 10000
ORDER BY r.loss_amount DESC;

-- Q1.3 [INNER JOIN 3 ตาราง] ลูกค้าจ่ายเงินด้วยช่องทางไหน สำหรับชุดข้อมูลใด
SELECT pay.purchase_id,
       d.dataset_title,
       pay.method,
       pay.amount,
       pay.status                   AS payment_status
FROM marketplace_payments  pay
INNER JOIN marketplace_purchases p ON p.purchase_id = pay.purchase_id
INNER JOIN marketplace_datasets  d ON d.dataset_id  = p.dataset_id
ORDER BY pay.amount DESC;

-- Q1.4 [INNER JOIN 3 ตาราง] รีวิวที่ให้คะแนนต่ำ (<= 3) อยู่ที่ชุดข้อมูลไหน ใครรีวิว เพื่อนำไปปรับปรุง
SELECT d.dataset_title,
       u.full_name                  AS reviewer,
       rv.rating,
       rv.comment,
       rv.created_at::date          AS review_date
FROM marketplace_dataset_reviews rv
INNER JOIN marketplace_datasets d ON d.dataset_id = rv.dataset_id
INNER JOIN users                u ON u.id         = rv.user_id
WHERE rv.rating <= 3
ORDER BY rv.rating, rv.created_at DESC;

-- Q1.5 [INNER JOIN 4 ตาราง] ประวัติการดาวน์โหลด/เรียก API ของลูกค้าแต่ละคน
SELECT u.full_name                  AS client,
       d.dataset_title,
       dl.access_type,
       dl.rows_returned,
       dl.accessed_at
FROM marketplace_download_logs dl
INNER JOIN marketplace_purchases p ON p.purchase_id = dl.purchase_id
INNER JOIN marketplace_datasets  d ON d.dataset_id  = p.dataset_id
INNER JOIN users                 u ON u.id          = p.client_user_id
ORDER BY dl.accessed_at DESC;


-- =====================================================================
-- กลุ่ม 2 : SQL Aggregate Functions
-- (ครบ COUNT(*), COUNT(DISTINCT), SUM, AVG, MIN, MAX / ร่วมกับ JOIN / ร่วมกับ CASE WHEN)
-- =====================================================================

-- Q2.1 [COUNT(*), COUNT(DISTINCT), SUM, AVG, MIN, MAX] ภาพรวมความเสียหายจากเคสที่ยืนยันแล้ว
SELECT COUNT(*)                         AS verified_reports,
       COUNT(DISTINCT category_id)      AS categories_found,
       COUNT(DISTINCT user_id)          AS recorders,
       SUM(loss_amount)                 AS total_loss,
       ROUND(AVG(loss_amount), 2)       AS avg_loss,
       MIN(loss_amount)                 AS min_loss,
       MAX(loss_amount)                 AS max_loss
FROM scam_reports
WHERE status = 'verified';

-- Q2.2 [Aggregate + JOIN] ยอดขายแยกตามหมวดกลโกง: หมวดไหนทำรายได้มากที่สุด
SELECT c.name                               AS category,
       COUNT(p.purchase_id)                 AS orders,
       COUNT(DISTINCT p.client_user_id)     AS clients,
       SUM(p.price_paid)                    AS revenue,
       ROUND(AVG(p.price_paid), 2)          AS avg_order
FROM marketplace_purchases p
INNER JOIN marketplace_datasets d ON d.dataset_id = p.dataset_id
INNER JOIN scam_categories      c ON c.id         = d.category_id
WHERE p.status = 'paid'
GROUP BY c.name
ORDER BY revenue DESC;

-- Q2.3 [Aggregate + CASE WHEN] จำนวนรายงานแยกตามสถานะในแถวเดียว ต่อหมวด (งานค้างตรวจอยู่หมวดไหน)
SELECT c.name                                                           AS category,
       COUNT(*)                                                         AS total,
       SUM(CASE WHEN r.status = 'pending'  THEN 1 ELSE 0 END)           AS pending,
       SUM(CASE WHEN r.status = 'verified' THEN 1 ELSE 0 END)           AS verified,
       SUM(CASE WHEN r.status = 'rejected' THEN 1 ELSE 0 END)           AS rejected,
       SUM(CASE WHEN r.status = 'verified' THEN r.loss_amount ELSE 0 END) AS verified_loss
FROM scam_reports r
INNER JOIN scam_categories c ON c.id = r.category_id
GROUP BY c.name
ORDER BY pending DESC, total DESC;

-- Q2.4 [Aggregate + CASE WHEN] ระดับความเสียหาย: เคสเล็ก/กลาง/ใหญ่ มีกี่เคส รวมเท่าไร
SELECT CASE WHEN loss_amount = 0        THEN '0 ไม่เสียเงิน'
            WHEN loss_amount < 5000     THEN '1 น้อยกว่า 5,000'
            WHEN loss_amount < 50000    THEN '2 5,000 - 49,999'
            ELSE                             '3 50,000 ขึ้นไป' END AS loss_level,
       COUNT(*)                          AS reports,
       SUM(loss_amount)                  AS total_loss,
       ROUND(AVG(loss_amount), 2)        AS avg_loss
FROM scam_reports
WHERE status <> 'rejected'
GROUP BY 1
ORDER BY 1;

-- Q2.5 [COUNT DISTINCT + SUM/MIN/MAX] ช่องทางชำระเงินที่ลูกค้าใช้ และยอดชำระสำเร็จ
SELECT method,
       COUNT(*)                                                  AS payments,
       COUNT(DISTINCT purchase_id)                               AS orders,
       SUM(CASE WHEN status = 'success' THEN amount ELSE 0 END)  AS success_amount,
       MIN(amount)                                               AS min_amount,
       MAX(amount)                                               AS max_amount
FROM marketplace_payments
GROUP BY method
ORDER BY success_amount DESC;


-- =====================================================================
-- กลุ่ม 3 : SQL Grouping Functions
-- (GROUP BY หลายคอลัมน์ / HAVING / ฟังก์ชันที่มี ORDER BY / ROLLUP)
-- =====================================================================

-- Q3.1 [GROUP BY 2 คอลัมน์] จำนวนและความเสียหายแยกตาม หมวด x ที่มาของรายงาน (แจ้งเอง/ลงพื้นที่)
SELECT c.name                       AS category,
       r.source_type,
       COUNT(*)                     AS reports,
       SUM(r.loss_amount)           AS total_loss
FROM scam_reports r
INNER JOIN scam_categories c ON c.id = r.category_id
GROUP BY c.name, r.source_type
ORDER BY c.name, r.source_type;

-- Q3.2 [HAVING] หมวดที่มีเคสยืนยันแล้วอย่างน้อย 3 เคส และค่าเสียหายเฉลี่ยเกิน 5,000 บาท (หมวดที่ควรทำชุดข้อมูลขาย)
SELECT c.name                       AS category,
       COUNT(*)                     AS verified_reports,
       ROUND(AVG(r.loss_amount), 2) AS avg_loss
FROM scam_reports r
INNER JOIN scam_categories c ON c.id = r.category_id
WHERE r.status = 'verified'
GROUP BY c.name
HAVING COUNT(*) >= 3 AND AVG(r.loss_amount) > 5000
ORDER BY avg_loss DESC;

-- Q3.3 [SUM() OVER (ORDER BY ...)] รายได้รายเดือน และยอดสะสม (running total) กับเดือนที่ขายได้สูงสุดจนถึงเดือนนั้น
SELECT month,
       revenue,
       SUM(revenue) OVER (ORDER BY month)  AS cumulative_revenue,
       MAX(revenue) OVER (ORDER BY month)  AS best_month_so_far,
       MIN(revenue) OVER (ORDER BY month)  AS worst_month_so_far
FROM (SELECT to_char(date_trunc('month', purchase_date), 'YYYY-MM') AS month,
             SUM(price_paid) AS revenue
      FROM marketplace_purchases
      WHERE status = 'paid'
      GROUP BY 1) m
ORDER BY month;

-- Q3.4 [STRING_AGG(... ORDER BY ...)] ในแต่ละหมวด มีชุดข้อมูลอะไรบ้าง เรียงจากราคาแพงไปถูก
SELECT c.name                                                      AS category,
       COUNT(d.dataset_id)                                         AS datasets,
       STRING_AGG(d.dataset_title, ', ' ORDER BY d.price DESC)     AS datasets_by_price,
       MAX(d.price)                                                AS max_price,
       MIN(d.price)                                                AS min_price
FROM scam_categories c
INNER JOIN marketplace_datasets d ON d.category_id = c.id
GROUP BY c.name
ORDER BY datasets DESC;

-- Q3.5 [GROUP BY ROLLUP] ยอดขายแยก หมวด x ชุดข้อมูล พร้อมยอดรวมย่อยของหมวด และยอดรวมทั้งหมด
SELECT COALESCE(c.name, '== รวมทั้งหมด ==')          AS category,
       COALESCE(d.dataset_title, '-- รวมหมวด --')   AS dataset,
       COUNT(*)                                     AS orders,
       SUM(p.price_paid)                            AS revenue
FROM marketplace_purchases p
INNER JOIN marketplace_datasets d ON d.dataset_id = p.dataset_id
INNER JOIN scam_categories      c ON c.id         = d.category_id
WHERE p.status = 'paid'
GROUP BY ROLLUP (c.name, d.dataset_title)
ORDER BY c.name NULLS LAST, d.dataset_title NULLS LAST;


-- =====================================================================
-- กลุ่ม 4 : Statistical and Mathematical Functions
-- (STDDEV, VARIANCE, MODE(), PERCENTILE_CONT, CORR, ROUND, ABS)
-- =====================================================================

-- Q4.1 [STDDEV_SAMP, VARIANCE] ความเสียหายแต่ละหมวดแกว่งแค่ไหน (CV = SD/ค่าเฉลี่ย ยิ่งสูงยิ่งไม่สม่ำเสมอ)
SELECT c.name                                         AS category,
       COUNT(*)                                       AS n,
       ROUND(AVG(r.loss_amount), 2)                   AS mean_loss,
       ROUND(STDDEV_SAMP(r.loss_amount), 2)           AS sd_loss,
       ROUND(VARIANCE(r.loss_amount), 2)              AS var_loss,
       ROUND(STDDEV_SAMP(r.loss_amount) / NULLIF(AVG(r.loss_amount), 0) * 100, 2) AS cv_percent
FROM scam_reports r
INNER JOIN scam_categories c ON c.id = r.category_id
WHERE r.status <> 'rejected'
GROUP BY c.name
HAVING COUNT(*) >= 2
ORDER BY cv_percent DESC NULLS LAST;

-- Q4.2 [PERCENTILE_CONT] ควอร์ไทล์ของความเสียหาย: ค่ากลาง (median) ต่างจากค่าเฉลี่ยมากไหม (มีเคสสุดโต่งดึงค่าเฉลี่ยหรือเปล่า)
SELECT ROUND(AVG(loss_amount), 2)                                                     AS mean_loss,
       PERCENTILE_CONT(0.25) WITHIN GROUP (ORDER BY loss_amount)                      AS q1,
       PERCENTILE_CONT(0.50) WITHIN GROUP (ORDER BY loss_amount)                      AS median,
       PERCENTILE_CONT(0.75) WITHIN GROUP (ORDER BY loss_amount)                      AS q3,
       PERCENTILE_CONT(0.75) WITHIN GROUP (ORDER BY loss_amount)
     - PERCENTILE_CONT(0.25) WITHIN GROUP (ORDER BY loss_amount)                      AS iqr
FROM scam_reports
WHERE status <> 'rejected';

-- Q4.3 [MODE()] กลวิธีที่พบบ่อยที่สุดของแต่ละหมวด และช่องทางชำระเงินยอดนิยม
SELECT c.name                                          AS category,
       COUNT(*)                                        AS tactic_mentions,
       MODE() WITHIN GROUP (ORDER BY t.tactic)         AS most_common_tactic
FROM scam_reports r
CROSS JOIN LATERAL unnest(r.tactics) AS t(tactic)
INNER JOIN scam_categories c ON c.id = r.category_id
GROUP BY c.name
ORDER BY tactic_mentions DESC;

SELECT MODE() WITHIN GROUP (ORDER BY method)  AS most_used_payment_method,
       COUNT(*)                               AS payments
FROM marketplace_payments;

-- Q4.4 [Z-score, ABS, ROUND] เคสไหนเสียหายสูงผิดปกติเมื่อเทียบกับหมวดเดียวกัน (|z| > 2 = ค่าผิดปกติ)
SELECT report_id, category, loss_amount, z_score
FROM (SELECT r.report_id,
             c.name AS category,
             r.loss_amount,
             ROUND((r.loss_amount - AVG(r.loss_amount) OVER w)
                   / NULLIF(STDDEV_POP(r.loss_amount) OVER w, 0), 2) AS z_score
      FROM scam_reports r
      INNER JOIN scam_categories c ON c.id = r.category_id
      WHERE r.status <> 'rejected'
      WINDOW w AS (PARTITION BY r.category_id)) z
WHERE ABS(z_score) > 2
ORDER BY ABS(z_score) DESC;

-- Q4.5 [CORR, ROUND, เปอร์เซ็นต์] ราคาชุดข้อมูลสัมพันธ์กับยอดขายไหม และแต่ละชุดคิดเป็นกี่ % ของรายได้
SELECT ROUND(CORR(price, orders)::numeric, 3)        AS corr_price_vs_orders,
       ROUND(CORR(avg_rating, orders)::numeric, 3)   AS corr_rating_vs_orders
FROM (SELECT d.dataset_id, d.price,
             COUNT(p.purchase_id)                                         AS orders,
             (SELECT AVG(rating) FROM marketplace_dataset_reviews rv
              WHERE rv.dataset_id = d.dataset_id)                         AS avg_rating
      FROM marketplace_datasets d
      LEFT JOIN marketplace_purchases p ON p.dataset_id = d.dataset_id AND p.status = 'paid'
      GROUP BY d.dataset_id, d.price) s;

SELECT d.dataset_title,
       SUM(p.price_paid)                                                       AS revenue,
       ROUND(100.0 * SUM(p.price_paid) / SUM(SUM(p.price_paid)) OVER (), 2)    AS revenue_share_pct
FROM marketplace_purchases p
INNER JOIN marketplace_datasets d ON d.dataset_id = p.dataset_id
WHERE p.status = 'paid'
GROUP BY d.dataset_title
ORDER BY revenue DESC;
