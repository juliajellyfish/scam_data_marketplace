// =====================================================================
// แดชบอร์ด (ใช้ในหน้า analyst + admin + surveyor)
//   * อ่านผลสรุปจาก SQL view (sql/marketplace_dashboard_views.sql)
//     ถ้ายังไม่ได้รัน SQL => คำนวณแบบเดียวกันในเบราว์เซอร์แทน และบอกว่ายังไม่มี view
//   * กราฟแท่งแนวนอน / แนวตั้ง ทำด้วย HTML+CSS ล้วน มี tooltip ตอนชี้หรือกด Tab
//   * กล่องยืนยัน/กรอกข้อความ ใช้ SweetAlert2 (ถ้าโหลดไม่ได้ใช้ confirm/prompt ของเบราว์เซอร์)
// =====================================================================

// ---------- กล่องยืนยัน ----------
async function confirmBox(title, text = '', { ok = 'ยืนยัน', danger = false } = {}) {
  if (!window.Swal) return confirm(text ? `${title}\n\n${text}` : title);
  const r = await Swal.fire({
    title, text, icon: danger ? 'warning' : 'question', showCancelButton: true, focusCancel: danger,
    confirmButtonText: ok, cancelButtonText: 'ยกเลิก', reverseButtons: true,
    customClass: { confirmButton: danger ? 'btn danger-solid' : 'btn', cancelButton: 'btn ghost' }, buttonsStyling: false,
  });
  return r.isConfirmed;
}
async function promptBox(title, value = '', { label = '', placeholder = '', max = 100 } = {}) {
  if (!window.Swal) return prompt(title, value);
  const r = await Swal.fire({
    title, input: 'text', inputLabel: label, inputValue: value, inputPlaceholder: placeholder,
    inputAttributes: { maxlength: String(max) }, showCancelButton: true,
    confirmButtonText: 'บันทึก', cancelButtonText: 'ยกเลิก', reverseButtons: true,
    customClass: { confirmButton: 'btn', cancelButton: 'btn ghost' }, buttonsStyling: false,
    inputValidator: (v) => (!v.trim() ? 'กรุณากรอกข้อมูล' : undefined),
  });
  return r.isConfirmed ? r.value : null;
}

// ---------- คำนวณสถิติ (ใช้ตอนยังไม่มี view) ----------
function statsOf(values) {
  const v = values.map(Number).filter((x) => !Number.isNaN(x));
  if (!v.length) return { count: 0, sum: 0, avg: null, max: null, min: null, sd: null };
  const sum = v.reduce((s, x) => s + x, 0), avg = sum / v.length;
  const sd = Math.sqrt(v.reduce((s, x) => s + (x - avg) ** 2, 0) / v.length);   // STDDEV_POP
  const r2 = (x) => Math.round(x * 100) / 100;
  return { count: v.length, sum, avg: r2(avg), max: Math.max(...v), min: Math.min(...v), sd: r2(sd) };
}
const monthKey = (d) => d ? String(d).slice(0, 7) : null;   // 'YYYY-MM'
function lossStats(list) {
  const s = statsOf(list.map((r) => r.loss_amount ?? 0));
  return { total_loss: s.sum, avg_loss: s.avg, max_loss: s.max, min_loss: s.min, sd_loss: s.sd };
}
function countBy(list, key) {
  const m = {};
  list.forEach((x) => { const k = key(x); if (k != null) m[k] = (m[k] || []).concat([x]); });
  return m;
}

