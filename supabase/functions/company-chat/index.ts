// =====================================================================
// Edge Function: company-chat
// แชท AI ฝั่งคลังข้อมูล/Marketplace (วิธี A: Tool / Function Calling)
//
//   หน้าเว็บ (chat.html) --JWT ของผู้ใช้--> Edge Function --> Gemini (gemini-3.5-flash-lite)
//                                                  |
//                                                  +--> Tool --> Supabase (ด้วยสิทธิ์ของผู้ใช้ จึงติด RLS)
//
// * MARKETPLACE_GEMINI_API_KEY เก็บเป็น secret ของ Edge Function เท่านั้น (ไม่อยู่ในหน้าเว็บ)
//   ใช้ชื่อขึ้นต้น MARKETPLACE_ แยกจาก secret ของเว็บเกม (secret ใช้ร่วมกันทุกฟังก์ชันในโปรเจกต์)
// * Tool ที่ LLM เห็นขึ้นกับ role ของคนที่ล็อกอิน (อ่านจาก app_role())
// * Tool ที่แก้ข้อมูลจะไม่ทำทันที แต่ส่งกลับไปให้ผู้ใช้กด "ยืนยัน" ก่อน
// * ทุก Tool ใช้ supabase client ที่แนบ JWT ผู้ใช้ => RLS คุมอีกชั้นเสมอ
// =====================================================================
import { createClient, SupabaseClient } from 'npm:@supabase/supabase-js@2';

// ใช้ Gemini ผ่าน endpoint แบบ OpenAI-compatible (รองรับ function calling)
const LLM_URL = 'https://generativelanguage.googleapis.com/v1beta/openai/chat/completions';
const MODEL = Deno.env.get('MARKETPLACE_GEMINI_MODEL') ?? 'gemini-3.5-flash-lite';
const MAX_ROUNDS = 5;
const ROWS_TO_LLM = 40;   // จำนวนแถวที่ส่งให้ LLM อ่าน
const ROWS_TO_UI = 200;   // จำนวนแถวที่ส่งกลับไปแสดงเป็นหลักฐาน

const cors = {
  'Access-Control-Allow-Origin': '*',
  'Access-Control-Allow-Headers': 'authorization, x-client-info, apikey, content-type',
  'Access-Control-Allow-Methods': 'POST, OPTIONS',
};
const json = (body: unknown, status = 200) =>
  new Response(JSON.stringify(body), { status, headers: { ...cors, 'Content-Type': 'application/json' } });

type Ctx = { db: SupabaseClient; role: string; userId: number };
type ToolResult = { query: string; rows: Record<string, unknown>[]; note?: string };
type Tool = {
  roles: string[];            // role ที่ใช้ tool นี้ได้ (admin ใช้ได้ทุกอัน)
  write?: boolean;            // true = แก้ข้อมูล ต้องให้ผู้ใช้ยืนยันก่อน
  description: string;
  parameters: Record<string, unknown>;
  summary?: (a: any) => string;   // ข้อความสรุปบนปุ่มยืนยัน
  missing?: (a: any) => string[]; // ข้อมูลที่ยังขาด ให้ AI บอกผู้ใช้ว่าควรถามเพิ่ม
  form?: string;                  // ให้หน้าเว็บแสดงฟอร์มแก้ไขก่อนยืนยัน (เช่น 'report')
  run: (ctx: Ctx, a: any) => Promise<ToolResult>;
};

// ---------------------------------------------------------------- helpers
function check<T>(r: { data: T | null; error: any }): T {
  if (r.error) throw new Error(r.error.message);
  return (r.data ?? []) as T;
}
const round2 = (n: number) => Math.round(n * 100) / 100;
const num = (v: unknown) => Number(v ?? 0);

async function categoryMap(db: SupabaseClient) {
  const cats = check(await db.from('scam_categories').select('id, name')) as { id: number; name: string }[];
  return { cats, byId: Object.fromEntries(cats.map((c) => [c.id, c.name])) as Record<number, string> };
}
async function categoryIds(db: SupabaseClient, keyword?: string) {
  if (!keyword) return null;
  const { cats } = await categoryMap(db);
  const k = keyword.trim().toLowerCase();
  const exact = cats.filter((c) => c.name.toLowerCase() === k);       // ตรงทั้งชื่อก่อน (เช่น "อื่น ๆ")
  if (exact.length) return exact.map((c) => c.id);
  return cats.filter((c) => c.name.toLowerCase().includes(k)).map((c) => c.id);
}
// คำค้นที่ใส่ใน filter .or() ของ PostgREST: ตัดอักขระพิเศษที่ทำให้ filter พัง เช่น , ( ) *
const likeSafe = (v: unknown) => String(v ?? '').replace(/[,()*%\\]/g, ' ').trim();
const BANK_CODES = ['KBANK', 'SCB', 'BBL', 'KTB', 'BAY', 'TTB', 'CIMB', 'UOB', 'GSB', 'BAAC', 'GHB', 'PROMPTPAY', 'TRUEMONEY', 'OTHER'];
// จัดกลุ่มแล้วคำนวณ COUNT / SUM / AVG / MIN / MAX
function groupAgg(rows: any[], keyFn: (r: any) => string, valFn: (r: any) => number, keyName: string) {
  const g: Record<string, number[]> = {};
  rows.forEach((r) => (g[keyFn(r)] ??= []).push(valFn(r)));
  return Object.entries(g).map(([k, v]) => ({
    [keyName]: k, count: v.length, sum: round2(v.reduce((a, b) => a + b, 0)),
    avg: round2(v.reduce((a, b) => a + b, 0) / v.length), min: Math.min(...v), max: Math.max(...v),
  })).sort((a, b) => b.sum - a.sum || b.count - a.count);
}
// วันที่วันนี้ตามเวลาไทย (UTC+7 ไม่มี daylight saving) ใช้ใน prompt ให้ "เมื่อ 3 วันก่อน" คิดวันถูกแม้ใช้ก่อน 7 โมงเช้า
const todayBangkok = () => new Date(Date.now() + 7 * 3600_000).toISOString().slice(0, 10);

// สรุปรายงานแบบเดียวกับแดชบอร์ด (view marketplace_v_*): นับเคสทุกสถานะ แต่ยอดเงินคิดเฉพาะเคสที่ยืนยันแล้ว
// verifiedOnly = false เมื่อผู้ใช้กรองสถานะเองหรือจัดกลุ่มตามสถานะ (ยอดเงินคิดจากเคสในกลุ่มนั้นตรง ๆ)
const MONEY_NOTE = 'จำนวนเคส (cases) นับทุกสถานะ ส่วนยอดเงิน (total/avg/min/max_loss) คิดเฉพาะเคสที่ยืนยันแล้ว (verified) เหมือนแดชบอร์ด';
function caseAgg(rows: any[], keyFn: (r: any) => string, keyName: string, verifiedOnly: boolean) {
  const g: Record<string, any[]> = {};
  rows.forEach((r) => (g[keyFn(r)] ??= []).push(r));
  return Object.entries(g).map(([k, list]) => {
    const money = (verifiedOnly ? list.filter((r) => r.status === 'verified') : list).map((r) => num(r.loss_amount));
    const sum = round2(money.reduce((a, b) => a + b, 0));
    return { [keyName]: k, cases: list.length, verified: list.filter((r) => r.status === 'verified').length,
      total_loss: sum, avg_loss: money.length ? round2(sum / money.length) : null,
      min_loss: money.length ? Math.min(...money) : null, max_loss: money.length ? Math.max(...money) : null };
  }).sort((a, b) => b.total_loss - a.total_loss || b.cases - a.cases);
}
const strProp = (description: string, extra: Record<string, unknown> = {}) => ({ type: 'string', description, ...extra });
const numProp = (description: string) => ({ type: 'number', description });

