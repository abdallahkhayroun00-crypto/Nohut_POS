import { describe, expect, it } from 'vitest';
import { ownerPinCandidate } from '../functions/_lib/owner-pin-candidate';

const pepper = '00112233445566778899aabbccddeeff102132435465768798a9bacbdcedfe0f';
const owner = 'f1000000-0000-4000-8000-000000000002';
const other = 'f1000000-0000-4000-8000-000000000003';

describe('owner PIN broker derivation (synthetic)', () => {
  it('is deterministic, keyed and account-bound', async () => {
    const a = await ownerPinCandidate(owner,'58291',pepper);
    expect(a).toMatch(/^[0-9a-f]{64}$/);
    expect(await ownerPinCandidate(owner,'58291',pepper)).toBe(a);
    expect(await ownerPinCandidate(owner,'83924',pepper)).not.toBe(a);
    expect(await ownerPinCandidate(other,'58291',pepper)).not.toBe(a);
    expect(await ownerPinCandidate(owner,'58291',pepper.slice(2)+'11')).not.toBe(a);
  });
  it('rejects absent, repeated or malformed secret and invalid account/PIN', async () => {
    for (const args of [
      [owner,'58291',''], [owner,'58291','00'.repeat(32)],
      [owner,'58291','x'.repeat(64)], [owner,'1234',pepper], ['invalid','58291',pepper],
    ] as const) {
      await expect(ownerPinCandidate(args[0],args[1],args[2])).rejects.toThrow('invalid_owner_pin_configuration');
    }
  });
});
