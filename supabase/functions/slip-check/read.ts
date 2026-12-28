// reading a slip: what the model is asked, and the verdict its answer gets. Nothing here approves, saves or emails (core.ts does that).
import { admin } from "../_shared/logins.ts";
import { API, HEAD } from "./env.ts";
export const HAIKU = "claude-haiku-5-5", SONNET = "claude-sonnet-5-5";
export const PRICE: Record<string, [number, number]> = { [HAIKU]: [0.10, 0.50], [SONNET]: [2, 10] };
export function b64(bytes: Uint8Array) {
let s = ""; const CH = 0x8000;
for (let i = 0; i < bytes.length; i += CH) s += String.fromCharCode(...bytes.subarray(i, i + CH));
return btoa(s);
}
export function sniff(b: Uint8Array): string | null {
const s = (i: number, n: number) => String.fromCharCode(...b.slice(i, i + n));
if (b[0] === 0xff && b[1] === 0xd8 && b[2] === 0xff) return "image/jpeg";
if (b[0] === 0x89 && s(1, 3) === "PNG") return "image/png";
if (s(0, 4) === "RIFF" && s(8, 4) === "WEBP") return "image/webp";
if (s(0, 5) === "%PDF-") return "application/pdf";
return null;
}
export const karachiToday = () => new Date(Date.now() + 5 * 3600_000).toISOString().slice(0, 10);
export async function rules() {
const { data } = await admin.rpc("fee_rules");
return (data ?? { on: true, grace: 10, days: 30, min_rs: 0, rate: 300, model: "careful", order_days: 10, pay_title: "", pay_iban: "", pay_bank: "" }) as
{ on: boolean; grace: number; days: number; min_rs: number; rate: number; model: string; order_days: number; pay_title: string; pay_iban: string; pay_bank: string };
}
export async function logCost(kind: "fee_gate" | "fee_slip", model: string, inTok: number, outTok: number, factor: number, rate: number, note: string, ok: boolean) {
const [pi, po] = PRICE[model] ?? [2, 10];
const cost = Math.round(((inTok * pi + outTok * po) / 1e6) * rate * factor * 1000) / 1000;
await admin.from("ai_usage").insert({ model, task: kind, kind, input_tokens: inTok, output_tokens: outTok, cost_rs: cost, ok, note: note.slice(0, 200) });
}
export function readJson(text: string): Record<string, unknown> | null {
const m = text.match(/\{[\s\S]*\}/); if (!m) return null;
try { return JSON.parse(m[0]); } catch { return null; }
}
export const imgBlock = (mime: string, data: string) => mime === "application/pdf"
? { type: "document", source: { type: "base64", media_type: mime, data } }
: { type: "image", source: { type: "base64", media_type: mime, data } };
// The model thinks before it answers and that counts towards max_tokens, so the answer is the text block (not content[0])
// and the limit needs plenty of room: at 600, handwritten cards were cut off and wrongly read as "not a payment" (28 Dec 2026).
export const MAX_OUT = 6000;
export const S = (...v: string[]) => ({ type: "string", enum: v });
export const orNull = (type: string) => ({ anyOf: [{ type }, { type: "null" }] });
export const B = { type: "boolean" }, T = { type: "string" };
export const shape = (properties: Record<string, unknown>) => ({ format: { type: "json_schema", schema: { type: "object", properties, required: Object.keys(properties), additionalProperties: false } } });
export const GATE_OUT = shape({ verdict: S("payment", "cover", "blank", "not_payment"), why: T });
export const FEE_OUT = shape({
is_payment: B, type: S("bank_app", "printed_receipt", "fee_card_page", "handwritten_receipt", "school_portal", "unpaid_voucher", "fee_card_cover", "other"),
readable: B, entry_marks: { type: "array", items: S("signature", "stamp", "paid_word", "amount", "date") },
amount_rs: orNull("number"), paid_on: orNull("string"), month: orNull("string"), reference: orNull("string"), issuer: orNull("string"),
unpaid_balance: B, edited_signs: B, campus_match: S("yes", "no", "unclear"), selfie: S("ok", "bad", "none"), reason: T });
export const ORDER_OUT = shape({
is_payment: B, type: S("bank_app", "printed_receipt", "other"), readable: B, amount_rs: orNull("number"), paid_on: orNull("string"),
reference: orNull("string"), issuer: orNull("string"), payee_match: S("yes", "no", "unclear"), status: S("successful", "pending", "failed", "unclear"), edited_signs: B, reason: T });
/* the finished answer, or null when it was cut off, refused or empty (never judge a slip on that) */
// deno-lint-ignore no-explicit-any
export function answer(msg: any): Record<string, unknown> | null {
if (!msg || msg.stop_reason === "max_tokens" || msg.stop_reason === "refusal") return null;
// deno-lint-ignore no-explicit-any
const o = readJson((msg.content ?? []).filter((c: any) => c.type === "text").map((c: any) => String(c.text ?? "")).join(""));
return o && Object.keys(o).length ? o : null;
}
export const GATE_PROMPT = `You check one photo that a student in Karachi uploads as proof of paying their monthly tuition fee.
Accept only proof of a payment: a bank, Raast, 1Bill, JazzCash or Easypaisa screenshot or receipt; a printed or handwritten fee receipt;
a school portal showing the fee as paid; or an academy fee card (a small card or booklet) that shows fee entries, even one line with a month,
an amount, a date, a signature or a stamp. Handwriting, a tilted or slightly blurry photo, fingers in the picture and a missing academy name are all fine.
If you aren't sure, answer "payment": the team checks it again. Refuse only the FRONT COVER of a fee card (it shows only the
academy logo, "Fee Card" and the student's name, class, GR or subjects, with no payment entries), completely blank, black or very blurry photos,
and anything that isn't a payment (a selfie, a book, a screen with no payment, an ID card).
"why" is under 12 words, plain English, for the student.`;
export const CHECK_PROMPT = (today: string, campus: string, aliases: string[], renew: boolean, min: number) => `You check a student's monthly tuition fee proof for Sir Fazil Maniya's O Level Islamiyat classes in Karachi.
Today is ${today}. The student says they study at: "${campus}"${aliases.length ? ` (also known as: ${aliases.join("; ")})` : ""}. This is ${renew ? "a renewal of an existing student's month" : "a new portal registration of an existing student"}.
Campus students pay their academy or school (a fee card stamped or signed by the campus, a campus receipt, or a bank / Raast / 1Bill / JazzCash / Easypaisa payment to the campus or school).
Students studying online directly with Sir pay Sir by bank transfer. Who received the money is NOT checked.

FEE CARDS ARE NORMAL PROOF. Many campuses give no paper receipt: the student has a fee card (a small card, booklet or slip) and each month the office writes one line
on it and signs it. Treat it as paid when the line for the month has the office's signature or initials, a stamp, or "paid"/"received", together with a month or a date.
How to read a card:
- Look only at the LATEST filled line. Empty lines below it are future months, not unpaid fees. Older gaps don't matter.
- A signature is often just a scribble, a tick or initials; a stamp may be faint or cut off. Both count.
- Columns such as Balance, Adm, Package, GR No or Remarks are often blank. A blank Balance means nothing is owed. unpaid_balance is true only if an amount still owed is written for that month.
- Dates are day/month/year ("5/12" or "3-12-26" = 5 or 3 December 2026). A line may show only a month name ("Dec"), only a date, or a signature beside a printed month. Any of these is enough.
- If the amount can't be read or isn't written, use null for amount_rs; the card can still be proof.
- The card may be sideways, creased, partly covered by a finger or a little blurry. readable is true if you can tell which month was paid.
- Most cards don't print the campus. That is "unclear", never "no". TP Core (The Professionals) cards list Gulshan, Johar and North together: that is "yes" for any TP Core campus.
- Only the front cover, with no payment line at all, is "fee_card_cover".

UNPAID VOUCHERS ARE NOT PROOF. A printed school or bank challan / fee voucher that only shows an amount due, with no bank stamp, paid mark, signature of receipt or payment confirmation, is "unpaid_voucher"
with is_payment false and unpaid_balance true. The same voucher WITH a bank's or school's paid stamp, or a printed receipt or transfer beside it, is a payment ("printed_receipt").
A school website or app that shows the invoice as Paid is "school_portal" and is a payment.
Never invent a signature, date or month you can't see.

The first image is the payment proof. A second image, if any, is the student's live selfie.
Read the payment proof carefully and answer:
type: what the proof is.
entry_marks: what you can actually see on the paid line or receipt (signature, stamp, paid_word, amount, date).
amount_rs: the amount paid for this month in rupees, or null.
paid_on: the payment date as YYYY-MM-DD, or null if no date is written (don't guess one).
month: the month the payment is for as "Month YYYY" (English month name; use the year that makes it most recent if none is written), or null.
reference: transaction ID, receipt or voucher number or STAN, or null. A student's GR or roll number is not a reference.
issuer: the academy, school or bank name shown, or null.
edited_signs: true only for clear signs of editing (pasted-over numbers, mismatched fonts). Crossed-out or untidy handwriting is not editing.
campus_match: does the academy or school on the proof match the campus the student picked, by its name or any other name given above? A bank payment to the campus counts. If nothing names an academy, "unclear".
selfie: ok = one real person's face, clear, taken live; bad = no face, several faces, a photo of a photo or a screen, or far too dark; none = no second image.
reason: one short sentence for the TA, plain English, about the payment.
Minimum believable monthly fee: Rs ${min}.`;
export const ORDER_PROMPT = (today: string, amount: number, title: string, iban: string, bank: string) => `You check a bank transfer screenshot or receipt for an order from Sir Fazil Maniya's O Level Islamiyat website (Karachi).
Today is ${today}. The student had to pay exactly Rs ${amount} to this account: title "${title}", IBAN ${iban} (${bank}).
Transfers from any bank app, Raast, 1Link/IBFT, JazzCash or Easypaisa are fine. The image is the payment proof.
Answer these fields:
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
export type Q = { id: number; kind: string; purpose: string | null; name: string; phone: string; email: string | null; parent_phone: string | null; parent_email: string | null; syllabus: string | null;
exam_session: string | null; campus_id: string | null; gr_no: string | null; gr_kind: string | null; slip_path: string | null; slip_hash: string | null;
student_id: string | null; ai: Record<string, unknown> | null; dup: unknown; renew_month: string | null; created_at: string; has_selfie: boolean; ai_batch: string | null;
amount_rs: number | null; pay_method: string | null; sections: string[] | null; items: unknown; delivery: string | null; parent_name: string | null };
export const QCOLS = "id, kind, purpose, name, phone, email, parent_phone, parent_email, syllabus, exam_session, campus_id, gr_no, gr_kind, slip_path, slip_hash, student_id, ai, dup, renew_month, created_at, has_selfie, ai_batch, amount_rs, pay_method, sections, items, delivery, parent_name";
export const isEvent = (q: Q) => q.kind === "crash" || q.kind === "workshop";
export const isOrder = (q: Q) => q.kind === "course" || q.kind === "book" || (isEvent(q) && (q.amount_rs ?? 0) > 0);
export const modelOf = (r: { model: string }) => r.model === "standard" ? HAIKU : SONNET;
export async function buildCheck(q: Q, bytes: Uint8Array, today: string, r: Awaited<ReturnType<typeof rules>>) {
const mime = sniff(bytes);
if (!mime) return null;
const model = modelOf(r), content: unknown[] = [imgBlock(mime, b64(bytes))];
const effort = model === SONNET ? { effort: "medium" } : {};
if (isOrder(q)) {
content.push({ type: "text", text: ORDER_PROMPT(today, q.amount_rs ?? 0, r.pay_title, r.pay_iban, r.pay_bank) });
return { model, max_tokens: MAX_OUT, output_config: { ...effort, ...ORDER_OUT }, messages: [{ role: "user", content }] };
}
const { data: self } = q.has_selfie ? await admin.rpc("query_selfie_b64", { p_id: q.id }) : { data: null };
if (self) content.push({ type: "image", source: { type: "base64", media_type: "image/jpeg", data: String(self) } });
const { data: c } = q.campus_id ? await admin.from("campuses").select("name, aliases").eq("id", q.campus_id).maybeSingle() : { data: null };
content.push({ type: "text", text: CHECK_PROMPT(today, c?.name ?? "not given", c?.aliases ?? [], q.purpose === "renew", r.min_rs) });
return { model, max_tokens: MAX_OUT, output_config: { ...effort, ...FEE_OUT }, messages: [{ role: "user", content }] };
}
// signed or stamped by the office: a month or date is enough, even when the amount can't be read
export const CARD = ["fee_card_page", "handwritten_receipt", "printed_receipt"];
export async function verdict(q: Q, out: Record<string, unknown>, r: Awaited<ReturnType<typeof rules>>) {
const ai: Record<string, unknown> = { ...out, checked: new Date().toISOString() };
const type = String(out.type ?? "other");
const amount = Number(out.amount_rs ?? 0) || 0;
const today = Date.parse(karachiToday());
const marks = Array.isArray(out.entry_marks) ? out.entry_marks.map(String) : [];
const card = CARD.includes(type), signed = card && marks.some((m) => m === "signature" || m === "stamp" || m === "paid_word");
const daysOld = (d: string) => Math.round((today - Date.parse(d)) / 864e5);
const inTime = (d: string) => daysOld(d) >= -2 && daysOld(d) <= r.days + r.grace;
let paidOn = typeof out.paid_on === "string" && /^\d{4}-\d{2}-\d{2}$/.test(out.paid_on) && !isNaN(Date.parse(out.paid_on)) ? out.paid_on : null;
let monthOn: string | null = null;
if (typeof out.month === "string") { const t = Date.parse("1 " + out.month); if (!isNaN(t)) monthOn = new Date(t + 5 * 3600_000).toISOString().slice(0, 10); }
// a card's month name is clearer than its scribbled date, so a misread date doesn't fail a card signed for the current month
if (!paidOn || (signed && !inTime(paidOn) && monthOn && inTime(monthOn))) paidOn = monthOn;
ai.paid_on = paidOn;
const age = paidOn ? daysOld(paidOn) : null;
const ref = typeof out.reference === "string" && out.reference.replace(/\W/g, "").length >= 4 ? out.reference.replace(/\s+/g, "").toUpperCase() : null;
ai.ref = ref;
let refUsed = false, refMine = false;
if (ref) {
const { data: other } = await admin.from("queries").select("id, phone").neq("id", q.id).eq("ai->>ref", ref).lt("created_at", q.created_at).limit(1);
refUsed = !!other?.length;
refMine = refUsed && other![0].phone.replace(/\D/g, "").slice(-10) === q.phone.replace(/\D/g, "").slice(-10);
}
ai.selfie = out.selfie === "bad" ? "bad" : out.selfie === "ok" ? "ok" : "none";
let state = "ok", why = String(out.reason ?? "");
if (type === "unpaid_voucher") { state = "unpaid"; why = why || "This is a fee voucher that hasn't been paid yet. Ask for the paid receipt."; }
else if (!out.is_payment || type === "fee_card_cover") { state = "not_slip"; why = why || "Not a payment: send this month's payment page or receipt."; }
else if (!out.readable) { state = "doubtful"; why = why || "The slip can't be read clearly."; }
else if (out.unpaid_balance) { state = "unpaid"; why = why || "The slip shows a fee still unpaid."; }
else if (refUsed) { state = "dup"; why = refMine ? "This student already sent this same payment on an earlier form." : "This transaction or receipt number was already used by another student."; }
else if (amount && amount < r.min_rs) { state = "doubtful"; why = `The amount (Rs ${amount}) is below Rs ${r.min_rs}.`; }
else if (!amount && !signed) { state = "doubtful"; why = why || "No amount could be read."; }
else if (age === null) { state = "doubtful"; why = why || "No date or month could be read."; }
else if (age < -2) { state = "doubtful"; why = "The slip is dated in the future."; }
else if (age > r.days + r.grace) { state = "old"; why = `The slip is ${age} days old, past ${r.days} days plus the ${r.grace}-day grace.`; }
else if (out.campus_match === "no") { state = "campus"; why = why || "The slip is from a different campus than the one picked."; }
else if (out.edited_signs) { state = "doubtful"; why = why || "The slip may have been edited."; }
else if (q.purpose !== "renew" && Array.isArray(q.dup) && q.dup.length) { state = "dup"; why = "Same number or GR as a student who already has a login. Check it isn't a second registration."; }
ai.reason = why;
return { state, ai };
}
/* dry run for checking the checker: reads slips again and returns the verdicts. Nothing is saved, approved or emailed (only the cost is logged). */
export async function replay(ids: number[]) {
const r = await rules(), today = karachiToday();
const { data: rows } = await admin.from("queries").select(QCOLS).in("id", ids.slice(0, 8)).not("slip_path", "is", null);
return await Promise.all(((rows ?? []) as Q[]).filter((q) => !isOrder(q)).map(async (q) => {
const dl = await admin.storage.from("slips").download(q.slip_path!);
if (dl.error || !dl.data) return { id: q.id, error: "slip gone" };
const params = await buildCheck(q, new Uint8Array(await dl.data.arrayBuffer()), today, r);
if (!params) return { id: q.id, error: "format" };
const res = await fetch(API, { method: "POST", headers: HEAD, signal: AbortSignal.timeout(110_000), body: JSON.stringify(params) }).catch(() => null);
const j = res ? await res.json().catch(() => null) : null;
if (!res?.ok) return { id: q.id, error: String(j?.error?.message ?? res?.status ?? "network").slice(0, 200) };
await logCost("fee_slip", params.model, j.usage?.input_tokens ?? 0, j.usage?.output_tokens ?? 0, 1, r.rate, "replay " + q.id, true);
const out = answer(j);
if (!out) return { id: q.id, error: "unfinished: " + j.stop_reason };
const v = await verdict(q, out, r);
return { id: q.id, state: v.state, tokens: j.usage?.output_tokens, ai: v.ai };
}));
}
