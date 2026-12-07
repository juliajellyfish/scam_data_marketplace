// =====================================================================
// ใส่ค่าของโปรเจกต์ Supabase ตรงนี้ (Supabase > Project Settings > API)
//   SUPABASE_URL      = Project URL  เช่น https://abcdxyz.supabase.co
//   SUPABASE_ANON_KEY = anon public key (ห้ามใส่ service_role key เด็ดขาด)
// anon key ใส่ในหน้าเว็บได้ เพราะสิทธิ์จริงถูกคุมด้วย RLS ในฐานข้อมูล
// =====================================================================
const SUPABASE_URL = 'https://chctbzrkzdsfzwbqvkal.supabase.co';
const SUPABASE_ANON_KEY = 'sb_publishable_hVUTqdrM9BcPA348vIAvZw_KlSrC-po';

// ลิงก์เว็บเกมของเพื่อน (deploy แยก) เช่น 'https://scam-game.vercel.app'
// ถ้ายังว่างไว้ ปุ่ม "ฝึกรู้ทันมิจฉาชีพ" จะไปหน้า game/ ในเว็บนี้แทน
const GAME_URL = 'https://scam-simulation.vercel.app/';

// ทดสอบแชท AI บนเครื่องตัวเอง (ยังไม่ต้อง deploy Edge Function): รัน chat-local.bat แล้วเปิดเว็บที่ localhost
// ใช้เฉพาะตอนเปิดเว็บจาก localhost / 127.0.0.1 เท่านั้น ตอน deploy จริงจะไปใช้ Edge Function บน Supabase เอง
// ว่างไว้ = ใช้ Edge Function บน Supabase เสมอ (ถ้าจะทดสอบบนเครื่องให้ใส่ 'http://localhost:8000')
const CHAT_FN_URL = '';
