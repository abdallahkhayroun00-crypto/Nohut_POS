// Sign-in server for the Android APK on Supabase (owner 2026-12-20/21: the
// APK showed "Sunucuya ulaşılamadı" and no request ever reached Supabase,
// while the same calls from outside Turkey worked: *.pages.dev is not
// reachable from the phone's network without a VPN, supabase.co is).
// Same LoginBff as the Cloudflare PWA (bff.ts is a byte copy of
// pwa/functions/_lib/bff.ts, checked by pwa/test/edge-auth-copy.test.ts).
// Deploy with verify_jwt = false: the phone has no JWT before sign-in.
import { LoginBff, Throttle, type BffEnv } from "./bff.ts";

const url = Deno.env.get("SUPABASE_URL") ?? "";
const publishable = Deno.env.get("SUPABASE_ANON_KEY") ?? "";
const service = Deno.env.get("SUPABASE_SERVICE_ROLE_KEY") ?? "";
// The owner's Auth user id (an id, not a credential); a secret may override it.
const ownerId = Deno.env.get("NOHUT_OWNER_USER_ID") || "2f4fbd8d-e989-4de3-99b2-003b9515933a";
const throttle = new Throttle();

// The owner's provider e-mail is read from Auth by the configured user id,
// so it is never stored in a secret or in the repository.
let ownerEmail: Promise<string> | null = null;
const loadOwnerEmail = () => ownerEmail ??= (async () => {
  if (!/^[0-9a-f-]{36}$/.test(ownerId) || !service) return "";
  const r = await fetch(`${url}/auth/v1/admin/users/${ownerId}`, {
    headers: { apikey: service, Authorization: `Bearer ${service}` },
  });
  const u = await r.json().catch(() => ({}));
  if (!r.ok || typeof u?.email !== "string") { ownerEmail = null; return ""; }
  return u.email;
})();

Deno.serve(async (request: Request) => {
  const path = new URL(request.url).pathname.split("/").filter(Boolean);
  const action = path[path.length - 1] ?? "";
  // LoginBff checks Origin against the request origin: the phone sends the
  // public Supabase origin, so the request is rebuilt on that origin.
  const headers = new Headers(request.headers);
  const ip = (request.headers.get("x-forwarded-for") ?? "").split(",")[0].trim();
  if (ip) headers.set("CF-Connecting-IP", ip);
  const body = request.method === "POST" ? await request.text() : undefined;
  const inner = new Request(`${url}/api/auth/${action}`, { method: request.method, headers, body });
  const env: BffEnv = {
    SUPABASE_URL: url,
    SUPABASE_PUBLISHABLE_KEY: publishable,
    NOHUT_OWNER_USERNAME: Deno.env.get("NOHUT_OWNER_USERNAME") ?? "",
    NOHUT_OWNER_LOCAL_USERNAME: Deno.env.get("NOHUT_OWNER_LOCAL_USERNAME") ?? "",
    NOHUT_OWNER_USER_ID: ownerId,
    NOHUT_OWNER_EMAIL: await loadOwnerEmail().catch(() => ""),
  };
  return new LoginBff(env, (input, init) => fetch(input, init), throttle).handle(inner, action);
});
