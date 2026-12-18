// Nohut Falafel reservation page: shows status pushes (confirmed, declined,
// change answered) even when the page is closed. No caching, no tracking.
self.addEventListener('install', () => self.skipWaiting());
self.addEventListener('activate', e => e.waitUntil(self.clients.claim()));
self.addEventListener('push', e => {
  let d = {};
  try { d = e.data ? e.data.json() : {}; } catch { d = {body: e.data && e.data.text()}; }
  e.waitUntil(self.registration.showNotification(d.title || 'Nohut Falafel', {
    body: d.body || 'Rezervasyonunuzda güncelleme var.',
    icon: 'assets/icon-192.png', badge: 'assets/icon-192.png', tag: d.tag || 'nohut-reservation',
    data: {url: self.registration.scope},
  }));
});
self.addEventListener('notificationclick', e => {
  e.notification.close();
  e.waitUntil((async () => {
    const all = await self.clients.matchAll({type: 'window', includeUncontrolled: true});
    for (const c of all) if (c.url.startsWith(self.registration.scope)) return c.focus();
    return self.clients.openWindow(self.registration.scope);
  })());
});
