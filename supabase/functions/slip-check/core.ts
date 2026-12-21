import { cors, json } from "./cors.ts";
import { admin, createStudent, flushMail, emailFailed, sendMailFull, mailCfg, queueMail, LOGIN_DOMAIN, type Actor } from "../_shared/logins.ts";
const API = Deno.env.get("ANTHROPIC_API_URL") ?? "https://api.anthropic.com/v1/messages";
const BATCH_API = API.replace(/\/messages$/, "/messages/batches");
import { KEY, HEAD, webhookSecret } from "./env.ts";

const HAIKU = "claude-haiku-5-5", SONNET = "claude-sonnet-5-5";
const PRICE: Record<string, [number, number]> = { [HAIKU]: [0.10, 0.50], [SONNET]: [2, 10] };
const SYSTEM: Actor = { id: null, role: "admin", sir: false, campuses: [], system: true };
function same(a: string, b: string) {
if (!a || !b || a.length !== b.length) return false;
let d = 0; for (let i = 0; i < a.length; i++) d |= a.charCodeAt(i) ^ b.charCodeAt(i); return d === 0;
}
const hex = (b: ArrayBuffer) => Array.from(new Uint8Array(b), (x) => x.toString(16).padStart(2, "0")).join("");
const sha256 = async (s: string) => hex(await crypto.subtle.digest("SHA-256", new TextEncoder().encode(s)));
function b64(bytes: Uint8Array) {
let s = ""; const CH = 0x8000;
for (let i = 0; i < bytes.length; i += CH) s += String.fromCharCode(...bytes.subarray(i, i + CH));
return btoa(s);
}
function sniff(b: Uint8Array): string | null {
const s = (i: number, n: number) => String.fromCharCode(...b.slice(i, i + n));
if (b[0] === 0xff && b[1] === 0xd8 && b[2] === 0xff) return "image/jpeg";
if (b[0] === 0x89 && s(1, 3) === "PNG") return "image/png";
if (s(0, 4) === "RIFF" && s(8, 4) === "WEBP") return "image/webp";
if (s(0, 5) === "%PDF-") return "application/pdf";
return null;
}
const karachiToday = () => new Date(Date.now() + 5 * 3600_000).toISOString().slice(0, 10);
async function rules() {
const { data } = await admin.rpc("fee_rules");
return (data ?? { on: true, grace: 10, days: 30, min_rs: 0, rate: 300, model: "careful", order_days: 10, pay_title: "", pay_iban: "", pay_bank: "" }) as
{ on: boolean; grace: number; days: number; min_rs: number; rate: number; model: string; order_days: number; pay_title: string; pay_iban: string; pay_bank: string };
}
async function logCost(kind: "fee_gate" | "fee_slip", model: string, inTok: number, outTok: number, factor: number, rate: number, note: string, ok: boolean) {
const [pi, po] = PRICE[model] ?? [2, 10];
const cost = Math.round(((inTok * pi + outTok * po) / 1e6) * rate * factor * 1000) / 1000;
await admin.from("ai_usage").insert({ model, task: kind, kind, input_tokens: inTok, output_tokens: outTok, cost_rs: cost, ok, note: note.slice(0, 200) });
}
function readJson(text: string): Record<string, unknown> | null {
const m = text.match(/\{[\s\S]*\}/); if (!m) return null;
try { return JSON.parse(m[0]); } catch { return null; }
}
const imgBlock = (mime: string, data: string) => mime === "application/pdf"
? { type: "document", source: { type: "base64", media_type: mime, data } }
: { type: "image", source: { type: "base64", media_type: mime, data } };
const GATE_PROMPT = `You check one photo that a student in Karachi uploads as proof of paying their monthly tuition fee.
Accept only proof of a payment: a bank, Raast, 1Bill, JazzCash or Easypaisa screenshot or receipt; a printed or handwritten fee receipt;
or the INSIDE page of an academy fee card that shows monthly fee entries. Refuse the FRONT COVER of a fee card (it shows only the
academy logo, "Fee Card" and the student's name, class, GR or subjects, with no payment entries), blank, black or very blurry photos,
and anything that isn't a payment (a selfie, a book, a screen with no payment, an ID card).
Reply with JSON only: {"verdict":"payment"|"cover"|"blank"|"not_payment","why":"under 12 words, plain English, for the student"}`;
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
body: JSON.stringify({ model: HAIKU, max_tokens: 120, system: GATE_PROMPT,
messages: [{ role: "user", content: [imgBlock(mime, b64(bytes)), { type: "text", text: "Check this photo." }] }] }) }).catch(() => null);
const j = res && res.ok ? await res.json().catch(() => null) : null;
if (!j) return json(req, { ok: true, verdict: "payment", skipped: true });
const out = readJson(String(j.content?.[0]?.text ?? "")) ?? {};
await logCost("fee_gate", HAIKU, j.usage?.input_tokens ?? 0, j.usage?.output_tokens ?? 0, 1, r.rate, `gate ${out.verdict ?? "?"} ${Date.now() - t0}ms`, true);
const verdict = ["payment", "cover", "blank", "not_payment"].includes(String(out.verdict)) ? String(out.verdict) : "payment";
return json(req, { ok: true, verdict, why: String(out.why ?? "").slice(0, 120) });
}
const CHECK_PROMPT = (today: string, campus: string, aliases: string[], renew: boolean, min: number) => `You check a student's monthly tuition fee proof for Sir Fazil Maniya's O Level Islamiyat classes in Karachi.
Today is ${today}. The student says they study at: "${campus}"${aliases.length ? ` (also known as: ${aliases.join("; ")})` : ""}. This is ${renew ? "a renewal of an existing student's month" : "a new portal registration of an existing student"}.
Campus students pay their academy or school (a fee card stamped or signed by the campus, a campus receipt, or a bank / Raast / 1Bill / JazzCash / Easypaisa payment to the campus or school).
Students studying online directly with Sir pay Sir by bank transfer. Who received the money is NOT checked. Handwritten fee card pages are acceptable.
The first image is the payment proof. A second image, if any, is the student's live selfie.
Read the payment proof carefully and reply with JSON only:
{"is_payment": true|false,
 "type": "bank_app"|"printed_receipt"|"fee_card_page"|"handwritten_receipt"|"fee_card_cover"|"other",
 "readable": true|false,
 "amount_rs": number|null (the amount paid for this month, in rupees),
 "paid_on": "YYYY-MM-DD"|null (the payment date; for a fee card page, the date written beside the latest paid month if any),
 "month": "Month YYYY"|null (the month the payment is for, if shown),
 "reference": string|null (transaction ID, receipt or voucher number, STAN; null if none),
 "issuer": string|null (the academy, school or bank name shown on it),
 "unpaid_balance": true|false (true if it shows a balance still due, "not paid", "unpaid" or an empty entry for the latest month),
 "edited_signs": true|false (true only for clear signs of editing: pasted-over numbers, mismatched fonts),
 "campus_match": "yes"|"no"|"unclear" (does the academy or school on the proof match the campus the student picked? A bank screenshot with a campus payee counts; if nothing names an academy, "unclear"),
 "selfie": "ok"|"bad"|"none" (ok = one real person's face, clear, taken live; bad = no face, several faces, a photo of a photo or a screen, or far too dark),
 "reason": "one short sentence for the TA, plain English"}
Minimum believable monthly fee: Rs ${min}.`;
const ORDER_PROMPT = (today: string, amount: number, title: string, iban: string, bank: string) => `You check a bank transfer screenshot or receipt for an order from Sir Fazil Maniya's O Level Islamiyat website (Karachi).
Today is ${today}. The student had to pay exactly Rs ${amount} to this account: title "${title}", IBAN ${iban} (${bank}).
Transfers from any bank app, Raast, 1Link/IBFT, JazzCash or Easypaisa are fine. The image is the payment proof.
Reply with JSON only:
{"is_payment": true|false,
 "type": "bank_app"|"printed_receipt"|"other",
 "readable": true|false,
 "amount_rs": number|null (the amount transferred, in rupees),
 "paid_on": "YYYY-MM-DD"|null,
 "reference": string|null (transaction ID, STAN, reference or receipt number),
 "issuer": string|null (the sending bank or wallet),
 "payee_match": "yes"|"no"|"unclear" (yes = the receiver's name is ${title} or the IBAN or account number matches, even partly masked; no = clearly someone else),
 "status": "successful"|"pending"|"failed"|"unclear",
 "edited_signs": true|false (true only for clear signs of editing: pasted-over numbers, mismatched fonts, misaligned text, a screenshot of a screenshot with changed figures),
 "reason": "one short sentence for the team, plain English"}`;