// view เดียวกันกับใน SQL แต่คำนวณจากแถวที่โหลดมาแล้ว (base = { reports, purchases, datasets, records, reviews, cats, users })
const DASH_LOCAL = {
  v_report_kpi: ({ reports: R }) => {
    const v = R.filter((r) => r.status === 'verified');
    return [{ total_reports: R.length, pending: R.filter((r) => r.status === 'pending').length, verified: v.length,
      rejected: R.filter((r) => r.status === 'rejected').length, field_reports: R.filter((r) => r.source_type === 'field_survey').length,
      consented: R.filter((r) => r.consent_to_share).length, ...lossStats(v) }];
  },
  v_report_by_category: ({ reports: R, cats, datasets = [] }) => cats.list.map((c) => {
    const rs = R.filter((r) => r.category_id === c.id), v = rs.filter((r) => r.status === 'verified');
    return { category_id: c.id, category_name: c.name, description: c.description, total_reports: rs.length,
      pending: rs.filter((r) => r.status === 'pending').length, verified: v.length, ...lossStats(v),
      datasets: datasets.filter((d) => d.category_id === c.id).length };
  }),
  v_reports_monthly: ({ reports: R }) => Object.entries(countBy(R, (r) => monthKey(r.incident_date || r.created_at))).map(([month, rs]) => {
    const v = rs.filter((r) => r.status === 'verified');
    return { month, total_reports: rs.length, verified: v.length, total_loss: lossStats(v).total_loss };
  }),
  v_tactic_summary: ({ reports: R }) => {
    const m = {}; R.forEach((r) => (r.tactics || []).forEach((t) => (m[t] = (m[t] || 0) + 1)));
    return Object.entries(m).map(([tactic, total_reports]) => ({ tactic, total_reports }));
  },
  v_sales_kpi: ({ purchases: P }) => {
    const paid = P.filter((p) => p.status === 'paid'), s = statsOf(paid.map((p) => p.price_paid));
    return [{ paid_orders: paid.length, pending_orders: P.filter((p) => p.status === 'pending').length,
      clients: new Set(paid.map((p) => p.client_user_id)).size, revenue: s.sum, avg_order: s.avg, max_order: s.max, min_order: s.min }];
  },
  v_sales_by_dataset: ({ purchases: P, datasets: D, records = [], reviews = [], cats }) => D.map((d) => {
    const ps = P.filter((p) => p.dataset_id === d.dataset_id && p.status === 'paid'), s = statsOf(ps.map((p) => p.price_paid));
    const rt = statsOf(reviews.filter((r) => r.dataset_id === d.dataset_id).map((r) => r.rating));
    return { dataset_id: d.dataset_id, dataset_title: d.dataset_title, category_name: cats.map[d.category_id], price: d.price,
      is_published: d.is_published, orders: ps.length, revenue: s.sum, avg_price: s.avg, max_price: s.max, min_price: s.min,
      avg_rating: rt.avg, records: records.filter((r) => r.dataset_id === d.dataset_id).length };
  }),
  v_sales_monthly: ({ purchases: P }) => Object.entries(countBy(P.filter((p) => p.status === 'paid'), (p) => monthKey(p.purchase_date)))
    .map(([month, ps]) => ({ month, orders: ps.length, revenue: statsOf(ps.map((p) => p.price_paid)).sum })),
  // ผลงานของฉัน (base.reports = รายงานของตัวเองเท่านั้น) เงินคิดทุกสถานะยกเว้น "ไม่ผ่าน"
  v_my_report_kpi: ({ reports: R }) => [{ total_reports: R.length, pending: R.filter((r) => r.status === 'pending').length,
    verified: R.filter((r) => r.status === 'verified').length, rejected: R.filter((r) => r.status === 'rejected').length,
    consented: R.filter((r) => r.consent_to_share).length, ai_drafted: R.filter((r) => r.ai_drafted).length,
    ...lossStats(R.filter((r) => r.status !== 'rejected')) }],
  v_my_report_by_category: ({ reports: R, cats }) => Object.entries(countBy(R, (r) => r.category_id)).map(([id, rs]) => ({
    category_id: +id, category_name: cats.map[id], total_reports: rs.length, verified: rs.filter((r) => r.status === 'verified').length,
    pending: rs.filter((r) => r.status === 'pending').length, ...lossStats(rs.filter((r) => r.status !== 'rejected')) })),
  v_my_reports_monthly: ({ reports: R }) => Object.entries(countBy(R, (r) => monthKey(r.incident_date || r.created_at))).map(([month, rs]) => ({
    month, total_reports: rs.length, verified: rs.filter((r) => r.status === 'verified').length,
    total_loss: lossStats(rs.filter((r) => r.status !== 'rejected')).total_loss })),
  v_users_by_role: ({ users: U }) => Object.entries(countBy(U, (u) => u.role)).map(([role, us]) => ({ role, total_users: us.length,
    can_login: us.filter((u) => u.auth_id).length, pending_requests: us.filter((u) => u.requested_role).length })),
};

