import { createClient } from "npm:@supabase/supabase-js@2";
export function serverKey(): string {
let all: Record<string, string> = {};
try { all = JSON.parse(Deno.env.get("SUPABASE_SECRET_KEYS") ?? "{}"); } catch { /* none */ }
const named = Object.entries(all).find(([k]) => k !== "default");
return named?.[1] ?? Deno.env.get("SUPABASE_SERVICE_ROLE_KEY") ?? all["default"] ?? "";
}
export const URL = Deno.env.get("SUPABASE_URL")!;
export const SERVICE = serverKey();
export const RESEND = Deno.env.get("RESEND_API_KEY") ?? "";
export const MAIL_FROM = Deno.env.get("MAIL_FROM") ?? "Sir Fazil Maniya <portal@mohammadfazilmaniya.com>";
export const REPLY_TO = Deno.env.get("MAIL_REPLY_TO") ?? "";
export let GMAIL_HOOK = Deno.env.get("GMAIL_HOOK_URL") ?? "";
let GMAIL_SECRET = Deno.env.get("GMAIL_HOOK_SECRET") ?? "";
let cfgAt = 0;
export async function mailCfg() {
if (!(Deno.env.get("GMAIL_HOOK_URL") && Deno.env.get("GMAIL_HOOK_SECRET")) && Date.now() - cfgAt > 60_000) {
cfgAt = Date.now();
const { data } = await admin.rpc("mail_config");
if (data?.gmail_url && data?.gmail_secret) { GMAIL_HOOK = String(data.gmail_url); GMAIL_SECRET = String(data.gmail_secret); }
}
return { gmail: !!(GMAIL_HOOK && GMAIL_SECRET), resend: !!RESEND };
}
export const LOGIN_DOMAIN = "login.mohammadfazilmaniya.com";
export const admin = createClient(URL, SERVICE, { auth: { persistSession: false, autoRefreshToken: false } });
export const PW_ABC = "ABCDEFGHJKMNPQRSTUVWXYZ23456789";
export function password(): string {
const b = new Uint8Array(8); crypto.getRandomValues(b);
const c = Array.from(b, (x) => PW_ABC[x % PW_ABC.length]).join("");
return `MFM-2058-${c.slice(0, 4)}-${c.slice(4)}`;
}
export const clean = (v: unknown, max = 120) => (typeof v === "string" ? v.trim().slice(0, max) : "") || null;
export const phoneOf = (v: unknown) => { const d = String(v ?? "").replace(/[^\d+]/g, ""); return d.length >= 10 ? d.slice(0, 20) : null; };
export const last10 = (v: string | null) => (v ?? "").replace(/\D/g, "").slice(-10);
export const emailOf = (v: unknown) => { const e = clean(v, 120); return e && /^[^\s@]+@[^\s@]+\.[^\s@]{2,}$/.test(e) ? e.toLowerCase() : null; };
export async function makeAuthUser(loginId: string, pw: string, role: string) {
const { data, error } = await admin.auth.admin.createUser({
email: `${loginId.toLowerCase()}@${LOGIN_DOMAIN}`, password: pw, email_confirm: true,
app_metadata: { role }, user_metadata: { login_id: loginId },
});
if (error || !data.user) throw new Error(error?.message ?? "could not create login");
return data.user.id;
}
export async function sendMail(to: string | null, subject: string, mail: { html: string; text: string }) {
return (await sendMailFull(to, subject, mail)).ok;
}
export async function sendMailFull(to: string | null, subject: string, mail: { html: string; text: string }): Promise<{ ok: boolean; id?: string; error?: string; bad?: boolean }> {
if (!to) return { ok: false, error: "no address", bad: true };
const cfg = await mailCfg();
if (cfg.gmail) {
try {
const r = await fetch(GMAIL_HOOK, { method: "POST", headers: { "Content-Type": "text/plain;charset=utf-8" },
body: JSON.stringify({ secret: GMAIL_SECRET, to, subject, html: mail.html, text: mail.text }), redirect: "follow", signal: AbortSignal.timeout(30_000) });
const t = await r.text();
let j: { ok?: boolean; error?: string } = {}; try { j = JSON.parse(t); } catch { /* not json */ }
if (j.ok) return { ok: true };
const err = (j.error ?? `${r.status} ${t.slice(0, 160)}`).slice(0, 200);
console.error("gmail", err);
return { ok: false, error: err, bad: /invalid email|Invalid argument/i.test(err) };
} catch (e) { console.error("gmail", String(e)); return { ok: false, error: String(e).slice(0, 200) }; }
}
if (!RESEND) return { ok: false, error: "email not set up" };
try {
const r = await fetch("https://api.resend.com/emails", {
method: "POST", headers: { Authorization: `Bearer ${RESEND}`, "Content-Type": "application/json" },
body: JSON.stringify({ from: MAIL_FROM, to: [to], subject, html: mail.html, text: mail.text, ...(REPLY_TO ? { reply_to: REPLY_TO } : {}) }),
signal: AbortSignal.timeout(15_000),
});
const t = await r.text();
if (!r.ok) { console.error("resend", r.status, t.slice(0, 300)); return { ok: false, error: `${r.status} ${t.slice(0, 200)}`, bad: r.status === 422 }; }
let id: string | undefined; try { id = JSON.parse(t).id; } catch { /* no id */ }
return { ok: true, id };
} catch (e) { console.error("resend", String(e)); return { ok: false, error: String(e).slice(0, 200) }; }
}
export const esc = (s: string) => s.replace(/[&<>"]/g, (c) => ({ "&": "&amp;", "<": "&lt;", ">": "&gt;", '"': "&quot;" }[c]!));
