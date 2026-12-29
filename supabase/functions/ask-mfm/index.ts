// ask-mfm: Sir Fazil's Assistant, answered from his notes (public.note_chunks).
// 1) the question bank (public.bot_qa, matched with spelling correction) answers instantly;
// 2) otherwise the four most relevant note sections go to the model, which answers only from them;
//    a covered answer is saved to the bank, so the next student gets it instantly.
// Seeding (admin token): one half-price batch writes ~12 questions and answers per note section.
// Students never see the words "AI" or "model": the replies speak as Sir Fazil's assistant.
import { createClient } from "npm:@supabase/supabase-js@2";

function serverKey(): string {
  let all: Record<string, string> = {};
  try { all = JSON.parse(Deno.env.get("SUPABASE_SECRET_KEYS") ?? "{}"); } catch { /* none */ }
  const named = Object.entries(all).find(([k]) => k !== "default");
  return named?.[1] ?? Deno.env.get("SUPABASE_SERVICE_ROLE_KEY") ?? all["default"] ?? "";
}
const db = createClient(Deno.env.get("SUPABASE_URL")!, serverKey(), { auth: { persistSession: false, autoRefreshToken: false } });
const API = Deno.env.get("ANTHROPIC_API_URL") ?? "https://api.anthropic.com/v1/messages";
const BATCH_API = API.replace(/\/messages$/, "/messages/batches");
const HAIKU = "claude-haiku-5-5";
const KEY = () => (Deno.env.get("ANTHROPIC_API_KEY") ?? "").trim();
const HEAD = (key: string) => ({ "x-api-key": key, "anthropic-version": "2023-06-01", "content-type": "application/json" });
const CORS = { "access-control-allow-origin": "*", "access-control-allow-headers": "authorization, apikey, content-type, x-client-info", "access-control-allow-methods": "POST, OPTIONS" };
const out = (o: unknown, s = 200) => new Response(JSON.stringify(o), { status: s, headers: { ...CORS, "content-type": "application/json" } });

const BANK_SIM = 0.6;            // a banked question at least this close answers straight away
const PER_IP_HOUR = 30, PER_DAY = 2500;

const ASK_SCHEMA = { type: "object", additionalProperties: false, required: ["covered", "question", "answer", "topic"], properties: {
  covered: { type: "boolean" }, question: { type: "string" }, answer: { type: "string" }, topic: { type: "string" } } };
const SEED_SCHEMA = { type: "object", additionalProperties: false, required: ["items"], properties: { items: { type: "array", items: {
  type: "object", additionalProperties: false, required: ["q", "a"], properties: { q: { type: "string" }, a: { type: "string" } } } } } };

const VOICE = `You are Sir Fazil's Assistant on mohammadfazilmaniya.com, the study helper of Sir Mohammad Fazil Maniya, who teaches Cambridge O Level Islamiyat 2058 and IGCSE Islamiyat 0493 in Karachi.
Rules for every answer:
- Use ONLY the facts in Sir's notes given below. Never add a fact, date, name or reference that is not there.
- Clear, simple English for a 14-16 year old. Facts first: names, dates (CE and AH), places, numbers, and Qur'an or Hadith references exactly as the notes give them.
- Write ﷺ after the Holy Prophet's name and (R) / (AS) after companions and prophets, as the notes do.
- Format: plain text. **double asterisks** around key names and dates. Lines starting with "- " for lists. No headings, no tables.
- Never mention AI, a model, a database, "extracts" or "the text provided". You may say "Sir's notes" or "in the notes".`;

const ASK_SYS = VOICE + `
The student typed quickly: there may be spelling mistakes, missing words or Roman Urdu (e.g. "badr kab hui", "namaz ki ahmiyat"). Work out what they mean.
Answer in 40 to 150 words. If they ask how to write an exam answer on it, add one line on what the answer should cover.
Exam questions: part (a) asks for facts, part (b) for understanding. If they paste both parts, answer both in at most 220 words, starting them "**(a)**" and "**(b)**".
Part (b) questions (why, how can Muslims, what lessons, do you agree) are covered when the notes teach that quality, event or belief: give two reasons from the notes, each with a simple example from daily life today.
If Sir's notes below do not contain the subject at all, set covered to false and answer with an empty string.
question: the student's question rewritten as a short, correctly spelled English question.
topic: the notes section and question it came from, e.g. "Section 1.3 · Q20 · Battle of Badr".`;

