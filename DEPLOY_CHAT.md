# วิธี deploy แชท AI (Edge Function: company-chat)

## ภาพรวม (ใช้ในรายงานได้)
```
company/chat.html  --(JWT ของคนที่ล็อกอิน)-->  Edge Function "company-chat"  -->  Gemini (gemini-3.5-flash-lite)
                                                      |   LLM เลือก Tool เอง (Function Calling = วิธี A)
                                                      +-->  Tool  -->  Supabase (ด้วยสิทธิ์ของผู้ใช้ => ติด RLS)
```
- ชุด Tool ที่ AI เห็นขึ้นกับ role (อ่านจากฟังก์ชัน `app_role()`)
- Tool ที่แก้ข้อมูล (เช่น ยืนยันรายงาน, ยกเลิกคำสั่งซื้อ) จะยังไม่ทำทันที หน้าเว็บจะขึ้นปุ่ม "ยืนยัน" ก่อน
- ใต้คำตอบมี "ดูหลักฐาน" แสดงชื่อ Tool, SQL ที่เทียบเท่า และตารางผลลัพธ์ (ตามข้อกำหนดข้อ 3)
- **โหมด Agent (เล่าเรื่องแล้ว AI ร่างรายงาน):** surveyor เล่าเหตุการณ์เป็นภาษาธรรมชาติ แล้ว AI ทำเองหลายขั้น
  1) ดูหมวดที่มีในระบบ 2) เช็กเบอร์/บัญชีว่าเคยถูกแจ้งไหม 3) แกะ วันที่ เงิน เบอร์ บัญชี และรูปแบบกลโกง (tactics)
  4) ร่างรายงานเป็นฟอร์มให้คนตรวจ/แก้ก่อนกดบันทึก 5) บันทึกเป็นสถานะ "รอตรวจ" ให้ admin ยืนยันอีกชั้น (human-in-the-loop 2 ชั้น)
  admin ถาม "มุกกลโกงที่พบบ่อยที่สุด" ได้ จาก tactics ที่สะสมไว้ (ตัวเลขตรงกับแดชบอร์ด: นับเคสทุกสถานะ ยอดเงินคิดเฉพาะ verified)
- **ประวัติแชท:** ทุกคำถาม/คำตอบบันทึกลงตาราง `marketplace_chat_logs` อัตโนมัติ (งานพิเศษตามโจทย์)
  ในหน้าแชทมีกล่อง "ประวัติแชท" ให้เปิดดูย้อนหลัง เริ่มแชทใหม่ หรือลบบทสนทนาได้
  admin ดูของทุกคนได้ใน Supabase > Table Editor > marketplace_chat_logs หรือ `SELECT * FROM marketplace_v_chat_conversations`
- API key ของ Gemini อยู่ใน secret ของ Edge Function เท่านั้น ไม่อยู่ในหน้าเว็บ

## ขั้นที่ 0: รัน SQL เพิ่ม (ทำครั้งเดียว)
Supabase > **SQL Editor** > New query > วางโค้ดจากไฟล์ `sql/marketplace_chat_agent_update.sql` > กด **Run**
ไฟล์นี้เพิ่ม
- คอลัมน์ `scam_reports.tactics` (รูปแบบกลโกงที่ AI แกะได้) และ `scam_reports.ai_drafted` (รายงานนี้ AI ช่วยร่าง)
- ฟังก์ชัน `scammer_report_count()` ให้ AI เช็กว่าเบอร์/บัญชีนี้เคยถูกแจ้งกี่ครั้ง (คืนแค่ตัวเลขสรุป ไม่มีข้อมูลผู้แจ้ง)
- ตาราง `marketplace_chat_logs` เก็บประวัติแชททุกข้อความ (คำถาม คำตอบ Tool ที่ใช้ SQL และตัวอย่างผลลัพธ์) + View `marketplace_v_chat_conversations`
  RLS: แต่ละคนเห็น/ลบได้เฉพาะแชทของตัวเอง, admin เห็นทั้งหมด, แก้ประวัติไม่ได้
ไม่ได้แก้ RLS policy เดิม (policy แจ้งรายงานยังบังคับ status = pending เหมือนเดิม)

จากนั้นรัน `sql/marketplace_form_update.sql` ต่อ (หมวด "อื่น ๆ", ธนาคาร, ตรวจเบอร์/เลขบัญชี, สมัครสมาชิก)
แล้ว `sql/marketplace_rename_tables.sql` (เปลี่ยนชื่อตารางของ Marketplace ให้ขึ้นต้นด้วย `marketplace_`)
แล้ว `sql/marketplace_dashboard_views.sql` (view แดชบอร์ดหน้า admin/surveyor ชื่อ `marketplace_v_*`)
**หลังเปลี่ยนชื่อตารางต้อง deploy Edge Function `company-chat` ใหม่** เพราะโค้ดใช้ชื่อตารางใหม่แล้ว
ฟอร์มร่างรายงานในแชทใช้คอลัมน์ `category_other` และ `scammer_bank` จากไฟล์นี้

