# Scam: คลังข้อมูลกลโกง (Data Marketplace) + ล็อกอินกลาง (AIE313)

## ลิงก์
| | |
|---|---|
| เว็บคลังข้อมูล / Marketplace (repo นี้) | https://scamdatamarketplace.vercel.app/ |
| เว็บเกมจำลองสถานการณ์ (ส่วนของเพื่อน) | https://scam-simulation.vercel.app/ |
| repo นี้ | https://github.com/julia62729826/scam_data_marketplace |

ทั้งสองเว็บใช้ Supabase โปรเจกต์เดียวกัน ล็อกอินที่เว็บนี้ที่เดียว แล้วส่ง session ต่อไปเว็บเกม (ดูหัวข้อ "ล็อกอินกลาง")

## LLM ที่ใช้
- **Gemini `gemini-3.5-flash-lite`** เรียกผ่าน endpoint แบบ OpenAI-compatible
  (`https://generativelanguage.googleapis.com/v1beta/openai/chat/completions`)
- **วิธี A: Tool / Function Calling**: LLM เลือก Tool เอง แล้ว Tool ดึงข้อมูลจาก Supabase ด้วย JWT ของคนที่ล็อกอิน (จึงติด RLS ตามสิทธิ์จริง)
  - คำตอบแนบ "หลักฐาน": ชื่อ Tool, SQL ที่เทียบเท่า และตารางผลลัพธ์
  - Tool ที่แก้ข้อมูลต้องให้ผู้ใช้กดยืนยันก่อน
- โค้ด: `supabase/functions/company-chat/index.ts` ส่วนวิธี deploy และ Tool ของแต่ละ role ดูใน `DEPLOY_CHAT.md`

## เรื่อง API key (ใน repo ไม่มีคีย์ลับ)
| คีย์ | อยู่ที่ไหน | เหตุผล |
|---|---|---|
| Supabase publishable key (`sb_publishable_...`) | `assets/config.js` (หน้าเว็บ) | เป็นคีย์สาธารณะที่ Supabase ออกแบบให้อยู่ฝั่งเบราว์เซอร์ (แบบเดียวกับ anon key) ได้แค่สิทธิ์ของผู้ใช้ทั่วไป/คนที่ล็อกอิน สิทธิ์จริงคุมด้วย RLS ในฐานข้อมูล (`sql/marketplace_rls_policies.sql`) |
| Gemini API key | secret ของ Edge Function ชื่อ `MARKETPLACE_GEMINI_API_KEY` อ่านด้วย `Deno.env.get(...)` | ไม่อยู่ในโค้ด ไม่อยู่ในหน้าเว็บ |
| Supabase service_role key | ไม่ได้ใช้ | ทุกอย่างทำด้วยสิทธิ์ของผู้ใช้ รวมถึง `tools/export_dataset.mjs` ที่ล็อกอินด้วยบัญชี admin |
| รหัสผ่านบัญชีทดสอบ | ไม่อยู่ใน repo | ไฟล์ตั้งรหัสผ่านถูกกันไว้ใน `.gitignore` |
| `chat-local.env` (ทดสอบแชทบนเครื่อง) | อยู่นอกโฟลเดอร์ repo | `chat-local.bat` อ่านจาก `..\chat-local.env` |

