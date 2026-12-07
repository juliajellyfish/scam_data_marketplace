// =====================================================================
// ช่องกรอกที่ใช้ร่วมกันหลายหน้า (surveyor.html, chat.html, login.html)
//   - เบอร์โทร: เลือกรหัสประเทศ แล้วจำกัดจำนวนหลักตามประเทศ
//   - เลขบัญชี: เลือกธนาคาร แล้วจำกัดจำนวนหลักตามธนาคาร
//   - หมวดกลโกง: มีตัวเลือก "อื่น ๆ" พร้อมช่องให้ระบุเอง
//   - ความยินยอม: ต้องเลือกเอง (ไม่ติ๊กไว้ให้ก่อน ตาม PDPA)
// ใช้: ใส่ HTML จาก xxxFieldHTML() ลงในฟอร์ม แล้วเรียก bindFields(form) หนึ่งครั้ง
//      ตอนกดบันทึกเรียก form.reportValidity() แล้วอ่านค่าด้วย readPhone/readAccount/readCategory/readConsent
// ต้องโหลดหลัง app.js (ใช้ esc)
// =====================================================================

// ---------- เบอร์โทร ----------
// min/max = จำนวนหลักของเบอร์ (ไม่รวมรหัสประเทศ)
const PHONE_CC = {
  '66':    { label: '+66 ไทย', hint: 'มือถือ 10 หลัก (06, 08, 09) หรือเบอร์บ้าน 9 หลัก (02, 03x, 04x, 05x, 07x)', min: 9, max: 10, ph: '0812345678' },
  '95':    { label: '+95 เมียนมา', hint: 'ไม่ต้องใส่ 0 นำหน้า 7-10 หลัก', min: 7, max: 10, ph: '9xxxxxxxx' },
  '855':   { label: '+855 กัมพูชา', hint: 'ไม่ต้องใส่ 0 นำหน้า 8-9 หลัก', min: 8, max: 9, ph: '12345678' },
  '856':   { label: '+856 ลาว', hint: 'ไม่ต้องใส่ 0 นำหน้า 8-10 หลัก', min: 8, max: 10, ph: '2012345678' },
  '60':    { label: '+60 มาเลเซีย', hint: 'ไม่ต้องใส่ 0 นำหน้า 8-10 หลัก', min: 8, max: 10, ph: '123456789' },
  '86':    { label: '+86 จีน', hint: 'ไม่ต้องใส่ 0 นำหน้า 10-11 หลัก', min: 10, max: 11, ph: '13812345678' },
  'other': { label: 'ประเทศอื่น', hint: 'พิมพ์รหัสประเทศตามด้วยเบอร์ รวม 8-15 หลัก', min: 8, max: 15, ph: '441234567890' },
};
const TH_MOBILE = /^0[689]\d{8}$/;
const TH_LANDLINE = /^0[2-57]\d{7}$/;

// แยกเบอร์ที่เก็บไว้ (เช่น "081-000-5521", "+855 12345678") กลับเป็น { cc, num } เพื่อใส่ในฟอร์ม
function parsePhone(str) {
  const s = String(str ?? '').trim(), d = s.replace(/\D/g, '');
  if (!d) return { cc: '66', num: '' };
  if (s.startsWith('+') || s.startsWith('00')) {
    const x = s.startsWith('00') ? d.slice(2) : d;
    const cc = ['855', '856', '95', '86', '66', '60'].find((c) => x.startsWith(c));
    if (cc === '66') return { cc, num: '0' + x.slice(2) };
    return cc ? { cc, num: x.slice(cc.length) } : { cc: 'other', num: x };
  }
  if (d.startsWith('66') && d.length === 11) return { cc: '66', num: '0' + d.slice(2) };
  return { cc: '66', num: d };
}

