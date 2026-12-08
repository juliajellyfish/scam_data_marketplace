// =====================================================================
// export_dataset.mjs : ส่งออกข้อมูลจริงจาก Supabase เป็น CSV (1 ไฟล์ต่อตาราง) แล้วรวมเป็น zip
// ใช้แค่ anon key ใน assets/config.js + ล็อกอินบัญชี admin (สิทธิ์อ่านคุมด้วย RLS) ไม่ใช้ service_role key
//
// วิธีใช้ (ไม่ต้องติดตั้งแพ็กเกจ ใช้ Node 18+):
//   node tools/export_dataset.mjs
//   -> ถามอีเมล/รหัสผ่าน admin แล้วได้ ../dataset_export/*.csv และ ../AIE313_dataset.zip (อยู่นอกโฟลเดอร์เว็บ ไม่ขึ้น git)
// =====================================================================
import { readFileSync, writeFileSync, mkdirSync, rmSync, existsSync } from 'node:fs';
import { resolve, dirname } from 'node:path';
import { fileURLToPath } from 'node:url';
import { execFileSync } from 'node:child_process';
import { createInterface } from 'node:readline/promises';

const ROOT = resolve(dirname(fileURLToPath(import.meta.url)), '..');
const OUT_DIR = resolve(ROOT, '..', 'dataset_export');
const ZIP = resolve(ROOT, '..', 'AIE313_dataset.zip');

const TABLES = [
  // ส่วนกลาง
  'users', 'scam_categories', 'scam_reports', 'scam_evidences', 'warning_articles',
  // Marketplace
  'marketplace_datasets', 'marketplace_dataset_records', 'marketplace_purchases', 'marketplace_payments',
  'marketplace_api_keys', 'marketplace_download_logs', 'marketplace_dataset_reviews', 'marketplace_chat_logs',
  // เกมจำลองสถานการณ์ (ถ้าอ่านไม่ได้จะข้าม)
  'scam_scenarios', 'scenario_source_reports', 'simulation_results', 'simulation_chat_logs', 'chat_logs',
];
// คอลัมน์ที่ไม่ควรเผยแพร่ใน dataset
const DROP_COLS = new Set(['key_hash', 'auth_id']);

const cfg = readFileSync(resolve(ROOT, 'assets', 'config.js'), 'utf8');
const pick = (name) => cfg.match(new RegExp(`${name}\\s*=\\s*'([^']+)'`))?.[1];
const URL_ = pick('SUPABASE_URL'), KEY = pick('SUPABASE_ANON_KEY');
if (!URL_ || !KEY) throw new Error('อ่าน SUPABASE_URL / SUPABASE_ANON_KEY จาก assets/config.js ไม่ได้');

const rl = createInterface({ input: process.stdin, output: process.stdout });
const email = process.env.ADMIN_EMAIL || await rl.question('อีเมล admin: ');
const password = process.env.ADMIN_PASSWORD || await rl.question('รหัสผ่าน: ');
rl.close();

const login = await fetch(`${URL_}/auth/v1/token?grant_type=password`, {
  method: 'POST', headers: { apikey: KEY, 'Content-Type': 'application/json' },
  body: JSON.stringify({ email, password }),
});
const session = await login.json();
if (!login.ok) throw new Error('ล็อกอินไม่สำเร็จ: ' + (session.error_description || session.msg || login.status));
const headers = { apikey: KEY, Authorization: `Bearer ${session.access_token}` };

