// Face ID / Touch ID / fingerprint for the browser app; called from
// lib/face_web.dart. The PIN is stored only encrypted: the AES key comes from
// the phone's passkey (WebAuthn PRF), which answers after the face or finger.
(() => {
  const slot = (user) => 'nohut.face.' + user;
  const b64 = (b) => btoa(String.fromCharCode(...new Uint8Array(b)));
  const raw = (s) => Uint8Array.from(atob(s), (c) => c.charCodeAt(0));
  const text = (s) => new TextEncoder().encode(s);
  const salt = text('nohut-pin-v1');
  const random = (n) => crypto.getRandomValues(new Uint8Array(n));
  let live = null; // {user, id, key}: the key of this opened page, never stored

  const read = (user) => {
    try { return JSON.parse(localStorage.getItem(slot(user))); } catch (_) { return null; }
  };
  const keyFrom = async (secret) => {
    const base = await crypto.subtle.importKey('raw', secret, 'HKDF', false, ['deriveKey']);
    return crypto.subtle.deriveKey({name: 'HKDF', hash: 'SHA-256', salt, info: text('pin')}, base,
      {name: 'AES-GCM', length: 256}, false, ['encrypt', 'decrypt']);
  };
  const save = async (user, id, key, pin) => {
    const iv = random(12);
    const data = await crypto.subtle.encrypt({name: 'AES-GCM', iv}, key, text(pin));
    localStorage.setItem(slot(user), JSON.stringify({id, iv: b64(iv), data: b64(data)}));
    live = {user, id, key};
  };
  // The person's own "cancel" is an answer, not a failure.
  const cancelled = (e) => e && (e.name === 'NotAllowedError' || e.name === 'AbortError');
  const ask = async (id) => {
    const c = await navigator.credentials.get({publicKey: {
      challenge: random(32), userVerification: 'required', timeout: 60000,
      allowCredentials: [{type: 'public-key', id: raw(id), transports: ['internal']}],
      extensions: {prf: {eval: {first: salt}}},
    }});
    const secret = c.getClientExtensionResults().prf?.results?.first;
    if (!secret) throw new Error('prf');
    return keyFrom(secret);
  };

  window.nohutFace = {
    async supported() {
      if (!isSecureContext || !window.PublicKeyCredential || !crypto.subtle) return false;
      return await PublicKeyCredential.isUserVerifyingPlatformAuthenticatorAvailable();
    },
    has(user) { return read(user) != null; },
    async enable(user, pin) {
      try {
        const c = await navigator.credentials.create({publicKey: {
          challenge: random(32), rp: {name: 'Nohut'}, timeout: 60000,
          user: {id: random(16), name: user, displayName: user},
          pubKeyCredParams: [{type: 'public-key', alg: -7}, {type: 'public-key', alg: -257}],
          authenticatorSelection: {authenticatorAttachment: 'platform', userVerification: 'required', residentKey: 'preferred'},
          extensions: {prf: {eval: {first: salt}}},
        }});
        const prf = c.getClientExtensionResults().prf;
        if (!prf || prf.enabled === false) throw new Error('prf');
        const id = b64(c.rawId);
        const key = prf.results?.first ? await keyFrom(prf.results.first) : await ask(id);
        await save(user, id, key, pin);
        return true;
      } catch (e) {
        if (cancelled(e)) return false;
        throw e;
      }
    },
    async open(user) {
      const kept = read(user);
      if (!kept) return null;
      try {
        const key = await ask(kept.id);
        const pin = await crypto.subtle.decrypt({name: 'AES-GCM', iv: raw(kept.iv)}, key, raw(kept.data));
        live = {user, id: kept.id, key};
        return new TextDecoder().decode(pin);
      } catch (e) {
        if (!cancelled(e)) localStorage.removeItem(slot(user)); // passkey removed: type the PIN again
        return null;
      }
    },
    // New PIN / username: wrapped again with the key of this page, or off.
    async follow(oldUser, newUser, pin) {
      const mine = live && live.user === oldUser ? live : null;
      localStorage.removeItem(slot(oldUser));
      if (!mine) return false;
      await save(newUser, mine.id, mine.key, pin);
      return true;
    },
    forget(user) { localStorage.removeItem(slot(user)); live = null; },
  };
})();
