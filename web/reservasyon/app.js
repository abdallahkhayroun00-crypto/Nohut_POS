// Nohut Falafel customer reservation page (v2 design, owner 2026-12-18).
// Talks to the existing edge function `reservation-inbox` with the same
// actions the first page used; no new backend. Staff confirm on WhatsApp.
import {CATS, MENU} from './menu.js';

const API = 'https://bccwdutmrkptupiwbnwf.supabase.co/functions/v1/reservation-inbox';
const PUSH_API = 'https://bccwdutmrkptupiwbnwf.supabase.co/functions/v1/reservation-push';
// Public VAPID key (the private half lives only in Supabase Vault).
const VAPID_PUBLIC = 'BPRu6Tdxlkvo_ibNvaEIPZTrykjF-Gp50n3b8SKZuxkj7UERdUChcNhUujhVhl1bkSnKpGtAlzWW5HiMvspMSng';
const TZ = 'Europe/Istanbul';
const OPEN_FROM = 11 * 60, LAST_START = 20 * 60 + 30, STEP = 30, HORIZON_DAYS = 28, TABLES = [1, 2, 3, 4, 5];
// Same floor plan as the Windows POS (flutter_desktop/lib/floor_plan.dart
// floorDefaults): x, y, w, h as fractions of the room, wall at 1/3 with the
// KAPI gap, chairs around each table. x is stretched like the phone apps so
// the seating area fills the width.
const PLAN = {1: [.456, .130, .143, .135], 2: [.255, .165, .130, .113], 3: [.265, .424, .343, .174], 4: [.261, .710, .346, .178], 5: [.032, .676, .076, .148]};
const RIGHT = Math.max(...Object.values(PLAN).map(([x, , w]) => x + w + .035)), STRETCH = Math.min(1.42, .94 / RIGHT);
const fx = x => `${(2.5 + x * STRETCH * 100).toFixed(2)}%`, fw = w => `${(w * STRETCH * 100).toFixed(2)}%`, fy = y => `${(y * 100).toFixed(2)}%`;
const DAY = ['Paz', 'Pzt', 'Sal', 'Çar', 'Per', 'Cum', 'Cmt'];
const DAY_LONG = ['Pazar', 'Pazartesi', 'Salı', 'Çarşamba', 'Perşembe', 'Cuma', 'Cumartesi'];
const MONTH = ['Ocak', 'Şubat', 'Mart', 'Nisan', 'Mayıs', 'Haziran', 'Temmuz', 'Ağustos', 'Eylül', 'Ekim', 'Kasım', 'Aralık'];
const STATE = {
  pending: ['Onay bekliyor', '', 1], confirmed: ['Onaylandı', 'ok', 2], arrived: ['Masanız hazır', 'ok', 3],
  completed: ['Tamamlandı', 'ok', 3], cancelled: ['İptal edildi', 'no', 0], declined: ['Uygun değil', 'no', 0],
  expired: ['Süresi doldu', 'no', 0], absent: ['Gelinmedi', 'no', 0],
};
const ERR = {
  conflict: 'Bu masa az önce doldu. Başka bir masa veya saat seçin.',
  slot: 'Bu saat rezervasyona açık değil.',
  limit: 'Çok fazla deneme yapıldı. Lütfen biraz sonra tekrar deneyin.',
  lookup: 'Bu rezervasyon numarası ve telefonla kayıt bulunamadı.',
  stale: 'Rezervasyon az önce değişti. Güncel hali gösteriliyor.',
  reference: 'Rezervasyon numarası hatalı.',
};

const $ = id => document.getElementById(id);
const el = (tag, props = {}, ...kids) => { const n = Object.assign(document.createElement(tag), props); n.append(...kids); return n; };
const tl = n => `${n.toLocaleString('tr-TR')} ₺`;
const two = n => String(n).padStart(2, '0');

// ---- time in Istanbul -------------------------------------------------
function istanbulNow() {
  const p = Object.fromEntries(new Intl.DateTimeFormat('en-CA', {timeZone: TZ, year: 'numeric', month: '2-digit', day: '2-digit',
    hour: '2-digit', minute: '2-digit', hourCycle: 'h23'}).formatToParts(new Date()).map(x => [x.type, x.value]));
  return {date: `${p.year}-${p.month}-${p.day}`, minutes: +p.hour * 60 + +p.minute};
}
const addDays = (iso, n) => { const d = new Date(iso + 'T12:00:00Z'); d.setUTCDate(d.getUTCDate() + n); return d.toISOString().slice(0, 10); };
const weekday = iso => new Date(iso + 'T12:00:00Z').getUTCDay();
const dayLabel = iso => { const d = new Date(iso + 'T12:00:00Z'); return `${d.getUTCDate()} ${MONTH[d.getUTCMonth()]} ${DAY_LONG[d.getUTCDay()]}`; };
function slotLocal(isoUtc) {
  const p = Object.fromEntries(new Intl.DateTimeFormat('en-CA', {timeZone: TZ, year: 'numeric', month: '2-digit', day: '2-digit',
    hour: '2-digit', minute: '2-digit', hourCycle: 'h23'}).formatToParts(new Date(isoUtc)).map(x => [x.type, x.value]));
  return {date: `${p.year}-${p.month}-${p.day}`, time: `${p.hour}:${p.minute}`};
}

