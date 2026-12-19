/* =====================================================================================
   Live classes (Dec 2026). Sir goes live on YouTube (unlisted), pastes the link and a title here and picks who can watch.
   Students in that audience get a notification and watch in the portal with a chat beside the stream.
   Sir, managers and assistants moderate the chat: close/open it, delete a message, mute a student for this class or
   from now on. Ending a class can save it under Lectures (same YouTube video).
   Loaded by index.html after app.js; app.js calls MFM_LIVE.load(ctx) when the Live tab opens.
   ===================================================================================== */
(function () {
  "use strict";
  let X = null, CUR = null, chan = null, MSGS = [], MUTES = [], wired = false;
  const $ = (s, el) => (el || document).querySelector(s), $$ = (s, el) => [...(el || document).querySelectorAll(s)];
  const fmt = t => new Date(t).toLocaleString("en-PK", { day: "numeric", month: "short", hour: "numeric", minute: "2-digit" });
  const tm = t => new Date(t).toLocaleTimeString("en-PK", { hour: "numeric", minute: "2-digit" });
  const REASON = { title: "Give the class a title (3 letters or more).", link: "That doesn't look like a YouTube link. Copy it from YouTube's Share button.",
    audience: "Pick who can watch: every class, a syllabus or a campus.", not_allowed: "Only Sir can start or end a class.", none: "That class has already ended." };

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
      <div class="card" id="lvPast"><div class="card__h"><h3>Past classes</h3></div><div id="lvPastL"><p class="muted">Loading…</p></div></div>`;
    $("#lvAll").addEventListener("change", e => $$('.lv-aud input[name=syl], .lv-camps input', host).forEach(i => { i.disabled = e.target.checked; if (e.target.checked) i.checked = false; }));
    $("#lvForm").addEventListener("submit", start);
  }

  async function start(e) {
    e.preventDefault();
    const p = { title: $("#lvTitle").value.trim(), url: $("#lvUrl").value.trim(), all: $("#lvAll").checked,
      syllabi: $$('.lv-aud input[name=syl]:checked').map(i => i.value), campuses: $$('.lv-camps input:checked').map(i => i.value) };
    const err = $("#lvErr"); err.hidden = true;
    const btn = $("#lvGo"); btn.disabled = true;
    const { data: r, error } = await X.sb.rpc("live_start", { p });
    btn.disabled = false;
    if (error || !r || !r.ok) { err.textContent = REASON[r && r.reason] || "Couldn't start the class. Try again."; err.hidden = false; return; }
    X.toast(`You're live. ${r.notified} student${r.notified === 1 ? "" : "s"} notified.`);
    $("#lvForm").reset(); $$('.lv-aud input, .lv-camps input').forEach(i => { i.disabled = false; });
    await refresh();
  }

  async function refresh() {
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
