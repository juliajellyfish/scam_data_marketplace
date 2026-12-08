# SQL Script : Scam Data Marketplace (AIE313)

ชุดไฟล์สำหรับสร้างฐานข้อมูลส่วนรายงานผู้เสียหาย + Data Marketplace ให้เหมือนฐานข้อมูลจริงบน Supabase ในรอบเดียว
(ตาราง, Constraint, ฟังก์ชัน, RLS, Views และข้อมูลจำลอง) ทุกไฟล์รันซ้ำได้ ข้อมูลไม่เบิ้ล

## ลำดับการรัน (Supabase > SQL Editor ทีละไฟล์)

| ลำดับ | ไฟล์ | เนื้อหา |
|---|---|---|
| 1 | `game_scam.sql` (ส่วนเว็บเกมของเพื่อน) | ตารางกลาง users, scam_categories, warning_articles และตารางเกม |
| 2 | `01_create_tables.sql` | 10 ตาราง + PK / FK / CHECK / UNIQUE / Index และคอลัมน์ที่เพิ่มใน users |
| 3 | `game_scam_update.sql` (ส่วนเว็บเกมของเพื่อน) | role, users.auth_id, scenario_source_reports |
| 4 | `02_functions_rls.sql` | ฟังก์ชัน 15 ตัว, trigger 5 ตัว, RLS และ policy ทุกตาราง |
| 5 | `03_views.sql` | 12 Views (`marketplace_v_*`) |
| 6 | `04_seed_data.sql` | ข้อมูลจำลอง |
| 7 | `analysis_queries.sql` | SQL วิเคราะห์ 19 คำสั่ง (Join / Aggregate / Grouping / Statistical) รันทีละคำสั่ง |

## ตาราง 10 ตาราง

`scam_reports`, `scam_evidences`, `marketplace_datasets`, `marketplace_dataset_records`, `marketplace_purchases`,
`marketplace_payments`, `marketplace_api_keys`, `marketplace_download_logs`, `marketplace_dataset_reviews`, `marketplace_chat_logs`

เชื่อมกับฐานข้อมูลของเพื่อนผ่าน `users(id)` และ `scam_categories(id)`

## จำนวนแถวหลังรัน 04_seed_data.sql

| ตาราง | แถว |
|---|---|
| users | 30 |
| scam_categories | 11 |
| scam_reports | 34 |
| scam_evidences | 32 |
| marketplace_datasets | 30 |
| marketplace_dataset_records | 61 |
| marketplace_purchases | 37 |
| marketplace_payments | 38 |
| marketplace_dataset_reviews | 30 |
| marketplace_api_keys | 30 |
| marketplace_download_logs | 30 |
| warning_articles | 45 |
| marketplace_chat_logs | 0 (เกิดจากการใช้แชทจริง) |

ฐานข้อมูลบนเว็บจริงมีแถวเพิ่มจากการใช้งาน (ผู้ใช้ที่สมัคร, คำสั่งซื้อ, รายงานจากแชท AI, ประวัติแชท) ข้อมูลจริงทั้งหมดอยู่ใน Dataset zip

## ไฟล์อื่นในโฟลเดอร์ `sql/`

ไฟล์ `sql/marketplace_*.sql` คือไฟล์ที่ใช้แก้ฐานข้อมูลจริงทีละขั้นระหว่างพัฒนา (เพิ่มคอลัมน์, เปลี่ยนชื่อตาราง, แก้ข้อมูล, เติมข้อมูลให้ครบ 30 แถว ฯลฯ)
ชุดในโฟลเดอร์นี้รวมผลสุดท้ายของทุกขั้นไว้แล้ว และทดสอบแล้วว่าได้ตาราง, constraint, index, ฟังก์ชัน, trigger, policy และ view เหมือนการรันไฟล์เดิมครบทุกขั้น