// ---- phone / name -------------------------------------------------------
export function normalizePhone(raw) {
  let s = String(raw).trim().replace(/[\s().-]/g, '');
  if (s.startsWith('00')) s = '+' + s.slice(2);
  if (!s.startsWith('+')) {
    if (/^0[2-9]\d{9}$/.test(s)) s = '+9' + s;
    else if (/^[2-9]\d{9}$/.test(s)) s = '+90' + s;
    else if (/^90[2-9]\d{9}$/.test(s)) s = '+' + s;
    else return null;
  }
  return /^\+[1-9]\d{7,14}$/.test(s) ? s : null;
}
const nameOk = s => /^\p{L}[\p{L} .’'-]{1,87} \p{L}[\p{L}’'-]*$/u.test(s.trim());

// ---- api ------------------------------------------------------------------
async function api(payload) {
  const r = await fetch(API, {method: 'POST', headers: {'Content-Type': 'application/json'}, body: JSON.stringify(payload)});
  const body = await r.json().catch(() => ({}));
  if (!r.ok || body.error) {
    const e = new Error(ERR[body.error] || 'Bilgileri kontrol edip tekrar deneyin.');
    e.code = body.error; throw e;
  }
  return body;
}
const newToken = () => Array.from(crypto.getRandomValues(new Uint8Array(32)), b => b.toString(16).padStart(2, '0')).join('');
let errTimer;
function showError(e) { $('error').textContent = e?.message || 'Bağlantı kurulamadı. İnternetinizi kontrol edin.'; clearTimeout(errTimer); errTimer = setTimeout(() => $('error').textContent = '', 6000); }

// ---- state ------------------------------------------------------------------
const S = {step: 1, date: null, time: null, party: 2, tables: [], busy: [], manual: false, food: new Map(), cat: CATS[0][0], epoch: 0, sending: false};
let current = null, access = null, poll = null, notifyOn = false;

// ---- booking form -----------------------------------------------------------
function buildDays() {
  const now = istanbulNow(), box = $('days');
  box.replaceChildren();
  for (let i = 0; i < HORIZON_DAYS; i++) {
    const iso = addDays(now.date, i), wd = weekday(iso), closed = wd === 1;
    const lastToday = i === 0 && now.minutes >= LAST_START - 30;
    const b = el('button', {type: 'button', className: 'day', disabled: closed || lastToday});
    b.setAttribute('role', 'radio'); b.dataset.date = iso;
    b.append(el('small', {textContent: i === 0 ? 'Bugün' : i === 1 ? 'Yarın' : DAY[wd]}), el('b', {textContent: String(+iso.slice(8))}),
      el('small', {className: closed ? 'closed' : '', textContent: closed ? 'kapalı' : MONTH[+iso.slice(5, 7) - 1].slice(0, 3)}));
    b.onclick = () => { S.date = iso; S.time = null; paintDays(); buildTimes(); refresh(); };
    box.append(b);
  }
  S.date ||= [...box.children].find(b => !b.disabled)?.dataset.date;
  paintDays();
}
function paintDays() { for (const b of $('days').children) b.setAttribute('aria-checked', b.dataset.date === S.date); }

function buildTimes() {
  const box = $('times'), now = istanbulNow();
  box.replaceChildren();
  let group = '';
  for (let m = OPEN_FROM; m <= LAST_START; m += STEP) {
    const g = m < 17 * 60 ? 'Öğle' : 'Akşam';
    if (g !== group) { box.append(el('span', {className: 'lbl', textContent: g})); group = g; }
    const t = `${two(Math.floor(m / 60))}:${two(m % 60)}`;
    const b = el('button', {type: 'button', className: 'time', textContent: t, disabled: S.date === now.date && m <= now.minutes + 30});
    b.setAttribute('role', 'radio'); b.dataset.t = t; b.setAttribute('aria-checked', t === S.time);
    b.onclick = () => { S.time = t; for (const x of box.querySelectorAll('.time')) x.setAttribute('aria-checked', x.dataset.t === t); refresh(); };
    box.append(b);
  }
}