// ---------------------------------------------------------------- tools
const TOOLS: Record<string, Tool> = {
  // ===== อ่านข้อมูล: ทุก role =====
  list_categories: {
    roles: ['surveyor', 'client'],
    description: 'รายชื่อหมวดหมู่กลโกงทั้งหมด',
    parameters: { type: 'object', properties: {} },
    async run({ db }) {
      const rows = check(await db.from('scam_categories').select('id, name, description').order('name')) as any[];
      return { query: 'SELECT id, name, description FROM scam_categories ORDER BY name', rows };
    },
  },
  search_datasets: {
    roles: ['surveyor', 'client'],
    description: 'ค้นหาชุดข้อมูลในแคตตาล็อก พร้อมราคา หมวด license และคะแนนรีวิวเฉลี่ย',
    parameters: { type: 'object', properties: {
      keyword: strProp('คำค้นในชื่อหรือคำอธิบายชุดข้อมูล'),
      category: strProp('ชื่อหมวด (บางส่วนก็ได้) เช่น หลอกลงทุน'),
      min_price: numProp('ราคาต่ำสุด (บาท)'), max_price: numProp('ราคาสูงสุด (บาท)'),
      license_type: strProp('ประเภท license', { enum: ['commercial', 'research'] }),
      sort: strProp('เรียงตาม', { enum: ['price_asc', 'price_desc', 'rating_desc', 'newest'] }),
    } },
    async run({ db }, a) {
      let q = db.from('marketplace_datasets').select('dataset_id, dataset_title, category_id, description, file_format, license_type, price, version, is_published, created_at');
      const sql = ['SELECT d.*, c.name AS category, AVG(r.rating) AS avg_rating, COUNT(r.*) AS reviews',
        'FROM marketplace_datasets d JOIN scam_categories c ON c.id = d.category_id LEFT JOIN marketplace_dataset_reviews r ON r.dataset_id = d.dataset_id'];
      const where: string[] = [];
      if (a.keyword) { const k = likeSafe(a.keyword); q = q.or(`dataset_title.ilike.%${k}%,description.ilike.%${k}%`); where.push(`(d.dataset_title ILIKE '%${k}%' OR d.description ILIKE '%${k}%')`); }
      const ids = await categoryIds(db, a.category);
      if (ids) { q = q.in('category_id', ids.length ? ids : [-1]); where.push(`c.name ILIKE '%${a.category}%'`); }
      if (a.min_price != null) { q = q.gte('price', a.min_price); where.push(`d.price >= ${a.min_price}`); }
      if (a.max_price != null) { q = q.lte('price', a.max_price); where.push(`d.price <= ${a.max_price}`); }
      if (a.license_type) { q = q.eq('license_type', a.license_type); where.push(`d.license_type = '${a.license_type}'`); }
      const [ds, rv, cm] = await Promise.all([q, db.from('marketplace_dataset_reviews').select('dataset_id, rating'), categoryMap(db)]);
      const reviews = check(rv) as any[];
      let rows = (check(ds) as any[]).map((d) => {
        const r = reviews.filter((x) => x.dataset_id === d.dataset_id);
        return { dataset_id: d.dataset_id, title: d.dataset_title, category: cm.byId[d.category_id], price: num(d.price),
          license_type: d.license_type, file_format: d.file_format, version: d.version, published: d.is_published,
          avg_rating: r.length ? round2(r.reduce((s, x) => s + x.rating, 0) / r.length) : null, reviews: r.length };
      });
      const sorts: Record<string, (x: any, y: any) => number> = {
        price_asc: (x, y) => x.price - y.price, price_desc: (x, y) => y.price - x.price,
        rating_desc: (x, y) => (y.avg_rating ?? 0) - (x.avg_rating ?? 0), newest: (x, y) => y.dataset_id - x.dataset_id,
      };
      if (a.sort && sorts[a.sort]) rows = rows.sort(sorts[a.sort]);
      return { query: `${sql.join('\n')}${where.length ? '\nWHERE ' + where.join(' AND ') : ''}\nGROUP BY d.dataset_id, c.name`, rows };
    },
  },
  dataset_reviews: {
    roles: ['surveyor', 'client'],
    description: 'ดูรีวิวของชุดข้อมูล (ระบุ dataset_id หรือไม่ระบุเพื่อดูทั้งหมด)',
    parameters: { type: 'object', properties: { dataset_id: numProp('รหัสชุดข้อมูล') } },
    async run({ db }, a) {
      let q = db.from('marketplace_dataset_reviews').select('dataset_id, rating, comment, created_at').order('created_at', { ascending: false });
      if (a.dataset_id) q = q.eq('dataset_id', a.dataset_id);
      return { query: `SELECT dataset_id, rating, comment, created_at FROM marketplace_dataset_reviews${a.dataset_id ? ' WHERE dataset_id = ' + a.dataset_id : ''} ORDER BY created_at DESC`, rows: check(await q) as any[] };
    },
  },

  // ===== surveyor =====
  my_reports: {
    roles: ['surveyor'],
    description: 'รายงานที่ฉันบันทึกไว้ กรองตามสถานะได้',
    parameters: { type: 'object', properties: { status: strProp('สถานะ', { enum: ['pending', 'verified', 'rejected'] }) } },
    async run({ db, userId }, a) {
      let q = db.from('scam_reports').select('report_id, category_id, incident_date, description, loss_amount, tactics, ai_drafted, status, source_type, consent_to_share, created_at')
        .eq('user_id', userId).order('created_at', { ascending: false });
      if (a.status) q = q.eq('status', a.status);
      const [r, cm] = await Promise.all([q, categoryMap(db)]);
      const rows = (check(r) as any[]).map((x) => ({ ...x, category: cm.byId[x.category_id], category_id: undefined }));
      return { query: `SELECT r.*, c.name FROM scam_reports r JOIN scam_categories c ON c.id = r.category_id WHERE r.user_id = app_user_id()${a.status ? ` AND r.status = '${a.status}'` : ''}`, rows };
    },
  },

  // ===== client =====
  my_purchases: {
    roles: ['client'],
    description: 'คำสั่งซื้อของฉัน พร้อมชื่อชุดข้อมูล ราคา สถานะ และวันหมดอายุ license',
    parameters: { type: 'object', properties: { status: strProp('สถานะ', { enum: ['pending', 'paid', 'cancelled', 'refunded'] }) } },
    async run({ db, userId }, a) {
      let q = db.from('marketplace_purchases').select('purchase_id, dataset_id, purchase_date, price_paid, license_expires_at, status')
        .eq('client_user_id', userId).order('purchase_date', { ascending: false });
      if (a.status) q = q.eq('status', a.status);
      const [p, d] = await Promise.all([q, db.from('marketplace_datasets').select('dataset_id, dataset_title')]);
      const t = Object.fromEntries((check(d) as any[]).map((x) => [x.dataset_id, x.dataset_title]));
      const rows = (check(p) as any[]).map((x) => ({ purchase_id: x.purchase_id, dataset: t[x.dataset_id] ?? x.dataset_id, purchase_date: x.purchase_date, price_paid: num(x.price_paid), status: x.status, license_expires_at: x.license_expires_at }));
      return { query: `SELECT p.*, d.dataset_title FROM marketplace_purchases p JOIN marketplace_datasets d ON d.dataset_id = p.dataset_id WHERE p.client_user_id = app_user_id()${a.status ? ` AND p.status = '${a.status}'` : ''}`, rows };
    },
  },
  my_downloads: {
    roles: ['client'],
    description: 'ประวัติการดาวน์โหลด/เรียก API ของฉัน สรุปจำนวนครั้งและจำนวนแถวแยกตามชุดข้อมูลและช่องทาง',
    parameters: { type: 'object', properties: {} },
    async run({ db, userId }) {
      const [l, p, d] = await Promise.all([
        db.from('marketplace_download_logs').select('purchase_id, access_type, rows_returned, accessed_at'),
        db.from('marketplace_purchases').select('purchase_id, dataset_id').eq('client_user_id', userId),
        db.from('marketplace_datasets').select('dataset_id, dataset_title')]);
      const t = Object.fromEntries((check(d) as any[]).map((x) => [x.dataset_id, x.dataset_title]));
      const pd = Object.fromEntries((check(p) as any[]).map((x) => [x.purchase_id, t[x.dataset_id]]));
      const logs = (check(l) as any[]).filter((x) => pd[x.purchase_id]);
      const rows = groupAgg(logs, (x) => `${pd[x.purchase_id]} | ${x.access_type}`, (x) => num(x.rows_returned), 'dataset | channel')
        .map((r) => ({ 'dataset | channel': r['dataset | channel'], times: r.count, total_rows: r.sum }));
      return { query: 'SELECT d.dataset_title, l.access_type, COUNT(*), SUM(l.rows_returned)\nFROM marketplace_download_logs l JOIN marketplace_purchases p ON p.purchase_id = l.purchase_id JOIN marketplace_datasets d ON d.dataset_id = p.dataset_id\nWHERE p.client_user_id = app_user_id() GROUP BY d.dataset_title, l.access_type', rows };
    },
  },
  my_api_keys: {
    roles: ['client'],
    description: 'API key ของฉัน (แสดงเฉพาะ prefix) และสถานะ',
    parameters: { type: 'object', properties: {} },
    async run({ db, userId }) {
      const rows = check(await db.from('marketplace_api_keys').select('key_id, key_prefix, is_active, created_at, revoked_at').eq('user_id', userId)) as any[];
      return { query: 'SELECT key_id, key_prefix, is_active, created_at, revoked_at FROM marketplace_api_keys WHERE user_id = app_user_id()', rows };
    },
  },

  // ===== admin (เดิมเป็นงาน analyst) =====
  search_reports: {
    roles: ['admin'],
    description: 'ค้นหารายงานผู้เสียหาย กรองตามสถานะ หมวด แหล่งที่มา ความเสียหายขั้นต่ำ หรือคำค้น',
    parameters: { type: 'object', properties: {
      status: strProp('สถานะ', { enum: ['pending', 'verified', 'rejected'] }),
      category: strProp('ชื่อหมวด (บางส่วนก็ได้)'),
      source_type: strProp('แหล่งที่มา', { enum: ['user_shared', 'field_survey'] }),
      min_loss: numProp('ความเสียหายขั้นต่ำ (บาท)'),
      keyword: strProp('คำค้นในรายละเอียด เบอร์ หรือเลขบัญชี'),
      limit: numProp('จำนวนสูงสุด (ค่าเริ่มต้น 20)'),
    } },
    async run({ db }, a) {
      let q = db.from('scam_reports').select('report_id, category_id, scammer_phone, scammer_account_no, incident_date, description, loss_amount, tactics, ai_drafted, status, source_type, consent_to_share')
        .order('loss_amount', { ascending: false }).limit(Math.min(a.limit ?? 20, 100));
      const where: string[] = [];
      if (a.status) { q = q.eq('status', a.status); where.push(`r.status = '${a.status}'`); }
      if (a.source_type) { q = q.eq('source_type', a.source_type); where.push(`r.source_type = '${a.source_type}'`); }
      if (a.min_loss != null) { q = q.gte('loss_amount', a.min_loss); where.push(`r.loss_amount >= ${a.min_loss}`); }
      if (a.keyword) { const k = likeSafe(a.keyword); q = q.or(`description.ilike.%${k}%,scammer_phone.ilike.%${k}%,scammer_account_no.ilike.%${k}%`); where.push(`r.description ILIKE '%${k}%' ...`); }
      const ids = await categoryIds(db, a.category);
      if (ids) { q = q.in('category_id', ids.length ? ids : [-1]); where.push(`c.name ILIKE '%${a.category}%'`); }
      const [r, cm] = await Promise.all([q, categoryMap(db)]);
      const rows = (check(r) as any[]).map(({ category_id, ...x }) => ({ ...x, category: cm.byId[category_id], loss_amount: num(x.loss_amount) }));
      return { query: `SELECT r.*, c.name AS category FROM scam_reports r JOIN scam_categories c ON c.id = r.category_id${where.length ? '\nWHERE ' + where.join(' AND ') : ''}\nORDER BY r.loss_amount DESC LIMIT ${Math.min(a.limit ?? 20, 100)}`, rows };
    },
  },
  report_summary: {
    roles: ['admin'],
    description: 'สรุปรายงานแบบ aggregation: จำนวนเคส ความเสียหายรวม/เฉลี่ย/ต่ำสุด/สูงสุด จัดกลุ่มตามหมวด สถานะ แหล่งที่มา หรือเดือน (ยอดเงินคิดเฉพาะเคสที่ยืนยันแล้ว เหมือนแดชบอร์ด)',
    parameters: { type: 'object', required: ['group_by'], properties: {
      group_by: strProp('จัดกลุ่มตาม', { enum: ['category', 'status', 'source_type', 'month'] }),
      status: strProp('กรองเฉพาะสถานะ (ไม่ต้องใส่ถ้าผู้ใช้ไม่ได้ถามเจาะจง)', { enum: ['pending', 'verified', 'rejected'] }),
    } },
    async run({ db }, a) {
      let q = db.from('scam_reports').select('category_id, status, source_type, incident_date, created_at, loss_amount');
      if (a.status) q = q.eq('status', a.status);
      const [r, cm] = await Promise.all([q, categoryMap(db)]);
      const key: Record<string, (x: any) => string> = {
        category: (x) => cm.byId[x.category_id] ?? '-', status: (x) => x.status, source_type: (x) => x.source_type,
        month: (x) => String(x.incident_date ?? x.created_at).slice(0, 7) };
      const group: string = key[a.group_by] ? a.group_by : 'category';
      const verifiedOnly = !a.status && group !== 'status';
      const rows = caseAgg(check(r) as any[], key[group], group, verifiedOnly);
      const col = ({ category: 'c.name', status: 'r.status', source_type: 'r.source_type', month: "to_char(COALESCE(r.incident_date, r.created_at), 'YYYY-MM')" } as Record<string, string>)[group];
      const f = verifiedOnly ? " FILTER (WHERE r.status = 'verified')" : '';
      return { query: `SELECT ${col}, COUNT(*) AS cases, COUNT(*) FILTER (WHERE r.status = 'verified') AS verified,\n  SUM(r.loss_amount)${f}, AVG(r.loss_amount)${f}, MIN(r.loss_amount)${f}, MAX(r.loss_amount)${f}\nFROM scam_reports r JOIN scam_categories c ON c.id = r.category_id${a.status ? `\nWHERE r.status = '${a.status}'` : ''}\nGROUP BY ${col} ORDER BY 4 DESC`,
        rows, note: verifiedOnly ? MONEY_NOTE : undefined };
    },
  },
  sales_summary: {
    roles: ['admin'],
    description: 'สรุปยอดขาย: จำนวนคำสั่งซื้อ รายได้รวม/เฉลี่ย จัดกลุ่มตามชุดข้อมูล หมวด เดือน ลูกค้า license หรือช่องทางชำระเงิน (ค่าเริ่มต้นนับเฉพาะที่ชำระแล้ว)',
    parameters: { type: 'object', required: ['group_by'], properties: {
      group_by: strProp('จัดกลุ่มตาม', { enum: ['dataset', 'category', 'month', 'client', 'license_type', 'payment_method'] }),
      status: strProp('สถานะคำสั่งซื้อ (ค่าเริ่มต้น paid)', { enum: ['paid', 'pending', 'cancelled', 'refunded', 'all'] }),
      sort: strProp('เรียงลำดับตาม: revenue = ยอดเงินรวม (ค่าเริ่มต้น), orders = จำนวนครั้งที่ซื้อ ใช้ orders เมื่อถาม "ซื้อบ่อย/ซื้อมากที่สุด/กี่ครั้ง"', { enum: ['revenue', 'orders'] }),
      limit: numProp('จำนวนกลุ่มสูงสุด เช่น 5 สำหรับ top 5'),
    } },
    async run({ db }, a) {
      const status = a.status ?? 'paid';
      const byOrders = a.sort === 'orders';
      let q = db.from('marketplace_purchases').select('purchase_id, client_user_id, dataset_id, purchase_date, price_paid, status');
      if (status !== 'all') q = q.eq('status', status);
      const [p, d, u, pay, cm] = await Promise.all([q,
        db.from('marketplace_datasets').select('dataset_id, dataset_title, category_id, license_type'),
        db.from('users').select('id, full_name, email'),
        db.from('marketplace_payments').select('purchase_id, method, status').eq('status', 'success'), categoryMap(db)]);
      const ds = Object.fromEntries((check(d) as any[]).map((x) => [x.dataset_id, x]));
      const us = Object.fromEntries((check(u) as any[]).map((x) => [x.id, x.full_name || x.email]));
      const pm = Object.fromEntries((check(pay) as any[]).map((x) => [x.purchase_id, x.method]));
      const key: Record<string, (x: any) => string> = {
        dataset: (x) => ds[x.dataset_id]?.dataset_title ?? String(x.dataset_id),
        category: (x) => cm.byId[ds[x.dataset_id]?.category_id] ?? '-',
        month: (x) => String(x.purchase_date).slice(0, 7), client: (x) => us[x.client_user_id] ?? String(x.client_user_id),
        license_type: (x) => ds[x.dataset_id]?.license_type ?? '-', payment_method: (x) => pm[x.purchase_id] ?? 'ไม่มีการชำระ' };
      let rows = groupAgg(check(p) as any[], key[a.group_by] ?? key.dataset, (x) => num(x.price_paid), a.group_by)
        .map((g) => ({ [a.group_by]: g[a.group_by], orders: g.count, revenue: g.sum, avg_price: g.avg, min_price: g.min, max_price: g.max }));
      rows.sort((x, y) => byOrders ? (y.orders - x.orders) || (y.revenue - x.revenue) : (y.revenue - x.revenue));
      if (a.limit) rows = rows.slice(0, a.limit);
      const col = { dataset: 'd.dataset_title', category: 'c.name', month: "to_char(p.purchase_date, 'YYYY-MM')", client: 'u.full_name', license_type: 'd.license_type', payment_method: 'pay.method' }[a.group_by as string] ?? 'd.dataset_title';
      return { query: `SELECT ${col}, COUNT(*), SUM(p.price_paid), AVG(p.price_paid), MIN(p.price_paid), MAX(p.price_paid)\nFROM marketplace_purchases p JOIN marketplace_datasets d ON d.dataset_id = p.dataset_id JOIN scam_categories c ON c.id = d.category_id\n  JOIN users u ON u.id = p.client_user_id LEFT JOIN marketplace_payments pay ON pay.purchase_id = p.purchase_id AND pay.status = 'success'${status !== 'all' ? `\nWHERE p.status = '${status}'` : ''}\nGROUP BY ${col} ORDER BY ${byOrders ? 'COUNT(*) DESC, SUM(p.price_paid) DESC' : 'SUM(p.price_paid) DESC'}${a.limit ? ' LIMIT ' + a.limit : ''}`, rows };
    },
  },
  dataset_stats: {
    roles: ['admin'],
    description: 'ภาพรวมแต่ละชุดข้อมูล: จำนวนเคสในชุด จำนวนที่ขายได้ รายได้ คะแนนรีวิวเฉลี่ย และสถานะเผยแพร่',
    parameters: { type: 'object', properties: {} },
    async run({ db }) {
      const [d, rec, p, rv] = await Promise.all([
        db.from('marketplace_datasets').select('dataset_id, dataset_title, price, is_published'),
        db.from('marketplace_dataset_records').select('dataset_id'),
        db.from('marketplace_purchases').select('dataset_id, price_paid').eq('status', 'paid'),
        db.from('marketplace_dataset_reviews').select('dataset_id, rating')]);
      const R = check(rec) as any[], P = check(p) as any[], V = check(rv) as any[];
      const rows = (check(d) as any[]).map((x) => {
        const sold = P.filter((y) => y.dataset_id === x.dataset_id), rate = V.filter((y) => y.dataset_id === x.dataset_id);
        return { dataset_id: x.dataset_id, title: x.dataset_title, published: x.is_published, price: num(x.price),
          records: R.filter((y) => y.dataset_id === x.dataset_id).length, sold: sold.length,
          revenue: round2(sold.reduce((s, y) => s + num(y.price_paid), 0)),
          avg_rating: rate.length ? round2(rate.reduce((s, y) => s + y.rating, 0) / rate.length) : null };
      }).sort((a, b) => b.revenue - a.revenue);
      return { query: 'SELECT d.dataset_id, d.dataset_title, COUNT(DISTINCT dr.report_id) AS records, COUNT(DISTINCT p.purchase_id) AS sold,\n  SUM(p.price_paid) AS revenue, AVG(rv.rating) AS avg_rating\nFROM marketplace_datasets d LEFT JOIN marketplace_dataset_records dr ON ... LEFT JOIN marketplace_purchases p ON ... AND p.status = \'paid\' LEFT JOIN marketplace_dataset_reviews rv ON ...\nGROUP BY d.dataset_id', rows };
    },
  },

  // ===== agent: เช็กเบอร์/บัญชีซ้ำ (ทุก role) =====
  check_scammer: {
    roles: ['surveyor', 'client'],
    description: 'เช็กว่าเบอร์โทรหรือเลขบัญชีของมิจฉาชีพนี้เคยถูกแจ้งในระบบมาแล้วกี่ครั้ง (คืนเฉพาะตัวเลขสรุป ไม่มีข้อมูลผู้แจ้ง) ใช้ก่อนร่างรายงานทุกครั้งที่มีเบอร์หรือเลขบัญชี',
    parameters: { type: 'object', properties: { phone: strProp('เบอร์โทรมิจฉาชีพ'), account_no: strProp('เลขบัญชีมิจฉาชีพ') } },
    async run({ db }, a) {
      const rows = check(await db.rpc('scammer_report_count', { p_phone: a.phone ?? null, p_account: a.account_no ?? null })) as any[];
      return { query: `SELECT * FROM scammer_report_count(p_phone => '${a.phone ?? ''}', p_account => '${a.account_no ?? ''}')`,
        rows: rows.map((r) => ({ ...r, total_loss: num(r.total_loss) })),
        note: rows.length ? undefined : 'ไม่เคยถูกแจ้งมาก่อน' };
    },
  },
  // ===== agent: สรุปแพทเทิร์นกลโกงที่ AI แกะไว้ (admin) =====
  pattern_summary: {
    roles: ['admin'],
    description: 'สรุปรูปแบบ/มุกกลโกง (tactics) ที่พบบ่อย นับจำนวนเคสต่อรูปแบบ (ตรงกับแดชบอร์ด "กลวิธีที่พบบ่อย") พร้อมหมวดที่พบและความเสียหายของเคสที่ยืนยันแล้ว กรองตามหมวดหรือสถานะได้',
    parameters: { type: 'object', properties: {
      category: strProp('ชื่อหมวด (บางส่วนก็ได้)'),
      status: strProp('สถานะรายงาน', { enum: ['pending', 'verified', 'rejected'] }),
      limit: numProp('จำนวนรูปแบบสูงสุด (ค่าเริ่มต้น 15)'),
    } },
    async run({ db }, a) {
      let q = db.from('scam_reports').select('category_id, tactics, loss_amount, status').not('tactics', 'is', null);
      if (a.status) q = q.eq('status', a.status);
      const ids = await categoryIds(db, a.category);
      if (ids) q = q.in('category_id', ids.length ? ids : [-1]);
      const [r, cm] = await Promise.all([q, categoryMap(db)]);
      // แตก tactics ออกเป็นแถวละ 1 มุก แล้วจัดกลุ่มตามมุกอย่างเดียว (เหมือน view marketplace_v_tactic_summary)
      const flat: any[] = [];
      (check(r) as any[]).forEach((x) => (x.tactics ?? []).forEach((t: string) => flat.push({ ...x, t: String(t).trim(), cat: cm.byId[x.category_id] ?? '-' })));
      const cats: Record<string, Set<string>> = {};
      flat.forEach((x) => (cats[x.t] ??= new Set()).add(x.cat));
      const verifiedOnly = !a.status;
      const rows = caseAgg(flat, (x) => x.t, 'tactic', verifiedOnly)
        .sort((x, y) => y.cases - x.cases || y.total_loss - x.total_loss).slice(0, a.limit ?? 15)
        .map(({ min_loss, max_loss, ...g }) => ({ ...g, categories: [...cats[g.tactic as string]].join(', ') }));
      const f = verifiedOnly ? " FILTER (WHERE r.status = 'verified')" : '';
      return { query: `SELECT t.tactic, COUNT(*) AS cases, COUNT(*) FILTER (WHERE r.status = 'verified') AS verified,\n  SUM(r.loss_amount)${f}, AVG(r.loss_amount)${f}, string_agg(DISTINCT c.name, ', ') AS categories\nFROM scam_reports r CROSS JOIN LATERAL unnest(r.tactics) AS t(tactic)\n  JOIN scam_categories c ON c.id = r.category_id${a.status ? `\nWHERE r.status = '${a.status}'` : ''}\nGROUP BY t.tactic ORDER BY COUNT(*) DESC`,
        rows, note: verifiedOnly ? MONEY_NOTE : undefined };
    },
  },

  // ===== admin =====
  users_summary: {
    roles: [],
    description: 'ข้อมูลผู้ใช้: นับจำนวนผู้ใช้แยกตาม role หรือแสดงรายชื่อผู้ใช้ของ role ที่ระบุ',
    parameters: { type: 'object', properties: { role: strProp('ถ้าระบุจะแสดงรายชื่อของ role นี้', { enum: ['admin', 'client', 'surveyor', 'user'] }) } },
    async run({ db }, a) {
      if (a.role) {
        const rows = check(await db.from('users').select('id, full_name, email, role, created_at').eq('role', a.role).order('id')) as any[];
        return { query: `SELECT id, full_name, email, role, created_at FROM users WHERE role = '${a.role}'`, rows };
      }
      const all = check(await db.from('users').select('role, auth_id')) as any[];
      const rows = groupAgg(all, (x) => x.role, (x) => (x.auth_id ? 1 : 0), 'role').map((g) => ({ role: g.role, users: g.count, can_login: g.sum }));
      return { query: 'SELECT role, COUNT(*) AS users, COUNT(auth_id) AS can_login FROM users GROUP BY role', rows };
    },
  },

  // ===== เขียนข้อมูล (ต้องยืนยันก่อน) =====
  create_report: {
    roles: ['surveyor'], write: true, form: 'report',
    description: 'ร่างรายงานเคสใหม่จากเรื่องที่ผู้ใช้เล่า: แกะหมวด วันที่ ความเสียหาย เบอร์ เลขบัญชี และรูปแบบกลโกง (tactics) ให้ครบ ผู้ใช้จะตรวจ/แก้ในฟอร์มก่อนบันทึก (สถานะเริ่มต้น pending รอผู้ดูแลระบบยืนยัน)',
    parameters: { type: 'object', required: ['category', 'description'], properties: {
      category: strProp('ชื่อหมวดกลโกง (ตรงกับ list_categories) ถ้าไม่ตรงหมวดไหนเลยใช้ "อื่น ๆ"'), description: strProp('รายละเอียดเหตุการณ์'),
      category_other: strProp('ใช้เมื่อ category = "อื่น ๆ" เท่านั้น: ชื่อประเภทกลโกงสั้น ๆ เช่น "หลอกขายบัตรคอนเสิร์ต"'),
      scammer_bank: strProp('ธนาคาร/วอลเล็ทของบัญชีมิจฉาชีพ (ถ้าเรื่องเล่าบอก)', { enum: BANK_CODES }),
      incident_date: strProp('วันที่เกิดเหตุ รูปแบบ YYYY-MM-DD'), loss_amount: numProp('ความเสียหาย (บาท)'),
      scammer_phone: strProp('เบอร์มิจฉาชีพ'), scammer_account_no: strProp('เลขบัญชีมิจฉาชีพ'),
      consent_to_share: { type: 'boolean', description: 'true เฉพาะเมื่อเรื่องเล่าบอกชัดว่าผู้เสียหายยินยอม, false ถ้าไม่ยินยอม, ไม่พูดถึงให้เว้นไว้ (ห้ามเดา)' },
      tactics: { type: 'array', items: { type: 'string' }, description: 'รูปแบบ/มุกที่มิจฉาชีพใช้ วลีสั้น ๆ 2-5 ข้อ เช่น "แอบอ้างตำรวจ", "ข่มขู่ว่าพัวพันคดี", "ให้โอนเงินไปตรวจสอบ"' },
      summary: strProp('สรุปเหตุการณ์สั้น ๆ 1-3 ประโยค สำหรับใช้เป็นรายละเอียดรายงาน'),
    } },
    summary: (a) => `ร่างรายงานใหม่ หมวด "${a.category}" ความเสียหาย ${num(a.loss_amount).toLocaleString()} บาท: ${String(a.description).slice(0, 80)}`,
    // ตรวจจากข้อมูลที่ AI แกะได้จริง ว่ายังขาดอะไรที่ควรถามผู้เสียหายเพิ่ม (ไม่พึ่งให้ AI จำเอง)
    missing: (a) => {
      const m: string[] = [], has = (v: unknown) => v != null && String(v).trim() !== '';
      if (!has(a.incident_date)) m.push('วันที่เกิดเหตุ (วัน/เดือน/ปี โดยประมาณก็ได้)');
      if (a.loss_amount == null || a.loss_amount === '') m.push('ความเสียหาย: โอนเงินไปจริงหรือยัง และจำนวนกี่บาท (ไม่เสียเงินให้ใส่ 0)');
      if (!has(a.scammer_phone) && !has(a.scammer_account_no)) m.push('เบอร์โทร หรือเลขบัญชีที่มิจฉาชีพให้โอน (ใช้ตรวจว่าเคยถูกแจ้งมาก่อนไหม)');
      if (has(a.scammer_account_no) && !has(a.scammer_bank)) m.push('ธนาคาร/วอลเล็ทของบัญชีมิจฉาชีพ');
      if (!/(facebook|เฟซ|เฟส|line|ไลน์|tiktok|ติ๊กต็อก|instagram|ไอจี|เพจ|กลุ่ม|ลิงก์|link|http|โทร|sms|เว็บ|แอป)/i.test(`${a.description ?? ''} ${a.summary ?? ''}`))
        m.push('ช่องทางที่ถูกติดต่อ (เช่น ชื่อเพจ/กลุ่ม Facebook, LINE ID, ลิงก์, เบอร์ที่โทรมา)');
      if (typeof a.consent_to_share !== 'boolean') m.push('ผู้เสียหายยินยอมให้นำข้อมูลไปใช้/เผยแพร่แบบไม่ระบุตัวตนหรือไม่');
      return m;
    },
    async run({ db, userId }, a) {
      const ids = await categoryIds(db, a.category);
      if (!ids?.length) throw new Error(`ไม่พบหมวด "${a.category}"`);
      // ยินยอมเฉพาะเมื่อผู้ใช้เลือก "ยินยอม" ในฟอร์มจริง ๆ (ไม่ระบุ = ไม่ยินยอม ตาม PDPA)
      const now = new Date().toISOString(), consent = a.consent_to_share === true;
      const tactics = (Array.isArray(a.tactics) ? a.tactics : String(a.tactics ?? '').split(','))
        .map((t: string) => String(t).trim()).filter(Boolean).slice(0, 10);
      const row = { user_id: userId, category_id: ids[0], description: a.description || a.summary, loss_amount: num(a.loss_amount),
        tactics: tactics.length ? tactics : null, ai_drafted: true,
        ...(a.category_other ? { category_other: String(a.category_other).trim().slice(0, 100) } : {}),
        ...(a.scammer_bank && BANK_CODES.includes(a.scammer_bank) ? { scammer_bank: a.scammer_bank } : {}),
        incident_date: a.incident_date ? new Date(a.incident_date).toISOString() : now,
        scammer_phone: a.scammer_phone ?? null, scammer_account_no: a.scammer_account_no ?? null,
        status: 'pending', source_type: 'field_survey', consent_to_share: consent, consent_at: consent ? now : null, created_at: now };
      const rows = check(await db.from('scam_reports').insert(row).select('report_id, status, loss_amount, tactics')) as any[];
      return { query: 'INSERT INTO scam_reports (...) VALUES (...) RETURNING report_id', rows };
    },
  },
  set_report_status: {
    roles: ['admin'], write: true,
    description: 'เปลี่ยนสถานะรายงาน เป็น verified (ยืนยัน) หรือ rejected (ไม่ผ่าน) หรือ pending',
    parameters: { type: 'object', required: ['report_id', 'status'], properties: {
      report_id: numProp('รหัสรายงาน'), status: strProp('สถานะใหม่', { enum: ['verified', 'rejected', 'pending'] }) } },
    summary: (a) => `เปลี่ยนสถานะรายงาน #${a.report_id} เป็น ${a.status}`,
    async run({ db }, a) {
      const rows = check(await db.from('scam_reports').update({ status: a.status }).eq('report_id', a.report_id).select('report_id, status')) as any[];
      if (!rows.length) throw new Error('ไม่พบรายงาน หรือไม่มีสิทธิ์แก้');
      return { query: `UPDATE scam_reports SET status = '${a.status}' WHERE report_id = ${a.report_id}`, rows };
    },
  },
  set_dataset_published: {
    roles: ['admin'], write: true,
    description: 'เผยแพร่หรือซ่อนชุดข้อมูลจากแคตตาล็อก',
    parameters: { type: 'object', required: ['dataset_id', 'is_published'], properties: {
      dataset_id: numProp('รหัสชุดข้อมูล'), is_published: { type: 'boolean', description: 'true = เผยแพร่, false = ซ่อน' } } },
    summary: (a) => `${a.is_published ? 'เผยแพร่' : 'ซ่อน'}ชุดข้อมูล #${a.dataset_id}`,
    async run({ db }, a) {
      const rows = check(await db.from('marketplace_datasets').update({ is_published: !!a.is_published }).eq('dataset_id', a.dataset_id).select('dataset_id, dataset_title, is_published')) as any[];
      if (!rows.length) throw new Error('ไม่พบชุดข้อมูล หรือไม่มีสิทธิ์แก้');
      return { query: `UPDATE marketplace_datasets SET is_published = ${!!a.is_published} WHERE dataset_id = ${a.dataset_id}`, rows };
    },
  },
  cancel_purchase: {
    roles: ['client'], write: true,
    description: 'ยกเลิกคำสั่งซื้อที่ยังไม่ได้ชำระเงิน (pending)',
    parameters: { type: 'object', required: ['purchase_id'], properties: { purchase_id: numProp('รหัสคำสั่งซื้อ') } },
    summary: (a) => `ยกเลิกคำสั่งซื้อ #${a.purchase_id}`,
    async run({ db }, a) {
      const rows = check(await db.from('marketplace_purchases').update({ status: 'cancelled' }).eq('purchase_id', a.purchase_id).eq('status', 'pending').select('purchase_id, status')) as any[];
      if (!rows.length) throw new Error('ยกเลิกได้เฉพาะคำสั่งซื้อของตัวเองที่ยังเป็น pending');
      return { query: `UPDATE marketplace_purchases SET status = 'cancelled' WHERE purchase_id = ${a.purchase_id} AND status = 'pending'`, rows };
    },
  },
  revoke_api_key: {
    roles: ['client'], write: true,
    description: 'ยกเลิก API key ของฉัน',
    parameters: { type: 'object', required: ['key_id'], properties: { key_id: numProp('รหัส key') } },
    summary: (a) => `ยกเลิก API key #${a.key_id}`,
    async run({ db }, a) {
      const rows = check(await db.from('marketplace_api_keys').update({ is_active: false, revoked_at: new Date().toISOString() }).eq('key_id', a.key_id).select('key_id, key_prefix, is_active')) as any[];
      if (!rows.length) throw new Error('ไม่พบ key หรือไม่มีสิทธิ์แก้');
      return { query: `UPDATE marketplace_api_keys SET is_active = false, revoked_at = now() WHERE key_id = ${a.key_id}`, rows };
    },
  },
  change_user_role: {
    roles: [], write: true,
    description: 'เปลี่ยน role ของผู้ใช้ (admin เท่านั้น)',
    parameters: { type: 'object', required: ['email', 'role'], properties: {
      email: strProp('อีเมลผู้ใช้'), role: strProp('role ใหม่', { enum: ['admin', 'client', 'surveyor', 'user'] }) } },
    summary: (a) => `เปลี่ยน role ของ ${a.email} เป็น ${a.role}`,
    async run({ db }, a) {
      const rows = check(await db.from('users').update({ role: a.role }).eq('email', a.email).select('id, email, role')) as any[];
      if (!rows.length) throw new Error('ไม่พบผู้ใช้ หรือไม่มีสิทธิ์แก้');
      return { query: `UPDATE users SET role = '${a.role}' WHERE email = '${a.email}'`, rows };
    },
  },
};

