// =====================================================================================
// fee-slip · a student who already studies at a campus sends a photo of their fee card or
// transfer slip from the website. No sign-in (they don't have a login yet), so this function:
//   1. accepts only the website, only photos/PDFs that really are photos/PDFs (checked by their
//      first bytes, not the name), max 6 MB
//   2. limits each phone (3 an hour, inside submit_query) and each connection (6 an hour)
//   3. saves the query through submit_query, so it reaches the right campus assistant
//   4. stores the slip in the PRIVATE "slips" bucket and attaches it to that query
// Only Sir and the assistant who can see the query can open the slip, through a short link.
//
// Two kinds of slip (purpose):
//   renew       "Renew my month": just the number they registered with (and their student ID if
//               brothers / sisters share a number) + the month + the slip. Matched to the ONE active
//               student with that number (renewal_query); a number we don't know is refused.
//   reregister  the full form, as before (submit_query).
// Cleanup (pg_cron, hourly, with the secret header): every slip checked more than 24 hours ago is
// deleted from storage; the query keeps its record (slip_deleted_at).
// =====================================================================================
import { createClient } from "npm:@supabase/supabase-js@2";
import { cors, json } from "./cors.ts";

function serverKey(): string {
  let all: Record<string, string> = {};
  try { all = JSON.parse(Deno.env.get("SUPABASE_SECRET_KEYS") ?? "{}"); } catch { /* none */ }
  const named = Object.entries(all).find(([k]) => k !== "default");
  return named?.[1] ?? Deno.env.get("SUPABASE_SERVICE_ROLE_KEY") ?? all["default"] ?? "";
}
const admin = createClient(Deno.env.get("SUPABASE_URL")!, serverKey(), { auth: { persistSession: false, autoRefreshToken: false } });
const MAX = 6 * 1024 * 1024;
function same(a: string, b: string) {
  if (!a || !b || a.length !== b.length) return false;
  let d = 0; for (let i = 0; i < a.length; i++) d |= a.charCodeAt(i) ^ b.charCodeAt(i); return d === 0;
}
// slips checked more than 24 hours ago: remove the files, keep the record
async function cleanup(): Promise<Response> {
  const { data: rows } = await admin.from("queries").select("id, slip_path")
    .not("slip_path", "is", null).is("slip_deleted_at", null).lt("slip_checked_at", new Date(Date.now() - 24 * 3600_000).toISOString()).limit(200);
  const list = rows ?? [];
  if (!list.length) return new Response(JSON.stringify({ ok: true, removed: 0 }), { headers: { "Content-Type": "application/json" } });
  const { error } = await admin.storage.from("slips").remove(list.map((r) => r.slip_path as string));
  if (error) { console.error(error); return new Response(JSON.stringify({ ok: false }), { status: 500 }); }
  await admin.from("queries").update({ slip_path: null, slip_deleted_at: new Date().toISOString() }).in("id", list.map((r) => r.id));
  return new Response(JSON.stringify({ ok: true, removed: list.length }), { headers: { "Content-Type": "application/json" } });
}

// what the file really is, from its first bytes
function sniff(b: Uint8Array): { type: string; ext: string } | null {
  const s = (i: number, n: number) => String.fromCharCode(...b.slice(i, i + n));
  if (b[0] === 0xff && b[1] === 0xd8 && b[2] === 0xff) return { type: "image/jpeg", ext: "jpg" };
  if (b[0] === 0x89 && s(1, 3) === "PNG") return { type: "image/png", ext: "png" };
  if (s(0, 4) === "RIFF" && s(8, 4) === "WEBP") return { type: "image/webp", ext: "webp" };
  if (s(0, 5) === "%PDF-") return { type: "application/pdf", ext: "pdf" };
  if (s(4, 4) === "ftyp" && /^(heic|heix|hevc|mif1|msf1)$/.test(s(8, 4))) return { type: "image/heic", ext: "heic" };
  return null;
}
const txt = (f: FormData, k: string, max = 120) => String(f.get(k) ?? "").trim().slice(0, max);
async function sha(s: string) {
  const h = await crypto.subtle.digest("SHA-256", new TextEncoder().encode("mfm-slip:" + s));
  return Array.from(new Uint8Array(h)).slice(0, 12).map((x) => x.toString(16).padStart(2, "0")).join("");
}