type Q = { id: number; kind: string; purpose: string | null; name: string; phone: string; email: string | null; parent_phone: string | null; parent_email: string | null; syllabus: string | null;
exam_session: string | null; campus_id: string | null; gr_no: string | null; gr_kind: string | null; slip_path: string | null; slip_hash: string | null;
student_id: string | null; ai: Record<string, unknown> | null; dup: unknown; renew_month: string | null; created_at: string; has_selfie: boolean; ai_batch: string | null;
amount_rs: number | null; pay_method: string | null; sections: string[] | null; items: unknown; delivery: string | null; parent_name: string | null };
const QCOLS = "id, kind, purpose, name, phone, email, parent_phone, parent_email, syllabus, exam_session, campus_id, gr_no, gr_kind, slip_path, slip_hash, student_id, ai, dup, renew_month, created_at, has_selfie, ai_batch, amount_rs, pay_method, sections, items, delivery, parent_name";
const isEvent = (q: Q) => q.kind === "crash" || q.kind === "workshop";
const isOrder = (q: Q) => q.kind === "course" || q.kind === "book" || (isEvent(q) && (q.amount_rs ?? 0) > 0);
const modelOf = (r: { model: string }) => r.model === "standard" ? HAIKU : SONNET;
async function sendBatch(r: Awaited<ReturnType<typeof rules>>) {
const { data: rows } = await admin.from("queries").select(QCOLS).eq("ai_state", "waiting").not("slip_path", "is", null).order("created_at").limit(40);
if (!rows?.length) return 0;
const today = karachiToday();
const reqs: unknown[] = [], ids: number[] = [];
for (const q of rows as Q[]) {
if (q.slip_hash) {
const { data: older } = await admin.from("queries").select("id").eq("slip_hash", q.slip_hash).lt("created_at", q.created_at).neq("id", q.id).limit(1);
if (older?.length) { await decide(q, "dup", { reason: "The same photo was already sent by another student (query " + older[0].id + ").", same_photo: older[0].id }, r); continue; }
}
const dl = await admin.storage.from("slips").download(q.slip_path!);
if (dl.error || !dl.data) { await admin.from("queries").update({ ai_state: "failed", ai: { reason: "The slip photo couldn't be opened." }, ai_at: new Date().toISOString() }).eq("id", q.id); continue; }
const bytes = new Uint8Array(await dl.data.arrayBuffer());
const mime = sniff(bytes);
if (!mime) { await decide(q, "doubtful", { reason: "The slip is in a format the AI can't read (for example HEIC). Check it by eye." }, r); continue; }
const content: unknown[] = [imgBlock(mime, b64(bytes))];
if (isOrder(q)) {
content.push({ type: "text", text: ORDER_PROMPT(today, q.amount_rs ?? 0, r.pay_title, r.pay_iban, r.pay_bank) });
reqs.push({ custom_id: "q" + q.id, params: { model: modelOf(r), max_tokens: 500, messages: [{ role: "user", content }] } });
ids.push(q.id);
continue;
}
const { data: self } = q.has_selfie ? await admin.rpc("query_selfie_b64", { p_id: q.id }) : { data: null };
if (self) content.push({ type: "image", source: { type: "base64", media_type: "image/jpeg", data: String(self) } });
const { data: c } = q.campus_id ? await admin.from("campuses").select("name, aliases").eq("id", q.campus_id).maybeSingle() : { data: null };
content.push({ type: "text", text: CHECK_PROMPT(today, c?.name ?? "not given", c?.aliases ?? [], q.purpose === "renew", r.min_rs) });
reqs.push({ custom_id: "q" + q.id, params: { model: modelOf(r), max_tokens: 600, messages: [{ role: "user", content }] } });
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
const out = readJson(String(msg.content?.find((c: any) => c.type === "text")?.text ?? "")) ?? {};
await judge(q as Q, out, r);
done++;
}
await admin.from("queries").update({ ai_state: "waiting", ai_batch: null }).eq("ai_batch", id).eq("ai_state", "sent");
}
return done;
}
async function judge(q: Q, out: Record<string, unknown>, r: Awaited<ReturnType<typeof rules>>) {
if (isOrder(q)) return judgeOrder(q, out, r);
const ai: Record<string, unknown> = { ...out, checked: new Date().toISOString() };
const type = String(out.type ?? "other");
const amount = Number(out.amount_rs ?? 0) || 0;
const today = Date.parse(karachiToday());
let paidOn = typeof out.paid_on === "string" && /^\d{4}-\d{2}-\d{2}$/.test(out.paid_on) ? out.paid_on : null;
if (!paidOn && typeof out.month === "string") {
const t = Date.parse("1 " + out.month); if (!isNaN(t)) paidOn = new Date(t + 5 * 3600_000).toISOString().slice(0, 10);
}
ai.paid_on = paidOn;
const age = paidOn ? Math.round((today - Date.parse(paidOn)) / 864e5) : null;
const ref = typeof out.reference === "string" && out.reference.replace(/\W/g, "").length >= 4 ? out.reference.replace(/\s+/g, "").toUpperCase() : null;
ai.ref = ref;
let refUsed = false;
if (ref) {
const { data: other } = await admin.from("queries").select("id").neq("id", q.id).eq("ai->>ref", ref).lt("created_at", q.created_at).limit(1);
refUsed = !!other?.length;
}
ai.selfie = out.selfie === "bad" ? "bad" : out.selfie === "ok" ? "ok" : "none";
let state = "ok", why = String(out.reason ?? "");
if (!out.is_payment || type === "fee_card_cover" || type === "other") { state = "not_slip"; why = why || "Not a payment: send this month's payment page or receipt."; }
else if (!out.readable) { state = "doubtful"; why = why || "The slip can't be read clearly."; }
else if (out.unpaid_balance) { state = "unpaid"; why = why || "The slip shows a fee still unpaid."; }
else if (refUsed) { state = "dup"; why = "This transaction or receipt number was already used by another student."; }
else if (amount && amount < r.min_rs) { state = "doubtful"; why = `The amount (Rs ${amount}) is below Rs ${r.min_rs}.`; }
else if (!amount) { state = "doubtful"; why = why || "No amount could be read."; }
else if (age === null) { state = "doubtful"; why = why || "No date or month could be read."; }
else if (age < -2) { state = "doubtful"; why = "The slip is dated in the future."; }
else if (age > r.days + r.grace) { state = "old"; why = `The slip is ${age} days old, past ${r.days} days plus the ${r.grace}-day grace.`; }
else if (out.campus_match === "no") { state = "campus"; why = why || "The slip is from a different campus than the one picked."; }
else if (out.edited_signs) { state = "doubtful"; why = why || "The slip may have been edited."; }
else if (q.purpose !== "renew" && Array.isArray(q.dup) && q.dup.length) { state = "dup"; why = "Same number or GR as a student who already has a login. Check it isn't a second registration."; }
ai.reason = why;
await decide(q, state, ai, r);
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
export { gate, same, sha256, tick };
