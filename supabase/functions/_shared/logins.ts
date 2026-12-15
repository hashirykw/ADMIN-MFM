// =====================================================================================
// Shared by admin-users (a TA or Sir making a login) and slip-check (the AI approving a slip).
// Holds the secret key, so only server functions import it. Moved here from admin-users in Dec 2026.
// =====================================================================================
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
// Sending from Sir's own Gmail: a small Google Apps Script in his account (Web app, runs as him) sends each email,
// so it arrives from his own address and stays in his Sent folder under "Portal logins". Used when set.
// The script's address and secret come from the function secrets, or else from the database (private.settings,
// readable only by the server through mail_config()).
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

// Passwords look like "MFM-2058-K7M4-Q9P2": the familiar MFM-2058- start, then 8 random characters
// (about a trillion possibilities, where the old 4 digits gave only 9,000). No 0/O or 1/I/L, so they
// read cleanly on WhatsApp. The sign-in pages accept them in any case, so phone auto-caps can't lock anyone out.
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

// Email goes out through Resend (free plan: 3,000 a month, 100 a day). Needs RESEND_API_KEY and a
// verified sending domain (mohammadfazilmaniya.com); until then the panel shows the login to send on WhatsApp.
export async function sendMail(to: string | null, subject: string, mail: { html: string; text: string }) {
  return (await sendMailFull(to, subject, mail)).ok;
}
// ok + Resend's id (used to match a later "bounced" webhook), or why it failed. `bad` = the address itself was refused.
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
export const SITE = "https://mohammadfazilmaniya.com";
// Branded, table-based email (renders the same in Gmail, Outlook and Apple Mail, light or dark).
export function welcomeMail(name: string, who: "student" | "parent" | "assistant", id: string, pw: string, extra = "", reset = false) {
  const where = who === "assistant" ? "https://admin.mohammadfazilmaniya.com" : who === "parent" ? `${SITE}/parent` : `${SITE}/portal`;
  const what = who === "assistant" ? "assistant panel" : who === "parent" ? "parent access" : "student portal";
  const first = esc((name || "").split(" ")[0] || "there");
  const lead = reset ? `Here is your new password for the ${what}. Your old password no longer works.`
    : who === "student" ? `Welcome to Sir Fazil Maniya's classes. Your student portal is ready: lectures, paper checking by the MFM team, your marks and your position, all in one place.`
    : who === "parent" ? `You now have parent access to follow your child's attendance, approved marks and position with Sir Fazil Maniya.`
    : `Your assistant panel login for Sir Fazil Maniya's classes is ready.`;
  const steps = who === "student"
    ? ["Tap the green button above.", "Enter your ID and password exactly as shown.", "Add the website to your home screen for one-tap access."]
    : ["Tap the green button above.", "Enter your ID and password exactly as shown."];
  const cell = "font-family:Arial,Helvetica,sans-serif;";
  const html = `<!doctype html><html><head><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1"><meta name="color-scheme" content="light only"><title>${esc(what)}</title></head>
<body style="margin:0;padding:0;background:#F3F1EA">
<div style="display:none;max-height:0;overflow:hidden;opacity:0">Your ${esc(what)} login: ID ${esc(id)}</div>
<table role="presentation" width="100%" cellpadding="0" cellspacing="0" style="background:#F3F1EA"><tr><td align="center" style="padding:28px 12px">
<table role="presentation" width="100%" cellpadding="0" cellspacing="0" style="max-width:560px;background:#FFFFFF;border-radius:18px;overflow:hidden;border:1px solid #DCD8CB">
  <tr><td style="background:#195739;padding:26px 28px">
    <table role="presentation" cellpadding="0" cellspacing="0"><tr>
      <td style="padding-right:14px"><img src="${SITE}/mfm-logo.png" width="48" height="48" alt="" style="display:block;border:0;border-radius:50%;background:#FFFFFF"></td>
      <td style="${cell}color:#FFFFFF"><div style="font-size:20px;font-weight:bold;letter-spacing:-.2px">Sir Fazil Maniya</div><div style="font-size:13px;opacity:.88;padding-top:2px">O Level &amp; IGCSE Islamiyat · Karachi</div></td>
    </tr></table></td></tr>
  <tr><td style="${cell}padding:30px 28px 8px;color:#141A16;font-size:15px;line-height:1.6">
    <p style="margin:0 0 6px;font-size:13px;color:#8A6A1F;font-weight:bold;letter-spacing:.6px;text-transform:uppercase">${reset ? "New password" : "Your login is ready"}</p>
    <p style="margin:0 0 14px;font-size:22px;font-weight:bold;line-height:1.3;color:#141A16">Assalam o Alaikum ${first},</p>
    <p style="margin:0 0 20px;color:#3A433D">${lead}${extra}</p>
    <table role="presentation" width="100%" cellpadding="0" cellspacing="0" style="background:#F7F4EA;border:1px solid #D8CDA8;border-radius:14px">
      <tr><td style="${cell}padding:18px 20px 6px;font-size:12px;color:#6E766F;text-transform:uppercase;letter-spacing:.6px">Your ID</td></tr>
      <tr><td style="padding:0 20px 12px;font-family:'Courier New',Courier,monospace;font-size:22px;font-weight:bold;color:#141A16;letter-spacing:1px">${esc(id)}</td></tr>
      <tr><td style="${cell}padding:6px 20px 6px;font-size:12px;color:#6E766F;text-transform:uppercase;letter-spacing:.6px;border-top:1px dashed #D8CDA8">Password</td></tr>
      <tr><td style="padding:0 20px 18px;font-family:'Courier New',Courier,monospace;font-size:22px;font-weight:bold;color:#141A16;letter-spacing:1px">${esc(pw)}</td></tr>
    </table>
    <table role="presentation" cellpadding="0" cellspacing="0" style="margin:24px 0 8px"><tr><td style="background:#195739;border-radius:12px">
      <a href="${where}" style="${cell}display:inline-block;padding:14px 26px;color:#FFFFFF;font-weight:bold;font-size:15px;text-decoration:none">Sign in to the ${esc(what)}</a></td></tr></table>
    <p style="margin:0 0 18px;font-size:13px;color:#6E766F">Or open <a href="${where}" style="color:#195739">${where.replace("https://", "")}</a></p>
    <ol style="margin:0 0 6px;padding-left:20px;color:#3A433D;font-size:14px">${steps.map((x) => `<li style="margin:0 0 4px">${x}</li>`).join("")}</ol>
  </td></tr>
  <tr><td style="${cell}padding:18px 28px 26px;font-size:13px;line-height:1.6;color:#5A635C">
    <p style="margin:0 0 8px;padding:12px 14px;background:#F1EFE6;border-radius:10px">Keep this email private: anyone with your ID and password can sign in as you. Lost it? Ask Sir Fazil's team for a new password.</p>
    <p style="margin:0">Questions? WhatsApp Sir Fazil's team on <a href="https://wa.me/923332488819" style="color:#195739">0333 2488819</a>.</p>
  </td></tr>
  <tr><td style="${cell}background:#141A16;padding:16px 28px;font-size:12px;color:#BFB2A6">Sir Fazil Maniya · <a href="${SITE}" style="color:#D9BE7C;text-decoration:none">mohammadfazilmaniya.com</a><br>You're getting this because Sir Fazil's team made a login for you.</td></tr>
</table></td></tr></table></body></html>`;
  const text = `Assalam o Alaikum ${(name || "").split(" ")[0] || "there"},

${lead.replace(/<[^>]+>/g, "")}${extra.replace(/<[^>]+>/g, "").replace(/&amp;/g, "&")}

Your ID: ${id}
Password: ${pw}

Sign in: ${where}

Keep this private. Questions? WhatsApp Sir Fazil's team on 0333 2488819.
Sir Fazil Maniya · O Level & IGCSE Islamiyat · mohammadfazilmaniya.com`;
  return { html, text };
}

