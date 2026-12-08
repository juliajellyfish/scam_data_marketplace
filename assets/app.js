// =====================================================================
// ไฟล์กลางที่ทุกหน้าใช้ร่วมกัน: เชื่อม Supabase, เช็กล็อกอิน/role, แถบเมนู, ฟังก์ชันช่วย
// ต้องโหลดหลัง supabase-js และ config.js
// =====================================================================

// ทุกหน้ากำหนด <body data-base="../"> ถ้าอยู่ในโฟลเดอร์ย่อย เพื่อให้ลิงก์ถูก
const BASE = document.body.dataset.base || '';
const url = (p) => BASE + p;

const CONFIG_OK = typeof SUPABASE_URL === 'string' && SUPABASE_URL.startsWith('http')
  && typeof SUPABASE_ANON_KEY === 'string' && !SUPABASE_ANON_KEY.startsWith('YOUR_');
const db = CONFIG_OK ? window.supabase.createClient(SUPABASE_URL, SUPABASE_ANON_KEY) : null;

// หน้าแรกของแต่ละ role หลังล็อกอิน
const ROLE_HOME = {
  admin: 'company/admin.html',
  client: 'company/client.html',
  surveyor: 'company/surveyor.html',
  user: 'game/index.html',
};
// ลิงก์ไปฝั่งเกม: ใช้ GAME_URL ถ้ามี ไม่งั้นใช้หน้า game/ ในเว็บนี้
const GAME_EXTERNAL = typeof GAME_URL === 'string' && /^https?:\/\//.test(GAME_URL.trim());
const gameLink = () => GAME_EXTERNAL ? GAME_URL.trim() : url('game/index.html');
// หน้าแรกของ role (คืนค่าเป็นลิงก์ที่ใช้ได้เลย)
// ผู้เล่นเกมไปหน้า login?side=game ซึ่งจะส่งต่อไปเว็บเกมพร้อม session
const homeFor = (role) => role === 'user' ? url('login.html?side=game') : url(ROLE_HOME[role] || 'index.html');