// ผู้ใช้ที่สมัครด้วยอีเมลจริง (ไม่ใช่โดเมนสมมติ example.com / *.example) ปิดอีเมล ชื่อ เบอร์ ชื่อบริษัท
// แล้วแทนค่าเดียวกันในทุกตาราง (เช่นผลลัพธ์ในประวัติแชทที่มีรายชื่อผู้ใช้) ก่อนใส่ใน dataset
const FAKE_DOMAIN = /(^|\.)example(\.com)?$/i;
const MASK = [];   // [ค่าจริง, ค่าที่ใช้แทน]
function maskUsers(users) {
  return users.map((u) => {
    if (FAKE_DOMAIN.test(String(u.email ?? '').split('@')[1] ?? '')) return u;
    const m = { email: `user${u.id}@masked.example`, full_name: `ผู้ใช้ #${u.id}`, phone: null, company_name: null };
    for (const k of Object.keys(m)) if (u[k] && String(u[k]).length >= 3) MASK.push([String(u[k]), m[k] ?? '(ปิดข้อมูล)']);
    return { ...u, ...m };
  });
}
const scrub = (s) => MASK.reduce((x, [real, fake]) => x.split(real).join(fake), s);

const cell = (v) => {
  if (v === null || v === undefined) return '';
  const s = scrub(typeof v === 'object' ? JSON.stringify(v) : String(v));
  return /[",\r\n]/.test(s) ? `"${s.replace(/"/g, '""')}"` : s;
};

async function fetchAll(table) {
  const rows = [], size = 1000;
  for (let from = 0; ; from += size) {
    const r = await fetch(`${URL_}/rest/v1/${table}?select=*`, { headers: { ...headers, Range: `${from}-${from + size - 1}` } });
    if (!r.ok) throw new Error(`${r.status} ${(await r.text()).slice(0, 120)}`);
    const page = await r.json();
    rows.push(...page);
    if (page.length < size) return rows;
  }
}

if (existsSync(OUT_DIR)) rmSync(OUT_DIR, { recursive: true });
mkdirSync(OUT_DIR, { recursive: true });

const summary = [];
for (const t of TABLES) {
  try {
    let rows = await fetchAll(t);
    if (t === 'users') {
      rows = maskUsers(rows);
      const n = rows.filter((u) => String(u.email).endsWith('@masked.example')).length;
      if (n) console.log(`  (ปิดข้อมูลผู้ใช้ที่สมัครด้วยอีเมลจริง ${n} บัญชี)`);
    }
    const cols = [...new Set(rows.flatMap((r) => Object.keys(r)))].filter((c) => !DROP_COLS.has(c));
    // ใส่ BOM ให้ Excel เปิดภาษาไทยได้ถูก
    const csv = '﻿' + [cols.join(','), ...rows.map((r) => cols.map((c) => cell(r[c])).join(','))].join('\r\n') + '\r\n';
    writeFileSync(resolve(OUT_DIR, `${t}.csv`), csv, 'utf8');
    summary.push([t, rows.length]);
    console.log(`✓ ${t.padEnd(30)} ${rows.length} แถว`);
  } catch (e) {
    console.log(`✗ ${t.padEnd(30)} ข้าม (${e.message})`);
  }
}

writeFileSync(resolve(OUT_DIR, 'README.txt'),
  `AIE313 Scam Data Marketplace - ชุดข้อมูล (export ${new Date().toISOString()})\r\n` +
  `ข้อมูลทั้งหมดเป็นข้อมูลจำลอง เบอร์โทร/เลขบัญชี/อีเมลไม่ใช่ของจริง\r\n` +
  `บัญชีที่สมัครทดสอบด้วยอีเมลจริงถูกปิดอีเมล/ชื่อ/เบอร์ (แสดงเป็น userN@masked.example)\r\n` +
  `ไม่รวมคอลัมน์: ${[...DROP_COLS].join(', ')}\r\n\r\n` +
  summary.map(([t, n]) => `${t}.csv\t${n} แถว`).join('\r\n') + '\r\n', 'utf8');

if (existsSync(ZIP)) rmSync(ZIP);
// Windows 10+ / macOS / Linux มี tar ที่สร้าง zip ได้ (-a เลือกรูปแบบจากนามสกุล)
const TAR = process.platform === 'win32' ? resolve(process.env.SystemRoot || 'C:/Windows', 'System32', 'tar.exe') : 'tar';
execFileSync(TAR, ['-a', '-c', '-f', ZIP, '-C', OUT_DIR, '.'], { stdio: 'inherit' });
console.log(`\nเสร็จแล้ว: ${ZIP}`);