const allowed = (name: string, role: string) => !!TOOLS[name] && (role === 'admin' || TOOLS[name].roles.includes(role));
const toolsFor = (role: string) => Object.entries(TOOLS).filter(([n]) => allowed(n, role))
  .map(([name, t]) => ({ type: 'function', function: { name, description: t.description + (t.write ? ' [แก้ข้อมูล: ระบบจะให้ผู้ใช้กดยืนยันก่อน]' : ''), parameters: t.parameters } }));

const ROLE_TH: Record<string, string> = { admin: 'ผู้ดูแลระบบ', analyst: 'นักวิเคราะห์', client: 'ลูกค้าองค์กร', surveyor: 'เจ้าหน้าที่ลงพื้นที่', user: 'ผู้ใช้ทั่วไป' };

function systemPrompt(role: string) {
  return `คุณคือผู้ช่วย AI ของระบบ "Scam Data Marketplace" (คลังข้อมูลกลโกงที่ผ่านการตรวจสอบ)
ผู้ใช้ตอนนี้มีบทบาท: ${role} (${ROLE_TH[role] ?? role}) วันนี้คือ ${todayBangkok()}
กฎ:
- ตอบเป็นภาษาไทย กระชับ สุภาพ (ถ้าผู้ใช้ถามภาษาอังกฤษให้ตอบภาษาอังกฤษ)
- ข้อมูลทุกอย่างต้องมาจาก tool เท่านั้น ห้ามเดาตัวเลขหรือข้อมูลเอง ถ้าไม่มี tool ที่ตอบได้ ให้บอกตรง ๆ ว่าถามเรื่องนี้ไม่ได้ในบทบาทนี้
- ถ้าต้องใช้หลาย tool เรียกได้เลย แล้วสรุปคำตอบจากผลลัพธ์ เช่น ตัวเลขสำคัญ อันดับ แนวโน้ม
- ไม่ต้องวาดตารางยาวซ้ำ เพราะหน้าเว็บแสดงตารางผลลัพธ์ให้แล้ว สรุปเป็นข้อความหรือรายการสั้น ๆ พอ
- เงินเป็นบาท ใส่คอมมาคั่นหลักพัน
- ตอบเป็นข้อความธรรมดา ห้ามใช้ markdown (ห้ามใช้ ** หรือ # หรือตาราง) ถ้าเป็นรายการให้ขึ้นบรรทัดใหม่แล้วขึ้นต้นด้วย •
- ถ้าผู้ใช้สั่งให้แก้ข้อมูล ให้เรียก tool ที่แก้ข้อมูลได้เลย ระบบจะแสดงปุ่มให้ผู้ใช้ยืนยันเอง
${role === 'surveyor' || role === 'admin' ? `
โหมดเล่าเรื่อง (agent): ถ้าผู้ใช้เล่าเหตุการณ์ที่โดนหลอกหรือเคสที่ไปเก็บมา ให้ทำตามลำดับนี้เอง
1. เรียก list_categories เพื่อเลือกหมวดที่ตรงที่สุด (ใช้ชื่อหมวดตามที่ระบบมีเท่านั้น)
   ถ้าไม่ตรงหมวดไหนเลย ให้ใช้หมวด "อื่น ๆ" แล้วใส่ category_other เป็นชื่อประเภทสั้น ๆ
2. ถ้ามีเบอร์โทรหรือเลขบัญชีมิจฉาชีพ ให้เรียก check_scammer ก่อน แล้วบอกผู้ใช้ว่าเคยถูกแจ้งกี่ครั้ง
3. แกะข้อมูลจากเรื่องเล่า: วันที่เกิดเหตุ (แปลง "เมื่อวาน" ฯลฯ เป็น YYYY-MM-DD จากวันนี้), ความเสียหายเป็นตัวเลขบาท (ไม่เสียเงิน = 0),
   เบอร์, เลขบัญชี, ธนาคาร (scammer_bank ถ้ามี), สรุปเหตุการณ์ (description ใส่ช่องทางที่ถูกติดต่อด้วย เช่น ชื่อเพจ/กลุ่ม/ลิงก์) และ tactics 2-5 ข้อ
   ถ้าไม่ชัดว่าเสียเงินจริงไหม (เช่น "ให้โอนมัดจำ" แต่ไม่บอกว่าโอนแล้ว) ห้ามใส่ loss_amount ให้เว้นไว้ ระบบจะแจ้งผู้ใช้ว่าต้องถามเพิ่ม
   ความยินยอม: ใส่ consent_to_share = true เฉพาะเมื่อเรื่องเล่าบอกชัดว่าผู้เสียหายยินยอม ถ้าไม่ได้พูดถึงให้เว้นไว้
   แล้วเตือนผู้ใช้ให้ถามผู้เสียหายและเลือกในฟอร์มก่อนบันทึก
4. เรียก create_report พร้อมข้อมูลทั้งหมด ผู้ใช้จะตรวจและแก้ในฟอร์มก่อนกดบันทึก
5. ถ้าเรื่องเล่าขาดข้อมูลสำคัญจนเดาหมวดไม่ได้ ให้ถามกลับ 1 คำถามก่อน ห้ามแต่งข้อมูลที่ผู้ใช้ไม่ได้เล่า (ไม่รู้ให้เว้นว่าง)
บอกผู้ใช้ด้วยว่ารายงานจะเป็นสถานะ "รอตรวจ" จนกว่าผู้ดูแลระบบจะยืนยัน` : ''}`;
}