Deno.serve(async (req) => {
  if (req.method === "OPTIONS") return new Response("ok", { headers: cors(req) });
  if (req.method !== "POST") return json(req, { ok: false, reason: "method" }, 405);
  // the database's hourly sweep (never a browser): it carries the shared secret
  const secret = req.headers.get("x-ai-secret");
  if (secret) {
    const { data: cfg } = await admin.rpc("ai_config");
    if (!same(secret, cfg?.secret ?? "")) return new Response("{}", { status: 403 });
    return cleanup();
  }
  const origin = req.headers.get("origin") ?? "";
  if (origin && !/^https:\/\/(www\.)?mohammadfazilmaniya\.com$|^http:\/\/localhost:\d+$/.test(origin)) return json(req, { ok: false, reason: "origin" }, 403);
  if (Number(req.headers.get("content-length") ?? 0) > MAX + 200_000) return json(req, { ok: false, reason: "too_big" }, 413);

  let f: FormData;
  try { f = await req.formData(); } catch { return json(req, { ok: false, reason: "bad_form" }, 400); }
  const file = f.get("proof");
  if (!(file instanceof File) || !file.size) return json(req, { ok: false, reason: "no_file" }, 400);
  if (file.size > MAX) return json(req, { ok: false, reason: "too_big" }, 413);
  const bytes = new Uint8Array(await file.arrayBuffer());
  const kind = sniff(bytes);
  if (!kind) return json(req, { ok: false, reason: "file_type" }, 415);

  // each connection: 60 slips an hour (a campus phone can register a whole class; the database also
  // allows 50 sign-ups a day per device)
  const ip = (req.headers.get("x-forwarded-for") ?? "").split(",")[0].trim() || "unknown";
  const key = "s:" + await sha(ip);
  const { count } = await admin.from("rate_limits").select("key", { count: "exact", head: true }).eq("key", key).gt("at", new Date(Date.now() - 3600_000).toISOString());
  if ((count ?? 0) >= 60) return json(req, { ok: false, reason: "too_many" }, 429);
  await admin.from("rate_limits").insert({ key });

  const ref = txt(f, "ref", 80), proofType = txt(f, "proofType", 40) || "Fee slip";
  const renew = txt(f, "purpose", 20) === "renew";
  // renewing: matched to the student registered with this number; nothing else to fill in
  // the device and the one-time sign-in claim: the device that sent this signs in by itself once approved
  const device = txt(f, "device", 64), claim = txt(f, "claim", 64);
  // a lecture or notes order paid by bank transfer: the order is made here (prices worked out by the database), then the slip is attached
  const order = txt(f, "purpose", 20) === "order";
  // a paid crash course or workshop (online): the sign-up is made here, then the slip is attached
  const event = txt(f, "purpose", 20) === "event";
  let items: unknown = [];
  try { items = JSON.parse(txt(f, "items", 2000) || "[]"); } catch { items = []; }
  const { data: q, error: qe } = event ? await admin.rpc("event_register", { p: {
    event: txt(f, "event", 40), name: txt(f, "name", 80), phone: txt(f, "phone", 20), parent_phone: txt(f, "parentPhone", 20),
    parent_name: txt(f, "parentName", 80), email: txt(f, "email"), session: txt(f, "session", 40), syllabus: txt(f, "syllabus", 10),
    school: txt(f, "school", 80), note: [proofType + " sent from the website", ref ? "Ref: " + ref : "", txt(f, "note", 300)].filter(Boolean).join(" · "),
    device, claim, ip_hash: key.slice(2, 26),
  } }) : order ? await admin.rpc("submit_order", { p: {
    kind: txt(f, "kind", 10), items, pay: "bank", delivery: txt(f, "delivery", 10), address: txt(f, "address", 240), city: txt(f, "city", 60),
    campus_id: txt(f, "campusId", 40), campus: txt(f, "campus", 80), name: txt(f, "name", 80), phone: txt(f, "phone", 20), parent_phone: txt(f, "parentPhone", 20),
    parent_name: txt(f, "parentName", 80), email: txt(f, "email"), session: txt(f, "session", 40), syllabus: txt(f, "syllabus", 10),
    note: [proofType + " sent from the website", ref ? "Ref: " + ref : ""].filter(Boolean).join(" · "), device, claim, ip_hash: key.slice(2, 26),
  } }) : renew ? await admin.rpc("renewal_query", { p: {
    phone: txt(f, "phone", 20), student_id: txt(f, "studentId", 20), month: txt(f, "month", 40),
    selfie: txt(f, "selfie", 160000), device, claim, renew_device: txt(f, "renewDevice", 80),
    note: [proofType, ref ? "Ref: " + ref : ""].filter(Boolean).join(" · "),
  } }) : await admin.rpc("submit_query", { p: {
    kind: "existing", name: txt(f, "name", 80), phone: txt(f, "phone", 20), email: txt(f, "email"), parent_email: txt(f, "parentEmail"), device, claim,
    parent_phone: txt(f, "parentPhone", 20), syllabus: txt(f, "syllabus", 40), session: txt(f, "session", 40),
    campus: txt(f, "centre", 80) || txt(f, "campus", 80),
    // the campus's join code (the campus TA gives it out in class)
    join_code: txt(f, "joinCode", 12),
    // the GR / roll number, and the required live selfie (a small JPEG, base64)
    gr_no: txt(f, "grNo", 30), gr_kind: txt(f, "grKind", 20), gr_ack: txt(f, "grAck", 5), selfie: txt(f, "selfie", 160000),
    parent_name: txt(f, "parentName", 80),
    ip_hash: key.slice(2, 26),
    note: [proofType + " sent from the website", ref ? "Ref: " + ref : ""].filter(Boolean).join(" · "),
  } });
  if (qe || !q?.ok) return json(req, { ok: false, reason: q?.reason ?? "server" }, q?.reason ? 400 : 500);
  if (!renew && !order && !event) await admin.from("queries").update({ purpose: "reregister" }).eq("id", q.id);

  const d = new Date(), path = `${d.getUTCFullYear()}-${String(d.getUTCMonth() + 1).padStart(2, "0")}/${q.id}-${crypto.randomUUID().slice(0, 8)}.${kind.ext}`;
  const up = await admin.storage.from("slips").upload(path, bytes, { contentType: kind.type, upsert: false });
  if (up.error) { console.error(up.error); return json(req, { ok: false, reason: "storage" }, 500); }
  // the photo's fingerprint (the same photo sent by two students is caught) and its place in the AI queue
  const hash = Array.from(new Uint8Array(await crypto.subtle.digest("SHA-256", bytes)), (x) => x.toString(16).padStart(2, "0")).join("");
  const { data: rules } = await admin.rpc("fee_rules");
  const { error: ue } = await admin.from("queries").update({ slip_path: path, slip_kind: proofType, slip_ref: ref || null, slip_at: d.toISOString(),
    slip_hash: hash, ai_state: rules?.on === false ? "off" : "waiting", ...(order || event ? { order_state: "new" } : {}) }).eq("id", q.id);
  if (ue) { console.error(ue); await admin.storage.from("slips").remove([path]); return json(req, { ok: false, reason: "server" }, 500); }
  return json(req, { ok: true, id: q.id, first: q.first ?? null, amount: q.amount ?? null });
});
