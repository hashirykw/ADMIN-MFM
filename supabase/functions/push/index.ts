// push · delivers a notification to the phones of the person it's for.
// Called by the database (pg_net) right after a notification row is written; the call carries a
// secret that only the database and this function know. Also called once with {"init":true}
// to create the site's push keys (VAPID) the first time; the private key never leaves the server.
import webpush from "npm:web-push@3.6.7";
import { createClient } from "npm:@supabase/supabase-js@2";
import { cors, json } from "./cors.ts";

function serverKey(): string {
  let all: Record<string, string> = {};
  try { all = JSON.parse(Deno.env.get("SUPABASE_SECRET_KEYS") ?? "{}"); } catch { /* none */ }
  const named = Object.entries(all).find(([k]) => k !== "default");
  return named?.[1] ?? Deno.env.get("SUPABASE_SERVICE_ROLE_KEY") ?? all["default"] ?? "";
}
const db = createClient(Deno.env.get("SUPABASE_URL")!, serverKey(), { auth: { persistSession: false, autoRefreshToken: false } });

type Cfg = { vapid_public?: string; vapid_private?: string; push_hook_secret?: string };
async function config(): Promise<Cfg> {
  const { data } = await db.rpc("push_config");
  let cfg = (data ?? {}) as Cfg;
  if (!cfg.vapid_public || !cfg.vapid_private) {
    const k = webpush.generateVAPIDKeys();
    await db.rpc("push_set_vapid", { p_public: k.publicKey, p_private: k.privateKey });
    cfg = ((await db.rpc("push_config")).data ?? {}) as Cfg;      // whichever pair won is the one to use
  }
  return cfg;
}
const same = (a: string, b: string) => {
  if (!a || !b || a.length !== b.length) return false;
  let d = 0; for (let i = 0; i < a.length; i++) d |= a.charCodeAt(i) ^ b.charCodeAt(i); return d === 0;
};

Deno.serve(async (req) => {
  if (req.method === "OPTIONS") return new Response("ok", { headers: cors(req) });
  if (req.method !== "POST") return json(req, { ok: false }, 405);
  let body: { id?: number; init?: boolean; broadcast?: number } = {};
  try { body = await req.json(); } catch { return json(req, { ok: false }, 400); }
  const cfg = await config();
  if (body.init) return json(req, { ok: true, ready: !!cfg.vapid_public });

  // only the database may ask for a delivery
  if (!same(req.headers.get("x-push-secret") ?? "", cfg.push_hook_secret ?? "")) return json(req, { ok: false }, 403);
  // one of Sir's notifications to website visitors (0094): every saved phone that wants this kind
  if (body.broadcast) {
    const { data: b } = await db.rpc("broadcast_targets", { p_id: Number(body.broadcast) });
    if (!b || !b.subs?.length) return json(req, { ok: true, sent: 0 });
    webpush.setVapidDetails("https://mohammadfazilmaniya.com", cfg.vapid_public!, cfg.vapid_private!);
    const payload = JSON.stringify({ title: b.title, body: b.body ?? "", url: "https://mohammadfazilmaniya.com" + (b.link ?? "/"), tag: "mfm-" + b.kind + ":" + body.broadcast, kind: b.kind });
    let sent = 0;
    for (let i = 0; i < b.subs.length; i += 50) {
      await Promise.all(b.subs.slice(i, i + 50).map(async (s: { endpoint: string; p256dh: string; auth: string }) => {
        try { await webpush.sendNotification({ endpoint: s.endpoint, keys: { p256dh: s.p256dh, auth: s.auth } }, payload, { TTL: 60 * 60 * 24, urgency: "normal" }); sent++; }
        catch (e) { const code = (e as { statusCode?: number }).statusCode; if (code === 404 || code === 410) await db.rpc("visitor_push_drop", { p_endpoint: s.endpoint }); }
      }));
    }
    await db.rpc("broadcast_sent", { p_id: Number(body.broadcast), p_n: sent });
    return json(req, { ok: true, sent });
  }
  const id = Number(body.id);
  if (!Number.isFinite(id)) return json(req, { ok: false }, 400);
  const { data: t } = await db.rpc("push_targets", { p_id: id });
  if (!t || !t.subs?.length) return json(req, { ok: true, sent: 0 });

  webpush.setVapidDetails("https://mohammadfazilmaniya.com", cfg.vapid_public!, cfg.vapid_private!);
  const site = t.role === "admin" || t.role === "assistant" ? "https://admin.mohammadfazilmaniya.com" : "https://mohammadfazilmaniya.com";
  const payload = JSON.stringify({ title: t.title, body: t.body ?? "", url: site + (t.link ?? "/"), tag: t.kind + ":" + id, kind: t.kind });
  let sent = 0;
  await Promise.all(t.subs.map(async (s: { endpoint: string; p256dh: string; auth: string }) => {
    try {
      await webpush.sendNotification({ endpoint: s.endpoint, keys: { p256dh: s.p256dh, auth: s.auth } }, payload, { TTL: 60 * 60 * 24, urgency: "high" });
      sent++;
    } catch (e) {
      const code = (e as { statusCode?: number }).statusCode;
      if (code === 404 || code === 410) await db.rpc("push_gone", { p_endpoint: s.endpoint });   // phone unsubscribed or app removed
      else console.error("push failed", code);
    }
  }));
  return json(req, { ok: true, sent });
});