> ถ้าเคย deploy ฟังก์ชันไปแล้ว แล้วมาแก้ `index.ts` ทีหลัง ต้อง deploy อีกรอบ หน้าเว็บถึงจะได้ของใหม่ (ดู "อัปเดตโค้ดฟังก์ชันที่มีอยู่แล้ว" ท้ายขั้นที่ 3)

## ขั้นที่ 1: สร้าง Gemini API key ที่ Google AI Studio
1. เข้า https://aistudio.google.com แล้วล็อกอินด้วยบัญชี Google
2. กดเมนู **Get API key** (มุมซ้ายล่าง หรือที่ https://aistudio.google.com/apikey)
3. กด **Create API key** ถ้าระบบให้เลือกโปรเจกต์ ให้เลือกโปรเจกต์ที่มีอยู่ หรือกดสร้างโปรเจกต์ใหม่ก็ได้
4. คัดลอก key ที่ขึ้นมา (ขึ้นต้นด้วย `AIza...`) เก็บไว้ อย่าใส่ในหน้าเว็บ และอย่าส่งในแชท
5. ถ้าเรียกแล้วขึ้น 429 หรือบอกว่ารุ่นนี้ใช้ไม่ได้ในแพ็กเกจฟรี ให้เปิด billing ในหน้า API key ของ AI Studio
   หรือเปลี่ยนรุ่นชั่วคราวตามหัวข้อ "เปลี่ยนรุ่น" ด้านล่าง
6. อย่าลืมลบ Groq key เก่าที่หลุดอยู่ในไฟล์ Material-Student ทิ้งที่ https://console.groq.com/keys ด้วย

## ขั้นที่ 2: ใส่ key เป็น secret ใน Supabase
1. Supabase Dashboard > เลือกโปรเจกต์ AIE313
2. เมนูซ้าย **Edge Functions** > แท็บ **Secrets**
3. Name = `MARKETPLACE_GEMINI_API_KEY` , Value = key จากขั้นที่ 1 > กด **Save**
   (SUPABASE_URL และ SUPABASE_ANON_KEY มีให้อัตโนมัติ ไม่ต้องใส่)
   secret ใช้ร่วมกันทุกฟังก์ชันในโปรเจกต์ จึงตั้งชื่อขึ้นต้น `MARKETPLACE_` แยกจากของเว็บเกม (`GEMINI_API_KEY`, `SIM_GEMINI_API_KEY`, `GEMINI_MODEL` ไม่ใช่ของเรา ห้ามแก้/ลบ)

## ขั้นที่ 3: สร้าง Edge Function
1. เมนูซ้าย **Edge Functions** > กด **Deploy a new function** > เลือก **Via Editor**
2. ตั้งชื่อฟังก์ชันว่า `company-chat` (ต้องตรงตัวนี้ เพราะหน้าเว็บเรียกชื่อนี้)
3. ลบโค้ดตัวอย่างในช่อง `index.ts` ทิ้งทั้งหมด แล้ววางโค้ดจากไฟล์
   `supabase/functions/company-chat/index.ts` ลงไปทั้งไฟล์
4. กด **Deploy function** รอจนขึ้นว่า deploy สำเร็จ
5. ในหน้า Details ของฟังก์ชัน ให้ **Verify JWT** เปิดไว้ (ค่าเริ่มต้นเปิดอยู่แล้ว) เพื่อให้เฉพาะคนที่ล็อกอินเรียกได้

**อัปเดตโค้ดฟังก์ชันที่มีอยู่แล้ว** (แก้ `index.ts` แล้ว)
1. Edge Functions > กดชื่อ `company-chat` > แท็บ **Code**
2. ใน VS Code เปิด `supabase/functions/company-chat/index.ts` กด Ctrl+A แล้ว Ctrl+C
3. กลับมาที่แท็บ Code คลิกในช่องโค้ด กด Ctrl+A แล้ว Ctrl+V (แทนของเดิมทั้งไฟล์)
4. กด **Deploy updates** รอจนขึ้นว่าสำเร็จ (secret เดิมยังอยู่ ไม่ต้องตั้งใหม่)

## ขั้นที่ 4: ทดสอบ
1. เปิดเว็บด้วย Live Server แล้วล็อกอิน (เช่น admin@example.com)
2. กดเมนู **แชท AI** ด้านบน แล้วกดคำถามตัวอย่างทางซ้าย
3. ลองคำถาม 3 ประเภทที่โจทย์กำหนด
   - ค้นหาทั่วไป: "ชุดข้อมูลราคาไม่เกิน 10,000 บาทมีอะไรบ้าง"
   - JOIN หลายตาราง: "ลูกค้า 5 อันดับแรกที่ซื้อมากที่สุด"
   - สรุป/Aggregation: "ความเสียหายรวมและเฉลี่ยแยกตามหมวดกลโกง"
4. ลองคำสั่งแก้ข้อมูล (บัญชี admin): "ยืนยันรายงานเลขที่ 2" แล้วจะเห็นปุ่มยืนยัน
5. ลองโหมด Agent (บัญชี julia@example.com): กดตัวอย่างเรื่องเล่าอันแรกทางซ้าย AI จะเช็กเบอร์แล้วขึ้นฟอร์มร่างรายงาน
   แก้ได้ก่อนกด "บันทึกรายงาน (รอตรวจ)" แล้วไปดูที่หน้า admin แท็บตรวจรายงาน จะเห็นรายงานมีป้าย 🤖 AI ร่าง และรูปแบบกลโกง

## ถ้ามีปัญหา
| อาการ | สาเหตุ / วิธีแก้ |
|---|---|
| "เรียก Edge Function ไม่ได้" | ยังไม่ได้ deploy หรือชื่อไม่ใช่ `company-chat` |
| "ยังไม่ได้ตั้ง secret MARKETPLACE_GEMINI_API_KEY" | ทำขั้นที่ 2 แล้วกด Save (ไม่ต้อง deploy ใหม่) |
| "Gemini API 400/401/403" + API key not valid | key ผิดหรือถูกลบ สร้างใหม่แล้วอัปเดต secret |
| "Gemini API 404" | ชื่อรุ่นผิด เช็ก secret `MARKETPLACE_GEMINI_MODEL` (ถ้าตั้งไว้) |
| "Gemini API 429" | เกินโควตา รอสักครู่ หรือเปิด billing ใน AI Studio |
| "column scam_reports.tactics does not exist" หรือหา scammer_report_count ไม่เจอ | ยังไม่ได้รันขั้นที่ 0 |
| กล่องประวัติแชทขึ้นว่า "ยังไม่มีตาราง marketplace_chat_logs" | ยังไม่ได้รันขั้นที่ 0 (แชทยังใช้ได้ แค่ไม่บันทึกประวัติ) |
| "ยังไม่ได้ล็อกอิน หรือบัญชียังไม่ผูก..." | บัญชีนี้ยังไม่มี auth_id ในตาราง users |
| อยากดู error ละเอียด | Edge Functions > company-chat > แท็บ **Logs** |

## (ทางเลือก) deploy ด้วย Supabase CLI
```
npx supabase login
npx supabase link --project-ref <project-ref ของคุณ>
npx supabase secrets set MARKETPLACE_GEMINI_API_KEY=<key ของคุณ>
npx supabase functions deploy company-chat
```
(รันในโฟลเดอร์ `aie313-web` ที่มีโฟลเดอร์ `supabase/functions/company-chat` อยู่)

## Tool ที่มีในแต่ละ role
| role | อ่านข้อมูล | แก้ข้อมูล (ต้องกดยืนยัน) |
|---|---|---|
| ทุก role | list_categories, search_datasets, dataset_reviews, check_scammer | - |
| surveyor | my_reports | create_report (ฟอร์มให้ตรวจ/แก้ก่อนบันทึก) |
| client | my_purchases, my_downloads, my_api_keys | cancel_purchase, revoke_api_key |
| admin | ทุกอัน: search_reports, report_summary, sales_summary, dataset_stats, pattern_summary, users_summary | ทุกอัน: set_report_status, set_dataset_published, change_user_role |

## เปลี่ยนรุ่น
ค่าเริ่มต้นคือ `gemini-3.5-flash-lite` (ชื่อรุ่นตามเอกสาร https://ai.google.dev/gemini-api/docs/models/gemini-3.5-flash-lite)
ถ้าอยากเปลี่ยน ให้เพิ่ม secret `MARKETPLACE_GEMINI_MODEL` เป็นชื่อรุ่นอื่น เช่น `gemini-3.5-flash` ไม่ต้องแก้โค้ด

สำหรับรายงาน: ใช้ Gemini API ผ่าน endpoint แบบ OpenAI-compatible
(`https://generativelanguage.googleapis.com/v1beta/openai/chat/completions`) พร้อม Function Calling