async function llm(messages: unknown[], tools?: unknown[]) {
  const key = Deno.env.get('MARKETPLACE_GEMINI_API_KEY');
  if (!key) throw new Error('ยังไม่ได้ตั้ง secret MARKETPLACE_GEMINI_API_KEY ใน Edge Function');
  // Gemini 3 แนะนำให้ใช้ temperature ค่าเริ่มต้น จึงไม่กำหนด, reasoning_effort low = ตอบเร็วขึ้น
  const body: Record<string, unknown> = { model: MODEL, messages, reasoning_effort: 'low' };
  if (tools?.length) { body.tools = tools; body.tool_choice = 'auto'; }
  // 503 (โมเดลคนใช้เยอะชั่วคราว) / 429 (เรียกถี่เกิน) => รอแล้วลองใหม่เองสูงสุด 3 ครั้ง
  const waits = [1500, 4000, 8000];
  for (let attempt = 0; ; attempt++) {
    const res = await fetch(LLM_URL, { method: 'POST', headers: { 'Content-Type': 'application/json', Authorization: `Bearer ${key}` }, body: JSON.stringify(body) });
    if (res.ok) return (await res.json()).choices[0].message;
    const detail = (await res.text()).slice(0, 300);
    if ((res.status === 503 || res.status === 429) && attempt < waits.length) {
      console.warn(`Gemini ${res.status} ลองใหม่ครั้งที่ ${attempt + 1}`);
      await new Promise((r) => setTimeout(r, waits[attempt]));
      continue;
    }
    console.error(`Gemini API ${res.status}: ${detail}`);
    if (res.status === 503) throw new Error('ตอนนี้ AI ของ Google มีคนใช้เยอะ ลองส่งคำถามใหม่อีกครั้งในอีกสักครู่');
    if (res.status === 429) throw new Error('ถามถี่เกินโควต้าของ API key ชั่วคราว รอสักครู่แล้วลองใหม่');
    if (res.status === 403) throw new Error('API key นี้ใช้ Gemini ไม่ได้ (ต้องสร้าง key ใน project ใหม่ หรือเปิด billing) ดูรายละเอียดใน Logs');
    if (res.status === 401 || (res.status === 400 && /api.?key/i.test(detail))) throw new Error('API key ไม่ถูกต้อง เช็ก secret MARKETPLACE_GEMINI_API_KEY');
    throw new Error(`Gemini API ${res.status}: ${detail}`);
  }
}

