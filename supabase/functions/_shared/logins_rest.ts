// the shared login and email code, after the settings in logins_base.ts
import { mailCfg, admin, password, clean, phoneOf, last10, emailOf, makeAuthUser, sendMailFull, esc } from "./logins_base.ts";
export const SITE = "https://mohammadfazilmaniya.com";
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
export type Actor = { id: string | null; role: string; sir: boolean; campuses: string[]; system?: boolean };
// queued: on its way · low: today's emails are running out, use WhatsApp · false: no email address
export type Mailed = "queued" | "low" | false;
export async function mailLevel(): Promise<number> { const { data } = await admin.rpc("mail_level"); return Number(data?.level ?? 1) || 1; }
export type Made = { ok: true; student: { id: string; login_id: string; password: string; name: string; phone: string; email: string | null };
parent: { id: string; login_id: string; password: string | null; existing: boolean; name?: string; children?: string[]; phone: string | null; email: string | null } | null;
mailed: { student: Mailed; parent: Mailed } } | { ok: false; reason: string; status: number };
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
let parent: any = null;
if (pPhone) {
const { data: ex } = await admin.from("profiles").select("id, login_id, full_name, email").eq("role", "parent").eq("phone", pPhone).maybeSingle();
if (ex) {
await admin.from("parent_links").insert({ parent_id: ex.id, student_id: uid });
const { data: kin } = await admin.from("parent_links").select("student_id").eq("parent_id", ex.id);
const kidIds = (kin ?? []).map((k: { student_id: string }) => k.student_id);
const { data: kp } = kidIds.length ? await admin.from("profiles").select("id, full_name, created_at").in("id", kidIds).order("created_at") : { data: [] };
// an existing login is only ever emailed to the address already on it, never to one typed on a new form
parent = { id: ex.id, email: ex.email ?? null, login_id: ex.login_id, password: null, existing: true, name: ex.full_name, children: (kp ?? []).map((k: { full_name: string }) => k.full_name) };
} else {
const ppw = password();
const pid = await makeAuthUser(ids.parent, ppw, "parent");
await admin.from("profiles").insert({ id: pid, role: "parent", login_id: ids.parent, full_name: clean(body.parent_name, 80) ?? `Parent of ${name}`, phone: pPhone, email: pEmail, created_by: a.id });
await admin.from("parent_links").insert({ parent_id: pid, student_id: uid });
await admin.rpc("login_copy_set", { p_user: pid, p_pw: ppw });
parent = { id: pid, email: pEmail, login_id: ids.parent, password: ppw, existing: false };
}
}
const level = await mailLevel(), qid = body.query_id ? Number(body.query_id) : null;
const mailed: { student: Mailed; parent: Mailed } = {
student: !email ? false : a.system || level < 3 ? "queued" : "low",
parent: !parent?.email ? false : level < 2 ? "queued" : "low",
};
if (body.query_id) {
await admin.from("queries").update({ status: "enrolled", student_id: uid, handled_by: a.id, handled_at: new Date().toISOString(),
enrolled_at: new Date().toISOString(), mail_state: mailed.student === "queued" ? "queued" : "none",
parent_mail: !parent ? null : mailed.parent === "queued" ? "queued" : "whatsapp" }).eq("id", Number(body.query_id));
}
// only queued here, so the login shows at once: the panel then asks for it to be sent, and the 15-minute job catches the rest
if (email && mailed.student === "queued") await queueMail(uid, qid, email, "welcome");
if (parent?.email && mailed.parent === "queued") await admin.from("mail_out").insert({ user_id: parent.id, query_id: qid, to_email: parent.email, kind: "welcome" });
await logAs(a, a.system ? "student.created_by_ai" : "student.created", "student", uid, { login_id: ids.student, name, campus, parent: parent?.login_id ?? null, query: body.query_id ?? null });
return { ok: true, student: { id: uid, login_id: ids.student, password: pw, name, phone, email }, parent: parent && { ...parent, phone: pPhone }, mailed };
}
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
export async function queueMail(userId: string | null, queryId: number | null, to: string, kind: "welcome" | "reset" | "order" | "course" | "event") {
if (userId && (kind === "welcome" || kind === "reset")) await admin.from("mail_out").delete().eq("user_id", userId).eq("kind", kind).eq("state", "queued");
await admin.from("mail_out").insert({ user_id: userId, query_id: queryId, to_email: to, kind });
}
const karachiDayStart = () => { const k = new Date(Date.now() + 5 * 3600_000); k.setUTCHours(0, 0, 0, 0); return new Date(k.getTime() - 5 * 3600_000).toISOString(); };
export async function flushMail(max = 20, users: string[] | null = null): Promise<number> {
const cfg = await mailCfg();
if (!cfg.gmail && !cfg.resend) return 0;
const { data: capRow } = await admin.rpc("fee_mail_cap");
const cap = Number(capRow ?? 90) || 90;
const { count } = await admin.from("mail_out").select("id", { count: "exact", head: true }).eq("state", "sent").gte("sent_at", karachiDayStart());
const room = Math.max(0, Math.min(max, cap - (count ?? 0)));
if (!room) return 0;
let pick = admin.from("mail_out").select("id, user_id, query_id, to_email, kind, tries").eq("state", "queued");
if (users) pick = pick.in("user_id", users);
const { data: rows } = await pick.order("at").limit(room);
let sent = 0;
for (const m of rows ?? []) {
if ((await admin.rpc("mail_claim", { p_id: m.id })).data !== true) continue;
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
let kids = "";
if (who === "parent") {
const { data: l } = await admin.from("parent_links").select("student_id").eq("parent_id", m.user_id);
const { data: k } = l?.length ? await admin.from("profiles").select("full_name").in("id", l.map((x: { student_id: string }) => x.student_id)).order("created_at") : { data: [] };
if (k?.length) kids = ` On this login: ${k.map((x: { full_name: string }) => `<b>${esc(x.full_name)}</b>`).join(", ")}.`;
}
const r = await sendMailFull(m.to_email, reset ? "Your new password · Sir Fazil Maniya" : who === "parent" ? "Your parent login · Sir Fazil Maniya" : "Your student portal login · Sir Fazil Maniya",
welcomeMail(p.full_name, who, p.login_id, String(pw), kids, reset));
if (r.ok) {
sent++;
await admin.from("mail_out").update({ state: "sent", sent_at: new Date().toISOString(), provider_id: r.id ?? null, tries: m.tries + 1 }).eq("id", m.id);
if (m.query_id) await admin.from("queries").update(who === "parent" ? { parent_mail: "sent" } : { mail_state: "sent", mail_note: null }).eq("id", m.query_id);
} else if (r.bad || m.tries >= 4) {
await admin.from("mail_out").update({ state: "failed", error: (r.error ?? "").slice(0, 300), tries: m.tries + 1 }).eq("id", m.id);
if (m.query_id && who === "parent") await admin.from("queries").update({ parent_mail: "whatsapp" }).eq("id", m.query_id);
else if (m.query_id) await emailFailed(m.query_id, r.error ?? "refused");
} else {
await admin.from("mail_out").update({ tries: m.tries + 1, claimed_at: null, error: (r.error ?? "").slice(0, 300) }).eq("id", m.id);
}
}
return sent;
}
export async function emailFailed(queryId: number, why: string) {
const { data: q } = await admin.from("queries").update({ mail_state: "failed", mail_note: why.slice(0, 200), status: "contacted" }).eq("id", queryId).select("assigned_to, name").maybeSingle();
if (q?.assigned_to) await admin.rpc("notify_service", { p_to: q.assigned_to, p_kind: "query", p_title: `Email failed: ${q.name}`, p_body: "The login email couldn't be delivered. Fix the address or send the login on WhatsApp.", p_link: "/#queries" });
}