## โครงสร้างไฟล์
```
aie313-web/
├─ index.html            หน้ากลาง เลือก "ฝึกรู้ทันมิจฉาชีพ" (เกม) หรือ "คลังข้อมูล" + บทความเตือนภัย (ทั้งสองฝั่งต้องล็อกอินก่อน)
├─ login.html            ล็อกอินกลาง + สมัครสมาชิก (ผู้เล่นเกม / ลูกค้าองค์กร / ขอเป็นเจ้าหน้าที่ลงพื้นที่)
├─ assets/
│  ├─ config.js          Supabase URL + publishable key + ลิงก์เว็บเกม (GAME_URL)
│  ├─ style.css          สี/ฟอนต์/หน้าตาทั้งเว็บ
│  ├─ app.js             เชื่อม Supabase, เช็ก role, เมนู, ส่ง session ไปเว็บเกม, ข้อความเตือนฟอร์มภาษาไทย
│  ├─ fields.js          ช่องกรอกที่ใช้ร่วมกัน: เบอร์+รหัสประเทศ, ธนาคาร+เลขบัญชี, หมวด+อื่น ๆ, ความยินยอม
│  ├─ dash.js            แดชบอร์ด admin/surveyor: อ่าน SQL view, กราฟแท่ง, tooltip, กล่องยืนยัน
│  └─ catalog.js         แคตตาล็อกชุดข้อมูล (ใช้ร่วมกันหลายหน้า)
├─ company/
│  ├─ catalog.html       แคตตาล็อกชุดข้อมูล
│  ├─ surveyor.html      เจ้าหน้าที่ลงพื้นที่: บันทึกรายงาน, ดูรายงานและสรุปผลงานของตัวเอง
│  ├─ client.html        ลูกค้า: ซื้อ+จ่าย, ดูข้อมูล/ดาวน์โหลด CSV, รีวิว, API key, ประวัติการใช้งาน
│  ├─ chat.html          แชท AI (ทุก role ฝั่งคลังข้อมูล)
│  └─ admin.html         admin: ภาพรวม, ตรวจรายงาน, วิเคราะห์ข้อมูล, ชุดข้อมูล, ยอดขาย, บทความ, ผู้ใช้, หมวดกลโกง
├─ game/index.html       หน้าสำรอง: พาไปเว็บเกมตาม GAME_URL
├─ supabase/functions/company-chat/index.ts   Edge Function ของแชท AI
├─ sql/                  ไฟล์ SQL ทีละขั้นที่ใช้แก้ฐานข้อมูลจริงระหว่างพัฒนา (ลำดับการรันอยู่ด้านล่าง)
│  └─ submission/        ชุด SQL ส่งอาจารย์: 01 ตาราง, 02 ฟังก์ชัน/RLS, 03 Views, 04 ข้อมูลจำลอง, analysis_queries
├─ tools/export_dataset.mjs   ส่งออกข้อมูลจริงทุกตารางเป็น CSV + zip (Dataset)
├─ chat-local.bat        รันแชท AI บนเครื่องตัวเองเพื่อทดสอบ (ไม่ต้อง deploy)
└─ DEPLOY_CHAT.md        วิธี deploy แชท AI, Tool ของแต่ละ role
```

## role และหน้าที่ไปหลังล็อกอิน
| role | คือใคร | ได้ role นี้มาอย่างไร | หลังล็อกอินไปที่ |
|---|---|---|---|
| user | ประชาชนทั่วไป / ผู้เล่นเกม | สมัครที่หน้า login เลือก "ผู้เล่นเกม" | เว็บเกม (GAME_URL) พร้อม session |
| client | ลูกค้าองค์กรที่ซื้อข้อมูล | สมัครเลือก "ลูกค้าองค์กร" ใช้ได้ทันที | company/client.html |
| surveyor | เจ้าหน้าที่ลงพื้นที่ บันทึกเคสจากผู้เสียหาย | สมัครเลือก "เจ้าหน้าที่ลงพื้นที่" แล้ว admin อนุมัติ | company/surveyor.html |
| admin | ผู้ดูแลระบบ: ตรวจรายงาน จัดชุดข้อมูล ดูยอดขาย เขียนบทความ จัดการผู้ใช้/หมวด | admin คนอื่นตั้งให้ (สมัครเองไม่ได้) | company/admin.html (เข้าได้ทุกหน้า) |

- role `analyst` เดิมถูกรวมเข้า admin แล้ว (`sql/marketplace_remove_analyst.sql`) เว็บเกมก็ใช้แค่ user กับ admin
- ระหว่างรออนุมัติ คำขอเป็นเจ้าหน้าที่จะเป็น role `user` + `requested_role = 'surveyor'` แล้ว admin กดอนุมัติในหน้าแอดมิน
- ฐานข้อมูลกันอีกชั้นด้วย trigger:
  - `guard_signup_user`: ยิง API สมัครโดยใส่ role admin มาเอง ก็ได้แค่ client
  - `handle_new_auth_user`: สมัครใหม่ได้แถวใหม่เสมอ ไม่ผูกกับแถวเดิมที่อีเมลตรงกัน กันการสมัครสวมสิทธิ์บัญชีใน seed

## ล็อกอินกลาง (ใช้ร่วมกับเว็บเกม)
1. กดเข้าเกม ระบบจะพาไป `login.html?side=game` ถ้ายังไม่ได้ล็อกอิน
2. ล็อกอินแล้วพาไป `GAME_URL#access_token=...&refresh_token=...` จากนั้นเว็บเกมเรียก `supabase.auth.setSession()` แล้วลบ hash ออกจาก URL
3. ออกจากระบบจากเว็บเกมจะไปที่ `login.html?side=game&logout=1` ซึ่งออกจากระบบแบบ global (ทุกเว็บ)

