// =====================================================================================
// admin-users · the ONLY code that holds the secret (service role) key.
// Creates and manages logins for assistants, students and parents.
//
// Who may do what (checked here on every call, from the caller's own session):
//   Sir (admin)      everything
//   assistant (TA)   create / reset students (and their parents) of THEIR campuses only
//   anyone else      nothing
//
// Logins are "ID + password". Under the hood each ID is a Supabase Auth user whose email is
// <id>@login.mohammadfazilmaniya.com (never shown, never emailed). Real emails are kept on the
// profile and used only to send the welcome message.
// =====================================================================================
import { cors, json } from "./cors.ts";

import { admin, clean, phoneOf, emailOf, esc, password, makeAuthUser, sendMail, welcomeMail, createStudent, queueMail, flushMail, mailLevel, LOGIN_DOMAIN, SITE } from "../_shared/logins.ts";

// Sir's own student account, MFM-00 "Sir Fazil Maniya" (0082). Made the first time anyone opens it.
// students.demo keeps it out of rosters, counts and rankings; it never goes fee due and has no device limit.
async function demoAccount(): Promise<string> {
  const { data: p } = await admin.from("profiles").select("id").eq("login_id", "MFM-00").maybeSingle();
  if (p) { await admin.from("students").update({ demo: true, max_devices: 1000 }).eq("id", p.id); return p.id; }
  const uid = await makeAuthUser("MFM-00", password() + password(), "student");
  const { error } = await admin.from("profiles").insert({ id: uid, role: "student", login_id: "MFM-00", full_name: "Sir Fazil Maniya", status: "active" });
  if (error) { await admin.auth.admin.deleteUser(uid); throw error; }
  const { data: direct } = await admin.from("campuses").select("id").eq("kind", "direct").eq("active", true).limit(1).maybeSingle();
  await admin.from("students").insert({ id: uid, syllabus: "2058", campus_id: direct?.id ?? null, demo: true, max_devices: 1000, note: "Sir Fazil's own portal account (opened from the panel)" });
  return uid;
}

type Caller = { id: string; role: string; sir: boolean; campuses: string[] };

async function whoIsCalling(req: Request): Promise<Caller | null> {
  const token = (req.headers.get("authorization") ?? "").replace(/^Bearer\s+/i, "");
  if (!token) return null;
  const { data: u } = await admin.auth.getUser(token);
  if (!u?.user) return null;
  const { data: p } = await admin.from("profiles").select("id, role, status, is_manager").eq("id", u.user.id).single();
  if (!p || p.status !== "active" || !["admin", "assistant"].includes(p.role)) return null;
  // Sir, the manager and every TA must have signed in with the 6-digit 2-step code
  let aal = "aal1";
  try { aal = JSON.parse(atob(token.split(".")[1].replace(/-/g, "+").replace(/_/g, "/"))).aal ?? "aal1"; } catch { /* aal1 */ }
  const { data: okSession } = await admin.rpc("admin_session_ok", { p_uid: p.id, p_aal: aal });
  if (okSession !== true) return null;
  const { data: ac } = await admin.from("assistant_campuses").select("campus_id").eq("assistant_id", p.id);
  // the manager runs the panel with Sir's powers; "sir" stays true only for Sir himself
  return { id: p.id, role: p.role, sir: p.role === "admin" && !p.is_manager, campuses: (ac ?? []).map((r) => r.campus_id) };
}

async function log(c: Caller, action: string, entity: string, entityId: string, detail: Record<string, unknown>) {
  await admin.from("activity_log").insert({ actor_id: c.id, actor_role: c.role === "admin" && !c.sir ? "manager" : c.role, action, entity, entity_id: entityId, detail });
}

async function campusOk(c: Caller, campusId: string | null) {
  if (c.role === "admin") return true;
  return !!campusId && c.campuses.includes(campusId);
}
async function studentCampus(userId: string) {
  const { data } = await admin.from("students").select("campus_id").eq("id", userId).maybeSingle();
  return data?.campus_id ?? null;
}
async function mayManage(c: Caller, userId: string): Promise<boolean> {
  const { data: p } = await admin.from("profiles").select("role").eq("id", userId).single();
  if (p?.role === "admin") return false;
  if (c.role === "admin") return true;
  if (p?.role === "student") return campusOk(c, await studentCampus(userId));
  if (p?.role === "parent") {
    const { data: kids } = await admin.from("parent_links").select("student_id").eq("parent_id", userId);
    for (const k of kids ?? []) if (await campusOk(c, await studentCampus(k.student_id))) return true;
  }
  return false;
}

