// Read-only Trendyol GO reader. GET requests only; this file has no code that
// can accept, change or cancel an order. E-mail is dropped here and never
// stored; the name is kept as Trendyol sends it (owner 2026-12-24: the phones
// show who ordered). Phone, address and place are kept only while we bring an
// open order ourselves (owner 2026-12-24: map for who delivers); the next copy
// after "delivered" has none of them.

const HOST = 'https://api.tgoapis.com';
const DAY = 86_400_000;
// Postgres refuses NUL and half an emoji (a cut can leave one).
const text = (v, max = 200) => (v == null ? '' : String(v).replaceAll('\0', '').trim().slice(0, max).toWellFormed());
const cents = (v) => { const n = Number(v); return Number.isFinite(n) ? Math.round(n * 100) : 0; };
const iso = (ms) => { const n = Number(ms); return Number.isFinite(n) && n > 0 ? new Date(n).toISOString() : null; };
const list = (v) => (Array.isArray(v) ? v.filter((x) => x && typeof x === 'object') : []);

/// [restaurant] comes from the database scheduler, together with its key.
export function loadConfig(env, restaurant) {
  const c = {
    supplierId: text(env('NOHUT_TRENDYOL_SUPPLIER_ID')),
    storeId: text(env('NOHUT_TRENDYOL_STORE_ID')),
    key: text(env('NOHUT_TRENDYOL_API_KEY'), 500),
    secret: text(env('NOHUT_TRENDYOL_API_SECRET'), 500),
    user: text(env('NOHUT_TRENDYOL_EXECUTOR_USER')),
    restaurantId: text(restaurant).toLowerCase(),
  };
  // Names only, so a wrong setting can be found without showing its value.
  const bad = [
    /^[0-9]{1,20}$/.test(c.supplierId) ? '' : 'SUPPLIER_ID', /^[0-9]{0,20}$/.test(c.storeId) ? '' : 'STORE_ID',
    c.key ? '' : 'API_KEY', c.secret ? '' : 'API_SECRET', c.user ? '' : 'EXECUTOR_USER',
    /^[0-9a-f-]{36}$/.test(c.restaurantId) ? '' : 'restaurant',
  ].filter(Boolean);
  if (bad.length) throw new Error(`config ${bad.join(',')}`);
  return c;
}

const masked = (v) => v.includes('*') || /[xX•]{3,}/.test(v);
const degrees = (v, max) => { const n = v == null || v === '' ? NaN : Number(v); return Number.isFinite(n) && n !== 0 && Math.abs(n) <= max ? n : null; };

/// Where our own courier goes, or nothing.
function projectDelivery(p) {
  if (p.deliveryType !== 'STORE' || p.storePickupSelected === true || finished.has(text(p.packageStatus, 32))) return {};
  const a = p.address ?? {}, out = {};
  const phone = text(a.phone, 40);
  const address = [a.address1, a.address2, a.district, a.city, a.addressDescription].map((v) => text(v, 300)).filter(Boolean).join(' · ').slice(0, 600);
  const lat = degrees(a.latitude, 85), lng = degrees(a.longitude, 180);
  if (phone && !masked(phone)) out.customerPhone = phone;
  if (address && !masked(address)) out.deliveryAddress = address.toWellFormed();
  if (lat !== null && lng !== null) Object.assign(out, { customerLat: lat, customerLng: lng });
  return out;
}

/// Same field names as the POS order rows the app already shows.
export function projectOrder(p) {
  const packageId = text(p?.id, 64), orderNumber = text(p?.orderNumber ?? p?.orderId, 64);
  const createdAt = iso(p?.packageCreationDate);
  if (!packageId || !orderNumber || !createdAt || p.testPackage === true) return null;
  return {
    source: 'Trendyol Go', packageId, orderNumber, createdAt,
    status: text(p.packageStatus, 32),
    totalCents: cents(p.totalPrice),
    paymentType: text(p.payment?.paymentType, 48),
    pickup: p.storePickupSelected === true,
    customerName: text([p.customer?.firstName, p.customer?.lastName].map((v) => text(v, 80)).filter(Boolean).join(' '), 120),
    customerNote: text(p.customerNote, 300),
    ...projectDelivery(p),
    lines: list(p.lines).map((l) => {
      const items = list(l.items);
      return {
        name: text(l.name, 160),
        qty: items.length ? items.filter((i) => i.isCancelled !== true).length : 1,
        unitPriceCents: cents(l.unitSellingPrice ?? l.price),
        options: list(l.modifierProducts).map((m) => text(m.name, 120)).filter(Boolean),
        removed: list(l.removedIngredients).map((m) => text(m.name, 120)).filter(Boolean),
        extras: list(l.extraIngredients).map((m) => text(m.name, 120)).filter(Boolean),
      };
    }).filter((l) => l.qty > 0),
  };
}

const score = (v) => {
  if (v == null || v === '') return null;
  const n = Number(v);
  return Number.isFinite(n) && n >= 0 && n <= 5 ? Math.round(n * 10) : null;
};

