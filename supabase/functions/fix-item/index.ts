// fix-item · the student side of "Ask to fix" (migration 0124). The link's token is the only pass; the database keeps its hash.
//   {a:"open",t}  what to send again (first name and boxes only)
//   {a:"mail",t}  emails the link, once, only to the address saved with the request (the panel calls this right after fix_ask)
//   form: t + the boxes + proof (photo/PDF)  saves them; the slip goes to the checker by itself
import { createClient } from "npm:@supabase/supabase-js@2";
const OK = new Set(["https://mohammadfazilmaniya.com", "https://www.mohammadfazilmaniya.com", "https://admin.mohammadfazilmaniya.com", "http://localhost:8099", "http://localhost:8092"]);
const SITE = "https://mohammadfazilmaniya.com", MAX = 6 * 1024 * 1024;
function serverKey(): string {
  let all: Record<string, string> = {};
  try { all = JSON.parse(Deno.env.get("SUPABASE_SECRET_KEYS") ?? "{}"); } catch { /* none */ }
  return Object.entries(all).find(([k]) => k !== "default")?.[1] ?? Deno.env.get("SUPABASE_SERVICE_ROLE_KEY") ?? all["default"] ?? "";
}
const admin = createClient(Deno.env.get("SUPABASE_URL")!, serverKey(), { auth: { persistSession: false, autoRefreshToken: false } });
const hex = (b: ArrayBuffer) => Array.from(new Uint8Array(b), (x) => x.toString(16).padStart(2, "0")).join("");
const sha = async (v: string) => hex(await crypto.subtle.digest("SHA-256", new TextEncoder().encode(v)));
const esc = (s: string) => s.replace(/[&<>"]/g, (c) => ({ "&": "&amp;", "<": "&lt;", ">": "&gt;", '"': "&quot;" }[c]!));
function sniff(b: Uint8Array): { type: string; ext: string } | null {
  const s = (i: number, n: number) => String.fromCharCode(...b.slice(i, i + n));
  if (b[0] === 0xff && b[1] === 0xd8 && b[2] === 0xff) return { type: "image/jpeg", ext: "jpg" };
  if (b[0] === 0x89 && s(1, 3) === "PNG") return { type: "image/png", ext: "png" };
  if (s(0, 4) === "RIFF" && s(8, 4) === "WEBP") return { type: "image/webp", ext: "webp" };
  if (s(0, 5) === "%PDF-") return { type: "application/pdf", ext: "pdf" };
  return null;
}
const WHAT: Record<string, string> = { slip: "This month's fee slip or fee card", selfie: "A clear selfie", name: "Your full name", phone: "Your WhatsApp number", email: "Your email address",
  parent_phone: "Your parent's WhatsApp number", parent_email: "Your parent's email address", gr_no: "Your GR / roll number", session: "Your exam session" };
function mail(o: { first: string; items: string[]; note: string | null }, link: string) {
  const c = "font-family:Arial,Helvetica,sans-serif;", one = o.items.length === 1, first = o.first || "there";
  const lead = one ? "We need one thing from you again. Everything else you sent is saved, so you don't have to fill in the form again."
    : `We need these ${o.items.length} things from you again. Everything else you sent is saved, so you don't have to fill in the form again.`;
  const list = o.items.map((i) => WHAT[i] ?? i);
  const html = `<!doctype html><html><head><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1"><meta name="color-scheme" content="light only"><title>Please send this again</title></head>
<body style="margin:0;padding:0;background:#F3F1EA"><table role="presentation" width="100%" cellpadding="0" cellspacing="0" style="background:#F3F1EA"><tr><td align="center" style="padding:28px 12px">
<table role="presentation" width="100%" cellpadding="0" cellspacing="0" style="max-width:560px;background:#FFFFFF;border-radius:18px;overflow:hidden;border:1px solid #DCD8CB">
<tr><td style="background:#195739;padding:22px 28px;${c}color:#FFFFFF"><div style="font-size:20px;font-weight:bold">Sir Fazil Maniya</div><div style="font-size:13px;opacity:.88;padding-top:2px">O Level &amp; IGCSE Islamiyat · Karachi</div></td></tr>
<tr><td style="${c}padding:28px;color:#141A16;font-size:15px;line-height:1.6">
<p style="margin:0 0 14px;font-size:22px;font-weight:bold">Assalam o Alaikum ${esc(first)},</p><p style="margin:0 0 18px;color:#3A433D">${lead}</p>
<table role="presentation" width="100%" cellpadding="0" cellspacing="0" style="background:#F7F4EA;border:1px solid #D8CDA8;border-radius:14px">
${list.map((l, i) => `<tr><td style="${c}padding:12px 18px;${i < list.length - 1 ? "border-bottom:1px dashed #D8CDA8;" : ""}font-size:15px;font-weight:bold;color:#141A16">${esc(l)}</td></tr>`).join("")}</table>
${o.note ? `<p style="margin:16px 0 0;color:#3A433D"><b>From the team:</b> ${esc(o.note)}</p>` : ""}
<table role="presentation" cellpadding="0" cellspacing="0" style="margin:24px 0 12px"><tr><td style="background:#195739;border-radius:12px"><a href="${link}" style="${c}display:inline-block;padding:14px 26px;color:#FFFFFF;font-weight:bold;font-size:15px;text-decoration:none">Send it now</a></td></tr></table>
<p style="margin:0;font-size:13px;color:#5A635C">It takes less than a minute. The link is only for you, works once and stops after 14 days.</p></td></tr>
<tr><td style="${c}padding:0 28px 24px;font-size:13px;color:#5A635C">Questions? WhatsApp Sir Fazil's team on <a href="https://wa.me/923332488819" style="color:#195739">0333 2488819</a>.</td></tr>
<tr><td style="${c}background:#141A16;padding:16px 28px;font-size:12px;color:#BFB2A6">Sir Fazil Maniya · <a href="${SITE}" style="color:#D9BE7C;text-decoration:none">mohammadfazilmaniya.com</a></td></tr></table></td></tr></table></body></html>`;
  const text = `Assalam o Alaikum ${first},\n\n${lead}\n\n${list.map((l) => "- " + l).join("\n")}\n${o.note ? "\nFrom the team: " + o.note + "\n" : ""}\nSend it here: ${link}\n\nThe link is only for you, works once and stops after 14 days.\nQuestions? WhatsApp Sir Fazil's team on 0333 2488819.`;
  return { subject: one ? `Please send again: ${list[0].replace(/^(Your|A) /, "").toLowerCase()} · Sir Fazil Maniya` : "A few things to send again · Sir Fazil Maniya", html, text };
}
async function send(to: string, m: { subject: string; html: string; text: string }): Promise<string | null> {
  const { data: cfg } = await admin.rpc("mail_config");
  if (!cfg?.gmail_url || !cfg?.gmail_secret) return "email not set up";
  try {
    const r = await fetch(cfg.gmail_url, { method: "POST", headers: { "Content-Type": "text/plain;charset=utf-8" }, redirect: "follow", signal: AbortSignal.timeout(30_000),
      body: JSON.stringify({ secret: cfg.gmail_secret, to, subject: m.subject, html: m.html, text: m.text }) });
    const j = await r.json().catch(() => ({}));
    return j.ok ? null : String(j.error ?? r.status).slice(0, 200);
  } catch (e) { return String(e).slice(0, 200); }
}
Deno.serve(async (req) => {
  const origin = req.headers.get("origin") ?? "";
  const head = { "Access-Control-Allow-Origin": OK.has(origin) ? origin : SITE, "Access-Control-Allow-Headers": "authorization, x-client-info, apikey, content-type", "Access-Control-Allow-Methods": "POST, OPTIONS", "Vary": "Origin", "Content-Type": "application/json", "Cache-Control": "no-store" };
  const out = (b: unknown, status = 200) => new Response(JSON.stringify(b), { status, headers: head });
  if (req.method === "OPTIONS") return new Response("ok", { headers: head });
  if (req.method !== "POST" || (origin && !OK.has(origin))) return out({ ok: false, reason: "origin" }, 403);
  if (Number(req.headers.get("content-length") ?? 0) > MAX + 400_000) return out({ ok: false, reason: "too_big" }, 413);
  try {
    const key = "fx:" + (await sha("mfm-fix:" + ((req.headers.get("x-forwarded-for") ?? "").split(",")[0].trim() || "unknown"))).slice(0, 24);
    const { count } = await admin.from("rate_limits").select("key", { count: "exact", head: true }).eq("key", key).gt("at", new Date(Date.now() - 3600_000).toISOString());
    if ((count ?? 0) >= 120) return out({ ok: false, reason: "too_many" }, 429);
    await admin.from("rate_limits").insert({ key });

    if ((req.headers.get("content-type") ?? "").includes("json")) {
      const b = await req.json().catch(() => ({}));
      const t = String(b.t ?? "");
      if (!/^[a-f0-9]{64}$/.test(t)) return out({ ok: false, reason: "unknown" });
      const h = await sha(t);
      if (b.a === "open") {
        const { data: f } = await admin.rpc("fix_open", { p_hash: h });
        return out(f ? { ok: true, state: f.state, items: f.items, note: f.note, first: f.first, campus: f.campus, gr_kind: f.gr_kind } : { ok: false, reason: "unknown" });
      }
      if (b.a === "mail") {
        const { data: f } = await admin.rpc("fix_mail_claim", { p_hash: h });
        if (!f?.ok) return out({ ok: false, reason: f?.reason ?? "no_mail" });
        const err = await send(f.to_email, mail(f, `${SITE}/fix#t=${t}`));
        await admin.rpc("fix_mail_done", { p_hash: h, p_ok: !err, p_error: err });
        if (err) console.error("fix mail", f.id, err);
        return out({ ok: !err, reason: err ? "mail_failed" : undefined });
      }
      return out({ ok: false, reason: "action" }, 400);
    }
    const form = await req.formData();
    const t = String(form.get("t") ?? "");
    if (!/^[a-f0-9]{64}$/.test(t)) return out({ ok: false, reason: "unknown" });
    const h = await sha(t), { data: f } = await admin.rpc("fix_open", { p_hash: h });
    if (!f || f.state !== "open") return out({ ok: false, reason: f?.state ?? "unknown" });
    const p: Record<string, string> = {};
    for (const k of ["name", "phone", "email", "parent_phone", "parent_email", "gr_no", "session"]) p[k] = String(form.get(k) ?? "").slice(0, 200);
    p.selfie = String(form.get("selfie") ?? "").slice(0, 160_000);
    let path: string | null = null;
    if (f.items.includes("slip")) {
      const file = form.get("proof");
      if (!(file instanceof File) || !file.size) return out({ ok: false, reason: "slip" });
      if (file.size > MAX) return out({ ok: false, reason: "too_big" });
      const bytes = new Uint8Array(await file.arrayBuffer()), kind = sniff(bytes);
      if (!kind) return out({ ok: false, reason: "file_type" });
      path = `${new Date().toISOString().slice(0, 7)}/fix${f.id}-${crypto.randomUUID().slice(0, 8)}.${kind.ext}`;
      const up = await admin.storage.from("slips").upload(path, bytes, { contentType: kind.type, upsert: false });
      if (up.error) { console.error(up.error); return out({ ok: false, reason: "server" }, 500); }
      p.slip_path = path; p.slip_hash = hex(await crypto.subtle.digest("SHA-256", bytes));
    }
    const { data: r, error } = await admin.rpc("fix_save", { p_hash: h, p });
    if (error || !r?.ok) { if (error) console.error(error); if (path) await admin.storage.from("slips").remove([path]); return out({ ok: false, reason: r?.reason ?? "server" }); }
    if (r.old_slip && r.old_slip !== path) await admin.storage.from("slips").remove([r.old_slip]);
    return out({ ok: true });
  } catch (e) { console.error(e); return out({ ok: false, reason: "server" }, 500); }
});