const SEED_SYS = VOICE + `
From this one section of Sir's notes, write 12 different questions that O Level / IGCSE Islamiyat students really ask about it, each with its answer.
- Mix the kinds: when, who, where, what happened, why, how many, what is / define, importance or lessons today, differences, short "tell me about X".
- Make 3 of the 12 casual, the way students type in chat, some in Roman Urdu-English mix (e.g. "badr ki larai kab hui", "hamza r ka kya role tha").
- Each answer: 30 to 110 words, only from this section, facts first. Cover different facts; no two questions alike.`;

const text = (m: any) => (m?.content ?? []).filter((c: any) => c.type === "text").map((c: any) => c.text).join("");

async function claude(system: string, user: string, schema: unknown, maxOut: number) {
  const r = await fetch(API, { method: "POST", headers: HEAD(KEY()), signal: AbortSignal.timeout(40_000),
    body: JSON.stringify({ model: HAIKU, max_tokens: maxOut, system, output_config: { format: { type: "json_schema", schema } }, messages: [{ role: "user", content: user }] }) });
  const j = await r.json().catch(() => ({}));
  if (!r.ok) throw new Error(`${r.status} ${j?.error?.message ?? ""}`.slice(0, 200));
  const t = text(j);
  try { return JSON.parse(t); } catch { throw new Error(`stop ${j?.stop_reason} · ${t.slice(0, 80)}`); }
}

const notesBlock = (rows: any[], cap = 7000) => rows.map((c) => `### ${c.title}\n${String(c.body).slice(0, cap)}`).join("\n\n");

async function ask(req: Request, raw: string) {
  const q = String(raw ?? "").replace(/\s+/g, " ").trim().slice(0, 700);
  if (q.length < 2) return out({ answer: null });
  const ip = (req.headers.get("x-forwarded-for") ?? "").split(",")[0].trim().slice(0, 60);
  // 1) the bank
  const { data: hits } = await db.rpc("bot_find", { p_q: q });
  const top = (hits ?? [])[0];
  if (top && top.sim >= BANK_SIM) {
    await db.rpc("bot_hit", { p_id: top.id });
    await db.from("bot_calls").insert({ ip, q, how: "bank" });
    return out({ answer: top.answer, topic: top.topic, q: top.q, from: "bank" });
  }
  // 2) live, within limits
  const since = new Date(Date.now() - 3600_000).toISOString(), day = new Date(Date.now() - 86400_000).toISOString();
  const [{ count: mine }, { count: all }] = await Promise.all([
    db.from("bot_calls").select("id", { count: "exact", head: true }).eq("ip", ip).in("how", ["live", "empty", "fail"]).gte("at", since),
    db.from("bot_calls").select("id", { count: "exact", head: true }).in("how", ["live", "empty", "fail"]).gte("at", day)]);
  if ((mine ?? 0) >= PER_IP_HOUR || (all ?? 0) >= PER_DAY) { await db.from("bot_calls").insert({ ip, q, how: "limit" }); return out({ answer: null, busy: true }); }
  const { data: notes } = await db.rpc("bot_notes", { p_q: q, p_n: 4 });
  if (!notes?.length) { await db.from("bot_calls").insert({ ip, q, how: "none" }); return out({ answer: null }); }
  try {
    const r = await claude(ASK_SYS, `SIR'S NOTES\n\n${notesBlock(notes)}\n\nSTUDENT'S QUESTION: ${q}`, ASK_SCHEMA, 6000);
    await db.from("bot_calls").insert({ ip, q, how: r?.covered && String(r.answer ?? "").trim() ? "live" : "empty" });
    if (!r?.covered || !String(r.answer ?? "").trim()) return out({ answer: null });
    const best = notes[0];
    // saved under the tidy question and under the student's own words, so asking again is instant
    const row = { a: r.answer, topic: r.topic || best.title, section: best.section, chunk_id: best.id, source: "live" };
    await db.rpc("bot_add", { p: [{ q: r.question || q, ...row }, { q: q.slice(0, 300), ...row }] });
    return out({ answer: r.answer, topic: r.topic || best.title, q: r.question, from: "live" });
  } catch (e) {
    await db.from("bot_calls").insert({ ip, q, how: "fail" });
    return out({ answer: null, err: String((e as Error).message ?? e).slice(0, 120) });
  }
}

