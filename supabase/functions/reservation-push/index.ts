// Web Push for website reservations (owner 2026-12-18: guests get a
// notification when the restaurant answers). Free: standard Web Push with
// VAPID, no SMS or paid service.
//  - subscribe: from the reservation page (ticket token, or reference + phone)
//  - history:   every booking on the same phone (after proving one booking)
//  - guest:     name of a returning guest from the phone (rate-limited)
//  - flush:     from the Windows POS (agent token) after each inbox sync; sends
//               every queued status change and drops dead subscriptions.
import webpush from "npm:web-push@3.6.7";

const url = Deno.env.get("SUPABASE_URL")!;
const key = Deno.env.get("SUPABASE_SERVICE_ROLE_KEY")!;

const headers = {
  "Access-Control-Allow-Origin": "https://nohutfalafel.github.io",
  "Access-Control-Allow-Headers": "authorization, content-type, apikey",
  "Access-Control-Allow-Methods": "POST, OPTIONS",
  "Cache-Control": "no-store",
};
const send = (data: unknown, status = 200) => Response.json(data, {status, headers});
const rpc = async (fn: string, args: unknown) => {
  const r = await fetch(`${url}/rest/v1/rpc/${fn}`, {
    method: "POST",
    headers: {apikey: key, Authorization: `Bearer ${key}`, "Content-Type": "application/json"},
    body: JSON.stringify(args),
  });
  return {ok: r.ok, body: await r.json().catch(() => ({}))};
};
// VAPID keys live in Supabase Vault (read through a service-role-only RPC).
let vapid: Promise<void> | null = null;
const vapidReady = () => vapid ??= (async () => {
  const r = await rpc("nohut_reservation_push_keys", {});
  if (!r.ok || !r.body?.public || !r.body?.private) { vapid = null; throw new Error("vapid"); }
  webpush.setVapidDetails("https://nohutfalafel.github.io/qr-menu/reservasyon/", r.body.public, r.body.private);
})();
const sha256 = async (s: string) =>
  Array.from(new Uint8Array(await crypto.subtle.digest("SHA-256", new TextEncoder().encode(s))),
    (v) => v.toString(16).padStart(2, "0")).join("");

const TEXT: Record<string, string> = {
  confirmed: "Rezervasyonunuz onaylandı ✓",
  declined: "Üzgünüz, bu saat için yer ayıramadık",
  cancelled: "Rezervasyonunuz iptal edildi",
  expired: "Rezervasyon talebinizin süresi doldu",
  accept_edit: "Değişikliğiniz onaylandı ✓",
  reject_edit: "Değişikliğiniz kabul edilemedi; rezervasyonunuz önceki haliyle geçerli",
  accept_cancel: "İptal talebiniz onaylandı",
  reject_cancel: "İptal talebiniz kabul edilmedi; rezervasyonunuz geçerli",
  reminder: "Rezervasyonunuz yaklaşıyor ⏰ Sizi bekliyoruz",
  arrived: "Hoş geldiniz! Masanız hazır, afiyet olsun 🧆",
  completed: "Bizi tercih ettiğiniz için teşekkürler 💚 Yine bekleriz",
};

Deno.serve(async (req) => {
  if (req.method === "OPTIONS") return new Response(null, {headers});
  if (req.method !== "POST" || !req.headers.get("content-type")?.startsWith("application/json")) return send({}, 400);
  try {
    const body = await req.text();
    if (body.length > 6000) return send({}, 413);
    const input = JSON.parse(body);
    if (input.action === "subscribe") {
      const s = input.subscription;
      if (!s || typeof s.endpoint !== "string" || !/^https:\/\/[^\s]{10,700}$/.test(s.endpoint) ||
          typeof s.keys?.p256dh !== "string" || typeof s.keys?.auth !== "string" ||
          s.keys.p256dh.length > 200 || s.keys.auth.length > 100) return send({}, 400);
      const p: Record<string, unknown> = {endpoint: s.endpoint, p256dh: s.keys.p256dh, auth: s.keys.auth};
      if (typeof input.token === "string" && /^[a-f0-9]{64}$/.test(input.token)) p.hash = await sha256(input.token);
      else if (typeof input.ref === "string" && /^[A-F0-9]{8}$/.test(input.ref) &&
               typeof input.phone === "string" && /^\+[1-9]\d{7,14}$/.test(input.phone)) {
        p.ref = input.ref; p.phone = input.phone;
      } else return send({}, 400);
      const r = await rpc("nohut_reservation_push_subscribe", {p});
      return r.ok && r.body?.status === "ok" ? send({status: "ok"}) : send({error: r.body?.status ?? "invalid"}, 409);
    }
    // Guest history: every booking on the same phone, after proving one booking.
    if (input.action === "history") {
      const p: Record<string, unknown> = {};
      if (typeof input.token === "string" && /^[a-f0-9]{64}$/.test(input.token)) p.hash = await sha256(input.token);
      else if (typeof input.ref === "string" && /^[A-F0-9]{8}$/.test(input.ref) &&
               typeof input.phone === "string" && /^\+[1-9]\d{7,14}$/.test(input.phone)) {
        p.ref = input.ref; p.phone = input.phone;
      } else return send({}, 400);
      const r = await rpc("nohut_reservation_history_v1", {p});
      return r.ok && r.body?.status === "ok" ? send({items: r.body.items}) : send({error: "lookup"}, 409);
    }
    // Returning guest: phone first, the name of its latest booking comes back
    // (owner's choice). Limited per caller in the database.
    if (input.action === "guest") {
      if (typeof input.phone !== "string" || !/^\+[1-9]\d{7,14}$/.test(input.phone)) return send({}, 400);
      const ip = req.headers.get("cf-connecting-ip") || req.headers.get("x-forwarded-for")?.split(",")[0]?.trim() || "other";
      const r = await rpc("nohut_reservation_guest_name_v1", {p: {phone: input.phone, source: await sha256(key + ip)}});
      return r.ok && r.body?.status === "ok" ? send({name: r.body.name ?? null}) : send({error: r.body?.status ?? "invalid"}, 409);
    }
    if (input.action === "flush") {
      if (typeof input.token !== "string" || !/^[0-9a-f]{64}$/.test(input.token)) return send({}, 403);
      await vapidReady(); // before claiming, so a key problem never drops queued messages
      const claim = await rpc("nohut_agent_reservation_push_claim", {p_token: input.token});
      if (!claim.ok) return send({}, 403);
      const gone: string[] = [];
      let sent = 0;
      for (const m of (claim.body?.messages ?? []) as any[]) {
        const title = TEXT[m.decision ?? ""] ?? TEXT[m.state] ?? "Rezervasyonunuzda güncelleme var";
        const when = new Date(m.slot).toLocaleString("tr-TR", {timeZone: "Europe/Istanbul", day: "numeric", month: "long", hour: "2-digit", minute: "2-digit"});
        try {
          await webpush.sendNotification({endpoint: m.endpoint, keys: {p256dh: m.p256dh, auth: m.auth}},
            JSON.stringify({title, body: `${m.reference} · ${when} · ${m.party} kişi`, tag: m.reference}), {TTL: 86400});
          sent++;
        } catch (e) {
          const code = (e as {statusCode?: number}).statusCode;
          if (code === 404 || code === 410) gone.push(m.endpoint);
        }
      }
      if (gone.length) await rpc("nohut_reservation_push_gone", {p_endpoints: gone});
      return send({status: "ok", sent, gone: gone.length});
    }
    return send({}, 400);
  } catch {
    return send({}, 400);
  }
});