// view อยู่ใน public ชื่อขึ้นต้นด้วย marketplace_ (เช่น marketplace_v_report_kpi) แยกจากของเว็บเกม
// ถ้ายังไม่ได้รัน SQL => คำนวณจาก base แทน (ผลเท่ากัน)
const VIEW_PREFIX = 'marketplace_';
const dashMissing = new Set();
async function viewOr(name, base) {
  const { data, error } = await db.from(VIEW_PREFIX + name).select('*');
  if (!error) { dashMissing.delete(name); return data; }
  const missing = /PGRST205|42P01|does not exist|schema cache/i.test(`${error.code} ${error.message}`);
  if (!missing) throw error;
  dashMissing.add(name);
  return DASH_LOCAL[name](typeof base === 'function' ? await base() : base);
}
function srcNote(name) {
  return dashMissing.has(name)
    ? `<span class="src warn" title="ยังไม่ได้รัน sql/marketplace_dashboard_views.sql">คำนวณในเบราว์เซอร์ (ยังไม่มี view ${VIEW_PREFIX}${esc(name)})</span>`
    : `<span class="src">ที่มา: SQL view <code>${VIEW_PREFIX}${esc(name)}</code></span>`;
}
function missingNotice(names) {
  return names.some((n) => dashMissing.has(n)) ? `<div class="notice">ยังไม่ได้สร้าง SQL view ของแดชบอร์ด ตอนนี้คำนวณตัวเลขในเบราว์เซอร์แทน (ผลเท่ากัน)
    ให้รัน <b>sql/marketplace_rename_tables.sql</b> แล้ว <b>sql/marketplace_dashboard_views.sql</b> ใน Supabase</div>` : '';
}

// ---------- ตัวเลข ----------
const num = (n) => n == null ? '–' : Number(n).toLocaleString('th-TH', { maximumFractionDigits: 2 });
const moneyOr = (n) => n == null ? '–' : money(n);
const MONTH_TH = ['ม.ค.', 'ก.พ.', 'มี.ค.', 'เม.ย.', 'พ.ค.', 'มิ.ย.', 'ก.ค.', 'ส.ค.', 'ก.ย.', 'ต.ค.', 'พ.ย.', 'ธ.ค.'];
const monthTH = (k) => { const [y, m] = k.split('-').map(Number); return `${MONTH_TH[m - 1]} ${String(y + 543).slice(2)}`; };

// เติมเดือนที่ไม่มีข้อมูลให้เป็น 0 (กราฟต้องไม่ข้ามเดือน) และตัดตามช่วงที่เลือก (0 = ทั้งหมด)
function fillMonths(rows, months = 12) {
  const keys = rows.map((r) => r.month).filter(Boolean).sort();
  if (!keys.length) return [];
  const step = (k, d) => { const [y, m] = k.split('-').map(Number); const t = new Date(y, m - 1 + d, 1); return `${t.getFullYear()}-${String(t.getMonth() + 1).padStart(2, '0')}`; };
  const now = step(new Date().toISOString().slice(0, 7), 0);
  const end = keys.at(-1) > now ? keys.at(-1) : now;
  let start = keys[0];
  if (months) { const s = step(end, -(months - 1)); if (s > start) start = s; }
  const by = Object.fromEntries(rows.map((r) => [r.month, r]));
  const out = [];
  for (let k = start; k <= end; k = step(k, 1)) out.push(by[k] || { month: k });
  return out;
}

// ---------- KPI ----------
function kpiTiles(items) {
  return items.map(([n, l, sub, cls = '']) => `<div class="stat ${cls}"><div class="n">${n}</div><div class="l">${l}</div>${sub ? `<div class="sub">${sub}</div>` : ''}</div>`).join('');
}

// ---------- กราฟ ----------
// tooltip: data-tip="หัวข้อ|บรรทัด 2|บรรทัด 3"
function tipAttr(lines) { return `data-tip="${esc(lines.filter(Boolean).join('|'))}" tabindex="0"`; }

// แท่งแนวนอน เรียงจากมากไปน้อย (ซีรีส์เดียว => สีเดียว)
function hbarChart(rows, { label, value, fmt = num, tip = () => [], empty = 'ยังไม่มีข้อมูล', limit = 10 } = {}) {
  const list = rows.slice().sort((a, b) => value(b) - value(a)).slice(0, limit);
  if (!list.length || list.every((r) => !value(r))) return `<div class="empty">${empty}</div>`;
  const max = Math.max(...list.map(value), 1);
  return `<div class="hbars">${list.map((r) => `<div class="hb" ${tipAttr([label(r), ...tip(r)])}>
    <span class="hb-l">${esc(label(r))}</span>
    <span class="hb-track"><span class="hb-bar" style="width:${(value(r) / max * 100).toFixed(2)}%"></span></span>
    <span class="hb-v">${fmt(value(r))}</span></div>`).join('')}</div>`;
}

// ขีดสเกลแกน y ให้เป็นเลขกลม ๆ
function niceTicks(max, n = 4) {
  if (!max) return [0, 1];
  const raw = max / n, p = 10 ** Math.floor(Math.log10(raw));
  const step = [1, 2, 2.5, 5, 10].map((m) => m * p).find((s) => s >= raw);
  const top = Math.ceil(max / step) * step;
  return Array.from({ length: Math.round(top / step) + 1 }, (_, i) => i * step);
}
const compact = (n) => n >= 1e6 ? `${+(n / 1e6).toFixed(1)}M` : n >= 1e3 ? `${+(n / 1e3).toFixed(1)}k` : String(n);

