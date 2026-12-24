// Turns the Flutter web build of the one cloud app (flutter_personel
// lib/app_main.dart) into the page both Pages projects serve:
// - name "Nohut" (one app for Personel and Yönetici, like the APK),
// - the same security headers as before,
// - a /sw.js that removes the old TypeScript PWA's service worker and its
//   caches on phones that installed it, so they load the new app.
// Usage: node scripts/cloud_web_shell.mjs <flutter build/web> <out dir>
import {cpSync, existsSync, readFileSync, rmSync, writeFileSync} from 'node:fs';
import {join} from 'node:path';

const [src, out] = process.argv.slice(2);
if (!src || !out || !existsSync(join(src, 'main.dart.js'))) {
  console.error('usage: cloud_web_shell.mjs <flutter build/web> <out>');
  process.exit(1);
}
rmSync(out, {recursive: true, force: true});
cpSync(src, out, {recursive: true});

const indexPath = join(out, 'index.html');
let index = readFileSync(indexPath, 'utf8');
index = index
  .replace(/<title>[^<]*<\/title>/, '<title>Nohut</title>')
  .replace(/(name="apple-mobile-web-app-title" content=")[^"]*"/, '$1Nohut"')
  .replace(/(name="description" content=")[^"]*"/, '$1Nohut Falafel · Personel ve yönetim"')
  .replace('<!-- <meta name="viewport"', '<meta name="viewport" content="width=device-width, initial-scale=1.0"><!-- <meta name="viewport"');
if (!index.includes('<title>Nohut</title>')) throw new Error('index.html title not found');
writeFileSync(indexPath, index);

const manifestPath = join(out, 'manifest.json');
const manifest = JSON.parse(readFileSync(manifestPath, 'utf8'));
Object.assign(manifest, {
  name: 'Nohut', short_name: 'Nohut', start_url: '/', scope: '/',
  description: 'Nohut Falafel · Personel ve yönetim (bulut)',
});
writeFileSync(manifestPath, JSON.stringify(manifest, null, 2));

// Old PWA worker kill switch: same URL the old app registered.
writeFileSync(join(out, 'sw.js'), `// Retired: the old Nohut PWA worker removes itself and its caches.
self.addEventListener('install', () => self.skipWaiting());
self.addEventListener('activate', (e) => {
  e.waitUntil((async () => {
    for (const k of await caches.keys()) { if (k.startsWith('nohut-shell')) await caches.delete(k); }
    await self.registration.unregister();
    for (const c of await self.clients.matchAll({type: 'window'})) c.navigate(c.url);
  })());
});
`);

writeFileSync(join(out, '_headers'), `/*
  Content-Security-Policy: frame-ancestors 'none'
  X-Frame-Options: DENY
  X-Content-Type-Options: nosniff
  Referrer-Policy: strict-origin-when-cross-origin
  Permissions-Policy: camera=(), microphone=(), geolocation=()
  Strict-Transport-Security: max-age=31536000; includeSubDomains
/sw.js
  Cache-Control: no-cache
/push-sw.js
  Cache-Control: no-cache
/push.js
  Cache-Control: no-cache
/face.js
  Cache-Control: no-cache
/flutter_service_worker.js
  Cache-Control: no-cache
/index.html
  Cache-Control: no-cache
/manifest.json
  Cache-Control: no-cache
`);
console.log('cloud web shell ready:', out);
