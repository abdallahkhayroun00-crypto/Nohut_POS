// The APK signs in through the Supabase Edge Function nohut-auth, which must
// run exactly the same LoginBff as the Cloudflare PWA.
// @ts-expect-error Node types are not part of this browser/Workers tsconfig.
import { readFileSync } from 'node:fs';
import { describe, expect, it } from 'vitest';

describe('nohut-auth edge copy', () => {
  it('supabase/functions/nohut-auth/bff.ts is a byte copy of functions/_lib/bff.ts', () => {
    const a = readFileSync(new URL('../functions/_lib/bff.ts', import.meta.url), 'utf8');
    const b = readFileSync(new URL('../../supabase/functions/nohut-auth/bff.ts', import.meta.url), 'utf8');
    expect(b).toBe(a);
  });
});