// Draws the room once into `room`; returns the table buttons by number.
function drawFloor(room, onTap) {
  room.replaceChildren(el('div', {className: 'wall wall-l'}), el('div', {className: 'wall wall-r'}), el('span', {className: 'door', textContent: 'KAPI'}));
  const chair = (x, y, dir) => { const c = el('i', {className: 'chair ' + dir}); c.style.left = fx(x); c.style.top = fy(y); room.append(c); };
  const buttons = {};
  for (const n of TABLES) {
    const [x, y, w, h] = PLAN[n], cx = x + w / 2, cy = y + h / 2;
    if (n <= 2) { chair(x - .014, cy, 'v'); chair(x + w + .014, cy, 'v'); }
    else if (n === 5) { chair(cx, y - .03, 'h'); chair(cx, y + h + .03, 'h'); }
    else { for (const k of [.19, .76]) { chair(x + w * k, y - .03, 'h'); chair(x + w * k, y + h + .03, 'h'); } chair(x + w + .02, cy, 'v'); }
    const b = el('button', {type: 'button', className: 'tbl' + (n === 5 ? ' small' : '')}, el('strong', {textContent: n === 5 ? 'M5' : `Masa ${n}`}), el('small'));
    Object.assign(b.style, {left: fx(x), top: fy(y), width: fw(w), height: fy(h)});
    b.dataset.n = n;
    b.onclick = () => onTap(n);
    room.append(b);
    buttons[n] = b;
  }
  return buttons;
}
function buildRoom() {
  drawFloor($('room'), n => {
    S.manual = true; S.auto = false;
    S.tables = S.tables.includes(n) ? S.tables.filter(t => t !== n) : [...S.tables, n].sort((a, b) => a - b);
    paintRoom();
  });
}
// Seats are not verified yet, so suggest one table per four guests.
const needed = party => Math.min(TABLES.length, Math.max(1, Math.ceil(party / 4)));
function suggest() {
  const free = TABLES.filter(t => !S.busy.includes(t));
  S.tables = free.slice(0, needed(S.party));
  S.manual = false;
}
function paintRoom() {
  for (const b of $('room').querySelectorAll('.tbl')) {
    const n = +b.dataset.n, busy = S.busy.includes(n);
    b.disabled = busy || !S.time;
    b.setAttribute('aria-pressed', S.tables.includes(n));
    b.setAttribute('aria-label', `Masa ${n}, ${busy ? 'rezerve' : S.tables.includes(n) ? 'seçili' : 'seçilebilir'}`);
    b.querySelector('small').textContent = !S.time ? '' : busy ? 'rezerve' : S.tables.includes(n) ? 'seçili' : '';
  }
  $('room-note').textContent = !S.time ? 'Saat seçince boş masaları gösteririz.'
    : !S.tables.length ? 'Bu saatte boş masa yok. Başka bir saat deneyin.'
    : S.tables.length > 1 ? `Masa ${S.tables.join(' + ')} sizin için birleştirilecek. Değiştirmek için masaya dokunun.`
    : 'Sizin için uygun masayı seçtik. Değiştirmek için başka bir masaya dokunun.';
  $('skip-table').disabled = !S.time || TABLES.every(t => S.busy.includes(t));
  paintBar();
}

async function refresh() {
  paintBar();
  if (!S.date || !S.time) return paintRoom();
  const seq = ++S.epoch;
  try {
    const r = await api({action: 'availability', slot: `${S.date}T${S.time}`});
    if (seq !== S.epoch) return;
    S.busy = (r.busy || []).map(Number);
    if (!S.manual || S.tables.some(t => S.busy.includes(t))) suggest();
  } catch (e) { if (seq === S.epoch) { S.busy = []; S.tables = []; showError(e); } }
  paintRoom();
}

function setParty(n) {
  S.party = Math.max(1, Math.min(99, n));
  $('party').value = $('party').textContent = S.party;
  $('less').disabled = S.party <= 1; $('more').disabled = S.party >= 99;
  $('party-note').textContent = S.party >= 9 ? 'kişi · büyük gruplar için sizi arayabiliriz' : 'kişi';
  if (!S.manual && S.time) suggest();
  paintRoom();
}

function buildMenu() {
  const cats = $('cats');
  cats.replaceChildren(...CATS.map(([k, label]) => {
    const b = el('button', {type: 'button', className: 'cat', textContent: label});
    b.setAttribute('aria-pressed', k === S.cat);
    b.onclick = () => { S.cat = k; buildMenu(); };
    return b;
  }));
  $('menu').replaceChildren(...MENU.filter(([c]) => c === S.cat).map(([, name, price]) => {
    const q = S.food.get(name) || 0, li = el('li');
    const qty = el('div', {className: 'qty'});
    const set = n => { n > 0 ? S.food.set(name, Math.min(99, n)) : S.food.delete(name); buildMenu(); paintBar(); };
    if (q) qty.append(el('button', {type: 'button', textContent: '−', ariaLabel: `${name} azalt`, onclick: () => set(q - 1)}), el('output', {textContent: q}));
    qty.append(el('button', {type: 'button', className: 'add', textContent: '+', ariaLabel: `${name} ekle`, onclick: () => set(q + 1)}));
    li.append(el('span', {className: 'nm', textContent: name}), qty, el('span', {className: 'pr', textContent: tl(price)}));
    return li;
  }));
}
const priceOf = name => MENU.find(m => m[1] === name)?.[2] || 0;
const foodList = () => [...S.food].map(([name, qty]) => ({name, qty}));
const foodTotal = list => list.reduce((s, f) => s + priceOf(f.name) * f.qty, 0);