ความปลอดภัยของการส่ง token ทาง URL:
- token อยู่หลังเครื่องหมาย `#` เบราว์เซอร์จึงไม่ส่งไปเซิร์ฟเวอร์ และไม่อยู่ใน access log
- เว็บเกมลบ token ออกจาก URL ทันทีหลังอ่าน
- access token หมดอายุใน 1 ชั่วโมง

## ฐานข้อมูล
- **ตารางของส่วนนี้ 10 ตาราง** (`marketplace_schema.sql`):
  - scam_reports, scam_evidences
  - marketplace_datasets, marketplace_dataset_records, marketplace_purchases, marketplace_payments
  - marketplace_api_keys, marketplace_download_logs, marketplace_dataset_reviews, marketplace_chat_logs
- **ตารางที่ใช้ร่วมกับเว็บเกม**: users, scam_categories, warning_articles
- **View 12 ตัว** (security_invoker ทุกตัว RLS จึงยังทำงาน):
  - `marketplace_v_report_kpi`, `_report_by_category`, `_reports_monthly`, `_tactic_summary`
  - `_sales_kpi`, `_sales_by_dataset`, `_sales_monthly`, `_users_by_role`
  - `_my_report_kpi`, `_my_report_by_category`, `_my_reports_monthly`, `_chat_conversations`
- นับจำนวนแถวทุกตารางด้วย `sql/marketplace_check.sql` (ส่วนที่ 1)

## ลำดับการรันไฟล์ SQL (ฐานข้อมูลใหม่)
**ชุดที่ส่งอาจารย์คือ [sql/submission/](sql/submission/)** รวมผลสุดท้ายของทุกขั้นไว้ใน 4 ไฟล์ + analysis_queries.sql (game_scam → 01 → game_scam_update → 02 → 03 → 04) ได้ฐานข้อมูลเหมือนการรัน 12 ขั้นด้านล่าง

ด้านล่างคือไฟล์ทีละขั้นที่ใช้จริงระหว่างพัฒนา รันใน Supabase > SQL Editor ทีละไฟล์ ทุกไฟล์รันซ้ำได้ (ไม่สร้างแถวซ้ำ)

| ขั้น | ไฟล์ | ทำอะไร |
|---|---|---|
| 1 | `game_scam.sql` (repo เพื่อน) | ตารางกลาง users, scam_categories และตารางของเกม |
| 2 | `sql/marketplace_schema.sql` | สร้าง 10 ตาราง + Constraint + Index |
| 3 | `game_scam_update.sql` (repo เพื่อน) | role, auth_id, scenario_source_reports |
| 4 | `sql/marketplace_seed_data.sql` | ข้อมูลจำลองเริ่มต้น (users, รายงาน, ชุดข้อมูล, คำสั่งซื้อ, บทความ 45 บทความ ...) |
| 5 | `sql/marketplace_rls_policies.sql` | RLS ทุกตาราง + ฟังก์ชันสิทธิ์ + trigger สมัครสมาชิก/ชำระเงิน |
| 6 | `sql/marketplace_chat_agent_update.sql` | คอลัมน์ tactics/ai_drafted, ฟังก์ชัน scammer_report_count, ตาราง marketplace_chat_logs |
| 7 | `sql/marketplace_form_update.sql` | หมวด "อื่น ๆ", ธนาคาร, ตรวจเบอร์/เลขบัญชีด้วย trigger, ข้อมูลตอนสมัคร |
| 8 | `sql/marketplace_dashboard_views.sql` | View แดชบอร์ด `marketplace_v_*` |
| 9 | `sql/marketplace_data_fix.sql` | แก้ข้อมูลจำลองให้สอดคล้องกัน (เคสในชุดข้อมูล, tactics, rows_returned, รีวิว) |
| 10 | `sql/marketplace_fill_to_30.sql` | เติมชุดข้อมูล / API key / หลักฐาน ให้ถึง 30 แถว |
| 11 | `sql/marketplace_remove_analyst.sql` | รวม role analyst เข้า admin |
| 12 | `sql/marketplace_fix_signup_binding.sql` | ปิดช่องโหว่สมัครด้วยอีเมลที่มีอยู่แล้ว (ค่าเดียวกับในไฟล์ขั้น 5 แล้ว ใช้กับฐานข้อมูลที่รันขั้น 5 ไปก่อนแก้) |

