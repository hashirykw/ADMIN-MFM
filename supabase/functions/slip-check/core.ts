import { cors, json } from "./cors.ts";
import { admin, createStudent, flushMail, emailFailed, sendMailFull, mailCfg, queueMail, LOGIN_DOMAIN, type Actor } from "../_shared/logins.ts";
const BATCH_API = API.replace(/\/messages$/, "/messages/batches");
import { API, HEAD, KEY } from "./env.ts";
import { answer, b64, buildCheck, GATE_OUT, GATE_PROMPT, HAIKU, imgBlock, isEvent, isOrder, karachiToday, logCost, type Q, QCOLS, replay, rules, sniff, SONNET, verdict } from "./read.ts";

const SYSTEM: Actor = { id: null, role: "admin", sir: false, campuses: [], system: true };
function same(a: string, b: string) {
if (!a || !b || a.length !== b.length) return false;
let d = 0; for (let i = 0; i < a.length; i++) d |= a.charCodeAt(i) ^ b.charCodeAt(i); return d === 0;
}
const hex = (b: ArrayBuffer) => Array.from(new Uint8Array(b), (x) => x.toString(16).padStart(2, "0")).join("");
const sha256 = async (s: string) => hex(await crypto.subtle.digest("SHA-256", new TextEncoder().encode(s)));
async function gate(req: Request) {
const r = await rules();
if (!r.on || !KEY) return json(req, { ok: true, verdict: "payment", skipped: true });
const ip = (req.headers.get("x-forwarded-for") ?? "").split(",")[0].trim() || "unknown";
const key = "g:" + (await sha256("mfm-gate:" + ip)).slice(0, 24);
const { count } = await admin.from("rate_limits").select("key", { count: "exact", head: true }).eq("key", key).gt("at", new Date(Date.now() - 3600_000).toISOString());
if ((count ?? 0) >= 40) return json(req, { ok: true, verdict: "payment", skipped: true });
await admin.from("rate_limits").insert({ key });
let f: FormData; try { f = await req.formData(); } catch { return json(req, { ok: false, reason: "bad_form" }, 400); }
const file = f.get("photo");
if (!(file instanceof File) || !file.size || file.size > 4_000_000) return json(req, { ok: false, reason: "photo" }, 400);
const bytes = new Uint8Array(await file.arrayBuffer());
const mime = sniff(bytes);
if (!mime) return json(req, { ok: true, verdict: "not_payment", why: "Send a photo (JPG or PNG) or a PDF of the payment." });
const t0 = Date.now();
const res = await fetch(API, { method: "POST", headers: HEAD, signal: AbortSignal.timeout(12_000),
body: JSON.stringify({ model: HAIKU, max_tokens: 2000, system: GATE_PROMPT, output_config: GATE_OUT,
messages: [{ role: "user", content: [imgBlock(mime, b64(bytes)), { type: "text", text: "Check this photo." }] }] }) }).catch(() => null);
const j = res && res.ok ? await res.json().catch(() => null) : null;
if (!j) return json(req, { ok: true, verdict: "payment", skipped: true });
const out = answer(j) ?? {};
await logCost("fee_gate", HAIKU, j.usage?.input_tokens ?? 0, j.usage?.output_tokens ?? 0, 1, r.rate, `gate ${out.verdict ?? "?"} ${Date.now() - t0}ms`, true);
const verdict = ["payment", "cover", "blank", "not_payment"].includes(String(out.verdict)) ? String(out.verdict) : "payment";
return json(req, { ok: true, verdict, why: String(out.why ?? "").slice(0, 120) });
}
async function sendBatch(r: Awaited<ReturnType<typeof rules>>) {
const { data: rows } = await admin.from("queries").select(QCOLS).eq("ai_state", "waiting").not("slip_path", "is", null).order("created_at").limit(40);
if (!rows?.length) return 0;
const today = karachiToday();
const reqs: unknown[] = [], ids: number[] = [];
for (const q of rows as Q[]) {
if (q.slip_hash) {
const { data: older } = await admin.from("queries").select("id, phone, student_id, ai_state, slip_path").eq("slip_hash", q.slip_hash).lt("created_at", q.created_at).neq("id", q.id).order("created_at").limit(20);
const last = (p: string | null) => String(p ?? "").replace(/\D/g, "").slice(-10);
const other = older?.find((o) => last(o.phone) !== last(q.phone));
if (other) { await decide(q, "dup", { reason: "The same photo was already sent by another student (query " + other.id + ").", same_photo: other.id }, r); continue; }
// the same student pressing send twice: one login only, so wait for the first form, then point to it (or check this one if the first got nowhere)
const made = q.purpose === "renew" ? null : older?.find((o) => o.student_id);
if (made) { await decide(q, "dup", { reason: "This student sent the same form twice. Their login was already made from query " + made.id + ", so this one can be deleted.", same_photo: made.id, same_student: true }, r); continue; }
if (older?.some((o) => o.slip_path && (o.ai_state === "waiting" || o.ai_state === "sent"))) continue;
}
const dl = await admin.storage.from("slips").download(q.slip_path!);
if (dl.error || !dl.data) { await admin.from("queries").update({ ai_state: "failed", ai: { reason: "The slip photo couldn't be opened." }, ai_at: new Date().toISOString() }).eq("id", q.id); continue; }
const params = await buildCheck(q, new Uint8Array(await dl.data.arrayBuffer()), today, r);
if (!params) { await decide(q, "doubtful", { reason: "The slip is in a format the AI can't read (for example HEIC). Check it by eye." }, r); continue; }
reqs.push({ custom_id: "q" + q.id, params });
ids.push(q.id);
}
if (!reqs.length) return 0;
const res = await fetch(BATCH_API, { method: "POST", headers: HEAD, body: JSON.stringify({ requests: reqs }), signal: AbortSignal.timeout(60_000) }).catch(() => null);
const j = res && res.ok ? await res.json().catch(() => null) : null;
if (!j?.id) { console.error("batch", res?.status, res && (await res.text().catch(() => "")).slice(0, 300)); return 0; }
await admin.from("queries").update({ ai_state: "sent", ai_batch: j.id }).in("id", ids);
return ids.length;
}
async function pollBatches(r: Awaited<ReturnType<typeof rules>>) {
const { data: open } = await admin.from("queries").select("ai_batch").eq("ai_state", "sent").not("ai_batch", "is", null).limit(200);
const batches = [...new Set((open ?? []).map((x) => x.ai_batch as string))];
let done = 0;
for (const id of batches) {
const s = await fetch(`${BATCH_API}/${id}`, { headers: HEAD, signal: AbortSignal.timeout(20_000) }).catch(() => null);
const j = s && s.ok ? await s.json().catch(() => null) : null;
if (!j || j.processing_status !== "ended" || !j.results_url) continue;
const rr = await fetch(j.results_url, { headers: HEAD, signal: AbortSignal.timeout(40_000) }).catch(() => null);
const text = rr && rr.ok ? await rr.text() : ""; if (!text) console.error("slip batch results", id, rr?.status, rr && (await rr.text().catch(() => "")).slice(0, 300));
for (const line of text.split("\n")) {
if (!line.trim()) continue;
let it: any; try { it = JSON.parse(line); } catch { continue; }
const qid = Number(String(it.custom_id ?? "").replace(/^q/, ""));
const { data: q } = await admin.from("queries").select(QCOLS).eq("id", qid).eq("ai_state", "sent").eq("ai_batch", id).maybeSingle();
if (!q) continue;
if (it.result?.type !== "succeeded") { const why = JSON.stringify(it.result?.error ?? it.result ?? {}).slice(0, 300); console.error("slip batch item", qid, why); const tries = Number((q as Q).ai?.tries ?? 0) + 1; if (tries >= 3) { await decide(q as Q, "doubtful", { reason: "The automatic check couldn't read this slip (" + why + "). Check it by eye.", tries }, r); } else { await admin.from("queries").update({ ai_state: "waiting", ai_batch: null, ai: { ...((q as Q).ai ?? {}), batch_error: why, tries } }).eq("id", qid); } continue; }
const msg = it.result.message;
await logCost("fee_slip", String(msg.model ?? "").includes("haiku") ? HAIKU : SONNET, msg.usage?.input_tokens ?? 0, msg.usage?.output_tokens ?? 0, 0.5, r.rate, "query " + qid, true);
const out = answer(msg);
if (!out) {
const tries = Number((q as Q).ai?.tries ?? 0) + 1, why = "no finished answer (" + String(msg.stop_reason) + ")";
console.error("slip answer", qid, why);
if (tries >= 3) await decide(q as Q, "doubtful", { reason: "The automatic check couldn't finish reading this slip. Check it by eye.", tries, batch_error: why }, r);
else await admin.from("queries").update({ ai_state: "waiting", ai_batch: null, ai: { ...((q as Q).ai ?? {}), batch_error: why, tries } }).eq("id", qid);
continue;
}
await judge(q as Q, out, r);
done++;
}
await admin.from("queries").update({ ai_state: "waiting", ai_batch: null }).eq("ai_batch", id).eq("ai_state", "sent");
}
return done;
}
async function judge(q: Q, out: Record<string, unknown>, r: Awaited<ReturnType<typeof rules>>) {
if (isOrder(q)) return judgeOrder(q, out, r);
const v = await verdict(q, out, r);
await decide(q, v.state, v.ai, r);
}
async function judgeOrder(q: Q, out: Record<string, unknown>, r: Awaited<ReturnType<typeof rules>>) {
const ai: Record<string, unknown> = { ...out, checked: new Date().toISOString() };
const amount = Number(out.amount_rs ?? 0) || 0, due = q.amount_rs ?? 0;
const paidOn = typeof out.paid_on === "string" && /^\d{4}-\d{2}-\d{2}$/.test(out.paid_on) ? out.paid_on : null;
const age = paidOn ? Math.round((Date.parse(karachiToday()) - Date.parse(paidOn)) / 864e5) : null;
const ref = typeof out.reference === "string" && out.reference.replace(/\W/g, "").length >= 4 ? out.reference.replace(/\s+/g, "").toUpperCase() : null;
ai.ref = ref; ai.paid_on = paidOn;
let refUsed = false;
if (ref) {
const { data: other } = await admin.from("queries").select("id").neq("id", q.id).eq("ai->>ref", ref).lt("created_at", q.created_at).limit(1);
refUsed = !!other?.length;
}
let state = "ok", why = String(out.reason ?? "");
if (!out.is_payment || out.type === "other") { state = "not_slip"; why = why || "Not a payment screenshot or receipt."; }
else if (!out.readable) { state = "doubtful"; why = why || "The slip can't be read clearly."; }
else if (out.status === "failed" || out.status === "pending") { state = "unpaid"; why = `The transfer shows as ${out.status}.`; }
else if (refUsed) { state = "dup"; why = "This transaction number was already used on another order."; }
else if (!amount) { state = "doubtful"; why = why || "No amount could be read."; }
else if (amount < due) { state = "unpaid"; why = `Paid Rs ${amount.toLocaleString("en-PK")}, but Rs ${due.toLocaleString("en-PK")} was due.`; }
else if (out.payee_match === "no") { state = "doubtful"; why = "The money doesn't seem to have gone to Sir Fazil's account."; }
else if (out.edited_signs) { state = "doubtful"; why = why || "The screenshot may have been edited."; }
else if (age !== null && age < -2) { state = "doubtful"; why = "The slip is dated in the future."; }
else if (age !== null && age > r.order_days) { state = "old"; why = `The transfer is ${age} days old; an order slip should be from the last ${r.order_days} days.`; }
else if (age === null) { state = "doubtful"; why = why || "No date could be read."; }
ai.reason = why;
await admin.from("queries").update({ ai_state: state, ai: { ...(q.ai ?? {}), ...ai }, ai_at: new Date().toISOString() }).eq("id", q.id);
if (state !== "ok") return;
try {
if (isEvent(q)) {
await admin.from("queries").update({ order_state: "paid", auto_approved: true, verify_state: "confirmed", verified_at: new Date().toISOString() }).eq("id", q.id);
if (q.email) await queueMail(null, q.id, q.email, "event");
return;
}
if (q.kind === "book") {
await admin.from("queries").update({ order_state: "paid", auto_approved: true, verify_state: "confirmed", verified_at: new Date().toISOString() }).eq("id", q.id);
if (q.email) await queueMail(null, q.id, q.email, "order");
return;
}
let sid = q.student_id, fresh = false;
if (!sid) {
const made = await createStudent(SYSTEM, {
full_name: q.name, phone: q.phone, parent_phone: q.parent_phone, parent_name: q.parent_name, email: q.email, campus_id: null, syllabus: q.syllabus,
exam_session: q.exam_session, query_id: q.id, note: "Bought recorded lectures on the website",
});
if (!made.ok) throw new Error("login: " + made.reason);
sid = made.student.id; fresh = true;
}
const { data: g, error: ge } = await admin.rpc("course_grant", { p_query: q.id, p_student: sid });
if (ge || !g?.ok) throw new Error("grant: " + (ge?.message ?? g?.reason));
await admin.from("queries").update({ auto_approved: true, verify_state: "confirmed", verified_at: new Date().toISOString() }).eq("id", q.id);
if (!fresh && q.email) await queueMail(sid, q.id, q.email, "course");
} catch (e) {
console.error("order", q.id, e);
await admin.from("queries").update({ ai_state: "doubtful", ai: { ...(q.ai ?? {}), ...ai, reason: "The payment looks right, but the portal access couldn't be opened automatically (" + String(e).slice(0, 80) + "). Open it by hand." } }).eq("id", q.id);
}
}
async function decide(q: Q, state: string, ai: Record<string, unknown>, r: Awaited<ReturnType<typeof rules>>) {
const now = new Date().toISOString();
await admin.from("queries").update({ ai_state: state, ai: { ...(q.ai ?? {}), ...ai }, ai_at: now }).eq("id", q.id);
if (state !== "ok") return;
try {
// a TA may have made the login, or closed the form, while the slip was being read: the slip is still right, but there's nothing left to do
if (q.purpose !== "renew") {
const { data: cur } = await admin.from("queries").select("status, student_id").eq("id", q.id).maybeSingle();
if (!cur || cur.student_id || cur.status === "enrolled" || cur.status === "closed") return;
}
if (q.purpose === "renew") {
const { data } = await admin.rpc("approve_renewal", { p_query: q.id });
if (data?.ok) await admin.from("queries").update({ auto_approved: true }).eq("id", q.id);
return;
}
const made = await createStudent(SYSTEM, {
full_name: q.name, phone: q.phone, parent_phone: q.parent_phone, parent_name: q.parent_name, parent_email: q.parent_email, email: q.email, campus_id: q.campus_id, syllabus: q.syllabus,
exam_session: q.exam_session, gr_no: q.gr_no, gr_kind: q.gr_kind, query_id: q.id, paid_on: ai.paid_on, fee_days: r.days,
selfie_retake: ai.selfie === "bad", note: "Approved automatically from the fee slip",
});
if (made.ok) {
await admin.from("queries").update({ auto_approved: true, verify_state: "confirmed", verified_at: now, verify_note: "Approved automatically from the fee slip" }).eq("id", q.id);
} else {
await admin.from("queries").update({ ai_state: "doubtful", ai: { ...(q.ai ?? {}), ...ai, reason: "Couldn't make the login automatically (" + made.reason + "). Check it by hand." } }).eq("id", q.id);
}
} catch (e) {
console.error("approve", q.id, e);
await admin.from("queries").update({ ai_state: "doubtful", ai: { ...(q.ai ?? {}), ...ai, reason: "Couldn't make the login automatically. Check it by hand." } }).eq("id", q.id);
}
}
async function tick() {
const r = await rules();
let sent = 0, done = 0;
if (!r.on) await admin.from("queries").update({ ai_state: "off" }).eq("ai_state", "waiting");
else if (KEY) { done = await pollBatches(r); sent = await sendBatch(r); }
const mailed = await flushMail(30);
return { ok: true, sent, done, mailed };
}
export { gate, replay, same, sha256, tick };
