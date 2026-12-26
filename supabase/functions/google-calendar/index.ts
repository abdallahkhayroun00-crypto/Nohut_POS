// Vardiya in the person's own Google Calendar (owner 2026-12-26).
//   GET  /go?s=ticket   from the phone, on to Google's own page
//   GET  /callback      back from Google; ends on a page of ours
//   POST /sync          the database scheduler, every minute, with its own key
// The client secret and the tokens never leave the server.
import { createGoogle, finishLink, runAll } from "./sync.mjs";

const base = Deno.env.get("SUPABASE_URL")!;
const service = Deno.env.get("SUPABASE_SERVICE_ROLE_KEY")!;
const rpc = async (fn: string, args: unknown) => {
  const r = await fetch(`${base}/rest/v1/rpc/${fn}`, {
    method: "POST",
    headers: {apikey: service, Authorization: `Bearer ${service}`, "Content-Type": "application/json"},
    body: JSON.stringify(args),
  });
  return {ok: r.ok, body: await r.json().catch(() => null)};
};

const clientId = (Deno.env.get("NOHUT_GCAL_CLIENT_ID") ?? "").trim();
const clientSecret = (Deno.env.get("NOHUT_GCAL_CLIENT_SECRET") ?? "").trim();
const google = createGoogle({clientId, clientSecret, redirectUri: `${base}/functions/v1/google-calendar/callback`});

const headers = {"Cache-Control": "no-store", "Referrer-Policy": "no-referrer"};
const send = (status: number) => Response.json({}, {status, headers});
const to = (url: string) => new Response(null, {status: 302, headers: {...headers, Location: url}});
// Supabase shows no HTML of its own, so the last page lives beside the menu.
const end = (word: string) => to(`https://nohutfalafel.github.io/qr-menu/takvim/#${word}`);

Deno.serve(async (req) => {
  const url = new URL(req.url);
  const path = url.pathname.split("/").pop();
  try {
    if (req.method === "POST" && path === "sync") {
      const key = req.headers.get("x-nohut-key") ?? "";
      if (!/^[0-9a-f]{64}$/.test(key)) return send(403);
      if (!clientId || !clientSecret) return send(503);
      const out = await runAll({key, rpc, google});
      if (out.errors.length) console.warn("google-calendar", out.errors.join(" "));
      return send(out.status);
    }
    if (req.method !== "GET") return send(405);
    if (path === "go") {
      if (!clientId || !clientSecret) return end("hazir-degil");
      const state = url.searchParams.get("s") ?? "";
      if (!/^[0-9a-f]{64}$/.test(state)) return end("eski");
      const ticket = await rpc("nohut_gcal_ticket", {p_state: state, p_use: false});
      return ticket.ok && ticket.body?.status === "ok" ? to(google.consentUrl(state)) : end("eski");
    }
    if (path === "callback") return end(await finishLink({query: url.searchParams, rpc, google}));
    return send(404);
  } catch {
    console.error("google-calendar failed");
    return req.method === "GET" ? end("hata") : send(503);
  }
});