// ---------- เข้าเกม: ล็อกอินกลางอยู่ที่เว็บนี้ ----------
// เว็บเกมอยู่คนละโดเมน (เบราว์เซอร์เก็บ session แยกโดเมน) จึงส่ง token ไปทาง #hash ของ URL
// supabase-js ฝั่งเกมอ่าน hash แบบนี้แล้วสร้าง session ให้เอง และลบ hash ออกจากแถบที่อยู่ (hash ไม่ถูกส่งไปที่เซิร์ฟเวอร์)
function gameUrlWithSession(s) {
  if (!GAME_EXTERNAL || !s) return gameLink();
  const now = Math.floor(Date.now() / 1000);
  const h = new URLSearchParams({
    access_token: s.access_token, refresh_token: s.refresh_token, token_type: 'bearer',
    expires_in: String(Math.max(60, (s.expires_at || now + 3600) - now)), expires_at: String(s.expires_at || now + 3600),
  });
  return GAME_URL.trim().replace(/#.*$/, '') + '#' + h;
}
// ล็อกอินอยู่ = ไปเกมพร้อม session / ยังไม่ล็อกอิน = ไปหน้า login โหมดเกม
async function goGame() {
  const s = db ? (await db.auth.getSession()).data.session : null;
  location.href = s ? gameUrlWithSession(s) : url('login.html?side=game');
}
const BRAND = 'Scam';   // ชื่อเว็บที่แสดงทุกหน้า
const ROLE_TH = {
  admin: 'ผู้ดูแลระบบ', analyst: 'นักวิเคราะห์', client: 'ลูกค้าองค์กร',
  surveyor: 'เจ้าหน้าที่ลงพื้นที่', user: 'ผู้ใช้ทั่วไป',
};
const STATUS_TH = {
  pending: 'รอตรวจ', verified: 'ยืนยันแล้ว', rejected: 'ไม่ผ่าน',
  paid: 'ชำระแล้ว', cancelled: 'ยกเลิก', refunded: 'คืนเงิน',
  success: 'สำเร็จ', failed: 'ไม่สำเร็จ',
};

// ---------- ฟังก์ชันช่วย ----------
const $ = (s, el = document) => el.querySelector(s);
const $$ = (s, el = document) => [...el.querySelectorAll(s)];
function esc(v) {
  return String(v ?? '').replace(/[&<>"']/g, (c) =>
    ({ '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;', "'": '&#39;' }[c]));
}
const money = (n) => '฿' + Number(n || 0).toLocaleString('th-TH', { maximumFractionDigits: 2 });
const fdate = (d) => d ? new Date(d).toLocaleDateString('th-TH', { day: 'numeric', month: 'short', year: 'numeric' }) : '-';
const fdatetime = (d) => d ? new Date(d).toLocaleString('th-TH', { day: 'numeric', month: 'short', year: '2-digit', hour: '2-digit', minute: '2-digit' }) : '-';
const badge = (s) => `<span class="badge ${esc(s)}">${esc(STATUS_TH[s] || s)}</span>`;
const stars = (r) => { const n = Math.round(r || 0); return `<span class="stars">${'★'.repeat(n)}${'☆'.repeat(5 - n)}</span>`; };

function toast(msg, isErr = false) {
  let t = $('#toast');
  if (!t) { t = document.createElement('div'); t.id = 'toast'; document.body.appendChild(t); }
  t.textContent = msg; t.className = isErr ? 'err' : ''; t.style.display = 'block';
  clearTimeout(t._h); t._h = setTimeout(() => (t.style.display = 'none'), isErr ? 5000 : 2800);
}
// แสดง error จาก Supabase เป็นภาษาคน
function fail(error, what = 'ทำรายการ') {
  console.error(error);
  let m = error?.message || String(error);
  if (error?.code === '23503' || /foreign key/i.test(m)) m = 'ลบไม่ได้ เพราะมีข้อมูลอื่นอ้างอิงอยู่ (เช่น รายงานหรือชุดข้อมูลที่ใช้หมวดนี้)';
  else if (error?.code === '23505' || /duplicate key/i.test(m)) m = 'มีข้อมูลนี้อยู่แล้ว (ซ้ำ)';
  else if (/row-level security/i.test(m)) m = 'ไม่มีสิทธิ์ (ติด RLS policy)';
  else if (/(column .* does not exist|Could not find the '.*' column)/i.test(m))
    m = 'ฐานข้อมูลยังไม่อัปเดต ให้รัน sql/marketplace_form_update.sql ใน Supabase ก่อน';
  else if (/Failed to fetch|NetworkError/i.test(m)) m = 'เชื่อมต่อเซิร์ฟเวอร์ไม่ได้ ลองเช็กอินเทอร์เน็ตแล้วลองใหม่';
  toast(`${what}ไม่สำเร็จ: ${m}`, true);
}

// ---------- ข้อความเตือนของฟอร์มเป็นภาษาไทย ----------
// เบราว์เซอร์เขียนข้อความเตือนตามภาษาเครื่อง (เช่น "Please fill out this field") ปนกับข้อความไทยที่ตั้งเอง
// ตอนช่องไม่ผ่าน (event invalid) จึงแทนด้วยข้อความไทย แล้วล้างทิ้งเมื่อแก้ค่าหรือกดปุ่มส่งใหม่ (ให้ตรวจใหม่ทุกครั้ง)
// ช่องที่หน้าเว็บตั้งข้อความเองอยู่แล้ว (เบอร์โทร เลขบัญชี รหัสผ่านไม่ตรงกัน) ไม่ยุ่ง
function thaiValidationMessage(el) {
  const v = el.validity;
  if (v.valueMissing) return el.type === 'checkbox' ? 'กรุณาติ๊กช่องนี้' : el.type === 'radio' ? 'กรุณาเลือกหนึ่งตัวเลือก'
    : el.tagName === 'SELECT' ? 'กรุณาเลือกจากรายการ' : 'กรุณากรอกช่องนี้';
  if (v.typeMismatch) return el.type === 'email' ? 'รูปแบบอีเมลไม่ถูกต้อง (ตัวอย่าง name@company.com)' : 'รูปแบบไม่ถูกต้อง';
  if (v.tooShort) return `ต้องมีอย่างน้อย ${el.minLength} ตัวอักษร (ตอนนี้ ${el.value.length})`;
  if (v.tooLong) return `ยาวได้ไม่เกิน ${el.maxLength} ตัวอักษร`;
  if (v.badInput) return 'กรุณากรอกเป็นตัวเลข';
  if (v.rangeUnderflow) return `ต้องไม่น้อยกว่า ${el.min}`;
  if (v.rangeOverflow) return `ต้องไม่มากกว่า ${el.max}`;
  if (v.stepMismatch) return 'ตัวเลขไม่ตรงตามขั้นที่กำหนด';
  if (v.patternMismatch) return el.title || 'รูปแบบไม่ถูกต้อง';
  return '';
}
function clearThaiMsg(el) {
  const m = el.dataset?.thMsg;
  if (m === undefined) return;
  if (el.validationMessage === m) el.setCustomValidity('');
  delete el.dataset.thMsg;
}
document.addEventListener('invalid', (e) => {
  const el = e.target;
  if (!el.setCustomValidity || el.validity.customError) return;
  const msg = thaiValidationMessage(el);
  if (msg) { el.setCustomValidity(msg); el.dataset.thMsg = msg; }
}, true);
// แก้ค่าแล้วล้าง (radio ล้างทั้งกลุ่ม) / กดปุ่มในฟอร์มแล้วล้างทั้งฟอร์มก่อนเบราว์เซอร์ตรวจ (กันค่าที่ใส่ด้วยโค้ดแล้วยังค้างข้อความเก่า)
// ใช้ event input อย่างเดียว (select/radio/checkbox ก็ส่ง input) ไม่ใช้ change เพราะช่องข้อความส่ง change ตอนเสีย focus
document.addEventListener('input', (e) => {
  const el = e.target;
  (el.type === 'radio' && el.name ? document.querySelectorAll(`input[type=radio][name="${CSS.escape(el.name)}"]`) : [el]).forEach(clearThaiMsg);
}, true);
document.addEventListener('click', (e) => {
  const f = e.target.closest?.('button, input[type=submit]')?.form;
  if (f) [...f.elements].forEach(clearThaiMsg);
}, true);

function showConfigNotice(where) {
  const box = document.createElement('div');
  box.className = 'notice container';
  box.innerHTML = 'ยังไม่ได้ใส่ค่า Supabase: เปิดไฟล์ <b>assets/config.js</b> แล้วใส่ Project URL และ anon key ก่อนนะ';
  (where || document.body).prepend(box);
}

// ---------- ล็อกอิน / role ----------
async function getProfile() {
  if (!db) return null;
  const { data: { session } } = await db.auth.getSession();
  if (!session) return null;
  // select * เพื่อให้ได้คอลัมน์ใหม่ (company_name, requested_role) ถ้ารัน SQL อัปเดตแล้ว และยังใช้ได้ถ้ายังไม่รัน
  const { data, error } = await db.from('users')
    .select('*').eq('auth_id', session.user.id).maybeSingle();
  if (error) { fail(error, 'อ่านข้อมูลผู้ใช้'); return null; }
  return data ? { ...data, authUser: session.user } : { missing: true, authUser: session.user };
}

// ใช้ที่หัวทุกหน้าใน company/: allowed = role ที่เข้าได้ (admin เข้าได้ทุกหน้าเสมอ)
async function requireRole(allowed) {
  if (!db) { showConfigNotice($('main')); throw new Error('no config'); }
  const p = await getProfile();
  // ส่ง ?buy=... ไปด้วย เพื่อให้ล็อกอินเสร็จแล้วกลับมาทำต่อจากเดิมได้
  if (!p) { location.href = url('login.html?next=' + encodeURIComponent(location.pathname + location.search)); throw new Error('not logged in'); }
  if (p.missing) {
    alertBox('บัญชีนี้ล็อกอินได้ แต่ยังไม่ได้ผูกกับตาราง users (ไม่มีแถวที่ auth_id ตรงกัน) ให้ admin ผูกให้ก่อน');
    throw new Error('profile missing');
  }
  if (p.role === 'user') {   // บัญชีผู้เล่นเกม หรือคนที่ขอเป็นเจ้าหน้าที่แต่ admin ยังไม่อนุมัติ
    if (p.requested_role || p.authUser?.user_metadata?.requested_role) { await db.auth.signOut(); location.href = url('login.html?msg=pending'); }
    else location.href = url('login.html?side=game');   // ผู้เล่นเกม: พาไปเกม
    throw new Error('no access');
  }
  if (p.role !== 'admin' && !allowed.includes(p.role)) {
    location.href = homeFor(p.role); throw new Error('wrong role');
  }
  renderTopbar(p);
  return p;
}
function alertBox(msg) {
  const m = $('main') || document.body;
  m.innerHTML = `<div class="container section"><div class="notice">${esc(msg)}</div>
    <button class="btn" onclick="logout()">ออกจากระบบ</button></div>`;
}
async function logout() {
  sessionStorage.clear();
  if (db) await db.auth.signOut();
  location.href = url('index.html');
}

// ---------- แถบเมนูด้านบน ----------
function renderTopbar(p, opts = {}) {
  const here = location.pathname.split('/').pop() || 'index.html';   // เปิดที่ "/" = หน้าแรก
  const links = [];
  if (opts.central) {
    // หน้าแรก = หน้ากลางของทั้งระบบ (เกม + คลังข้อมูล) ไม่มีเมนูของฝั่งใดฝั่งหนึ่ง
  } else if (p) {
    const r = p.role;
    if (r === 'surveyor' || r === 'admin') links.push(['company/surveyor.html', 'บันทึกรายงาน']);
    if (r === 'client' || r === 'admin') links.push(['company/client.html', 'ของฉัน']);
    links.push(['company/catalog.html', 'แคตตาล็อก']);
    if (r !== 'user') links.push(['company/chat.html', 'แชท AI']);
    if (r === 'admin') links.push(['company/admin.html', 'แอดมิน']);
  } else {
    links.push(['company/catalog.html', 'แคตตาล็อก']);
  }
  const tabs = links.map(([h, t]) =>
    `<a class="tab ${h.endsWith(here) ? 'active' : ''}" href="${url(h)}">${t}</a>`).join('');
  const search = opts.search ? `<div class="search"><input id="q" placeholder="ค้นหาชุดข้อมูล"></div>` : '<div class="spacer"></div>';
  const right = p
    ? `<div class="who"><b>${esc(p.company_name || p.full_name || p.email)}</b>${esc(ROLE_TH[p.role] || p.role)}</div>
       <button class="icon-btn" title="ออกจากระบบ" onclick="logout()">⎋</button>`
    : (opts.noLogin ? '' : `<a class="btn sky sm" href="${url('login.html')}">เข้าสู่ระบบ</a>`);
  const bar = document.createElement('header');
  bar.className = 'topbar';
  bar.innerHTML = `<div class="container">
      <a class="brand" href="${url('index.html')}"><span class="logo">🛡️</span><span>${BRAND}<small>${opts.central ? 'รู้ทันมิจฉาชีพ' : 'Data Marketplace'}</small></span></a>
      ${search}<nav class="nav">${tabs}</nav>
      <div class="tools"><a class="icon-btn" title="หน้าแรก" href="${url('index.html')}">⌂</a>${right}</div></div>`;
  $('header.topbar')?.remove();
  document.body.prepend(bar);
}

function renderFooter() {
  const f = document.createElement('footer');
  f.className = 'footer';
  f.innerHTML = `<div class="container">
    <div><div class="brand"><span class="logo">🛡️</span><span>${BRAND}</span></div>
      <p>ระบบคลังข้อมูลและจำลองสถานการณ์ฝึกรู้ทันมิจฉาชีพ<br>โครงงาน AIE313</p></div>
    <div><h4>คลังข้อมูล</h4><a href="${url('login.html?side=company')}">เข้าสู่ระบบคลังข้อมูล</a></div>
    <div><h4>ฝึกรู้ทัน</h4><a href="${url('login.html?side=game')}" onclick="event.preventDefault();goGame()">เกมจำลองสถานการณ์ →</a></div>
    <div><h4>โดนหลอก แจ้งเหตุ</h4><a href="tel:1441">สายด่วน AOC 1441</a><a href="https://www.thaipoliceonline.go.th" target="_blank" rel="noopener">แจ้งความออนไลน์ ↗</a></div>
  </div>`;
  document.body.appendChild(f);
}

// tabs ในหน้า: <div class="tabs"><button data-tab="x"> + <section class="panel" id="x">
function setupTabs(onChange) {
  $$('.tabs button').forEach((b) => b.addEventListener('click', () => {
    $$('.tabs button').forEach((x) => x.classList.toggle('active', x === b));
    $$('.panel').forEach((p) => p.classList.toggle('active', p.id === b.dataset.tab));
    onChange && onChange(b.dataset.tab);
  }));
}
function openModal(id) { $('#' + id).classList.add('open'); }
function closeModal(id) { $('#' + id).classList.remove('open'); }
document.addEventListener('click', (e) => { if (e.target.classList?.contains('modal')) e.target.classList.remove('open'); });

// ดึงหมวดหมู่ทั้งหมดเป็น map {id: name}
async function loadCategories() {
  const { data, error } = await db.from('scam_categories').select('id, name').order('name');
  if (error) { fail(error, 'โหลดหมวดหมู่'); return { list: [], map: {} }; }
  return { list: data, map: Object.fromEntries(data.map((c) => [c.id, c.name])) };
}

// แปลงแถวเป็นไฟล์ CSV แล้วดาวน์โหลด
function downloadCSV(rows, filename) {
  if (!rows.length) return;
  const cols = Object.keys(rows[0]);
  const q = (v) => `"${String(v ?? '').replace(/"/g, '""')}"`;
  const csv = '﻿' + [cols.join(','), ...rows.map((r) => cols.map((c) => q(r[c])).join(','))].join('\n');
  const a = document.createElement('a');
  a.href = URL.createObjectURL(new Blob([csv], { type: 'text/csv;charset=utf-8' }));
  a.download = filename; a.click();
}
async function sha256Hex(text) {
  const buf = await crypto.subtle.digest('SHA-256', new TextEncoder().encode(text));
  return [...new Uint8Array(buf)].map((b) => b.toString(16).padStart(2, '0')).join('');
}
