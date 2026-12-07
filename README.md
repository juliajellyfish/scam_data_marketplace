# Scam เว็บฝั่งคลังข้อมูล / Marketplace (AIE313)

## โครงสร้างไฟล์
```
web/
├─ index.html            หน้าแรก เลือก "ฝึกรู้ทันมิจฉาชีพ" หรือ "คลังข้อมูล/Marketplace"
├─ login.html            เข้าสู่ระบบ (+ สมัครเป็นลูกค้าองค์กร) แล้วพาไปหน้าตาม users.role
├─ assets/
│  ├─ config.js          ★ ใส่ Supabase URL + anon key ตรงนี้ไฟล์เดียว
│  ├─ style.css          สี/ฟอนต์/หน้าตาทั้งเว็บ
│  ├─ app.js             เชื่อม Supabase, เช็ก role, เมนูด้านบน, ฟังก์ชันช่วย
│  ├─ fields.js          ช่องกรอกที่ใช้ร่วมกัน: เบอร์+รหัสประเทศ, ธนาคาร+เลขบัญชี, หมวด+อื่น ๆ, ความยินยอม
│  ├─ dash.js            แดชบอร์ด analyst/admin/surveyor: อ่าน SQL view, กราฟแท่ง, tooltip, กล่องยืนยัน SweetAlert2
│  └─ catalog.js         แคตตาล็อก (ใช้ร่วมกันหลายหน้า)
├─ company/
│  ├─ catalog.html       แคตตาล็อกชุดข้อมูล (ทุกคนดูได้ ไม่ต้องล็อกอิน)
│  ├─ surveyor.html      เจ้าหน้าที่ลงพื้นที่: บันทึกรายงาน, ดูรายงานของตัวเอง
│  ├─ analyst.html       นักวิเคราะห์: ตรวจรายงาน, จัดชุดข้อมูล, ยอดขาย, บทความ
│  ├─ chat.html          แชท AI (ทุก role ฝั่งคลังข้อมูล) ดู DEPLOY_CHAT.md
│  ├─ client.html        ลูกค้า: ซื้อ+จ่าย, ดูข้อมูล/ดาวน์โหลด CSV, รีวิว, API key
│  └─ admin.html         admin: ภาพรวม, เปลี่ยน role ผู้ใช้ (และเข้าได้ทุกหน้า)
├─ supabase/functions/company-chat/index.ts   Edge Function ของแชท AI
├─ sql/marketplace_chat_agent_update.sql   SQL เพิ่มสำหรับแชท: โหมด Agent + ตาราง marketplace_chat_logs (รันก่อน deploy แชท)
├─ sql/marketplace_form_update.sql         SQL เพิ่มสำหรับฟอร์ม: หมวด "อื่น ๆ", ธนาคาร, ตรวจเบอร์/เลขบัญชี, สมัครสมาชิก (รันต่อจากไฟล์บน)
├─ sql/marketplace_rename_tables.sql      เปลี่ยนชื่อ 8 ตารางของ Marketplace ให้ขึ้นต้นด้วย marketplace_ (แยกจากตารางของเว็บเกม)
├─ sql/marketplace_dashboard_views.sql     SQL view แดชบอร์ด marketplace_v_* (COUNT/SUM/AVG/MAX/MIN/STDDEV_POP) + สิทธิ์ admin จัดการหมวด + ลบชุดข้อมูล
└─ game/index.html       หน้าสำรอง "กำลังพัฒนา" ใช้เฉพาะตอนที่ยังไม่ได้ใส่ GAME_URL
```

## role ไปหน้าไหน
| role | คือใคร | ได้ role นี้มาอย่างไร | หลังล็อกอินไปที่ |
|---|---|---|---|
| client | คนซื้อข้อมูล (ลูกค้าองค์กร) | สมัครเองที่หน้า login เลือก "ลูกค้าองค์กร" ใช้ได้ทันที | company/client.html |
| surveyor | คนบอกข้อมูล (เจ้าหน้าที่ลงพื้นที่ บันทึกเคสจากผู้เสียหาย) | สมัครเลือก "เจ้าหน้าที่ลงพื้นที่" แล้ว admin อนุมัติ | company/surveyor.html |
| analyst | คนตรวจข้อมูลและจัดชุดข้อมูล | สมัครเลือก "นักวิเคราะห์" แล้ว admin อนุมัติ | company/analyst.html |
| admin | ผู้ดูแลระบบ | admin คนอื่นตั้งให้ในหน้าแอดมิน (สมัครเองไม่ได้) | company/admin.html (เข้าได้ทุกหน้า) |
| user | ประชาชนทั่วไป (ผู้เล่นเกม แจ้งเคสผ่านเกม = source_type user_shared) | สมัครที่เว็บเกมของเพื่อน | ใช้ที่เว็บเกม (GAME_URL) ฝั่งนี้ล็อกอินไม่ได้ |