// ตรวจและจัดรูปแบบ: คืน { value, error } (value = null ถ้าว่าง)
function checkPhone(cc, raw, required = false) {
  let d = String(raw ?? '').replace(/\D/g, '');
  const rule = PHONE_CC[cc] || PHONE_CC.other;
  if (!d) return { value: null, error: required ? 'กรุณากรอกเบอร์โทร' : '' };
  if (cc === '66') {
    if (d.length === 9 && /^[689]/.test(d)) d = '0' + d;              // พิมพ์ลืม 0 นำหน้าเบอร์มือถือ
    if (TH_MOBILE.test(d)) return { value: `${d.slice(0, 3)}-${d.slice(3, 6)}-${d.slice(6)}`, error: '' };
    if (TH_LANDLINE.test(d)) return { value: d.startsWith('02') ? `02-${d.slice(2, 5)}-${d.slice(5)}` : `${d.slice(0, 3)}-${d.slice(3, 6)}-${d.slice(6)}`, error: '' };
    return { value: null, error: 'เบอร์ไทยต้องเป็นมือถือ 10 หลัก (ขึ้นต้น 06, 08, 09) หรือเบอร์บ้าน 9 หลัก (ขึ้นต้น 02-05, 07)' };
  }
  if (cc !== 'other') d = d.replace(/^0+/, '');                       // ตัด 0 นำหน้าของเบอร์ต่างประเทศ
  if (d.length < rule.min || d.length > rule.max) return { value: null, error: `เบอร์ ${rule.label} ต้องมี ${rule.min === rule.max ? rule.min : rule.min + '-' + rule.max} หลัก` };
  return { value: cc === 'other' ? '+' + d : `+${cc} ${d}`, error: '' };
}

function phoneFieldHTML(name, value = '', { disabled = false, required = false } = {}) {
  const p = parsePhone(value), dis = disabled ? 'disabled' : '';
  return `<div class="combo" data-phone="${name}" ${required ? 'data-required="1"' : ''}>
      <select data-role="cc" aria-label="รหัสประเทศ" ${dis}>${Object.entries(PHONE_CC).map(([k, c]) =>
        `<option value="${k}" ${k === p.cc ? 'selected' : ''}>${c.label}</option>`).join('')}</select>
      <input class="input" data-role="num" name="${name}" inputmode="numeric" autocomplete="off" value="${esc(p.num)}" ${dis}>
    </div><small class="hint" data-hint-for="${name}"></small>`;
}
function readPhone(root, name) {
  const box = root.querySelector(`[data-phone="${name}"]`);
  return checkPhone(box.querySelector('[data-role="cc"]').value, box.querySelector('[data-role="num"]').value, !!box.dataset.required);
}

// ---------- เลขบัญชี ----------
// lens = จำนวนหลักที่รับได้ ([a, b] + range = ช่วง a ถึง b, ไม่มี range = รับเฉพาะจำนวนที่ระบุ)
const BANKS = {
  '':        { label: 'ไม่ทราบธนาคาร', lens: [6, 15], range: true },
  KBANK:     { label: 'กสิกรไทย', lens: [10] },
  SCB:       { label: 'ไทยพาณิชย์', lens: [10] },
  BBL:       { label: 'กรุงเทพ', lens: [10] },
  KTB:       { label: 'กรุงไทย', lens: [10] },
  BAY:       { label: 'กรุงศรีอยุธยา', lens: [10] },
  TTB:       { label: 'ทหารไทยธนชาต (ttb)', lens: [10] },
  CIMB:      { label: 'ซีไอเอ็มบี ไทย', lens: [10] },
  UOB:       { label: 'ยูโอบี', lens: [10] },
  GSB:       { label: 'ออมสิน', lens: [12] },
  BAAC:      { label: 'ธ.ก.ส.', lens: [12] },
  GHB:       { label: 'อาคารสงเคราะห์', lens: [12] },
  PROMPTPAY: { label: 'พร้อมเพย์', lens: [10, 13, 15], hint: 'เบอร์มือถือ 10 หลัก, เลขบัตรประชาชน 13 หลัก หรือ e-Wallet 15 หลัก' },
  TRUEMONEY: { label: 'ทรูมันนี่ วอลเล็ท', lens: [10], hint: 'เบอร์มือถือที่ผูกวอลเล็ท 10 หลัก' },
  OTHER:     { label: 'ธนาคาร/วอลเล็ทอื่น', lens: [6, 15], range: true },
};
const bankName = (code) => (code && BANKS[code]?.label) || code || '';
const lensText = (b) => b.range ? `${b.lens[0]}-${b.lens[1]} หลัก` : b.lens.join(' หรือ ') + ' หลัก';
const lensMax = (b) => Math.max(...b.lens);

