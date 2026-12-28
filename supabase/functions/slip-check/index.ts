// request handlers of slip-check; the checking itself is in core.ts
import { cors, json } from "./cors.ts";
import { admin, LOGIN_DOMAIN, emailFailed, mailCfg, sendMailFull } from "../_shared/logins.ts";
import { webhookSecret } from "./env.ts";
import { gate, replay, same, sha256, tick } from "./core.ts";
async function claim(req: Request) {
let b: Record<string, unknown>; try { b = await req.json(); } catch { return json(req, { ok: false }, 400); }
const id = Number(b.q), secret = String(b.secret ?? "");
if (!id || secret.length < 32 || secret.length > 128) return json(req, { ok: false }, 400);
const { data: q } = await admin.from("queries").select("id, status, student_id, claim_hash, claimed_at, device_hash, purpose, ai_state, verify_note, kind, created_at").eq("id", id).maybeSingle();
if (!q || !q.claim_hash || !same(q.claim_hash, await sha256(secret))) return json(req, { ok: false, state: "unknown" });
if (q.status === "closed") return json(req, { ok: true, ready: false, state: "back", note: q.verify_note ?? null });
if (q.status !== "enrolled" || !q.student_id) return json(req, { ok: true, ready: false, state: q.ai_state === "ok" || q.ai_state === "sent" || q.ai_state === "waiting" ? "checking" : "with_ta" });
if (q.claimed_at) return json(req, { ok: true, ready: false, state: "done" });
if (q.device_hash && q.purpose !== "renew") {
const { count } = await admin.from("queries").select("id", { count: "exact", head: true }).eq("device_hash", q.device_hash).eq("kind", "existing")
.gt("created_at", new Date(Date.now() - 30 * 864e5).toISOString());
if ((count ?? 0) > 1) { await admin.from("queries").update({ claimed_at: new Date().toISOString() }).eq("id", id); return json(req, { ok: true, ready: false, state: "shared" }); }
}
const { data: p } = await admin.from("profiles").select("login_id, status, role").eq("id", q.student_id).maybeSingle();
if (!p || p.role !== "student" || !["active", "fee_due"].includes(p.status)) return json(req, { ok: true, ready: false, state: "with_ta" });
const { data: link, error } = await admin.auth.admin.generateLink({ type: "magiclink", email: `${p.login_id.toLowerCase()}@${LOGIN_DOMAIN}` });
if (error || !link?.properties?.hashed_token) return json(req, { ok: true, ready: false, state: "checking" });
await admin.from("queries").update({ claimed_at: new Date().toISOString() }).eq("id", id);
return json(req, { ok: true, ready: true, token_hash: link.properties.hashed_token, login_id: p.login_id });
}
async function resendHook(req: Request) {
const secret = webhookSecret();
const body = await req.text();
if (!secret) return new Response("{}", { status: 404 });
const id = req.headers.get("svix-id") ?? "", ts = req.headers.get("svix-timestamp") ?? "", sigs = req.headers.get("svix-signature") ?? "";
if (!id || !ts || Math.abs(Date.now() / 1000 - Number(ts)) > 600) return new Response("{}", { status: 400 });
const key = await crypto.subtle.importKey("raw", Uint8Array.from(atob(secret), (c) => c.charCodeAt(0)), { name: "HMAC", hash: "SHA-256" }, false, ["sign"]);
const mac = btoa(String.fromCharCode(...new Uint8Array(await crypto.subtle.sign("HMAC", key, new TextEncoder().encode(`${id}.${ts}.${body}`)))));
if (!sigs.split(" ").some((s) => same(s.split(",")[1] ?? "", mac))) return new Response("{}", { status: 401 });
let ev: any; try { ev = JSON.parse(body); } catch { return new Response("{}", { status: 400 }); }
if (ev.type === "email.bounced" || ev.type === "email.complained") {
const { data: m } = await admin.from("mail_out").update({ state: "failed", error: ev.type }).eq("provider_id", ev.data?.email_id ?? "-").select("query_id").maybeSingle();
if (m?.query_id) await emailFailed(m.query_id, ev.type === "email.bounced" ? "The email bounced: the address doesn't exist." : "Marked as spam.");
}
return new Response("{}", { status: 200 });
}
Deno.serve(async (req) => {
if (req.method === "OPTIONS") return new Response("ok", { headers: cors(req) });
if (req.method !== "POST") return json(req, { ok: false, reason: "method" }, 405);
const url = new URL(req.url);
if (url.searchParams.get("hook") === "resend") return resendHook(req);
const secret = req.headers.get("x-ai-secret");
if (secret) {
const { data: cfg } = await admin.rpc("ai_config");
if (!same(secret, cfg?.secret ?? "")) return new Response("{}", { status: 403 });
const body = await req.clone().json().catch(() => ({}));
if (typeof body.test_to === "string") {
const r = await sendMailFull(body.test_to, "Test · Sir Fazil Maniya portal emails",
{ html: "<p>This is a test from Sir Fazil Maniya's student portal. Login emails will look like they come from this address.</p>", text: "This is a test from Sir Fazil Maniya's student portal." });
const cfg = await mailCfg();
return json(req, { ok: r.ok, error: r.error ?? null, via: cfg.gmail ? "gmail" : cfg.resend ? "resend" : "none" });
}
if (Array.isArray(body.replay)) return json(req, { ok: true, items: await replay(body.replay.map(Number).filter(Boolean)) });
try { return json(req, await tick()); } catch (e) { console.error(e); return json(req, { ok: false }, 500); }
}
const origin = req.headers.get("origin") ?? "";
if (origin && !/^https:\/\/(www\.)?mohammadfazilmaniya\.com$|^http:\/\/localhost:\d+$/.test(origin)) return json(req, { ok: false, reason: "origin" }, 403);
const action = url.searchParams.get("a");
try {
if (action === "gate") return await gate(req);
if (action === "claim") return await claim(req);
} catch (e) { console.error(e); return json(req, { ok: false, reason: "server" }, 500); }
return json(req, { ok: false, reason: "action" }, 400);
});