async function runTool(ctx: Ctx, name: string, args: any) {
  try {
    const r = await TOOLS[name].run(ctx, args ?? {});
    return { tool: name, args, query: r.query, rows: r.rows.slice(0, ROWS_TO_UI), total: r.rows.length, note: r.note, ok: true };
  } catch (e) {
    return { tool: name, args, query: '', rows: [], total: 0, ok: false, error: (e as Error).message };
  }
}

// ---------------------------------------------------------------- marketplace_chat_logs
// บันทึกประวัติแชทลงตาราง marketplace_chat_logs (ด้วยสิทธิ์ผู้ใช้ => RLS บังคับว่าเป็นของตัวเอง)
// ถ้าบันทึกไม่สำเร็จ (เช่นยังไม่ได้รัน SQL) แชทยังทำงานต่อได้ แค่ไม่มีประวัติ
const UUID_RE = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;
const slimEvidence = (ev: any[]) => ev.map((e) => ({ tool: e.tool, args: e.args, query: e.query, ok: e.ok,
  error: e.error, note: e.note, total: e.total, rows: (e.rows ?? []).slice(0, 20) }));
async function saveLog(ctx: Ctx, conv: string | undefined, rows: Record<string, unknown>[]) {
  if (!conv || !UUID_RE.test(conv)) return;
  try {
    const { error } = await ctx.db.from('marketplace_chat_logs').insert(rows.map((r) => ({
      user_id: ctx.userId, conversation_id: conv, user_role: ctx.role, ...r })));
    if (error) console.error('marketplace_chat_logs insert:', error.message);
  } catch (e) { console.error('marketplace_chat_logs insert:', e); }
}