- ตอนสมัคร เลือก role เองได้แค่ "ลูกค้าองค์กร" ส่วนเจ้าหน้าที่/นักวิเคราะห์เป็นการ "ส่งคำขอ":
  บัญชีจะเป็น role `user` + `requested_role` ไว้ก่อน แล้ว admin กดอนุมัติในหน้าแอดมิน (กล่อง "คำขอเป็นเจ้าหน้าที่")
- ฐานข้อมูลกันไว้อีกชั้น (trigger `guard_signup_user`): ถึงจะยิง API สมัครโดยใส่ role เป็น admin มาเอง ก็จะได้แค่ client
- ข้อมูลที่เก็บตอนสมัคร (ตาราง users): email, full_name (ชื่อผู้ติดต่อ), phone, company_name (ลูกค้าเท่านั้น), role, requested_role, auth_id, created_at

## วิธีเปิดใช้งาน
1. Supabase > Project Settings > API คัดลอก **Project URL** และ **anon public key**
2. เปิด `assets/config.js` แล้ววางแทน `YOUR_SUPABASE_URL` และ `YOUR_SUPABASE_ANON_KEY`
   (ห้ามใช้ service_role key ในหน้าเว็บ)
   (`GAME_URL` ตั้งเป็นเว็บเกมของเพื่อน https://scam-simulation.vercel.app/ ไว้แล้ว)
3. เปิดเว็บแบบ local server (แนะนำ เพราะการล็อกอินจะจำได้ถูกต้อง)
   - VS Code: ติดตั้งส่วนขยาย **Live Server** แล้วคลิกขวาที่ `index.html` > Open with Live Server
   - หรือเปิด Terminal ในโฟลเดอร์ `web` แล้วพิมพ์ `python3 -m http.server 8000` แล้วเข้า http://localhost:8000
4. รัน SQL ใน Supabase > SQL Editor ตามลำดับ: `sql/marketplace_chat_agent_update.sql` แล้ว `sql/marketplace_form_update.sql`
   แล้ว `sql/marketplace_rename_tables.sql` แล้ว `sql/marketplace_dashboard_views.sql`
   ตารางและ view ของ Marketplace ชื่อขึ้นต้นด้วย `marketplace_` ทั้งหมด (เช่น marketplace_datasets, marketplace_purchases, marketplace_v_report_kpi)
   ส่วนที่ไม่มีคำนำหน้าเป็นของเว็บเกม หรือใช้ร่วมกัน (users, scam_categories, scam_reports, scam_evidences ...)
   (ถ้ายังไม่รันไฟล์สุดท้าย แดชบอร์ดยังใช้ได้ แต่คำนวณในเบราว์เซอร์แทนและขึ้นแถบเตือนสีเหลือง)
5. ล็อกอินด้วยบัญชีทดสอบ (admin@example.com, analyst@example.com, client@example.com, julia@example.com = surveyor)

## หมายเหตุ
- สิทธิ์จริงคุมด้วย RLS ในไฟล์ `marketplace_rls_policies.sql` หน้าเว็บแค่ซ่อน/แสดงเมนูตาม role
- การจ่ายเงินเป็นแบบจำลอง: บันทึก marketplace_payments สถานะ success แล้ว trigger เปลี่ยนคำสั่งซื้อเป็น paid + license 1 ปี
- ลูกค้าดึงข้อมูลผ่าน RPC `get_dataset_rows` ซึ่งปิดข้อมูลผู้แจ้งไว้แล้ว
- ฟอนต์: เนื้อหาใช้ Anuphan (Google Fonts โหลดได้ทุกเครื่อง) หัวข้อใช้ 'DB Adman X' ถ้าเครื่องนั้นติดตั้งไว้ ไม่มีก็ใช้ Anuphan
- ฟอร์มรายงาน: เบอร์ไทยรับมือถือ 10 หลัก/เบอร์บ้าน 9 หลัก, เบอร์ต่างประเทศเลือกรหัสประเทศ, เลขบัญชีจำกัดหลักตามธนาคาร
  (ธนาคารทั่วไป 10 หลัก, ออมสิน/ธ.ก.ส./ธอส. 12 หลัก, พร้อมเพย์ 10/13/15 หลัก) ฐานข้อมูลตรวจซ้ำอีกชั้นด้วย trigger
- ความยินยอมของผู้เสียหายไม่ติ๊กไว้ให้ก่อน ต้องเลือก "ยินยอม" หรือ "ไม่ยินยอม" เอง (PDPA)
- แชท AI ต้อง deploy Edge Function ก่อน ดูขั้นตอนใน DEPLOY_CHAT.md
- ยังไม่มี: อัปโหลดไฟล์หลักฐาน (ต้องสร้าง Storage bucket ก่อน)
- เว็บเกมของเพื่อนอยู่คนละโดเมน จึงล็อกอินร่วมกันไม่ได้ (ผู้ใช้ต้องล็อกอินที่เว็บเพื่อนอีกรอบ)
  แต่ถ้าเว็บเพื่อนใช้ Supabase โปรเจกต์เดียวกัน อีเมล/รหัสผ่านเดียวกันใช้ได้ทั้งสองเว็บ