// A short branded note for a paid order: notes ("we've received your payment") or more sections on an existing login.
// deno-lint-ignore no-explicit-any
export function orderMail(q: any, loginId: string | null) {
  const cell = "font-family:Arial,Helvetica,sans-serif;";
  const first = esc(String(q.name || "").split(" ")[0] || "there");
  const rs = (n: number) => "Rs " + Number(n || 0).toLocaleString("en-PK");
  const course = q.kind === "course";
  const lines: string[] = course
    ? (q.sections ?? []).map((x: string) => "Section " + x)
    : (q.items ?? []).map((i: { title: string; q: number }) => `${i.title}${i.q > 1 ? " × " + i.q : ""}`);
  const lead = course
    ? `Your payment of ${rs(q.amount_rs)} is confirmed. These sections are now open in your student portal, with their paper checks, until your exam.`
    : `Your payment of ${rs(q.amount_rs)} for order #${q.id} is confirmed. ` + (q.delivery === "campus"
      ? `Your printed notes will be ready to collect at ${esc(q.campus_name || "your campus")}. Sir Fazil's team will message you on WhatsApp when they are.`
      : `Sir Fazil's team will message you on WhatsApp to confirm your address and the delivery charge for your city, then send your notes.`);
  const where = `${SITE}/portal`;
  const html = `<!doctype html><html><head><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1"><meta name="color-scheme" content="light only"><title>Payment confirmed</title></head>
<body style="margin:0;padding:0;background:#F3F1EA">
<table role="presentation" width="100%" cellpadding="0" cellspacing="0" style="background:#F3F1EA"><tr><td align="center" style="padding:28px 12px">
<table role="presentation" width="100%" cellpadding="0" cellspacing="0" style="max-width:560px;background:#FFFFFF;border-radius:18px;overflow:hidden;border:1px solid #DCD8CB">
  <tr><td style="background:#195739;padding:22px 28px;${cell}color:#FFFFFF"><div style="font-size:20px;font-weight:bold">Sir Fazil Maniya</div><div style="font-size:13px;opacity:.88;padding-top:2px">O Level &amp; IGCSE Islamiyat · Karachi</div></td></tr>
  <tr><td style="${cell}padding:28px 28px 10px;color:#141A16;font-size:15px;line-height:1.6">
    <p style="margin:0 0 6px;font-size:13px;color:#8A6A1F;font-weight:bold;letter-spacing:.6px;text-transform:uppercase">Payment confirmed · #${q.id}</p>
    <p style="margin:0 0 14px;font-size:22px;font-weight:bold">Assalam o Alaikum ${first},</p>
    <p style="margin:0 0 18px;color:#3A433D">${lead}</p>
    <table role="presentation" width="100%" cellpadding="0" cellspacing="0" style="background:#F7F4EA;border:1px solid #D8CDA8;border-radius:14px">
      ${lines.map((l) => `<tr><td style="${cell}padding:10px 18px;border-bottom:1px dashed #D8CDA8;font-size:14px;color:#141A16">${esc(l)}</td></tr>`).join("")}
      <tr><td style="${cell}padding:12px 18px;font-size:14px;font-weight:bold;color:#141A16">Paid: ${rs(q.amount_rs)}</td></tr>
    </table>
    ${course && loginId ? `<p style="margin:18px 0 6px;color:#3A433D">Sign in with your usual ID <b style="font-family:'Courier New',monospace">${esc(loginId)}</b> and password.</p>
    <table role="presentation" cellpadding="0" cellspacing="0" style="margin:10px 0 8px"><tr><td style="background:#195739;border-radius:12px"><a href="${where}" style="${cell}display:inline-block;padding:14px 26px;color:#FFFFFF;font-weight:bold;font-size:15px;text-decoration:none">Open my portal</a></td></tr></table>` : ""}
  </td></tr>
  <tr><td style="${cell}padding:14px 28px 24px;font-size:13px;color:#5A635C">Questions? WhatsApp Sir Fazil's team on <a href="https://wa.me/923332488819" style="color:#195739">0333 2488819</a>.</td></tr>
  <tr><td style="${cell}background:#141A16;padding:16px 28px;font-size:12px;color:#BFB2A6">Sir Fazil Maniya · <a href="${SITE}" style="color:#D9BE7C;text-decoration:none">mohammadfazilmaniya.com</a></td></tr>
</table></td></tr></table></body></html>`;
  const text = `Assalam o Alaikum ${String(q.name || "").split(" ")[0] || "there"},

${lead.replace(/<[^>]+>/g, "")}

${lines.join("\n")}
Paid: ${rs(q.amount_rs)}
${course && loginId ? `\nSign in with your usual ID ${loginId}: ${where}\n` : ""}
Questions? WhatsApp Sir Fazil's team on 0333 2488819.
Sir Fazil Maniya · mohammadfazilmaniya.com`;
  return { html, text };
}