const stepReady = n => n === 1 ? Boolean(S.date && S.time) : n === 2 ? S.tables.length > 0 && !S.busy.some(t => S.tables.includes(t)) : true;
function paintBar() {
  const items = foodList(), count = items.reduce((s, f) => s + f.qty, 0);
  $('food-count').textContent = count ? `${count} ürün · ${tl(foodTotal(items))}` : '';
  $('bar-when').textContent = S.date && S.time ? `${dayLabel(S.date).split(' ').slice(0, 2).join(' ')} · ${S.time}` : 'Gün ve saat seçin';
  $('bar-what').textContent = [`${S.party} kişi`, S.tables.length && S.step > 1 ? `Masa ${S.tables.join(' + ')}` : '', count ? `${count} ürün ön sipariş` : ''].filter(Boolean).join(' · ');
  $('submit').textContent = S.step === 4 ? (S.sending ? 'Gönderiliyor…' : 'Talep gönder') : S.step === 3 && !count ? 'Atla' : 'Devam';
  $('submit').disabled = S.sending || ![1, 2, 3].slice(0, S.step).every(stepReady);
  $('back').hidden = S.step === 1;
}
function goStep(n, scroll = true) {
  S.step = n;
  for (const sec of document.querySelectorAll('#book [data-step]')) sec.hidden = +sec.dataset.step !== n;
  for (const li of $('stepper').children) {
    const k = +li.dataset.s;
    li.className = k < n ? 'done' : k === n ? 'on' : '';
    li.toggleAttribute('aria-current', k === n);
  }
  if (n === 4) paintReview();
  paintBar();
  if (scroll) $('stepper').scrollIntoView({block: 'start', behavior: 'smooth'});
}
function paintReview() {
  $('review').replaceChildren(...[['Gün', dayLabel(S.date)], ['Saat', S.time], ['Kişi', S.party], ['Masa', S.auto ? 'Restoran seçecek' : S.tables.join(' + ')]]
    .flatMap(([k, v]) => [el('dt', {textContent: k}), el('dd', {textContent: String(v)})]));
  const food = foodList();
  $('review-food').replaceChildren(...food.map(f => el('li', {}, el('span', {textContent: `${f.qty} × ${f.name}`}), el('span', {textContent: tl(priceOf(f.name) * f.qty)}))));
  if (food.length) $('review-food').append(el('li', {}, el('strong', {textContent: 'Tahmini toplam · restoranda ödeme'}), el('strong', {textContent: tl(foodTotal(food))})));
}

async function submit(e) {
  e.preventDefault();
  if (S.step < 4) { if (stepReady(S.step)) goStep(S.step + 1); return; }
  const name = $('name').value.trim(), phone = normalizePhone($('phone').value);
  if (!nameOk(name)) { $('name').focus(); return showError({message: 'Lütfen adınızı ve soyadınızı yazın.'}); }
  if (!phone) { $('phone').focus(); return showError({message: 'Telefon numarasını 05xx xxx xx xx şeklinde yazın.'}); }
  if (S.sending) return;
  S.sending = true; paintBar();
  const token = sessionStorage.getItem('nohut-pending-token') || newToken();
  sessionStorage.setItem('nohut-pending-token', token);
  try {
    const r = await api({action: 'create', token, slot: `${S.date}T${S.time}`, name, phone, party: S.party,
      tables: S.tables, join: S.tables.length > 1, food: foodList()});
    S.auto = false;
    sessionStorage.removeItem('nohut-pending-token');
    remember({token, ref: r.reference, phone, name: name.split(/\s+/)[0], full: name});
    access = {token, ref: r.reference, phone};
    history.replaceState(null, '', '#' + token);
    showTicket(r);
  } catch (err) { if (err.code === 'conflict') { S.manual = false; await refresh(); goStep(2); } showError(err); }
  finally { S.sending = false; paintBar(); }
}