function checkAccount(bank, raw) {
  const d = String(raw ?? '').replace(/\D/g, ''), b = BANKS[bank] || BANKS[''];
  if (!d) return { bank: bank || null, value: null, error: '' };
  const ok = b.range ? d.length >= b.lens[0] && d.length <= b.lens[1] : b.lens.includes(d.length);
  if (!ok) return { bank: bank || null, value: null, error: `เลขบัญชี${bank ? b.label : ''}ต้องมี ${lensText(b)} (ตอนนี้ ${d.length} หลัก)` };
  // จัดรูปแบบให้อ่านง่าย (เช็กซ้ำในฐานข้อมูลเทียบเฉพาะตัวเลข จึงไม่กระทบ)
  const fmt = d.length === 10 ? `${d.slice(0, 3)}-${d.slice(3, 4)}-${d.slice(4, 9)}-${d.slice(9)}`
    : d.length === 12 ? `${d.slice(0, 4)}-${d.slice(4, 8)}-${d.slice(8)}`
    : d.length === 13 ? `${d.slice(0, 1)}-${d.slice(1, 5)}-${d.slice(5, 10)}-${d.slice(10, 12)}-${d.slice(12)}` : d;
  return { bank: bank || null, value: fmt, error: '' };
}

function accountFieldHTML(name, value = '', bank = '', { disabled = false } = {}) {
  const dis = disabled ? 'disabled' : '', code = BANKS[bank] ? bank : (bank ? 'OTHER' : '');
  return `<div class="combo" data-account="${name}">
      <select data-role="bank" aria-label="ธนาคาร" ${dis}>${Object.entries(BANKS).map(([k, b]) =>
        `<option value="${k}" ${k === code ? 'selected' : ''}>${b.label}</option>`).join('')}</select>
      <input class="input" data-role="num" name="${name}" inputmode="numeric" autocomplete="off" value="${esc(String(value ?? '').replace(/\D/g, ''))}" ${dis}>
    </div><small class="hint" data-hint-for="${name}"></small>`;
}
function readAccount(root, name) {
  const box = root.querySelector(`[data-account="${name}"]`);
  return checkAccount(box.querySelector('[data-role="bank"]').value, box.querySelector('[data-role="num"]').value);
}

// ---------- หมวดกลโกง + อื่น ๆ ----------
const OTHER_CAT = 'อื่น ๆ';
const isOtherCat = (name) => String(name ?? '').replace(/\s/g, '') === OTHER_CAT.replace(/\s/g, '');
const sortCats = (list) => [...list].sort((a, b) => isOtherCat(a.name) - isOtherCat(b.name));

// selected = id หรือชื่อหมวด (ถ้าไม่ตรงหมวดไหนเลย จะเป็น "-- เลือกประเภท --" ให้คนเลือกเอง)
function categoryFieldHTML(cats, selected, otherText = '', { disabled = false } = {}) {
  const dis = disabled ? 'disabled' : '';
  const list = sortCats(cats);
  const hit = list.find((c) => c.id === selected || c.name === selected)
    || (typeof selected === 'string' && selected && list.find((c) => c.name.includes(selected) || selected.includes(c.name)));
  return `<div data-cat>
      <select name="category" required ${dis}><option value="">-- เลือกประเภท --</option>${list.map((c) =>
        `<option value="${c.id}" ${hit && hit.id === c.id ? 'selected' : ''}>${esc(c.name)}</option>`).join('')}</select>
      <input class="input cat-other" name="category_other" maxlength="100" placeholder="โปรดระบุประเภทกลโกง เช่น หลอกขายบัตรคอนเสิร์ต" value="${esc(otherText || '')}" ${dis}>
    </div>`;
}
function readCategory(root) {
  const sel = root.querySelector('[data-cat] select'), other = root.querySelector('[data-cat] .cat-other');
  const name = sel.selectedOptions[0]?.textContent || '';
  return { id: +sel.value || null, name, other: isOtherCat(name) ? other.value.trim() || null : null };
}