// =====================================================================================
// Making a student login (and their parent's), from a TA's tap or from an approved AI check
// =====================================================================================
export type Actor = { id: string | null; role: string; sir: boolean; campuses: string[]; system?: boolean };
export type Made = { ok: true; student: { id: string; login_id: string; password: string; name: string; phone: string; email: string | null };
  parent: { login_id: string; password: string | null; existing: boolean; name?: string; children?: string[]; phone: string | null; email: string | null } | null;
  mailed: { student: boolean | "queued"; parent: boolean } } | { ok: false; reason: string; status: number };

export async function logAs(a: Actor, action: string, entity: string, entityId: string, detail: Record<string, unknown>) {
  await admin.from("activity_log").insert({ actor_id: a.id, actor_role: a.system ? "system" : a.role === "admin" && !a.sir ? "manager" : a.role, action, entity, entity_id: entityId, detail });
}

export async function createStudent(a: Actor, body: Record<string, unknown>): Promise<Made> {
  const name = clean(body.full_name, 80), phone = phoneOf(body.phone), campus = clean(body.campus_id, 40);
  if (!name || name.length < 2) return { ok: false, reason: "name", status: 400 };
  if (!phone) return { ok: false, reason: "phone", status: 400 };
  if (!a.system && a.role !== "admin" && !(campus && a.campuses.includes(campus))) return { ok: false, reason: "campus_not_yours", status: 403 };
  if (!phoneOf(body.parent_phone)) return { ok: false, reason: "parent_phone", status: 400 };
  if (last10(phone) === last10(phoneOf(body.parent_phone))) return { ok: false, reason: "same_phone", status: 400 };
  if (body.query_id) {
    const { data: q } = await admin.from("queries").select("id, verify_state, campus_id, status, student_id").eq("id", Number(body.query_id)).maybeSingle();
    if (!q) return { ok: false, reason: "query_gone", status: 404 };
    if (q.student_id || q.status === "enrolled") return { ok: false, reason: "already_made", status: 409 };
    if (!a.system) {
      if (q.verify_state === "rejected") return { ok: false, reason: "rejected", status: 409 };
      if (a.role !== "admin" && q.verify_state === "pending") return { ok: false, reason: "not_verified", status: 409 };
      if (a.role !== "admin" && q.campus_id && q.campus_id !== campus) return { ok: false, reason: "campus_mismatch", status: 409 };
    }
  }
  const syllabus = ["2058", "0493"].includes(String(body.syllabus)) ? String(body.syllabus) : null;
  const email = emailOf(body.email), pPhone = phoneOf(body.parent_phone), pEmail = emailOf(body.parent_email);
  const ids = (await admin.rpc("next_login_ids", { p_role: "student" })).data as { student: string; parent: string };
  const pw = password();
  const uid = await makeAuthUser(ids.student, pw, "student");
  const { error: e1 } = await admin.from("profiles").insert({ id: uid, role: "student", login_id: ids.student, full_name: name, phone, email, created_by: a.id });
  if (e1) { await admin.auth.admin.deleteUser(uid); throw e1; }
  const paidOn = clean(body.paid_on, 10);
  const days = Number(body.fee_days ?? 30) || 30;
  const paidUntil = paidOn && /^\d{4}-\d{2}-\d{2}$/.test(paidOn) ? new Date(Date.parse(paidOn) + days * 864e5).toISOString().slice(0, 10) : null;
  await admin.from("students").insert({ id: uid, syllabus, exam_session: clean(body.exam_session, 40), campus_id: campus,
    school: clean(body.school), gr_no: clean(body.gr_no, 30), gr_kind: ["gr", "roll", "admission", "student_id"].includes(String(body.gr_kind)) ? String(body.gr_kind) : null,
    parent_phone: pPhone, note: clean(body.note, 500), paid_until: paidUntil, selfie_retake: body.selfie_retake === true });
  await admin.rpc("login_copy_set", { p_user: uid, p_pw: pw });

  // parent: one login per parent phone, shared by brothers and sisters; it goes out on WhatsApp from the TA
  // deno-lint-ignore no-explicit-any
  let parent: any = null;
  if (pPhone) {
    const { data: ex } = await admin.from("profiles").select("id, login_id, full_name").eq("role", "parent").eq("phone", pPhone).maybeSingle();
    if (ex) {
      await admin.from("parent_links").insert({ parent_id: ex.id, student_id: uid });
      const { data: kin } = await admin.from("parent_links").select("student_id").eq("parent_id", ex.id);
      const kidIds = (kin ?? []).map((k: { student_id: string }) => k.student_id);
      const { data: kp } = kidIds.length ? await admin.from("profiles").select("id, full_name, created_at").in("id", kidIds).order("created_at") : { data: [] };
      parent = { login_id: ex.login_id, password: null, existing: true, name: ex.full_name, children: (kp ?? []).map((k: { full_name: string }) => k.full_name) };
    } else {
      const ppw = password();
      const pid = await makeAuthUser(ids.parent, ppw, "parent");
      await admin.from("profiles").insert({ id: pid, role: "parent", login_id: ids.parent, full_name: clean(body.parent_name, 80) ?? `Parent of ${name}`, phone: pPhone, email: pEmail, created_by: a.id });
      await admin.from("parent_links").insert({ parent_id: pid, student_id: uid });
      await admin.rpc("login_copy_set", { p_user: pid, p_pw: ppw });
      parent = { login_id: ids.parent, password: ppw, existing: false };
    }
  }
  if (body.query_id) {
    await admin.from("queries").update({ status: "enrolled", student_id: uid, handled_by: a.id, handled_at: new Date().toISOString(),
      enrolled_at: new Date().toISOString(), mail_state: email ? "queued" : "none" }).eq("id", Number(body.query_id));
  }
  // the student's login goes into the email queue (90 a day on the free plan; the rest go next morning)
  let mailedStudent: boolean | "queued" = false;
  if (email) { await queueMail(uid, body.query_id ? Number(body.query_id) : null, email, "welcome"); mailedStudent = await flushMail(1) > 0 ? true : "queued"; }
  await logAs(a, a.system ? "student.created_by_ai" : "student.created", "student", uid, { login_id: ids.student, name, campus, parent: parent?.login_id ?? null, query: body.query_id ?? null });
  return { ok: true, student: { id: uid, login_id: ids.student, password: pw, name, phone, email }, parent: parent && { ...parent, phone: pPhone, email: pEmail }, mailed: { student: mailedStudent, parent: false } };
}

