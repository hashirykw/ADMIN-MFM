// site-rebuild · Sir saves a crash course → the website rebuilds (about a minute) so the dates are
// written into the page itself (no text popping in after load) and into Google's event data.
// Only Sir (admin) may call it. The Vercel deploy hook URL is a secret kept in Supabase.
import { createClient } from "npm:@supabase/supabase-js@2";
import { cors, json } from "./cors.ts";

// The server key comes from Supabase itself (never from this repo). Order: a named secret key
// (e.g. "zahidanwer"), then the legacy service-role key, and the `default` secret key only last.
function serverKey(): string {
  let all: Record<string, string> = {};
  try { all = JSON.parse(Deno.env.get("SUPABASE_SECRET_KEYS") ?? "{}"); } catch { /* none */ }
  const named = Object.entries(all).find(([k]) => k !== "default");
  return named?.[1] ?? Deno.env.get("SUPABASE_SERVICE_ROLE_KEY") ?? all["default"] ?? "";
}

const URL = Deno.env.get("SUPABASE_URL")!;
const SERVICE = serverKey();
const HOOK = Deno.env.get("SITE_DEPLOY_HOOK") ?? "";

Deno.serve(async (req) => {
  if (req.method === "OPTIONS") return new Response("ok", { headers: cors(req) });
  const token = (req.headers.get("authorization") ?? "").replace(/^Bearer\s+/i, "");
  if (!token) return json(req, { ok: false, reason: "not_allowed" }, 403);
  const admin = createClient(URL, SERVICE, { auth: { persistSession: false, autoRefreshToken: false } });
  const { data: u } = await admin.auth.getUser(token);
  if (!u?.user) return json(req, { ok: false, reason: "not_allowed" }, 403);
  const { data: p } = await admin.from("profiles").select("role,status").eq("id", u.user.id).single();
  if (!p || p.role !== "admin" || p.status !== "active") return json(req, { ok: false, reason: "not_allowed" }, 403);
  // Sir's session must have the 6-digit 2-step code, like everything else Sir does
  let aal = "aal1";
  try { aal = JSON.parse(atob(token.split(".")[1].replace(/-/g, "+").replace(/_/g, "/"))).aal ?? "aal1"; } catch { /* aal1 */ }
  const { data: okSession } = await admin.rpc("admin_session_ok", { p_uid: u.user.id, p_aal: aal });
  if (okSession !== true) return json(req, { ok: false, reason: "not_allowed" }, 403);
  if (!HOOK) return json(req, { ok: false, reason: "no_hook" }, 500);
  const r = await fetch(HOOK, { method: "POST" });
  await admin.from("activity_log").insert({ actor_id: u.user.id, actor_role: "admin", action: "site.rebuild", entity: "website", detail: { status: r.status } });
  return json(req, { ok: r.ok });
});
