// Web Push for the Nohut app (Personel + Yönetici), owner 2026-12-21.
// Only the Windows POS calls this (agent token) right after it reported new
// notifications. Who receives what is decided in the database
// (nohut_agent_app_push_claim): Varım, role, permission, live session.
import webpush from "npm:web-push@3.6.7";
import {alertPayload} from "../_shared/alert_text.mjs";

const url = Deno.env.get("SUPABASE_URL")!;
const key = Deno.env.get("SUPABASE_SERVICE_ROLE_KEY")!;
const send = (data: unknown, status = 200) =>
  Response.json(data, {status, headers: {"Cache-Control": "no-store"}});
const rpc = async (fn: string, args: unknown) => {
  const r = await fetch(`${url}/rest/v1/rpc/${fn}`, {
    method: "POST",
    headers: {apikey: key, Authorization: `Bearer ${key}`, "Content-Type": "application/json"},
    body: JSON.stringify(args),
  });
  return {ok: r.ok, body: await r.json().catch(() => ({}))};
};
let vapid: Promise<void> | null = null;
const vapidReady = () => vapid ??= (async () => {
  const r = await rpc("nohut_reservation_push_keys", {});
  if (!r.ok || !r.body?.public || !r.body?.private) { vapid = null; throw new Error("vapid"); }
  webpush.setVapidDetails("https://nohutfalafel.github.io/qr-menu/reservasyon/", r.body.public, r.body.private);
})();

Deno.serve(async (req) => {
  if (req.method !== "POST" || !req.headers.get("content-type")?.startsWith("application/json")) return send({}, 400);
  try {
    const body = await req.text();
    if (body.length > 1000) return send({}, 413);
    const token = JSON.parse(body).token;
    if (typeof token !== "string" || !/^[0-9a-f]{64}$/.test(token)) return send({}, 403);
    await vapidReady(); // before claiming, so a key problem never drops messages
    const claim = await rpc("nohut_agent_app_push_claim", {p_token: token});
    if (!claim.ok) return send({}, 403);
    const gone: string[] = [];
    let sent = 0, failed = 0;
    await Promise.all(((claim.body?.messages ?? []) as any[]).map(async (m) => {
      try {
        await webpush.sendNotification({endpoint: m.endpoint, keys: {p256dh: m.p256dh, auth: m.auth}},
          alertPayload(m), {TTL: 1800, urgency: "high", timeout: 8000});
        sent++;
      } catch (e) {
        failed++;
        const code = (e as {statusCode?: number}).statusCode;
        if (code === 404 || code === 410) gone.push(m.endpoint);
      }
    }));
    if (gone.length) await rpc("nohut_app_push_gone", {p_endpoints: gone});
    return send({status: "ok", sent, failed, gone: gone.length});
  } catch {
    return send({}, 400);
  }
});