// ---- ticket -------------------------------------------------------------------
function showTicket(r) {
  const before = current?.state;
  const first = $('ticket').hidden;
  current = r;
  switchView('ticket');
  if (first) { $('error').textContent = ''; scrollTo({top: 0}); }
  const [label, tone, level] = STATE[r.state] || [r.state, '', 1];
  $('t-ref').textContent = r.reference;
  $('t-state').textContent = label; $('t-state').className = 'state ' + tone;
  [...$('t-track').children].forEach((li, i) => li.classList.toggle('done', i < level));
  $('t-track').hidden = tone === 'no';
  const {date, time} = slotLocal(r.slot);
  $('t-facts').replaceChildren(...[['Gün', dayLabel(date)], ['Saat', time], ['Kişi', r.party], ['Masa', (r.tables || []).join(' + ')]]
    .flatMap(([k, v]) => [el('dt', {textContent: k}), el('dd', {textContent: String(v)})]));
  const food = Array.isArray(r.food) ? r.food : [];
  $('t-food').replaceChildren(...food.map(f => el('li', {}, el('span', {textContent: `${f.qty} × ${f.name}`}), el('span', {textContent: tl(priceOf(f.name) * f.qty)}))));
  if (food.length) $('t-food').append(el('li', {}, el('strong', {textContent: 'Tahmini toplam · restoranda ödeme'}), el('strong', {textContent: tl(foodTotal(food))})));
  $('t-note').textContent = r.proposal ? (r.proposal.kind === 'cancel' ? 'İptal talebiniz restorana iletildi. Onaylanınca burada görünecek.'
    : 'Değişiklik talebiniz restorana iletildi. Onaylanınca burada görünecek.')
    : r.decision?.startsWith('reject') ? 'Son değişiklik talebiniz kabul edilemedi; rezervasyonunuz önceki haliyle geçerli.'
    : r.state === 'pending' ? 'Kısa süre içinde WhatsApp\'tan onay mesajı göndereceğiz. "ONAYLIYORUM" yazmanız yeterli.'
    : r.state === 'confirmed' ? 'Görüşmek üzere! Gecikecekseniz lütfen bize yazın.' : '';
  const live = ['pending', 'confirmed'].includes(r.state) && !r.proposal && new Date(r.slot) > new Date();
  $('edit').hidden = $('cancel').hidden = !live || !access?.phone;
  $('calendar').hidden = tone === 'no';
  $('calendar').href = ics(r);
  const on = notifyOn && localStorage.getItem('nohut-notify') === r.reference;
  $('notify').textContent = on ? 'Bildirimler açık ✓' : 'Durum değişince bana haber ver';
  $('notify').disabled = on;
  $('notify').hidden = tone === 'no';
  if (before && before !== r.state && notifyOn) notifyChange(label);
  startPolling();
  if (first || before !== r.state) loadHistory();
}

// Every booking on the same phone (needs this booking's token or ref + phone).
async function loadHistory() {
  if (!access) return;
  try {
    const res = await fetch(PUSH_API, {method: 'POST', headers: {'Content-Type': 'application/json'},
      body: JSON.stringify({action: 'history', ...(access.token ? {token: access.token} : {ref: access.ref, phone: access.phone})})});
    if (!res.ok) return;
    const items = ((await res.json()).items || []).filter(h => h.reference !== current?.reference);
    $('h-list').replaceChildren(...items.map(h => {
      const {date, time} = slotLocal(h.slot);
      const [label, tone] = STATE[h.state] || [h.state, ''];
      const li = el('li', {}, el('span', {className: 'h-when', textContent: `${dayLabel(date)} · ${time}`}),
        el('span', {className: 'h-what', textContent: `${h.party} kişi · ${h.reference}`}),
        el('span', {className: 'state small ' + tone, textContent: label}));
      if (access.phone) { li.tabIndex = 0; li.role = 'button'; li.onclick = () => { access = {ref: h.reference, phone: access.phone}; reload(); scrollTo({top: 0}); }; }
      return li;
    }));
    $('history').hidden = !items.length;
  } catch { /* history is optional */ }
}
function ics(r) {
  const s = new Date(r.slot), e = new Date(s.getTime() + 90 * 60000), f = d => d.toISOString().replace(/[-:]/g, '').slice(0, 15) + 'Z';
  const body = ['BEGIN:VCALENDAR', 'VERSION:2.0', 'PRODID:-//Nohut Falafel//Rezervasyon//TR', 'BEGIN:VEVENT', `UID:${r.reference}@nohutfalafel`,
    `DTSTAMP:${f(new Date())}`, `DTSTART:${f(s)}`, `DTEND:${f(e)}`, `SUMMARY:Nohut Falafel · ${r.party} kişi`,
    `DESCRIPTION:Rezervasyon no ${r.reference}`, 'END:VEVENT', 'END:VCALENDAR'].join('\r\n');
  return 'data:text/calendar;charset=utf-8,' + encodeURIComponent(body);
}
async function reload() {
  if (!access) return;
  try {
    showTicket(access.token ? await api({action: 'status', token: access.token})
      : await api({action: 'lookup', ref: access.ref, phone: access.phone}));
  } catch (e) { if (e.code !== 'limit') showError(e); }
}
function startPolling() { clearInterval(poll); poll = setInterval(() => { if (!document.hidden) reload(); }, 30000); }