ไฟล์อื่นในโฟลเดอร์ sql:
- `sql/analysis_queries.sql`: SQL วิเคราะห์ 19 คำสั่ง (Join / Aggregate / Grouping / Statistical) รันทีละคำสั่ง
- `sql/marketplace_check.sql`: อ่านอย่างเดียว นับแถว + ดึงโครงสร้างตาราง
- `sql/marketplace_rename_tables.sql`: ใช้เฉพาะฐานข้อมูลเก่าที่ตารางยังไม่มีคำนำหน้า `marketplace_` (ฐานข้อมูลใหม่ไม่ต้องรัน)
- ถ้ารันขั้น 5 ซ้ำทีหลัง ต้องรันขั้น 6–8 ซ้ำด้วย เพราะไฟล์ขั้น 5 ลบ policy เดิมก่อนสร้างใหม่

ข้อมูลในฐานข้อมูลจริง = ข้อมูลจากขั้น 4 + 9 + 10 บวกแถวที่เกิดจากการใช้งานเว็บจริง (ผู้ใช้ที่สมัคร, คำสั่งซื้อจากหน้าเว็บ, รายงานจากแชท, ประวัติแชท) ซึ่งดูครบได้ใน Dataset zip

## Dataset
`node tools/export_dataset.mjs` (ใช้ Node 18+ ไม่ต้องติดตั้งแพ็กเกจ) จะถามอีเมล/รหัสผ่าน admin แล้วสร้าง:
- `../dataset_export/*.csv`: ทุกตาราง ตารางละ 1 ไฟล์
- `../AIE313_dataset.zip`

ทั้งสองอย่างอยู่นอก repo การ export:
- ตัดคอลัมน์ `key_hash`, `auth_id`
- ปิดอีเมล/ชื่อ/เบอร์ของบัญชีที่สมัครทดสอบด้วยอีเมลจริง

## บัญชีทดสอบ
หน้า login มีปุ่มกรอกอีเมลให้ ส่วนรหัสผ่านแจ้งผู้สอนแยก (ไม่อยู่ใน repo)

| อีเมล | role |
|---|---|
| admin@example.com | admin |
| client@example.com | client |
| julia@example.com | surveyor |
| yonwaree@example.com | user (ผู้เล่นเกม) |

## เปิดเว็บบนเครื่อง
1. `assets/config.js` ใส่ค่า Supabase และ GAME_URL ไว้แล้ว ถ้าใช้โปรเจกต์อื่นให้เปลี่ยน URL/publishable key ในไฟล์นี้ไฟล์เดียว (ห้ามใช้ service_role key)
2. เปิดแบบ local server:
   - VS Code ใช้ส่วนขยาย **Live Server**
   - หรือรัน `python -m http.server 8000` ในโฟลเดอร์นี้ แล้วเข้า http://localhost:8000
3. แชท AI ต้อง deploy Edge Function ก่อน (`DEPLOY_CHAT.md`) หรือรัน `chat-local.bat` เพื่อทดสอบบนเครื่อง

## หมายเหตุ
- หน้าเว็บแค่ซ่อน/แสดงเมนูตาม role สิทธิ์จริงคุมด้วย RLS
- การจ่ายเงินเป็นแบบจำลอง: บันทึก marketplace_payments สถานะ success แล้ว trigger เปลี่ยนคำสั่งซื้อเป็น paid + license 1 ปี
- ลูกค้าดึงข้อมูลผ่าน RPC `get_dataset_rows` ซึ่งปิดข้อมูลผู้แจ้งไว้แล้ว
- ฟอร์มรายงาน:
  - เบอร์ไทยรับมือถือ 10 หลัก / เบอร์บ้าน 9 หลัก ส่วนเบอร์ต่างประเทศให้เลือกรหัสประเทศ
  - เลขบัญชีจำกัดหลักตามธนาคาร ฐานข้อมูลตรวจซ้ำอีกชั้นด้วย trigger
- ความยินยอมของผู้เสียหายไม่ติ๊กไว้ให้ก่อน ต้องเลือก "ยินยอม" หรือ "ไม่ยินยอม" เอง (PDPA)
- ฟอนต์: เนื้อหาใช้ Anuphan (Google Fonts) หัวข้อใช้ 'DB Adman X' ถ้าเครื่องติดตั้งไว้
- ยังไม่มีอัปโหลดไฟล์หลักฐานจริง (ตาราง scam_evidences เก็บ path สมมติ ต้องสร้าง Storage bucket ก่อน)
