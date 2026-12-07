// แคตตาล็อกชุดข้อมูล ใช้ทั้งหน้า catalog.html (ดูอย่างเดียว) และแท็บซื้อในหน้า client.html
// renderCatalog(el, {onBuy, owned, pending}) : onBuy(dataset) ถ้ามีจะแสดงปุ่มซื้อ, owned = Set ของ dataset_id ที่ซื้อแล้ว
//   pending = Set ของ dataset_id ที่มีคำสั่งซื้อรอชำระอยู่ (แสดงปุ่ม "ชำระเงินต่อ" แทน เพื่อไม่ให้สร้างคำสั่งซื้อซ้ำ)
const CatalogState = { datasets: [], reviews: [], cats: { list: [], map: {} } };

async function loadCatalog() {
  const [cats, ds, rv] = await Promise.all([
    loadCategories(),
    db.from('marketplace_datasets').select('dataset_id, dataset_title, category_id, description, file_format, license_type, price, version, is_published, created_at')
      .eq('is_published', true).order('created_at', { ascending: false }),
    db.from('marketplace_dataset_reviews').select('dataset_id, rating, comment, created_at').order('created_at', { ascending: false }),
  ]);
  if (ds.error) fail(ds.error, 'โหลดชุดข้อมูล');
  CatalogState.cats = cats;
  CatalogState.datasets = ds.data || [];
  CatalogState.reviews = rv.data || [];
}

function ratingOf(id) {
  const r = CatalogState.reviews.filter((x) => x.dataset_id === id);
  return { n: r.length, avg: r.length ? r.reduce((s, x) => s + x.rating, 0) / r.length : 0, list: r };
}

function renderCatalog(el, opts = {}) {
  const q = ($('#q')?.value || '').trim().toLowerCase();
  const cat = $('#catFilter')?.value || '';
  const lic = $('#licFilter')?.value || '';
  const list = CatalogState.datasets.filter((d) =>
    (!cat || String(d.category_id) === cat) && (!lic || d.license_type === lic) &&
    (!q || (d.dataset_title + ' ' + (d.description || '') + ' ' + (CatalogState.cats.map[d.category_id] || '')).toLowerCase().includes(q)));
  if (!list.length) { el.innerHTML = '<div class="empty">ไม่พบชุดข้อมูล</div>'; return; }
  el.innerHTML = list.map((d) => {
    const r = ratingOf(d.dataset_id);
    const owned = opts.owned?.has(d.dataset_id), waiting = opts.pending?.has(d.dataset_id);
    const buy = opts.onBuy
      ? (owned ? '<span class="badge paid">ซื้อแล้ว</span>'
        : waiting ? `<button class="btn sky sm" data-buy="${d.dataset_id}">ชำระเงินต่อ</button>`
        : `<button class="btn sm" data-buy="${d.dataset_id}">ซื้อชุดข้อมูล</button>`)
      : `<a class="btn sm" href="client.html?buy=${d.dataset_id}">ซื้อชุดข้อมูล</a>`;
    return `<div class="card ds-card">
      <div class="ds-cover"><span class="fmt">${esc(d.file_format)}</span><span class="big">${d.file_format === 'CSV' ? '📄' : '🧾'}</span><span>${esc(d.version || '')}</span></div>
      <div class="ds-body">
        <h3>${esc(d.dataset_title)}</h3>
        <ul class="meta">
          <li data-i="🏷️">${esc(CatalogState.cats.map[d.category_id] || '-')}</li>
          <li data-i="📜">License: ${esc(d.license_type)}</li>
          <li>${stars(r.avg)} ${r.n ? r.avg.toFixed(1) + ' (' + r.n + ' รีวิว)' : 'ยังไม่มีรีวิว'}</li>
        </ul>
        <div class="row" style="margin-top:auto"><span class="price">${money(d.price)}</span><span class="spacer"></span>
          <button class="btn ghost sm" data-detail="${d.dataset_id}">รายละเอียด</button>${buy}</div>
      </div></div>`;
  }).join('');
  $$('[data-detail]', el).forEach((b) => b.onclick = () => showDetail(+b.dataset.detail));
  $$('[data-buy]', el).forEach((b) => b.onclick = () => opts.onBuy(CatalogState.datasets.find((d) => d.dataset_id === +b.dataset.buy)));
}

function fillCatalogFilters() {
  // แสดงเฉพาะหมวดที่มีชุดข้อมูลจริง (เช่น หมวด "อื่น ๆ" ที่ยังไม่มีชุดข้อมูลจะไม่ขึ้นให้เลือกแล้วเจอหน้าว่าง)
  const used = new Set(CatalogState.datasets.map((d) => d.category_id));
  $('#catFilter').innerHTML = '<option value="">ทุกหมวด</option>' +
    CatalogState.cats.list.filter((c) => used.has(c.id)).map((c) => `<option value="${c.id}">${esc(c.name)}</option>`).join('');
}

function showDetail(id) {
  const d = CatalogState.datasets.find((x) => x.dataset_id === id);
  const r = ratingOf(id);
  $('#detailBody').innerHTML = `<span class="pill-label">${esc(CatalogState.cats.map[d.category_id] || '')}</span>
    <h3 style="font-size:28px;margin:0 0 6px">${esc(d.dataset_title)}</h3>
    <p>${esc(d.description || '')}</p>
    <ul class="meta"><li data-i="📁">รูปแบบไฟล์ ${esc(d.file_format)} · เวอร์ชัน ${esc(d.version || '-')}</li>
      <li data-i="📜">License: ${esc(d.license_type)} (ใช้ได้ 1 ปีหลังชำระเงิน)</li>
      <li data-i="🔒">ข้อมูลผู้แจ้งถูกปิดไว้ เห็นเฉพาะเคสที่ยืนยันแล้วและผู้แจ้งยินยอม</li>
      <li data-i="📅">เผยแพร่ ${fdate(d.created_at)}</li></ul>
    <p class="price">${money(d.price)}</p>
    <h4>รีวิว ${r.n ? '(' + r.avg.toFixed(1) + '/5)' : ''}</h4>
    ${r.list.length ? r.list.map((x) => `<div class="card" style="box-shadow:none;background:var(--bg);margin-bottom:8px;padding:12px 16px">${stars(x.rating)} <span class="muted">${fdate(x.created_at)}</span><div>${esc(x.comment || '')}</div></div>`).join('') : '<p class="muted">ยังไม่มีรีวิว</p>'}`;
  openModal('detailModal');
}