// A paid crash course or workshop: the seat is confirmed; the team sends the pass on WhatsApp.
// deno-lint-ignore no-explicit-any
export function eventMail(q: any, e: any) {
  const cell = "font-family:Arial,Helvetica,sans-serif;";
  const first = String(q.name || "").split(" ")[0] || "there";
  const rs = (n: number) => "Rs " + Number(n || 0).toLocaleString("en-PK");
  const what = e.kind === "workshop" ? "workshop" : "crash course";
  const day = (d: string | null) => d ? new Date(d + "T00:00:00+05:00").toLocaleDateString("en-GB", { weekday: "short", day: "numeric", month: "long", year: "numeric", timeZone: "Asia/Karachi" }) : "";
  const when = e.starts ? day(e.starts) + (e.ends && e.ends !== e.starts ? " to " + day(e.ends) : "") : (e.when_text || "Dates coming soon");
  const rows: [string, string][] = [["What", e.title], ["When", when], ...(e.time_text ? [["Time", e.time_text] as [string, string]] : []),
    ["Where", e.mode === "online" ? "Online (live)" : (e.venue || q.campus_text || "Your campus")], ["Paid", rs(q.amount_rs)]];
  const lead = `Your payment of ${rs(q.amount_rs)} is confirmed and your seat in Sir Fazil's ${what} is booked. Sir Fazil's team will send your pass${e.mode === "online" ? " and joining link" : ""} on WhatsApp to ${q.phone} before it starts.`;
  const html = `<!doctype html><html><head><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1"><meta name="color-scheme" content="light only"><title>Seat confirmed</title></head>
<body style="margin:0;padding:0;background:#F3F1EA">
<table role="presentation" width="100%" cellpadding="0" cellspacing="0" style="background:#F3F1EA"><tr><td align="center" style="padding:28px 12px">
<table role="presentation" width="100%" cellpadding="0" cellspacing="0" style="max-width:560px;background:#FFFFFF;border-radius:18px;overflow:hidden;border:1px solid #DCD8CB">
  <tr><td style="background:#195739;padding:22px 28px;${cell}color:#FFFFFF"><div style="font-size:20px;font-weight:bold">Sir Fazil Maniya</div><div style="font-size:13px;opacity:.88;padding-top:2px">O Level &amp; IGCSE Islamiyat · Karachi</div></td></tr>
  <tr><td style="${cell}padding:28px 28px 10px;color:#141A16;font-size:15px;line-height:1.6">
    <p style="margin:0 0 6px;font-size:13px;color:#195739;font-weight:bold;letter-spacing:.6px;text-transform:uppercase">Seat confirmed · #${q.id}</p>
    <p style="margin:0 0 14px;font-size:22px;font-weight:bold">Assalam o Alaikum ${esc(first)},</p>
    <p style="margin:0 0 18px;color:#3A433D">${esc(lead)}</p>
    <table role="presentation" width="100%" cellpadding="0" cellspacing="0" style="background:#F7F4EA;border:1px solid #D8CDA8;border-radius:14px">
      ${rows.map(([k, v], i) => `<tr><td style="${cell}padding:10px 18px;${i < rows.length - 1 ? "border-bottom:1px dashed #D8CDA8;" : ""}font-size:12px;color:#5A635C;text-transform:uppercase;letter-spacing:.5px;width:70px">${k}</td><td style="${cell}padding:10px 18px 10px 0;${i < rows.length - 1 ? "border-bottom:1px dashed #D8CDA8;" : ""}font-size:14px;color:#141A16;font-weight:bold">${esc(v)}</td></tr>`).join("")}
    </table>
  </td></tr>
  <tr><td style="${cell}padding:14px 28px 24px;font-size:13px;color:#5A635C">Questions? WhatsApp Sir Fazil's team on <a href="https://wa.me/923332488819" style="color:#195739">0333 2488819</a>.</td></tr>
  <tr><td style="${cell}background:#141A16;padding:16px 28px;font-size:12px;color:#BFB2A6">Sir Fazil Maniya · <a href="${SITE}/crash-course" style="color:#D9BE7C;text-decoration:none">mohammadfazilmaniya.com</a></td></tr>
</table></td></tr></table></body></html>`;
  const text = `Assalam o Alaikum ${first},\n\n${lead}\n\n${rows.map(([k, v]) => k + ": " + v).join("\n")}\n\nQuestions? WhatsApp Sir Fazil's team on 0333 2488819.`;
  return { html, text };
}

