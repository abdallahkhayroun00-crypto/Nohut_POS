// Browser smoke test with a fake reservation-inbox (no network, synthetic data).
// node web/reservasyon/test/smoke.cjs [shotDir]
const {chromium} = require('playwright');
const http = require('http'), fs = require('fs'), path = require('path');
const root = path.join(__dirname, '..'), shots = process.argv[2];
const types = {'.html': 'text/html', '.js': 'text/javascript', '.css': 'text/css', '.webp': 'image/webp', '.ttf': 'font/ttf'};
const server = http.createServer((q, s) => {
  const f = path.join(root, decodeURIComponent(q.url.split('?')[0].split('#')[0]).replace(/\/$/, '/index.html'));
  if (!f.startsWith(root) || !fs.existsSync(f)) { s.writeHead(404); return s.end(); }
  s.writeHead(200, {'Content-Type': types[path.extname(f)] || 'application/octet-stream'}); fs.createReadStream(f).pipe(s);
});
const fail = m => { console.error('FAIL', m); process.exitCode = 1; };
(async () => {
  await new Promise(r => server.listen(0, r));
  const base = `http://localhost:${server.address().port}/`;
  const b = await chromium.launch();
  const p = await b.newPage({viewport: {width: 390, height: 844}, deviceScaleFactor: shots ? 2 : 1});
  const errors = []; p.on('pageerror', e => errors.push(e.message)); p.on('console', m => m.type() === 'error' && errors.push(m.text()));
  let row = null; const calls = [];
  await p.route('**/functions/v1/reservation-inbox', async route => {
    const q = JSON.parse(route.request().postData()); calls.push(q.action);
    const ok = json => route.fulfill({status: 200, contentType: 'application/json', body: JSON.stringify(json)});
    const bad = code => route.fulfill({status: 409, contentType: 'application/json', body: JSON.stringify({error: code})});
    switch (q.action) {
      case 'availability': case 'editAvailability': return ok({busy: [2]});
      case 'create':
        if (!/^[a-f0-9]{64}$/.test(q.token) || !q.phone.startsWith('+90') || q.tables.includes(2)) return bad('invalid');
        row = {reference: '3FA9C21B', slot: new Date(Date.parse(q.slot + ':00+03:00')).toISOString(), party: q.party, tables: q.tables,
          state: 'pending', food: q.food, join: q.join, revision: 0, proposal: null, decision: null, phone: q.phone, token: q.token};
        return ok(row);
      case 'status': return q.token === row?.token ? ok(row) : bad('invalid');
      case 'lookup': return q.ref === row?.reference && q.phone === row.phone ? ok(row) : bad('lookup');
      case 'edit':
        if (q.revision !== row.revision) return bad('stale');
        row = {...row, revision: row.revision + 1, proposal: {kind: 'edit', slot: q.slot, tables: q.tables, party: q.party}}; return ok(row);
      case 'cancel': row = {...row, revision: row.revision + 1, proposal: {kind: 'cancel'}}; return ok(row);
    }
    return bad('invalid');
  });
  await p.route('**/functions/v1/reservation-push', route => {
    const q = JSON.parse(route.request().postData()); calls.push('push:' + q.action);
    if (q.action === 'guest') return route.fulfill({status: 200, contentType: 'application/json', body: JSON.stringify({name: q.phone === '+905320000099' ? 'Kayıtlı Misafir' : null})});
    const items = row ? [row, {reference: '0A1B2C3D', slot: '2026-11-02T15:00:00Z', party: 3, tables: [1], state: 'confirmed', food: []}] : [];
    return route.fulfill({status: 200, contentType: 'application/json', body: JSON.stringify({items})});
  });
  const shot = async n => { if (!shots) return; await p.waitForTimeout(700); await p.screenshot({path: path.join(shots, n + '.png'), fullPage: n.endsWith('full') || n.startsWith('v3-')}); };
  await p.goto(base);
  await p.waitForSelector('.day');
  await shot('v2-1-ust');
  await shot('v2-0-full');
  // Monday is closed, the first open day is chosen.
  const closed = await p.$$eval('.day', d => d.filter(x => x.disabled && x.textContent.includes('kapalı')).length);
  if (!closed) fail('no closed Monday in the strip');
  // Step 1: party, day, time. Devam stays off until a time is picked.
  for (let i = 0; i < 4; i++) await p.click('#more');
  await p.click('.day:not([disabled]) >> nth=1');
  if (!(await p.isDisabled('#submit'))) fail('step 1 continues without a time');
  await p.click('.time:not([disabled]) >> text=19:30');
  await shot('v3-1-zaman');
  await p.click('#submit');
  // Step 2: POS floor plan; 6 guests → two tables suggested, never the busy one.
  await p.waitForSelector('[data-step="2"]:not([hidden]) .floor .door');
  await p.waitForFunction(() => document.querySelector('.tbl[data-n="2"]').disabled);
  const picked = await p.$$eval('.tbl[aria-pressed=true]', t => t.map(x => +x.dataset.n));
  if (picked.length !== 2 || picked.includes(2)) fail('suggestion ' + picked);
  if ((await p.$$('.floor .chair')).length < 10) fail('chairs missing');
  await shot('v3-2-masa');
  // Deselect both → cannot continue; pick back.
  for (const n of picked) await p.click(`.tbl[data-n="${n}"]`);
  if (!(await p.isDisabled('#submit'))) fail('step 2 continues with no table');
  for (const n of picked) await p.click(`.tbl[data-n="${n}"]`);
  // "Masa seçmeden devam et" suggests free tables and moves on.
  await p.click('#skip-table');
  if (!(await p.isVisible('[data-step="3"]'))) fail('skip table did not move on');
  await p.click('#back'); await p.click('#submit');
  // Step 3: menu, skippable.
  if ((await p.textContent('#submit')) !== 'Atla') fail('step 3 skip label');
  await p.click('.menu li >> nth=1 >> .add'); await p.click('.menu li >> nth=1 >> .add');
  await p.click('.cat >> text=İçecekler'); await p.click('.menu li >> nth=0 >> .add');
  if (!(await p.textContent('#food-count')).includes('3 ürün')) fail('food count');
  await shot('v3-3-menu');
  await p.click('#submit');
  // Step 4: details + review.
  if (!(await p.textContent('#review')).includes('19:30')) fail('review');
  if (!(await p.textContent('#review')).includes('Restoran seçecek')) fail('skip label');
  // Back keeps choices.
  await p.click('#back'); if (!(await p.textContent('#food-count')).includes('3 ürün')) fail('back lost food'); await p.click('#submit');
  // Validation: one word name is refused, without a request.
  await p.fill('#name', 'Örnek'); await p.fill('#phone', '0532 000 00 07');
  await p.click('#submit');
  if (calls.includes('create')) fail('created with an invalid name');
  if (!(await p.textContent('#error')).includes('soyad')) fail('name error text');
  await p.fill('#name', 'Örnek Misafir');
  await shot('v3-4-bilgiler');
  await p.click('#submit');
  await p.waitForSelector('#ticket:not([hidden])');
  if ((await p.textContent('#t-ref')) !== '3FA9C21B') fail('ticket ref');
  if (!(await p.textContent('#t-state')).includes('Onay bekliyor')) fail('ticket state');
  await shot('v3-5-bilet');
  // Edit → proposal note, buttons hidden while pending review.
  await p.click('#edit');
  await p.waitForSelector('dialog[open] .tbl');
  await shot('v3-6-degistir');
  await p.click('dialog .go');
  await p.waitForFunction(() => document.querySelector('#t-note').textContent.includes('Değişiklik talebiniz'));
  if (await p.isVisible('#edit')) fail('edit visible while a proposal waits');
  // Reload with the hash restores the ticket through status.
  await p.reload(); await p.waitForSelector('#ticket:not([hidden])');
  // Lookup with a wrong phone fails, with the right one works.
  await p.evaluate(() => { localStorage.clear(); location.hash = ''; }); await p.context().clearCookies();
  await p.goto(base); await p.click('.tab >> text=Rezervasyonum');
  await p.fill('#f-ref', '3fa9c21b'); await p.fill('#f-phone', '0532 000 00 08'); await p.click('#f-go');
  await p.waitForFunction(() => document.querySelector('#error').textContent.includes('bulunamadı'));
  await p.fill('#f-phone', '+90 532 000 00 07'); await p.click('#f-go');
  await p.waitForSelector('#ticket:not([hidden])');
  await shot('v2-5-bulundu');
  if (!(await p.isVisible('#history li'))) fail('history list');
  // Name and phone are prefilled for the next booking.
  await p.evaluate(() => localStorage.setItem('nohut-reservation', JSON.stringify({ref: '3FA9C21B', phone: '+905320000007', name: 'Örnek', full: 'Örnek Misafir'})));
  await p.goto(base);
  if (await p.inputValue('#name') !== 'Örnek Misafir' || await p.inputValue('#phone') !== '05320000007') fail('prefill ' + await p.inputValue('#name') + ' ' + await p.inputValue('#phone'));
  // The cookie alone (what iPhone copies into a Home Screen app) restores the booking.
  await p.evaluate(() => { localStorage.clear(); location.hash = ''; });
  await p.goto(base); await p.click('.tab >> text=Rezervasyonum');
  await p.waitForSelector('#ticket:not([hidden])');
  // iPhone Safari: the notify button explains the Home Screen step with a greeting.
  await p.evaluate(() => localStorage.setItem('nohut-reservation', JSON.stringify({ref: '3FA9C21B', phone: '+905320000007', name: 'Örnek'})));
  const ios = await b.newPage({viewport: {width: 390, height: 844}, deviceScaleFactor: shots ? 2 : 1,
    userAgent: 'Mozilla/5.0 (iPhone; CPU iPhone OS 18_2 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/18.2 Mobile/15E148 Safari/604.1'});
  await ios.goto(base); await ios.evaluate(() => localStorage.setItem('nohut-reservation', JSON.stringify({ref: '3FA9C21B', phone: '+905320000007', name: 'Örnek'})));
  await ios.route('**/functions/v1/reservation-inbox', r => r.fulfill({status: 200, contentType: 'application/json', body: JSON.stringify(row)}));
  await ios.route('**/functions/v1/reservation-push', r => r.fulfill({status: 200, contentType: 'application/json',
    body: JSON.stringify({items: [row, {reference: '0A1B2C3D', slot: '2026-11-02T15:00:00Z', party: 3, tables: [1], state: 'confirmed', food: []}]})}));
  await ios.reload(); await ios.click('.tab >> text=Rezervasyonum'); await ios.waitForSelector('#ticket:not([hidden])');
  await ios.waitForSelector('#history li');
  if (shots) { await ios.waitForTimeout(700); await ios.screenshot({path: path.join(shots, 'v4-gecmis.png'), fullPage: true}); }
  await ios.click('#notify'); await ios.waitForSelector('dialog[open] .share-hint');
  if (!(await ios.textContent('dialog[open] h3')).includes('Merhaba Örnek')) fail('guide greeting');
  if (shots) { await ios.waitForTimeout(700); await ios.screenshot({path: path.join(shots, 'v4-ios-rehber.png')}); }
  // Phone first: a returning number fills the name (still editable).
  await p.goto(base); await p.evaluate(() => { localStorage.clear(); document.querySelector('#name').value = ''; document.querySelector('#phone').value = '';
    document.querySelectorAll('.step').forEach(x => { x.hidden = x.dataset.step !== '4'; }); });
  await p.context().clearCookies();
  await p.fill('#phone', '0532 000 00 99');
  await p.waitForFunction(() => document.querySelector('#name').value === 'Kayıtlı Misafir');
  if (!(await p.isVisible('#guest-hint'))) fail('guest hint');
  await shot('v4-telefon-once');
  await p.fill('#phone', '0532 000 00 98');
  await p.waitForTimeout(300);
  if (await p.inputValue('#name') !== '') fail('another number must clear an autofilled name');
  await p.fill('#phone', '0532 000 00 99'); await p.waitForFunction(() => document.querySelector('#name').value === 'Kayıtlı Misafir');
  await p.fill('#name', 'Kayıtlı Misafir Düzeltildi'); await p.fill('#phone', '0532 000 00 98');
  if (await p.inputValue('#name') !== 'Kayıtlı Misafir Düzeltildi') fail('a typed name is never cleared');
  const real = errors.filter(e => !/favicon|404|409/.test(e));
  if (real.length) fail('console: ' + real.join(' | '));
  console.log(process.exitCode ? 'smoke FAILED' : 'smoke OK', calls.join(','));
  await b.close(); server.close();
})().catch(e => { console.error(e); process.exit(1); });