// ---------- ความยินยอม (ต้องเลือกเอง) ----------
function consentFieldHTML(value, { disabled = false } = {}) {
  const dis = disabled ? 'disabled' : '';
  return `<fieldset class="consent" ${dis}><legend>ความยินยอมของผู้เสียหาย *</legend>
      <label class="check"><input type="radio" name="consent" value="yes" required ${value === true ? 'checked' : ''}> ยินยอมให้นำข้อมูล (แบบปิดชื่อ) ไปใช้ในชุดข้อมูล</label>
      <label class="check"><input type="radio" name="consent" value="no" ${value === false ? 'checked' : ''}> ไม่ยินยอม (เก็บไว้ในระบบเท่านั้น ไม่นำไปขาย)</label>
    </fieldset>`;
}
const readConsent = (root) => root.querySelector('input[name="consent"]:checked')?.value === 'yes';

// ---------- ผูก event: จำกัดการพิมพ์ + แสดงคำแนะนำ + ตรวจค่า ----------
function bindFields(root) {
  root.querySelectorAll('[data-phone]').forEach((box) => {
    const cc = box.querySelector('[data-role="cc"]'), num = box.querySelector('[data-role="num"]');
    const hint = root.querySelector(`[data-hint-for="${box.dataset.phone}"]`);
    const update = (live) => {
      const r = PHONE_CC[cc.value] || PHONE_CC.other;
      // จำกัดจำนวนหลักด้วย JS (ไม่ใช้ maxlength เพราะจะตัดเบอร์ที่วางมาแบบ +66... ผิด)
      const max = r.max + (cc.value === '66' ? 0 : 1);           // เผื่อ 0 นำหน้าที่จะถูกตัดทิ้ง
      num.placeholder = r.ph;
      if (live) {
        let d = num.value.replace(/\D/g, '');
        if (cc.value === '66' && /^66\d{9}$/.test(d)) d = '0' + d.slice(2);   // วางเบอร์แบบ +66xxxxxxxxx มา
        num.value = d.slice(0, max);
      }
      const { error } = checkPhone(cc.value, num.value, !!box.dataset.required);
      num.setCustomValidity(error);
      if (hint) { hint.textContent = num.value && error ? error : r.hint; hint.classList.toggle('bad', !!(num.value && error)); }
    };
    cc.onchange = () => update(true); num.oninput = () => update(true); update(false);
  });
  root.querySelectorAll('[data-account]').forEach((box) => {
    const bank = box.querySelector('[data-role="bank"]'), num = box.querySelector('[data-role="num"]');
    const hint = root.querySelector(`[data-hint-for="${box.dataset.account}"]`);
    const update = (live) => {
      const b = BANKS[bank.value] || BANKS[''];
      num.placeholder = 'x'.repeat(b.range ? 10 : b.lens[0]);
      if (live) num.value = num.value.replace(/\D/g, '').slice(0, lensMax(b));
      const { error } = checkAccount(bank.value, num.value);
      num.setCustomValidity(error);
      if (hint) { hint.textContent = num.value && error ? error : (b.hint || `ตัวเลข ${lensText(b)}`); hint.classList.toggle('bad', !!(num.value && error)); }
    };
    bank.onchange = () => update(true); num.oninput = () => update(true); update(false);
  });
  root.querySelectorAll('[data-cat]').forEach((box) => {
    const sel = box.querySelector('select'), other = box.querySelector('.cat-other');
    const update = () => {
      const on = isOtherCat(sel.selectedOptions[0]?.textContent);
      other.style.display = on ? '' : 'none'; other.required = on;
    };
    sel.addEventListener('change', update); update();
  });
}