// Notifications: free Web Push (no SMS, no paid channel). They arrive even
// when the page is closed. iPhone allows them only for a page added to the
// Home Screen (iOS 16.4+), never inside WhatsApp/Instagram's own browser.
const isIOS = /iP(hone|ad|od)/.test(navigator.userAgent) || (navigator.platform === 'MacIntel' && navigator.maxTouchPoints > 1);
const standalone = matchMedia('(display-mode: standalone)').matches || navigator.standalone === true;
const inApp = /FBAN|FBAV|Instagram|WhatsApp|Line\/|; wv\)/.test(navigator.userAgent);
const keyBytes = b64 => Uint8Array.from(atob(b64.replace(/-/g, '+').replace(/_/g, '/') + '==='.slice((b64.length + 3) % 4)), c => c.charCodeAt(0));

// The booking is kept in localStorage and in a cookie: iPhone copies Safari's
// cookies into a Home Screen app when it is added, so the app opens straight
// on this booking (no typing the number again).
const COOKIE = 'nohut_rez';
function remember(rec) {
  localStorage.setItem('nohut-reservation', JSON.stringify(rec));
  document.cookie = `${COOKIE}=${encodeURIComponent(JSON.stringify(rec))}; max-age=${60 * 86400}; path=${location.pathname.replace(/[^/]*$/, '')}; samesite=lax; secure`;
}
function recall() {
  const local = JSON.parse(localStorage.getItem('nohut-reservation') || 'null');
  if (local) return local;
  const c = document.cookie.split('; ').find(x => x.startsWith(COOKIE + '='));
  try { const rec = c && JSON.parse(decodeURIComponent(c.slice(COOKIE.length + 1))); if (rec) localStorage.setItem('nohut-reservation', JSON.stringify(rec)); return rec || null; }
  catch { return null; }
}

// Android/Chrome sends notifications straight from the page (no install).
// iPhone only allows them for a page added to the Home Screen, so there we
// show the 2 steps (Apple lets only Safari's Share menu add it).
function iosGuide() {
  const first = recall()?.name;
  const safari = !inApp && /Safari/.test(navigator.userAgent) && !/CriOS|FxiOS|EdgiOS/.test(navigator.userAgent);
  sheet((b, close) => b.append(
    el('h3', {textContent: first ? `Merhaba ${first} 👋` : 'Merhaba 👋'}),
    el('p', {textContent: 'iPhone, bildirimleri yalnızca ana ekrana eklenen sayfalara gönderir. Bir kez yapmanız yeterli:'}),
    el('ol', {className: 'guide'},
      safari ? '' : el('li', {textContent: 'Bu sayfayı Safari\'de açın (⋯ veya pusula simgesi → "Safari\'de Aç").'}),
      el('li', {}, 'Aşağıdaki ', el('strong', {textContent: 'Paylaş'}), ' simgesine (kare ve ok ⬆︎) dokunun → ', el('strong', {textContent: 'Ana Ekrana Ekle'}), '.'),
      el('li', {}, 'Ana ekrandaki ', el('strong', {textContent: 'Nohut Rezervasyon'}), ' simgesini açın; rezervasyonunuz kendiliğinden açılır → ',
        el('strong', {textContent: 'Durum değişince bana haber ver'}), '.')),
    current ? el('p', {className: 'fine', textContent: `Açılmazsa "Rezervasyonum" sekmesinde numaranız: ${current.reference}`}) : '',
    el('div', {className: 'row'}, el('button', {type: 'button', className: 'go', textContent: 'Tamam', onclick: close})),
    safari ? el('div', {className: 'share-hint', textContent: '⬇︎'}) : ''));
}

async function enableNotify() {
  if (isIOS && !standalone) return iosGuide();
  if (!('serviceWorker' in navigator) || !('PushManager' in window) || !('Notification' in window)) {
    return showError({message: inApp ? 'Bu uygulamanın içindeki tarayıcı bildirim desteklemiyor. Sayfayı Chrome veya Safari\'de açın.'
      : 'Bu tarayıcı bildirimleri desteklemiyor. Sayfayı açık tuttuğunuzda durum kendiliğinden yenilenir.'});
  }
  const btn = $('notify');
  btn.disabled = true;
  try {
    const reg = await navigator.serviceWorker.register('sw.js');
    if (await Notification.requestPermission() !== 'granted') { btn.textContent = 'Bildirime izin verilmedi'; btn.disabled = false; return; }
    const sub = (await reg.pushManager.getSubscription()) ||
      await reg.pushManager.subscribe({userVisibleOnly: true, applicationServerKey: keyBytes(VAPID_PUBLIC)});
    const r = await fetch(PUSH_API, {method: 'POST', headers: {'Content-Type': 'application/json'},
      body: JSON.stringify({action: 'subscribe', ...(access.token ? {token: access.token} : {ref: access.ref, phone: access.phone}), subscription: sub.toJSON()})});
    if (!r.ok) throw new Error('subscribe');
    notifyOn = true;
    localStorage.setItem('nohut-notify', current.reference);
    btn.textContent = 'Bildirimler açık ✓';
  } catch {
    btn.disabled = false;
    showError({message: 'Bildirim açılamadı. Biraz sonra tekrar deneyin.'});
  }
}
function notifyChange(label) {
  // The push from the restaurant arrives on its own; this only covers an open page.
  if (navigator.vibrate) navigator.vibrate(120);
  document.title = `${label} · Nohut Falafel`;
}