/* ---- seeding the bank: one half-price batch over every note section, then collect ---- */
async function seedSubmit() {
  const { data: chunks } = await db.from("note_chunks").select("id, section, title, body").order("id");
  const { data: done } = await db.from("bot_qa").select("chunk_id").eq("source", "seed");
  const have = new Set((done ?? []).map((d: any) => d.chunk_id));
  const todo = (chunks ?? []).filter((c: any) => !have.has(c.id));
  if (!todo.length) return out({ ok: true, sent: 0 });
  const requests = todo.map((c: any) => ({ custom_id: "c" + c.id, params: { model: HAIKU, max_tokens: 9000, system: SEED_SYS,
    output_config: { format: { type: "json_schema", schema: SEED_SCHEMA } },
    messages: [{ role: "user", content: `SECTION OF SIR'S NOTES\n\n### ${c.title}\n${String(c.body).slice(0, 12000)}` }] } }));
  const r = await fetch(BATCH_API, { method: "POST", headers: HEAD(KEY()), body: JSON.stringify({ requests }), signal: AbortSignal.timeout(60_000) });
  const j = await r.json().catch(() => ({}));
  if (!r.ok || !j?.id) return out({ ok: false, err: j?.error?.message ?? r.status });
  await db.from("bot_batches").insert({ id: j.id, n: requests.length });
  return out({ ok: true, sent: requests.length, batch: j.id });
}

async function seedCollect() {
  const t0 = Date.now();
  const { data: bs } = await db.from("bot_batches").select("id").eq("state", "sent");
  const res: any[] = [];
  for (const b of bs ?? []) {
    const r = await fetch(`${BATCH_API}/${b.id}`, { headers: HEAD(KEY()), signal: AbortSignal.timeout(20_000) });
    const j = await r.json().catch(() => null);
    if (!j || j.processing_status !== "ended") { res.push({ id: b.id, status: j?.processing_status, counts: j?.request_counts }); continue; }
    const rr = await fetch(j.results_url, { headers: HEAD(KEY()), signal: AbortSignal.timeout(60_000) });
    const lines = (await rr.text()).split("\n").filter((l) => l.trim());
    const { data: chunks } = await db.from("note_chunks").select("id, section, title");
    const byId = new Map((chunks ?? []).map((c: any) => [c.id, c]));
    let added = 0, failed = 0, rows: any[] = []; const why: string[] = [];
    for (const line of lines) {
      if (Date.now() - t0 > 120_000) break;
      let it: any; try { it = JSON.parse(line); } catch { continue; }
      if (it.result?.type !== "succeeded") { failed++; if (why.length < 5) why.push(String(it.result?.type) + " " + JSON.stringify(it.result?.error ?? "").slice(0, 160)); continue; }
      let o: any; try { o = JSON.parse(text(it.result.message)); } catch { failed++; if (why.length < 5) why.push("parse stop=" + it.result.message?.stop_reason + " " + text(it.result.message).slice(-60)); continue; }
      const c: any = byId.get(Number(String(it.custom_id).slice(1)));
      if (!c) continue;
      const topic = String(c.title).split(" · ").slice(0, 3).join(" · ").replace(/\s*\(part \d+ of \d+\)/, "");
      for (const x of o.items ?? []) if (x?.q && x?.a) rows.push({ q: x.q, a: x.a, topic, section: c.section, chunk_id: c.id, source: "seed" });
      if (rows.length >= 300) { const { data: n } = await db.rpc("bot_add", { p: rows }); added += Number(n ?? 0); rows = []; }
    }
    if (rows.length) { const { data: n } = await db.rpc("bot_add", { p: rows }); added += Number(n ?? 0); }
    await db.from("bot_batches").update({ state: "done", added, failed }).eq("id", b.id);
    res.push({ id: b.id, status: "ended", lines: lines.length, added, failed, why });
  }
  return out({ ok: true, batches: res });
}

Deno.serve(async (req) => {
  if (req.method === "OPTIONS") return new Response(null, { headers: CORS });
  if (req.method !== "POST") return out({ err: "POST only" }, 405);
  let body: any = {}; try { body = await req.json(); } catch { /* empty */ }
  if (!KEY()) return out({ answer: null, err: "not set up" });
  if (body.mode === "seed" || body.mode === "collect") {
    const { data: ok } = await db.rpc("bot_admin_ok", { p_token: String(body.token ?? "") });
    if (ok !== true) return out({ err: "no" }, 403);
    return body.mode === "seed" ? seedSubmit() : seedCollect();
  }
  return ask(req, body.q);
});