// ------------------------------------------------------------------ the email queue
export async function queueMail(userId: string | null, queryId: number | null, to: string, kind: "welcome" | "reset" | "order" | "course" | "event") {
  // one waiting email per person and kind: a newer one replaces it (order emails are one per order)
  if (userId && (kind === "welcome" || kind === "reset")) await admin.from("mail_out").delete().eq("user_id", userId).eq("kind", kind).eq("state", "queued");
  await admin.from("mail_out").insert({ user_id: userId, query_id: queryId, to_email: to, kind });
}
const karachiDayStart = () => { const k = new Date(Date.now() + 5 * 3600_000); k.setUTCHours(0, 0, 0, 0); return new Date(k.getTime() - 5 * 3600_000).toISOString(); };
// sends up to `max` waiting emails, never more than the day's cap (Sir's setting, 90 to start). Returns how many went.
export async function flushMail(max = 20): Promise<number> {
  const cfg = await mailCfg();
  if (!cfg.gmail && !cfg.resend) return 0;
  const { data: capRow } = await admin.rpc("fee_mail_cap");
  const cap = Number(capRow ?? 90) || 90;
  const { count } = await admin.from("mail_out").select("id", { count: "exact", head: true }).eq("state", "sent").gte("sent_at", karachiDayStart());
  const room = Math.max(0, Math.min(max, cap - (count ?? 0)));
  if (!room) return 0;
  const { data: rows } = await admin.from("mail_out").select("id, user_id, query_id, to_email, kind, tries").eq("state", "queued").order("at").limit(room);
  let sent = 0;
  for (const m of rows ?? []) {
    if (m.kind === "event") {
      const { data: q } = await admin.from("queries").select("id, kind, name, phone, amount_rs, campus_text, event_id").eq("id", m.query_id).maybeSingle();
      const { data: e } = q?.event_id ? await admin.from("crash_courses").select("title, kind, mode, starts, ends, when_text, time_text, venue").eq("id", q.event_id).maybeSingle() : { data: null };
      if (!q || !e) { await admin.from("mail_out").update({ state: "failed", error: "event gone" }).eq("id", m.id); continue; }
      const r = await sendMailFull(m.to_email, `Seat confirmed · ${e.title} · Sir Fazil Maniya`, eventMail(q, e));
      if (r.ok) { sent++; await admin.from("mail_out").update({ state: "sent", sent_at: new Date().toISOString(), provider_id: r.id ?? null, tries: m.tries + 1 }).eq("id", m.id); }
      else await admin.from("mail_out").update({ state: r.bad || m.tries >= 4 ? "failed" : "queued", tries: m.tries + 1, error: (r.error ?? "").slice(0, 300) }).eq("id", m.id);
      continue;
    }
    if (m.kind === "order" || m.kind === "course") {
      const { data: q } = await admin.from("queries").select("id, kind, name, items, sections, amount_rs, delivery, campus_id").eq("id", m.query_id).maybeSingle();
      if (!q) { await admin.from("mail_out").update({ state: "failed", error: "order gone" }).eq("id", m.id); continue; }
      const { data: c } = q.campus_id ? await admin.from("campuses").select("name").eq("id", q.campus_id).maybeSingle() : { data: null };
      const { data: who } = m.user_id ? await admin.from("profiles").select("login_id").eq("id", m.user_id).maybeSingle() : { data: null };
      const r = await sendMailFull(m.to_email, m.kind === "course" ? "New sections open in your portal · Sir Fazil Maniya" : `Payment confirmed · order #${q.id} · Sir Fazil Maniya`,
        orderMail({ ...q, campus_name: c?.name }, who?.login_id ?? null));
      if (r.ok) { sent++; await admin.from("mail_out").update({ state: "sent", sent_at: new Date().toISOString(), provider_id: r.id ?? null, tries: m.tries + 1 }).eq("id", m.id); }
      else await admin.from("mail_out").update({ state: r.bad || m.tries >= 4 ? "failed" : "queued", tries: m.tries + 1, error: (r.error ?? "").slice(0, 300) }).eq("id", m.id);
      continue;
    }
    const { data: p } = await admin.from("profiles").select("login_id, full_name, role").eq("id", m.user_id).maybeSingle();
    const { data: pw } = await admin.rpc("login_copy_get", { p_user: m.user_id });
    if (!p || !pw) { await admin.from("mail_out").update({ state: "failed", error: "no login copy" }).eq("id", m.id); continue; }
    const reset = m.kind === "reset";
    const who = p.role === "parent" ? "parent" : "student";
    const r = await sendMailFull(m.to_email, reset ? "Your new password · Sir Fazil Maniya" : "Your student portal login · Sir Fazil Maniya",
      welcomeMail(p.full_name, who, p.login_id, String(pw), "", reset));
    if (r.ok) {
      sent++;
      await admin.from("mail_out").update({ state: "sent", sent_at: new Date().toISOString(), provider_id: r.id ?? null, tries: m.tries + 1 }).eq("id", m.id);
      if (m.query_id) await admin.from("queries").update({ mail_state: "sent", mail_note: null }).eq("id", m.query_id);
    } else if (r.bad || m.tries >= 4) {
      await admin.from("mail_out").update({ state: "failed", error: (r.error ?? "").slice(0, 300), tries: m.tries + 1 }).eq("id", m.id);
      if (m.query_id) await emailFailed(m.query_id, r.error ?? "refused");
    } else {
      await admin.from("mail_out").update({ tries: m.tries + 1, error: (r.error ?? "").slice(0, 300) }).eq("id", m.id);
    }
  }
  return sent;
}
// a login email that can't be delivered: back to the TA's list as "Email failed"
export async function emailFailed(queryId: number, why: string) {
  const { data: q } = await admin.from("queries").update({ mail_state: "failed", mail_note: why.slice(0, 200), status: "contacted" }).eq("id", queryId).select("assigned_to, name").maybeSingle();
  if (q?.assigned_to) await admin.rpc("notify_service", { p_to: q.assigned_to, p_kind: "query", p_title: `Email failed: ${q.name}`, p_body: "The login email couldn't be delivered. Fix the address or send the login on WhatsApp.", p_link: "/#queries" });
}