// ---- edit / cancel ---------------------------------------------------------------
function sheet(build) { const d = $('sheet'), b = $('sheet-body'); b.replaceChildren(); build(b, () => d.close()); d.showModal(); }

function openEdit() {
  const r = current, local = slotLocal(r.slot);
  const E = {date: local.date, time: local.time, party: r.party, tables: [...(r.tables || [])], busy: []};
  sheet((b, close) => {
    const dateSel = el('select'), timeSel = el('select'), partyOut = el('output', {textContent: E.party}), room = el('div', {className: 'floor'});
    const btns = drawFloor(room, n => { if (E.busy.includes(n)) return; E.tables = E.tables.includes(n) ? E.tables.filter(v => v !== n) : [...E.tables, n].sort((a, b) => a - b); paint(); });
    const now = istanbulNow();
    for (let i = 0; i < HORIZON_DAYS; i++) { const iso = addDays(now.date, i); if (weekday(iso) !== 1) dateSel.add(new Option(dayLabel(iso), iso, false, iso === E.date)); }
    for (let m = OPEN_FROM; m <= LAST_START; m += STEP) { const t = `${two(Math.floor(m / 60))}:${two(m % 60)}`; timeSel.add(new Option(t, t, false, t === E.time)); }
    const save = el('button', {type: 'button', className: 'go', textContent: 'Değişikliği gönder'});
    const paint = () => {
      for (const n of TABLES) {
        const t = btns[n], busy = E.busy.includes(n);
        t.disabled = busy;
        t.setAttribute('aria-pressed', E.tables.includes(n));
        t.querySelector('small').textContent = busy ? 'rezerve' : E.tables.includes(n) ? 'seçili' : '';
      }
      save.disabled = !E.tables.length;
    };
    const check = async () => {
      E.date = dateSel.value; E.time = timeSel.value;
      try {
        const x = await api({action: 'editAvailability', ref: r.reference, phone: access.phone, revision: r.revision, slot: `${E.date}T${E.time}`});
        E.busy = (x.busy || []).map(Number); E.tables = E.tables.filter(t => !E.busy.includes(t));
      } catch (e) { showError(e); }
      paint();
    };
    dateSel.onchange = timeSel.onchange = check;
    const step = d => { E.party = Math.max(1, Math.min(20, E.party + d)); partyOut.textContent = E.party; };
    save.onclick = async () => {
      save.disabled = true;
      try {
        await api({action: 'edit', ref: r.reference, phone: access.phone, revision: r.revision, slot: `${E.date}T${E.time}`,
          party: E.party, tables: E.tables, join: E.tables.length > 1, food: Array.isArray(r.food) ? r.food : []});
        close(); await reload();
      } catch (e) { showError(e); if (e.code === 'stale') { close(); reload(); } save.disabled = false; }
    };
    b.append(el('h3', {textContent: 'Rezervasyonu değiştir'}),
      el('p', {className: 'fine', textContent: 'Değişiklik restoran onaylayınca geçerli olur. O zamana kadar mevcut rezervasyonunuz geçerlidir.'}),
      el('label', {className: 'field'}, el('span', {textContent: 'Gün'}), dateSel),
      el('label', {className: 'field'}, el('span', {textContent: 'Saat'}), timeSel),
      el('div', {className: 'party'}, el('button', {type: 'button', className: 'round', textContent: '−', onclick: () => step(-1)}), partyOut,
        el('button', {type: 'button', className: 'round', textContent: '+', onclick: () => step(1)}), el('span', {className: 'party-note', textContent: 'kişi'})),
      el('p', {className: 'fine', textContent: 'Masa'}), room,
      el('div', {className: 'row'}, el('button', {type: 'button', className: 'ghost', textContent: 'Vazgeç', onclick: close}), save));
    [dateSel, timeSel].forEach(s => s.classList.add('select'));
    check();
  });
}

function openCancel() {
  sheet((b, close) => {
    const yes = el('button', {type: 'button', className: 'go', textContent: 'Evet, iptal et'});
    yes.onclick = async () => {
      yes.disabled = true;
      try { await api({action: 'cancel', ref: current.reference, phone: access.phone, revision: current.revision}); close(); await reload(); }
      catch (e) { showError(e); yes.disabled = false; }
    };
    b.append(el('h3', {textContent: 'Rezervasyon iptal edilsin mi?'}),
      el('p', {className: 'fine', textContent: `${current.reference} · ${dayLabel(slotLocal(current.slot).date)} ${slotLocal(current.slot).time}`}),
      el('div', {className: 'row'}, el('button', {type: 'button', className: 'ghost', textContent: 'Vazgeç', onclick: close}), yes));
  });
}

