import test from 'node:test';
import assert from 'node:assert/strict';
import { createReader, loadConfig, projectOrder, projectReview, runOnce } from './live.mjs';

const env = { NOHUT_TRENDYOL_SUPPLIER_ID: '11', NOHUT_TRENDYOL_STORE_ID: '22', NOHUT_TRENDYOL_API_KEY: 'synthetic-key',
  NOHUT_TRENDYOL_API_SECRET: 'synthetic-secret', NOHUT_TRENDYOL_EXECUTOR_USER: 'syn@example.test' };
const restaurant = 'F3000000-0000-4000-8000-000000000001';
const cfg = loadConfig((k) => env[k], restaurant);
const now = Date.parse('2026-12-21T18:00:00Z');
const pkg = (id, over = {}) => ({ id, orderNumber: `N${id}`, packageStatus: 'Created', packageCreationDate: now - 60_000,
  storeId: 22, totalPrice: 245.5, customer: { firstName: 'Gizli', lastName: 'Kişi', email: 'x@y.z' },
  address: { phone: '05550000000', address1: 'Gizli Sokak' }, customerNote: 'Acılı',
  lines: [{ name: 'Falafel', unitSellingPrice: 122.75, items: [{ packageItemId: 'a' }, { packageItemId: 'b' }, { isCancelled: true }],
    modifierProducts: [{ name: 'Büyük' }], removedIngredients: [{ name: 'Soğan' }] }], ...over });
const reply = (body, status = 200) => ({ status, json: async () => body });

test('an order keeps what the kitchen needs and of the customer the name only', () => {
  const o = projectOrder(pkg('1'));
  assert.equal(o.totalCents, 24550);
  assert.deepEqual(o.lines, [{ name: 'Falafel', qty: 2, unitPriceCents: 12275, options: ['Büyük'], removed: ['Soğan'], extras: [] }]);
  assert.equal(o.customerName, 'Gizli Kişi');
  assert.doesNotMatch(JSON.stringify(o), /Gizli Sokak|0555|x@y/);
  assert.equal(projectOrder(pkg('1', { customer: undefined })).customerName, '');
  assert.equal(projectOrder(pkg('1', { testPackage: true })), null);
});

test('phone, address and place only while we bring an open order ourselves', () => {
  const address = { phone: '05550000000', address1: 'Örnek Cad. 3', district: 'Serdivan', city: 'Sakarya', latitude: '40.78', longitude: '30.37' };
  const o = projectOrder(pkg('1', { deliveryType: 'STORE', address }));
  assert.deepEqual([o.customerPhone, o.deliveryAddress, o.customerLat, o.customerLng], ['05550000000', 'Örnek Cad. 3 · Serdivan · Sakarya', 40.78, 30.37]);
  for (const over of [{ deliveryType: 'GO' }, {}, { deliveryType: 'STORE', packageStatus: 'Delivered' }, { deliveryType: 'STORE', packageStatus: 'Cancelled' },
    { deliveryType: 'STORE', storePickupSelected: true }]) {
    assert.doesNotMatch(JSON.stringify(projectOrder(pkg('1', { ...over, address }))), /Örnek|0555|40\.78/);
  }
  const hidden = projectOrder(pkg('1', { deliveryType: 'STORE', address: { phone: '0555***', address1: 'Örn*** Cad', latitude: 0, longitude: null } }));
  assert.ok(!('customerPhone' in hidden) && !('deliveryAddress' in hidden) && !('customerLat' in hidden));
});

test('a note cut inside an emoji is still valid text', () => {
  const note = projectOrder(pkg('1', { customerNote: 'a'.repeat(299) + '😀\0' })).customerNote;
  assert.ok(note.isWellFormed() && !note.includes('\0'));
});

test('review scores are tenths of a star, as on the POS', () => {
  const r = projectReview({ reviewId: 7, createdDate: now, rating: { average: 4.5, flavorScore: 5 },
    comment: { text: 'Güzel', restaurantAnswer: { text: 'Sağ olun', status: 'APPROVED' } }, products: [{ name: 'Humus' }] }, '11', '22');
  assert.deepEqual([r.key, r.average, r.flavor, r.service, r.replyStatus], ['trendyol_go:11:22:7', 45, 50, null, 'answered']);
});

test('only GET requests, all pages, today plus still-open orders of this store', async () => {
  const calls = [];
  const reader = createReader(cfg, { fetchImpl: async (url, init) => {
    calls.push([init.method, new URL(url)]);
    return Number(new URL(url).searchParams.get('page')) === 0
      ? reply({ totalPages: 2, content: [pkg('1'), pkg('2', { storeId: 99 }),
          pkg('3', { packageStatus: 'Delivered', packageCreationDate: now - 23 * 3_600_000 })] })
      : reply({ totalPages: 2, content: [pkg('4', { packageStatus: 'Picking', packageCreationDate: now - 23 * 3_600_000 })] });
  } });
  assert.deepEqual((await reader.orders(now)).map((o) => o.packageId), ['1', '4']);
  assert.equal(calls.length, 2);
  assert.ok(calls.every(([m, u]) => m === 'GET' && u.host === 'api.tgoapis.com'));
});

test('a failed part keeps the last copy, the error has no secret, and a new order is pushed', async () => {
  const sent = [];
  let pushed = 0;
  const out = await runOnce({ cfg, key: 'k', now,
    reader: createReader(cfg, { fetchImpl: async (url) => url.includes('/review/') ? reply({}, 401) : reply({ content: [pkg('1')] }) }),
    push: async () => { pushed++; },
    rpc: async (fn, a) => { sent.push([fn, a]); return { ok: true, body: fn.endsWith('begin') ? { reviewsDue: true } : { queued: 1 } }; } });
  const store = sent[1][1];
  assert.equal(out.status, 200);
  assert.equal(store.p_reviews, null);
  assert.equal(store.p_orders.length, 1);
  assert.equal(store.p_error, 'reviews:http_401');
  assert.equal(pushed, 1);
});

test('a wrong scheduler key never reaches Trendyol', async () => {
  const boom = async () => { throw new Error('must not be called'); };
  const out = await runOnce({ cfg, key: 'x', now, push: boom, reader: { orders: boom, reviews: boom },
    rpc: async () => ({ ok: false }) });
  assert.equal(out.status, 403);
});

test('missing settings stop the run', () => {
  assert.throws(() => loadConfig((k) => (k === 'NOHUT_TRENDYOL_API_KEY' ? '' : env[k]), restaurant), /^Error: config API_KEY$/);
  assert.throws(() => loadConfig((k) => env[k]), /^Error: config restaurant$/);
});
