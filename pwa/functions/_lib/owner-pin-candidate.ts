// Server-only helper for #111. Never import into browser src/.
// A 256-bit randomly generated pepper is a future secret binding, NOT
// a public or PIN-derived password. No fallback or embedded secret.
export async function ownerPinCandidate(ownerId: string, pin: string, pepperHex: string): Promise<string> {
  if (!/^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/.test(ownerId) ||
      !/^[0-9]{5}$/.test(pin) || !/^[0-9a-f]{64}$/.test(pepperHex) ||
      /^(..)(?:\1){31}$/.test(pepperHex)) throw new Error('invalid_owner_pin_configuration');
  const raw = Uint8Array.from(pepperHex.match(/../g)!, byte => parseInt(byte,16));
  try {
    const key = await crypto.subtle.importKey('raw', raw, {name:'HMAC',hash:'SHA-256'}, false, ['sign']);
    const bytes = await crypto.subtle.sign('HMAC',key,new TextEncoder().encode('nohut-owner-pin-v1|'+ownerId+'|'+pin));
    return Array.from(new Uint8Array(bytes), byte => byte.toString(16).padStart(2,'0')).join('');
  } finally { raw.fill(0); }
}
