// Trendyol GO orders + reviews without the Windows POS (owner 2026-12-21).
// Called by the database scheduler every 30 seconds with its own key. Reads
// Trendyol with the NOHUT_TRENDYOL_* secrets (GET only) and stores a display
// copy; phones read the copy, never this function and never the key.
import webpush from "npm:web-push@3.6.7";
import {alertPayload} from "../_shared/alert_text.mjs";
import { createReader, loadConfig, runOnce } from "./live.mjs";

const url = Deno.env.get("SUPABASE_URL")!;
const service = Deno.env.get("SUPABASE_SERVICE_ROLE_KEY")!;
const rpc = async (fn: string, args: unknown) => {
  const r = await fetch(`${url}/rest/v1/rpc/${fn}`, {
    method: "POST",
    headers: {apikey: service, Authorization: `Bearer ${service}`, "Content-Type": "application/json"},
    body: JSON.stringify(args),
  });
  return {ok: r.ok, body: await r.json().catch(() => null)};
};

async function push(restaurantId: string) {
  const keys = await rpc("nohut_reservation_push_keys", {});
  if (!keys.ok || !keys.body?.public || !keys.body?.private) return; // unclaimed: sent on a later run
  webpush.setVapidDetails("https://nohutfalafel.github.io/qr-menu/reservasyon/", keys.body.public, keys.body.private);
  const claim = await rpc("nohut_trendyol_push_claim", {p_restaurant: restaurantId});
  const gone: string[] = [];
  await Promise.all(((claim.body?.messages ?? []) as any[]).map(async (m) => {
    try {
      await webpush.sendNotification({endpoint: m.endpoint, keys: {p256dh: m.p256dh, auth: m.auth}},
        alertPayload(m), {TTL: 1800, urgency: "high", timeout: 8000});
    } catch (e) {
      const code = (e as {statusCode?: number}).statusCode;
      if (code === 404 || code === 410) gone.push(m.endpoint);
    }
  }));
  if (gone.length) await rpc("nohut_app_push_gone", {p_endpoints: gone});
}

const send = (status: number) => Response.json({}, {status, headers: {"Cache-Control": "no-store"}});
Deno.serve(async (req) => {
  const key = req.headers.get("x-nohut-key") ?? "";
  if (req.method !== "POST" || !/^[0-9a-f]{64}$/.test(key)) return send(403);
  try {
    const body = await req.json().catch(() => null);
    const cfg = loadConfig((k: string) => Deno.env.get(k), body?.restaurant);
    const out = await runOnce({cfg, key, reader: createReader(cfg), rpc, push: () => push(cfg.restaurantId), now: Date.now()});
    if (out.errors?.length) console.warn("trendyol-live", out.errors.join(" "));
    return send(out.status);
  } catch (e) {
    const why = String((e as Error).message);
    console.error("trendyol-live", why.startsWith("config ") ? why : "failed");
    return send(503);
  }
});