Deno.serve(async (req) => {
  if (req.method === "OPTIONS") return new Response("ok", { headers: cors(req) });
  if (req.method !== "POST") return json(req, { ok: false, reason: "method" }, 405);
  const c = await whoIsCalling(req);
  if (!c) return json(req, { ok: false, reason: "not_allowed" }, 403);
  let body: Record<string, unknown>;
  try { body = await req.json(); } catch { return json(req, { ok: false, reason: "bad_json" }, 400); }

  try {
    switch (body.action) {
      // ------------------------------------------------------------------ new student (+ parent)
      case "create_student": {
        // the same code makes the login when the AI approves a slip (supabase/functions/_shared/logins.ts)
        const r = await createStudent({ ...c, system: false }, body);
        if (!r.ok) return json(req, { ok: false, reason: r.reason }, r.status);
        return json(req, r);
      }

      // ------------------------------------------------------------------ send the waiting login emails of these people now
      case "send_mail": {
        const ids: string[] = [];
        for (const x of (Array.isArray(body.user_ids) ? body.user_ids : []).slice(0, 4)) if (typeof x === "string" && await mayManage(c, x)) ids.push(x);
        if (!ids.length) return json(req, { ok: false, reason: "not_allowed" }, 403);
        await flushMail(4, ids);
        const { data: m } = await admin.from("mail_out").select("user_id, state").in("user_id", ids).order("id");
        return json(req, { ok: true, state: Object.fromEntries((m ?? []).map((x) => [x.user_id, x.state])) });
      }

      // ------------------------------------------------------------------ the login of an enrolled student or their parent, to send again
      case "login_card": {
        const { data: q } = await admin.from("queries").select("id, student_id").eq("id", Number(body.query_id)).maybeSingle();
        if (!q?.student_id || !(await mayManage(c, q.student_id))) return json(req, { ok: false, reason: "not_allowed" }, 403);
        const parent = body.who === "parent";
        let uid: string | null = q.student_id;
        if (parent) uid = (await admin.from("parent_links").select("parent_id").eq("student_id", q.student_id).limit(1).maybeSingle()).data?.parent_id ?? null;
        if (!uid) return json(req, { ok: false, reason: "no_parent" }, 404);
        const { data: p } = await admin.from("profiles").select("login_id, full_name, phone, email, role").eq("id", uid).single();
        const { data: pw } = await admin.rpc("login_copy_get", { p_user: uid });
        if (!p || !["student", "parent"].includes(p.role)) return json(req, { ok: false, reason: "not_allowed" }, 403);
        if (!pw) return json(req, { ok: false, reason: "no_copy" }, 404);
        let sent: string | null = null;
        if (body.email === true) {
          if (!p.email) return json(req, { ok: false, reason: "no_email" }, 400);
          await queueMail(uid, q.id, p.email, "welcome");
          await flushMail(1, [uid]);
          sent = (await admin.from("mail_out").select("state").eq("user_id", uid).order("id", { ascending: false }).limit(1).maybeSingle()).data?.state ?? null;
        }
        const { data: s } = await admin.from("profiles").select("full_name").eq("id", q.student_id).single();
        await log(c, sent ? "login.emailed" : "login.opened", "profile", uid, { login_id: p.login_id, query: q.id });
        return json(req, { ok: true, id: uid, login_id: p.login_id, password: String(pw), name: p.full_name, phone: p.phone, email: p.email, child: s?.full_name ?? null, sent });
      }

      // ------------------------------------------------------------------ open the student portal as MFM-00 (Sir, manager, every TA)
      // A one-time sign-in link: the portal page trades it for a session, no password involved.
      case "open_portal": {
        const uid = await demoAccount();
        const { data, error } = await admin.auth.admin.generateLink({ type: "magiclink", email: `mfm-00@${LOGIN_DOMAIN}` });
        const hash = data?.properties?.hashed_token;
        if (error || !hash) throw error ?? new Error("no sign-in link");
        await log(c, "portal.opened_as_xa00", "profile", uid, {});
        return json(req, { ok: true, url: `${SITE}/portal#xa00=${hash}` });
      }

      // ------------------------------------------------------------------ new assistant (Sir only)
      case "create_assistant": {
        if (c.role !== "admin") return json(req, { ok: false, reason: "not_allowed" }, 403);
        const name = clean(body.full_name, 80), phone = phoneOf(body.phone), email = emailOf(body.email);
        const campuses = Array.isArray(body.campus_ids) ? (body.campus_ids as unknown[]).map(String).slice(0, 40) : [];
        if (!name || !phone) return json(req, { ok: false, reason: "name_phone" }, 400);
        const ids = (await admin.rpc("next_login_ids", { p_role: "assistant" })).data as { assistant: string };
        const pw = password();
        const uid = await makeAuthUser(ids.assistant, pw, "assistant");
        const { error } = await admin.from("profiles").insert({ id: uid, role: "assistant", login_id: ids.assistant, full_name: name, phone, email, created_by: c.id,
          can_review_papers: body.can_review_papers !== false });
        if (error) { await admin.auth.admin.deleteUser(uid); throw error; }
        if (campuses.length) await admin.from("assistant_campuses").insert(campuses.map((cid) => ({ assistant_id: uid, campus_id: cid })));
        const mailed = await sendMail(email, "Your assistant panel login · Sir Fazil Maniya", welcomeMail(name, "assistant", ids.assistant, pw));
        await log(c, "assistant.created", "profile", uid, { login_id: ids.assistant, name, campuses });
        return json(req, { ok: true, assistant: { id: uid, login_id: ids.assistant, password: pw, name, phone, email }, mailed });
      }

      // ------------------------------------------------------------------ new password
      case "reset_password": {
        const uid = clean(body.user_id, 40)!;
        if (!(await mayManage(c, uid))) return json(req, { ok: false, reason: "not_allowed" }, 403);
        const { data: p } = await admin.from("profiles").select("login_id, full_name, phone, email, role").eq("id", uid).single();
        if (!p || p.role === "admin") return json(req, { ok: false, reason: "not_allowed" }, 403);
        const pw = password();
        const { error } = await admin.auth.admin.updateUserById(uid, { password: pw });
        if (error) throw error;
        await admin.auth.admin.signOut(uid).catch(() => {});
        await admin.rpc("login_copy_set", { p_user: uid, p_pw: pw });
        let mailed = false;
        if (p.email && p.role !== "assistant") {
          const level = await mailLevel();
          if (level < (p.role === "parent" ? 2 : 3)) { await queueMail(uid, null, p.email, "reset"); mailed = (await flushMail(1, [uid])) > 0; }
        }
        else mailed = await sendMail(p.email, "Your new password · Sir Fazil Maniya", welcomeMail(p.full_name, p.role as "student", p.login_id, pw, "", true));
        await log(c, "password.reset", "profile", uid, { login_id: p.login_id });
        return json(req, { ok: true, login_id: p.login_id, password: pw, name: p.full_name, phone: p.phone, email: p.email, role: p.role, mailed });
      }

      // ------------------------------------------------------------------ pause / ban / reactivate (Sir only)
      case "set_status": {
        if (c.role !== "admin") return json(req, { ok: false, reason: "not_allowed" }, 403);
        const uid = clean(body.user_id, 40)!, status = String(body.status);
        if (!["active", "paused", "banned"].includes(status) || uid === c.id) return json(req, { ok: false, reason: "bad_status" }, 400);
        const { data: tp } = await admin.from("profiles").select("role").eq("id", uid).maybeSingle();
        if (tp?.role === "admin" && !c.sir) return json(req, { ok: false, reason: "not_allowed" }, 403);
        await admin.from("profiles").update({ status }).eq("id", uid);
        await admin.auth.admin.updateUserById(uid, { ban_duration: status === "active" ? "none" : "876000h" });
        await log(c, "status." + status, "profile", uid, {});
        return json(req, { ok: true });
      }

      // ------------------------------------------------------------------ delete (Sir only)
      case "delete_user": {
        if (c.role !== "admin") return json(req, { ok: false, reason: "not_allowed" }, 403);
        const uid = clean(body.user_id, 40)!;
        if (uid === c.id) return json(req, { ok: false, reason: "self" }, 400);
        const { data: p } = await admin.from("profiles").select("login_id, full_name, role").eq("id", uid).single();
        if (p?.role === "admin") return json(req, { ok: false, reason: "not_allowed" }, 403);
        // a student's parents, so a parent login left with no children can go too
        const { data: links } = p?.role === "student" ? await admin.from("parent_links").select("parent_id").eq("student_id", uid) : { data: [] };
        await admin.auth.admin.deleteUser(uid);           // cascades to profile, student row, links, attendance
        const parentsRemoved: string[] = [];
        for (const l of links ?? []) {
          const { count } = await admin.from("parent_links").select("student_id", { count: "exact", head: true }).eq("parent_id", l.parent_id);
          if (!count) {
            const { data: pp } = await admin.from("profiles").select("login_id").eq("id", l.parent_id).maybeSingle();
            await admin.auth.admin.deleteUser(l.parent_id);
            if (pp?.login_id) parentsRemoved.push(pp.login_id);
          }
        }
        await log(c, "user.deleted", "profile", uid, { login_id: p?.login_id, name: p?.full_name, role: p?.role, parents_removed: parentsRemoved });
        return json(req, { ok: true, parents_removed: parentsRemoved });
      }
    }
    return json(req, { ok: false, reason: "unknown_action" }, 400);
  } catch (e) {
    console.error(e);
    return json(req, { ok: false, reason: "server", detail: String((e as Error).message ?? e).slice(0, 200) }, 500);
  }
});
