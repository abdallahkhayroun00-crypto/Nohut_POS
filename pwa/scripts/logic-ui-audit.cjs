// Chromium against the actual Flutter widgets compiled for web, not a mock DOM.
// No production origin or cloud credentials; all non-loopback traffic blocked.
const { chromium } = require('playwright');
const { createServer } = require('node:http');
const { readFileSync, statSync, mkdirSync, writeFileSync } = require('node:fs');
const { resolve, extname, sep } = require('node:path');
const assert = require('node:assert/strict');

const root = resolve(process.argv[2]);
const out = resolve(process.argv[3]);
mkdirSync(out, { recursive: true });
const types = { '.html': 'text/html', '.js': 'text/javascript', '.mjs': 'text/javascript', '.json': 'application/json', '.wasm': 'application/wasm', '.png': 'image/png', '.ttf': 'font/ttf', '.otf': 'font/otf' };
const server = createServer((req, res) => {
  try {
    const pathname = decodeURIComponent(new URL(req.url, 'http://localhost').pathname);
    const path = resolve(root, '.' + pathname);
    if (path !== root && !path.startsWith(root + sep)) throw Error('invalid path');
    const file = statSync(path).isDirectory() ? resolve(path, 'index.html') : path;
    res.writeHead(200, {'Content-Type': types[extname(file)] || 'application/octet-stream'});
    res.end(readFileSync(file));
  } catch { res.writeHead(404); res.end(); }
});
(async () => {
  await new Promise(r => server.listen(0, '127.0.0.1', r));
  const base = 'http://127.0.0.1:' + server.address().port;
  const browser = await chromium.launch({headless: true});
  const results = [];
  const waitForSemanticText = async (page, text) => {
    const until = Date.now() + 30000;
    while (Date.now() < until) {
      if (await page.locator('flt-semantics').evaluateAll((els, needle) =>
        els.some(e => (e.textContent + ' ' + e.getAttribute('aria-label')).includes(needle)), text)) return;
      await page.waitForTimeout(200);
    }
    throw Error('Missing Flutter semantics: ' + text);
  };
  try {
    for (const width of [320, 390, 768, 1280, 1920]) {
      for (const theme of ['light', 'dark']) {
        for (const screen of ['staff', 'reservation', 'owner']) {
          const context = await browser.newContext({ viewport: {width, height: 900}, colorScheme: theme, serviceWorkers: 'block' });
          const page = await context.newPage();
          const errors = [];
          page.on('pageerror', e => errors.push(e.message));
          await page.route('**/*', r => r.request().url().startsWith(base + '/') || r.request().url().startsWith('data:') || r.request().url().startsWith('blob:') ? r.continue() : r.abort());
          const name = screen + '-' + width + '-' + theme;
          try {
            await page.goto(base + '/?screen=' + screen + '&theme=' + theme);
            await page.locator('flutter-view').waitFor({timeout: 30000});
            await page.locator('flt-semantics').first().waitFor({state:'attached', timeout:30000});
            const expected = screen === 'staff' ? 'Hoş geldiniz' : screen === 'owner' ? 'Ana Sayfa' : 'Rezervasyonlar';
            await waitForSemanticText(page, expected);
            await page.screenshot({path: resolve(out, name + '.png')});
            if (screen === 'reservation') {
              await page.getByRole('button', {name: /Yeni Rezervasyon/}).click({timeout: 10000});
              await waitForSemanticText(page, 'Kaydet');
              await page.screenshot({path: resolve(out, name + '-form.png')});
            }
            assert.deepEqual(errors, []);
            results.push({name, ok: true});
          } catch (e) {
            await page.screenshot({path: resolve(out, name + '-failure.png')}).catch(()=>{});
            results.push({name, ok: false, error: String(e), errors});
          } finally { await context.close(); }
        }
      }
    }
  } finally {
    writeFileSync(resolve(out,'results.json'), JSON.stringify(results,null,2));
    await browser.close(); server.close();
  }
  console.log(JSON.stringify(results,null,2));
  assert.ok(results.every(r => r.ok), 'Some browser cases failed');
})().catch(e => { console.error(e); server.close(); process.exitCode=1; });
