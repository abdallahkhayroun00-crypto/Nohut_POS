// Nohut phone notifications. Registered with its own scope (/push/), so it
// never controls the page or its files. Browsers require every push to show.
self.addEventListener('install', () => self.skipWaiting());
self.addEventListener('activate', (e) => e.waitUntil(self.clients.claim()));
self.addEventListener('push', (e) => {
  let d = {};
  try { d = e.data ? e.data.json() : {}; } catch (_) {}
  const lang = ['tr', 'en', 'fr', 'ar'].includes(d.lang) ? d.lang : 'tr';
  e.waitUntil(self.registration.showNotification(String(d.title || 'Nohut'), {
    body: String(d.body || ''),
    tag: String(d.tag || 'nohut'),
    icon: '/icons/Icon-192.png',
    badge: '/icons/Icon-192.png',
    lang, dir: lang === 'ar' ? 'rtl' : 'ltr',
    timestamp: Date.now(),
    renotify: true,
    vibrate: [250, 120, 250, 120, 450],
    actions: [{action: 'open', title: {tr: 'Aç', en: 'Open', fr: 'Ouvrir', ar: 'فتح'}[lang]}],
  }));
});
self.addEventListener('notificationclick', (e) => {
  e.notification.close();
  e.waitUntil((async () => {
    const pages = await self.clients.matchAll({type: 'window', includeUncontrolled: true});
    if (pages.length) return pages[0].focus();
    return self.clients.openWindow('/');
  })());
});
