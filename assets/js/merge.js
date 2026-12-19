/* =====================================================================================
   Suggested merges (Dec 2026). Students → "Merges".
   A student who signed up twice (school and coaching, say) has two portals. The database only SUGGESTS pairs:
   same phone number, or same name and same GR. An assistant (or Sir) checks both side by side, including the
   fee slips, then presses Merge or Decline. Merge keeps one portal with everything from both, links both
   campuses and adds the two check limits; the second login is paused, never deleted. Declined pairs never
   come back. Sir can undo a merge from the history below the list.
   app.js calls MFM_MERGE.load(ctx) when the tab opens.
   ===================================================================================== */
(function () {
  "use strict";
  let X = null;
  const $ = (s, el) => (el || document).querySelector(s);
  const day = t => t ? new Date(t).toLocaleDateString("en-PK", { day: "numeric", month: "short", year: "numeric" }) : "—";
  const WHY = { phone: "Same phone number", name_gr: "Same name and GR number" };
  const REASON = { not_allowed: "Only Sir or an assistant of one of these campuses can do this.", already: "One of these portals was already merged.", student: "One of these isn't a student portal.", same: "That's the same portal." };

  function side(s, label) {
    return `<div class="mg-side">
      <span class="mg-k">${label}</span>
      <b>${X.esc(s.name)}</b>
      <span class="mono">${X.esc(s.login_id)}</span>
      <dl>
        <dt>Campus</dt><dd>${X.esc(s.campus || "—")}</dd>
        <dt>GR</dt><dd>${X.esc(s.gr || "—")}</dd>
        <dt>Phone</dt><dd>${X.esc(s.phone || "—")}</dd>
        <dt>Syllabus</dt><dd>${X.esc(s.syllabus || "—")}</dd>
        <dt>Joined</dt><dd>${day(s.joined)}</dd>
        <dt>Fee paid to</dt><dd>${day(s.paid_until)}</dd>
        <dt>Papers</dt><dd>${s.papers || 0} (${s.approved || 0} approved${s.avg != null ? ` · ${s.avg}% average` : ""})</dd>
        <dt>Fee slip</dt><dd>${s.slip ? `<button class="mini" type="button" data-slip="${X.esc(s.slip.path)}">View slip</button> <small>${day(s.slip.at)}${s.slip.state ? " · " + X.esc(s.slip.state) : ""}</small>` : "None on file"}</dd>
      </dl></div>`;
  }

  async function load() {
    const host = $("#mgHost"); if (!host) return;
    host.innerHTML = `<p class="muted">Looking for students with two portals…</p>`;
    const [{ data: list, error }, { data: hist }] = await Promise.all([X.sb.rpc("merge_suggestions"), X.sb.rpc("merge_history")]);
    if (error) { host.innerHTML = `<div class="empty">Suggested merges aren't switched on yet.</div>`; return; }
    const L = list || [];
    host.innerHTML = (L.length ? L.map((p, i) => `
      <article class="mg-pair" data-i="${i}">
        <header class="mg-h"><span class="pill">${WHY[p.why] || "Looks like the same student"}</span><small>Check both, including the fee slips. Nothing is merged unless you press Merge.</small></header>
        <div class="mg-sides">${side(p.a, "Keep (older)")}<button class="mg-swap" type="button" data-swap title="Keep the other one instead" aria-label="Swap which portal is kept">⇄</button>${side(p.b, "Moves into it, then signs out")}</div>
        <footer class="mg-f"><button class="btn" type="button" data-merge>Merge into ${X.esc(p.a.login_id)}</button><button class="btn btn--ghost" type="button" data-decline>Not the same student</button></footer>
      </article>`).join("") : `<div class="empty">No students with two portals right now.</div>`)
      + histHTML(hist || []);
    host.onclick = async e => {
      const slip = e.target.closest("[data-slip]");
      if (slip) { const { data } = await X.sb.storage.from("slips").createSignedUrl(slip.dataset.slip, 300); if (data && data.signedUrl) window.open(data.signedUrl, "_blank", "noopener"); else X.toast("Couldn't open the slip.", 1); return; }
      const undo = e.target.closest("[data-undo]");
      if (undo) {
        if (!(await X.ask({ title: "Undo this merge?", text: "The second login comes back and the kept portal's limit and campuses go back to what they were. Papers already moved stay on the kept portal.", ok: "Undo merge", danger: true }))) return;
        const { data: r } = await X.sb.rpc("student_merge_undo", { p_id: undo.dataset.undo });
        if (r && r.ok) { X.toast("Merge undone."); load(); } else X.toast(REASON[r && r.reason] || "Couldn't undo.", 1);
        return;
      }
      const card = e.target.closest(".mg-pair"); if (!card) return;
      const p = L[+card.dataset.i];
      if (e.target.closest("[data-swap]")) { [p.a, p.b] = [p.b, p.a]; card.querySelector(".mg-sides").innerHTML = `${side(p.a, "Keep")}<button class="mg-swap" type="button" data-swap title="Keep the other one instead" aria-label="Swap which portal is kept">⇄</button>${side(p.b, "Moves into it, then signs out")}`; card.querySelector("[data-merge]").textContent = `Merge into ${p.a.login_id}`; return; }
      if (e.target.closest("[data-decline]")) {
        const { data: r } = await X.sb.rpc("student_merge_decline", { p_a: p.a.id, p_b: p.b.id });
        if (r && r.ok) { X.toast("Kept separate. This pair won't be suggested again."); load(); } else X.toast(REASON[r && r.reason] || "Couldn't save.", 1);
        return;
      }
      if (e.target.closest("[data-merge]")) {
        if (!(await X.ask({ title: `Merge ${p.b.login_id} into ${p.a.login_id}?`,
          text: `${p.b.name}'s papers, marks, attendance and parent links move to ${p.a.login_id}. They'll be linked to both campuses and their monthly checks add up. ${p.b.login_id} stops signing in (it isn't deleted).`, ok: "Merge" }))) return;
        const btn = e.target.closest("[data-merge]"); btn.disabled = true;
        const { data: r } = await X.sb.rpc("student_merge", { p_keep: p.a.id, p_drop: p.b.id });
        btn.disabled = false;
        if (r && r.ok) { X.toast(`Merged. ${p.a.name} now has one portal: ${p.a.login_id}.`); load(); } else X.toast(REASON[r && r.reason] || "Couldn't merge.", 1);
      }
    };
  }

  function histHTML(h) {
    if (!h.length) return "";
    return `<div class="mg-hist"><p class="lbl">Recent decisions</p><ul>${h.map(m => `<li>
      <span><b>${m.decided === "merged" ? "Merged" : "Kept separate"}</b> ${X.esc(m.drop ? m.drop.login_id : "")} ${m.decided === "merged" ? "→" : "&"} ${X.esc(m.keep ? m.keep.login_id : "")} · ${X.esc(m.keep ? m.keep.name : "")}</span>
      <small>${day(m.at)}${m.by ? " · " + X.esc(m.by) : ""}${m.undone ? " · undone" : ""}</small>
      ${X.admin && !m.undone ? `<button class="mini" type="button" data-undo="${X.esc(m.id)}">Undo</button>` : ""}</li>`).join("")}</ul></div>`;
  }

  document.addEventListener("click", e => { if (e.target.closest("#mgRe") && X) load(); });
  window.MFM_MERGE = { load(ctx) { X = ctx; return load(); } };
})();