// ---------------------------------------------------------------- handler
Deno.serve(async (req) => {
  if (req.method === 'OPTIONS') return new Response('ok', { headers: cors });
  try {
    // client ที่แนบ JWT ของผู้ใช้ => ทุก query ติด RLS ตามสิทธิ์ของคนนั้น
    const db = createClient(Deno.env.get('SUPABASE_URL')!, Deno.env.get('SUPABASE_ANON_KEY')!, {
      global: { headers: { Authorization: req.headers.get('Authorization') ?? '' } },
    });
    const [{ data: role }, { data: userId }] = await Promise.all([db.rpc('app_role'), db.rpc('app_user_id')]);
    if (!role || !userId) return json({ error: 'ยังไม่ได้ล็อกอิน หรือบัญชียังไม่ผูกกับตาราง users' }, 401);
    const ctx: Ctx = { db, role, userId };
    const body = await req.json();
    const conv: string | undefined = body.conversation_id;

    // (1) ผู้ใช้กด "ยืนยัน" คำสั่งแก้ข้อมูล
    if (body.confirm) {
      const { tool, args } = body.confirm;
      if (!allowed(tool, role) || !TOOLS[tool].write) return json({ error: 'คำสั่งนี้ใช้ไม่ได้ในบทบาทของคุณ' }, 403);
      const ev = await runTool(ctx, tool, args);
      const reply = ev.ok ? 'ทำรายการเรียบร้อยแล้ว' : `ทำรายการไม่สำเร็จ: ${ev.error}`;
      await saveLog(ctx, conv, [
        { role: 'user', content: `✅ ยืนยัน: ${TOOLS[tool].summary?.(args ?? {}) ?? tool}` },
        { role: 'assistant', content: reply, tools_used: [tool], evidence: slimEvidence([ev]) }]);
      return json({ reply, evidence: [ev] });
    }

    // (2) คำถามปกติ: วน LLM <-> tool สูงสุด MAX_ROUNDS รอบ
    const history = (Array.isArray(body.messages) ? body.messages : []).slice(-10)
      .filter((m: any) => (m.role === 'user' || m.role === 'assistant') && typeof m.content === 'string')
      .map((m: any) => ({ role: m.role, content: m.content.slice(0, 4000) }));
    const messages: any[] = [{ role: 'system', content: systemPrompt(role) }, ...history];
    const tools = toolsFor(role);
    const evidence: any[] = [];
    const question = [...history].reverse().find((m: any) => m.role === 'user')?.content ?? '';
    // ส่งคำตอบกลับ + บันทึกคำถาม/คำตอบลง marketplace_chat_logs
    const respond = async (payload: { reply: string; pending_action?: any }) => {
      await saveLog(ctx, conv, [
        { role: 'user', content: question },
        { role: 'assistant', content: payload.reply || '(ไม่มีคำตอบ)', tools_used: evidence.map((e) => e.tool),
          evidence: slimEvidence(evidence), pending_action: payload.pending_action ?? null }]);
      return json({ ...payload, evidence, role });
    };

    for (let round = 0; round < MAX_ROUNDS; round++) {
      const msg = await llm(messages, tools);
      const calls = msg.tool_calls ?? [];
      if (!calls.length) return respond({ reply: msg.content ?? '' });
      // ส่ง tool_calls กลับไปตามเดิมทั้งก้อน (มี thought signature ของ Gemini 3 อยู่ข้างใน ต้องส่งคืนด้วย)
      messages.push({ role: 'assistant', content: msg.content ?? '', tool_calls: calls });

      for (const c of calls) {
        const name = c.function?.name;
        let args: any = {};
        try { args = JSON.parse(c.function?.arguments || '{}'); } catch { /* ignore */ }
        if (!allowed(name, role)) {
          messages.push({ role: 'tool', tool_call_id: c.id, content: 'ERROR: ไม่มี tool นี้ หรือบทบาทนี้ใช้ไม่ได้' });
          continue;
        }
        // คำสั่งแก้ข้อมูล: หยุดก่อน ส่งกลับไปให้ผู้ใช้กดยืนยัน
        if (TOOLS[name].write) {
          const miss: string[] = TOOLS[name].missing?.(args) ?? [];
          const base = msg.content || (miss.length ? 'ร่างรายงานให้แล้ว ตรวจและแก้ในฟอร์มก่อนกดบันทึก' : 'ต้องการทำรายการนี้ใช่ไหม กดยืนยันด้านล่างได้เลย');
          return respond({ reply: miss.length
              ? `${base}\n\nข้อมูลที่ยังขาด (ควรถามผู้เสียหายเพิ่ม แล้วเติมในฟอร์ม หรือเล่าเพิ่มในแชทให้ร่างใหม่):\n${miss.map((x) => '• ' + x).join('\n')}`
              : base,
            pending_action: { tool: name, args, summary: TOOLS[name].summary?.(args) ?? name, form: TOOLS[name].form } });
        }
        const ev = await runTool(ctx, name, args);
        evidence.push(ev);
        messages.push({ role: 'tool', tool_call_id: c.id,
          content: ev.ok ? JSON.stringify({ total_rows: ev.total, note: ev.note, rows: ev.rows.slice(0, ROWS_TO_LLM) }) : `ERROR: ${ev.error}` });
      }
    }
    const final = await llm([...messages, { role: 'user', content: 'สรุปคำตอบจากข้อมูลที่ได้ตอนนี้' }]);
    return respond({ reply: final.content ?? '' });
  } catch (e) {
    console.error(e);
    return json({ error: (e as Error).message }, 500);
  }
});