// แท่งแนวตั้งรายเดือน (ซีรีส์เดียว) ไม่ใส่ตัวเลขทุกแท่ง: ป้ายค่าเฉพาะแท่งสูงสุด ที่เหลือดูจาก tooltip
function colChart(rows, { value, fmt = num, tip = () => [], empty = 'ยังไม่มีข้อมูลในช่วงนี้', axisFmt = compact } = {}) {
  if (!rows.length || rows.every((r) => !value(r))) return `<div class="empty">${empty}</div>`;
  const vals = rows.map((r) => Number(value(r) || 0)), max = Math.max(...vals);
  const ticks = niceTicks(max), top = ticks.at(-1);
  const peak = vals.indexOf(max), every = Math.ceil(rows.length / 12), mob = Math.max(every, Math.ceil(rows.length / 4));
  return `<div class="cols">
    <div class="cols-y">${ticks.slice().reverse().map((t) => `<span>${axisFmt(t)}</span>`).join('')}</div>
    <div class="cols-plot">
      <div class="cols-grid">${ticks.map(() => '<i></i>').join('')}</div>
      <div class="cols-bars">${rows.map((r, i) => `<div class="col" ${tipAttr([monthTH(r.month), ...tip(r)])}>
        ${i === peak ? `<span class="col-peak" style="bottom:${(vals[i] / top * 100).toFixed(2)}%">${fmt(vals[i])}</span>` : ''}
        <span class="col-bar" style="height:${(vals[i] / top * 100).toFixed(2)}%"></span></div>`).join('')}</div>
      <div class="cols-x">${rows.map((r, i) => { const back = rows.length - 1 - i;   // นับจากเดือนล่าสุดย้อนกลับ ป้ายไม่ชนกัน
        return `<span class="${back % mob === 0 ? 'key' : ''}">${back % every === 0 ? monthTH(r.month) : ''}</span>`; }).join('')}</div>
    </div></div>`;
}

// การ์ดกราฟ: หัวข้อ + ที่มา + เนื้อหา
function chartCard(title, view, body, sub = '') {
  return `<div class="card chart-card"><div class="chart-head"><h4>${title}</h4>${sub ? `<span class="muted">${sub}</span>` : ''}</div>${body}${view ? srcNote(view) : ''}</div>`;
}

// ตารางสรุป cols = [[หัวคอลัมน์, (row)=>ค่า, 'num'?], ...]
function statTable(rows, cols) {
  if (!rows.length) return '<div class="empty">ยังไม่มีข้อมูล</div>';
  return `<table><tr>${cols.map(([h, , c]) => `<th class="${c || ''}">${h}</th>`).join('')}</tr>
    ${rows.map((r) => `<tr>${cols.map(([, f, c]) => `<td class="${c || ''}">${f(r)}</td>`).join('')}</tr>`).join('')}</table>`;
}

// tooltip ตัวเดียวทั้งหน้า (เมาส์ + คีย์บอร์ด)
(() => {
  let tip;
  const show = (el, x, y) => {
    if (!tip) { tip = document.createElement('div'); tip.id = 'vtip'; tip.setAttribute('role', 'tooltip'); document.body.appendChild(tip); }
    const [head, ...lines] = el.dataset.tip.split('|');
    tip.innerHTML = `<b>${esc(head)}</b>${lines.map((l) => `<div>${esc(l)}</div>`).join('')}`;
    tip.style.display = 'block';
    const w = tip.offsetWidth, h = tip.offsetHeight;
    tip.style.left = Math.min(Math.max(8, x - w / 2), innerWidth - w - 8) + 'px';
    tip.style.top = (y - h - 12 < 8 ? y + 18 : y - h - 12) + 'px';
  };
  const hide = () => tip && (tip.style.display = 'none');
  document.addEventListener('pointermove', (e) => {
    const el = e.target.closest?.('[data-tip]');
    el ? show(el, e.clientX, e.clientY) : hide();
  });
  document.addEventListener('focusin', (e) => {
    const el = e.target.closest?.('[data-tip]'); if (!el) return hide();
    const b = el.getBoundingClientRect(); show(el, b.left + b.width / 2, b.top);
  });
  document.addEventListener('focusout', hide);
  addEventListener('scroll', hide, { passive: true });
})();