// ---- lookup --------------------------------------------------------------------------
async function find(e) {
  e.preventDefault();
  const ref = $('f-ref').value.trim().toUpperCase(), phone = normalizePhone($('f-phone').value);
  if (!/^[A-F0-9]{8}$/.test(ref)) return showError({message: 'Rezervasyon numarası 8 karakterdir (ör. 3FA9C21B).'});
  if (!phone) return showError({message: 'Telefon numarasını 05xx xxx xx xx şeklinde yazın.'});
  try {
    access = {ref, phone}; showTicket(await api({action: 'lookup', ref, phone}));
    // Kept on this device (also for the Home Screen app, which has its own storage).
    const old = recall();
    if (!old?.token || old.phone !== phone) remember({ref, phone, ...(old?.phone === phone ? {name: old.name, full: old.full} : {})});
  }
  catch (err) { access = null; showError(err); }
}

// ---- views ---------------------------------------------------------------------------
function switchView(v) {
  for (const id of ['book', 'find', 'ticket']) $(id).hidden = id !== v;
  for (const t of document.querySelectorAll('.tab')) t.toggleAttribute('aria-current', t.dataset.view === v || (v === 'ticket' && t.dataset.view === 'find'));
  if (v !== 'ticket') clearInterval(poll);
}

function init() {
  buildDays(); buildTimes(); buildRoom(); buildMenu(); setParty(2); paintRoom(); goStep(1, false);
  $('back').onclick = () => goStep(Math.max(1, S.step - 1));
  // Skip the table choice: the free tables we suggest are sent, staff may move them.
  $('skip-table').onclick = () => { suggest(); S.auto = true; paintRoom(); if (stepReady(2)) goStep(3); };
  $('less').onclick = () => setParty(S.party - 1);
  $('more').onclick = () => setParty(S.party + 1);
  $('book').onsubmit = submit;
  // Phone first: a number that booked on this phone before fills the name
  // (still editable; the restaurant's customer record takes the new spelling).
  const asked = new Map();
  $('phone').addEventListener('input', async () => {
    const phone = normalizePhone($('phone').value), known = recall();
    const welcome = full => {
      if (!$('name').value.trim() || $('name').dataset.auto === '1') { $('name').value = full; $('name').dataset.auto = '1'; }
      $('guest-hint').textContent = `Tekrar hoş geldiniz ${full.split(/\s+/)[0]} 👋 Adınız dolduruldu; yanlışsa düzeltin.`;
      $('guest-hint').hidden = false;
    };
    $('guest-hint').hidden = true;
    if ($('name').dataset.auto === '1') { $('name').value = ''; $('name').dataset.auto = ''; }
    if (!phone) return;
    if (known?.full && known.phone === phone) return welcome(known.full);
    try {
      if (!asked.has(phone)) asked.set(phone, fetch(PUSH_API, {method: 'POST', headers: {'Content-Type': 'application/json'},
        body: JSON.stringify({action: 'guest', phone})}).then(r => r.ok ? r.json() : {}).then(b => b.name || null, () => null));
      const name = await asked.get(phone);
      if (name && normalizePhone($('phone').value) === phone) welcome(name);
    } catch { /* first-time guests just type their name */ }
  });
  $('name').addEventListener('input', () => { $('name').dataset.auto = ''; });
  $('find').onsubmit = find;
  $('notify').onclick = enableNotify;
  $('edit').onclick = openEdit;
  $('cancel').onclick = openCancel;
  $('again').onclick = () => { history.replaceState(null, '', location.pathname); current = null; S.food.clear(); buildMenu(); switchView('book'); goStep(1); };
  const saved = recall();
  // Name and phone are kept on this phone, so the next booking needs no typing.
  if (saved?.full && !$('name').value) $('name').value = saved.full;
  if (saved?.phone && !$('phone').value) $('phone').value = saved.phone.startsWith('+90') ? '0' + saved.phone.slice(3) : saved.phone;
  for (const t of document.querySelectorAll('.tab')) t.onclick = () => {
    if (t.dataset.view === 'find' && current) return switchView('ticket');
    if (t.dataset.view === 'find' && (saved?.token || saved?.ref)) { access = saved; return reload(); }
    switchView(t.dataset.view);
  };
  const hash = location.hash.slice(1);
  if (/^[a-f0-9]{64}$/.test(hash)) { access = saved?.token === hash ? saved : {token: hash}; reload(); }
  else if (standalone && (saved?.token || saved?.ref)) { access = saved; reload(); }
  if (localStorage.getItem('nohut-notify') && 'Notification' in window && Notification.permission === 'granted') notifyOn = true;
}
init();
