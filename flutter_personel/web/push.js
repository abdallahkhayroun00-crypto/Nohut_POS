// Browser half of phone notifications; called from lib/web_push_web.dart.
window.nohutPush = {
  // unsupported | install (iPhone, not on the home screen) | default | denied | granted
  ios() {
    return /iphone|ipad|ipod/i.test(navigator.userAgent) ||
      (navigator.platform === 'MacIntel' && navigator.maxTouchPoints > 1);
  },
  installed() {
    return matchMedia('(display-mode: standalone)').matches || navigator.standalone === true;
  },
  state() {
    const ios = this.ios();
    if (ios && !this.installed()) return 'install';
    if (!isSecureContext || !('serviceWorker' in navigator) || !('PushManager' in window) || !('Notification' in window)) return 'unsupported';
    return Notification.permission;
  },
  // Must run straight from the tap (iPhone rule).
  ask() { return Promise.resolve(Notification.requestPermission()); },
  // Subscribes this browser; returns JSON {endpoint, keys}.
  async subscribe(key) {
    const reg = await navigator.serviceWorker.register('/push-sw.js', {scope: '/push/'});
    const sw = reg.active || reg.waiting || reg.installing;
    if (sw && sw.state !== 'activated') {
      await new Promise((ok, no) => {
        const done = () => { if (sw.state === 'activated') ok(); else if (sw.state === 'redundant') no(new Error('worker')); };
        sw.addEventListener('statechange', done);
        done();
      });
    }
    const pad = '='.repeat((4 - key.length % 4) % 4);
    const raw = Uint8Array.from(atob((key + pad).replace(/-/g, '+').replace(/_/g, '/')), (c) => c.charCodeAt(0));
    let sub = await reg.pushManager.getSubscription();
    if (sub) {
      const old = new Uint8Array(sub.options.applicationServerKey || []);
      if (old.length !== raw.length || old.some((v, i) => v !== raw[i])) { await sub.unsubscribe(); sub = null; }
    }
    sub = sub || await reg.pushManager.subscribe({userVisibleOnly: true, applicationServerKey: raw});
    return JSON.stringify(sub.toJSON());
  },
  // Shows one on this phone, the same way a real one is shown.
  async test(title, body) {
    const reg = await navigator.serviceWorker.getRegistration('/push/');
    if (!reg) throw new Error('worker');
    await reg.showNotification(title, {body, tag: 'nohut-test', icon: '/icons/Icon-192.png', badge: '/icons/Icon-192.png', lang: 'tr', renotify: true});
  },
};