/// Same row as the POS "platform_reviews" projection, scores in tenths.
export function projectReview(r, supplierId, storeId) {
  const id = text(r?.reviewId, 81), createdAt = iso(r?.createdDate);
  if (!id || id.length > 80 || !createdAt) return null;
  const answer = r.comment?.restaurantAnswer;
  const flavor = score(r.rating?.flavorScore), service = score(r.rating?.serviceScore), delivery = score(r.rating?.deliveryScore);
  return {
    key: `trendyol_go:${supplierId}:${storeId}:${id}`,
    platform: 'trendyol_go', reviewId: id, createdAt,
    average: score(r.rating?.average),
    flavor, service, delivery,
    comment: text(r.comment?.text, 4000),
    products: (Array.isArray(r.products) ? r.products : []).map((p) => text(p?.name, 160)).filter(Boolean),
    replyStatus: !answer ? 'waiting' : answer.status === 'APPROVED' ? 'answered' : answer.status === 'REJECTED' ? 'rejected' : 'pendingApproval',
    replyText: answer ? text(answer.text, 4000) : null,
  };
}

const finished = new Set(['Delivered', 'Cancelled', 'UnSupplied', 'Unsupplied', 'Returned']);
const istanbulMidnight = (now) => Math.floor((now + 3 * 3_600_000) / DAY) * DAY - 3 * 3_600_000;

export function createReader(cfg, { fetchImpl = fetch, timeoutMs = 9000 } = {}) {
  const headers = {
    Authorization: 'Basic ' + btoa(`${cfg.key}:${cfg.secret}`),
    'User-Agent': `${cfg.supplierId} - SelfIntegration`,
    'x-agentname': 'NohutFalafelPOS', 'x-executor-user': cfg.user, Accept: 'application/json',
  };
  async function get(path, query) {
    const url = `${HOST}${path}?${new URLSearchParams(query)}`;
    let res;
    try {
      res = await fetchImpl(url, { method: 'GET', headers, redirect: 'error', signal: AbortSignal.timeout(timeoutMs) });
    } catch { throw new Error('network'); }
    if (res.status !== 200) throw new Error(`http_${res.status}`);
    try { return await res.json(); } catch { throw new Error('body'); }
  }
  async function pages(path, query, max) {
    const out = [];
    for (let page = 0; page < max; page++) {
      const j = await get(path, { ...query, page, size: 50 });
      const rows = Array.isArray(j) ? j : j?.content;
      if (!Array.isArray(rows)) throw new Error('body');
      out.push(...rows);
      const total = Number(j.totalPages);
      if (Number.isFinite(total) && total > 0 ? page + 1 >= total : rows.length < 50) break;
    }
    return out;
  }
  return {
    /// Today's orders (Istanbul) plus older ones still open, newest first.
    async orders(now) {
      const rows = await pages(`/integrator/order/meal/suppliers/${cfg.supplierId}/packages`,
        { packageModificationStartDate: now - DAY, packageModificationEndDate: now }, 10);
      const midnight = istanbulMidnight(now), byId = new Map();
      for (const raw of rows) {
        if (cfg.storeId && raw?.storeId != null && String(raw.storeId) !== cfg.storeId) continue;
        const o = projectOrder(raw);
        if (o && (Date.parse(o.createdAt) >= midnight || !finished.has(o.status))) byId.set(o.packageId, o);
      }
      return [...byId.values()].sort((a, b) => b.createdAt.localeCompare(a.createdAt) || a.packageId.localeCompare(b.packageId)).slice(0, 300);
    },
    async reviews(now) {
      let storeId = cfg.storeId;
      if (!storeId) {
        const j = await get(`/integrator/store/meal/suppliers/${cfg.supplierId}/stores`, { page: 0, size: 50 });
        const stores = list(j?.restaurants);
        if (stores.length !== 1) throw new Error('store_unclear');
        storeId = String(stores[0].id);
      }
      const rows = await pages(`/integrator/review/meal/suppliers/${cfg.supplierId}/stores/${storeId}/reviews/filter`,
        { startDate: now - 30 * DAY, endDate: now + 300_000 }, 6);
      const byId = new Map();
      for (const raw of rows) { const r = projectReview(raw, cfg.supplierId, storeId); if (r) byId.set(r.reviewId, r); }
      return [...byId.values()].sort((a, b) => b.createdAt.localeCompare(a.createdAt)).slice(0, 200);
    },
  };
}

/// One scheduled run. [rpc] calls the database; [push] delivers the messages.
export async function runOnce({ cfg, key, reader, rpc, push, now }) {
  const begin = await rpc('nohut_trendyol_live_begin', { p_key: key, p_restaurant: cfg.restaurantId });
  if (!begin.ok) return { status: 403 };
  const errors = [];
  const safe = (name, call) => call().catch((e) => { errors.push(`${name}:${e.message}`); return null; });
  const [orders, reviews] = await Promise.all([
    safe('orders', () => reader.orders(now)),
    begin.body?.reviewsDue ? safe('reviews', () => reader.reviews(now)) : null,
  ]);
  const saved = await rpc('nohut_trendyol_live_store', {
    p_restaurant: cfg.restaurantId, p_orders: orders, p_reviews: reviews, p_error: errors.join(' ').slice(0, 80) || null });
  if (!saved.ok) return { status: 500 };
  if (saved.body?.queued > 0) await push();
  return { status: 200, errors };
}
