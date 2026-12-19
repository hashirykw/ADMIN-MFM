/* =====================================================================================
   Live classes (Dec 2026). Sir goes live on YouTube (unlisted), pastes the link and a title here and picks who can watch.
   Students in that audience get a notification and watch in the portal with a chat beside the stream.
   Sir, managers and assistants moderate the chat: close/open it, delete a message, mute a student for this class or
   from now on. Ending a class can save it under Lectures (same YouTube video).
   Loaded by index.html after app.js; app.js calls MFM_LIVE.load(ctx) when the Live tab opens.
   ===================================================================================== */
(function () {
  "use strict";
  let X = null, CUR = null, chan = null, MSGS = [], MUTES = [], PLANS = [], PLAN = null, EDIT = null, wired = false;
  const $ = (s, el) => (el || document).querySelector(s), $$ = (s, el) => [...(el || document).querySelectorAll(s)];
  const fmt = t => new Date(t).toLocaleString("en-PK", { day: "numeric", month: "short", hour: "numeric", minute: "2-digit" });
  const tm = t => new Date(t).toLocaleTimeString("en-PK", { hour: "numeric", minute: "2-digit" });
  const REASON = { title: "Give the class a title (3 letters or more).", link: "That doesn't look like a YouTube link. Copy it from YouTube's Share button.",
    time: "Pick a day and time that hasn't passed.", audience: "Pick who can watch: every class, a syllabus or a campus.", not_allowed: "Only Sir can start or end a class.", none: "That class has already ended." };

  function audienceText(l) {
    if (l.all_students) return "Every class";
    const c = (X.campuses || []).filter(x => (l.campus_ids || []).includes(x.id)).map(x => x.name);
    return [...(l.syllabi || []).map(s => s === "2058" ? "O Level 2058" : "IGCSE 0493"), ...c].join(" · ") || "—";
  }

  function shell() {
    const host = $("#liveHost"); if (!host) return;
    const camps = (X.campuses || []).filter(c => c.active !== false && c.kind !== "crash");
    host.innerHTML = `
      <div class="card lv-start" id="lvStart"${X.admin ? "" : " hidden"}>
        <div class="card__h"><h3>Go live</h3></div>
        <p class="card__s">On YouTube, start the stream as <b>Unlisted</b> with <b>Allow embedding</b> on. Paste its link here, name the class and pick who can watch. They get a notification and watch in their portal.</p>
        <form id="lvForm" novalidate>
          <div class="grid2">
            <div class="fld"><label for="lvTitle">Class title <span class="rq">*</span></label><input id="lvTitle" maxlength="120" placeholder="e.g. Hadith · past paper practice"></div>
            <div class="fld"><label for="lvUrl">YouTube link <span class="rq">*</span></label><input id="lvUrl" inputmode="url" placeholder="https://youtube.com/live/…"></div>
          </div>
          <div class="fld"><span class="lbl">Who can watch <span class="rq">*</span> <small class="muted">Tick any mix. Students in any ticked group can watch.</small></span>
            <div class="checks lv-aud">
              <label class="chk lv-all"><input type="checkbox" id="lvAll"> Every class</label>
              <label class="chk"><input type="checkbox" name="syl" value="2058"> O Level 2058</label>
              <label class="chk"><input type="checkbox" name="syl" value="0493"> IGCSE 0493</label>
            </div>
            <div class="checks lv-camps">${camps.map(c => `<label class="chk"><input type="checkbox" name="camp" value="${X.esc(c.id)}"> ${X.esc(c.name)}</label>`).join("")}</div>
          </div>
          <div class="msg msg--bad" id="lvErr" hidden></div>
          <button class="btn" type="submit" id="lvGo"><span class="lv-dot" aria-hidden="true"></span>Go live</button>
        </form>
      </div>
      <div id="lvNow"></div>
      <div class="card" id="lvPlans"><div class="card__h"><h3>Planned classes</h3></div>
        <p class="card__s">Students and their parents see these under <b>Live classes</b> in the portal. No notification goes out until you go live.</p>
        <div id="lvPlanL"></div>
        ${X.admin ? `<form id="lvPlanF" novalidate>
          <div class="grid2">
            <div class="fld"><label for="lpTitle">Class title <span class="rq">*</span></label><input id="lpTitle" maxlength="120" placeholder="e.g. The Battle of Badr · significance"></div>
            <div class="fld"><label for="lpAt">Day and time <span class="rq">*</span></label><input id="lpAt" type="datetime-local"></div>
            <div class="fld"><label for="lpMin">Length in minutes</label><input id="lpMin" type="number" inputmode="numeric" min="10" max="300" step="5" value="60"></div>
            <div class="fld"><label for="lpNote">Note for students</label><input id="lpNote" maxlength="240" placeholder="e.g. Keep your Hadith booklet open"></div>
          </div>
          <div class="fld"><span class="lbl">Who it's for <span class="rq">*</span></span>
            <div class="checks"><label class="chk"><input type="checkbox" name="pall"> Every class</label><label class="chk"><input type="checkbox" name="psyl" value="2058"> O Level 2058</label><label class="chk"><input type="checkbox" name="psyl" value="0493"> IGCSE 0493</label></div>
            <div class="checks lv-camps">${camps.map(c => `<label class="chk"><input type="checkbox" name="pcamp" value="${X.esc(c.id)}"> ${X.esc(c.name)}</label>`).join("")}</div>
          </div>
          <div class="msg msg--bad" id="lpErr" hidden></div>
          <button class="btn" type="submit" id="lpGo">Plan this class</button> <button class="mini" type="button" id="lpStop" hidden>Stop changing</button>
        </form>` : ""}</div>
      <div class="card" id="lvPast"><div class="card__h"><h3>Past classes</h3></div><div id="lvPastL"><p class="muted">Loading…</p></div></div>`;
    $("#lvAll").addEventListener("change", e => $$('.lv-aud input[name=syl], #lvForm .lv-camps input', host).forEach(i => { i.disabled = e.target.checked; if (e.target.checked) i.checked = false; }));
    $("#lvForm").addEventListener("submit", start);
    const pf = $("#lvPlanF"); if (!pf) return;
    pf.elements.pall.addEventListener("change", lockAud);
    pf.addEventListener("submit", savePlan);
    $("#lpStop").addEventListener("click", () => fillPlan(null));
    $("#lvPlanL").addEventListener("click", planClick);
  }

  /* ---------- planned classes ---------- */
  const pad = n => String(n).padStart(2, "0"), local = t => { const d = new Date(t); return `${d.getFullYear()}-${pad(d.getMonth() + 1)}-${pad(d.getDate())}T${pad(d.getHours())}:${pad(d.getMinutes())}`; };
  function lockAud() { const f = $("#lvPlanF"), on = f.elements.pall.checked; $$("input[name=psyl], input[name=pcamp]", f).forEach(i => { i.disabled = on; if (on) i.checked = false; }); }
  function fillPlan(p) {
    const f = $("#lvPlanF"); EDIT = p ? p.id : null; f.reset(); $("#lpErr").hidden = true;
    if (p) { $("#lpTitle").value = p.title; $("#lpAt").value = local(p.starts_at); $("#lpMin").value = p.minutes; $("#lpNote").value = p.note; f.elements.pall.checked = p.all_students;
      $$("input[name=psyl]", f).forEach(i => { i.checked = p.syllabi.includes(i.value); }); $$("input[name=pcamp]", f).forEach(i => { i.checked = p.campus_ids.includes(i.value); }); }
    lockAud(); $("#lpGo").textContent = p ? "Save changes" : "Plan this class"; $("#lpStop").hidden = !p;
    if (p) f.scrollIntoView({ block: "center", behavior: "smooth" });
  }
  async function savePlan(e) {
    e.preventDefault(); const f = $("#lvPlanF"), at = $("#lpAt").value, d = at ? new Date(at) : null, err = $("#lpErr"), b = $("#lpGo");
    err.hidden = true; b.disabled = true;
    const { data: r, error } = await X.sb.rpc("live_plan", { p: { id: EDIT || "", title: $("#lpTitle").value.trim(), note: $("#lpNote").value.trim(), starts_at: d && !isNaN(d) ? d.toISOString() : "", minutes: String($("#lpMin").value || 60),
      all: f.elements.pall.checked, syllabi: $$("input[name=psyl]:checked", f).map(i => i.value), campuses: $$("input[name=pcamp]:checked", f).map(i => i.value) } });
    b.disabled = false;
    if (error || !r || !r.ok) { err.textContent = REASON[r && r.reason] || "Couldn't save the class. Try again."; err.hidden = false; return; }
    X.toast(EDIT ? "Class changed." : "Class planned. It shows in the portal now."); fillPlan(null); await loadPlans();
  }
  async function loadPlans() {
    const { data, error } = await X.sb.from("live_schedule").select("*").is("live_id", null).gte("starts_at", new Date(Date.now() - 6 * 3600e3).toISOString()).order("starts_at");
    const card = $("#lvPlans"); if (card) card.hidden = !!error; if (error) return;
    PLANS = data || [];
    $("#lvPlanL").innerHTML = PLANS.length ? `<ul class="lv-past lv-plans">${PLANS.map(p => `<li data-id="${X.esc(p.id)}"><div><b>${X.esc(p.title)}</b><small>${new Date(p.starts_at).toLocaleString("en-GB", { weekday: "short", day: "numeric", month: "short", hour: "numeric", minute: "2-digit", hour12: true })} · ${p.minutes} min · ${X.esc(audienceText(p))}</small></div>
      ${X.admin ? `<span class="sp"><button class="mini" type="button" data-p="live">Go live</button> <button class="mini" type="button" data-p="edit">Change</button> <button class="mini mini--bad" type="button" data-p="del">Cancel class</button></span>` : ""}</li>`).join("")}</ul>` : `<p class="muted">Nothing planned yet.</p>`;
  }
  async function planClick(e) {
    const b = e.target.closest("[data-p]"); if (!b) return; const p = PLANS.find(x => x.id === b.closest("li").dataset.id); if (!p) return;
    if (b.dataset.p === "edit") return fillPlan(p);
    if (b.dataset.p === "live") {
      if (CUR) return X.toast("End the class that's live first.", true);
      PLAN = p.id; $("#lvTitle").value = p.title; $("#lvAll").checked = p.all_students; $("#lvAll").dispatchEvent(new Event("change"));
      $$(".lv-aud input[name=syl]").forEach(i => { i.checked = p.syllabi.includes(i.value); }); $$("#lvForm .lv-camps input").forEach(i => { i.checked = p.campus_ids.includes(i.value); });
      $("#lvStart").scrollIntoView({ block: "start", behavior: "smooth" }); $("#lvUrl").focus({ preventScroll: true }); X.toast("Paste the YouTube link, then Go live."); return;
    }
    if (!(await X.ask({ title: "Cancel this class?", text: `"${p.title}" leaves the portal. Students aren't notified, so tell them if they were expecting it.`, ok: "Cancel class", danger: true }))) return;
    const { data: r } = await X.sb.rpc("live_unplan", { p_id: p.id });
    if (r && r.ok) { if (EDIT === p.id) fillPlan(null); X.toast("Class cancelled."); await loadPlans(); } else X.toast("Couldn't cancel it.", true);
  }

  async function start(e) {
    e.preventDefault();
    const p = { title: $("#lvTitle").value.trim(), url: $("#lvUrl").value.trim(), all: $("#lvAll").checked,
      syllabi: $$('.lv-aud input[name=syl]:checked').map(i => i.value), campuses: $$('#lvForm .lv-camps input:checked').map(i => i.value) };
    const err = $("#lvErr"); err.hidden = true;
    const btn = $("#lvGo"); btn.disabled = true;
    const { data: r, error } = await X.sb.rpc("live_start", { p });
    btn.disabled = false;
    if (error || !r || !r.ok) { err.textContent = REASON[r && r.reason] || "Couldn't start the class. Try again."; err.hidden = false; return; }
    const pl = PLANS.find(x => x.id === PLAN);
    if (pl && pl.title === p.title) await X.sb.rpc("live_plan_started", { p_plan: PLAN, p_live: r.id });
    PLAN = null;
    X.toast(`You're live. ${r.notified} student${r.notified === 1 ? "" : "s"} notified.`);
    $("#lvForm").reset(); $$('.lv-aud input, #lvForm .lv-camps input').forEach(i => { i.disabled = false; });
    await refresh();
  }

  async function refresh() {
    await loadPlans();
    const { data: lives } = await X.sb.from("live_classes").select("*").order("started_at", { ascending: false }).limit(12);
    const all = lives || [];
    const now = all.find(l => l.status === "live") || null;
    renderPast(all.filter(l => l.status === "ended"));
    const st = $("#lvStart"); if (st) st.hidden = !X.admin || !!now;   /* one class at a time: end it to start the next */
    if (!now) { CUR = null; unsub(); $("#lvNow").innerHTML = X.admin ? "" : `<div class="card"><p class="muted">No class is live right now. When Sir goes live, the chat shows here for you to look after.</p></div>`; badge(); return; }
    if (!CUR || CUR.id !== now.id) { CUR = now; await loadChat(); sub(); } else CUR = now;
    renderNow(); badge();
  }

  function badge() { const c = $('[data-cnt="live"]'); if (c) { c.textContent = "LIVE"; c.hidden = !CUR; } }

  function renderPast(list) {
    $("#lvPastL").innerHTML = list.length ? `<ul class="lv-past">${list.map(l => `<li><div><b>${X.esc(l.title)}</b><small>${fmt(l.started_at)} · ${X.esc(audienceText(l))}</small></div>
      <span class="pill${l.lecture_id ? " pill--cw" : ""}">${l.lecture_id ? "Saved in Lectures" : "Not saved"}</span></li>`).join("")}</ul>` : `<p class="muted">No classes yet.</p>`;
  }

  function renderNow() {
    const l = CUR;
    $("#lvNow").innerHTML = `
      <div class="card lv-now">
        <div class="card__h"><h3><span class="lv-badge">Live</span> ${X.esc(l.title)}</h3>
          <span class="sp">
            ${X.admin ? `<button class="mini${l.chat_public ? " mini--on" : ""}" type="button" id="lvPub" aria-pressed="${!!l.chat_public}" title="Off: each student sees only their own messages and the team's replies. On: everyone sees the whole chat.">${l.chat_public ? "Chat shown to students" : "Chat hidden from students"}</button>` : ""}
            <button class="mini" type="button" id="lvChat">${l.chat_open ? "Close chat" : "Open chat"}</button>
            ${X.admin ? `<button class="mini mini--bad" type="button" id="lvEnd">End class</button>` : ""}
          </span></div>
        <p class="card__s">Started ${tm(l.started_at)} · ${X.esc(audienceText(l))} · chat is <b>${l.chat_open ? "open" : "closed"}</b> · students see <b>${l.chat_public ? "the whole chat" : "only their own messages and the team's replies"}</b></p>
        <div class="lv-grid">
          <div class="lv-video"><iframe src="https://www.youtube-nocookie.com/embed/${X.esc(l.youtube_id)}?rel=0&modestbranding=1&mute=1" title="${X.esc(l.title)}" allow="autoplay; encrypted-media; picture-in-picture" allowfullscreen></iframe></div>
          <div class="lv-chat">
            <div class="lv-chat__h"><b>Chat</b><small id="lvCount"></small></div>
            <ol class="lv-msgs" id="lvMsgs" aria-live="polite"></ol>
            <form class="lv-say" id="lvSay"><input id="lvIn" maxlength="300" placeholder="Message the class as ${X.esc((X.me && X.me.name) || "the team")}" autocomplete="off"><button class="mini" type="submit">Send</button></form>
          </div>
        </div>
        <div class="lv-muted" id="lvMuted"></div>
      </div>`;
    $("#lvChat").addEventListener("click", async () => {
      const { data: r } = await X.sb.rpc("live_chat_set", { p_id: l.id, p_open: !l.chat_open });
      if (r && r.ok) { CUR.chat_open = r.open; renderNow(); X.toast(r.open ? "Chat is open." : "Chat is closed. Only the team can write."); }
    });
    const pub = $("#lvPub");
    if (pub) pub.addEventListener("click", async () => {
      const { data: r } = await X.sb.rpc("live_chat_public", { p_id: l.id, p_public: !l.chat_public });
      if (r && r.ok) { CUR.chat_public = r.public; renderNow(); X.toast(r.public ? "Students now see the whole chat." : "Students now see only their own messages and your replies."); }
    });
    const end = $("#lvEnd");
    if (end) end.addEventListener("click", async () => {
      if (!(await X.ask({ title: "End this class?", text: "Students' video and chat stop here. The recording is saved under Lectures (topic \"Live classes\") for the same students; you can rename or move it there.", ok: "End and save" }))) return;
      const { data: r } = await X.sb.rpc("live_end", { p_id: l.id, p_save: true, p_topic: null });
      if (r && r.ok) { X.toast("Class ended and saved in Lectures."); await refresh(); } else X.toast("Couldn't end the class.", true);
    });
    $("#lvSay").addEventListener("submit", async e => {
      e.preventDefault(); const i = $("#lvIn"), v = i.value.trim(); if (!v) return;
      i.value = ""; const { data: r } = await X.sb.rpc("live_say", { p_live: l.id, p_body: v });
      if (!r || !r.ok) { i.value = v; X.toast("Couldn't send.", true); }
    });
    $("#lvMsgs").addEventListener("click", modClick);
    $("#lvMuted").addEventListener("click", async e => {
      const b = e.target.closest("[data-unmute]"); if (!b) return;
      const { data: r } = await X.sb.rpc("live_unmute", { p_live: l.id, p_student: b.dataset.unmute });
      if (r && r.ok) { X.toast("They can chat again."); await loadMutes(); renderMsgs(); }
    });
    renderMsgs();
  }

  async function modClick(e) {
    const b = e.target.closest("[data-act]"); if (!b) return;
    const li = b.closest("li"), id = +li.dataset.id, m = MSGS.find(x => x.id === id); if (!m) return;
    if (b.dataset.act === "del") {
      const { data: r } = await X.sb.rpc("live_msg_delete", { p_msg: id }); if (r && r.ok) X.toast("Message removed for everyone.");
    } else {
      const forever = b.dataset.act === "always";
      if (forever && !(await X.ask({ title: `Mute ${m.name} in every class?`, text: "They can still watch, but can't write in any live chat until you unmute them.", ok: "Mute from now on", danger: true }))) return;
      const { data: r } = await X.sb.rpc("live_mute", { p_live: CUR.id, p_student: m.user_id, p_forever: forever });
      if (r && r.ok) { X.toast(forever ? `${m.name} is muted in every class.` : `${m.name} is muted in this class.`); await loadMutes(); renderMsgs(); }
    }
  }

  async function loadChat() {
    const { data } = await X.sb.from("live_chat").select("id,user_id,name,staff,body,created_at,deleted_at").eq("live_id", CUR.id).order("id", { ascending: false }).limit(200);
    MSGS = (data || []).reverse();
    await loadMutes();
  }
  async function loadMutes() {
    const { data } = await X.sb.from("live_mutes").select("student_id,live_id").or(`live_id.is.null,live_id.eq.${CUR.id}`);
    MUTES = data || [];
  }
  const mutedHow = uid => { const m = MUTES.filter(x => x.student_id === uid); return m.some(x => !x.live_id) ? "always" : m.length ? "class" : ""; };

  function renderMsgs() {
    const ol = $("#lvMsgs"); if (!ol) return;
    const atEnd = ol.scrollHeight - ol.scrollTop - ol.clientHeight < 60;
    const live = MSGS.filter(m => !m.deleted_at);
    ol.innerHTML = live.length ? live.map(m => {
      const mu = m.staff ? "" : mutedHow(m.user_id);
      return `<li data-id="${m.id}" class="${m.staff ? "is-staff" : ""}"><div class="lv-m"><b>${X.esc(m.name)}${m.staff ? ' <span class="lv-team">Team</span>' : ""}${mu ? ' <span class="lv-mu">Muted</span>' : ""}</b><span>${X.esc(m.body)}</span><time>${tm(m.created_at)}</time></div>
        <div class="lv-act"><button class="mini" type="button" data-act="del" title="Remove this message for everyone">Delete</button>${m.staff ? "" : `${mu ? "" : '<button class="mini" type="button" data-act="class" title="Can\'t write for the rest of this class">Mute (class)</button>'}${mu === "always" ? "" : '<button class="mini mini--bad" type="button" data-act="always" title="Can\'t write in any class until unmuted">Mute always</button>'}`}</div></li>`;
    }).join("") : `<li class="lv-empty">No messages yet.</li>`;
    if (atEnd) ol.scrollTop = ol.scrollHeight;
    const c = $("#lvCount"); if (c) c.textContent = `${live.length} message${live.length === 1 ? "" : "s"}`;
    const ids = [...new Set(MUTES.map(m => m.student_id))];
    const names = id => (MSGS.find(m => m.user_id === id) || {}).name || "A student";
    $("#lvMuted").innerHTML = ids.length ? `<p class="lbl">Muted</p><div class="lv-mlist">${ids.map(id => `<span class="pill">${X.esc(names(id))} · ${mutedHow(id) === "always" ? "every class" : "this class"} <button class="mini" type="button" data-unmute="${X.esc(id)}">Unmute</button></span>`).join("")}</div>` : "";
  }

  function sub() {
    unsub();
    chan = X.sb.channel("live-admin:" + CUR.id)
      .on("postgres_changes", { event: "*", schema: "public", table: "live_chat", filter: "live_id=eq." + CUR.id }, p => {
        const row = p.new; if (!row || !row.id) return;
        const i = MSGS.findIndex(m => m.id === row.id); if (i >= 0) MSGS[i] = row; else MSGS.push(row);
        renderMsgs();
      })
      .on("postgres_changes", { event: "*", schema: "public", table: "live_mutes" }, async () => { await loadMutes(); renderMsgs(); })
      .on("postgres_changes", { event: "UPDATE", schema: "public", table: "live_classes", filter: "id=eq." + CUR.id }, p => { if (p.new) { CUR = { ...CUR, ...p.new }; if (CUR.status !== "live") refresh(); else renderNow(); } })
      .subscribe();
  }
  function unsub() { if (chan) { X.sb.removeChannel(chan); chan = null; } }

  window.MFM_LIVE = {
    async load(ctx) {
      X = ctx; if (!wired) { shell(); wired = true; }
      await refresh();
    },
    /* the tab badge shows LIVE even before the tab is opened */
    async peek(ctx) {
      X = X || ctx;
      const { data } = await ctx.sb.from("live_classes").select("id").eq("status", "live").limit(1);
      const c = $('[data-cnt="live"]'); if (c) { c.textContent = "LIVE"; c.hidden = !(data && data.length); }
    }
  };
})();
