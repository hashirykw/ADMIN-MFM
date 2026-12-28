/* =====================================================================
   Sir Mohammad Fazil Maniya · teacher portal (Sir = admin, assistants = TA)
   Every permission is enforced by the database (Row Level Security) and the
   admin-users edge function. This file only decides what to SHOW.
   ===================================================================== */
(function () {
  "use strict";
  const C = window.MFM;
  const sb = supabase.createClient(C.SUPABASE_URL, C.SUPABASE_KEY, { auth: { persistSession: true, storageKey: "mfm-admin-auth", autoRefreshToken: true } });
  const $ = (s, r = document) => r.querySelector(s), $$ = (s, r = document) => [...r.querySelectorAll(s)];
  const esc = v => String(v ?? "").replace(/[&<>"']/g, c => ({ "&": "&amp;", "<": "&lt;", ">": "&gt;", '"': "&quot;", "'": "&#39;" }[c]));
  const initials = n => String(n || "?").trim().split(/\s+/).slice(0, 2).map(w => w[0]).join("").toUpperCase();
  const digits = v => String(v || "").replace(/\D/g, "");
  const waNum = v => { let d = digits(v); if (d.startsWith("0")) d = "92" + d.slice(1); return d; };
  const waLink = (phone, text) => `https://wa.me/${waNum(phone)}?text=${encodeURIComponent(text)}`;
  const ago = t => { if (!t) return "never"; const s = (Date.now() - new Date(t)) / 1000; if (s < 60) return "just now"; if (s < 3600) return Math.floor(s / 60) + " min ago"; if (s < 86400) return Math.floor(s / 3600) + " h ago"; if (s < 86400 * 30) return Math.floor(s / 86400) + " d ago"; return new Date(t).toLocaleDateString("en-GB", { day: "numeric", month: "short", year: "numeric" }); };
  const when = t => new Date(t).toLocaleString("en-GB", { day: "numeric", month: "short", hour: "numeric", minute: "2-digit" });
  const todayPK = () => { const d = new Date(Date.now() + (new Date().getTimezoneOffset() + 300) * 60000); return d.toISOString().slice(0, 10); };
  const ICON = {
    wa: '<svg viewBox="0 0 24 24" fill="currentColor"><path d="M12 2a10 10 0 0 0-8.6 15.1L2 22l5-1.3A10 10 0 1 0 12 2zm5.3 14.1c-.2.6-1.3 1.2-1.8 1.2-.5.1-1 .2-3.3-.7-2.8-1.1-4.5-3.9-4.7-4.1-.1-.2-1.1-1.5-1.1-2.9s.7-2 1-2.3c.2-.3.6-.4.8-.4h.6c.2 0 .4 0 .6.5l.8 2c.1.2.1.4 0 .5l-.3.5-.4.5c-.1.1-.3.3-.1.6.2.3.8 1.3 1.7 2.1 1.1 1 2.1 1.3 2.4 1.5.3.1.5.1.7-.1l1-1.2c.2-.3.4-.2.7-.1l1.9.9c.3.1.5.2.5.3.1.2.1.7-.1 1.3z"/></svg>',
    phone: '<svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round" stroke-linejoin="round"><path d="M22 16.9v3a2 2 0 0 1-2.2 2 19.8 19.8 0 0 1-8.6-3.1 19.5 19.5 0 0 1-6-6A19.8 19.8 0 0 1 2.1 4.2 2 2 0 0 1 4.1 2h3a2 2 0 0 1 2 1.7c.1 1 .4 1.9.7 2.8a2 2 0 0 1-.5 2.1L8 9.9a16 16 0 0 0 6 6l1.3-1.3a2 2 0 0 1 2.1-.4c.9.3 1.8.6 2.8.7a2 2 0 0 1 1.7 2z"/></svg>'
  };

  let ME = null;                 // { id, role, name, login_id }
  let CAMPUSES = [];             // every campus (rows)
  let MYCAMPUS = [];             // ids the assistant handles (admin: all)
  /* Sir and the manager run the panel; only Sir sees AI money */
  const isAdmin = () => ME && (ME.role === "admin" || ME.role === "manager");
  const isSir = () => ME && ME.role === "admin";
  const campusName = id => (CAMPUSES.find(c => c.id === id) || {}).name || "Online";

  /* ---------------------------------------------------------------- feedback */
  function toast(text, bad) {
    const t = $("#toast"); t.classList.toggle("bad", !!bad); $("span", t).textContent = text; t.classList.add("on");
    clearTimeout(toast._t); toast._t = setTimeout(() => t.classList.remove("on"), 3200);
  }
  const APREV = {};   /* attendance campus/date before a change, to undo it if Sir cancels */
  function showErr(el, text) {
    el.textContent = text; el.hidden = !text;
    if (text) { el.classList.remove("shake"); void el.offsetWidth; el.classList.add("shake"); }
  }
  /* themed confirm box instead of the browser's grey one. ask({...}) resolves true or false.
     word: the person must type it (e.g. DELETE) before the red button works */
  /* input: { label, placeholder } turns it into a one-line question; it resolves with the typed text (or false) */
  function ask({ title, text = "", ok = "Yes", danger = false, word = "", input = null }) {
    const box = $("#ask"), f = $("#askF"), okB = $("#askOk"), noB = $("#askNo"), w = $("#askW"), inp = $("#askI");
    if (ask._done) ask._done(false);
    $("#askT").textContent = title; $("#askX").textContent = text; $("#askX").hidden = !text;
    btnText(okB, ok); okB.classList.toggle("btn--bad", danger); box.classList.toggle("ask--bad", danger);
    w.hidden = !word && !input; inp.value = ""; okB.disabled = !!word || !!input;
    if (word) { $("label", w).textContent = `Type ${word} to confirm`; inp.placeholder = word; }
    if (input) { $("label", w).textContent = input.label || ""; inp.placeholder = input.placeholder || ""; }
    const back = document.activeElement;
    box.hidden = false; requestAnimationFrame(() => box.classList.add("on"));
    setTimeout(() => (word || input ? inp : danger ? noB : okB).focus({ preventScroll: true }), 40);
    return new Promise(res => {
      const done = v => {
        ask._done = null; box.classList.remove("on"); setTimeout(() => { if (!box.classList.contains("on")) box.hidden = true; }, 220);
        f.onsubmit = noB.onclick = box.onclick = inp.oninput = box.onkeydown = null;
        if (back && back.focus) back.focus({ preventScroll: true });
        res(v);
      };
      ask._done = done;
      inp.oninput = () => { okB.disabled = input ? inp.value.trim().length < 6 : inp.value.trim().toUpperCase() !== word; };
      f.onsubmit = e => { e.preventDefault(); if (!okB.disabled) done(input ? inp.value.trim() : true); };
      noB.onclick = () => done(false);
      box.onclick = e => { if (e.target === box) done(false); };
      box.onkeydown = e => {
        if (e.key === "Escape") { e.preventDefault(); e.stopPropagation(); done(false); }
        if (e.key === "Tab") { const els = [...box.querySelectorAll("input:not([hidden] *),button:not(:disabled)")].filter(x => x.offsetParent);
          const i = els.indexOf(document.activeElement); if (e.shiftKey ? i <= 0 : i === els.length - 1) { e.preventDefault(); els[e.shiftKey ? els.length - 1 : 0].focus(); } }
      };
    });
  }
  function modal(title, html) { $("#mdlT").textContent = title; $("#mdlB").innerHTML = html; $("#mdl").classList.add("on"); return $("#mdlB"); }
  function closeModal() { $("#mdl").classList.remove("on"); if (XOPEN) XOPEN(); }
  /* a locked pop-up (the required 2-step setup) can't be dismissed: finish it or sign out */
  const mdlLocked = () => document.body.classList.contains("mdl-locked");
  $("#mdl").addEventListener("click", e => { if (mdlLocked()) return; if (e.target.id === "mdl" || e.target.closest("[data-close]")) closeModal(); });
  addEventListener("keydown", e => { if (e.key === "Escape") { if (!mdlLocked()) closeModal(); $("#ntf").classList.remove("on"); } });
  const REASON = { name: "Check the name.", phone: "Check the phone number (at least 10 digits).", campus_not_yours: "You can only add students to your own campuses.",
    not_allowed: "You don't have permission for that.", parent_phone: "Add the parent's phone number.", same_phone: "The parent's number must be different from the student's.",
    not_verified: "Create this login from its registration in Queries.", rejected: "This registration was rejected, so no login can be made from it.",
    already_made: "This student already has a login. Refresh the list.", campus_mismatch: "This registration is for another campus. Move it there, or pick the campus it was sent to.", query_gone: "That registration no longer exists.", name_phone: "Name and WhatsApp number are needed.", server: "Something went wrong on the server. Try again." };

  async function fn(name, body) {
    const { data, error } = await sb.functions.invoke(name, { body });
    if (error) { let r = null; try { r = await error.context.json(); } catch (e) {} return r || { ok: false, reason: "server" }; }
    return data;
  }

  /* ---------------------------------------------------------------- open the student portal as Sir (MFM-00)
     Sir, the manager and every TA: one tap opens mohammadfazilmaniya.com/portal already signed in as MFM-00,
     with every syllabus and campus to switch between (admin-users · open_portal, 0082) */
  $("#btnPortal")?.addEventListener("click", async () => {
    const w = window.open("about:blank", "_blank");   // opened now, inside the tap, so it isn't blocked as a pop-up
    const b = $("#btnPortal"); b.disabled = true;
    const x = await fn("admin-users", { action: "open_portal" });
    b.disabled = false;
    if (!x || !x.ok || !x.url) { if (w) w.close(); return toast("Couldn't open the portal. Try again.", 1); }
    if (w) w.location.href = x.url; else location.href = x.url;
  });

  /* ---------------------------------------------------------------- sign in */
  // eye button: show / hide the password while typing (hidden again after every sign-in attempt)
  const showPass = on => {
    const inp = $("#gPass"), eye = $("#gPassEye"); if (!inp || !eye) return;
    inp.type = on ? "text" : "password";
    eye.setAttribute("aria-pressed", on ? "true" : "false");
    eye.setAttribute("aria-label", on ? "Hide password" : "Show password"); eye.title = on ? "Hide password" : "Show password";
  };
  $("#gPassEye")?.addEventListener("click", () => {
    const inp = $("#gPass"), at = inp.selectionStart, end = inp.selectionEnd;
    showPass(inp.type === "password"); inp.focus();
    try { inp.setSelectionRange(at, end); } catch (x) { /* some browsers */ }
  });
  $("#fLogin").addEventListener("submit", async e => {
    showPass(false);
    e.preventDefault();
    const raw = $("#gId").value.trim(), pw = $("#gPass").value, err = $("#gErr"), btn = $("#fLogin .btn");
    if (!raw || !pw) return showErr(err, "Enter your ID and password.");
    const email = raw.includes("@") ? raw.toLowerCase() : raw.toLowerCase().replace(/\s+/g, "") + "@" + C.LOGIN_DOMAIN;
    btn.disabled = true; btnText(btn, "Signing in…"); showErr(err, "");
    const { error } = await sb.auth.signInWithPassword({ email, password: (x => /^mfm-2058-[a-z0-9]{4}-[a-z0-9]{4}$/i.test(x) ? x.toUpperCase() : x.replace(/^mfm-2058-/i, "MFM-2058-"))(String(pw).trim()) });
    btn.disabled = false; btnText(btn, "Sign in");
    if (error) return showErr(err, /invalid/i.test(error.message) ? "That ID and password don't match." : /banned/i.test(error.message) ? "This login has been switched off. Contact Sir Fazil." : error.message);
    $("#gPass").value = "";
    start();
  });
  /* ---------- 2-step sign-in: the 6-digit code from the admin's own authenticator app ---------- */
  async function totpFactor() {
    const { data } = await sb.auth.mfa.listFactors();
    return ((data && data.totp) || []).find(f => f.status === "verified") || null;
  }
  async function verifyCode(factorId, code) {
    const { error } = await sb.auth.mfa.challengeAndVerify({ factorId, code });
    return error ? (/invalid|expired|incorrect/i.test(error.message) ? "That code isn't right. Check the app and try the new one." : /rate|many/i.test(error.message) ? "Too many tries. Wait a minute, then try again." : error.message) : null;
  }
  function codeScreen(on) { $("#fLogin").hidden = on; $("#fCode").hidden = !on; if (on) setTimeout(() => $("#gCode").focus(), 60); }
  $("#gCode").addEventListener("input", e => { e.target.value = e.target.value.replace(/\D/g, "").slice(0, 6); if (e.target.value.length === 6) $("#fCode").requestSubmit(); });
  $("#fCode").addEventListener("submit", async e => {
    e.preventDefault();
    const code = $("#gCode").value.trim(), btn = $("#fCode .btn");
    if (!/^\d{6}$/.test(code)) return showErr($("#gCodeErr"), "Enter the 6 digits from the app.");
    btn.disabled = true; btnText(btn, "Checking…");
    const f = await totpFactor(); const bad = f ? await verifyCode(f.id, code) : "No authenticator found for this login.";
    btn.disabled = false; btnText(btn, "Verify"); $("#gCode").value = "";
    if (bad) return showErr($("#gCodeErr"), bad);
    showErr($("#gCodeErr"), ""); codeScreen(false); start();
  });
  $("#gCodeOut").addEventListener("click", async () => { await sb.auth.signOut(); location.reload(); });
  $("#btnOut").addEventListener("click", async () => { await sb.auth.signOut(); location.reload(); });
  /* reload the whole panel, picking up the newest version; asks first if attendance isn't saved */
  $("#btnReload").addEventListener("click", async () => {
    const btn = $("#btnReload");
    if (!$("#aSave").hidden && !(await ask({ title: "Reload without saving?", text: "You've marked attendance that isn't saved yet.", ok: "Reload anyway", danger: true }))) return;
    btn.classList.add("spin"); btn.disabled = true;
    try { const reg = await navigator.serviceWorker?.getRegistration(); await Promise.race([reg?.update(), new Promise(r => setTimeout(r, 1500))]); } catch (e) {}
    location.reload();
  });

  /* ---------------------------------------------------------------- theme */
  /* ---------- the site's light / dark switch (floating, bottom-left); the new theme opens as a circle ---------- */
  const root = document.documentElement, reduceMotion = matchMedia("(prefers-reduced-motion: reduce)").matches;
  const dock = document.createElement("div");
  dock.className = "dock"; dock.setAttribute("role", "group"); dock.setAttribute("aria-label", "Display");
  dock.innerHTML = `<button type="button" class="tpill" role="switch" aria-checked="false" aria-label="Dark mode">
      <span class="tpill-lab tpill-l">Light<br>mode</span><span class="tpill-lab tpill-d">Dark<br>mode</span>
      <span class="tpill-k" aria-hidden="true">
        <svg class="tpill-sun" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="1.9" stroke-linecap="round"><circle cx="12" cy="12" r="4.4"/><path d="M12 2.6v2.4M12 19v2.4M4.2 4.2l1.7 1.7M18.1 18.1l1.7 1.7M2.6 12H5M19 12h2.4M4.2 19.8l1.7-1.7M18.1 5.9l1.7-1.7"/></svg>
        <svg class="tpill-moon" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="1.9" stroke-linecap="round" stroke-linejoin="round"><path d="M20.5 14.2A8.6 8.6 0 1 1 10.4 3.6a6.8 6.8 0 0 0 10.1 10.6z"/><path d="M16.6 4.4l.5 1.3 1.3.5-1.3.5-.5 1.3-.5-1.3-1.3-.5 1.3-.5z"/></svg>
      </span></button>`;
  document.body.appendChild(dock);
  const tpill = dock.querySelector(".tpill");
  const syncTheme = () => { const d = root.getAttribute("data-theme") === "dark"; tpill.setAttribute("aria-checked", d); const m = document.querySelector('meta[name="theme-color"]'); if (m) m.setAttribute("content", d ? "#0D1310" : "#F7F7F2"); };
  function setTheme(t, from) {
    try { localStorage.setItem("mfm-admin-theme", t); } catch (e) {}
    const apply = () => { root.setAttribute("data-theme", t); syncTheme(); };
    if (!document.startViewTransition || reduceMotion || !from) return apply();
    const r = from.getBoundingClientRect(), x = r.left + r.width / 2, y = r.top + r.height / 2;
    const end = Math.hypot(Math.max(x, innerWidth - x), Math.max(y, innerHeight - y));
    const vt = document.startViewTransition(apply);
    vt.ready.then(() => root.animate({ clipPath: [`circle(0px at ${x}px ${y}px)`, `circle(${end}px at ${x}px ${y}px)`] }, { duration: 700, easing: "cubic-bezier(.65,0,.35,1)", pseudoElement: "::view-transition-new(root)" })).catch(() => {});
  }
  tpill.addEventListener("click", () => setTheme(root.getAttribute("data-theme") === "dark" ? "light" : "dark", tpill.querySelector(".tpill-k")));
  syncTheme(); requestAnimationFrame(() => requestAnimationFrame(() => dock.classList.add("in")));
  if (matchMedia("(max-width:899px)").matches) {     /* on phones it steps aside while scrolling down */
    let lastY = scrollY;
    addEventListener("scroll", () => { const y = scrollY, d = y - lastY; if (Math.abs(d) < 6) return; dock.classList.toggle("away", d > 0 && y > 200); lastY = y; }, { passive: true });
  }

  /* ---------- the site's motion buttons: rolling label, sliding arrow, colour flood ---------- */
  const ARROW = '<svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2.4" stroke-linecap="round" stroke-linejoin="round"><path d="M5 12h14M13 6l6 6-6 6"/></svg>';
  function enhanceBtn(b) {
    if (b.classList.contains("btn-x") || b.hasAttribute("data-plain")) return;
    const svg = b.querySelector("svg"), label = b.textContent.trim().replace(/\s+/g, " ");
    if (!label) return;
    const icon = svg ? svg.outerHTML : ARROW, e = esc(label);
    b.innerHTML = `<span class="btn-l"><span>${e}</span><span aria-hidden="true">${e}</span></span><span class="btn-fill" aria-hidden="true"></span><span class="btn-i" aria-hidden="true">${icon}${icon}</span>`;
    b.classList.add("btn-x");
  }
  /* change a button's words without losing the motion */
  /* Analytics is split into tabs, so Sir sees one part at a time */
  function anTab(k) {
    if (!$("#anTabs")) return;
    const ok = ["overview", "activity", "ai", "cost", "asg", "parents", "queries", "shop", "notify"].includes(k) ? k : "overview";
    $$('[data-pane="insights"] > [data-tab]').forEach(el => el.classList.toggle("tab-off", el.dataset.tab !== ok));
    const bar = $(".ad__bar"); if (bar) document.documentElement.style.setProperty("--barH", bar.offsetHeight + "px");
    $$("#anTabs [data-tab]").forEach(b => { const on = b.dataset.tab === ok; b.classList.toggle("on", on); b.setAttribute("aria-selected", on ? "true" : "false"); b.tabIndex = on ? 0 : -1; });
    if (isAdmin()) try { localStorage.setItem("mfm-an-tab", ok); } catch (e) {}
    if (ok === "activity" && document.body.dataset.tab === "insights") loadAct();
    if (ok === "asg") asgLoad($('[data-pane="insights"] [data-asg]'));
    if (ok === "shop") loadShop();
    if (ok === "notify") loadBc();
  }
  addEventListener("resize", () => { const bar = $(".ad__bar"); if (bar) document.documentElement.style.setProperty("--barH", bar.offsetHeight + "px"); });
  /* the same tabs on Papers, Students, Lectures, Crash course and Assistants: one section at a time, remembered per page.
     A tab whose cards are hidden for this person (e.g. Mocks for a TA) hides itself. */
  const pgNav = pane => $(`[data-pane="${pane}"] > .pg-tabs`);
  function pgTab(pane, k, save = true) {
    const nav = pgNav(pane); if (!nav) return;
    pgSync(nav);
    const btns = $$("[data-tab]", nav).filter(b => !b.hidden);
    const ok = btns.some(b => b.dataset.tab === k) ? k : (btns[0] && btns[0].dataset.tab);
    $$(`[data-pane="${pane}"] > [data-tab]`).forEach(el => el.classList.toggle("tab-off", el.dataset.tab !== ok));
    $$("[data-tab]", nav).forEach(b => { const on = b.dataset.tab === ok; b.classList.toggle("on", on); b.setAttribute("aria-selected", on ? "true" : "false"); b.tabIndex = on ? 0 : -1; });
    nav.dataset.on = ok || "";
    if (ok === "asg") asgLoad($(`[data-pane="${pane}"] [data-asg]`));
    if (ok === "merges" && ME) window.MFM_MERGE && MFM_MERGE.load({ sb, esc, toast, ask, admin: isAdmin() });
    if (save && ok) try { localStorage.setItem("mfm-tab-" + pane, ok); } catch (e) {}
  }
  function pgSync(nav) {
    const pane = nav.dataset.tabs;
    // only touch an attribute when it really changes, or the watcher below would wake itself up forever
    $$("[data-tab]", nav).forEach(b => { const t = $$(`[data-pane="${pane}"] > [data-tab="${b.dataset.tab}"]`), h = !t.length || t.every(x => x.hidden); if (b.hidden !== h) b.hidden = h; });
    const nh = $$("[data-tab]", nav).filter(b => !b.hidden).length < 2; if (nav.hidden !== nh) nav.hidden = nh;
  }
  // show the tab that holds an element (used when an Edit button fills a form on another tab)
  function showTabOf(el) { const card = el && el.closest(".pane > [data-tab]"), pane = card && card.closest(".pane"); if (card && pgNav(pane.dataset.pane)) pgTab(pane.dataset.pane, card.dataset.tab); }
  document.addEventListener("click", e => { const b = e.target.closest(".pg-tabs [data-tab]"); if (!b) return; pgTab(b.closest(".pg-tabs").dataset.tabs, b.dataset.tab); window.scrollTo({ top: 0, behavior: "smooth" }); });
  document.addEventListener("keydown", e => { const b = e.target.closest && e.target.closest(".pg-tabs [data-tab]"); if (!b || !["ArrowLeft", "ArrowRight"].includes(e.key)) return;
    const nav = b.closest(".pg-tabs"), all = $$("[data-tab]", nav).filter(x => !x.hidden), i = all.indexOf(b), n = all[(i + (e.key === "ArrowRight" ? 1 : all.length - 1)) % all.length];
    pgTab(nav.dataset.tabs, n.dataset.tab); n.focus(); });
  // cards that appear or disappear later (the TA card once papers are sent) update their tab
  $$(".pg-tabs").forEach(nav => new MutationObserver(ms => { if (ms.every(m => nav.contains(m.target))) return; const was = nav.dataset.on; pgSync(nav); const b = $(`[data-tab="${was}"]`, nav); if (!b || b.hidden) pgTab(nav.dataset.tabs, was, false); })
    .observe(nav.closest(".pane"), { attributes: true, attributeFilter: ["hidden"], subtree: true }));
  document.addEventListener("click", e => { const b = e.target.closest("#anTabs [data-tab]"); if (!b) return; anTab(b.dataset.tab); window.scrollTo({ top: 0, behavior: "smooth" }); });
  document.addEventListener("keydown", e => { const b = e.target.closest && e.target.closest("#anTabs [data-tab]"); if (!b || !["ArrowLeft", "ArrowRight"].includes(e.key)) return;
    const all = $$("#anTabs [data-tab]"), i = all.indexOf(b), n = all[(i + (e.key === "ArrowRight" ? 1 : all.length - 1)) % all.length]; anTab(n.dataset.tab); n.focus(); });
  function btnText(b, t) { const l = b.querySelectorAll(".btn-l > span"); if (l.length) l.forEach(x => { x.textContent = t; }); else b.textContent = t; }
  document.querySelectorAll(".btn").forEach(enhanceBtn);
  new MutationObserver(ms => ms.forEach(m => m.addedNodes.forEach(n => {
    if (n.nodeType !== 1) return;
    if (n.classList.contains("btn")) enhanceBtn(n);
    n.querySelectorAll && n.querySelectorAll(".btn").forEach(enhanceBtn);
  }))).observe(document.body, { childList: true, subtree: true });

  /* ---------- themed dropdowns (same as the website): the real <select> stays for the code, a styled list sits on top ---------- */
  const CHEV = '<svg viewBox="0 0 12 8" fill="none" stroke="currentColor" stroke-width="2"><path d="M1 1l5 5 5-5"/></svg>';
  const sheetMode = () => matchMedia("(max-width:640px)").matches;
  let XOPEN = null;
  function enhanceSelect(sel) {
    if (sel._x || sel.multiple || sel.hasAttribute("data-native")) return;
    const wrap = document.createElement("div");
    wrap.className = "xsel" + (sel.closest(".filters,.card__h,.sp") || sel.classList.contains("mini") ? " xsel--sm" : "");
    sel.parentNode.insertBefore(wrap, sel); wrap.appendChild(sel); sel.tabIndex = -1; sel.setAttribute("aria-hidden", "true");
    const btn = document.createElement("button"); btn.type = "button"; btn.className = "xsel-btn"; btn.setAttribute("aria-haspopup", "listbox"); btn.setAttribute("aria-expanded", "false");
    const lb = sel.id && document.querySelector(`label[for="${sel.id}"]`);
    if (lb) { lb.id = lb.id || sel.id + "-lb"; btn.setAttribute("aria-labelledby", lb.id + " " + sel.id + "-v"); lb.addEventListener("click", e => { e.preventDefault(); btn.focus(); }); }
    else if (sel.getAttribute("aria-label")) btn.setAttribute("aria-label", sel.getAttribute("aria-label"));
    const list = document.createElement("ul"); list.className = "xsel-list"; list.setAttribute("role", "listbox"); list.tabIndex = -1;
    wrap.append(btn); let act = -1, shade = null;
    const label = () => lb ? lb.textContent.replace("*", "").trim() : (sel.options[0] && sel.options[0].value === "" ? sel.options[0].textContent : "Choose one");
    function build() {
      list.innerHTML = [...sel.options].map((o, i) => `<li role="option" data-i="${i}" style="--k:${Math.min(i, 12)}"${o.disabled ? " aria-disabled=\"true\"" : ""}><span>${esc(o.textContent)}</span><i class="xsel-tick" aria-hidden="true"></i></li>`).join("");
      sync();
    }
    function sync() {
      const o = sel.options[sel.selectedIndex];
      btn.innerHTML = `<span${sel.id ? ` id="${sel.id}-v"` : ""} class="${!o || (o.value === "" && !sel.closest(".filters,.card__h")) ? "ph" : ""}">${o ? esc(o.textContent) : "&nbsp;"}</span>${CHEV}`;
      list.querySelectorAll("li").forEach((li, i) => li.setAttribute("aria-selected", i === sel.selectedIndex ? "true" : "false"));
      btn.disabled = sel.disabled; wrap.hidden = sel.hidden;
    }
    /* code that sets select.value directly still updates the button */
    const P = HTMLSelectElement.prototype;
    for (const k of ["value", "selectedIndex"]) {
      const d = Object.getOwnPropertyDescriptor(P, k);
      Object.defineProperty(sel, k, { configurable: true, get() { return d.get.call(this); }, set(v) { d.set.call(this, v); sync(); } });
    }
    function place() {
      if (list.classList.contains("is-sheet")) return;
      const r = btn.getBoundingClientRect(), up = innerHeight - r.bottom < 280 && r.top > innerHeight - r.bottom;
      list.classList.toggle("up", up);
      list.style.left = Math.max(8, Math.min(r.left, innerWidth - Math.max(r.width, 200) - 8)) + "px";
      list.style.minWidth = r.width + "px"; list.style.maxWidth = Math.max(r.width, Math.min(360, innerWidth - 16)) + "px";
      list.style.top = up ? "auto" : (r.bottom + 8) + "px"; list.style.bottom = up ? (innerHeight - r.top + 8) + "px" : "auto";
      list.style.maxHeight = Math.max(160, Math.min(320, (up ? r.top : innerHeight - r.bottom) - 24)) + "px";
    }
    function open() {
      if (XOPEN && XOPEN !== close) XOPEN();
      build(); document.body.appendChild(list);
      const sh = sheetMode(); list.classList.toggle("is-sheet", sh); list.style.cssText = "";
      if (sh) {
        list.dataset.title = label();
        shade = document.createElement("div"); shade.className = "xsel-shade"; document.body.appendChild(shade);
        shade.addEventListener("click", e => { e.stopPropagation(); close(); });
        requestAnimationFrame(() => shade && shade.classList.add("on"));
        document.documentElement.classList.add("xsel-lock");
      } else place();
      requestAnimationFrame(() => list.classList.add("show"));
      wrap.classList.add("open"); btn.setAttribute("aria-expanded", "true"); act = Math.max(0, sel.selectedIndex); mark();
      XOPEN = close;
    }
    function close(focus) {
      if (!wrap.classList.contains("open")) return;
      wrap.classList.remove("open"); btn.setAttribute("aria-expanded", "false"); list.classList.remove("show");
      setTimeout(() => { if (!wrap.classList.contains("open")) list.remove(); }, 320);
      if (shade) { const sh = shade; shade = null; sh.classList.remove("on"); setTimeout(() => sh.remove(), 300); document.documentElement.classList.remove("xsel-lock"); }
      if (XOPEN === close) XOPEN = null;
      if (focus) btn.focus({ preventScroll: true });
    }
    sel._xplace = place;
    function mark() { list.querySelectorAll("li").forEach((li, i) => li.classList.toggle("act", i === act)); const c = list.children[act]; if (c) c.scrollIntoView({ block: "nearest" }); }
    function pick(i) {
      const o = sel.options[i]; if (!o || o.disabled) return;
      const changed = i !== sel.selectedIndex; sel.selectedIndex = i;
      if (changed) { sel.dispatchEvent(new Event("input", { bubbles: true })); sel.dispatchEvent(new Event("change", { bubbles: true })); }
      close(true);
    }
    btn.addEventListener("click", e => { e.stopPropagation(); wrap.classList.contains("open") ? close() : open(); });
    list.addEventListener("click", e => { const li = e.target.closest("li"); e.stopPropagation(); if (li) pick(+li.dataset.i); });
    btn.addEventListener("keydown", e => {
      const isOpen = wrap.classList.contains("open");
      if (["ArrowDown", "ArrowUp", "Enter", " "].includes(e.key) && !isOpen) { e.preventDefault(); open(); return; }
      if (!isOpen) return;
      if (e.key === "ArrowDown") { e.preventDefault(); act = Math.min(act + 1, sel.options.length - 1); mark(); }
      else if (e.key === "ArrowUp") { e.preventDefault(); act = Math.max(act - 1, 0); mark(); }
      else if (e.key === "Enter" || e.key === " ") { e.preventDefault(); pick(act); }
      else if (e.key === "Escape") { e.preventDefault(); e.stopPropagation(); close(true); }
      else if (e.key === "Tab") close();
      else if (e.key.length === 1) { const k = e.key.toLowerCase(), n = [...sel.options].findIndex((o, i) => i > act && o.textContent.toLowerCase().startsWith(k)); if (n > -1) { act = n; mark(); } }
    });
    new MutationObserver(() => wrap.classList.contains("open") ? build() : sync()).observe(sel, { childList: true, subtree: true, characterData: true });
    new MutationObserver(sync).observe(sel, { attributes: true, attributeFilter: ["hidden", "disabled"] });
    sel.addEventListener("change", sync);
    if (sel.form) sel.form.addEventListener("reset", () => setTimeout(sync, 0));
    sel._x = { sync, close }; sync();
  }
  document.addEventListener("click", () => XOPEN && XOPEN());
  addEventListener("resize", () => XOPEN && !sheetMode() && XOPEN());
  document.addEventListener("scroll", e => { if (!XOPEN || (e.target.closest && e.target.closest(".xsel-list"))) return; const o = $(".xsel.open select"); o && o._xplace && o._xplace(); }, { capture: true, passive: true });
  /* ---------- pop-up scrollbars (same as the website): a slim floating ember thumb inside the rounded panel ---------- */
  function glideBar(box, host) {
    if (box._glide) return; box._glide = 1; box.classList.add("sb-own");
    const rail = document.createElement("div"); rail.className = "sb-rail none"; rail.setAttribute("aria-hidden", "true");
    rail.innerHTML = '<i class="sb-thumb"></i>'; host.appendChild(rail);
    const th = rail.firstChild; let tH = 0, hideT = 0, raf = 0;
    function update() {
      const H = box.scrollHeight, h = box.clientHeight, need = H > h + 2;
      rail.classList.toggle("none", !need); if (!need) return;
      const rh = rail.clientHeight; tH = Math.max(40, Math.round(rh * h / H));
      th.style.height = tH + "px"; th.style.transform = `translateY(${Math.round((rh - tH) * box.scrollTop / (H - h))}px)`;
    }
    function place() {
      if (!box.offsetHeight) return;
      const r = box.getBoundingClientRect(), m = host.getBoundingClientRect(), inset = Math.min(24, r.height / 5);
      rail.style.top = (r.top - m.top + inset) + "px"; rail.style.height = (r.height - inset * 2) + "px"; rail.style.left = (r.right - m.left - 14) + "px";
      update();
    }
    const soon = () => { cancelAnimationFrame(raf); raf = requestAnimationFrame(place); };
    const wake = () => { rail.classList.add("act"); clearTimeout(hideT); hideT = setTimeout(() => rail.classList.remove("act"), 1100); };
    box.addEventListener("scroll", () => { update(); wake(); }, { passive: true });
    box.addEventListener("pointerenter", () => rail.classList.add("near"));
    box.addEventListener("pointerleave", () => rail.classList.remove("near"));
    if (window.ResizeObserver) new ResizeObserver(soon).observe(box);
    new MutationObserver(soon).observe(box, { childList: true, subtree: true, attributes: true, attributeFilter: ["hidden", "class"] });
    new MutationObserver(() => setTimeout(soon, 320)).observe(host, { attributes: true, attributeFilter: ["class"] });
    addEventListener("resize", soon);
    th.addEventListener("pointerdown", e => {
      e.preventDefault(); e.stopPropagation(); th.setPointerCapture(e.pointerId); rail.classList.add("drag");
      const y0 = e.clientY, s0 = box.scrollTop, k = (box.scrollHeight - box.clientHeight) / Math.max(1, rail.clientHeight - tH);
      const mv = ev => { box.scrollTop = s0 + (ev.clientY - y0) * k; };
      const up = () => { rail.classList.remove("drag"); th.removeEventListener("pointermove", mv); th.removeEventListener("pointerup", up); th.removeEventListener("pointercancel", up); };
      th.addEventListener("pointermove", mv); th.addEventListener("pointerup", up); th.addEventListener("pointercancel", up);
    });
    rail.addEventListener("pointerdown", e => {
      if (e.target === th) return; e.preventDefault(); e.stopPropagation();
      const below = e.clientY > th.getBoundingClientRect().top;
      box.scrollBy({ top: (below ? 1 : -1) * box.clientHeight * 0.85, behavior: matchMedia("(prefers-reduced-motion:reduce)").matches ? "auto" : "smooth" });
    });
    soon();
  }
  glideBar($(".mdl__b"), $("#mdl"));
  document.querySelectorAll("select").forEach(enhanceSelect);
  new MutationObserver(ms => ms.forEach(m => m.addedNodes.forEach(n => {
    if (n.nodeType !== 1) return;
    if (n.tagName === "SELECT") enhanceSelect(n); else if (n.querySelectorAll) n.querySelectorAll("select").forEach(enhanceSelect);
  }))).observe(document.body, { childList: true, subtree: true });

  /* ---------------------------------------------------------------- start */
  async function start() {
    const { data: { session } } = await sb.auth.getSession();
    if (!session) { $("#gate").hidden = false; $("#app").hidden = true; return; }
    const { data: aal } = await sb.auth.mfa.getAuthenticatorAssuranceLevel();
    if (aal && aal.nextLevel === "aal2" && aal.currentLevel !== "aal2") { $("#gate").hidden = false; $("#app").hidden = true; return codeScreen(true); }
    codeScreen(false);
    const { data: me, error } = await sb.rpc("touch_session");
    if (!error && me && me.code_needed) { $("#gate").hidden = false; $("#app").hidden = true; return codeScreen(true); }
    /* 2-step sign-in is required for Sir and every TA: no authenticator yet, so set one up before the panel opens */
    if (!error && me && me.setup_needed && me.status === "active") { $("#gate").hidden = false; $("#app").hidden = true; $("#fLogin").hidden = true; return setup2fa(true, me.name, me.role); }
    if (error || !me || !me.ok || !["admin", "manager", "assistant"].includes(me.role) || me.status !== "active") {
      await sb.auth.signOut();
      $("#gate").hidden = false; $("#app").hidden = true;
      return showErr($("#gErr"), me && ["student", "parent"].includes(me.role) ? "This panel is for Sir Fazil and his assistants. Students and parents sign in on mohammadfazilmaniya.com." : "This login can't open the panel.");
    }
    ME = { id: session.user.id, role: me.role, name: me.name, login_id: me.login_id };
    $("#gate").hidden = true; $("#app").hidden = false;
    $("#whoAmI").textContent = ME.login_id;
    $("#whoRole").textContent = isAdmin() ? "Teacher portal" : "Assistant panel";
    document.body.classList.toggle("is-admin", isAdmin());
    $$("[data-admin]").forEach(el => { el.hidden = !isAdmin(); });
    $$("[data-sir]").forEach(el => { if (!isSir()) el.hidden = true; });
    document.body.classList.toggle("is-manager", !isSir() && isAdmin());
    /* Sir and assistants who review papers can upload tests (assistants: their own campuses only) */
    CAN_UP = isAdmin(); if (!CAN_UP) { const { data: cu } = await sb.rpc("can_upload_tests"); CAN_UP = !!cu; }
    $$("[data-upload]").forEach(el => { el.hidden = !CAN_UP; });
    if (!isAdmin()) { $("#pOwn").textContent = "Upload one test"; }
    if (CAN_UP) setTimeout(loadClasses, 0);
    anTab(isAdmin() ? (localStorage.getItem("mfm-an-tab") || "overview") : "queries");
    $$(".pg-tabs").forEach(nav => { let k = null; try { k = localStorage.getItem("mfm-tab-" + nav.dataset.tabs); } catch (e) {} pgTab(nav.dataset.tabs, k || $("[data-tab]", nav).dataset.tab, false); });

    const { data: cs } = await sb.from("campuses").select("*").order("sort");
    CAMPUSES = cs || [];
    if (isAdmin()) MYCAMPUS = CAMPUSES.map(c => c.id);
    else { const { data: ac } = await sb.from("assistant_campuses").select("campus_id").eq("assistant_id", ME.id); MYCAMPUS = (ac || []).map(r => r.campus_id); }
    fillCampusSelects();
    buildTabs(); startTodo();
    window.MFM_LIVE && MFM_LIVE.peek({ sb, esc, toast, ask, admin: isAdmin(), campuses: CAMPUSES, me: ME });
    loadStats();
    initNotifications();
    initInstall();
    setInterval(() => sb.rpc("touch_session"), 10 * 60 * 1000);
    idleLock();
  }
  /* signed out after 30 minutes with no taps or typing, so a phone left open can't be used */
  function idleLock() {
    if (idleLock.on) return; idleLock.on = true;
    let last = Date.now(); const poke = () => { last = Date.now(); };
    ["pointerdown", "keydown", "scroll", "touchstart"].forEach(ev => addEventListener(ev, poke, { passive: true, capture: true }));
    setInterval(async () => {
      if (Date.now() - last < 30 * 60 * 1000) return;
      await sb.auth.signOut(); try { sessionStorage.setItem("mfm-idle", "1"); } catch (e) {} location.reload();
    }, 30 * 1000);
  }
  try { if (sessionStorage.getItem("mfm-idle")) { sessionStorage.removeItem("mfm-idle"); setTimeout(() => showErr($("#gErr"), "You were signed out after 30 minutes without use. Sign in again."), 300); } } catch (e) {}

  /* campus types, in the order they show: academies people walk into, schools, online academies, Sir's own online class, crash course */
  const KIND = [["evening", "Campuses", "Academies, in person"], ["school", "Schools", "Morning classes"], ["online", "Online academies", "Online classes"],
    ["direct", "Online with Sir", "Directly with Sir Fazil"], ["crash", "Crash course", ""]];
  const KIND_NAME = Object.fromEntries(KIND.map(k => [k[0], k[1]]));
  function grouped(list) {
    return KIND.map(([k, label]) => { const g = list.filter(c => c.kind === k).sort((a, b) => a.sort - b.sort); if (!g.length) return "";
      return `<optgroup label="${esc(label)}">${g.map(c => `<option value="${c.id}">${esc(c.name)}</option>`).join("")}</optgroup>`; }).join("")
      + (list.some(c => !KIND_NAME[c.kind]) ? `<optgroup label="Other">${list.filter(c => !KIND_NAME[c.kind]).map(c => `<option value="${c.id}">${esc(c.name)}</option>`).join("")}</optgroup>` : "");
  }
  /* Queries: one tap to see only campuses, only online, etc. Counts are open queries; the campus menu narrows to that type */
  let QTYPE = ""; try { QTYPE = localStorage.getItem("mfm-qtype") || ""; } catch (e) {}
  function buildQType(counts) {
    const box = $("#qType"); if (!box) return;
    const mine = CAMPUSES.filter(c => MYCAMPUS.includes(c.id) && c.active);
    const kinds = KIND.filter(([k]) => mine.some(c => c.kind === k));
    if (kinds.length < 2 && !isAdmin()) { box.hidden = true; QTYPE = ""; return; }
    box.hidden = false;
    const n = k => counts ? (counts[k] || 0) : null;
    const chip = (k, label, sub) => `<button type="button" class="qt${QTYPE === k ? " on" : ""}" data-qt="${k}"><b>${esc(label)}${n(k || "_all") != null ? `<i>${n(k || "_all")}</i>` : ""}</b>${sub ? `<small>${esc(sub)}</small>` : ""}</button>`;
    box.innerHTML = chip("", "All", isAdmin() ? "Every campus" : "My campuses") + kinds.map(([k, l, sub]) => chip(k, l, sub)).join("")
      + (isAdmin() ? chip("none", "No campus", "Left blank on the form") : "");
    const sel = $("#qCampus"), was = sel.value, list = QTYPE && QTYPE !== "none" ? mine.filter(c => c.kind === QTYPE) : mine;
    sel.innerHTML = `<option value="">${QTYPE && QTYPE !== "none" ? "All " + esc(KIND_NAME[QTYPE].toLowerCase()) : `All ${isAdmin() ? "" : "my "}campuses`}</option>` + grouped(list);
    sel.hidden = QTYPE === "none";
    if (list.some(c => c.id === was)) sel.value = was;
  }
  async function qTypeCounts() {
    const mine = CAMPUSES.filter(c => MYCAMPUS.includes(c.id));
    const { data } = await sb.from("queries").select("campus_id").in("status", ["new", "contacted"]).limit(2000);
    const out = { _all: 0, none: 0 };
    (data || []).forEach(r => { const c = mine.find(x => x.id === r.campus_id); if (!r.campus_id) { out.none++; if (isAdmin()) out._all++; return; } if (!c) return; out._all++; out[c.kind] = (out[c.kind] || 0) + 1; });
    QT_COUNTS = out; buildQType(out);
  }
  $("#qType")?.addEventListener("click", e => {
    const b = e.target.closest("[data-qt]"); if (!b) return;
    QTYPE = b.dataset.qt; try { localStorage.setItem("mfm-qtype", QTYPE); } catch (er) {}
    $("#qCampus").value = ""; buildQType(QT_COUNTS); LOAD.queries();
  });
  let QT_COUNTS = null;
  function fillCampusSelects() {
    const mine = CAMPUSES.filter(c => MYCAMPUS.includes(c.id) && c.active);
    const opts = list => list.map(c => `<option value="${c.id}">${esc(c.name)}</option>`).join("");
    $("#sCampus").innerHTML = opts(mine);
    /* attendance: physical campuses first, online last; remembers the campus you last marked */
    const order = { evening: 0, school: 1, online: 2, direct: 3 };
    $("#aCampus").innerHTML = opts(mine.filter(c => c.kind !== "crash").sort((a, b) => (order[a.kind] - order[b.kind]) || a.sort - b.sort));
    try { const last = localStorage.getItem("mfm-att-campus"); if (last && mine.some(c => c.id === last)) $("#aCampus").value = last; } catch (e) {}
    ["#qCampus", "#stCampus", "#pCampus"].forEach(s => { $(s).innerHTML = `<option value="">All ${isAdmin() ? "" : "my "}campuses</option>` + grouped(mine); });
    buildQType();
  }

  /* ---------------------------------------------------------------- tabs */
  const TABS_ADMIN = [["home", "Overview"], ["insights", "Analytics"], ["queries", "Queries"], ["reviews", "Reviews"], ["students", "Students"], ["attendance", "Attendance"], ["papers", "Papers"], ["lectures", "Lectures"], ["live", "Live"], ["crash", "Crash & workshops"], ["team", "Assistants"], ["campuses", "Campuses"], ["log", "Activity"]];
  const TABS_TA = [["home", "Overview"], ["queries", "Queries"], ["students", "Students"], ["attendance", "Attendance"], ["papers", "Papers"], ["live", "Live"], ["engage", "Student activity"], ["crash", "Workshop passes"], ["campuses", "Campuses"]];
  const LOADED = {};
  function buildTabs() {
    if (isAdmin() && $("#actCard")) { const an = $('[data-pane="insights"]'), q = $('[data-pane="insights"] > [data-tab="ai"]'); an.insertBefore($("#actCard"), q || null); }
    const tabs = isAdmin() ? TABS_ADMIN : TABS_TA;
    $("#tabs").innerHTML = tabs.map(([k, t]) => `<button type="button" data-tab="${k}">${t}<span class="cnt" data-cnt="${k}" hidden></span></button>`).join("");
    $("#tabs").addEventListener("click", e => { const b = e.target.closest("[data-tab]"); if (b) go(b.dataset.tab); });
    document.addEventListener("click", e => { const g = e.target.closest("[data-go]"); if (g) { e.preventDefault(); go(g.dataset.go); } });
    const want = (location.hash || "").slice(1);
    go(tabs.some(t => t[0] === want) ? want : "home", true);
    addEventListener("hashchange", () => { const h = location.hash.slice(1); if (tabs.some(t => t[0] === h)) go(h, true); });
  }
  function go(tab, fromHash) {
    $$("#tabs [data-tab]").forEach(b => b.classList.toggle("on", b.dataset.tab === tab));
    $$(".pane").forEach(p => p.classList.toggle("on", p.dataset.pane === tab));
    document.body.dataset.tab = tab;   /* phones show the number tiles on Overview only */
    if (!fromHash) history.replaceState(null, "", "#" + tab);
    const b = $(`#tabs [data-tab="${tab}"]`); if (b) b.scrollIntoView({ block: "nearest", inline: "center", behavior: "smooth" });
    LOAD[tab] && LOAD[tab](!LOADED[tab]); LOADED[tab] = true;
  }
  function badge(tab, n, title) { const c = $(`[data-cnt="${tab}"]`); if (c) { c.textContent = n > 99 ? "99+" : n; c.hidden = !n; if (title) c.title = title; c.closest("button").classList.toggle("has-n", !!n); } }
  const skel = n => Array.from({ length: n }, () => '<div class="skel"></div>').join("");

  /* ---------------------------------------------------------------- stats */
  async function loadStats() {
    const { data: s } = await sb.rpc("dashboard_stats");
    if (!s) return;
    const tiles = isAdmin()
      ? [["students", "Students"], ["open_queries", "Open queries", 1], ["papers_waiting", "Tests to approve", 1], ["assistants", "Assistants"], ["signed_in_7d", "Signed in this week"], ["absent_today", "Absent today", 1]]
      : [["students", "My students"], ["to_verify", "To check on roster", 1], ["open_queries", "Open queries", 1], ["papers_waiting", "Tests to approve", 1], ["absent_today", "Absent today", 1]];
    $("#statHost").innerHTML = tiles.map(([k, t, w]) => `<button class="stat${w && s[k] ? " stat--warn" : ""}" type="button" data-go="${{ to_verify: "queries", open_queries: "queries", papers_waiting: "papers", absent_today: "attendance", assistants: "team" }[k] || "students"}"><b>${s[k] ?? 0}</b><span>${t}</span></button>`).join("");
    refreshTodo();
  }

  /* ---------------------------------------------------------------- what needs doing: a red count on every tab
     (and sub-tab) with work waiting, in the window title and on the installed app's icon. Refreshed every 30
     seconds, when the panel comes back into view, when a notification arrives and after every action. */
  let TODO_T = null, TODO_BUSY = false;
  function subBadge(pane, tab, n, title) {
    const b = $(`[data-tabs="${pane}"] [data-tab="${tab}"], [data-pane="${pane}"] .an-tabs [data-tab="${tab}"]`); if (!b) return;
    let c = b.querySelector(".an-tabs__n"); if (!c) { c = document.createElement("b"); c.className = "an-tabs__n"; c.hidden = true; b.appendChild(c); }
    c.textContent = n > 99 ? "99+" : n; c.hidden = !n; if (title) c.title = title;
  }
  async function refreshTodo() {
    if (TODO_BUSY) return; TODO_BUSY = true;
    try {
      const { data: t } = await sb.rpc("staff_todo"); if (!t || t.queries == null) return;
      const papers = (t.approve || 0) + (t.gate || 0) + (t.held || 0);
      const tip = [t.approve ? `${t.approve} checked by AI, to approve` : "", t.gate ? `${t.gate} waiting for "Send to AI?"` : "", t.held ? `${t.held} approved, waiting to be released` : ""].filter(Boolean).join(" · ");
      badge("queries", t.queries || 0, t.slips ? `${t.queries} open · ${t.slips} fee ${t.slips === 1 ? "slip" : "slips"} to check` : `${t.queries} open`);
      badge("papers", papers, tip); badge("reviews", t.reviews || 0, `${t.reviews} ${t.reviews === 1 ? "review" : "reviews"} to approve`);
      badge("insights", t.requests || 0, `${t.requests} ${t.requests === 1 ? "student is" : "students are"} asking for more checks`);
      subBadge("papers", "approve", papers, tip);
      subBadge("insights", "ai", t.requests || 0);
      const all = (t.queries || 0) + papers + (t.reviews || 0) + (t.requests || 0);
      document.title = (all ? `(${all > 99 ? "99+" : all}) ` : "") + document.title.replace(/^\(\d+\+?\) /, "");
      try { if (navigator.setAppBadge) all ? navigator.setAppBadge(all) : navigator.clearAppBadge(); } catch (e) {}
    } finally { TODO_BUSY = false; }
  }
  function startTodo() {
    clearInterval(TODO_T); TODO_T = setInterval(() => { if (!document.hidden) refreshTodo(); }, 30000);
    document.addEventListener("visibilitychange", () => { if (!document.hidden) refreshTodo(); });
    addEventListener("focus", refreshTodo);
  }

  const LOAD = {};
  LOAD.live = () => window.MFM_LIVE && MFM_LIVE.load({ sb, esc, toast, ask, admin: isAdmin(), campuses: CAMPUSES, me: ME });

  /* ================================================================= OVERVIEW */
  LOAD.home = async () => {
    const todo = [];
    const { count: nq } = await sb.from("queries").select("id", { count: "exact", head: true }).eq("status", "new");
    if (nq) todo.push(`<div class="row"><div class="row__m"><b>${nq} new ${nq === 1 ? "query" : "queries"}</b><span>Nobody has contacted ${nq === 1 ? "this student" : "these students"} yet.</span></div><div class="row__a"><button class="mini mini--on" data-go="queries">Open</button></div></div>`);
    const { count: nt } = await sb.from("submissions").select("id", { count: "exact", head: true }).in("status", ["pending_review", "ai_done"]);
    if (nt) todo.push(`<div class="row"><div class="row__m"><b>${nt} ${nt === 1 ? "paper" : "papers"} to review</b><span>Students see their marks once you approve.</span></div><div class="row__a"><button class="mini mini--on" data-go="papers">Review</button></div></div>`);
    if (isAdmin()) {
      const { count: nr } = await sb.from("check_requests").select("id", { count: "exact", head: true }).eq("state", "pending");
      const { count: nsp } = await sb.from("submissions").select("id", { count: "exact", head: true }).eq("spot_state", "pending");
      if (nsp) todo.push(`<div class="row"><div class="row__m"><b>${nsp} spot ${nsp === 1 ? "check" : "checks"}</b><span>Practice marks the AI already gave. Agree, or give your own mark.</span></div><div class="row__a"><button class="mini mini--on" type="button" data-spotgo>Open</button></div></div>`);
      const { data: rvw } = await sb.rpc("reviews_admin", { p_status: "pending" });
      const nrv = rvw && rvw.ok ? rvw.counts.pending : 0;
      if (nrv) todo.push(`<div class="row"><div class="row__m"><b>${nrv} new ${nrv === 1 ? "review" : "reviews"} to read</b><span>Approve ${nrv === 1 ? "it" : "them"} and ${nrv === 1 ? "it goes" : "they go"} on the website's reviews page.</span></div><div class="row__a"><button class="mini mini--on" type="button" data-go="reviews">Read</button></div></div>`);
      if (nr) todo.push(`<div class="row"><div class="row__m"><b>${nr} ${nr === 1 ? "student asks" : "students ask"} for more AI checks</b><span>Give or decline each one under Analytics, AI checking.</span></div><div class="row__a"><button class="mini mini--on" data-go="insights">Open</button></div></div>`);
    }
    const { data: att } = await sb.from("attendance").select("student_id").eq("class_date", todayPK()).limit(1);
    if (!att || !att.length) todo.push(`<div class="row"><div class="row__m"><b>No attendance marked today</b><span>Mark today's class if there was one. Unmarked days send nothing to parents.</span></div><div class="row__a"><button class="mini" data-go="attendance">Mark</button></div></div>`);
    $("#homeTodo").innerHTML = todo.join("") || `<div class="empty">All caught up.</div>`;
    if (isAdmin()) {
      loadPend("#teamPend", true);
      const { data: team } = await sb.rpc("assistant_overview");
      $("#teamMini").innerHTML = team && team.length ? teamTable(team, true) : `<div class="empty">No assistants yet. <a href="#team" data-go="team">Add one</a>.</div>`;
      const { data: log } = await sb.from("activity_log").select("at, action, entity, detail, actor:profiles!activity_log_actor_id_fkey(full_name, login_id)").order("at", { ascending: false }).limit(10);
      $("#homeLog").innerHTML = logList(log || []);
    }
    annInit(); loadAnn(); loadOverview(); loadPom();
  };

  /* ---------- campuses at a glance: one row per campus, online-direct first ---------- */
  const monthName = d => new Date(d).toLocaleDateString("en-GB", { month: "long", year: "numeric", timeZone: "Asia/Karachi" });
  let CO_ALL = false;
  async function loadOverview() {
    const host = $("#coHost"); if (!host) return;
    if (!host.innerHTML) host.innerHTML = skel(2);
    $("#coMonth").textContent = "This month · " + monthName(Date.now());
    const { data, error } = await sb.rpc("campus_overview");
    if (error || !Array.isArray(data)) { host.innerHTML = `<div class="empty">Couldn't load campuses. Try again.</div>`; return; }
    const sum = k => data.reduce((a, c) => a + (c[k] || 0), 0);
    const tot = [["students", "Students"], ["new", "Joined this month"], ["tests", "Tests this month"], ["to_verify", "Registrations to check", 1], ["pending", "Tests to approve", 1], ["to_review", "Checked, to review", 1]];
    $("#coTotals").innerHTML = data.length > 1 ? tot.map(([k, t, w]) => `<div class="co-tot__i${w && sum(k) ? " co-tot__i--warn" : ""}"><b>${sum(k)}</b><span>${t}</span></div>`).join("") : "";
    const busy = c => c.kind === "direct" || c.students || c.tests || c.to_verify;
    const shown = CO_ALL ? data : data.filter(busy), quiet = data.length - data.filter(busy).length;
    host.innerHTML = (shown.length ? shown.map(coRow).join("") : `<div class="empty">No students or tests on your campuses yet.</div>`)
      + (quiet && !CO_ALL ? `<button class="mini co-more" type="button" data-coall>Show ${quiet} quiet ${quiet === 1 ? "campus" : "campuses"}</button>` : "")
      + (CO_ALL && quiet ? `<button class="mini co-more" type="button" data-coall>Hide quiet campuses</button>` : "");
  }
  function coRow(c) {
    const step = (n, t, cls) => `<span class="co-step${n ? " " + cls : ""}"><b>${n}</b>${t}</span>`;
    const tas = (c.tas || []).length ? "TA: " + c.tas.map(esc).join(", ") : "No TA yet";
    return `<div class="co${c.kind === "direct" ? " co--direct" : ""}" data-co="${c.id}">
      <div class="co__h"><div class="co__n"><b>${esc(c.name)}</b><span class="hint">${c.kind === "direct" ? "Online campus · " : ""}${tas}</span></div>
        <div class="co__k"><span><b>${c.students}</b> students</span>${c.new ? `<span class="co__new">+${c.new} new</span>` : ""}${c.avg_pct != null ? `<span><b>${c.avg_pct}%</b> average</span>` : ""}</div></div>
      <div class="co__steps">
        ${step(c.to_verify, "to check on roster", "co-step--warn")}
        ${step(c.pending, "tests to approve", "co-step--warn")}
        ${step(c.checking, "with the AI", "co-step--run")}
        ${step(c.to_review, "checked, to review", "co-step--warn")}
        ${step(c.released, "released", "co-step--ok")}
      </div>
      <div class="co__a">${c.to_verify ? `<button class="mini" type="button" data-cogo="queries">Registrations</button>` : ""}${c.pending || c.to_review ? `<button class="mini mini--on" type="button" data-cogo="papers">Tests</button>` : ""}</div>
    </div>`;
  }
  document.addEventListener("click", e => {
    if (e.target.closest("[data-coall]")) { CO_ALL = !CO_ALL; return loadOverview(); }
    const g = e.target.closest("[data-cogo]"); if (!g) return;
    const id = g.closest("[data-co]").dataset.co;
    if (g.dataset.cogo === "queries") { $("#qCampus").value = id; if ($("#qStatus") && [...$("#qStatus").options].some(o => o.value === "verify")) $("#qStatus").value = "verify"; go("queries"); LOAD.queries(); }
    else { $("#pCampus").value = id; $("#pStatus").value = "review"; go("papers"); LOAD.papers(); }
  });

  /* ---------- papers of the month: the best, the funniest, the one that needs the most help ---------- */
  const POM = [["best", "Best paper", "The highest mark this month."], ["funniest", "Funniest paper", "Made the checker laugh. Never affects marks."], ["weakest", "Needs the most help", "The lowest mark. Only staff see this."]];
  function pomMonths() {
    const sel = $("#pomMonth"); if (!sel || sel.options.length) return;
    const now = new Date(new Date().toLocaleString("en-US", { timeZone: "Asia/Karachi" }));
    const opts = [];
    for (let i = 0; i < 6; i++) { const d = new Date(now.getFullYear(), now.getMonth() - i, 1); const v = `${d.getFullYear()}-${String(d.getMonth() + 1).padStart(2, "0")}-01`;
      opts.push(`<option value="${v}">${i === 0 ? "This month (so far)" : d.toLocaleDateString("en-GB", { month: "long", year: "numeric" })}</option>`); }
    sel.innerHTML = opts.join("");
    if (now.getDate() <= 7) sel.selectedIndex = 1;   /* the first week of a month: last month's three are the news */
    sel.addEventListener("change", loadPom);
  }
  async function loadPom() {
    const host = $("#pomHost"); if (!host) return;
    pomMonths(); host.innerHTML = skel(1);
    const { data, error } = await sb.rpc("papers_of_month", { p_month: $("#pomMonth").value });
    if (error || !data || !data.ok) { host.innerHTML = `<div class="empty">Couldn't load the papers. Try again.</div>`; return; }
    $("#pomIntro").textContent = data.papers
      ? `From ${data.papers} released ${data.papers === 1 ? "test" : "tests"}${isAdmin() ? " across all campuses" : " on your campuses"}${data.done ? "" : ", so far this month"}.`
      : "Picked from released tests: the highest mark, the one that made the checker laugh, and the one that needs the most help.";
    if (!data.papers) { host.innerHTML = `<div class="empty">No released tests ${data.done ? "that month" : "yet this month"}. The three are picked once tests are released to students.</div>`; return; }
    host.innerHTML = POM.map(([k, t, why]) => pomCard(k, t, why, data[k])).join("");
  }
  function pomCard(k, title, why, p) {
    if (!p) return `<article class="pom__c pom__c--${k} pom__c--none"><div class="pom__rib">${title}</div><p class="hint">${k === "funniest" ? "Nothing funny enough this month. The checker scores each test for humour; 5 out of 10 or more counts." : "Needs at least two released tests."}</p></article>`;
    const note = k === "funniest" && p.humour_note ? p.humour_note : p.summary;
    return `<article class="pom__c pom__c--${k}">
      <div class="pom__rib">${title}</div>
      <div class="pom__who"><span class="av">${esc(initials(p.name))}</span><div><b>${esc(p.name)}</b><div class="hint">${esc(p.login_id || "")} · ${esc(p.campus || "")}</div></div></div>
      <div class="pom__mk"><b>${esc(p.marks)}<small> / ${esc(p.max)}</small></b><span>${esc(p.pct)}%</span>${k === "funniest" && p.humour != null ? `<span class="pom__fun" title="How funny the checker found it">Funny ${esc(p.humour)}/10</span>` : ""}</div>
      <p class="pom__p">${esc(p.paper || "")}${p.task ? ` <span class="hint">· ${esc(p.task)}</span>` : ""}</p>
      ${note ? `<p class="pom__q">${esc(note)}</p>` : ""}
      <p class="hint pom__why">${why}</p>
      <button class="mini" type="button" data-pomopen="${p.id}">Open the paper</button>
    </article>`;
  }
  document.addEventListener("click", async e => {
    const b = e.target.closest("[data-pomopen]"); if (!b) return;
    b.disabled = true;
    const { data, error } = await sb.from("submissions").select("*, student:students(id, p:profiles!students_id_fkey(full_name, login_id))").eq("id", b.dataset.pomopen).maybeSingle();
    b.disabled = false;
    if (error || !data) return toast("Couldn't open that paper.");
    const box = modal("Paper of the month", `<div class="pom-view">${paperCard({ ...data, spot_state: null })}</div>`);
    $$("[data-imgs]", box).forEach(paperImgs);
  });
  /* ================================================================= REVIEWS (Sir only) */
  let RV_STATUS = "pending", RV_LIST = [];
  const RV_ROLE = { student: "Student", parent: "Parent", other: "Someone else" };
  LOAD.reviews = async () => {
    if (!isAdmin()) return;
    $("#rvHost").innerHTML = skel(2);
    const { data, error } = await sb.rpc("reviews_admin", { p_status: RV_STATUS });
    if (error || !data || !data.ok) { $("#rvHost").innerHTML = `<div class="empty">Couldn't load reviews. Try again.</div>`; return; }
    RV_LIST = data.list || [];
    $$("[data-rn]").forEach(b => { const n = data.counts[b.dataset.rn] || 0; b.textContent = n ? n : ""; });
    badge("reviews", data.counts.pending || 0);
    $("#rvHost").innerHTML = RV_LIST.length ? RV_LIST.map(rvCard).join("")
      : `<div class="empty">${RV_STATUS === "pending" ? "No new reviews. When a student or parent writes one on the website, it waits here for you." : RV_STATUS === "approved" ? "No reviews from the website are live yet." : "Nothing hidden."}</div>`;
  };
  function rvCard(r) {
    const meta = [RV_ROLE[r.role] || "Student", r.detail, r.student_login ? "Portal: " + r.student_login : "", ago(r.created_at)].filter(Boolean).map(esc).join(" · ");
    const acts = r.status === "pending"
      ? `<button class="mini mini--ok" type="button" data-rva="approved">Approve, put it on the website</button><button class="mini" type="button" data-rva="hidden">Hide</button>`
      : r.status === "approved" ? `<button class="mini" type="button" data-rva="hidden">Take it off the website</button>`
      : `<button class="mini mini--ok" type="button" data-rva="approved">Approve, put it on the website</button>`;
    return `<article class="rvq" data-rv="${r.id}">
      <div class="card__h"><span class="av">${esc(initials(r.name))}</span><div><b>${esc(r.name)}</b><div class="hint">${meta}</div></div>
        <span class="sp">${r.grade ? `<span class="pill pill--on">Grade ${esc(r.grade)}</span>` : ""}<span class="pill ${r.status === "approved" ? "pill--on" : r.status === "pending" ? "pill--new" : ""}">${r.status === "approved" ? "On the website" : r.status === "pending" ? "New" : "Hidden"}</span></span></div>
      ${r.head ? `<b class="rvq__head">${esc(r.head)}</b>` : ""}
      <p class="rvq__body">${esc(r.body)}</p>
      ${r.contact ? `<p class="hint rvq__wa">Their WhatsApp (only you see this): <a href="https://wa.me/${waNum(r.contact)}" target="_blank" rel="noopener">${esc(r.contact)}</a></p>` : ""}
      <div class="rvq__edit" hidden>
        <div class="grid2"><div class="fld"><label>Name</label><input data-re="name" maxlength="60" value="${esc(r.name)}"></div>
          <div class="fld"><label>Grade</label><select data-re="grade"><option value="">None</option>${["A*", "A", "B", "C", "D", "E"].map(g => `<option${g === r.grade ? " selected" : ""}>${g}</option>`).join("")}</select></div></div>
        <div class="fld"><label>Course and year</label><input data-re="detail" maxlength="80" value="${esc(r.detail || "")}"></div>
        <div class="fld"><label>One-line summary</label><input data-re="head" maxlength="100" value="${esc(r.head || "")}"></div>
        <div class="fld"><label>Review</label><textarea data-re="body" rows="6" maxlength="1500">${esc(r.body)}</textarea></div>
        <div class="row__a"><button class="mini mini--ok" type="button" data-rvsave="${r.status === "pending" ? "approved" : r.status}">${r.status === "pending" ? "Save and approve" : "Save changes"}</button><button class="mini" type="button" data-rvedit>Cancel</button></div>
      </div>
      <div class="row__a rvq__acts">${acts}<button class="mini" type="button" data-rvedit>Fix a typo</button><button class="mini mini--bad" type="button" data-rvdel>Delete</button></div>
    </article>`;
  }
  $("#rvSeg").addEventListener("click", e => { const b = e.target.closest("[data-rs]"); if (!b) return; RV_STATUS = b.dataset.rs; $$("#rvSeg .mini").forEach(x => x.classList.toggle("mini--on", x === b)); LOAD.reviews(); });
  $("#rvHost").addEventListener("click", async e => {
    const card = e.target.closest("[data-rv]"); if (!card) return;
    const id = card.dataset.rv;
    if (e.target.closest("[data-rvedit]")) { const ed = $(".rvq__edit", card); ed.hidden = !ed.hidden; $(".rvq__acts", card).hidden = !ed.hidden; return; }
    const del = e.target.closest("[data-rvdel]");
    if (del) {
      if (!del.dataset.sure) { del.dataset.sure = "1"; const t = del.innerHTML; btnText(del, "Tap again to delete for good"); setTimeout(() => { if (del.isConnected) { del.innerHTML = t; delete del.dataset.sure; } }, 4000); return; }
      del.disabled = true; const { data } = await sb.rpc("review_delete", { p_id: id });
      if (!data || !data.ok) { del.disabled = false; return toast("Couldn't delete it. Try again.", 1); }
      toast("Review deleted."); return LOAD.reviews();
    }
    const act = e.target.closest("[data-rva], [data-rvsave]"); if (!act) return;
    const status = act.dataset.rva || act.dataset.rvsave;
    let edit = null;
    if (act.dataset.rvsave) {
      edit = {}; $$("[data-re]", card).forEach(f => { edit[f.dataset.re] = f.value; });
      if (edit.body.trim().length < 30) return toast("The review needs at least 30 characters.", 1);
    }
    act.disabled = true;
    const { data } = await sb.rpc("review_set", { p_id: id, p_status: status, p_edit: edit });
    if (!data || !data.ok) { act.disabled = false; return toast("Couldn't save. Try again.", 1); }
    toast(status === "approved" ? "Approved. It's on the website's reviews page now." : status === "hidden" ? "Hidden. It's not on the website." : "Saved.");
    LOAD.reviews();
  });
  /* ---------- announcements: Sir to everyone or a campus; an assistant to their own campuses ---------- */
  let ANN_READY = false;
  function annInit() {
    if (ANN_READY) return; ANN_READY = true;
    const mine = CAMPUSES.filter(c => MYCAMPUS.includes(c.id) && c.kind !== "crash");
    $("#anCampus").innerHTML = (isAdmin() ? `<option value="">Every student</option>` : "") + mine.map(c => `<option value="${c.id}">${esc(c.name)}</option>`).join("");
  }
  async function loadAnn() {
    const { data } = await sb.from("announcements").select("title, body, campus_id, created_at").order("created_at", { ascending: false }).limit(5);
    $("#anHost").innerHTML = data && data.length ? `<ul>${data.map(a => `<li><time>${when(a.created_at)}</time><span><b>${esc(a.title)}</b> · ${esc(a.campus_id ? campusName(a.campus_id) : "Every student")}${a.body ? `<br><span class="hint">${esc(a.body)}</span>` : ""}</span></li>`).join("")}</ul>` : "";
  }
  $("#fAnn").addEventListener("submit", async e => {
    e.preventDefault();
    const err = $("#anErr"), btn = $("#fAnn .btn"), title = $("#anTitle").value.trim();
    if (title.length < 2) return showErr(err, "Write a short title.");
    const to = $("#anCampus").value, where = to ? campusName(to) : "every student";
    if (!(await ask({ title: `Send "${title}"?`, text: `It goes to ${where}${$("#anParents").checked ? " and their parents" : ""} as a notification.`, ok: "Send" }))) return;
    showErr(err, ""); btn.disabled = true;
    const { data: x, error } = await sb.rpc("announce", { p_campus: to || null, p_title: title, p_body: $("#anBody").value.trim() || null, p_to_parents: $("#anParents").checked });
    btn.disabled = false;
    if (error || !x || !x.ok) return showErr(err, x && x.reason === "not_allowed" ? "You can only send to your own campuses." : "Couldn't send it. Try again.");
    $("#fAnn").reset(); $("#anParents").checked = true; toast(`Sent to ${x.students} student${x.students === 1 ? "" : "s"}`); loadAnn();
  });

  /* ================================================================= QUERIES */
  let QROWS = [];
  LOAD.queries = async () => {
    $("#qHost").innerHTML = skel(4);
    if (isAdmin() && $("#qOwner").options.length < 2) {
      const { data: tas } = await sb.from("profiles").select("id, full_name, login_id").eq("role", "assistant").order("full_name");
      $("#qOwner").innerHTML = `<option value="">Every assistant</option><option value="none">Nobody (no assistant yet)</option>` + (tas || []).map(t => `<option value="${t.id}">${esc(t.full_name)} · ${esc(t.login_id)}</option>`).join("");
    }
    let q = sb.from("queries").select("*, owner:profiles!queries_assigned_to_fkey(full_name, login_id)").order("created_at", { ascending: false }).limit(300);
    const st = $("#qStatus").value;
    const OPEN = ["new", "contacted"], AI_TA = ["doubtful", "not_slip", "unpaid", "dup", "campus", "old", "failed", "off"];
    if (st === "ai_ta") q = q.in("ai_state", AI_TA).in("status", OPEN);
    else if (st === "ai_wait") q = q.in("ai_state", ["waiting", "sent"]);
    else if (st === "ai_ok") q = q.eq("auto_approved", true);
    else if (st === "mail_failed") q = q.eq("mail_state", "failed");
    else if (st === "parent_wa") q = q.eq("parent_mail", "whatsapp").eq("status", "enrolled");
    else if (st === "lead") q = q.eq("kind", "lead").in("status", OPEN);
    else if (st === "open") q = q.in("status", ["new", "contacted"]); else if (st === "verify") q = q.eq("verify_state", "pending").in("status", ["new", "contacted"]); else if (st === "renew") q = q.eq("purpose", "renew").in("status", ["new", "contacted"]); else if (st !== "all") q = q.eq("status", st);
    if ($("#qCampus").value) q = q.eq("campus_id", $("#qCampus").value);
    else if (QTYPE === "none") q = q.is("campus_id", null);
    else if (QTYPE) { const ids = CAMPUSES.filter(c => c.kind === QTYPE && MYCAMPUS.includes(c.id)).map(c => c.id); q = q.in("campus_id", ids.length ? ids : ["00000000-0000-0000-0000-000000000000"]); }
    if (isAdmin() && $("#qOwner").value) q = $("#qOwner").value === "none" ? q.is("assigned_to", null) : q.eq("assigned_to", $("#qOwner").value);
    const { data, error } = await q;
    if (error) return $("#qHost").innerHTML = `<div class="msg msg--bad">${esc(error.message)}</div>`;
    QROWS = data || []; renderQueries();
    loadFixes(QROWS.map(x => x.id)).then(() => { if (Object.keys(FIXES).length) renderQueries(); }).catch(() => {});
    qTypeCounts().catch(() => {});
  };
  /* Part 3: each campus's join code (TAs: their own campuses; Sir: all) */
  async function loadCodes() {
    const { data } = await sb.rpc("campus_codes_list"); const rows = Array.isArray(data) ? data : [];
    $("#jcCard").hidden = false;
    if (!rows.length) return $("#jcList").innerHTML = `<div class="empty">No campus codes yet.</div>`;
    $("#jcList").innerHTML = `<div class="jc-grid">${rows.map(c => `<div class="jc" data-jc="${c.campus_id}" data-name="${esc(c.name)}"><span>${esc(c.name)}</span><b class="mono">${esc(c.code)}</b>
      <button class="mini mini--on jc-share" type="button" data-jcmsg>Share with class</button>
      <span class="row__a"><button class="mini" type="button" data-jccopy>Copy code</button><button class="mini" type="button" data-jcnew>New code</button></span></div>`).join("")}</div>`;
  }
  /* the message a TA pastes in the class WhatsApp group: the link picks the campus and types the code in */
  function jcMessage(name, code, fresh) {
    const link = `https://mohammadfazilmaniya.com/?join=${encodeURIComponent(name.replace(/ \(branch not set\)$/, ""))}&code=${code}#register`;
    return `Assalam o Alaikum students of ${name},\n\n`
      + (fresh ? `Our campus has a NEW registration code. The old code no longer works.\n\n` : "")
      + `Register for Sir Mohammad Fazil Maniya's student portal (notes, recorded lectures, timed past papers and paper checking):\n\n`
      + `1. Open this link: ${link}\n`
      + `2. Check the campus says "${name}"\n`
      + `3. Our campus code is *${code}* (the link fills it in)\n`
      + `4. Add your GR number, your parent's number and this month's fee slip (the selfie can be skipped)\n\n`
      + `This code is only for ${name} students. Please don't share it outside our class.\n\n`
      + `Sir Mohammad Fazil Maniya's team`;
  }
  function jcShare(name, code, fresh) {
    const msg = jcMessage(name, code, fresh);
    const b = modal(fresh ? `New code for ${name}: send it to your class` : `Send the code to ${name}`, `
      <p class="hint">Copy this into your class WhatsApp group. The link opens the form with ${esc(name)} picked and the code typed in.</p>
      <pre class="jc-msg" id="jcMsg">${esc(msg)}</pre>
      <div class="row__a jc-msg__a"><button class="mini mini--on" type="button" id="jcMsgCopy">Copy message</button><a class="mini" id="jcMsgWa" href="https://wa.me/?text=${encodeURIComponent(msg)}" target="_blank" rel="noopener">Open in WhatsApp</a></div>`);
    b.querySelector("#jcMsgCopy").addEventListener("click", async () => {
      try { await navigator.clipboard.writeText(msg); toast("Message copied. Paste it in your class group."); }
      catch (x) { const r = document.createRange(); r.selectNodeContents(b.querySelector("#jcMsg")); const s = getSelection(); s.removeAllRanges(); s.addRange(r); toast("Selected: press copy"); }
    });
  }
  $("#jcCard").addEventListener("click", async e => {
    const box = e.target.closest("[data-jc]");
    if (box && e.target.closest("[data-jcmsg]")) return jcShare(box.dataset.name, $("b", box).textContent, false);
    if (box && e.target.closest("[data-jccopy]")) { const code = $("b", box).textContent; try { await navigator.clipboard.writeText(code); toast("Copied " + code); } catch (x) { toast(code); } return; }
    if (box && e.target.closest("[data-jcnew]")) {
      if (!(await ask({ title: `New join code for ${box.dataset.name}?`, text: "The old code stops working straight away. Students who already registered aren't affected. You'll get a message to send the new code to your class.", ok: "New code" }))) return;
      const { data } = await sb.rpc("campus_code_new", { p_campus: box.dataset.jc });
      if (!data || !data.ok) return toast("Couldn't change it", 1);
      $("b", box).textContent = data.code; jcShare(box.dataset.name, data.code, true);
    }
  });
  const VSTATE = { pending: ' <span class="pill pill--warn" title="The campus TA confirms the student is on their roster before a login is made">check roster</span>',
    confirmed: ' <span class="pill pill--on">on roster</span>', rejected: ' <span class="pill">not on roster</span>' };
  const GR_KIND = { gr: "GR no.", roll: "Roll no.", admission: "Admission no.", student_id: "School ID" };
  /* the AI's verdict on the fee slip, in one line (0079) */
  const AI_TA_STATES = ["doubtful", "not_slip", "unpaid", "dup", "campus", "old", "failed", "off"];
  const AI_LABEL = { ok: "correct", doubtful: "doubtful", not_slip: "not a payment", unpaid: "not paid yet", dup: "sent before", campus: "other campus", old: "too old", failed: "couldn't open the slip", off: "AI off, check by eye" };
  function aiLine(r) {
    const stu = r.mail_state === "failed" ? `<span class="q-dup">Email failed${r.mail_note ? ": " + esc(r.mail_note) : ""}. Fix the address or send the login on WhatsApp.</span>`
      : r.mail_state === "queued" ? `<span class="hint">Login email waiting to go. It sends by itself.</span>` : r.mail_state === "sent" ? `<span class="hint">Login emailed ✓</span>` : "";
    const par = { queued: "Parent email waiting to go.", sent: "Parent emailed ✓", whatsapp: "Parent login not sent yet.", done: "Parent login sent on WhatsApp ✓" }[r.parent_mail];
    const mail = stu + (par ? `<span class="${r.parent_mail === "whatsapp" ? "q-dup" : "hint"}">${par}</span>` : "");
    if (!r.ai_state) return mail;
    if (r.ai_state === "waiting" || r.ai_state === "sent") return `<span class="q-ai q-ai--wait">AI: checking the slip in the next batch…</span>` + mail;
    const a = r.ai || {}, bits = [];
    if (r.ai_state === "ok") {
      if (a.amount_rs) bits.push("Rs " + Number(a.amount_rs).toLocaleString("en-PK"));
      if (a.issuer) bits.push(esc(a.issuer)); if (a.paid_on) bits.push(new Date(a.paid_on).toLocaleDateString("en-GB", { day: "numeric", month: "short" }));
      if (a.ref) bits.push("ref " + esc(String(a.ref).slice(0, 14)));
      if (a.selfie === "bad") bits.push("selfie unclear"); else if (r.has_selfie === false && r.kind !== "course" && r.kind !== "book") bits.push("no selfie (skipped)");
    }
    const why = r.ai_state === "ok" ? bits.join(" · ") : esc(a.reason || "");
    return `<span class="q-ai q-ai--${r.ai_state === "ok" ? "ok" : r.ai_state === "off" ? "off" : "bad"}"><b>AI: ${AI_LABEL[r.ai_state] || esc(r.ai_state)}</b>${why ? " · " + why : ""}${a.wrong ? " · <i>marked wrong</i>" : ""}</span>` + mail;
  }
  /* ---- Ask to fix (0124): the student gets a link that opens only the things ticked here, never the whole form */
  const FIX_WHAT = { slip: "Fee slip / fee card", selfie: "Selfie", name: "Name", phone: "Student's WhatsApp", email: "Student's email", parent_phone: "Parent's WhatsApp", parent_email: "Parent's email", gr_no: "GR / roll number", session: "Exam session" };
  let FIXES = {};
  async function loadFixes(ids) {
    FIXES = {}; if (!ids.length) return;
    const { data } = await sb.from("fix_requests").select("id, at, query_id, items, state, mail_ok, done_at, expires_at").in("query_id", ids).neq("state", "replaced").order("id");
    (data || []).forEach(f => { FIXES[f.query_id] = f; });
  }
  function fixLine(id) {
    const f = FIXES[id]; if (!f) return "";
    const what = f.items.map(i => FIX_WHAT[i] || i).join(", ").toLowerCase();
    return f.state === "done" ? `<span class="q-fix q-fix--ok">Sent again ${ago(f.done_at)}: ${esc(what)}</span>`
      : new Date(f.expires_at) < new Date() ? `<span class="q-fix">Link ended, nothing received: ${esc(what)}</span>` : `<span class="q-fix">Asked ${ago(f.at)}${f.mail_ok ? " by email" : ""}, waiting for: ${esc(what)}</span>`;
  }
  /* o: { query, student, name, phone, email, pre: [items], note } */
  function openFix(o) {
    const first = String(o.name || "").split(" ")[0];
    const b = modal(`Ask ${first} to fix`, `<form id="fxF" novalidate><p class="hint">Tick only what's wrong. ${esc(first)} gets a link that opens just that, and everything else they sent stays as it is.</p>
      <div class="fx-pick" role="group" aria-label="What to send again">${Object.entries(FIX_WHAT).map(([k, l]) => `<label><input type="checkbox" value="${k}"${(o.pre || []).includes(k) ? " checked" : ""}><span>${l}</span></label>`).join("")}</div>
      <div class="fld"><label for="fxN">Message to the student <small>(optional)</small></label><input id="fxN" maxlength="300" value="${esc(o.note || "")}" placeholder="e.g. Send the page with December's line and signature"></div>
      <div class="msg msg--bad" id="fxE" hidden></div><button class="btn btn--wide" type="submit">${o.email ? "Send the email" : "Make the link"}</button>
      <p class="hint">${o.email ? "Goes to " + esc(o.email) + ". You can also share the link on WhatsApp next." : "No email saved, so you'll share the link on WhatsApp."}</p></form>`);
    b.querySelector("#fxF").addEventListener("submit", async ev => {
      ev.preventDefault();
      const items = $$("input:checked", b).map(x => x.value), er = b.querySelector("#fxE"), go = b.querySelector("button[type=submit]"), note = b.querySelector("#fxN").value.trim();
      if (!items.length) return showErr(er, "Tick at least one thing.");
      if (go.disabled) return; go.disabled = true; go.textContent = "Sending…"; er.hidden = true;
      const { data } = await sb.rpc("fix_ask", { p_items: items, p_query: o.query || null, p_student: o.query ? null : o.student, p_note: note || null });
      if (!data || !data.ok) { go.disabled = false; go.textContent = "Try again"; return showErr(er, data && data.reason === "rejected" ? "This form was marked not on the roster, so it can't be fixed." : data && data.reason === "not_allowed" ? "Only this campus's TA or Sir can ask." : "Couldn't make the link. Try again."); }
      const m = data.email ? await fn("fix-item", { a: "mail", t: data.token }) : { ok: false };
      const link = "https://mohammadfazilmaniya.com/fix#t=" + data.token, list = items.map(i => "- " + FIX_WHAT[i]).join("\n");
      const txt = `Assalam o Alaikum ${first}, this is Sir Mohammad Fazil Maniya's team. Please send this again:\n${list}${note ? "\n\n" + note : ""}\n\nOpen this link. You don't need to fill in the form again:\n${link}`;
      modal(m.ok ? "Email sent" : "Link ready", `<p class="${m.ok ? "hint" : "msg msg--bad"}">${m.ok ? `Sent to <b>${esc(data.email)}</b>. If they don't see it, share the link on WhatsApp too.` : data.email ? (m.reason === "mail_full" ? "Today's emails are used up. " : "The email didn't go. ") + "Share the link on WhatsApp instead." : "Share this link on WhatsApp."}</p>
        <div class="row__a fx-share"><a class="mini mini--wa" target="_blank" rel="noopener" href="${waLink(data.phone, txt)}">${ICON.wa}Send on WhatsApp</a><button class="mini" type="button" id="fxC">Copy link</button></div>
        <p class="hint">The link works once and stops after 14 days. You get a notification when they send it.</p>`)
        .querySelector("#fxC").addEventListener("click", async () => { try { await navigator.clipboard.writeText(link); toast("Link copied"); } catch (x) { toast("Couldn't copy it. Use WhatsApp.", 1); } });
      if (o.query) LOAD.queries();
    });
  }
  /* what to tick to begin with, from what the slip check said */
  function fixGuess(r) {
    const pre = [], a = r.ai || {}; let note = "";
    if (["doubtful", "not_slip", "unpaid", "campus", "old", "failed"].includes(r.ai_state)) {
      pre.push("slip");
      note = r.ai_state === "unpaid" ? "This voucher shows the fee still due. Send the paid receipt or the stamped copy." : r.ai_state === "old" ? "This slip is from an earlier month. Send this month's payment." : r.ai_state === "campus" ? "Send the payment for the campus you picked." : "Send a clear photo of this month's payment, not the card's cover.";
    }
    if (a.selfie === "bad") pre.push("selfie"); if (r.mail_state === "failed") pre.push("email");
    return { pre, note };
  }
  /* the red Delete button (queries: also the campus's assistants, 0125; orders and sign-ups: Sir and managers), and the one delete behind it: the slip photo first, then the entry */
  const DELBTN = (attr, label) => `<button class="mini mini--del" type="button" ${attr}><svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2.2" stroke-linecap="round" stroke-linejoin="round" aria-hidden="true"><path d="M4 7h16M9 7V4h6v3M6 7l1 13h10l1-13M10 11v5M14 11v5"/></svg>${label}</button>`;
  async function deleteQuery(id, name, what, slip, more) {
    if (!(await ask({ title: `Delete ${name}'s ${what}?`, text: `The ${what}${slip ? " and its slip photo are" : " is"} removed for good.${more ? " " + more : ""}`, ok: "Delete", danger: true }))) return false;
    if (slip) await sb.storage.from("slips").remove([slip]);
    const { data, error } = await sb.from("queries").delete().eq("id", id).select("id");
    if (error || !data || !data.length) { toast("Couldn't delete it" + (error ? ": " + error.message : ". Refresh and try again."), 1); return false; }
    toast("Deleted"); loadStats(); return true;
  }
  function renderQueries() {
    const s = $("#qSearch").value.trim().toLowerCase();
    const rows = QROWS.filter(r => !s || (r.name + " " + r.phone).toLowerCase().includes(s));
    $("#qHost").innerHTML = rows.length ? rows.map(r => {
      const campus = r.campus_id ? campusName(r.campus_id) : (r.campus_text || "Not given");
      const pill = { new: "pill--new", contacted: "pill--warn", enrolled: "pill--on", closed: "" }[r.status];
      const renew = r.purpose === "renew";
      const greet = renew ? `Assalam o Alaikum ${r.name}, this is Sir Mohammad Fazil Maniya's team. We've received your fee slip${r.renew_month ? " for " + r.renew_month : ""}. `
        : `Assalam o Alaikum ${r.name}, this is Sir Mohammad Fazil Maniya's team. Thank you for registering for Islamiyat classes${r.campus_id ? " at " + campus : ""}. `;
      const slipLife = r.slip_deleted_at ? `<span class="hint">Slip deleted automatically ${ago(r.slip_deleted_at)}, 24 hours after it was checked.</span>`
        : r.slip_path && r.slip_checked_at ? `<span class="hint">Slip checked · it's deleted automatically ${new Date(new Date(r.slip_checked_at).getTime() + 864e5) > new Date() ? "24 hours after checking" : "within the hour"}.</span>` : "";
      return `<div class="row" data-q="${r.id}">
        <span class="av">${esc(initials(r.name))}</span>
        <div class="row__m"><b>${esc(r.name)} <span class="pill ${pill}">${esc(r.status)}</span>${r.kind === "lead" ? ' <span class="pill pill--new">new student</span>' : ""}${r.auto_approved ? ' <span class="pill pill--on">approved by AI</span>' : ""}${r.kind === "crash" ? ' <span class="pill pill--lvl">crash course</span>' : ""}${renew ? ` <span class="pill pill--renew">renewal${r.renew_month ? " · " + esc(r.renew_month) : ""}</span>` : r.purpose === "reregister" ? ' <span class="pill pill--lvl">re-registration</span>' : r.purpose === "branch" ? ' <span class="pill pill--renew">picked their branch</span>' : ""}${r.slip_path ? ` <span class="pill pill--slip">${esc(r.slip_kind || "fee slip")}</span>` : r.kind === "existing" ? ' <span class="pill pill--lvl">already at campus</span>' : ""}${VSTATE[r.verify_state] || ""}</b>
          <span>${esc(campus)}${r.syllabus ? " · " + esc(r.syllabus) : ""}${r.exam_session ? " · " + esc(r.exam_session) : ""} · ${ago(r.created_at)}</span>
          <span class="mono">${esc(r.phone)}${r.parent_phone ? " · parent " + esc(r.parent_phone) : ""}${r.email ? " · " + esc(r.email) : ""}</span>
          ${r.gr_no || r.school ? `<span>${r.gr_no ? `${GR_KIND[r.gr_kind] || "GR no."} <b style="display:inline">${esc(r.gr_no)}</b>` : ""}${r.gr_no && r.school ? " · " : ""}${r.school ? esc(r.school) : ""}</span>` : ""}
          ${isAdmin() ? `<span>Assigned to: <b style="display:inline">${r.owner ? esc(r.owner.full_name) : "nobody yet"}</b></span>` : ""}
          ${r.note ? `<span>“${esc(r.note)}”</span>` : ""}${slipLife}${aiLine(r)}${fixLine(r.id)}
          ${(r.dup || []).length ? `<span class="q-dup">Same as: ${r.dup.map(d => `${d.login_id ? `<b>${esc(d.login_id)}</b> ` : ""}${esc(d.name)} (${esc(d.campus || "no campus")}, ${esc(d.how)})`).join("; ")}. Check it's not a second registration.</span>` : ""}
          ${r.verify_state === "rejected" && r.verify_note ? `<span class="hint">Not on the roster: ${esc(r.verify_note)}</span>` : ""}</div>
        <div class="row__a">
          ${r.has_selfie ? `<button class="mini" data-qself>Selfie</button>` : ""}
          ${r.verify_state === "pending" && r.status !== "closed" ? `<button class="mini" data-qmove>Wrong campus</button><button class="mini mini--bad" data-qv="reject">Not mine</button>` : ""}
          ${r.kind === "existing" && r.verify_state !== "rejected" ? `<button class="mini mini--fix" data-qfix title="Email a link to send just one thing again">Ask to fix</button>` : ""}
          ${AI_TA_STATES.includes(r.ai_state) && (r.status === "new" || r.status === "contacted") ? `<button class="mini mini--bad" data-qback title="Tell the student to send this month's payment again">Send back</button>` : ""}
          ${r.auto_approved && !(r.ai && r.ai.wrong) ? `<button class="mini" data-qwrong title="Counts in Sir's AI record">AI was wrong</button>` : ""}
          ${r.mail_state === "failed" ? `<button class="mini" data-qremail>Resend email</button>` : ""}
          ${r.student_id && r.purpose !== "renew" && r.status === "enrolled" ? `<button class="mini" data-qselfask>Ask new selfie</button>` : ""}
          ${r.slip_path ? `<button class="mini mini--slip" data-qslip><svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2.2" stroke-linecap="round" stroke-linejoin="round" aria-hidden="true"><rect x="4" y="3" width="16" height="18" rx="2.5"/><path d="M8 8h8M8 12h8M8 16h5"/></svg>View slip</button>` : ""}
          <a class="mini mini--wa" href="${waLink(r.phone, greet)}" target="_blank" rel="noopener">${ICON.wa}WhatsApp</a>
          <a class="mini" href="tel:${esc(digits(r.phone))}">${ICON.phone}Call</a>
          ${r.status === "new" ? `<button class="mini" data-qs="contacted">Contacted</button>` : ""}
          ${renew ? (r.status !== "enrolled" ? `<button class="mini mini--ok" data-qrenew>Approve renewal</button>` : "") : r.purpose === "branch" || r.verify_state === "rejected" || r.student_id || r.status === "closed" || (r.verify_state === "pending" && !MYCAMPUS.includes(r.campus_id)) ? "" : r.status !== "enrolled" ? `<button class="mini mini--ok" data-qmake>Create login</button>` : ""}
          ${r.student_id && !renew && r.parent_mail === "whatsapp" ? `<button class="mini mini--ok" data-qlogin="parent">Send parent login</button>` : ""}${r.student_id && !renew && (r.mail_state === "failed" || r.mail_state === "none") ? `<button class="mini" data-qlogin="student">Student login</button>` : ""}
          ${r.status !== "closed" && r.status !== "enrolled" ? `<button class="mini" data-qs="closed">Close</button>` : `<button class="mini" data-qs="new">Reopen</button>`}
          ${isAdmin() ? `<button class="mini" data-qassign>Reassign</button>` : ""}${DELBTN("data-qdel", "Delete query")}
        </div></div>`;
    }).join("") : `<div class="empty">No queries here.</div>`;
  }
  /* fee card / transfer slip: a link that works for 10 minutes, only for whoever can see this query */
  async function openSlip(r, row) {
    const { data, error } = await sb.storage.from("slips").createSignedUrl(r.slip_path, 600);
    if (error || !data) return toast("Couldn't open the slip. It may have been deleted.", 1);
    const url = data.signedUrl, pdf = /\.pdf$/i.test(r.slip_path);
    const b = modal(`${r.slip_kind || "Fee slip"} · ${r.name}`, `<div class="slipv">
      ${pdf ? `<a class="slipv__pdf" href="${esc(url)}" target="_blank" rel="noopener"><b>PDF</b><span>Open the PDF in a new tab</span></a>`
            : `<a href="${esc(url)}" target="_blank" rel="noopener" class="slipv__img" title="Open full size"><img src="${esc(url)}" alt="${esc((r.slip_kind || "Fee slip") + " sent by " + r.name)}"></a>`}
      <dl class="slipv__m"><div><dt>Sent</dt><dd>${new Date(r.slip_at || r.created_at).toLocaleString("en-GB", { day: "numeric", month: "short", hour: "numeric", minute: "2-digit" })}</dd></div>
        <div><dt>Campus</dt><dd>${esc(r.campus_id ? campusName(r.campus_id) : (r.campus_text || "Not given"))}</dd></div>
        ${r.slip_ref ? `<div><dt>Transaction ID / roll no.</dt><dd class="mono">${esc(r.slip_ref)}</dd></div>` : ""}
        <div><dt>WhatsApp</dt><dd class="mono">${esc(r.phone)}</dd></div></dl>
      <div class="slipv__a">${r.purpose === "branch" ? (r.status === "new" || r.status === "contacted" ? `<button class="btn" type="button" data-sl-branch>Fee is right: done</button>` : "") + `<p class="hint">${esc(r.name.split(" ")[0])} picked <b>${esc(campusName(r.campus_id))}</b> in their portal and has already moved there. Their login, marks and papers didn't change.</p>` : r.status !== "enrolled" ? (r.purpose === "renew" ? `<button class="btn" type="button" data-sl-renew>Fee is right: approve renewal</button>` : `<button class="btn" type="button" data-sl-make>Fee is right: create logins</button>`) : ""}
        <a class="mini" href="${esc(url)}" target="_blank" rel="noopener" download>Download</a>
        ${isAdmin() ? `<button class="mini mini--bad" type="button" data-sl-del>Delete slip</button>` : ""}</div>
      <p class="hint">The link to this slip stops working after 10 minutes. Students and other assistants can't see it. Once it's checked, the slip is deleted automatically after 24 hours.</p></div>`);
    b.querySelector("[data-sl-renew]")?.addEventListener("click", () => { closeModal(); row.querySelector("[data-qrenew]")?.click(); });
    b.querySelector("[data-sl-make]")?.addEventListener("click", () => { closeModal(); row.querySelector("[data-qmake]")?.click(); });
    b.querySelector("[data-sl-branch]")?.addEventListener("click", async () => {
      const { error } = await sb.from("queries").update({ status: "enrolled", handled_by: ME.id, handled_at: new Date().toISOString() }).eq("id", r.id);
      if (error) return toast(error.message, 1); closeModal(); toast(`${r.name.split(" ")[0]}'s fee is confirmed`); LOAD.queries(); loadStats();
    });
    b.querySelector("[data-sl-del]")?.addEventListener("click", async () => {
      if (!(await ask({ title: `Delete ${r.name}'s slip?`, text: "The photo is removed for good to free up space. The query stays.", ok: "Delete slip", danger: true }))) return;
      const { error: e1 } = await sb.storage.from("slips").remove([r.slip_path]);
      if (e1) return toast("Couldn't delete it: " + e1.message, 1);
      const { error: e2 } = await sb.from("queries").update({ slip_path: null }).eq("id", r.id);
      if (e2) return toast(e2.message, 1);
      closeModal(); toast("Slip deleted"); LOAD.queries();
    });
  }
  ["#qStatus", "#qCampus", "#qOwner"].forEach(s => $(s).addEventListener("change", () => LOAD.queries()));
  $("#qSearch").addEventListener("input", renderQueries);
  $("#qHost").addEventListener("click", async e => {
    const row = e.target.closest("[data-q]"); if (!row) return;
    const r = QROWS.find(x => String(x.id) === row.dataset.q);
    if (e.target.closest("[data-qfix]")) { const g = r.status === "enrolled" && r.ai_state !== "unpaid" ? { pre: [] } : fixGuess(r); return openFix({ query: r.id, name: r.name, phone: r.phone, email: r.email, ...g }); }
    if (e.target.closest("[data-qback]")) {
      const b = modal(`Send ${r.name.split(" ")[0]}'s slip back`, `<p class="hint">The query closes. Tell the student on WhatsApp what to send instead.</p>
        <div class="fld"><label for="qbWhy">Reason</label><input id="qbWhy" maxlength="200" value="${esc(r.ai && r.ai.reason ? r.ai.reason : "Send this month's payment page, not the cover")}"></div>
        <div class="row__a" style="margin-top:12px"><button class="btn" type="button" id="qbGo">Send back</button><a class="mini mini--wa" target="_blank" rel="noopener" id="qbWa">${ICON.wa}WhatsApp the student</a></div>`);
      const wa = () => waLink(r.phone, `Assalam o Alaikum ${r.name}, this is Sir Mohammad Fazil Maniya's team. We couldn't accept your fee slip: ${b.querySelector("#qbWhy").value}. Please send it again from mohammadfazilmaniya.com.`);
      b.querySelector("#qbWa").href = wa(); b.querySelector("#qbWhy").addEventListener("input", () => { b.querySelector("#qbWa").href = wa(); });
      b.querySelector("#qbGo").addEventListener("click", async () => {
        const { data } = await sb.rpc("query_ai_action", { p_id: r.id, p_action: "send_back", p_note: b.querySelector("#qbWhy").value });
        if (!data || !data.ok) return toast("Couldn't send it back", 1); closeModal(); toast("Sent back"); LOAD.queries();
      });
      return;
    }
    if (e.target.closest("[data-qwrong]")) {
      if (!(await ask({ title: "Mark this AI decision as wrong?", text: "It counts in Sir's AI record. If the login shouldn't exist, pause it from the student's profile.", ok: "Mark wrong" }))) return;
      const { data } = await sb.rpc("query_ai_action", { p_id: r.id, p_action: "wrong", p_note: "" }); if (data && data.ok) { toast("Marked"); LOAD.queries(); } return;
    }
    if (e.target.closest("[data-qremail]")) { const { data } = await sb.rpc("query_ai_action", { p_id: r.id, p_action: "retry_mail" }); if (data && data.ok) { toast("The email goes out in the next few minutes"); LOAD.queries(); } return; }
    if (e.target.closest("[data-qselfask]")) { const { data } = await sb.rpc("selfie_ask", { p_query: r.id }); toast(data && data.ok ? "The student is asked for a new selfie in their portal" : "Couldn't ask", !(data && data.ok)); return; }
    const st = e.target.closest("[data-qs]");
    if (st) {
      const patch = { status: st.dataset.qs }; if (st.dataset.qs !== "new") { patch.handled_by = ME.id; patch.handled_at = new Date().toISOString(); }
      const { error } = await sb.from("queries").update(patch).eq("id", r.id);
      if (error) return toast(error.message, 1);
      toast(st.dataset.qs === "closed" ? "Closed" : st.dataset.qs === "new" ? "Reopened" : "Marked as contacted"); LOAD.queries(); loadStats(); return;
    }
    if (e.target.closest("[data-qslip]")) return openSlip(r, row);
    /* Part 3: the campus TA confirms the student is on their roster, moves it to the right campus, or rejects it */
    const qv = e.target.closest("[data-qv]");
    if (qv) {
      const reject = qv.dataset.qv === "reject"; let note = null;
      if (reject) {
        const b = modal(`${r.name} isn't on your roster?`, `<form id="qvF" novalidate><p class="hint">The registration is closed and no login is made. If they study at another of Sir Fazil's campuses, use <b>Wrong campus</b> instead so that campus's TA gets it.</p>
          <div class="fld"><label for="qvN">Note <small>(optional, for Sir)</small></label><input id="qvN" maxlength="300" placeholder="e.g. Not in any of my batches; number doesn't answer"></div>
          <button class="btn" type="submit">Not on my roster</button></form>`);
        note = await new Promise(res => b.querySelector("#qvF").addEventListener("submit", ev => { ev.preventDefault(); res(b.querySelector("#qvN").value.trim()); closeModal(); }, { once: true }));
      }
      const { data } = await sb.rpc("query_verify", { p_id: r.id, p_action: reject ? "reject" : "confirm", p_note: note });
      if (!data || !data.ok) return toast(data && data.reason === "campus_not_yours" ? "Only a TA of that campus can confirm it. Use Wrong campus to send it there." : "Couldn't save it", 1);
      toast(reject ? "Closed: not on your roster" : `${r.name} confirmed. You can create the logins now.`); LOAD.queries(); loadStats(); return;
    }
    if (e.target.closest("[data-qmove]")) {
      const opts = CAMPUSES.filter(c => c.active && c.id !== r.campus_id).map(c => `<option value="${c.id}">${esc(c.name)}</option>`).join("");
      const b = modal(`Move ${r.name} to the right campus`, `<form id="qmF" novalidate><p class="hint">For example a TPC Bahadurabad student who chose "Online, directly with Sir". That campus's TA gets it to confirm.</p>
        <div class="fld"><label for="qmC">Where they really study</label><select id="qmC">${opts}</select></div>
        <div class="fld"><label for="qmN">Note for the next TA <small>(optional)</small></label><input id="qmN" maxlength="300" placeholder="e.g. Said they're in the 5 pm batch at Bahadurabad"></div>
        <div class="msg msg--bad" id="qmE" hidden></div><button class="btn" type="submit">Move it</button></form>`);
      b.querySelector("#qmF").addEventListener("submit", async ev => {
        ev.preventDefault();
        const { data } = await sb.rpc("query_verify", { p_id: r.id, p_action: "move", p_campus: b.querySelector("#qmC").value, p_note: b.querySelector("#qmN").value.trim() || null });
        if (!data || !data.ok) return showErr(b.querySelector("#qmE"), "Couldn't move it. Try again.");
        closeModal(); toast(`Moved to ${campusName(b.querySelector("#qmC").value)}. Its TA has been told.`); LOAD.queries(); loadStats();
      });
      return;
    }
    if (e.target.closest("[data-qself]")) {
      const { data } = await sb.rpc("query_selfie", { p_id: r.id });
      if (!data) return toast("The selfie has been deleted (60 days after the decision).", 1);
      modal(`${r.name} · selfie`, `<div class="q-selfie"><img alt="Selfie ${esc(r.name)} took when registering" src="data:image/jpeg;base64,${data}"></div><p class="hint">Taken live with the phone camera when the form was sent. It's deleted 60 days after you decide.</p>`);
      return;
    }
    if (e.target.closest("[data-qrenew]")) {
      if (!(await ask({ title: `Approve ${r.name}'s renewal?`, text: `This confirms the fee${r.renew_month ? " for " + r.renew_month : ""} on ${r.name.split(" ")[0]}'s record and tells them in their portal. The slip is deleted automatically after 24 hours.`, ok: "Approve renewal" }))) return;
      const { data, error } = await sb.rpc("approve_renewal", { p_query: r.id });
      if (error || !data || !data.ok) return toast("Couldn't approve it" + (error ? ": " + error.message : ""), 1);
      toast(`${r.name.split(" ")[0]}'s renewal is approved`); LOAD.queries(); loadStats(); return;
    }
    if (e.target.closest("[data-qdel]")) {
      if (!(await deleteQuery(r.id, r.name, "query", r.slip_path, r.student_id ? "Their login and portal stay as they are." : "Use Close instead if you might need it later."))) return;
      row.classList.add("row--gone"); setTimeout(() => { QROWS = QROWS.filter(x => x.id !== r.id); renderQueries(); }, 260);
      return;
    }
    if (e.target.closest("[data-qmake]")) return openMake(r);
    const ql = e.target.closest("[data-qlogin]"); if (ql) return openLogin(r, ql.dataset.qlogin);
    if (e.target.closest("[data-qassign]")) {
      const { data: tas } = await sb.from("profiles").select("id, full_name, login_id").eq("role", "assistant").eq("status", "active").order("full_name");
      const b = modal("Reassign " + r.name, `<div class="fld"><label for="raTo">Give this query to</label><select id="raTo">${(tas || []).map(t => `<option value="${t.id}"${t.id === r.assigned_to ? " selected" : ""}>${esc(t.full_name)} · ${esc(t.login_id)}</option>`).join("")}</select></div><button class="btn btn--wide" id="raGo">Reassign</button>`);
      $("#raGo", b).onclick = async () => {
        const { error } = await sb.rpc("reassign_query", { p_id: r.id, p_to: $("#raTo", b).value });
        if (error) return toast(error.message, 1); closeModal(); toast("Reassigned"); LOAD.queries();
      };
    }
  });

  /* ================================================================= STUDENTS */
  const andList = a => a.length < 2 ? (a[0] || "") : a.slice(0, -1).join(", ") + " and " + a[a.length - 1];
  /* kids: for a parent who already had a login, every child on it (oldest first) so the message names them all */
  function credCard(kind, name, id, pw, phone, email, mailed, extra, kids, opt) {
    const where = kind === "assistant" ? C.ADMIN_URL : kind === "parent" ? C.SITE + "/parent" : C.SITE + "/portal";
    const label = { student: "Student portal", parent: "Parent access", assistant: "Assistant panel" }[kind];
    const sibling = kind === "parent" && !pw;
    const pName = kind === "parent" && name && !/^parent of /i.test(name) ? " " + name : "";
    let msg;
    if (sibling) {
      const all = (kids && kids.length ? kids : [extra]).filter(Boolean), others = all.filter(k => k !== extra);
      msg = `Assalam o Alaikum${pName}!\n\nWelcome back to Sir Mohammad Fazil Maniya's O Level & IGCSE Islamiyat classes. ${extra || "Your child"} has now joined too${others.length ? `, alongside ${andList(others)}` : ""}.\n\n`
        + `There's no new login to remember. ${extra || "Your child"} has been added to the parent access you already have:\n\nID: ${id}\nPassword: the same one you already use${others.length ? ` for ${andList(others)}` : ""}\n\n`
        + `Sign in here: ${where}\nAt the top, tap a child's name to switch between ${all.length > 1 ? andList(all) : "your children"}. Each child's marks, Sir's comments, attendance and class position are shown separately.\n\n`
        + `Forgot the password? Just reply here and we'll send you a new one.`;
    } else if (kind === "parent") {
      msg = `Assalam o Alaikum${pName}!\n\nHere is your parent access for ${extra || "your child"} with Sir Mohammad Fazil Maniya (O Level & IGCSE Islamiyat).\n\nID: ${id}\nPassword: ${pw}\n\nSign in here: ${where}\nYou'll see marks, Sir's comments, attendance and class position. If a brother or sister joins later, they're added to this same login.\n\nPlease keep it private.`;
    } else msg = kind === "assistant"
        ? `Assalam o Alaikum ${name}! Your assistant panel login for Sir Mohammad Fazil Maniya:\n\nID: ${id}\nPassword: ${pw}\n\nSign in: ${where}\n\nPlease keep it private.`
        : `Assalam o Alaikum ${name}! Your student portal login for Sir Mohammad Fazil Maniya's Islamiyat classes:\n\nID: ${id}\nPassword: ${pw}\n\nSign in: ${where}\n\nNotes, recorded lectures, timed papers and AI checking are all inside. Please keep it private.`;
    /* emailed first; WhatsApp is one button. The number box only opens when there is no email, or the number is missing */
    const viaMail = mailed === true || mailed === "queued";
    const state = mailed === true ? `Emailed to ${esc(email || "their address")} ✓` : mailed === "queued" ? `Emailing ${esc(email)}…`
      : mailed === "low" ? "Today's emails are nearly used up. Send this one on WhatsApp." : email ? "The email didn't go. Send it on WhatsApp." : "No email address. Send it on WhatsApp.";
    return `<div class="cred" data-msg="${esc(msg)}"${opt && opt.uid ? ` data-uid="${esc(opt.uid)}" data-mail="${esc(email || "")}"` : ""}${opt && opt.q && kind === "parent" ? ` data-pq="${esc(opt.q)}"` : ""}><h4>${label}: ${esc(name)}</h4><p data-credst aria-live="polite">${state}</p>
      ${sibling ? `<p>${esc(extra || "The new child")} was added to the login this parent already has.</p>` : ""}
      <div class="cred__f"><span>ID</span><b>${esc(id)}</b><button class="cred__c" type="button" data-copy="${esc(id)}">Copy</button></div>
      ${pw ? `<div class="cred__f"><span>Password</span><b>${esc(pw)}</b><button class="cred__c" type="button" data-copy="${esc(pw)}">Copy</button></div>` : `<div class="cred__f"><span>Password</span><b class="cred__same">Same as before (existing parent login)</b></div>`}
      <label class="cred__f cred__wa"${viaMail ? " hidden" : ""}><span>WhatsApp</span><input type="tel" inputmode="tel" autocomplete="off" value="${esc(phone || "")}" placeholder="Type the number: 03xx xxxxxxx" aria-label="WhatsApp number to send to"><em class="cred__ed">Edit</em></label>
      <div class="cred__btns"><button class="mini mini--wa" type="button" data-wa>${ICON.wa}${viaMail ? "Also send on WhatsApp" : "Send on WhatsApp"}</button><button class="mini" type="button" data-copy="${esc(msg)}">Copy message</button></div></div>`;
  }
  /* sends the emails of the cards just shown, and writes on each card what happened */
  async function sendCredMail(host) {
    const cards = $$(".cred[data-uid]", host).filter(c => /^Emailing/.test($("[data-credst]", c).textContent)); if (!cards.length) return;
    const x = await fn("admin-users", { action: "send_mail", user_ids: cards.map(c => c.dataset.uid) });
    cards.forEach(c => {
      const st = x && x.ok && x.state[c.dataset.uid], p = $("[data-credst]", c);
      if (st === "sent") p.textContent = `Emailed to ${c.dataset.mail} ✓`;
      else if (st === "failed") { p.textContent = `Couldn't email ${c.dataset.mail}. Send it on WhatsApp.`; $(".cred__wa", c).hidden = false; }
      else p.textContent = `The email to ${c.dataset.mail} is waiting and goes out by itself. In a hurry? Send it on WhatsApp.`;
    });
  }
  /* one way to make logins, for the Add a student form and for a registration */
  async function makeLogins(v, err, btn, label, r) {
    if (v.full_name.length < 2) return showErr(err, "Enter the student's name.");
    if (digits(v.phone).length < 10) return showErr(err, "Enter the student's WhatsApp number.");
    /* both numbers are needed, and they must be different (the server and the database check this too) */
    if (digits(v.parent_phone).length < 10) return showErr(err, "Enter the parent's phone number.");
    if (digits(v.parent_phone).slice(-10) === digits(v.phone).slice(-10)) return showErr(err, "The parent's number must be different from the student's.");
    if (!v.campus_id) return showErr(err, "Choose a campus.");
    /* emails are optional; only stop if one was typed and looks wrong (the server would quietly drop it) */
    const okMail = m => !m || /^[^\s@]+@[^\s@]+\.[^\s@]{2,}$/.test(m);
    if (!okMail(v.email)) return showErr(err, "The student email doesn't look right. Fix it, or leave it empty.");
    if (!okMail(v.parent_email)) return showErr(err, "The parent email doesn't look right. Fix it, or leave it empty.");
    showErr(err, ""); btn.disabled = true; btnText(btn, "Creating…");
    /* pressing Create on a registration is the TA saying the student is on their roster: recorded in their name first */
    if (r && r.verify_state === "pending") {
      const { data } = await sb.rpc("query_verify", { p_id: r.id, p_action: "confirm", p_note: null });
      if (!data || !data.ok) { btn.disabled = false; btnText(btn, label); return showErr(err, data && data.reason === "campus_not_yours" ? REASON.campus_not_yours + " Use Wrong campus to send it to the right TA." : "Couldn't confirm it. Try again."); }
      r.verify_state = "confirmed";
    }
    const x = await fn("admin-users", { action: "create_student", ...v });
    btn.disabled = false; btnText(btn, label);
    if (!x || !x.ok) { showErr(err, REASON[x && x.reason] || "Couldn't create it: " + ((x && (x.detail || x.reason)) || "unknown")); return null; }
    const m = x.mailed || {}, s = x.student, p = x.parent;
    toast("Logins created"); LOADED.students && LOAD.students(); loadStats(); LOADED.queries && LOAD.queries();
    return credCard("student", s.name, s.login_id, s.password, s.phone, s.email, m.student, null, null, { uid: s.id, q: v.query_id })
      + (p ? credCard("parent", (p.existing && p.name) || v.parent_name || "Parent of " + s.name, p.login_id, p.password, p.phone, p.email, m.parent, s.name, p.children, { uid: p.id, q: v.query_id }) : "");
  }
  /* a registration: check the details, one button, done */
  async function openMake(r) {
    const mine = CAMPUSES.filter(c => c.active && MYCAMPUS.includes(c.id)), syl = (String(r.syllabus || "").match(/2058|0493/) || ["2058"])[0];
    const val = v => `value="${esc(v || "")}"`, a = r.ai || {};
    const b = modal(`Create login · ${r.name}`, `<form id="qkF" novalidate>
      ${r.verify_state === "pending" ? `<p class="hint">Creating it also confirms ${esc(r.name.split(" ")[0])} is on your roster at <b>${esc(campusName(r.campus_id))}</b>.</p>` : ""}
      ${AI_TA_STATES.includes(r.ai_state) ? `<p class="q-dup">Slip: ${esc(AI_LABEL[r.ai_state] || r.ai_state)}${a.reason ? ". " + esc(a.reason) : ""}. Check the fee before you create the login.</p>` : ""}
      <div class="grid2"><div class="fld"><label for="qkN">Student name</label><input id="qkN" ${val(r.name)}></div>
        <div class="fld"><label for="qkP">Student WhatsApp</label><input id="qkP" type="tel" inputmode="tel" ${val(r.phone)}></div>
        <div class="fld"><label for="qkE">Student email</label><input id="qkE" type="email" inputmode="email" ${val(r.email)} placeholder="The login is emailed here"></div>
        <div class="fld"><label for="qkC">Campus</label><select id="qkC"${r.campus_id ? " disabled" : ""}>${r.campus_id ? `<option value="${r.campus_id}">${esc(campusName(r.campus_id))}</option>` : `<option value="">Choose a campus</option>` + mine.map(c => `<option value="${c.id}">${esc(c.name)}</option>`).join("")}</select></div>
        <div class="fld"><label for="qkPP">Parent phone</label><input id="qkPP" type="tel" inputmode="tel" ${val(r.parent_phone)}></div>
        <div class="fld"><label for="qkPE">Parent email <small>(optional)</small></label><input id="qkPE" type="email" inputmode="email" ${val(r.parent_email)} placeholder="Empty: send on WhatsApp"></div>
        <div class="fld"><label for="qkS">Syllabus</label><select id="qkS"><option value="2058"${syl === "2058" ? " selected" : ""}>O Level 2058</option><option value="0493"${syl === "0493" ? " selected" : ""}>IGCSE 0493</option></select></div></div>
      <p class="hint" id="qkL"></p><div class="msg msg--bad" id="qkX" hidden></div>
      <button class="btn btn--wide" type="submit">Create login and send</button></form>`);
    sb.rpc("mail_level").then(({ data }) => { const l = $("#qkL"); if (l && data) l.textContent = levelText(data); });
    const f = b.querySelector("#qkF"), g = id => b.querySelector(id).value.trim();
    f.addEventListener("submit", async ev => {
      ev.preventDefault();
      const html = await makeLogins({ full_name: g("#qkN"), phone: g("#qkP"), email: g("#qkE"), campus_id: g("#qkC"), syllabus: g("#qkS"), exam_session: r.exam_session || "",
        school: r.school || "", gr_no: r.gr_no || "", gr_kind: r.gr_kind || null, parent_name: r.parent_name || "", parent_phone: g("#qkPP"), parent_email: g("#qkPE"), note: "", query_id: r.id },
        b.querySelector("#qkX"), f.querySelector(".btn"), "Create login and send", r);
      if (html) { const h = modal(`Login ready · ${r.name}`, html); sendCredMail(h); }
    });
  }
  const levelText = d => d.level === 1 ? `${d.left} emails left today: student and parent are both emailed.` : d.level === 2 ? `${d.left} emails left today: the student is emailed, the parent goes on WhatsApp.` : `Only ${d.left} emails left today, kept for logins the AI makes. Send this one on WhatsApp.`;
  /* the login of someone already enrolled, to send on WhatsApp or by email */
  async function openLogin(r, who) {
    const b = modal(who === "parent" ? "Parent login" : "Student login", skel(2));
    const show = async email => {
      const x = await fn("admin-users", { action: "login_card", query_id: r.id, who, email });
      if (!x || !x.ok) { b.innerHTML = `<div class="msg msg--bad">${x && x.reason === "no_copy" ? "There's no saved copy of this login. Give them a new password from Students." : x && x.reason === "no_parent" ? "This student has no parent login." : "Couldn't open it. Try again."}</div>`; return; }
      b.innerHTML = credCard(who, x.name, x.login_id, x.password, x.phone, x.email, x.sent === "sent" ? true : false, who === "parent" ? x.child : null, null, { q: r.id });
      const st = $("[data-credst]", b);
      if (!email && x.email) { st.textContent = `Not sent yet. Email: ${x.email}`; const e = document.createElement("button"); e.type = "button"; e.className = "mini"; e.textContent = "Email it"; $(".cred__btns", b).prepend(e); e.onclick = () => { e.disabled = true; e.textContent = "Emailing…"; show(true).then(() => LOAD.queries()); }; }
    };
    await show(false);
  }
  /* WhatsApp from a login card: uses whatever number is in the card, so a missing one can be typed in */
  document.addEventListener("click", e => {
    const b = e.target.closest("[data-wa]"); if (!b) return;
    const card = b.closest(".cred"), inp = card.querySelector(".cred__wa input"), n = waNum(inp.value);
    if (n.length < 11) { card.querySelector(".cred__wa").hidden = false; inp.focus(); inp.setAttribute("aria-invalid", "true"); return toast("Type the WhatsApp number first", 1); }
    inp.removeAttribute("aria-invalid");
    window.open(waLink(inp.value, card.dataset.msg), "_blank", "noopener");
    if (card.dataset.pq) sb.rpc("parent_login_sent", { p_query: +card.dataset.pq }).then(() => LOADED.queries && LOAD.queries());
  });
  document.addEventListener("click", async e => {
    const c = e.target.closest("[data-copy]"); if (!c) return;
    try { await navigator.clipboard.writeText(c.dataset.copy); toast("Copied"); } catch (er) { toast("Couldn't copy on this device", 1); }
  });

  $("#fStu").addEventListener("submit", async e => {
    e.preventDefault();
    const err = $("#sErr"), btn = $("#fStu .btn");
    const v = { full_name: $("#sName").value.trim(), phone: $("#sPhone").value.trim(), syllabus: $("#sSyl").value, campus_id: $("#sCampus").value, exam_session: $("#sSession").value,
      email: $("#sEmail").value.trim(), school: $("#sSchool").value.trim(), gr_no: $("#sGr").value.trim(), gr_kind: $("#sGr").dataset.kind || null, parent_name: $("#pName").value.trim(), parent_phone: $("#pPhone").value.trim(), parent_email: $("#pEmail").value.trim(),
      note: $("#sNote").value.trim(), query_id: $("#sQuery").value || null };
    const html = await makeLogins(v, err, btn, "Create the logins"); if (!html) return;
    $("#sCred").innerHTML = html; $("#fStu").reset(); $("#sQuery").value = ""; $("#sGr").dataset.kind = "";
    $("#sCred").scrollIntoView({ behavior: "smooth", block: "nearest" }); sendCredMail($("#sCred"));
  });

  let SROWS = [];
  /* students still on an academy with no branch picked (The Professionals Core before it was split) */
  let BR_UNSET = [];
  async function loadBranchUnset() {
    if (!isAdmin()) return;
    const { data } = await sb.rpc("branch_unset"); BR_UNSET = Array.isArray(data) ? data : [];
    const b = $("#brBanner"), n = BR_UNSET.length; b.hidden = !n;
    if (n) b.innerHTML = `<b>${n} ${n === 1 ? "student needs" : "students need"} a branch</b><span>${esc([...new Set(BR_UNSET.map(r => r.brand))].join(", "))} now has a campus for each branch. Pick ${n === 1 ? "theirs" : "each one's"} so the right assistant gets their papers and attendance.</span>`;
  }
  $("#brBanner").addEventListener("click", () => {
    const b = modal("Pick each student's branch", `<p class="hint">Their marks, papers and login stay the same. Only the campus changes.</p><div class="br-list">${BR_UNSET.map(r => {
      const opts = CAMPUSES.filter(c => c.brand === r.brand && c.active && c.id !== r.campus_id);
      return `<div class="br-row" data-br="${r.id}"><span><b>${esc(r.name)}</b><small class="mono">${esc(r.login_id)}</small></span><select aria-label="Branch for ${esc(r.name)}"><option value="">Pick a branch</option>${opts.map(c => `<option value="${c.id}">${esc(c.name.replace(r.brand, "").replace(/^\s*\(|\)\s*$/g, "") || c.name)}</option>`).join("")}</select><span class="br-ok" aria-live="polite"></span></div>`; }).join("")}</div>
      <button class="btn btn--wide" type="button" id="brDone" style="margin-top:14px">Done</button>`);
    b.addEventListener("change", async e => {
      const row = e.target.closest("[data-br]"); if (!row || !e.target.value) return; const ok = row.querySelector(".br-ok"); ok.textContent = "…";
      const { data } = await sb.rpc("branch_set", { p_student: row.dataset.br, p_campus: e.target.value });
      ok.textContent = data && data.ok ? "✓ saved" : "✗ not saved"; ok.className = "br-ok " + (data && data.ok ? "ok" : "bad");
    });
    b.querySelector("#brDone").onclick = () => { closeModal(); SIR_STU = null; loadBranchUnset(); LOAD.students(); };
  });
  LOAD.students = () => (LOAD._stu = (async () => {
    loadBranchUnset();
    $("#stHost").innerHTML = skel(5);
    let q = sb.from("students").select("id, syllabus, exam_session, campus_id, school, gr_no, parent_phone, note, joined_at, max_devices, last_renewal, p:profiles!students_id_fkey(login_id, full_name, phone, email, status, last_seen_at), parents:parent_links(parent:profiles!parent_links_parent_id_fkey(id, login_id, full_name, phone, last_seen_at))").order("joined_at", { ascending: false }).limit(1000);
    if ($("#stCampus").value) q = q.eq("campus_id", $("#stCampus").value);
    if ($("#stSyl").value) q = q.eq("syllabus", $("#stSyl").value);
    const { data, error } = await q;
    if (error) return $("#stHost").innerHTML = `<div class="msg msg--bad">${esc(error.message)}</div>`;
    SROWS = (data || []).filter(r => r.p); renderStudents();
  })());
  /* search by ID ("MFM-1042", "xa1042" or just "1042"), name or phone */
  /* GR / roll numbers: compared without spaces, dashes or leading zeros, any case ("GR-0536" = "536") */
  const grKey = v => String(v || "").toLowerCase().replace(/^gr\s*/, "").replace(/[\s\-\/.#]/g, "").replace(/^0+(?=\w)/, "");
  function filteredStudents() {
    const raw = $("#stSearch").value.trim().toLowerCase(), seen = $("#stSeen").value, wk = Date.now() - 7 * 864e5;
    const idq = raw.replace(/^mfm-?/, ""), digits = raw.replace(/\D/g, "");
    const hit = r => {
      if (!raw) return true;
      const id = r.p.login_id.toLowerCase();
      if (/^(mfm-?)?\d+$/.test(raw)) return id === "mfm-" + idq || (raw.length >= 6 && digits && (r.p.phone || "").replace(/\D/g, "").includes(digits)) || id.endsWith("-" + idq) || (!/^mfm/.test(raw) && grKey(r.gr_no) === grKey(raw));
      if (/^gr\s*/.test(raw) && grKey(raw.replace(/^gr\s*/, ""))) return grKey(r.gr_no) === grKey(raw.replace(/^gr\s*/, ""));
      return (r.p.full_name + " " + r.p.login_id + " " + (r.p.phone || "") + " " + (r.gr_no ? "gr " + r.gr_no : "") + " " + (r.parents || []).map(x => x.parent ? x.parent.login_id : "").join(" ")).toLowerCase().includes(raw);
    };
    const mon = feeMonth();
    return SROWS.filter(r => hit(r) && (!seen || (seen === "never" ? !r.p.last_seen_at : seen === "feedue" ? r.p.status === "fee_due"
      : seen === "unpaid" ? r.p.status === "active" && r.last_renewal !== mon : r.p.last_seen_at && new Date(r.p.last_seen_at) > wk)));
  }
  const feeMonth = () => new Date().toLocaleDateString("en-GB", { month: "long", year: "numeric", timeZone: "Asia/Karachi" });
  async function feeMark(ids, due, label) {
    if (!ids.length) return toast(due ? "Nobody here to mark: they're already fee due or paused" : "Nobody to mark paid", 1);
    const mon = feeMonth();
    if (!(await ask(due ? { title: `Mark ${label} fee due for ${mon}?`, text: "Lectures and the AI checker lock. They stay signed in, and they (or their parent) can upload a fee slip from the portal. Approving that renewal in Queries unlocks them.", ok: "Mark fee due", danger: true }
      : { title: `Mark ${label} paid for ${mon}?`, text: "This unlocks the portal without a slip and records the fee for this month.", ok: "Mark paid" }))) return;
    const { data, error } = await sb.rpc("fee_mark", { p_students: ids, p_due: due, p_month: mon });
    if (error || !data || !data.ok) return toast("Couldn't change it", 1);
    toast(due ? `${data.count} marked fee due` : `${data.count} unlocked`); LOAD.students();
  }
  $("#stFeeBulk")?.addEventListener("click", () => {
    const rows = filteredStudents().filter(r => r.p.status === "active");
    feeMark(rows.map(r => r.id), true, rows.length === 1 ? rows[0].p.full_name : `${rows.length} students`);
  });
  function renderStudents() {
    const rows = filteredStudents();
    $("#stuTotal").textContent = rows.length + (rows.length === 1 ? " student" : " students");
    $("#stHost").innerHTML = rows.length ? rows.slice(0, 400).map(r => {
      const par = (r.parents || []).map(x => x.parent).filter(Boolean)[0];
      const st = r.p.status === "active" ? "" : r.p.status === "fee_due" ? `<span class="pill pill--fee">Fee due</span>` : `<span class="pill pill--off">${esc(r.p.status)}</span>`;
      return `<div class="row" data-s="${r.id}">
        <span class="av">${esc(initials(r.p.full_name))}</span>
        <div class="row__m"><b>${esc(r.p.full_name)} ${st}</b>
          <span class="mono">${esc(r.p.login_id)} · ${esc(r.p.phone || "")}</span>
          <span>${esc(campusName(r.campus_id))} · ${esc(r.syllabus || "")}${r.exam_session ? " · " + esc(r.exam_session) : ""} · signed in ${ago(r.p.last_seen_at)}${r.last_renewal ? ` · <b style="display:inline">fee: ${esc(r.last_renewal)}</b>` : ""}</span>
          ${par ? `<span>Parent: ${esc(par.login_id)} · ${esc(par.phone || "")} · signed in ${ago(par.last_seen_at)}</span>` : ""}
          ${r.note ? `<span>Note: ${esc(r.note)}</span>` : ""}</div>
        <div class="row__a">
          <a class="mini mini--wa" href="${waLink(r.p.phone, "Assalam o Alaikum " + r.p.full_name + ", ")}" target="_blank" rel="noopener">${ICON.wa}</a>
          <button class="mini mini--on" data-sview>Profile</button>
          <button class="mini" data-sattn>Attendance</button>
          <button class="mini" data-sreset>New password</button>
          <button class="mini" data-sold title="Paste a password they were sent before: both will work">Old password</button>
          ${par ? `<button class="mini" data-preset="${par.id}">Parent password</button>` : ""}
          <button class="mini" data-sedit>Edit</button>
          <button class="mini mini--fix" data-sfix title="Email a link to send just one thing again">Ask to fix</button>
          ${r.p.status === "active" ? `<button class="mini mini--warn" data-sfee="1" title="Locks lectures and the AI checker; they stay signed in and can upload a slip">Fee due</button>` : r.p.status === "fee_due" ? `<button class="mini mini--ok" data-sfee="0" title="Unlocks without a slip">Mark paid</button>` : ""}
          ${isAdmin() ? (r.p.status === "active" || r.p.status === "fee_due" ? `<button class="mini mini--bad" data-sstat="paused">Pause</button>` : `<button class="mini mini--ok" data-sstat="active">Reactivate</button>`) + `<button class="mini mini--bad" data-sdel>Delete</button>` : ""}
        </div></div>`;
    }).join("") : `<div class="empty">No students here yet.</div>`;
  }
  ["#stCampus", "#stSyl"].forEach(s => $(s).addEventListener("change", () => LOAD.students()));
  ["#stSearch", "#stSeen"].forEach(s => $(s).addEventListener("input", renderStudents));
  $("#stHost").addEventListener("click", async e => {
    const row = e.target.closest("[data-s]"); if (!row) return;
    const r = SROWS.find(x => x.id === row.dataset.s);
    const reset = async (uid, kind, name, child) => {
      if (!(await ask({ title: `Give ${name} a new password?`, text: "The old one stops working straight away.", ok: "New password" }))) return;
      const x = await fn("admin-users", { action: "reset_password", user_id: uid });
      if (!x || !x.ok) return toast(REASON[x && x.reason] || "Couldn't reset it", 1);
      modal("New password", credCard(kind, x.name, x.login_id, x.password, x.phone, x.email, x.mailed, child));
    };
    if (e.target.closest("[data-sfix]")) return openFix({ student: r.id, name: r.p.full_name, phone: r.p.phone, email: r.p.email, pre: [] });
    if (e.target.closest("[data-sview]") || e.target.closest(".row__m b")) return openStudent(r.id);
    if (e.target.closest("[data-sreset]")) return reset(r.id, "student", r.p.full_name);
    /* a password they were sent before (e.g. on WhatsApp) keeps working next to the current one */
    if (e.target.closest("[data-sold]")) {
      const pw = await ask({ title: `Old password for ${r.p.full_name}`, text: "Paste the password they were sent before. Both it and the current one will work.", ok: "Save", input: { label: "Old password", placeholder: "MFM-2058-…" } });
      if (!pw) return;
      const { data: x } = await DB.rpc("alt_password_set", { p_user: r.id, p_pw: pw });
      if (!x || !x.ok) return toast(x && x.reason === "short" ? "That password is too short" : "Couldn't save it", 1);
      return toast(x.same ? "That's already their current password" : "Saved. Both passwords work now");
    }
    const pr = e.target.closest("[data-preset]");
    if (pr) { const par = r.parents.map(x => x.parent).find(p => p && p.id === pr.dataset.preset); return reset(par.id, "parent", par.full_name, r.p.full_name); }
    const sf = e.target.closest("[data-sfee]");
    if (sf) return feeMark([r.id], sf.dataset.sfee === "1", r.p.full_name);
    const ss = e.target.closest("[data-sstat]");
    if (ss) {
      if (ss.dataset.sstat !== "active" && !(await ask({ title: `Pause ${r.p.full_name}?`, text: "They're signed out of every device and can't open the portal until you reactivate them.", ok: "Pause", danger: true }))) return;
      const x = await fn("admin-users", { action: "set_status", user_id: r.id, status: ss.dataset.sstat });
      if (!x || !x.ok) return toast("Couldn't change it", 1); toast(ss.dataset.sstat === "active" ? "Reactivated" : "Paused"); return LOAD.students();
    }
    if (e.target.closest("[data-sdel]")) {
      if (!(await ask({ title: `Delete ${r.p.full_name} for good?`, text: "Their login, attendance and papers are removed. If their parent has no other children here, the parent login goes too. This can't be undone.", ok: "Delete", danger: true, word: "DELETE" }))) return;
      const x = await fn("admin-users", { action: "delete_user", user_id: r.id });
      if (!x || !x.ok) return toast("Couldn't delete", 1);
      toast(x.parents_removed && x.parents_removed.length ? `Deleted, with their parent login ${x.parents_removed.join(", ")} (no other children)` : "Student deleted");
      loadStats(); return LOAD.students();
    }
    if (e.target.closest("[data-sattn]")) {
      const { data: a } = await sb.from("attendance").select("class_date, status").eq("student_id", r.id).order("class_date", { ascending: false }).limit(60);
      const n = s => (a || []).filter(x => x.status === s).length;
      return modal("Attendance · " + r.p.full_name, (a && a.length) ? `<div class="stats"><div class="stat"><b>${n("present")}</b><span>Present</span></div><div class="stat stat--warn"><b>${n("absent")}</b><span>Absent</span></div><div class="stat"><b>${n("late")}</b><span>Late</span></div></div>` +
        a.map(x => `<div class="row"><div class="row__m"><b>${new Date(x.class_date + "T00:00").toLocaleDateString("en-GB", { weekday: "short", day: "numeric", month: "short" })}</b></div><span class="pill ${x.status === "present" ? "pill--on" : x.status === "absent" ? "pill--off" : "pill--warn"}">${x.status}</span></div>`).join("")
        : `<div class="empty">No marked classes yet.</div>`);
    }
    if (e.target.closest("[data-sedit]")) {
      const mine = CAMPUSES.filter(c => MYCAMPUS.includes(c.id));
      const b = modal("Edit · " + r.p.full_name, `<div class="grid2"><div class="fld"><label>Syllabus</label><select id="eSyl">${["2058", "0493"].map(s => `<option${s === r.syllabus ? " selected" : ""}>${s}</option>`).join("")}</select></div>
        <div class="fld"><label>Campus</label><select id="eCampus">${mine.map(c => `<option value="${c.id}"${c.id === r.campus_id ? " selected" : ""}>${esc(c.name)}</option>`).join("")}</select></div></div>
        <div class="grid2"><div class="fld"><label>Exam session</label><input id="eSes" value="${esc(r.exam_session || "")}"></div><div class="fld"><label>School</label><input id="eSchool" value="${esc(r.school || "")}"></div></div>
        <div class="fld"><label>GR / roll number</label><input id="eGr" maxlength="30" value="${esc(r.gr_no || "")}"></div>
        <div class="fld"><label>Private note</label><input id="eNote" value="${esc(r.note || "")}"></div><button class="btn btn--wide" id="eGo">Save</button>`);
      $("#eGo", b).onclick = async () => {
        const { error } = await sb.from("students").update({ syllabus: $("#eSyl", b).value, campus_id: $("#eCampus", b).value, exam_session: $("#eSes", b).value.trim() || null, school: $("#eSchool", b).value.trim() || null, gr_no: $("#eGr", b).value.trim() || null, note: $("#eNote", b).value.trim() || null }).eq("id", r.id);
        if (error) return toast(error.message, 1); closeModal(); toast("Saved"); LOAD.students();
      };
    }
  });

  /* ================================================================= ATTENDANCE */
  let AROWS = [], AMARK = {}, ASAVED = {};
  $("#aDate").value = todayPK();
  LOAD.attendance = async () => {
    APREV["#aCampus"] = $("#aCampus").value; APREV["#aDate"] = $("#aDate").value;
    const campus = $("#aCampus").value, date = $("#aDate").value;
    if (!campus) return $("#aHost").innerHTML = `<div class="empty">No campus assigned to you yet. Ask Sir Fazil to add one.</div>`;
    $("#aHost").innerHTML = skel(6);
    const { data: st } = await sb.from("students").select("id, syllabus, gr_no, p:profiles!students_id_fkey(full_name, login_id, status)").eq("campus_id", campus);
    AROWS = (st || []).filter(r => r.p && r.p.status === "active").sort((a, b) => a.p.full_name.localeCompare(b.p.full_name));
    $("#aGrMsg").textContent = ""; $("#aGrMsg").className = "att-grmsg";
    const { data: att } = AROWS.length ? await sb.from("attendance").select("student_id, status").eq("class_date", date).in("student_id", AROWS.map(r => r.id)) : { data: [] };
    ASAVED = {}; (att || []).forEach(a => { ASAVED[a.student_id] = a.status; }); AMARK = { ...ASAVED };
    renderAtt();
  };
  /* the GR box also filters the list as you type (GR, name or ID) */
  let AFIND = "";
  const aShown = () => { const q = AFIND.trim().toLowerCase(); if (!q) return AROWS; const k = grKey(q);
    return AROWS.filter(r => (r.gr_no && grKey(r.gr_no).startsWith(k)) || r.p.full_name.toLowerCase().includes(q) || r.p.login_id.toLowerCase().includes(q)); };
  function renderAtt() {
    const SHOWN = aShown();
    $("#aHost").innerHTML = !AROWS.length ? `<div class="empty">No active students in this campus yet.</div>` : !SHOWN.length ? `<div class="empty">No student matches "${esc(AFIND)}".</div>` : SHOWN.map((r, i) => `<div class="att${(AMARK[r.id] || "") !== (ASAVED[r.id] || "") ? " dirty" : ""}" data-a="${r.id}">
      <span class="att__no">${i + 1}</span><span class="av">${esc(initials(r.p.full_name))}</span><div class="att__n"><b>${esc(r.p.full_name)}</b><span>${esc(r.p.login_id)}${r.gr_no ? ` · GR <b class="mono">${esc(r.gr_no)}</b>` : ""} · ${esc(r.syllabus || "")}</span></div>
      <div class="seg3">${["present", "absent", "late"].map(v => `<button type="button" data-v="${v}" class="${AMARK[r.id] === v ? "on" : ""}">${v[0].toUpperCase() + v.slice(1)}</button>`).join("")}</div></div>`).join("");
    const n = AROWS.filter(r => (AMARK[r.id] || "") !== (ASAVED[r.id] || "")).length;
    $("#aSave").hidden = !n; document.body.classList.toggle("saving", !!n); $("#aSaveTxt").textContent = n + (n === 1 ? " change" : " changes") + " not saved";
    const c = s => AROWS.filter(r => AMARK[r.id] === s).length, un = AROWS.length - c("present") - c("absent") - c("late");
    $("#aTally").innerHTML = AROWS.length ? `<b class="t-p">${c("present")}</b> present · <b class="t-a">${c("absent")}</b> absent · <b class="t-l">${c("late")}</b> late${un ? ` · ${un} not marked` : ""}` : "";
  }
  $("#aHost").addEventListener("click", e => {
    const b = e.target.closest("[data-v]"); if (!b) return;
    const id = b.closest("[data-a]").dataset.a; AMARK[id] = AMARK[id] === b.dataset.v ? undefined : b.dataset.v; renderAtt();
  });
  /* type a GR / roll number + Enter: marks that student (Present unless Absent or Late is picked); the name shows so a slip is caught */
  let AGRS = "present";
  $("#aGrSeg").addEventListener("click", e => { const b = e.target.closest("[data-v]"); if (!b) return; AGRS = b.dataset.v; $$("#aGrSeg [data-v]").forEach(x => x.classList.toggle("mini--on", x === b)); $("#aGr").focus(); });
  $("#aGr").addEventListener("input", () => { AFIND = $("#aGr").value; renderAtt(); });
  $("#aGrForm").addEventListener("submit", e => {
    e.preventDefault();
    const inp = $("#aGr"), v = inp.value.trim(), msg = $("#aGrMsg"); if (!v) return;
    let hits = AROWS.filter(r => r.gr_no && grKey(r.gr_no) === grKey(v));
    if (!hits.length && aShown().length === 1) hits = aShown();   /* a name or ID that leaves one student */
    if (hits.length !== 1) { msg.className = "att-grmsg bad"; msg.textContent = hits.length ? `GR ${v} belongs to ${hits.length} students here: tap the right one below.` : `No student with GR ${v} at this campus.`; inp.select(); return; }
    const r = hits[0]; AMARK[r.id] = AGRS; renderAtt();
    msg.className = "att-grmsg ok"; msg.textContent = `${r.gr_no ? "GR " + r.gr_no : r.p.login_id} · ${r.p.full_name} · ${AGRS[0].toUpperCase() + AGRS.slice(1)}`;
    inp.value = ""; AFIND = ""; renderAtt(); inp.focus();
    const row = $(`[data-a="${r.id}"]`); if (row) { row.classList.remove("flash"); void row.offsetWidth; row.classList.add("flash"); }
  });
  $("#aAllP").addEventListener("click", () => { AROWS.forEach(r => { if (!AMARK[r.id]) AMARK[r.id] = "present"; }); renderAtt(); });
  $("#aClear").addEventListener("click", () => { AMARK = { ...ASAVED }; renderAtt(); });
  ["#aCampus", "#aDate"].forEach(s => $(s).addEventListener("change", async () => {
    if (!$("#aSave").hidden && !(await ask({ title: "Leave without saving?", text: "You've marked attendance that isn't saved yet.", ok: "Discard and switch", danger: true }))) { $(s).value = APREV[s]; return; }
    APREV[s] = $(s).value;
    try { localStorage.setItem("mfm-att-campus", $("#aCampus").value); } catch (e) {}
    LOAD.attendance();
  }));
  $("#aSaveBtn").addEventListener("click", async () => {
    const date = $("#aDate").value, btn = $("#aSaveBtn");
    if (date > todayPK()) return toast("You can't mark a future date.", 1);
    const up = [], del = [];
    AROWS.forEach(r => { const a = AMARK[r.id] || "", b = ASAVED[r.id] || ""; if (a === b) return; if (a) up.push({ student_id: r.id, class_date: date, status: a }); else del.push(r.id); });
    btn.disabled = true; btnText(btn, "Saving…");
    let error = null;
    if (up.length) ({ error } = await sb.from("attendance").upsert(up, { onConflict: "student_id,class_date" }));
    if (!error && del.length) ({ error } = await sb.from("attendance").delete().eq("class_date", date).in("student_id", del));
    btn.disabled = false; btnText(btn, "Save attendance");
    if (error) return toast(error.message, 1);
    toast(up.length ? "Attendance saved. Parents notified" : "Attendance saved"); LOAD.attendance(); loadStats();
  });

  /* ================================================================= PAPERS */
  let PROWS = [];
  const P_STATUS = { awaiting_ta: "waiting for approval", marking: "AI checking", ai_done: "AI-marked", pending_review: "needs marks", approved: "approved", returned: "returned", incomplete: "missing question" };
  let TAR = "both";   /* what assistants may recheck with: none | standard | both (Sir always has both) */
  LOAD.papers = async () => {
    try { const { data: tr } = await sb.rpc("ta_recheck_get"); if (tr && tr.ok) TAR = tr.mode; } catch (e) {}
    $("#pHost").innerHTML = skel(3);
    if (!isAdmin()) {
      const off = CAMPUSES.filter(c => MYCAMPUS.includes(c.id) && !c.papers_to_assistants).map(c => c.name);
      $("#pIntro").textContent = off.length ? `Sir Fazil has paused papers for ${off.join(", ")}. Those don't appear here.` : "Tests from your campuses wait here for approval before students see their marks.";
    }
    let q = sb.from("submissions").select("*, student:students(id, p:profiles!students_id_fkey(full_name, login_id))").order("created_at", { ascending: false }).limit(100);
    const ps = $("#pStatus").value;
    if (ps === "mine") q = q.eq("assigned_to", ME.id); else if (ps === "ta") q = q.not("assigned_to", "is", null).in("status", ["pending_review", "ai_done"]); else if (ps === "review") q = q.or("status.in.(pending_review,ai_done),batch_state.eq.ta"); else if (ps === "spot") q = q.eq("spot_state", "pending"); else if (ps === "ready") q = q.eq("ta_gate", true).eq("status", "approved").eq("held", true); else if (ps !== "all") q = q.eq("status", ps);
    if ($("#pCampus").value) q = q.eq("campus_id", $("#pCampus").value);
    if ($("#pMock") && $("#pMock").value) q = q.eq("mock_id", $("#pMock").value);
    if ($("#pGroup").value) q = q.eq("class_group", $("#pGroup").value);
    if (CAN_UP) loadClasses();
    if (isAdmin()) loadMocks();
    loadTa(); loadGate();
    const { data, error } = await q;
    if (error) return $("#pHost").innerHTML = `<div class="msg msg--bad">${esc(error.message)}</div>`;
    PROWS = data || [];
    $("#pHost").innerHTML = PROWS.length ? PROWS.map(paperCard).join("") : `<div class="empty">Nothing here.</div>`;
    $$("[data-imgs]", $("#pHost")).forEach(paperImgs);
    watchRechecks();
  };
  ["#pStatus", "#pCampus", "#pMock"].forEach(s => $(s).addEventListener("change", () => LOAD.papers()));
  document.addEventListener("click", e => { if (e.target.closest("[data-spotgo]")) { $("#pStatus").value = "spot"; go("papers"); pgTab("papers", "approve"); } });

  /* one paper. Open papers get the review editor: Sir can change everything the AI wrote (marks, summary,
     points, next steps, model answer), from the low-cost check or a recheck, before approving. */
  /* Sir never sees model names: the careful model and the standard model */
  const AI_NAME = m => /opus/.test(m || "") ? "best AI" : /sonnet/.test(m || "") ? "careful AI" : /haiku/.test(m || "") ? "standard AI" : "AI";
  const rs2 = v => "Rs " + (Number(v) || 0).toFixed(2);
  /* rechecks run at :05 and :35 past every hour and come back within about 30 minutes */
  /* what a careful-AI recheck of this paper should cost, worked out from its pages and text the same way the
     checker prices it (Rs 300 a dollar, +3%): "about" is a usual reply, "most" is the longest reply it may write.
     The TAs' rechecks go in the hourly batch at half price; Sir's own run straight away at full price. */
  function recheckEst(p, batch, model) {
    const pages = (p.image_paths || []).length, chars = (p.answer_text || "").length + (p.question || "").length;
    const inTok = 4000 + pages * 2700 + chars / 3, short = p.task === "p1b" || p.task === "p2b";
    const [pi, po] = model === "standard" ? [0.1, 0.5] : [2, 10];
    const rs = out => Math.max(1, Math.round((inTok * pi + out * po) / 1e6 * 309 * (batch ? 0.5 : 1)));
    return { about: rs(pages ? (short ? 3000 : 5500) : (short ? 1700 : 2600)), most: rs(16000) };
  }
  function taNext(from) { const t = new Date(from || Date.now()), n = new Date(t); n.setSeconds(0, 0); for (const m of [5, 35, 65]) { n.setMinutes(m); if (n > t) return +n; } return +n; }
  const hhmm = t => new Date(t).toLocaleTimeString("en-GB", { hour: "numeric", minute: "2-digit", hour12: true, timeZone: "Asia/Karachi" }).replace(/^0:/, "12:");
  function paperCard(p) {
    const fb = p.ai_feedback && !Array.isArray(p.ai_feedback) ? p.ai_feedback : {}, pts = Array.isArray(p.ai_feedback) ? p.ai_feedback : (fb.points || []);
    const who = p.student && p.student.p ? p.student.p : { full_name: "Student", login_id: "" };
    const done = ["approved", "returned"].includes(p.status), open = ["ai_done", "pending_review"].includes(p.status);
    const running = p.recheck_state === "running", first = p.ai_first && (p.ai_first.marks != null || p.ai_first.model) ? p.ai_first : null;
    const cost = !p.ai_model ? "" : first ? `<span class="hint">These marks: ${esc(AI_NAME(p.ai_model))} (recheck)</span>`
      : `<span class="hint">Checked by the ${esc(AI_NAME(p.ai_model))}${p.ai_cost_rs != null && isSir() ? " · " + rs2(p.ai_cost_rs) : ""}${p.by_sir ? " from your total" : ""}</span>`;
    const tags = (p.assigned_to ? `<span class="pill pill--sir">${p.assigned_to === ME.id ? "Sent to you to recheck" : "With " + esc(TA_NAME[p.assigned_to] || "a TA")}${p.held ? " · ready to send" : ""}</span>` : "") + (p.unchecked_why ? `<span class="pill pill--warn" title="${p.unchecked_why === "test_limit" ? "The student had already used this month's test" : "This month's AI budget was used up"}">Not AI-checked · ${p.unchecked_why === "test_limit" ? "over the test limit" : "budget used up"}</span>` : "") + (p.mock_id ? `<span class="pill pill--sir">Mock</span>` : p.by_sir ? `<span class="pill pill--sir">Your own check</span>` : "") + (p.ai_feedback && p.ai_feedback.batch ? `<span class="pill" title="Checked in the half-price batch">Half price</span>` : "") + (p.ai_direct ? `<span class="pill pill--rush" title="Sent straight to the student in rush mode">Rush mode</span>` : "");
    const re = first ? `<p class="paper__re">Rechecked with the ${esc(AI_NAME(p.ai_model))}${isSir() ? ` · ${rs2(p.recheck_cost_rs)} from your own total, not the student's` : ""}. The first check (${esc(AI_NAME(first.model))}${first.cost_rs != null ? ", " + rs2(first.cost_rs) : ""}) gave <b>${esc(first.marks ?? "–")}${first.max ? " / " + esc(first.max) : ""}</b>${first.feedback && first.feedback.band ? " (" + esc(first.feedback.band) + ")" : ""}.</p>` : "";
    const report = aiReport(p, fb, pts);
    const editor = p.ai_marks == null && !pts.length && !fb.summary ? "" : `<details class="rv-wrap"><summary><b>Edit what the student sees</b><span class="hint">Summary, points, next steps and model answer. Leave it closed to send the AI's review as it is.</span></summary><div class="rv" data-rv>
        <div class="fld"><label>Summary for the student</label><textarea data-rs rows="3" maxlength="1200">${esc(fb.summary || "")}</textarea></div>
        <div class="rv__pts" data-rpts>${pts.filter(x => typeof x === "object").map(pointRow).join("")}</div>
        <button class="mini" type="button" data-radd>+ Add a point</button>
        <div class="fld"><label>Next steps <small>(one per line)</small></label><textarea data-rns rows="3" maxlength="900">${esc((fb.next_steps || []).join("\n"))}</textarea></div>
        <details class="rv__ma"${p.ai_model_answer ? "" : " open"}><summary class="hint">Model answer${p.ai_model_answer ? " (tap to read or edit)" : ""}</summary><textarea data-rma rows="12" maxlength="8000">${esc(p.ai_model_answer || "")}</textarea></details>
      </div></details>`;
    const taBatch = p.batch_state === "ta", taAt = taBatch ? taNext(p.recheck_req_at) : null;
    /* every recheck, Sir's and the TAs', goes in the hourly half-price batch: none run straight away at full price */
    const recheckBtn = running
      ? `<button class="mini" type="button" disabled><span class="spin" aria-hidden="true"></span> Rechecking with the careful AI…</button>`
      : taBatch ? `<span class="hint paper__tb">Rechecking in the ${hhmm(taAt)} batch · back by about ${hhmm(taAt + 36e5)}</span>`
      : open ? (() => {
          const ms = isSir() || TAR === "both" ? ["standard", "careful"] : TAR === "standard" ? ["standard"] : [];
          if (!ms.length) return `<span class="hint paper__tb">Rechecks are with Sir Fazil</span>`;
          const verb = p.unchecked_why && p.ai_marks == null ? "Check" : first ? "Recheck again" : "Recheck";
          return ms.map(m => `<button class="mini ${m === "careful" ? "mini--pro" : ""}" type="button" data-ptb data-model="${m}" title="In the ${hhmm(taNext())} batch, half price. Paid from Sir Fazil's total, never the student's.">${verb} · ${m === "careful" ? "Premium (Sonnet)" : "Standard (Haiku)"} · about Rs ${recheckEst(p, true, m).about}</button>`).join("");
        })() : "";
    return `<article class="paper${running ? " paper--busy" : ""}" data-p="${p.id}">
        <div class="card__h"><span class="av">${esc(initials(who.full_name))}</span><div><b>${esc(who.full_name)}</b><div class="hint">${esc(who.login_id)} · ${esc(campusName(p.campus_id))} · ${esc(p.syllabus || "")} · ${ago(p.created_at)}</div></div>
          <span class="sp">${tags}<span class="pill ${p.mode === "test" ? "pill--warn" : ""}">${esc(p.mode)}</span>${p.speed === "reviewed" && open ? (() => { const left = Math.ceil((new Date(p.created_at).getTime() + 24 * 36e5 - Date.now()) / 36e5);
          return `<span class="pill ${left <= 3 ? "pill--warn" : ""}" title="Students are told their practice comes back within 24 hours of sending. Approve it before then.">${left > 0 ? `Due in ${left}h` : `Overdue by ${-left}h`}</span>`; })() : ""}<span class="pill ${done && !p.held ? "pill--on" : "pill--new"}">${esc(p.held && p.ta_gate ? "approved · waiting for release" : p.held ? "approved · held" : p.batch_state === "later" ? "waiting for the 2-hourly batch" : p.batch_state === "ta" ? `recheck · ${hhmm(taNext(p.recheck_req_at))} batch` : p.batch_state === "queued" ? "waiting for next batch" : p.batch_state === "sent" ? "batch checking" : P_STATUS[p.status] || p.status)}</span></span></div>
        <b>${esc(p.paper)}${p.max_marks ? ` <span class="hint">· ${esc(p.max_marks)} marks</span>` : ""}</b>
        ${p.question ? `<details><summary class="hint" style="cursor:pointer">The question</summary><div class="paper__ans">${esc(p.question)}</div></details>` : p.question_in_pages ? `<p class="hint">The question is on the first page.</p>` : ""}
        ${p.returned_reason ? `<p class="hint">Sent back to the student: ${esc(p.returned_reason)}</p>` : ""}
        ${paperBody(p, report)}
        <div class="paper__ai">${report || p.status === "awaiting_ta" ? "" : `<span>AI marks</span><b>–</b>`}${done ? `<span>Final marks</span><b>${p.final_marks ?? "–"}${p.max_marks || p.ai_max ? " / " + esc(p.max_marks || p.ai_max) : ""}</b>` : ""}${cost}</div>
        ${p.spot_state === "pending" && isAdmin() ? `<div class="spot" data-spot>
          <b>Spot check</b><span>The AI gave <b>${esc(p.final_marks)} / ${esc(p.max_marks || p.ai_max)}</b> and ${esc(who.full_name.split(" ")[0])} already has it. Is it right?</span>
          <div class="spot__f"><label>Your mark <input type="number" inputmode="decimal" step="0.5" min="0" max="${esc(p.max_marks || p.ai_max)}" value="${esc(p.final_marks)}" data-spm></label>
            <input data-spn maxlength="1000" placeholder="Note to the student (optional)">
            <button class="mini mini--ok" type="button" data-spok>Looks right</button><button class="mini mini--on" type="button" data-spch>Save my mark</button></div></div>`
          : p.spot_state && p.spot_state !== "pending" ? `<p class="hint">Spot-checked: ${p.spot_state === "agreed" ? "you agreed with the AI" : `you changed ${esc(p.ai_marks)} to ${esc(p.spot_marks)}`}.</p>` : ""}
        ${re}${open && !running && p.ai_marks == null && p.recheck_state !== "failed" ? `<p class="paper__re paper__re--bad">The AI couldn't finish checking this answer, so it came to you to mark. Enter the marks yourself, or recheck it with the AI.</p>` : ""}${p.recheck_state === "failed" ? `<p class="paper__re paper__re--bad">The recheck didn't go through, so nothing was changed. You can try again.</p>` : ""}
        ${open ? editor : ""}
        ${p.status === "awaiting_ta" ? `<div class="row__a paper__acts"><button class="mini mini--ok" type="button" data-gok>Approve – check in next batch</button><button class="mini" type="button" data-gback>Send back</button></div>` : ""}
        ${!open ? (p.teacher_comment ? `<p class="hint">Comment: ${esc(p.teacher_comment)}</p>` : "") : `<div class="grid3" style="margin-top:10px">
          <div class="fld"><label>Final marks</label><input type="number" inputmode="decimal" step="0.5" min="0" value="${p.ai_marks ?? ""}" data-pm></div>
          <div class="fld"><label>Out of</label><input type="number" inputmode="decimal" step="0.5" min="1" max="100" value="${p.max_marks ?? p.ai_max ?? ""}" placeholder="e.g. 25" data-px></div>
          <div class="fld" style="grid-column:1 / -1"><label>Your comment for the student <small>(optional)</small></label><input data-pc maxlength="600" value="${esc(p.teacher_comment || "")}" placeholder="Strong imagery. Watch the repetition in paragraph 2."></div>
          ${isAdmin() && p.ai_original ? `<div class="fld" style="grid-column:1 / -1"><label>Why you changed the AI's marks or review <small>(optional · only for the checker to learn from, the student never sees it)</small></label><input data-pw maxlength="400" value="${esc(p.sir_why || "")}" placeholder="e.g. Too generous on style: the tenses keep changing."></div>` : ""}</div>
          <div class="row__a paper__acts"><button class="mini mini--ok" data-pa="approved">Approve</button><button class="mini" data-pa="returned">Return with comments</button><button class="mini" type="button" data-psave>Save edits</button>${recheckBtn}</div>`}
      </article>`;
  }
  /* ---------- the AI's report, read-only and easy to scan: what the TA (or Sir) reviews before approving ---------- */
  const ERR_KIND = { wrong_fact: "Wrong facts", missing_detail: "Missing detail", no_names_dates: "No names / dates", out_of_order: "Out of order",
    no_evidence: "No Qur'an / Hadith evidence", history_in_b: "History in part (b)", no_example_today: "No example from today", not_developed: "Not developed",
    off_question: "Off the question", other: "Other" };
  function aiReport(p, fb, pts) {
    if (p.ai_marks == null && !fb.summary && !pts.length) return "";
    const max = p.ai_max ?? p.max_marks, pct = p.ai_marks != null && max ? Math.round(p.ai_marks / max * 100) : null;
    /* "Content Level 4 (7/10), Style Level 4 (11/15)" → one bar per part */
    const parts = String(fb.band || "").split(/,\s*/).map(t => { const m = t.match(/^(.*?)\s*\((\d+(?:\.\d+)?)\s*\/\s*(\d+(?:\.\d+)?)\)\s*$/); return m ? { label: m[1].trim(), got: +m[2], of: +m[3] } : null; }).filter(Boolean);
    const split = parts.length ? parts : [fb.content_marks != null ? { label: "Content", got: fb.content_marks } : null, fb.language_marks != null ? { label: "Language", got: fb.language_marks } : null].filter(Boolean);
    const good = pts.filter(x => typeof x === "object" && x.kind === "good"), fix = pts.filter(x => typeof x === "object" && x.kind !== "good"), plain = pts.filter(x => typeof x === "string");
    const pt = x => `<li><b>${esc(x.title || x.label || "")}</b>${x.comment || x.text ? `<span>${esc(x.comment || x.text)}</span>` : ""}${x.quote ? `<q>${esc(x.quote)}</q>` : ""}</li>`;
    const kinds = (fb.error_kinds || []).filter(k => k && k.count > 0), errs = fb.basic_errors || [];
    const conf = fb.confidence || "medium", CONF = { high: "Sure of these marks", medium: "Fairly sure", low: "Not sure: check carefully" };
    const tone = pct == null ? "" : pct >= 80 ? " air__score--hi" : pct >= 50 ? " air__score--mid" : " air__score--lo";
    return `<section class="air" aria-label="The AI's report">
        <div class="air__top">
          <div class="air__score${tone}"><b>${p.ai_marks ?? "–"}</b><span>/ ${max ?? "–"}</span>${pct != null ? `<small>${pct}%</small>` : ""}</div>
          <div class="air__meta"><span class="air__k">The AI's marks</span>
            ${parts.length ? "" : fb.band ? `<b class="air__band">${esc(fb.band)}</b>` : ""}
            ${split.length ? `<div class="air__split">${split.map(x => `<div><span>${esc(x.label)}</span><b>${esc(x.got)}${x.of ? `<small>/${esc(x.of)}</small>` : ""}</b>${x.of ? `<i style="--w:${Math.max(0, Math.min(100, x.got / x.of * 100))}%"></i>` : ""}</div>`).join("")}</div>` : ""}
            <span class="air__conf air__conf--${esc(conf)}">${CONF[conf] || "Fairly sure"}</span></div>
        </div>
        ${fb.flag ? `<p class="air__warn"><b>The AI flagged this answer:</b> ${esc(fb.flag)}</p>` : ""}
        ${fb.legibility === "partly_unclear" ? `<p class="air__warn"><b>Parts were hard to read.</b>${fb.transcript ? " " + esc(fb.transcript) : " Check the photos before you approve."}</p>` : ""}
        ${fb.summary ? `<p class="air__sum">${esc(fb.summary)}</p>` : ""}
        ${good.length || fix.length ? `<div class="air__cols">
          ${good.length ? `<div class="air__col air__col--good"><h5>Earned marks <small>${good.length}</small></h5><ul>${good.map(pt).join("")}</ul></div>` : ""}
          ${fix.length ? `<div class="air__col air__col--fix"><h5>Lost marks <small>${fix.length}</small></h5><ul>${fix.map(pt).join("")}</ul></div>` : ""}
        </div>` : plain.length ? `<ul class="air__plain">${plain.map(x => `<li>${esc(x)}</li>`).join("")}</ul>` : ""}
        ${kinds.length || errs.length ? `<div class="air__errs"><h5>Basic errors <small>${fb.errors_counted ?? errs.length}</small></h5>
          ${kinds.length ? `<div class="air__chips">${kinds.map(k => `<span>${esc(ERR_KIND[k.kind] || k.kind)} <b>${esc(k.count)}</b></span>`).join("")}</div>` : ""}
          ${errs.length ? `<details><summary>See every error with its correction</summary><ol>${errs.map(x => { const [w, c] = String(x).split(/\s*->\s*/); return `<li><s>${esc(w)}</s>${c != null ? ` <span aria-hidden="true">→</span> <ins>${esc(c)}</ins>` : ""}</li>`; }).join("")}</ol></details>` : ""}</div>` : ""}
        ${(fb.next_steps || []).length ? `<div class="air__next"><h5>Next steps for the student</h5><ol>${fb.next_steps.map(x => `<li>${esc(x)}</li>`).join("")}</ol></div>` : ""}
        ${p.ai_model_answer ? `<details class="air__ma"><summary>Model answer from the AI</summary><div class="paper__ans">${esc(p.ai_model_answer)}</div></details>` : ""}
      </section>`;
  }
  function pointRow(x) {
    return `<div class="rv__pt" data-pt data-q="${esc(x.quote || "")}">
        <select data-pk aria-label="Kind of point"><option value="good"${x.kind === "good" ? " selected" : ""}>Earned marks</option><option value="fix"${x.kind !== "good" ? " selected" : ""}>Lost marks</option></select>
        <input data-ptt maxlength="120" value="${esc(x.title || "")}" placeholder="Short title" aria-label="Point title">
        <textarea data-ptc rows="2" maxlength="700" placeholder="What to say to the student" aria-label="Point comment">${esc(x.comment || "")}</textarea>
        ${x.quote ? `<q class="hint">${esc(x.quote)}</q>` : ""}
        <button class="mini mini--bad" type="button" data-pdel aria-label="Remove this point">Remove</button></div>`;
  }
  /* the student's answer (photos and/or typed) beside the AI's checking, so the TA reads both together */
  function paperBody(p, report) {
    const n = p.image_paths ? p.image_paths.length : 0;
    const pics = n ? `<div class="pv" data-imgs='${esc(JSON.stringify(p.image_paths))}' data-mode="view">${skel(1)}</div>` : "";
    const typed = p.answer_text ? `<div class="paper__ans">${esc(p.answer_text)}</div>` : "";
    if (!report) return typed + pics;
    return `<div class="paper__split">
        <div class="paper__left"><div class="paper__lh">The student's answer${n ? ` · ${n} ${n === 1 ? "page" : "pages"}` : " · typed"}</div>${pics}${typed}</div>
        <div class="paper__right">${report}</div></div>`;
  }
  /* page photos: "view" = one big page with the others underneath (checked papers); "thumbs" = a small strip */
  async function paperImgs(box) {
    const paths = JSON.parse(box.dataset.imgs);
    const { data } = await sb.storage.from("papers").createSignedUrls(paths, 1800);
    const pages = (data || []).map((d, i) => ({ url: d.signedUrl, pdf: /\.pdf$/i.test(paths[i] || ""), i })).filter(x => x.url);
    box._pages = pages;
    if (!pages.length) { box.innerHTML = `<p class="hint">The photos couldn't be loaded. Refresh and try again.</p>`; return; }
    const thumb = (x, on) => x.pdf
      ? `<a class="pv__t pv__t--pdf" href="${esc(x.url)}" target="_blank" rel="noopener">PDF<small>file ${x.i + 1}</small></a>`
      : `<button class="pv__t${on ? " on" : ""}" type="button" data-pvt="${x.i}" aria-label="Page ${x.i + 1}"><img src="${esc(x.url)}" alt="" loading="lazy"><span>${x.i + 1}</span></button>`;
    if (box.dataset.mode !== "view") { box.innerHTML = `<div class="pv__strip">${pages.map(x => thumb(x)).join("")}</div>`; return; }
    const first = pages.find(x => !x.pdf);
    box.innerHTML = (first ? `<button class="pv__main" type="button" data-pvopen="${first.i}" aria-label="Open full screen"><img src="${esc(first.url)}" alt="Answer page ${first.i + 1}"><span class="pv__n">Page ${first.i + 1} of ${pages.length}</span><span class="pv__z">Full screen</span></button>` : "")
      + (pages.length > 1 || !first ? `<div class="pv__strip">${pages.map(x => thumb(x, first && x.i === first.i)).join("")}</div>` : "");
  }
  document.addEventListener("click", e => {
    const box = e.target.closest(".pv"); if (!box || !box._pages) return;
    const t = e.target.closest("[data-pvt]"), o = e.target.closest("[data-pvopen]");
    if (t && box.dataset.mode === "view") {
      const x = box._pages.find(y => y.i === +t.dataset.pvt), main = box.querySelector(".pv__main");
      main.dataset.pvopen = x.i; main.querySelector("img").src = x.url; main.querySelector(".pv__n").textContent = `Page ${x.i + 1} of ${box._pages.length}`;
      box.querySelectorAll("[data-pvt]").forEach(b => b.classList.toggle("on", b === t)); return;
    }
    if (t || o) lightbox(box._pages.filter(x => !x.pdf), +(t || o).dataset[t ? "pvt" : "pvopen"]);
  });
  /* full-screen page viewer: swipe or arrows for pages, tap to zoom, turn a sideways photo */
  let LB = null;
  function lightbox(pages, at) {
    if (!pages.length) return;
    if (!LB) {
      LB = document.createElement("div"); LB.className = "lbx"; LB.setAttribute("role", "dialog"); LB.setAttribute("aria-label", "Answer pages");
      LB.innerHTML = `<div class="lbx__bar"><span class="lbx__n"></span><button type="button" class="lbx__b" data-lbr title="Turn the page">Turn ⟳</button><button type="button" class="lbx__b" data-lbx aria-label="Close">Close ✕</button></div>
        <div class="lbx__stage"><img alt=""></div><button type="button" class="lbx__nav lbx__nav--p" data-lbp aria-label="Previous page">‹</button><button type="button" class="lbx__nav lbx__nav--n" data-lbn aria-label="Next page">›</button>`;
      document.body.appendChild(LB);
      const st = LB.querySelector(".lbx__stage");
      LB.addEventListener("click", e => {
        if (e.target.closest("[data-lbx]")) return lbClose();
        if (e.target.closest("[data-lbp]")) return lbGo(-1);
        if (e.target.closest("[data-lbn]")) return lbGo(1);
        if (e.target.closest("[data-lbr]")) { LB._rot[LB._i] = ((LB._rot[LB._i] || 0) + 90) % 360; return lbShow(); }
        if (e.target.tagName === "IMG") { st.classList.toggle("zoom"); return; }
        if (e.target === st) lbClose();
      });
      let x0 = null;
      st.addEventListener("touchstart", e => { x0 = st.classList.contains("zoom") || e.touches.length > 1 ? null : e.touches[0].clientX; }, { passive: true });
      st.addEventListener("touchend", e => { if (x0 == null) return; const dx = e.changedTouches[0].clientX - x0; if (Math.abs(dx) > 50) lbGo(dx < 0 ? 1 : -1); x0 = null; });
      addEventListener("keydown", e => { if (!LB.classList.contains("on")) return; if (e.key === "Escape") lbClose(); if (e.key === "ArrowRight") lbGo(1); if (e.key === "ArrowLeft") lbGo(-1); });
    }
    LB._pages = pages; LB._rot = {}; LB._i = Math.max(0, pages.findIndex(x => x.i === at));
    LB.classList.add("on"); document.documentElement.style.overflow = "hidden"; lbShow();
  }
  function lbGo(d) { const n = LB._pages.length; LB._i = (LB._i + d + n) % n; lbShow(); }
  function lbShow() {
    const x = LB._pages[LB._i], img = LB.querySelector(".lbx__stage img"), r = LB._rot[LB._i] || 0;
    LB.querySelector(".lbx__stage").classList.remove("zoom");
    img.src = x.url; img.alt = `Answer page ${x.i + 1}`; img.style.setProperty("--rot", r + "deg"); img.classList.toggle("side", r % 180 !== 0);
    LB.querySelector(".lbx__n").textContent = `Page ${LB._i + 1} of ${LB._pages.length}`;
    LB.querySelectorAll("[data-lbp],[data-lbn]").forEach(b => b.hidden = LB._pages.length < 2);
  }
  function lbClose() { LB.classList.remove("on"); document.documentElement.style.overflow = ""; }
  /* what Sir has in the editor, as the student will see it */
  function reviewOf(card, p) {
    const rv = $("[data-rv]", card); if (!rv) return null;
    const fb = p.ai_feedback && !Array.isArray(p.ai_feedback) ? p.ai_feedback : {};
    const points = $$("[data-pt]", rv).map(r => ({ kind: $("[data-pk]", r).value === "good" ? "good" : "fix", title: $("[data-ptt]", r).value.trim().slice(0, 120),
      comment: $("[data-ptc]", r).value.trim().slice(0, 700), quote: r.dataset.q || null })).filter(x => x.title || x.comment);
    return { ai_feedback: { ...fb, summary: $("[data-rs]", rv).value.trim().slice(0, 1200), points,
      next_steps: $("[data-rns]", rv).value.split("\n").map(x => x.trim()).filter(Boolean).slice(0, 5).map(x => x.slice(0, 300)), edited_by_teacher: true },
      ai_model_answer: $("[data-rma]", rv).value.trim().slice(0, 8000) || null };
  }
  /* a recheck runs in the background: only that card refreshes, so edits in other cards stay */
  let RCT = 0;
  function watchRechecks() {
    clearTimeout(RCT);
    if (!PROWS.some(r => r.recheck_state === "running")) return;
    RCT = setTimeout(async () => {
      const ids = PROWS.filter(r => r.recheck_state === "running").map(r => r.id);
      const { data } = await sb.from("submissions").select("*, student:students(id, p:profiles!students_id_fkey(full_name, login_id))").in("id", ids);
      (data || []).forEach(n => {
        if (n.recheck_state === "running") return;
        const i = PROWS.findIndex(r => r.id === n.id); if (i < 0) return; PROWS[i] = n;
        const old = $(`[data-p="${n.id}"]`, $("#pHost")); if (!old) return;
        old.insertAdjacentHTML("afterend", paperCard(n)); old.remove();
        const card = $(`[data-p="${n.id}"]`, $("#pHost")); $$("[data-imgs]", card).forEach(paperImgs);
        toast(n.recheck_state === "done" ? `Rechecked: ${n.ai_marks} / ${n.ai_max}. Review it, then approve.` : "The recheck didn't go through. Nothing was changed.", n.recheck_state !== "done");
      });
      watchRechecks();
    }, 8000);
  }
  $("#pHost").addEventListener("click", async e => {
    const card = e.target.closest("[data-p]"); if (!card) return;
    const p = PROWS.find(r => r.id === card.dataset.p); if (!p) return;
    if (e.target.closest("[data-pdel]")) { e.target.closest("[data-pt]").remove(); return; }
    const spOk = e.target.closest("[data-spok]"), spCh = e.target.closest("[data-spch]");
    if (spOk || spCh) {
      const box = e.target.closest("[data-spot]"), m = box.querySelector("[data-spm]").value, note = box.querySelector("[data-spn]").value.trim();
      if (spCh && (m === "" || isNaN(+m))) return toast("Enter your mark", 1);
      const { data } = await sb.rpc("spot_review", { p_id: p.id, p_marks: spOk ? null : +m, p_note: note || null });
      if (!data || !data.ok) return toast(data && data.reason === "marks" ? "That mark is outside the paper's marks" : "Couldn't save it", 1);
      toast(data.changed ? "Saved. The student's mark is changed and they've been told." : "Thanks. Marked as right."); LOAD.papers(); return;
    }
    if (e.target.closest("[data-radd]")) { $("[data-rpts]", card).insertAdjacentHTML("beforeend", pointRow({ kind: "fix", title: "", comment: "" })); $("[data-rpts] [data-pt]:last-child [data-ptt]", card).focus(); return; }
    /* an assistant asks for a careful recheck in the next hourly batch */
    const tb = e.target.closest("[data-ptb]");
    if (tb) {
      const model = tb.dataset.model === "standard" ? "standard" : "careful", mName = model === "careful" ? "premium AI (Claude Sonnet)" : "standard AI (Claude Haiku)";
      const at = taNext(), est = recheckEst(p, true, model), pg = (p.image_paths || []).length;
      if (!await ask({ title: `Recheck with the ${model === "careful" ? "premium" : "standard"} AI?`, ok: `Recheck it · about Rs ${est.about}`,
        text: `Estimated cost: about Rs ${est.about}, at most Rs ${est.most}${pg ? ` (${pg} page${pg === 1 ? "" : "s"})` : ""}. The ${mName} checks it again in the ${hhmm(at)} batch, at half price, with all the room it needs to finish. You'll get a notification when it's back, usually by about ${hhmm(at + 36e5)}. It's paid from Sir Fazil's total, never the student's, and the student isn't told until you approve.` })) return;
      tb.disabled = true;
      const { data: r, error } = await sb.rpc("paper_recheck_batch", { p_sub: p.id, p_model: model });
      if (error || !r || !r.ok) { tb.disabled = false;
        return toast(r && r.reason === "budget" ? "This month's AI budget is used up. Ask Sir Fazil to raise it." : r && r.reason === "running" ? "It's already being rechecked." : r && r.reason === "not_open" ? "This paper is already approved or returned." : r && r.reason === "model_not_allowed" ? (r.mode === "none" ? "Sir Fazil has kept rechecks for himself." : "Sir Fazil allows the standard AI only for assistants' rechecks.") : r && r.reason === "not_allowed" ? "This paper isn't from your campus." : "Couldn't book the recheck. Try again.", 1); }
      toast(`Booked for the ${hhmm(r.next)} batch. Back by about ${hhmm(r.ready_by)}.`);
      return LOAD.papers();
    }
    /* recheck: tap twice (it spends money), then only this card waits */
    const rc = e.target.closest("[data-prc]");
    if (rc) {
      if (!rc.dataset.sure) { rc.dataset.sure = "1"; const t = rc.innerHTML; btnText(rc, `Tap again: spend about Rs ${recheckEst(p, false).about}`); setTimeout(() => { if (rc.isConnected) { rc.innerHTML = t; delete rc.dataset.sure; } }, 4000); return; }
      rc.disabled = true;
      const { data: r, error } = await sb.rpc("ai_recheck", { p_sub: p.id });
      if (error || !r || !r.ok) { rc.disabled = false; delete rc.dataset.sure;
        return toast(r && r.reason === "budget" ? "This month's AI budget is used up. Raise it in Analytics first." : r && r.reason === "running" ? "It's already being rechecked." : r && r.reason === "not_open" ? "This paper is already approved or returned." : "Couldn't start the recheck. Try again.", 1); }
      p.recheck_state = "running";
      card.insertAdjacentHTML("afterend", paperCard(p)); const nc = card.nextElementSibling; card.remove(); $$("[data-imgs]", nc).forEach(paperImgs);
      toast("Rechecking with the careful AI. It takes about half a minute; you can keep working.");
      return watchRechecks();
    }
    if (e.target.closest("[data-gok]")) return gateApprove([p.id]);
    if (e.target.closest("[data-gback]")) return gateBack(p.id, (p.student && p.student.p && p.student.p.full_name) || "this student");
    const save = e.target.closest("[data-psave]"), a = e.target.closest("[data-pa]"); if (!save && !a) return;
    const marks = $("[data-pm]", card).value, outOf = $("[data-px]", card).value, comment = $("[data-pc]", card).value.trim();
    if (a && a.dataset.pa === "approved" && marks === "") return toast("Enter the final marks first.", 1);
    if (a && a.dataset.pa === "approved" && !(Number(outOf) >= 1 && Number(outOf) <= 100)) return toast("Enter what it's out of (1 to 100).", 1);
    if (marks !== "" && outOf !== "" && Number(marks) > Number(outOf)) return toast("The marks can't be more than the total.", 1);
    if (a && a.dataset.pa === "returned" && !comment) return toast("Write a comment so the student knows what to fix.", 1);
    const btn = a || save; btn.disabled = true;
    const upd = { ...(reviewOf(card, p) || {}), teacher_comment: comment || null };
    const why = $("[data-pw]", card); if (why) upd.sir_why = why.value.trim() || null;
    if (outOf !== "") upd.max_marks = Number(outOf);
    if (a) { upd.status = a.dataset.pa; upd.final_marks = marks === "" ? null : Number(marks); }
    else if (marks !== "") upd.ai_marks = Number(marks);
    const { data, error } = await sb.from("submissions").update(upd).eq("id", p.id).select("*, student:students(id, p:profiles!students_id_fkey(full_name, login_id))");
    if (error || !data || !data.length) { btn.disabled = false; return toast(error ? error.message : "You can't review this paper.", 1); }
    if (!a) { Object.assign(p, data[0]); btn.disabled = false; return toast("Saved. The student sees it once you approve."); }
    toast(a.dataset.pa !== "approved" ? "Returned with comments" : data[0].held && data[0].ta_gate ? "Approved. It waits until you release this batch." : data[0].held && data[0].assigned_to === ME.id ? "Approved. It waits until you send your rechecked papers to the students." : data[0].held ? "Approved and held until you release the marks." : "Approved. The student can see their marks."); LOAD.papers(); loadStats();
  });

  /* ================================================================= LECTURES */
  const ytId = v => { const s = String(v || "").trim(); const m = s.match(/(?:youtu\.be\/|v=|embed\/|shorts\/|live\/)([A-Za-z0-9_-]{6,20})/); return m ? m[1] : /^[A-Za-z0-9_-]{6,20}$/.test(s) ? s : ""; };
  let LROWS = [];
  const CNAME = { "2058": "O Level 2058", "0493": "IGCSE 0493" };
  const lCourses = () => [...document.querySelectorAll("#lCourses input:checked")].map(i => i.value);
  const lKind = () => (document.querySelector("#lKind .mini--on") || {}).dataset?.k || "unlisted";
  const setKind = k => document.querySelectorAll("#lKind .mini").forEach(b => b.classList.toggle("mini--on", b.dataset.k === k));
  const courseText = c => !c || c.length === 4 ? "All courses" : c.map(x => CNAME[x] || x).join(", ");
  LOAD.lectures = async () => {
    $("#lHost").innerHTML = skel(4);
    const { data, error } = await sb.from("lectures").select("*").order("sort").order("created_at");
    if (error) return $("#lHost").innerHTML = `<div class="msg msg--bad">${esc(error.message)}</div>`;
    LROWS = data || [];
    loadFeel();
    { const nums = LROWS.map(l => lecNum(l.title)).filter(n => n != null), bad = nums.findIndex((n, i) => n !== i + 1), rb = $("#lRenum");
      rb.hidden = bad < 0; if (bad >= 0) { rb.textContent = `Numbers skip ${bad + 1}: fix`; rb.title = "Renumber the lectures 1, 2, 3… in this order, so there are no gaps"; } }
    /* sections and topics named exactly as in Sir's notes (notes-topics.js), so the portal and the website match */
    const NOTES = window.MFM_NOTES || {};
    $("#lTopics").innerHTML = [...new Set(Object.values(NOTES).map(x => x.title).concat(LROWS.map(l => l.topic).filter(Boolean)))].map(t => `<option value="${esc(t)}">`).join("");
    const lTitles = () => { const v = $("#lTopic").value.trim().toLowerCase(), sec = Object.entries(NOTES).find(([, x]) => x.title.toLowerCase() === v);
      $("#lTitles").innerHTML = (sec ? sec[1].topics : Object.values(NOTES).flatMap(x => x.topics)).map(t => `<option value="${esc(t)}">`).join(""); };
    lTitles(); if (!$("#lTopic").dataset.nt) { $("#lTopic").dataset.nt = 1; $("#lTopic").addEventListener("input", lTitles); }
    const f = $("#lFilter").value, rows = LROWS.filter(l => !f || (l.courses || []).includes(f));
    $("#lHost").innerHTML = rows.length ? rows.map(l => { const nn = (l.notes || []).length, notesOnly = l.kind !== "video", asg = l.kind === "assignment"; return `<div class="row" data-l="${l.id}">
      <span class="lth">${notesOnly ? `<span class="lthumb lthumb--notes" aria-hidden="true"><svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round" stroke-linejoin="round"><path d="M14 3H7a2 2 0 0 0-2 2v14a2 2 0 0 0 2 2h10a2 2 0 0 0 2-2V8z"/><path d="M14 3v5h5M9 13h6M9 17h4"/></svg></span>` : `<img class="lthumb" src="https://i.ytimg.com/vi/${esc(l.youtube_id)}/mqdefault.jpg" alt="" width="96" height="54" loading="lazy" referrerpolicy="no-referrer">`}</span>
      <div class="row__m"><b>${esc(l.title)} ${l.published ? "" : '<span class="pill pill--off">hidden</span>'}${nn ? ` <span class="pill pill--notes">${nn} ${nn === 1 ? "note" : "notes"}</span>` : ""}${asg ? ' <span class="pill pill--asg">Assignment</span>' : l.classwork ? ' <span class="pill pill--cw">Classwork</span>' : ""}</b><span>${esc(l.topic)} · ${esc(courseText(l.courses))} · ${asg ? `Out of ${l.cw_max}${l.due_at ? " · due " + dueText(l.due_at) : " · no due date"}${l.release === "sir" ? " · waits for you" : ""}` : notesOnly ? "Notes only" : l.yt_kind === "public" ? "Public" : "Unlisted"}${l.minutes ? " · " + l.minutes + " min" : ""}</span></div>
      <div class="row__a"><button class="mini" data-lpub>${l.published ? "Hide" : "Show"}</button>${asg ? '<button class="mini mini--on" data-lrep>Results</button>' : ""}<button class="mini" data-ledit>Edit</button><button class="mini mini--bad" data-ldel>Delete</button></div></div>`; }).join("")
      : `<div class="empty">${f ? "No lectures for " + esc(CNAME[f]) + " yet." : "No lectures yet."}</div>`;
  };
  $("#lFilter").addEventListener("change", () => LOAD.lectures());
  const LNUM_RE = /^\s*(?:(?:lecture|lec|class|lesson)\s*)?#?\s*(\d{1,4})\s*[.):\-–]/i;
  const lecNum = t => { const m = LNUM_RE.exec(t || ""); return m ? +m[1] : null; };
  async function renumber(quiet) {
    const { data, error } = await sb.rpc("lectures_renumber");
    if (error || !data || !data.ok) { if (!quiet) toast("Couldn't renumber", 1); return; }
    if (!quiet) toast(data.changed ? `Renumbered ${data.changed} ${data.changed === 1 ? "lecture" : "lectures"}` : "Numbers are already in order");
    return data.changed;
  }
  $("#lRenum").addEventListener("click", async () => {
    if (!(await ask({ title: "Renumber the lectures?", text: "The numbered lectures become 1, 2, 3… in the order shown, so a missing number is closed up (32 becomes 31, and so on). Lectures without a number stay as they are.", ok: "Renumber" }))) return;
    await renumber(); LOAD.lectures();
  });

  /* ---------- "how well did you understand it?": students' own 1-5 marks and remarks, per lecture ---------- */
  const UF_W = ["", "Lost", "Shaky", "Okay", "Good", "Clear"];
  let UF = null, UF_SORT = "low", UF_OPEN = null;
  const ufTone = a => a == null ? "" : a < 2.75 ? " uf--bad" : a < 3.75 ? " uf--mid" : " uf--ok";
  const ufAgo = t => { const m = (Date.now() - new Date(t)) / 60000; return m < 60 ? Math.max(1, Math.round(m)) + " min ago" : m < 1440 ? Math.round(m / 60) + " h ago" : new Date(t).toLocaleDateString("en-GB", { day: "numeric", month: "short" }); };
  const ufWho = r => `<b>${esc(r.name || "Student")}</b> <span class="muted">${esc(r.login_id || "")}${r.campus ? " · " + esc(r.campus) : ""}</span>`;
  const ufRemark = r => `<div class="uf-rm"><span class="uf-st uf-st--${r.stars}">${r.stars}/5 <small>${UF_W[r.stars]}</small></span><div>${ufWho(r)}${r.title ? `<span class="uf-lt">${esc(r.title)}</span>` : ""}${r.remark ? `<p>${esc(r.remark)}</p>` : ""}</div><time>${ufAgo(r.at)}</time></div>`;
  async function loadFeel() {
    $("#ufHost").innerHTML = skel(3); $("#ufRecent").innerHTML = "";
    const { data, error } = await sb.rpc("lecture_feedback_summary");
    if (error || !data || !data.ok) { $("#ufKpi").innerHTML = ""; return $("#ufHost").innerHTML = `<div class="msg msg--bad">Couldn't load the marks${error ? ": " + esc(error.message) : ""}</div>`; }
    UF = data; drawFeel();
  }
  function drawFeel() {
    const d = UF, ls = (d.lectures || []).slice(), rated = ls.filter(l => l.n), low = rated.filter(l => l.avg < 2.75).length, rm = ls.reduce((s, l) => s + (l.remarks || 0), 0);
    const stat = (v, t) => `<div class="stat"><b>${v}</b><span>${t}</span></div>`;
    $("#ufKpi").innerHTML = stat(d.avg != null ? `${(+d.avg).toFixed(1)}<small>/5</small>` : "–", "Average understanding") + stat(d.total || 0, "Marks given") + stat(rm, "Remarks") + stat(low, "Lectures under 2.75");
    const order = UF_SORT === "order" ? (a, b) => (a.sort - b.sort) || String(a.at).localeCompare(String(b.at))
      : UF_SORT === "n" ? (a, b) => (b.n - a.n) || ((a.avg ?? 9) - (b.avg ?? 9))
      : (a, b) => (!a.n - !b.n) || ((a.avg ?? 9) - (b.avg ?? 9)) || (b.n - a.n);
    ls.sort(order);
    $("#ufHost").innerHTML = ls.length ? ls.map(l => { const mx = Math.max(1, ...(l.spread || [])); return `<div class="uf-row${ufTone(l.n ? l.avg : null)}${UF_OPEN === l.id ? " uf-row--open" : ""}" data-uf="${l.id}">
      <button class="uf-h" type="button" aria-expanded="${UF_OPEN === l.id}"><span class="uf-avg">${l.n ? (+l.avg).toFixed(1) : "–"}</span>
        <span class="uf-m"><b>${esc(l.title)}</b><small>${esc(l.topic || "")}${l.kind === "notes" ? " · notes class" : ""} · ${l.n ? `${l.n} ${l.n === 1 ? "mark" : "marks"}${l.remarks ? ` · ${l.remarks} ${l.remarks === 1 ? "remark" : "remarks"}` : ""}` : "no marks yet"}${l.n && l.seen ? ` · ${Math.round(l.n / l.seen * 100)}% of ${l.seen} who opened it` : ""}</small></span>
        <span class="uf-sp" aria-label="How many gave 1 to 5">${[0, 1, 2, 3, 4].map(i => `<i style="--h:${Math.round(((l.spread || [])[i] || 0) / mx * 100)}%" title="${i + 1}/5: ${(l.spread || [])[i] || 0}"></i>`).join("")}</span></button>
      <div class="uf-b"${UF_OPEN === l.id ? "" : " hidden"}></div></div>`; }).join("") : `<div class="empty">No lectures yet.</div>`;
    $("#ufRecent").innerHTML = (d.recent || []).length ? d.recent.map(ufRemark).join("") : `<div class="empty">No marks yet. They show up here as students mark their lectures.</div>`;
    if (UF_OPEN) ufOpen(UF_OPEN, true);
  }
  async function ufOpen(id, keep) {
    const row = $(`.uf-row[data-uf="${id}"]`); if (!row) return;
    const body = $(".uf-b", row), h = $(".uf-h", row);
    if (!keep && UF_OPEN === id) { UF_OPEN = null; body.hidden = true; row.classList.remove("uf-row--open"); h.setAttribute("aria-expanded", "false"); return; }
    $$(".uf-row--open").forEach(r => { if (r !== row) { r.classList.remove("uf-row--open"); $(".uf-b", r).hidden = true; $(".uf-h", r).setAttribute("aria-expanded", "false"); } });
    UF_OPEN = id; row.classList.add("uf-row--open"); body.hidden = false; h.setAttribute("aria-expanded", "true"); body.innerHTML = skel(2);
    const { data, error } = await sb.rpc("lecture_feedback_of", { p_lecture: id });
    if (UF_OPEN !== id) return;
    if (error || !data || !data.ok) return body.innerHTML = `<div class="msg msg--bad">Couldn't load them</div>`;
    const rows = data.rows || [], withR = rows.filter(r => r.remark), noR = rows.length - withR.length;
    body.innerHTML = rows.length ? withR.map(ufRemark).join("") + (noR ? `<p class="hint uf-nor">${noR} ${noR === 1 ? "student" : "students"} gave a mark without a remark${withR.length ? "" : ": " + rows.map(r => esc((r.name || "").split(" ")[0]) + " " + r.stars + "/5").join(", ")}.</p>` : "") : `<p class="hint">No one has marked this one yet.</p>`;
  }
  $("#ufHost").addEventListener("click", e => { const h = e.target.closest(".uf-h"); if (h) ufOpen(h.closest(".uf-row").dataset.uf); });
  $("#ufSort").addEventListener("click", e => { const b = e.target.closest("[data-us]"); if (!b) return; UF_SORT = b.dataset.us; $$("#ufSort .mini").forEach(x => x.classList.toggle("mini--on", x === b)); if (UF) drawFeel(); });
  $("#ufRe").addEventListener("click", loadFeel);
  $("#lKind").addEventListener("click", e => { const b = e.target.closest("[data-k]"); if (b) setKind(b.dataset.k); });
  $("#lAll").addEventListener("click", () => { const all = lCourses().length === 4; document.querySelectorAll("#lCourses input").forEach(i => i.checked = !all); $("#lAll").textContent = all ? "Tick all" : "Untick all"; });
  $("#lCourses").addEventListener("change", () => { $("#lAll").textContent = lCourses().length === 4 ? "Untick all" : "Tick all"; });

  /* ---- a lesson is a video lecture or notes only; either can carry notes (PDFs, photos) and a classwork
     question that students send to the AI checker from the portal ---- */
  const L_TASKS = [["", "Choose the task"], ["p1q1", "Paper 1 · Q1 Qur'anic passages"], ["p1a", "Paper 1 · part (a)"], ["p1b", "Paper 1 · part (b)"], ["p1full", "Paper 1 · whole question"],
    ["p2q1", "Paper 2 · Q1 Hadiths"], ["p2a", "Paper 2 · part (a)"], ["p2b", "Paper 2 · part (b)"], ["p2full", "Paper 2 · whole question"], ["other", "Something else"]];
  const L_MAX = { p1q1: 8, p2q1: 8, p1a: 10, p2a: 10, p1b: 4, p2b: 4, p1full: 14, p2full: 14 };
  $("#lCwT").innerHTML = L_TASKS.map(([v, t]) => `<option value="${v}">${t}</option>`).join("");
  let LNOTES = [], LNEW = [], LGONE = [], LPQ = [];
  const lType = () => (document.querySelector("#lType .mini--on") || {}).dataset?.t || "video";
  function setType(t) {
    $$("#lType .mini").forEach(b => b.classList.toggle("mini--on", b.dataset.t === t));
    const notes = t !== "video", asg = t === "assignment";
    $("#lYtBox").hidden = notes; $("#lYtHint").hidden = notes; if (notes) $("#lCheck").hidden = true; else if ($("#lYt").value.trim()) probe();
    $("#lAsg").hidden = !asg; $("#lParts").hidden = !asg || !!$("#lId").value; $("#lCw").closest(".fld").hidden = asg && LPQ.length > 0;
    $("#lNotesLbl").textContent = asg ? "Assignment file" : "Notes";
    $("#lCwLbl").innerHTML = asg ? 'Assignment question <span class="rq">*</span>' : "Classwork";
    $("#lCwHelp").innerHTML = asg ? "What the students must do. The AI marks their answer against this question, the task type and the marks below." : 'Optional. The question or task the students did in class. They get a <b>Check your classwork</b> button that sends their answer to the AI checker with this question (it uses one of their practice checks).';
    $(".lnotes__add span").textContent = asg ? "+ Add the assignment (PDF or photos)" : "+ Add notes";
    $("#lSave").textContent = asg ? "Save assignment" : notes ? "Save notes" : "Save lecture";
    cwMore();
  }
  const segPick = (id, v) => $$(`#${id} .mini`).forEach(b => b.classList.toggle("mini--on", b.dataset.v === v));
  const segVal = id => ($(`#${id} .mini--on`) || {}).dataset?.v;
  ["lLate", "lRel"].forEach(id => $("#" + id).addEventListener("click", e => { const b = e.target.closest("[data-v]"); if (b) segPick(id, b.dataset.v); }));
  const dueText = t => new Date(t).toLocaleString("en-GB", { weekday: "short", day: "numeric", month: "short", hour: "numeric", minute: "2-digit" });
  const toLocalInput = t => { if (!t) return ""; const d = new Date(t); d.setMinutes(d.getMinutes() - d.getTimezoneOffset()); return d.toISOString().slice(0, 16); };
  $("#lType").addEventListener("click", e => { const b = e.target.closest("[data-t]"); if (b) setType(b.dataset.t); });
  const kb = n => n > 1048576 ? (n / 1048576).toFixed(1) + " MB" : Math.max(1, Math.round(n / 1024)) + " KB";
  function drawNotes() {
    const all = [...LNOTES.map((n, i) => ({ ...n, k: "o" + i })), ...LNEW.map((f, i) => ({ name: f.name, type: f.type, size: f.size, k: "n" + i, fresh: true }))];
    $("#lNotesL").innerHTML = all.map(n => `<li class="lnote${n.fresh ? " lnote--new" : ""}"><span class="lnote__i">${/pdf/.test(n.type || n.name) ? "PDF" : "IMG"}</span><span class="lnote__n">${esc(n.name)}<small>${n.size ? kb(n.size) : ""}${n.fresh ? " · uploads when you save" : ""}</small>${n.fresh ? `<i class="lnote__bar" data-nbar="${n.k}" hidden><b></b></i>` : ""}</span><button class="mini" type="button" data-nrm="${n.k}" aria-label="Remove ${esc(n.name)}">Remove</button></li>`).join("");
  }
  /* photos are redrawn as a clear JPEG (longest side 2400px): a 12 MB phone photo becomes about 1 MB,
     so it uploads fast, opens fast for students and keeps the free storage for longer */
  async function shrinkPhoto(f) {
    if (!/^image\/(jpeg|png|webp)$/.test(f.type) || f.size < 900 * 1024 || !window.createImageBitmap) return f;
    try {
      const bm = await createImageBitmap(f), k = Math.min(1, 2400 / Math.max(bm.width, bm.height));
      const c = document.createElement("canvas"); c.width = Math.round(bm.width * k); c.height = Math.round(bm.height * k);
      const g = c.getContext("2d"); g.fillStyle = "#fff"; g.fillRect(0, 0, c.width, c.height); g.drawImage(bm, 0, 0, c.width, c.height); bm.close && bm.close();
      const b = await new Promise(r => c.toBlob(r, "image/jpeg", .86));
      if (!b || b.size >= f.size) return f;
      return new File([b], f.name.replace(/\.(png|webp|jpe?g)$/i, "") + ".jpg", { type: "image/jpeg" });
    } catch (_) { return f; }
  }
  const NOTE_MAX = 50 * 1048576;
  $("#lNotesF").addEventListener("change", async e => {
    const files = [...e.target.files]; e.target.value = "";
    const lbl = $(".lnotes__add span"), was = lbl.textContent;
    for (const f0 of files) {
      if (!/^(application\/pdf|image\/(jpeg|png|webp))$/.test(f0.type) && !/\.pdf$/i.test(f0.name)) { toast(`"${f0.name}" isn't a PDF or photo`, 1); continue; }
      if (LNOTES.length + LNEW.length >= 30) { toast("30 notes is the most for one lesson", 1); break; }
      lbl.textContent = "Preparing…";
      const f = await shrinkPhoto(f0);
      if (f.size > NOTE_MAX) { toast(`"${f.name}" is ${kb(f.size)}. The most is 50 MB: shrink the PDF first (for example ilovepdf.com, Compress PDF) and add it again`, 1); continue; }
      LNEW.push(f); drawNotes();
    }
    lbl.textContent = was; drawNotes();
  });
  /* upload with a live progress bar (the storage API directly, so the browser reports progress) */
  async function upNote(path, file, onP) {
    const { data: { session } } = await sb.auth.getSession();
    if (!session) return "You're signed out. Sign in again";
    return new Promise(res => {
      const x = new XMLHttpRequest();
      x.open("POST", `${C.SUPABASE_URL}/storage/v1/object/notes/${path.split("/").map(encodeURIComponent).join("/")}`);
      x.setRequestHeader("authorization", "Bearer " + session.access_token); x.setRequestHeader("apikey", C.SUPABASE_KEY);
      x.setRequestHeader("x-upsert", "false"); x.setRequestHeader("content-type", file.type || "application/pdf"); x.setRequestHeader("cache-control", "max-age=3600");
      x.upload.onprogress = e => { if (e.lengthComputable) onP(e.loaded / e.total); };
      x.onload = () => { if (x.status < 300) return res(null); let m = ""; try { const j = JSON.parse(x.responseText || "{}"); m = j.message || j.error || ""; } catch (_) {} res(/maximum allowed size|too large|413/i.test(m + x.status) ? "it's over the 50 MB limit" : m || "error " + x.status); };
      x.onerror = () => res("the internet dropped. Try again"); x.send(file);
    });
  }
  $("#lNotesL").addEventListener("click", e => { const b = e.target.closest("[data-nrm]"); if (!b) return; const k = b.dataset.nrm, i = +k.slice(1);
    if (k[0] === "o") LGONE.push(...LNOTES.splice(i, 1)); else LNEW.splice(i, 1); drawNotes(); });
  const cwMore = () => { const asg = lType() === "assignment"; $("#lCwMore").hidden = asg ? LPQ.length > 0 : !$("#lCw").value.trim(); };
  $("#lCw").addEventListener("input", cwMore);
  $("#lCwT").addEventListener("change", () => { const m = L_MAX[$("#lCwT").value]; if (m && !$("#lCwM").value) $("#lCwM").value = m; });
  /* ---- an assignment with any number of Part A (10) and Part B (4) questions, plus marks for sending on time ---- */
  const lpName = (L, i) => { const x = L[i]; if (x.label.trim()) return x.label.trim(); const n = L.slice(0, i + 1).filter(y => y.k === x.k).length, all = L.filter(y => y.k === x.k).length;
    return "Part " + x.k + (all > 1 ? " " + n : ""); };
  function drawLp() {
    $("#lpList").innerHTML = LPQ.map((x, i) => `<li class="lpq lpq--${x.k.toLowerCase()}" data-lpi="${i}"><span class="lpq__k">${x.k === "A" ? "A · 10" : "B · 4"}</span>
      <div class="lpq__f"><input data-lpf="label" maxlength="40" value="${esc(x.label)}" placeholder="Name, e.g. Q7 (${x.k.toLowerCase()})" aria-label="Name of this question"><textarea data-lpf="q" maxlength="3000" placeholder="${x.k === "A" ? "e.g. Write a detailed account of the lives of Hazrat Hamza and Hazrat Khalid ibn Walid. [10]" : "e.g. How can Muslims show loyalty in their everyday lives? [4]"}" aria-label="Question">${esc(x.q)}</textarea></div>
      <button class="mini" type="button" data-lprm="${i}" aria-label="Remove ${esc(lpName(LPQ, i))}">Remove</button></li>`).join("");
    lpTotal(); $("#lCw").closest(".fld").hidden = LPQ.length > 0 && lType() === "assignment"; cwMore();
  }
  function lpTotal() {
    const a = LPQ.filter(x => x.k === "A").length, b = LPQ.filter(x => x.k === "B").length, on = Math.max(0, Math.round(+$("#lpOn").value || 0)), tot = a * 10 + b * 4 + on;
    $("#lpTot").innerHTML = LPQ.length ? `${[a ? `${a} Part A × 10` : "", b ? `${b} Part B × 4` : "", on ? `${on} on time` : ""].filter(Boolean).join(" + ")} = <b>${tot} marks</b><small>The ${on} on-time ${on === 1 ? "mark is" : "marks are"} given when every part is sent before the due date.</small>` : "";
  }
  $("#lParts").addEventListener("click", e => {
    const ad = e.target.closest("[data-lpadd]"), rm = e.target.closest("[data-lprm]");
    if (ad) { if (LPQ.length >= 12) return toast("12 questions is the most for one assignment", 1); LPQ.push({ k: ad.dataset.lpadd, label: "", q: "" }); drawLp(); const t = $$("#lpList textarea"); t[t.length - 1].focus(); }
    if (rm) { LPQ.splice(+rm.dataset.lprm, 1); drawLp(); }
  });
  $("#lParts").addEventListener("input", e => { const f = e.target.dataset.lpf, li = e.target.closest("[data-lpi]"); if (f && li) LPQ[+li.dataset.lpi][f] = e.target.value; if (e.target.id === "lpOn") lpTotal(); });

  /* the pasted video is tried in a small player exactly the way the portal plays it (youtube-nocookie,
     nobody signed in), so a video that is private, removed, not embeddable or age-restricted is caught
     here before any student meets it. Its length fills itself in. */
  let lProbe = null, lProbeId = "", lProbeT = 0, lPlayable = null, ytApi = null;
  const loadYtApi = () => ytApi || (ytApi = new Promise((res, rej) => {
    if (window.YT && YT.Player) return res();
    window.onYouTubeIframeAPIReady = () => res();
    const sc = document.createElement("script"); sc.src = "https://www.youtube.com/iframe_api"; sc.onerror = () => { ytApi = null; rej(); }; document.head.appendChild(sc);
  }));
  function lCheckState(kind, t, sub) { const c = $("#lCheck"); c.hidden = false; c.dataset.s = kind; $("#lChkT").textContent = t; $("#lChkS").textContent = sub; }
  function probe() {
    const id = ytId($("#lYt").value);
    if (!id) { lPlayable = null; lProbeId = ""; if (lProbe) { try { lProbe.destroy(); } catch (e) {} lProbe = null; } $("#lCheck").hidden = !$("#lYt").value.trim(); if ($("#lYt").value.trim()) lCheckState("bad", "That isn't a YouTube link", "Copy the link from YouTube's Share button and paste it here."); return; }
    if (id === lProbeId) return;
    lProbeId = id; lPlayable = null; lCheckState("wait", "Checking the video…", "Making sure it plays inside the portal for every student.");
    loadYtApi().then(() => {
      if (lProbe) { try { lProbe.destroy(); } catch (e) {} }
      const m = document.createElement("div"); $("#lProbe").replaceChildren(m);
      lProbe = new YT.Player(m, { videoId: id, host: "https://www.youtube-nocookie.com", playerVars: { controls: 0, rel: 0, playsinline: 1, mute: 1, origin: location.origin },
        events: {
          onReady: ev => { ev.target.mute(); ev.target.playVideo(); clearTimeout(lProbeT); lProbeT = setTimeout(() => { if (lPlayable === null && lProbeId === id) { lPlayable = true; okProbe(ev.target); } }, 4000); },
          onStateChange: ev => { if (ev.data === 1 && lProbeId === id && !lPlayable) { lPlayable = true; okProbe(ev.target); ev.target.pauseVideo(); } },
          onError: ev => { if (lProbeId !== id) return; lPlayable = false; clearTimeout(lProbeT);
            lCheckState("bad", ev.data === 100 ? "This video is private or was removed" : ev.data === 2 ? "That link has a typo" : "This video won't play inside the portal",
              ev.data === 100 ? "Set it to Unlisted or Public in YouTube Studio, then paste the link again." : ev.data === 2 ? "Copy the link again from YouTube's Share button." : "In YouTube Studio turn on Allow embedding and set the age restriction to No, don't restrict. An 18+ video can't play inside any website."); }
        } });
    }).catch(() => lCheckState("wait", "Couldn't check the video", "Check your internet. You can still save it."));
  }
  function okProbe(pl) {
    const d = pl.getDuration ? pl.getDuration() : 0;
    if (d && !$("#lMin").value) $("#lMin").value = Math.max(1, Math.round(d / 60));
    const t = pl.getVideoData ? (pl.getVideoData().title || "") : "";
    if (t && !$("#lTitle").value.trim()) $("#lTitle").value = t;
    lCheckState("ok", "Plays for every student", "Under 18 or over, signed in to YouTube or not." + (d ? " Length " + Math.round(d / 60) + " min." : ""));
  }
  let lYtT = 0;
  $("#lYt").addEventListener("input", () => { clearTimeout(lYtT); lYtT = setTimeout(probe, 450); });
  $("#lYt").addEventListener("paste", () => setTimeout(probe, 30));
  function lReset() {
    $("#fLec").reset(); $("#lId").value = ""; $("#lCancel").hidden = true; setKind("unlisted"); $("#lAll").textContent = "Untick all";
    LNOTES = []; LNEW = []; LGONE = []; drawNotes(); LPQ = []; drawLp(); segPick("lLate", "late"); segPick("lRel", "direct"); setType("video");
    document.querySelectorAll("#lCourses input").forEach(i => i.checked = true);
    $("#lCheck").hidden = true; lProbeId = ""; lPlayable = null; if (lProbe) { try { lProbe.destroy(); } catch (e) {} lProbe = null; }
  }
  $("#fLec").addEventListener("submit", async e => {
    e.preventDefault();
    const kind = lType(), id = kind === "video" ? ytId($("#lYt").value) : null, err = $("#lErr"), courses = lCourses(), cw = $("#lCw").value.trim();
    if (!courses.length) return showErr(err, "Tick at least one course.");
    if (!$("#lTitle").value.trim()) return showErr(err, "The title is needed.");
    if (!$("#lTopic").value.trim()) $("#lTopic").value = "Class activity";
    if (kind === "video" && !id) return showErr(err, "That doesn't look like a YouTube link.");
    if (kind === "notes" && !LNOTES.length && !LNEW.length && !cw) return showErr(err, "Add the notes or the classwork question for this class.");
    const useSet = kind === "assignment" && !$("#lId").value && LPQ.length > 0;
    if (useSet) { const bad = LPQ.findIndex(x => !x.q.trim()); if (bad >= 0) return showErr(err, `Write the question for ${lpName(LPQ, bad)}.`); }
    if (kind === "assignment" && !useSet && !cw) return showErr(err, "Write the assignment question, or add Part A / Part B questions below.");
    if (kind === "assignment" && !useSet && !(Number($("#lCwM").value) >= 1)) return showErr(err, "Give the marks it is out of.");
    if (kind === "assignment" && $("#lDue").value && new Date($("#lDue").value) < new Date() && !$("#lId").value && !(await ask({ title: "The due date has already passed", text: segVal("lLate") === "close" ? "Students won't be able to send it at all. Save anyway?" : "Every answer will be marked Late. Save anyway?", ok: "Save anyway" }))) return;
    if (cw && !useSet && !$("#lCwT").value) return showErr(err, kind === "assignment" ? "Choose the task type, so the AI marks it against the right mark scheme." : "Choose the classwork task, so the AI marks it against the right mark scheme.");
    if (kind === "video" && lPlayable === false && !(await ask({ title: "This video won't play for students", text: "YouTube refused to play it inside the portal. Save it anyway and fix it in YouTube Studio later?", ok: "Save anyway" }))) return;
    showErr(err, "");
    const save = $("#lSave"); save.disabled = true; const was = save.textContent;
    const lid = $("#lId").value || (crypto.randomUUID ? crypto.randomUUID() : null);
    if (!lid) { save.disabled = false; return showErr(err, "This browser is too old to add notes. Update it and try again."); }
    // notes go up first, into notes/<lesson id>/…; removed ones are deleted after the save
    const notes = LNOTES.slice();
    for (let i = 0; i < LNEW.length; i++) {
      const f = LNEW[i], bar = $(`[data-nbar="n${i}"]`); save.textContent = `Uploading ${i + 1} of ${LNEW.length}…`;
      if (bar) { bar.hidden = false; bar.classList.remove("lnote__bar--done"); }
      const safe = f.name.replace(/[^A-Za-z0-9._-]+/g, "-").replace(/^-+|-+$/g, "").slice(-80) || "notes";
      const path = `${lid}/${Date.now()}-${i + 1}-${safe}`;
      const ue = await upNote(path, f, p => { const pc = Math.round(p * 100); if (bar) bar.firstChild.style.width = pc + "%"; save.textContent = `Uploading ${i + 1} of ${LNEW.length} · ${pc}%`; });
      if (ue) { save.disabled = false; save.textContent = was; LNOTES = notes; LNEW = LNEW.slice(i); drawNotes(); /* the ones already up aren't sent twice */
        return showErr(err, `Couldn't upload "${f.name}": ${ue}`); }
      if (bar) { bar.firstChild.style.width = "100%"; bar.classList.add("lnote__bar--done"); }
      notes.push({ path, name: f.name.slice(0, 120), type: f.type || "application/pdf", size: f.size });
    }
    save.textContent = was;
    const row = { courses, topic: $("#lTopic").value.trim(), title: $("#lTitle").value.trim(), kind, youtube_id: id, yt_kind: lKind(),
      minutes: kind === "video" ? Number($("#lMin").value) || null : null, notes, classwork: cw || null,
      cw_task: cw ? $("#lCwT").value : null, cw_max: cw ? Number($("#lCwM").value) || null : null,
      due_at: kind === "assignment" && $("#lDue").value ? new Date($("#lDue").value).toISOString() : null,
      late_ok: segVal("lLate") !== "close", release: kind === "assignment" ? segVal("lRel") || "direct" : "direct" };
    const sort0 = LROWS.reduce((m, x) => Math.max(m, x.sort || 0), 0) + 1;
    let ins = [{ ...row, id: lid, sort: sort0, created_by: ME.id }];
    if (useSet) {
      // one assignment, many questions: each Part A / Part B is its own row (sent and marked on its own), linked by set_id;
      // the first row carries the files, the heading's notification and the marks for sending on time
      const head = row.title, pp = $("#lpPaper").value, on = Math.max(0, Math.min(20, Math.round(+$("#lpOn").value || 0)));
      ins = LPQ.map((x, i) => ({ ...row, id: i ? crypto.randomUUID() : lid, title: head + " · " + lpName(LPQ, i), set_title: head, set_id: lid,
        part: x.k + (LPQ.slice(0, i + 1).filter(y => y.k === x.k).length), classwork: x.q.trim(), cw_task: pp + (x.k === "A" ? "a" : "b"),
        cw_max: x.k === "A" ? 10 : 4, notes: i ? [] : notes, ontime_marks: i ? null : on, sort: sort0 + i, created_by: ME.id }));
    }
    const { error } = $("#lId").value ? await sb.from("lectures").update(row).eq("id", lid) : await sb.from("lectures").insert(ins);
    save.disabled = false;
    if (error) return showErr(err, error.message);
    if (LGONE.length) await sb.storage.from("notes").remove(LGONE.map(n => n.path));
    toast((kind === "assignment" ? "Assignment saved for " : kind === "notes" ? "Notes saved for " : "Lecture saved for ") + courseText(courses) + (kind === "assignment" && !$("#lId").value ? ". Students have been told" : "")); lReset(); LOAD.lectures();
  });
  $("#lCancel").addEventListener("click", lReset);

  /* ---- paste many: "Topic | Title | link | minutes | courses | public", or the YouTube helper's JSON ---- */
  let LPASTE = [];
  function parsePaste(txt) {
    const out = [], t = txt.trim(); if (!t) return out;
    let arr = null;
    if (/^[\[{]/.test(t)) { try { const j = JSON.parse(t); arr = Array.isArray(j) ? j : Array.isArray(j.lectures) ? j.lectures : [j]; } catch (e) { arr = null; } }
    const rows = arr ? arr.map(o => ({ topic: o.topic, title: o.title, link: o.url || o.link || o.youtube || o.youtube_id || o.id, minutes: o.minutes, courses: o.courses, vis: o.visibility || o.yt_kind || o.privacy }))
      : t.split(/\r?\n/).filter(x => x.trim() && !/^\s*#/.test(x)).map(x => { const c = x.split(/\s*[|\t]\s*/); return { topic: c[0], title: c[1], link: c[2], minutes: c[3], courses: c[4], vis: c[5] }; });
    for (const r of rows) {
      const topic = String(r.topic || "").trim().slice(0, 80) || "Class activity", title = String(r.title || "").trim().slice(0, 200), yt = ytId(r.link);
      let courses = Array.isArray(r.courses) ? r.courses.map(String) : String(r.courses || "").split(/[,\s]+/).filter(Boolean);
      courses = courses.filter(c => ["2058", "0493"].includes(c)); if (!courses.length) courses = ["2058", "0493"];
      const vis = /public/i.test(String(r.vis || "")) ? "public" : "unlisted", min = Math.round(Number(String(r.minutes || "").replace(/[^0-9.]/g, ""))) || null;
      const why = !title ? "no title" : !yt ? "no YouTube link" : LROWS.some(l => l.youtube_id === yt) ? "already added" : out.some(o => o.youtube_id === yt) ? "twice in the list" : "";
      out.push({ topic, title, youtube_id: yt, minutes: min && min < 600 ? min : null, courses, yt_kind: vis, why });
    }
    return out;
  }
  $("#lPasteGo").addEventListener("click", () => {
    LPASTE = parsePaste($("#lPaste").value);
    const ok = LPASTE.filter(r => !r.why);
    $("#lPasteOut").innerHTML = !LPASTE.length ? `<div class="empty">Nothing to add: paste one lecture per line.</div>` : `<p class="hint"><b>${ok.length}</b> ready to save${LPASTE.length > ok.length ? ` · ${LPASTE.length - ok.length} skipped` : ""}</p>` +
      LPASTE.map(r => `<div class="row lp${r.why ? " lp--bad" : ""}"><span class="lth">${r.youtube_id ? `<img class="lthumb" src="https://i.ytimg.com/vi/${esc(r.youtube_id)}/mqdefault.jpg" alt="" width="96" height="54" loading="lazy" referrerpolicy="no-referrer">` : ""}</span>
        <div class="row__m"><b>${esc(r.title || "(no title)")}</b><span>${esc(r.topic || "(no topic)")} · ${esc(courseText(r.courses))} · ${r.yt_kind === "public" ? "Public" : "Unlisted"}${r.minutes ? " · " + r.minutes + " min" : ""}${r.why ? ` · <b class="lp__why">Skipped: ${r.why}</b>` : ""}</span></div></div>`).join("");
    $("#lPasteSave").disabled = !ok.length; btnText($("#lPasteSave"), ok.length ? `Save ${ok.length} ${ok.length === 1 ? "lecture" : "lectures"}` : "Save all");
  });
  $("#lPaste").addEventListener("input", () => { $("#lPasteSave").disabled = true; });
  $("#lPasteSave").addEventListener("click", async () => {
    const ok = LPASTE.filter(r => !r.why); if (!ok.length) return;
    if (!(await ask({ title: `Add ${ok.length} ${ok.length === 1 ? "lecture" : "lectures"}?`, text: "They appear in the portal for the students of each lecture's courses straight away. You can hide or edit any of them afterwards.", ok: "Add them" }))) return;
    const b = $("#lPasteSave"); b.disabled = true;
    // one call: the students get a single "12 new lectures" notification, not one per lecture
    const { data, error } = await sb.rpc("lectures_bulk_add", { p_rows: ok.map(r => ({ topic: r.topic, title: r.title, youtube_id: r.youtube_id, minutes: r.minutes, courses: r.courses, yt_kind: r.yt_kind })) });
    if (error || !data || !data.ok) { b.disabled = false; return toast(error ? error.message : data && data.reason === "too_many" ? "500 at a time at most" : "Couldn't save them", 1); }
    const added = data.n;
    toast(`${added} ${added === 1 ? "lecture" : "lectures"} added`); $("#lPaste").value = ""; $("#lPasteOut").innerHTML = ""; LPASTE = []; btnText(b, "Save all");
    LOAD.lectures();
  });
  $("#lHost").addEventListener("click", async e => {
    const row = e.target.closest("[data-l]"); if (!row) return;
    const l = LROWS.find(x => x.id === row.dataset.l);
    if (e.target.closest("[data-lpub]")) { await sb.from("lectures").update({ published: !l.published }).eq("id", l.id); return LOAD.lectures(); }
    if (e.target.closest("[data-ldel]")) { if (!(await ask({ title: "Delete “" + l.title + "”?", text: "Students won't see this lesson any more" + ((l.notes || []).length ? ", and its notes are deleted too." : ".") + (lecNum(l.title) != null ? " The lectures after it move up one number, so there's no gap." : ""), ok: "Delete", danger: true }))) return; const { error: de } = await sb.from("lectures").delete().eq("id", l.id); if (de) return toast("Couldn't delete it", 1); if ((l.notes || []).length) await sb.storage.from("notes").remove(l.notes.map(n => n.path)); const rn = lecNum(l.title) != null ? await renumber(true) : 0; toast(rn ? `Deleted. ${rn} ${rn === 1 ? "lecture was" : "lectures were"} renumbered to close the gap` : "Deleted"); return LOAD.lectures(); }
    if (e.target.closest("[data-lrep]")) { ASG_OPEN = l.id; go("insights"); setTimeout(() => anTab("asg"), 30); return; }
    if (e.target.closest("[data-ledit]")) {
      lReset();
      $("#lId").value = l.id; $("#lTopic").value = l.topic; $("#lTitle").value = l.title; $("#lYt").value = l.youtube_id ? "https://youtu.be/" + l.youtube_id : ""; $("#lMin").value = l.minutes || "";
      LNOTES = (l.notes || []).slice(); drawNotes(); $("#lCw").value = l.classwork || ""; $("#lCwT").value = l.cw_task || ""; $("#lCwM").value = l.cw_max || ""; cwMore();
      document.querySelectorAll("#lCourses input").forEach(i => i.checked = (l.courses || []).includes(i.value));
      $("#lAll").textContent = (l.courses || []).length === 4 ? "Untick all" : "Tick all"; setKind(l.yt_kind || "unlisted");
      $("#lDue").value = toLocalInput(l.due_at); segPick("lLate", l.late_ok === false ? "close" : "late"); segPick("lRel", l.release || "direct");
      $("#lCancel").hidden = false; setType(l.kind || "video"); showTabOf($("#fLec")); $("#fLec").scrollIntoView({ behavior: "smooth" }); if (l.kind === "video") probe();
    }
  });

  /* ================================================================= CRASH COURSES & WORKSHOPS */
  let CROWS = [], CEXTRA = [];
  function crashCampusChecks(selected) {
    const base = CAMPUSES.filter(c => c.active && c.kind === "evening").map(c => c.name);
    const all = [...new Set(base.concat(CEXTRA).concat(selected || []))];
    $("#cCampuses").innerHTML = all.map(n => `<label class="chk"><input type="checkbox" value="${esc(n)}"${(selected || []).includes(n) ? " checked" : ""}>${esc(n)}</label>`).join("");
  }
  const cSegPick = (id, v) => $$(`#${id} .mini`).forEach(b => b.classList.toggle("mini--on", b.dataset.v === v));
  const cSeg = id => ($(`#${id} .mini--on`) || {}).dataset?.v;
  /* dates for each place: one row per ticked campus, plus Online. Empty boxes use the dates above. */
  let CSESS = {};
  const cKeep = () => { $$("#cSess .sess").forEach(r => { CSESS[r.dataset.place] = Object.fromEntries($$("[data-k]", r).map(i => [i.dataset.k, i.value.trim()])); }); };
  function cSessRender() {
    cKeep();
    const m = cSeg("cMode"), one = cSeg("cWhere") === "venue", list = (m === "online" ? [] : one ? [VENUE1] : $$("#cCampuses input:checked").map(i => i.value)).concat(m === "campus" ? [] : ["Online"]);
    $("#cSess").innerHTML = list.length ? list.map(pl => { const v = CSESS[pl] || {}, on = pl === "Online", f = (k, t, ph, lab) => `<label>${lab}<input data-k="${k}" type="${t}" value="${esc(v[k] || "")}" placeholder="${esc(ph)}"${t === "url" ? ' maxlength="400"' : ' maxlength="80"'}></label>`;
      const isV = pl === VENUE1;
      return `<div class="sess" data-place="${esc(pl)}"><b>${on ? "Online" : isV ? "The venue" : esc(pl)}<small>${on ? "live, joining link on WhatsApp" : isV ? "name and map link below" : "campus"}</small></b>${f("starts", "date", "", "Starts")}${f("ends", "date", "", "Ends")}${f("when", "text", "or e.g. Starts mid-January", "Until fixed")}${f("time", "text", "Sat & Sun, 5 to 8 pm", "Days & time")}
        ${on || isV ? "" : `<div class="sess-x">${f("venue", "text", "Hall or room, if different", "Venue")}${f("map", "url", "https://maps.app.goo.gl/…", "Google Maps link")}</div>`}</div>`; }).join("") : `<p class="hint">Tick at least one campus.</p>`;
  }
  /* one venue for every campus: Sir fills its name, area and map link in the venue box; until then the website says it is being finalised */
  const VENUE1 = "Venue in Karachi";
  const cSessRows = () => { cKeep(); return $$("#cSess .sess").map(r => { const v = CSESS[r.dataset.place] || {}, o = { place: r.dataset.place };
    ["starts", "ends", "when", "time", "venue", "map"].forEach(k => { if (v[k]) o[k] = v[k]; }); return o; }); };
  function cModeUi() {
    const m = cSeg("cMode"), online = m === "online";
    const one = !online && cSeg("cWhere") === "venue";
    $("#cWhereWrap").hidden = online; $("#cCampWrap").hidden = online || one; $("#cVenueWrap").hidden = !one; $("#cJoin").closest(".fld").hidden = m === "campus";
    $("#cFeeC").previousElementSibling.textContent = one ? "Fee at the venue (Rs)" : "Fee at a campus (Rs)";
    $("#cFeeWrap").hidden = m === "campus"; $("#cFeeCWrap").hidden = online;
    cSessRender();
  }
  ["cKind", "cMode", "cWhere"].forEach(id => $("#" + id).addEventListener("click", e => { const b = e.target.closest(".mini"); if (!b) return; cSegPick(id, b.dataset.v);
    if (id === "cKind" && !$("#cId").value) cSegPick("cWhere", b.dataset.v === "workshop" ? "venue" : "campuses"); /* a new workshop starts as one venue */
    cModeUi(); }));
  $("#cCampuses").addEventListener("change", () => cSessRender());
  const fmtD = d => d ? new Date(d + "T00:00").toLocaleDateString("en-GB", { weekday: "short", day: "numeric", month: "short", year: "numeric" }) : "";
  LOAD.crash = async first => {
    if (first) { crashCampusChecks([]); cModeUi(); }
    if (!isAdmin()) { $$('[data-tabs="crash"] [data-tab="edit"], [data-tabs="crash"] [data-tab="list"]').forEach(b => b.hidden = true); showTabOf($("#suHost")); return loadSignups(); }
    $("#cHost").innerHTML = skel(2);
    const { data } = await sb.from("crash_courses").select("*").order("starts", { ascending: false, nullsFirst: true });
    CROWS = data || [];
    $("#suEv").innerHTML = `<option value="">Everything</option>` + CROWS.map(c => `<option value="${c.id}">${esc(c.title)}</option>`).join("");
    const today = todayPK();
    $("#cHost").innerHTML = CROWS.length ? CROWS.map(c => {
      const over = (c.ends || c.starts) && (c.ends || c.starts) < today;
      const when = c.starts ? fmtD(c.starts) + (c.ends && c.ends !== c.starts ? " to " + fmtD(c.ends) : "") : (c.when_text || "Date not set");
      return `<div class="row" data-c="${c.id}">
      <div class="row__m"><b>${esc(c.title)} <span class="pill">${c.kind === "workshop" ? "Workshop" : "Crash course"}</span> ${c.soon ? '<span class="pill pill--new">announcing soon</span> ' : ""}${!c.published ? '<span class="pill pill--off">hidden</span>' : over ? '<span class="pill">past</span>' : '<span class="pill pill--on">on the website</span>'}${c.reg_open ? "" : ' <span class="pill pill--off">sign-ups closed</span>'}</b>
        <span>${esc(when)}${c.time_text ? " · " + esc(c.time_text) : ""}${c.weeks ? " · " + c.weeks + " weeks" : ""}</span>
        <span>${c.mode === "online" ? "Online only" : (c.mode === "both" ? "In person + online: " : "") + ((c.sessions || []).some(x => x.place === VENUE1) ? "one venue, " + esc(c.venue || "not fixed yet") : esc(c.campuses.join(" · ") || c.venue || ""))}${c.campus_fee_rs ? " · campus Rs " + Number(c.campus_fee_rs).toLocaleString("en-PK") : ""}${c.fee_rs ? " · online Rs " + Number(c.fee_rs).toLocaleString("en-PK") : ""}${!c.fee_rs && !c.campus_fee_rs ? " · fee not set" : ""}${c.seats ? " · " + c.seats + " seats" : ""}</span>
        ${(c.sessions || []).some(x => x.starts || x.when || x.time) ? `<span>${(c.sessions || []).map(x => esc(x.place) + ": " + esc(x.starts ? fmtD(x.starts) : x.when || "dates above") + (x.time ? ", " + esc(x.time) : "")).join(" · ")}</span>` : ""}
        ${c.venue ? `<span>${esc(c.venue)}${c.map_url ? ` · <a href="${esc(c.map_url)}" target="_blank" rel="noopener">map</a>` : ""}</span>` : ""}${c.note ? `<span>${esc(c.note)}</span>` : ""}</div>
      <div class="row__a"><button class="mini" data-csu>Sign-ups</button><button class="mini" data-cedit>Edit</button><button class="mini mini--bad" data-cdel>Delete</button></div></div>`; }).join("") : `<div class="empty">Nothing yet. The website says “dates announced soon”.</div>`;
  };
  $("#cCampusX").addEventListener("keydown", e => {
    if (e.key !== "Enter") return; e.preventDefault();
    const v = e.target.value.trim(); if (!v) return;
    const sel = $$("#cCampuses input:checked").map(i => i.value).concat(v); CEXTRA.push(v); crashCampusChecks(sel); e.target.value = ""; cSessRender();
  });
  async function rebuildSite() {
    const r = await fn("site-rebuild", {});
    toast(r && r.ok ? "Saved. The website updates in about a minute." : "Saved. The website will update on its next rebuild.");
  }
  const nOrNull = v => v === "" ? null : Math.round(Number(v));
  function cReset() { $("#fCrash").reset(); $("#cId").value = ""; $("#cCancel").hidden = true; CSESS = {}; $("#cSess").innerHTML = ""; cSegPick("cKind", "crash"); cSegPick("cMode", "both"); cSegPick("cWhere", "campuses"); crashCampusChecks([]); cModeUi(); }
  $("#fCrash").addEventListener("submit", async e => {
    e.preventDefault();
    const err = $("#cErr"), mode = cSeg("cMode"), online = mode === "online", one = !online && cSeg("cWhere") === "venue", campuses = online || one ? [] : $$("#cCampuses input:checked").map(i => i.value), sessions = cSessRows();
    const url = v => { v = v.trim(); return v ? v : null; };
    const row = { title: $("#cTitle").value.trim(), kind: cSeg("cKind"), mode: cSeg("cMode"), starts: $("#cStart").value || null, ends: $("#cEnd").value || null,
      when_text: $("#cWhen").value.trim() || null, time_text: $("#cTime").value.trim() || null, weeks: nOrNull($("#cWeeks").value),
      fee_rs: mode === "campus" ? null : nOrNull($("#cFee").value), campus_fee_rs: online ? null : nOrNull($("#cFeeC").value), sessions, soon: $("#cSoon").checked,
      seats: nOrNull($("#cSeats").value), venue: one ? $("#cVenue").value.trim() || null : null, area: one ? $("#cArea").value.trim() || null : null, map_url: one ? url($("#cMap").value) : null, join_url: url($("#cJoin").value),
      codes: $$("#cCodes input:checked").map(i => i.value), campuses, note: $("#cNote").value.trim() || null, published: $("#cPub").checked, reg_open: $("#cOpen").checked };
    if (row.title.length < 3) return showErr(err, "Give it a title.");
    const sd = sessions.map(x => x.starts).filter(Boolean).sort(), se = sessions.map(x => x.ends || x.starts).filter(Boolean).sort();
    if (!row.starts && sd.length) row.starts = sd[0];
    if (!row.ends && se.length && se[se.length - 1] !== row.starts) row.ends = se[se.length - 1];
    if (!row.starts && !row.when_text && !row.soon && !sessions.some(x => x.when)) return showErr(err, "Choose a start date, write when it starts (e.g. Starts January 2027), or tick “announcing soon”.");
    if (sessions.some(x => x.ends && x.starts && x.ends < x.starts)) return showErr(err, "One place ends before it starts. Check the dates for each place.");
    if (sessions.some(x => x.map && !/^https:\/\//i.test(x.map))) return showErr(err, "Paste each Google Maps link in full (starting https://).");
    if (row.ends && row.starts && row.ends < row.starts) return showErr(err, "The end date is before the start date.");
    if (!online && !one && !campuses.length) return showErr(err, "Tick the campuses students can choose, or choose “One venue in Karachi”.");
    if (row.map_url && !/^https:\/\//i.test(row.map_url)) return showErr(err, "Paste the full Google Maps link (starting https://).");
    if (row.join_url && !/^https:\/\//i.test(row.join_url)) return showErr(err, "Paste the full joining link (starting https://).");
    showErr(err, "");
    const { error } = $("#cId").value ? await sb.from("crash_courses").update(row).eq("id", $("#cId").value) : await sb.from("crash_courses").insert({ ...row, created_by: ME.id });
    if (error) return showErr(err, error.message);
    cReset(); LOAD.crash(); rebuildSite();
  });
  $("#cCancel").addEventListener("click", cReset);
  $("#cHost").addEventListener("click", async e => {
    const row = e.target.closest("[data-c]"); if (!row) return;
    const c = CROWS.find(x => x.id === row.dataset.c);
    if (e.target.closest("[data-csu]")) { $("#suEv").value = c.id; showTabOf($("#suHost")); return loadSignups(); }
    if (e.target.closest("[data-cdel]")) { if (!(await ask({ title: "Delete “" + c.title + "”?", text: "It disappears from the website. Its sign-ups stay in Queries.", ok: "Delete", danger: true }))) return; await sb.from("crash_courses").delete().eq("id", c.id); LOAD.crash(); return rebuildSite(); }
    if (e.target.closest("[data-cedit]")) {
      cReset();
      $("#cId").value = c.id; $("#cTitle").value = c.title; $("#cStart").value = c.starts || ""; $("#cEnd").value = c.ends || ""; $("#cWhen").value = c.when_text || "";
      $("#cTime").value = c.time_text || ""; $("#cWeeks").value = c.weeks ?? ""; $("#cFee").value = c.fee_rs ?? ""; $("#cFeeC").value = c.campus_fee_rs ?? ""; $("#cSeats").value = c.seats ?? ""; $("#cSoon").checked = !!c.soon;
      CSESS = Object.fromEntries((c.sessions || []).map(x => [x.place, x])); $("#cSess").innerHTML = "";
      $("#cVenue").value = c.venue || ""; $("#cArea").value = c.area || ""; $("#cMap").value = c.map_url || ""; $("#cJoin").value = c.join_url || "";
      $("#cNote").value = c.note || ""; $("#cPub").checked = c.published; $("#cOpen").checked = c.reg_open !== false;
      cSegPick("cKind", c.kind || "crash"); cSegPick("cMode", c.mode || "campus");
      cSegPick("cWhere", (c.sessions || []).some(x => x.place === VENUE1) || (c.mode !== "online" && !(c.campuses || []).length) ? "venue" : "campuses");
      $$("#cCodes input").forEach(i => { i.checked = c.codes.includes(i.value); }); crashCampusChecks(c.campuses); cModeUi();
      $("#cCancel").hidden = false; showTabOf($("#fCrash")); $("#fCrash").scrollIntoView({ behavior: "smooth" });
    }
  });
  /* sign-ups: slips are checked by the slip checker; the team sends the pass on WhatsApp and marks it sent */
  let SU = [];
  const SU_ST = { waiting_slip: ["Waiting for slip", ""], new: ["New", "pill--new"], paid: ["Paid · send pass", "pill--on"], pass_sent: ["Pass sent", ""], cancelled: ["Cancelled", "pill--off"] };
  async function loadSignups() {
    $("#suHost").innerHTML = skel(3);
    const { data, error } = await sb.rpc("event_signups", { p_event: $("#suEv").value || null });
    if (error) { $("#suHost").innerHTML = `<p class="hint">${esc(error.message)}</p>`; return; }
    const st = $("#suSt").value; SU = (data || []).filter(r => !st || r.state === st);
    $("#suHost").innerHTML = SU.length ? SU.map(r => {
      const [lab, cls] = SU_ST[r.state] || [r.state || "", ""];
      const ai = r.ai_state && r.ai_state !== "ok" && r.amount ? ` <span class="pill pill--off">slip: ${esc(r.ai_state)}</span>` : "";
      return `<div class="row" data-su="${r.id}"><div class="row__m"><b>${esc(r.name)} <span class="pill ${cls}">${esc(lab)}</span>${ai}</b>
        <span>${esc(r.event)} · ${esc(r.when || "")} · ${esc(r.campus || "")}${r.amount ? " · Rs " + Number(r.amount).toLocaleString("en-PK") : ""}</span>
        <span>${esc(r.phone)}${r.parent_phone ? " · parent " + esc(r.parent_phone) : ""} · ${esc(r.email || "")}</span>${r.ai && r.ai_state !== "ok" ? `<span class="hint">${esc(r.ai)}</span>` : ""}</div>
        <div class="row__a">${r.slip ? `<button class="mini" data-suslip>Slip</button>` : ""}${r.state === "paid" || r.state === "new" ? `<button class="mini mini--on" data-supass>Send pass</button>` : ""}${r.state === "waiting_slip" || (r.amount && r.ai_state && r.ai_state !== "ok" && r.state !== "paid" && r.state !== "pass_sent") ? `<button class="mini" data-supaid>Mark paid</button>` : ""}${r.state !== "cancelled" && r.state !== "pass_sent" ? `<button class="mini mini--bad" data-sucancel>Cancel</button>` : ""}${isAdmin() ? DELBTN("data-sudel", "Delete") : ""}</div></div>`; }).join("") : `<div class="empty">No sign-ups here yet.</div>`;
  }
  $("#suEv").addEventListener("change", loadSignups); $("#suSt").addEventListener("change", loadSignups);
  $("#suHost").addEventListener("click", async e => {
    const row = e.target.closest("[data-su]"); if (!row) return;
    const r = SU.find(x => String(x.id) === row.dataset.su); if (!r) return;
    const set = async (st, msg) => { const { data } = await sb.rpc("order_set_state", { p_query: r.id, p_state: st, p_note: null }); toast(data && data.ok ? msg : "Couldn't update it", !(data && data.ok)); loadSignups(); };
    if (e.target.closest("[data-suslip]")) { const { data } = await sb.storage.from("slips").createSignedUrl(r.slip, 300); if (data) window.open(data.signedUrl, "_blank", "noopener"); return; }
    if (e.target.closest("[data-supaid]")) { if (!(await ask({ title: "Mark " + r.name + " as paid?", text: "Only if you've checked the money reached Sir's account.", ok: "Mark paid" }))) return; return set("paid", "Marked paid"); }
    if (e.target.closest("[data-sudel]")) { if (await deleteQuery(r.id, r.name, "sign-up", r.slip)) loadSignups(); return; }
    if (e.target.closest("[data-sucancel]")) { if (!(await ask({ title: "Cancel " + r.name + "'s sign-up?", ok: "Cancel it", danger: true }))) return; return set("cancelled", "Cancelled"); }
    if (e.target.closest("[data-supass]")) {
      const first = String(r.name || "").split(" ")[0];
      const txt = `Assalam o Alaikum ${first},\n\nYour pass for Sir Mohammad Fazil Maniya's ${r.event} is confirmed. ✅\n\nPass no: MFM-${r.id}\nName: ${r.name}\nWhen: ${r.when || ""}${r.time ? "\nTime: " + r.time : ""}${r.join ? "\nJoin here: " + r.join : r.campus && r.campus !== "Online" ? "\nCampus: " + r.campus : ""}\n\nPlease keep this message. See you there, InshaAllah.`;
      const ph = String(r.phone || "").replace(/\D/g, "").replace(/^0/, "92");
      window.open("https://wa.me/" + ph + "?text=" + encodeURIComponent(txt), "_blank", "noopener");
      if (await ask({ title: "Did the pass go to " + r.name + "?", text: "Mark it sent once you've pressed send in WhatsApp.", ok: "Yes, mark sent" })) set("pass_sent", "Pass marked sent");
    }
  });

  /* ================================================================= ASSISTANTS */
  /* Sir's assistants: the numbers on one line, that assistant's controls on a bar right under it,
     so nothing is cut off on a laptop and every button stays one tap away */
  function teamTable(team, mini) {
    const head = `<thead><tr><th>Assistant</th><th>Campuses</th><th>Open</th><th>Handled 7d</th><th>Avg reply</th><th>Attendance 7d</th><th>Papers 7d</th><th title="AI rechecks this assistant asked for this month, paid from your total">Rechecks · month</th><th>Last seen</th></tr></thead>`;
    const stats = t => `<td><b>${esc(t.full_name)}</b><div class="hint mono">${esc(t.login_id)}${t.status !== "active" ? ' · <span style="color:var(--bad)">' + esc(t.status) + "</span>" : ""}</div></td>
        <td>${esc((t.campuses || []).join(", ") || "None")}</td><td class="num">${t.open_queries}</td><td class="num">${t.handled_7d}</td><td>${t.avg_response_hours == null ? "–" : t.avg_response_hours + " h"}</td>
        <td class="num">${t.attendance_marked_7d}</td><td class="num">${t.papers_reviewed_7d}</td>
        <td title="${t.rechecks_all || 0} rechecks in all${isSir() ? ", " + rs(+t.recheck_rs_all || 0) : ""}">${t.rechecks_month ? `<b>${t.rechecks_month}</b>${isSir() ? " · " + rs(+t.recheck_rs_month || 0) : ""}` : "0"}${t.rechecks_waiting ? `<div class="hint">${t.rechecks_waiting} waiting</div>` : ""}</td><td>${ago(t.last_seen_at)}</td>`;
    if (mini) return `<table class="tbl">${head}<tbody>` + team.map(t => `<tr data-t="${t.assistant_id}">${stats(t)}</tr>`).join("") + "</tbody></table>";
    return `<table class="tbl tbl--team">${head}<tbody>` + team.map((t, i) => `${i ? '<tr class="gap" aria-hidden="true"><td colspan="9"></td></tr>' : ""}
      <tr class="main" data-t="${t.assistant_id}">${stats(t)}</tr>
      <tr class="acts" data-t="${t.assistant_id}"><td colspan="9"><div class="row__a">
          <span class="swl"><span class="sw" role="switch" tabindex="0" aria-checked="${t.can_review_papers}" data-tpapers aria-label="Can review papers"></span>Reviews papers</span>
          <span class="swl" title="When on, the changes ${esc(t.full_name)} makes to the AI's marking teach the checker, like yours do"><span class="sw" role="switch" tabindex="0" aria-checked="${!!t.can_train_ai}" data-ttrain aria-label="Trains the AI"></span>Trains the AI${t.corrections_30d ? ` <span class="hint">(${t.corrections_30d} ${t.corrections_30d === 1 ? "change" : "changes"} in 30 days)</span>` : ""}</span>
          ${t.tests_waiting ? `<span class="hint"><b>${t.tests_waiting}</b> ${t.tests_waiting === 1 ? "test waits" : "tests wait"} on their campuses</span>` : ""}
          <button class="mini" data-tcamp>Campuses</button>
          <button class="mini" data-tlog>Activity</button><button class="mini" data-treset>New password</button>
          ${t.status === "active" ? `<button class="mini mini--bad" data-tstat="paused">Pause</button>` : `<button class="mini mini--ok" data-tstat="active">Reactivate</button>`}
          <button class="mini mini--bad" data-tdel>Delete</button></div></td></tr>`).join("") + "</tbody></table>";
  }
  document.addEventListener("error", e => { const t = e.target; if (t && t.classList && t.classList.contains("lthumb")) t.remove(); }, true);
  /* campus ticks for an assistant: an academy's branches sit together under its name, each ticked on its own */
  function campusChecks(have) {
    const out = [], seen = new Set();
    /* "Online, directly with Sir Fazil" always comes first: its TA checks online registrations and tests with Sir */
    const list = CAMPUSES.filter(c => c.active || c.kind === "direct" || have.includes(c.id)).sort((a, b) => (b.kind === "direct") - (a.kind === "direct"));
    list.forEach(c => {
      if (c.kind === "direct") return out.push(`<label class="chk chk--direct"><input type="checkbox" value="${c.id}"${have.includes(c.id) ? " checked" : ""}>${esc(c.name)} <small>online registrations and tests</small></label>`);
      if (!c.brand) return out.push(`<label class="chk"><input type="checkbox" value="${c.id}"${have.includes(c.id) ? " checked" : ""}>${esc(c.name)}</label>`);
      if (seen.has(c.brand)) return; seen.add(c.brand);
      const br = CAMPUSES.filter(x => x.brand === c.brand && (x.active || have.includes(x.id)));
      out.push(`<fieldset class="br-g"><legend>${esc(c.brand)} <button class="mini" type="button" data-brall>All branches</button></legend>${br.map(x => `<label class="chk"><input type="checkbox" value="${x.id}"${have.includes(x.id) ? " checked" : ""}>${esc(x.name.replace(c.brand, "").replace(/^\s*[(·-]\s*|\s*\)\s*$/g, "") || x.name)}</label>`).join("")}</fieldset>`);
    });
    return out.join("");
  }
  document.addEventListener("click", e => { const b = e.target.closest("[data-brall]"); if (!b) return; const ins = $$("input", b.closest("fieldset")), on = !ins.every(i => i.checked); ins.forEach(i => { if (!/branch not set/.test(i.parentNode.textContent) || !on) i.checked = on; }); });
  /* ---------- assignments: results by assignment, by campus and by student, and two students side by side.
     Sir sees every campus (and what each assignment cost); a TA sees only their own campuses. ---------- */
  var ASG_OPEN = null;
  const ASG_ST = { todo: ["Not sent", "off"], missed: ["Missed", "bad"], checking: ["Being checked", "wait"], waiting: ["Waiting for approval", "wait"], marked: ["Marked", "ok"], returned: ["Returned", "bad"], incomplete: ["Needs something", "bad"] };
  const pctTone = p => p == null ? "" : p >= 70 ? "ok" : p >= 50 ? "mid" : "bad";
  const aBar = (n, of, tone) => `<span class="a-bar a-bar--${tone || "ok"}"><i style="width:${of ? Math.min(100, Math.round(n / of * 100)) : 0}%"></i></span>`;
  const dueTxt = t => t ? new Date(t).toLocaleString("en-GB", { weekday: "short", day: "numeric", month: "short", hour: "numeric", minute: "2-digit" }) : "No due date";
  async function asgLoad(host, campus) {
    if (!host) return; if (campus !== undefined) host.dataset.campus = campus;
    if (ASG_OPEN) { const id = ASG_OPEN; ASG_OPEN = null; return asgOne(host, id); }
    host.innerHTML = skel(3);
    const { data: r, error } = await sb.rpc("assignments_report", { p_lecture: null, p_campus: host.dataset.campus || null });
    if (error || !r || !r.ok) return host.innerHTML = `<div class="msg msg--bad">Couldn't load the assignments${error ? ": " + esc(error.message) : ""}</div>`;
    const list = r.list || [], cs = r.campuses || [];
    const tot = list.reduce((a, x) => ({ sent: a.sent + x.sent, of: a.of + (x.published ? x.students : 0), waiting: a.waiting + x.waiting, cost: a.cost + (+x.cost_rs || 0) }), { sent: 0, of: 0, waiting: 0, cost: 0 });
    const avgs = list.filter(x => x.avg != null), avg = avgs.length ? Math.round(avgs.reduce((a, x) => a + x.avg, 0) / avgs.length) : null;
    const stat = (v, t) => `<div class="stat"><b>${v}</b><span>${t}</span></div>`;
    host.innerHTML = `<div class="card__h"><h3>Assignments</h3><span class="sp"><select class="mini" data-acampus aria-label="Campus"><option value="">${r.admin ? "Every campus" : "All my campuses"}</option>${cs.map(c => `<option value="${c.id}"${c.id === host.dataset.campus ? " selected" : ""}>${esc(c.campus)}</option>`).join("")}</select> <button class="mini" type="button" data-acompare>Compare two students</button></span></div>
      <p class="card__s">Every assignment, who has sent it and how they did. Tap an assignment for each student's marks; tap a student for their full report.${r.admin ? " Add assignments under Lectures → Add a lecture → Assignment." : ""}</p>
      <div class="stats act-kpi">${stat(list.length, "Assignments")}${stat(tot.of ? Math.round(tot.sent / tot.of * 100) + "<small>%</small>" : "–", "Sent in")}${stat(avg != null ? avg + "<small>%</small>" : "–", "Average mark")}${stat(tot.waiting, "Waiting for approval")}${r.admin ? `<button class="stat stat--btn" type="button" data-acost><b>Rs ${Math.round(tot.cost)}</b><span>AI cost, all time · see costs</span></button>` : ""}</div>
      ${cs.length ? `<h4 class="ln-h">By campus</h4><div class="a-camps">${cs.map(c => `<button class="a-camp${c.id === host.dataset.campus ? " on" : ""}" type="button" data-acamp="${c.id}"><b>${esc(c.campus)}</b><span class="a-big a--${pctTone(c.avg)}">${c.avg != null ? c.avg + "%" : "–"}<small>average</small></span>${aBar(c.sent, c.due, "ink")}<small>${c.sent} of ${c.due} sent · ${c.marked} marked · ${c.students} ${c.students === 1 ? "student" : "students"}</small></button>`).join("")}</div>` : ""}
      <h4 class="ln-h">Assignments</h4>
      ${list.length ? `<div class="a-list">${list.map(a => `<button class="a-row" type="button" data-aopen="${a.id}">
        <span class="a-row__m"><b>${esc(a.title)}${a.published ? "" : ' <span class="pill pill--off">hidden</span>'}</b><small>${esc(a.topic || "")} · out of ${a.max} · ${a.due ? "due " + dueTxt(a.due) : "no due date"}${a.release === "sir" ? " · waits for approval" : ""}${r.admin && a.cost_rs != null ? " · Rs " + a.cost_rs : ""}</small></span>
        <span class="a-row__s">${aBar(a.sent, a.students, "ink")}<small><b>${a.sent}</b> of ${a.students} sent${a.late ? ` · ${a.late} late` : ""}${a.missed ? ` · <b class="a--bad">${a.missed} missed</b>` : ""}${a.checking ? ` · ${a.checking} being checked` : ""}${a.waiting ? ` · <b class="a-w">${a.waiting} to approve</b>` : ""}</small></span>
        <span class="a-big a--${pctTone(a.avg)}">${a.avg != null ? a.avg + "%" : "–"}<small>${a.marked} marked</small></span></button>`).join("")}</div>`
        : `<div class="empty">No assignments yet.${r.admin ? " Add one under Lectures → Add a lecture → Assignment." : ""}</div>`}`;
  }
  async function asgOne(host, id) {
    host.innerHTML = skel(4);
    const { data: r } = await sb.rpc("assignments_report", { p_lecture: id, p_campus: host.dataset.campus || null });
    if (!r || !r.ok) return host.innerHTML = `<div class="msg msg--bad">Couldn't load this assignment</div>`;
    const rows = r.rows || [], by = {};
    rows.forEach(x => { const k = x.campus || "No campus"; (by[k] = by[k] || []).push(x); });
    const sent = rows.filter(x => x.state !== "todo").length, marked = rows.filter(x => x.final), avg = marked.length ? Math.round(marked.reduce((a, x) => a + (x.pct || 0), 0) / marked.length) : null;
    const stRow = x => { const st = ASG_ST[x.state] || [x.state, ""]; return `<tr data-astu="${x.student_id}"><td><b>${esc(x.name)}</b><div class="hint mono">${esc(x.login_id || "")}</div></td><td><span class="a-st a-st--${st[1]}">${st[0]}</span>${x.late ? ' <span class="a-st a-st--bad">Late</span>' : ""}</td>
      <td class="num">${x.marks != null ? `<b>${+x.marks}</b>/${r.max}${x.final ? "" : ' <span class="hint">AI, not approved yet</span>'}` : ["todo", "missed"].includes(x.state) ? `<button class="mini" type="button" data-aext1="${x.student_id}" data-aname="${esc(x.name)}">More time</button>${x.ext ? `<div class="hint">until ${dueTxt(x.ext)}</div>` : ""}` : "–"}</td><td>${x.pct != null ? `<span class="a-pct a--${pctTone(x.pct)}">${x.pct}%</span>` : ""}</td><td class="hint">${x.sent_at ? ago(x.sent_at) : ""}</td></tr>`; };
    host.dataset.lec = id; host.dataset.due = r.due || "";
    host.innerHTML = `<div class="card__h"><h3>${esc(r.title)}</h3><span class="sp"><button class="mini" type="button" data-aback>All assignments</button>${r.admin ? ' <button class="mini" type="button" data-aext>Give everyone more time</button>' : ""}${rows.some(x => x.state === "waiting") ? ' <button class="mini mini--on" type="button" data-aapprove>Approve marks</button>' : ""}</span></div>
      <p class="card__s">Out of ${r.max} · ${r.due ? "due " + dueTxt(r.due) : "no due date"} · ${r.release === "sir" ? "marks wait for approval" : "marks go straight to students"}. <b>${sent}</b> of ${rows.length} sent · ${marked.length} marked${avg != null ? ` · average <b>${avg}%</b>` : ""}. Tap a student for their full report.</p>
      ${Object.entries(by).map(([c, xs]) => { const m = xs.filter(x => x.final), a = m.length ? Math.round(m.reduce((s, x) => s + (x.pct || 0), 0) / m.length) : null, sn = xs.filter(x => x.state !== "todo").length;
        return `<div class="a-sec"><div class="a-sec__h"><b>${esc(c)}</b><span>${sn} of ${xs.length} sent${a != null ? ` · average <b class="a--${pctTone(a)}">${a}%</b>` : ""}</span>${aBar(sn, xs.length, "ink")}</div>
        <div class="scrollx"><table class="tbl a-tbl"><thead><tr><th>Student</th><th>Status</th><th>Marks</th><th>%</th><th>Sent</th></tr></thead><tbody>${xs.map(stRow).join("")}</tbody></table></div></div>`; }).join("") || `<div class="empty">No students on this assignment's courses${host.dataset.campus ? " at this campus" : ""}.</div>`}`;
  }
  /* more time: for everyone (Sir), or for one student (Sir, or that student's campus TA) */
  function asgExtend(host, student, name) {
    const base = Math.max(Date.now(), host.dataset.due ? +new Date(host.dataset.due) : 0), add = d => new Date(base + d * 864e5);
    const b = modal(student ? `More time for ${name}` : "Give everyone more time", `<p class="hint">${student ? `Only ${esc(name)} gets the extra time. They're told straight away.` : "The new due date is for every student. Anyone who hasn't sent it yet is told."}${host.dataset.due ? ` Now due ${dueTxt(host.dataset.due)}.` : ""}</p>
      <div class="seg" id="xQuick">${[[1, "+1 day"], [2, "+2 days"], [3, "+3 days"], [7, "+1 week"]].map(([d, t]) => `<button class="mini" type="button" data-d="${d}">${t}</button>`).join("")}</div>
      <div class="fld"><label for="xDue">New due date</label><input id="xDue" type="datetime-local" value="${toLocalInput(add(2).toISOString())}"></div>
      ${student ? "" : '<label class="chk"><input type="checkbox" id="xTell" checked> Tell the students who haven\'t sent it</label>'}
      <button class="btn" type="button" id="xGo">Save the new date</button><div class="msg msg--bad" id="xErr" hidden></div>`);
    b.querySelector("#xQuick").addEventListener("click", e => { const q = e.target.closest("[data-d]"); if (!q) return; b.querySelector("#xDue").value = toLocalInput(add(+q.dataset.d).toISOString()); $$("#xQuick .mini", b).forEach(x => x.classList.toggle("mini--on", x === q)); });
    b.querySelector("#xGo").addEventListener("click", async () => {
      const v = b.querySelector("#xDue").value; if (!v) return showErr(b.querySelector("#xErr"), "Pick the new date.");
      const due = new Date(v); if (due < new Date()) return showErr(b.querySelector("#xErr"), "Pick a date in the future.");
      const { data, error } = student ? await sb.rpc("assignment_extend_student", { p_lecture: host.dataset.lec, p_student: student, p_due: due.toISOString() })
        : await sb.rpc("assignment_extend", { p_lecture: host.dataset.lec, p_due: due.toISOString(), p_notify: b.querySelector("#xTell").checked });
      if (error || !data || !data.ok) return showErr(b.querySelector("#xErr"), data && data.reason === "sent" ? "They've already sent it." : data && data.reason === "not_allowed" ? "You can't change this one." : "Couldn't save it" + (error ? ": " + error.message : ""));
      closeModal(); toast(student ? `${name} has until ${dueTxt(due)}` : `New due date: ${dueTxt(due)}${data.told ? `. ${data.told} ${data.told === 1 ? "student was" : "students were"} told` : ""}`);
      asgOne(host, host.dataset.lec); if (!student && typeof LOAD.lectures === "function" && LOADED.lectures) LOAD.lectures();
    });
  }
  /* one student's report, or two side by side */
  async function asgStudents(ids) {
    const res = await Promise.all(ids.map(id => sb.rpc("assignment_student", { p_student: id }).then(x => x.data)));
    if (res.some(x => !x || !x.ok)) return toast("Couldn't load that student", 1);
    const [A, B] = res;
    const avg = st => { const m = st.list.filter(x => x.pct != null); return m.length ? Math.round(m.reduce((a, x) => a + x.pct, 0) / m.length) : null; };
    const done = st => st.list.filter(x => x.state !== "todo").length;
    const cell = x => !x ? "–" : x.pct != null ? `<span class="a-pct a--${pctTone(x.pct)}">${+x.marks}/${x.max} · ${x.pct}%</span>${x.late ? ' <span class="a-st a-st--bad">Late</span>' : ""}` : `<span class="a-st a-st--${(ASG_ST[x.state] || ["", ""])[1]}">${(ASG_ST[x.state] || [x.state])[0]}</span>`;
    const head = st => `<div class="a-who"><b>${esc(st.name)}</b><small>${esc(st.login_id || "")} · ${esc(st.campus || "")}</small><span class="a-big a--${pctTone(avg(st))}">${avg(st) != null ? avg(st) + "%" : "–"}<small>average · ${done(st)} of ${st.list.length} sent</small></span></div>`;
    const byId = st => Object.fromEntries(st.list.map(x => [x.id, x]));
    const bA = byId(A), bB = B ? byId(B) : {}, all = [...new Map([...A.list, ...(B ? B.list : [])].map(x => [x.id, x])).values()];
    modal(B ? "Two students side by side" : "Assignment report", `<div class="a-cmp${B ? " a-cmp--2" : ""}">${head(A)}${B ? head(B) : ""}</div>
      <div class="scrollx"><table class="tbl a-tbl"><thead><tr><th>Assignment</th><th>${esc(A.name.split(" ")[0])}</th>${B ? `<th>${esc(B.name.split(" ")[0])}</th>` : ""}<th>Class average</th></tr></thead><tbody>
      ${all.length ? all.map(x => `<tr><td><b>${esc(x.title)}</b><div class="hint">${x.due ? "due " + dueTxt(x.due) : ""}</div></td><td>${cell(bA[x.id])}</td>${B ? `<td>${cell(bB[x.id])}</td>` : ""}<td>${x.class_pct != null ? x.class_pct + "%" : "–"}</td></tr>`).join("") : `<tr><td colspan="4">No assignments for this course yet.</td></tr>`}</tbody></table></div>`);
  }
  async function asgCompare() {
    const { data: ps } = await sb.from("profiles").select("id, full_name, login_id").eq("role", "student").eq("status", "active").order("full_name").limit(3000);
    const opts = (ps || []).map(p => `<option value="${esc(p.login_id)} · ${esc(p.full_name)}">`).join("");
    const b = modal("Compare two students", `<p class="hint">Type a name or student ID for each, and pick from the list.</p><datalist id="aStuL">${opts}</datalist>
      <div class="grid2"><div class="fld"><label for="aS1">First student</label><input id="aS1" list="aStuL" autocomplete="off"></div><div class="fld"><label for="aS2">Second student</label><input id="aS2" list="aStuL" autocomplete="off"></div></div>
      <button class="btn" type="button" id="aGo">Compare</button><div class="msg msg--bad" id="aErr" hidden></div>`);
    const pick = v => { v = v.trim().toUpperCase(); return (ps || []).find(p => { const id = (p.login_id || "").toUpperCase(); return v === id || v.startsWith(id + " ") || p.full_name.toUpperCase() === v; }); };
    b.querySelector("#aGo").addEventListener("click", () => { const a = pick(b.querySelector("#aS1").value), c = pick(b.querySelector("#aS2").value);
      if (!a || !c) return showErr(b.querySelector("#aErr"), "Pick both students from the list."); if (a.id === c.id) return showErr(b.querySelector("#aErr"), "Pick two different students.");
      asgStudents([a.id, c.id]); });
  }
  document.addEventListener("click", e => {
    const host = e.target.closest("[data-asg]"); if (!host) return;
    const o = e.target.closest("[data-aopen]"); if (o) return asgOne(host, o.dataset.aopen);
    if (e.target.closest("[data-aback]")) return asgLoad(host);
    const c = e.target.closest("[data-acamp]"); if (c) return asgLoad(host, host.dataset.campus === c.dataset.acamp ? "" : c.dataset.acamp);
    if (e.target.closest("[data-acompare]")) return asgCompare();
    if (e.target.closest("[data-aext]")) return asgExtend(host, null, "everyone");
    const x1 = e.target.closest("[data-aext1]"); if (x1) return asgExtend(host, x1.dataset.aext1, x1.dataset.aname);
    if (e.target.closest("[data-acost]")) { go("insights"); setTimeout(() => { anTab("cost"); const t = $("#aiAsg"); if (t) t.scrollIntoView({ behavior: "smooth", block: "center" }); }, 60); return; }
    if (e.target.closest("[data-aapprove]")) { go("papers"); setTimeout(() => { const t = $('[data-tabs="papers"] [data-tab="approve"]'); if (t) t.click(); }, 30); return; }
    const s = e.target.closest("[data-astu]"); if (s) return asgStudents([s.dataset.astu]);
  });
  document.addEventListener("change", e => { const sel = e.target.closest("[data-acampus]"); if (sel) asgLoad(sel.closest("[data-asg]"), sel.value); });

  /* ---------- what waits with each assistant: counts, oldest wait, and a bar of what they cleared this week ---------- */
  const waitFor = t => { if (!t) return ""; const h = (Date.now() - new Date(t)) / 3600000; return h < 1 ? Math.max(1, Math.round(h * 60)) + " min" : h < 48 ? Math.round(h) + " h" : Math.round(h / 24) + " days"; };
  function pendHTML(d, mini) {
    if (!d || !d.ok) return `<div class="msg msg--bad">Couldn't load what's waiting</div>`;
    const team = d.team || [], tot = team.reduce((n, t) => n + t.pending, 0), late = team.reduce((n, t) => n + t.over_day, 0);
    const bits = t => [[t.regs, "registration", "registrations", "rg"], [t.slips, "fee slip", "fee slips", "sl"], [t.other, "query", "queries", "qu"], [t.tests, "test to approve", "tests to approve", "ts"], [t.rechecks, "recheck running", "rechecks running", "rc"]]
      .filter(b => b[0]).map(b => `<span class="tp-c tp-c--${b[3]}"><b>${b[0]}</b> ${b[0] === 1 ? b[1] : b[2]}</span>`).join("");
    const row = t => {
      const all = t.done_7d + t.pending, pc = all ? Math.round(t.done_7d / all * 100) : 100;
      const tone = !t.pending ? "ok" : t.over_day ? (pc < 50 ? "bad" : "mid") : pc >= 60 ? "ok" : "mid";
      const seg = k => t.pending ? (t[k] / Math.max(t.pending, 1) * 100).toFixed(1) : 0;
      return `<div class="tp-row tp--${tone}">
        <div class="tp-h"><span class="tp-n"><b>${esc(t.name)}</b>${t.status !== "active" ? ` <span class="tp-off">${esc(t.status)}</span>` : ""}<small>${esc((t.campuses || []).join(", ") || "No campus")}${t.last_seen_at ? " · seen " + ago(t.last_seen_at) : ""}</small></span>
          <span class="tp-big"><b>${t.pending}</b><small>pending</small></span></div>
        <div class="tp-bar" role="progressbar" aria-valuemin="0" aria-valuemax="100" aria-valuenow="${pc}" aria-label="${esc(t.name)} cleared ${pc}% of their work this week"><i style="width:${pc}%"></i></div>
        <div class="tp-f"><span>Cleared <b>${t.done_7d}</b> of ${all} this week · ${pc}%</span>${t.pending ? `<span class="${t.over_day ? "tp-late" : ""}">Oldest waiting ${waitFor(t.oldest)}${t.over_day ? ` · <b>${t.over_day}</b> over a day` : ""}</span>` : `<span class="tp-clear">All clear</span>`}</div>
        ${t.pending ? `<div class="tp-mix" aria-hidden="true">${["regs", "slips", "other", "tests", "rechecks"].map((k, i) => `<i class="tp-m${i}" style="width:${seg(k)}%"></i>`).join("")}</div><div class="tp-cs">${bits(t)}</div>` : ""}</div>`;
    };
    const sir = d.sir || {}, sirN = (sir.regs || 0) + (sir.other || 0) + (sir.tests || 0);
    return `<div class="tp-top"><span><b>${tot}</b> waiting with the team</span>${late ? `<span class="tp-late"><b>${late}</b> over a day old</span>` : `<span class="tp-clear">Nothing over a day old</span>`}${sirN ? `<span>${sirN} with you, no assistant: ${[[sir.regs, "registrations"], [sir.other, "queries"], [sir.tests, "tests"]].filter(x => x[0]).map(x => x[0] + " " + x[1]).join(", ")}${sir.oldest ? " · oldest " + waitFor(sir.oldest) : ""}</span>` : ""}</div>
      <div class="tp-list${mini ? " tp-list--mini" : ""}">${team.length ? team.map(row).join("") : `<div class="empty">No assistants yet.</div>`}</div>`;
  }
  async function loadPend(host, mini) { const el = $(host); if (!el) return; if (!el.innerHTML) el.innerHTML = skel(2); const { data } = await sb.rpc("assistant_pending"); el.innerHTML = pendHTML(data, mini); }
  document.addEventListener("click", e => { if (e.target.closest("[data-tpend-re]")) loadPend("#tPend"); });
  let TROWS = [];
  LOAD.team = async first => {
    loadPend("#tPend");
    if (first) $("#tCampuses").innerHTML = campusChecks([]);
    $("#tHost").innerHTML = skel(3);
    const { data } = await sb.rpc("assistant_overview");
    TROWS = data || [];
    $("#tHost").innerHTML = TROWS.length ? `<div class="scrollx">${teamTable(TROWS)}</div><p class="hint"><b>Reviews papers</b> turns AI-checked papers on or off for that one assistant: each test goes to the TA of the student's campus. <b>Trains the AI</b> lets that TA's corrections teach the checker, like yours. To stop a whole campus, use the switches under Campuses.</p>` : `<div class="empty">No assistants yet.</div>`;
  };
  $("#fTa").addEventListener("submit", async e => {
    e.preventDefault();
    const err = $("#tErr"), btn = $("#fTa .btn"), campus_ids = $$("#tCampuses input:checked").map(i => i.value);
    const v = { full_name: $("#tName").value.trim(), phone: $("#tPhone").value.trim(), email: $("#tEmail").value.trim(), campus_ids, can_review_papers: $("#tPapers").checked };
    if (v.full_name.length < 2 || digits(v.phone).length < 10) return showErr(err, "Name and WhatsApp number are needed.");
    if (!campus_ids.length) return showErr(err, "Tick at least one campus.");
    showErr(err, ""); btn.disabled = true; btnText(btn, "Creating…");
    const r = await fn("admin-users", { action: "create_assistant", ...v });
    btn.disabled = false; btnText(btn, "Create assistant login");
    if (!r || !r.ok) return showErr(err, REASON[r && r.reason] || "Couldn't create it.");
    $("#tCred").innerHTML = credCard("assistant", r.assistant.name, r.assistant.login_id, r.assistant.password, r.assistant.phone, r.assistant.email, r.mailed);
    $("#fTa").reset(); $("#tPapers").checked = true; toast("Assistant created"); LOAD.team(); loadStats();
  });
  $("#tHost").addEventListener("click", async e => {
    const tr = e.target.closest("[data-t]"); if (!tr) return;
    const t = TROWS.find(x => x.assistant_id === tr.dataset.t);
    if (e.target.closest("[data-tpapers]")) {
      const v = !t.can_review_papers; const { error } = await sb.from("profiles").update({ can_review_papers: v }).eq("id", t.assistant_id);
      if (error) return toast(error.message, 1); toast(v ? t.full_name + " can review papers again" : t.full_name + " no longer gets papers"); return LOAD.team();
    }
    if (e.target.closest("[data-ttrain]")) {
      const v = !t.can_train_ai;
      if (v && !(await ask({ title: `Let ${t.full_name} train the AI?`, text: "The changes they make to the AI's marks and comments will teach the checker, the same way yours do. A change becomes a rule only after it repeats on several papers. Turn it on only for TAs who mark the way you do.", ok: "Let them train it" }))) return;
      const { data } = await sb.rpc("ta_set_train", { p_ta: t.assistant_id, p_on: v });
      if (!data || !data.ok) return toast("Couldn't change it", 1);
      toast(v ? `${t.full_name}'s corrections now train the AI` : `${t.full_name}'s corrections no longer train the AI`); return LOAD.team();
    }
    if (e.target.closest("[data-tlog]")) { go("log"); $("#gWho").value = t.assistant_id; return LOAD.log(true); }
    if (e.target.closest("[data-treset]")) {
      if (!(await ask({ title: `Give ${t.full_name} a new password?`, text: "The old one stops working straight away.", ok: "New password" }))) return;
      const x = await fn("admin-users", { action: "reset_password", user_id: t.assistant_id });
      if (!x || !x.ok) return toast("Couldn't reset it", 1); return modal("New password", credCard("assistant", x.name, x.login_id, x.password, x.phone, x.email, x.mailed));
    }
    const ts = e.target.closest("[data-tstat]");
    if (ts) {
      if (ts.dataset.tstat !== "active" && !(await ask({ title: `Pause ${t.full_name}?`, text: "They're signed out everywhere and their new queries go to other assistants.", ok: "Pause", danger: true }))) return;
      const x = await fn("admin-users", { action: "set_status", user_id: t.assistant_id, status: ts.dataset.tstat });
      if (!x || !x.ok) return toast("Couldn't change it", 1); toast(ts.dataset.tstat === "active" ? "Reactivated" : "Paused"); return LOAD.team();
    }
    if (e.target.closest("[data-tdel]")) {
      if (!(await ask({ title: `Delete ${t.full_name}'s login for good?`, text: "Their open queries go back to nobody. This can't be undone.", ok: "Delete", danger: true, word: "DELETE" }))) return;
      const x = await fn("admin-users", { action: "delete_user", user_id: t.assistant_id });
      if (!x || !x.ok) return toast("Couldn't delete", 1); toast("Deleted"); return LOAD.team();
    }
    if (e.target.closest("[data-tcamp]")) {
      const { data: ac } = await sb.from("assistant_campuses").select("campus_id").eq("assistant_id", t.assistant_id);
      const have = (ac || []).map(r => r.campus_id);
      const b = modal("Campuses · " + t.full_name, `<p class="hint">Each branch is its own campus: tick only the branches ${esc(t.full_name.split(" ")[0])} handles. They see only those students, queries, attendance and papers.</p><div class="checks" id="tcBox">${campusChecks(have)}</div><button class="btn btn--wide" id="tcGo" style="margin-top:16px">Save campuses</button>`);
      $("#tcGo", b).onclick = async () => {
        const want = $$("#tcBox input:checked", b).map(i => i.value);
        const add = want.filter(x => !have.includes(x)), rem = have.filter(x => !want.includes(x));
        if (rem.length) await sb.from("assistant_campuses").delete().eq("assistant_id", t.assistant_id).in("campus_id", rem);
        if (add.length) await sb.from("assistant_campuses").insert(add.map(campus_id => ({ assistant_id: t.assistant_id, campus_id })));
        closeModal(); toast("Campuses saved"); LOAD.team();
      };
    }
  });

  /* ================================================================= CAMPUSES */
  LOAD.campuses = async () => {
    loadCodes();
    if (!isAdmin()) return;   // a TA's Campuses tab: just the join codes of their campuses
    const { data } = await sb.from("campuses").select("*").order("sort"); CAMPUSES = data || CAMPUSES;
    const kind = { school: "School", evening: "Evening coaching", online: "Online academy", direct: "Online, direct", crash: "Crash course" };
    $("#kBrandL").innerHTML = [...new Set(CAMPUSES.map(c => c.brand || (c.kind === "evening" || c.kind === "online" ? c.name : null)).filter(Boolean))].map(n => `<option value="${esc(n)}">`).join("");
    $("#kHost").innerHTML = `<div class="scrollx"><table class="tbl"><thead><tr><th>Campus</th><th>Type</th><th>Area</th><th>Papers to assistants</th><th>On sign-up</th><th>Active</th><th></th></tr></thead><tbody>` +
      CAMPUSES.map(c => `<tr data-k="${c.id}"><td><b>${esc(c.name)}</b>${c.brand ? `<br><span class="hint">Branch of ${esc(c.brand)}</span>` : ""}</td><td>${kind[c.kind] || c.kind}</td><td>${esc(c.area || "")}</td>
        <td><span class="sw" role="switch" tabindex="0" aria-checked="${c.papers_to_assistants}" data-kp></span></td><td><span class="sw" role="switch" tabindex="0" aria-checked="${c.signup !== false}" data-ks title="Shown in the website's campus picker"></span></td><td><span class="sw" role="switch" tabindex="0" aria-checked="${c.active}" data-ka></span></td><td><button class="mini" type="button" data-kren>Rename</button></td></tr>`).join("") + "</tbody></table></div>";
    loadCover();
  };
  /* who covers each campus: registrations, checking or both; red when nobody (0079) */
  const JOB = { both: "Both", registrations: "Registrations", checking: "Checking" };
  let TAS = null;
  async function loadCover() {
    const { data } = await sb.rpc("campus_cover"); const rows = Array.isArray(data) ? data : [];
    if (!TAS) { const { data: t } = await sb.from("profiles").select("id, full_name, login_id").eq("role", "assistant").eq("status", "active").order("full_name"); TAS = t || []; }
    $("#kCover").innerHTML = rows.filter(c => c.kind !== "crash").map(c => {
      const st = c.reg && c.chk ? "ok" : c.reg || c.chk ? "half" : "no";
      return `<div class="cv cv--${st}" data-cv="${c.id}"><b>${esc(c.name)}</b>
        <span class="cv__s">${st === "ok" ? "Covered" : st === "half" ? (c.reg ? "Checking: nobody" : "Registrations: nobody") : "No TA"}${c.waiting ? ` · ${c.waiting} waiting` : ""} · ${c.students} students${c.signup === false ? " · hidden from sign-up" : ""}</span>
        <span class="cv__tas">${c.tas.map(t => `<button class="cv__ta" type="button" data-cvta="${t.id}" data-jobs="${t.jobs}">${esc(t.name.split(" ")[0])} · ${JOB[t.jobs]}</button>`).join("")}${isAdmin() ? `<button class="cv__add" type="button" data-cvadd>+ TA</button>` : ""}</span></div>`;
    }).join("") || `<div class="empty">No campuses.</div>`;
  }
  $("#kCover").addEventListener("click", async e => {
    const card = e.target.closest("[data-cv]"); if (!card || !isAdmin()) return;
    const cid = card.dataset.cv, name = $("b", card).textContent, ta = e.target.closest("[data-cvta]"), add = e.target.closest("[data-cvadd]");
    if (!ta && !add) return;
    const b = modal(ta ? `${ta.textContent.split(" · ")[0]} at ${name}` : `Add a TA to ${name}`, `
      ${add ? `<div class="fld"><label for="cvTa">TA</label><select id="cvTa">${TAS.map(t => `<option value="${t.id}">${esc(t.full_name)} · ${esc(t.login_id)}</option>`).join("")}</select></div>` : ""}
      <div class="fld"><label>Job here</label><span class="seg" id="cvJob">${Object.entries(JOB).map(([k, v]) => `<button class="mini${(ta ? ta.dataset.jobs : "both") === k ? " on" : ""}" type="button" data-j="${k}">${v}</button>`).join("")}</span></div>
      <div class="row__a" style="margin-top:14px"><button class="btn" type="button" id="cvSave">Save</button>${ta ? `<button class="mini mini--bad" type="button" id="cvDel">Take this campus away</button>` : ""}</div>`);
    b.querySelector("#cvJob").addEventListener("click", ev => { const j = ev.target.closest("[data-j]"); if (!j) return; $$("#cvJob [data-j]").forEach(x => x.classList.toggle("on", x === j)); });
    const save = async jobs => {
      const { data } = await sb.rpc("ta_campus_set", { p_ta: ta ? ta.dataset.cvta : b.querySelector("#cvTa").value, p_campus: cid, p_jobs: jobs });
      if (!data || !data.ok) return toast("Couldn't save", 1); closeModal(); toast("Saved"); loadCover();
    };
    b.querySelector("#cvSave").addEventListener("click", () => save(($("#cvJob .on") || {}).dataset?.j || "both"));
    b.querySelector("#cvDel")?.addEventListener("click", () => save(null));
  });
  $("#kHost").addEventListener("click", async e => {
    const tr = e.target.closest("[data-k]"); if (!tr) return;
    const c0 = CAMPUSES.find(x => x.id === tr.dataset.k);
    if (e.target.closest("[data-kren]")) {
      const b = modal(`Rename ${c0.name}`, `<p class="hint">The old name keeps working in links already shared with classes.</p><div class="fld"><label for="kRen">New name</label><input id="kRen" maxlength="80" value="${esc(c0.name)}"></div><button class="btn" type="button" id="kRenGo" style="margin-top:12px">Save</button>`);
      b.querySelector("#kRenGo").addEventListener("click", async () => {
        const { data } = await sb.rpc("campus_save", { p: { id: c0.id, name: b.querySelector("#kRen").value.trim() } });
        if (!data || !data.ok) return toast(data && data.reason === "taken" ? "That name is already used" : "Couldn't rename it", 1);
        closeModal(); toast("Renamed"); LOAD.campuses(); fillCampusSelects();
      });
      return;
    }
    const sw = e.target.closest(".sw"); if (!sw) return;
    if (sw.hasAttribute("data-ks")) {
      const { data } = await sb.rpc("campus_save", { p: { id: c0.id, signup: c0.signup === false } });
      if (!data || !data.ok) return toast("Couldn't change it", 1);
      toast(c0.signup === false ? c0.name + " shows on the sign-up form again" : c0.name + " is hidden from the sign-up form"); return LOAD.campuses();
    }
    const c = c0, field = sw.hasAttribute("data-kp") ? "papers_to_assistants" : "active";
    const { error } = await sb.from("campuses").update({ [field]: !c[field] }).eq("id", c.id);
    if (error) return toast(error.message, 1);
    toast(field === "active" ? (c.active ? c.name + " hidden" : c.name + " active") : (c.papers_to_assistants ? c.name + ": papers stopped for its assistants" : c.name + ": papers go to its assistants again"));
    LOAD.campuses();
  });
  $("#fCampus").addEventListener("submit", async e => {
    e.preventDefault(); let name = $("#kName").value.trim(); if (name.length < 2) return toast("Enter the campus name", 1);
    /* a branch is named "Academy (Branch)", the way the website's registration form lists it */
    const brand = $("#kBrand").value.trim() || null; if (brand && !name.toLowerCase().startsWith(brand.toLowerCase())) name = `${brand} (${name})`;
    const sib = brand && CAMPUSES.filter(c => c.brand === brand || c.name === brand).map(c => c.sort);
    const { error } = await sb.from("campuses").insert({ name, brand, kind: $("#kKind").value, area: $("#kArea").value.trim() || null, sort: sib && sib.length ? Math.max(...sib) : 100 + CAMPUSES.length });
    if (error) return toast(/duplicate/.test(error.message) ? "That campus already exists" : error.message, 1);
    $("#fCampus").reset(); toast("Campus added"); LOAD.campuses(); fillCampusSelects();
  });
  document.addEventListener("keydown", e => { if ((e.key === "Enter" || e.key === " ") && e.target.classList && e.target.classList.contains("sw")) { e.preventDefault(); e.target.click(); } });

  /* ================================================================= ACTIVITY LOG */
  const ACTION = { signin: "signed in", "student.created": "created a student login", "assistant.created": "created an assistant login", "password.reset": "reset a password", "user.deleted": "deleted a login",
    "status.paused": "paused a login", "status.active": "reactivated a login", "status.banned": "banned a login", "query.received": "New query from the website", "site.rebuild": "updated the website",
    "paper.approved": "approved a paper", "paper.returned": "returned a paper", "device.added": "signed in on a new device",
    "devices.reset": "reset a student's devices", "announcement.sent": "sent an announcement", "query.reassigned": "passed a query on",
    "fee_ai.set": "changed the fee-slip AI", "ta.campus": "changed a TA's campus", "campus.added": "added a campus", "campus.changed": "changed a campus",
    "access.extended": "extended portal access", "query.ai_send_back": "sent a slip back", "query.ai_wrong": "marked an AI decision wrong",
    "query.ai_retry_mail": "resent a login email", "selfie.asked": "asked for a new selfie", "fee.auto_approved": "AI approved a fee slip" };
  function logLine(l) {
    const who = l.actor ? `<b>${esc(l.actor.full_name)}</b>` : "";
    let what = ACTION[l.action];
    if (!what) {
      const ent = { attendance: "attendance", students: "a student", queries: "a query", crash_courses: "a crash course", lectures: "a lecture", campuses: "a campus", assistant_campuses: "assistant campuses", profiles: "a profile" }[l.entity] || l.entity;
      what = (l.action === "insert" ? "added " : l.action === "update" ? "changed " : l.action === "delete" ? "removed " : l.action + " ") + ent;
      if (l.entity === "attendance" && l.detail) { const d = l.detail.after || l.detail; if (d.status) what = "marked " + d.status + " for " + (d.class_date || ""); }
    }
    const extra = l.detail && (l.detail.name || l.detail.campus || l.detail.login_id) ? ` · ${esc(l.detail.name || l.detail.campus || l.detail.login_id)}` : "";
    return `<li><time>${when(l.at)}</time><span>${who} ${esc(what)}${extra}</span></li>`;
  }
  const logList = rows => rows.length ? `<ul>${rows.map(logLine).join("")}</ul>` : `<div class="empty">Nothing yet.</div>`;
  let LOGPAGE = 0;
  LOAD.log = async reset => {
    if ($("#gWho").options.length < 2) {
      const { data: staff } = await sb.from("profiles").select("id, full_name, login_id, role").in("role", ["admin", "manager", "assistant"]).order("role").order("full_name");
      $("#gWho").innerHTML = `<option value="">Everyone</option>` + (staff || []).map(s => `<option value="${s.id}">${esc(s.full_name)} · ${esc(s.login_id)}</option>`).join("");
    }
    if (reset !== false) { LOGPAGE = 0; $("#gHost").innerHTML = skel(6); }
    let q = sb.from("activity_log").select("at, action, entity, detail, actor:profiles!activity_log_actor_id_fkey(full_name, login_id)").order("at", { ascending: false }).range(LOGPAGE * 50, LOGPAGE * 50 + 49);
    if ($("#gWho").value) q = q.eq("actor_id", $("#gWho").value);
    const w = $("#gWhat").value;
    if (w === "signin") q = q.eq("action", "signin"); else if (w === "student") q = q.or("entity.eq.students,action.eq.student.created"); else if (w === "paper") q = q.like("action", "paper.%");
    else if (w === "crash") q = q.eq("entity", "crash_courses"); else if (w) q = q.eq("entity", w);
    const { data } = await q;
    const html = (data || []).map(logLine).join("");
    if (!LOGPAGE) $("#gHost").innerHTML = html ? `<ul>${html}</ul>` : `<div class="empty">Nothing yet.</div>`; else $("#gHost ul").insertAdjacentHTML("beforeend", html);
    $("#gMore").hidden = (data || []).length < 50;
  };
  ["#gWho", "#gWhat"].forEach(s => $(s).addEventListener("change", () => LOAD.log(true)));
  $("#gMore").addEventListener("click", () => { LOGPAGE++; LOAD.log(false); });

  /* ================================================================= NOTIFICATIONS */
  let NROWS = [];
  async function initNotifications() {
    const { data } = await sb.from("notifications").select("*").eq("recipient_id", ME.id).order("created_at", { ascending: false }).limit(40);
    NROWS = data || []; renderNtf();
    sb.channel("ntf-" + ME.id).on("postgres_changes", { event: "INSERT", schema: "public", table: "notifications", filter: "recipient_id=eq." + ME.id }, p => {
      NROWS.unshift(p.new); renderNtf(); toast(p.new.title);
      loadStats(); if (p.new.kind === "query" && LOADED.queries) LOAD.queries(); if (p.new.kind === "paper" && LOADED.papers) LOAD.papers();
    }).subscribe();
    if ("Notification" in window && Notification.permission === "default" && !sessionStorage.getItem("mfm-push-later")) $("#pushBar").hidden = false;
    if ("Notification" in window && Notification.permission === "granted") pushSubscribe();   /* keep this phone's address current */
  }
  /* lock-screen alerts: the server sends them (queries, papers, absences) even when the panel is closed */
  async function pushSubscribe() {
    if (!("serviceWorker" in navigator) || !("PushManager" in window)) return false;
    try {
      const { data: k } = await sb.rpc("push_public_key"); if (!k) return false;
      const key = Uint8Array.from(atob((k + "===".slice((k.length + 3) % 4)).replace(/-/g, "+").replace(/_/g, "/")), c => c.charCodeAt(0));
      const reg = await navigator.serviceWorker.ready;
      const sub = (await reg.pushManager.getSubscription()) || await reg.pushManager.subscribe({ userVisibleOnly: true, applicationServerKey: key });
      const j = sub.toJSON();
      const { data: x } = await sb.rpc("save_push", { p_endpoint: j.endpoint, p_p256dh: j.keys.p256dh, p_auth: j.keys.auth });
      return !!(x && x.ok);
    } catch (er) { console.warn(er); return false; }
  }
  function renderNtf() {
    const un = NROWS.filter(n => !n.read_at).length;
    $("#bellCount").textContent = un > 99 ? "99+" : un; $("#bellCount").hidden = !un;
    $("#ntfClear").hidden = !NROWS.length;
    $("#ntfList").innerHTML = NROWS.length ? NROWS.map(n => `<div class="ntf__i${n.read_at ? "" : " unread"}" data-n="${n.id}" data-link="${esc(n.link || "")}"><i></i><div><b>${esc(n.title)}</b>${n.body ? `<span>${esc(n.body)}</span>` : ""}<time>${ago(n.created_at)}</time></div><button class="ntf__x" type="button" data-ndel aria-label="Delete this notification"><svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2.4" stroke-linecap="round"><path d="M6 6l12 12M18 6L6 18"/></svg></button></div>`).join("") : `<div class="ntf__e">Nothing yet.</div>`;
    if ("setAppBadge" in navigator) { un ? navigator.setAppBadge(un).catch(() => {}) : navigator.clearAppBadge().catch(() => {}); }
  }
  $("#btnBell").addEventListener("click", e => { e.stopPropagation(); const o = $("#ntf").classList.toggle("on"); $("#btnBell").setAttribute("aria-expanded", o); });
  document.addEventListener("click", e => { if (!e.target.closest("#ntf") && !e.target.closest("#btnBell")) $("#ntf").classList.remove("on"); });
  $("#ntfList").addEventListener("click", async e => {
    const it = e.target.closest("[data-n]"); if (!it) return;
    const n = NROWS.find(x => String(x.id) === it.dataset.n);
    if (e.target.closest("[data-ndel]")) {
      e.stopPropagation(); it.classList.add("ntf__i--gone");
      const { error } = await sb.from("notifications").delete().eq("id", n.id);
      if (error) { it.classList.remove("ntf__i--gone"); return toast("Couldn't delete it", 1); }
      setTimeout(() => { NROWS = NROWS.filter(x => x !== n); renderNtf(); }, 200); return;
    }
    if (!n.read_at) { n.read_at = new Date().toISOString(); renderNtf(); await sb.from("notifications").update({ read_at: n.read_at }).eq("id", n.id); }
    const h = (n.link || "").split("#")[1]; if (h) go(h); $("#ntf").classList.remove("on");
  });
  $("#ntfClear").addEventListener("click", async () => {
    $("#ntf").classList.remove("on");
    if (!(await ask({ title: "Clear all notifications?", text: `All ${NROWS.length} are removed from this list, on every device.`, ok: "Clear all", danger: true }))) return;
    const { error } = await sb.from("notifications").delete().eq("recipient_id", ME.id);
    if (error) return toast("Couldn't clear them", 1);
    NROWS = []; renderNtf(); toast("Notifications cleared");
  });
  $("#ntfAll").addEventListener("click", async () => {
    const now = new Date().toISOString(); NROWS.forEach(n => { n.read_at = n.read_at || now; }); renderNtf();
    await sb.from("notifications").update({ read_at: now }).eq("recipient_id", ME.id).is("read_at", null);
  });
  $("#btnPush").addEventListener("click", async () => {
    $("#pushBar").hidden = true;
    const p = await Notification.requestPermission();
    if (p !== "granted") return toast("Notifications are blocked for this site in your browser settings.", 1);
    toast((await pushSubscribe()) ? "Alerts on for this device" : "Alerts on while the panel is open");
  });
  $("#btnPushX").addEventListener("click", () => { $("#pushBar").hidden = true; sessionStorage.setItem("mfm-push-later", "1"); });

  /* ================================================================= ANALYTICS (Sir only) */
  let AN = null, AN_DAYS = 30;
  /* a score out of 100 with the reasons behind it, so Sir sees why, not just a number */
  function scoreTA(a) {
    const n = a.assigned, why = [], warn = [];
    if (n < 3) return { score: null, label: "Too few to score", note: [`${n} ${n === 1 ? "query" : "queries"} in this period. A score needs at least 3.`], why: [], warn: a.untouched_24h ? [`${a.untouched_24h} waiting over a day`] : [] };
    const h = a.median_reply_h, speed = h == null ? 0 : h <= 1 ? 100 : h <= 3 ? 85 : h <= 8 ? 70 : h <= 24 ? 50 : h <= 48 ? 25 : 5;
    const replied = a.contacted / n * 100, conv = a.enrolled / n * 100, rel = Math.max(0, 100 - a.untouched_24h * 25);
    const score = Math.round(speed * .35 + replied * .30 + Math.min(100, conv * 2.5) * .25 + rel * .10);
    const label = score >= 85 ? "Excellent" : score >= 70 ? "Very good" : score >= 55 ? "Good" : score >= 40 ? "Okay" : "Needs attention";
    if (h != null) (h <= 3 ? why : h > 24 ? warn : why).push(h <= 3 ? `Replies fast: usually within ${fmtH(h)}` : h > 24 ? `Slow replies: usually ${fmtH(h)}` : `Usually replies within ${fmtH(h)}`);
    (replied >= 90 ? why : replied < 70 ? warn : why).push(`Answered ${a.contacted} of ${n} (${Math.round(replied)}%)`);
    (conv >= 25 ? why : conv < 10 ? warn : why).push(`${a.enrolled} became students (${Math.round(conv)}%)`);
    if (a.untouched_24h) warn.push(`${a.untouched_24h} ${a.untouched_24h === 1 ? "query has" : "queries have"} waited over a day`);
    if (a.closed > a.enrolled && a.closed >= 3) warn.push(`Closed ${a.closed} without enrolling`);
    return { score, label, why, warn };
  }
  const fmtH = h => h == null ? "–" : h < 1 ? Math.max(1, Math.round(h * 60)) + " min" : h < 48 ? (+h).toFixed(h < 10 ? 1 : 0).replace(/\.0$/, "") + " h" : Math.round(h / 24) + " days";
  const pct = (a, b) => b ? Math.round(a / b * 100) + "%" : "–";
  LOAD.engage = () => loadAct();
  LOAD.insights = async () => {
    if (!isAdmin()) return;
    if (localStorage.getItem("mfm-an-tab") === "activity") loadAct();
    $("#anTeam").innerHTML = skel(3);
    const { data, error } = await sb.rpc("analytics", { p_days: AN_DAYS });
    if (error || !data || !data.ok) { $("#anTeam").innerHTML = `<div class="empty">Couldn't load analytics. Try again.</div>`; return; }
    AN = data; drawAnalytics(); loadAi();
    const { data: st } = await sb.rpc("slip_storage");
    if (st && st.ok) { const mb = st.bytes / 1048576, el = $("#anStore");
      el.textContent = `Fee slips stored: ${st.files} (${mb < 10 ? mb.toFixed(1) : Math.round(mb)} MB of the 1 GB free storage${st.files ? `, about ${Math.max(0, Math.floor((1024 - mb) / Math.max(.05, mb / st.files))).toLocaleString()} more fit` : ""}).`; el.hidden = false; }
  };
  $("#anRange").addEventListener("click", e => {
    const b = e.target.closest("[data-d]"); if (!b) return;
    AN_DAYS = +b.dataset.d; $$("#anRange .mini").forEach(x => x.classList.toggle("mini--on", x === b)); LOAD.insights();
  });
  function drawAnalytics() {
    const t = AN.totals;
    $("#anKpi").innerHTML = [
      [t.received, "Queries received"], [t.contacted, "Answered · " + pct(t.contacted, t.received)], [t.enrolled, "Became students · " + pct(t.enrolled, t.received)],
      [fmtH(t.median_reply_h), "Typical first reply"], [t.untouched_24h, "Waiting over a day", t.untouched_24h > 0], [t.unassigned, "No assistant yet", t.unassigned > 0]]
      .map(([v, l, w]) => `<div class="stat${w ? " stat--warn" : ""}"><b>${esc(String(v))}</b><span>${esc(l)}</span></div>`).join("");
    const days = AN.daily || [];
    $("#anDayNote").textContent = `${days.reduce((a, d) => a + d.contacted, 0)} answered · ${days.reduce((a, d) => a + d.enrolled, 0)} enrolled`;
    barChart($("#anDaily"), days.map(d => ({ v: d.received, label: new Date(d.d + "T00:00").toLocaleDateString("en-GB", { day: "numeric", month: "short" }),
      tip: `<b>${new Date(d.d + "T00:00").toLocaleDateString("en-GB", { weekday: "short", day: "numeric", month: "short" })}</b><span>${d.received} received</span><span>${d.contacted} answered</span><span>${d.enrolled} enrolled</span>` })),
      { every: 1, name: "Queries received" });
    const hrs = AN.hours || [], peak = hrs.indexOf(Math.max(...hrs)), hl = h => (h % 12 || 12) + (h < 12 ? " am" : " pm");
    barChart($("#anHours"), hrs.map((v, h) => ({ v, label: hl(h), tip: `<b>${hl(h)} to ${hl((h + 1) % 24)}</b><span>${v} ${v === 1 ? "query" : "queries"}</span>` })), { every: 3, name: "Queries by hour", small: true });
    $("#anPeak").textContent = hrs.some(v => v) ? `Busiest hour: ${hl(peak)} to ${hl((peak + 1) % 24)}. Keep an assistant free then.` : "";
    const camp = AN.by_campus || [], cmax = Math.max(1, ...camp.map(c => c.received));
    $("#anCamp").innerHTML = camp.length ? camp.slice(0, 12).map(c => `<div class="hbar"><span class="hbar__n">${esc(c.campus)}</span><span class="hbar__t"><i style="width:${c.received / cmax * 100}%"></i></span><span class="hbar__v"><b>${c.received}</b> · ${c.enrolled} enrolled</span></div>`).join("") : `<div class="empty">No queries in this period.</div>`;
    const team = (AN.assistants || []).map(a => ({ ...a, s: scoreTA(a) })).sort((x, y) => (y.s.score ?? -1) - (x.s.score ?? -1) || y.assigned - x.assigned);
    $("#anTeam").innerHTML = team.length ? team.map((a, i) => `
      <article class="tcard${a.s.score != null && a.s.score < 40 ? " tcard--warn" : ""}">
        <div class="tcard__h">
          <span class="tcard__rank">${a.s.score == null ? "–" : "#" + (i + 1)}</span>
          <div class="tcard__who"><b>${esc(a.name)}</b><span class="mono">${esc(a.login_id)}${a.status !== "active" ? " · " + esc(a.status) : ""}</span><span>${esc((a.campuses || []).join(", ") || "No campus")}</span><span>Active ${a.active_days} ${a.active_days === 1 ? "day" : "days"} · last seen ${ago(a.last_seen_at)}</span></div>
          <div class="tcard__sc"><div class="tcard__score" style="--p:${a.s.score ?? 0}" aria-label="Score ${a.s.score ?? "none"} of 100"><b>${a.s.score ?? "–"}</b></div><span class="tcard__lbl${a.s.score != null && a.s.score < 40 ? " bad" : ""}">${esc(a.s.label)}</span></div>
        </div>
        <div class="tcard__m">
          <div><b>${a.assigned}</b><span>Queries given</span></div>
          <div><b>${pct(a.contacted, a.assigned)}</b><span>Answered</span></div>
          <div><b>${fmtH(a.median_reply_h)}</b><span>Typical reply</span></div>
          <div><b>${pct(a.within_2h, a.assigned)}</b><span>Within 2 h</span></div>
          <div><b>${a.enrolled}</b><span>Enrolled · ${pct(a.enrolled, a.assigned)}</span></div>
          <div class="${a.untouched_24h ? "bad" : ""}"><b>${a.untouched_24h}</b><span>Waiting &gt; 1 day</span></div>
          <div><b>${a.attendance_days}</b><span>Classes marked</span></div>
          <div><b>${a.papers_reviewed}</b><span>Papers${a.review_h != null ? " · " + fmtH(a.review_h) : ""}</span></div>
        </div>
        <ul class="tcard__why">${(a.s.note || []).map(w => `<li class="nd">${esc(w)}</li>`).join("")}${a.s.why.map(w => `<li class="ok">${esc(w)}</li>`).join("")}${a.s.warn.map(w => `<li class="bad">${esc(w)}</li>`).join("")}</ul>
      </article>`).join("") : `<div class="empty">No assistants yet. Add them under Assistants.</div>`;
  }
  /* one thin-bar chart (single series, so the title names it); hover or tap a bar for the numbers */
  function barChart(host, pts, o) {
    const W = Math.max(300, Math.round(host.clientWidth) || 760), H = o.small ? 150 : (W < 500 ? 190 : 220), L = 28, B = 26, T = 10, n = pts.length || 1, max = Math.max(1, ...pts.map(p => p.v));
    const step = Math.ceil(max / 4) || 1, top = step * 4, bw = Math.max(2, (W - L) / n - 3), x = i => L + i * ((W - L) / n) + 1.5, y = v => T + (H - T - B) * (1 - v / top);
    const grid = [0, 1, 2, 3, 4].map(k => `<line x1="${L}" x2="${W}" y1="${y(k * step)}" y2="${y(k * step)}" class="g"/><text x="${L - 6}" y="${y(k * step) + 4}" class="ax" text-anchor="end">${k * step}</text>`).join("");
    const bars = pts.map((p, i) => { const h = Math.max(p.v ? 3 : 0, (H - T - B) - (y(p.v) - T)); const r = Math.min(4, bw / 2, h);
      return `<g class="b" data-i="${i}"><rect class="hit" x="${x(i) - 1.5}" y="${T}" width="${bw + 3}" height="${H - T - B}"/>${p.v ? `<path class="bar" d="M${x(i)},${H - B} v${-(h - r)} q0,${-r} ${r},${-r} h${bw - 2 * r} q${r},0 ${r},${r} v${h - r} z"/>` : ""}</g>`; }).join("");
    const every = Math.max(o.every, Math.ceil(n / Math.floor((W - L) / 58)));
    const labels = pts.map((p, i) => i % every === 0 || (i === n - 1 && i % every >= every * .75) ? `<text x="${x(i) + bw / 2}" y="${H - 8}" class="ax" text-anchor="middle">${esc(p.label)}</text>` : "").join("");
    host.innerHTML = `<svg viewBox="0 0 ${W} ${H}" role="img" aria-label="${esc(o.name)}"><title>${esc(o.name)}</title>${grid}${bars}${labels}</svg><div class="tip" hidden></div>
      <table class="sr-only"><caption>${esc(o.name)}</caption>${pts.map(p => `<tr><th>${esc(p.label)}</th><td>${p.v}</td></tr>`).join("")}</table>`;
    const tip = host.querySelector(".tip"), svg = host.querySelector("svg");
    const show = g => { const p = pts[+g.dataset.i], r = g.getBoundingClientRect(), hr = host.getBoundingClientRect();
      host.querySelectorAll(".b.on").forEach(e => e.classList.remove("on")); g.classList.add("on");
      tip.innerHTML = p.tip; tip.hidden = false; const tw = tip.offsetWidth;
      tip.style.left = Math.min(hr.width - tw - 4, Math.max(4, r.left - hr.left + r.width / 2 - tw / 2)) + "px"; tip.style.top = "4px"; };
    svg.addEventListener("pointerover", e => { const g = e.target.closest(".b"); if (g) show(g); });
    svg.addEventListener("pointerleave", () => { tip.hidden = true; host.querySelectorAll(".b.on").forEach(e => e.classList.remove("on")); });
  }
  /* ---------- AI checking: Sir only (the database refuses everyone else too) ---------- */
  let AI = null;
  const rs = v => "Rs " + (v < 10 ? (+v).toFixed(1) : Math.round(v).toLocaleString());
  const TASKN = { passage: "Q1 passages & Hadiths", part_a: "Part (a) knowledge", part_b: "Part (b) understanding", full: "Whole questions", other: "Other" };
  async function loadAi() {
    if (!isAdmin()) return;
    const { data } = await sb.rpc("ai_admin");
    if (!data || !data.ok) return; AI = data; drawAi(); loadLearn(); loadBatch(); loadReq(); loadRep(); loadWeekly(); loadSpot(); loadFeeAi();
    if (isSir()) loadBill();
  }

  /* ---------- Sir's Claude account: the month's dates, this month and last, the limit, the credit loaded and what's left ---------- */
  const usd = v => "$" + (+v || 0).toFixed(2);
  const rsW = v => "Rs " + Math.round(+v || 0).toLocaleString("en-PK");
  const dmy = d => new Date(d + "T00:00:00").toLocaleDateString("en-GB", { day: "numeric", month: "short", year: "numeric" });
  async function loadBill() {
    const { data: b } = await sb.rpc("ai_billing");
    if (!b || !b.ok) return;
    const m = b.month, l = b.last_month, a = b.account, left = +a.left_usd, low = left < 5;
    $("#billRate").textContent = Math.round(b.rate);
    $("#billAsOf").textContent = "As of " + new Date().toLocaleString("en-GB", { day: "numeric", month: "short", hour: "numeric", minute: "2-digit", timeZone: "Asia/Karachi" });
    const loadedPct = +a.loaded_usd ? Math.min(100, Math.max(0, (+a.spent_usd / +a.loaded_usd) * 100)) : 0;
    $("#billTop").innerHTML = `
      <div class="bill__bal${low ? " bill__bal--low" : ""}">
        <span>Left in the account (estimate)</span><b>${usd(left)}</b><small>${rsW(a.left_rs)}${a.days_left != null ? ` · about ${a.days_left} ${a.days_left === 1 ? "day" : "days"} at this month's pace` : ""}</small>
        <div class="bill__meter" role="img" aria-label="${Math.round(loadedPct)}% of the credit used"><i style="width:${loadedPct}%"></i></div>
        <small>${usd(a.spent_usd)} used of ${usd(a.loaded_usd)} loaded${a.first_use ? ` since ${dmy(String(a.first_use).slice(0, 10))}` : ""}${low ? " · top up soon" : ""}</small>
      </div>
      <div class="bill__kpis">
        <div><span>Loaded so far</span><b>${usd(a.loaded_usd)}</b><small>${rsW(a.loaded_rs)}</small></div>
        <div><span>Spent so far</span><b>${usd(a.spent_usd)}</b><small>${rsW(a.spent_rs)}</small></div>
        <div><span>Spent this month</span><b>${rsW(m.spent_rs)}</b><small>${usd(m.spent_usd)}</small></div>
        <div><span>Spent last month</span><b>${rsW(l.spent_rs)}</b><small>${usd(l.spent_usd)}</small></div>
      </div>`;
    const lim = +m.limit_rs;
    $("#billMonth").innerHTML = `<dl class="bill__dl">
      <dt>Billing month</dt><dd>${dmy(m.from)} – ${dmy(m.to)}</dd>
      <dt>Today</dt><dd>Day ${m.day} of ${m.days} · ${m.days_left} ${m.days_left === 1 ? "day" : "days"} left</dd>
      <dt>Spent so far</dt><dd><b>${rsW(m.spent_rs)}</b> · ${usd(m.spent_usd)}</dd>
      <dt>Today / last 7 days</dt><dd>${rsW(m.today_rs)} / ${rsW(m.last7_rs)}</dd>
      <dt>Average a day</dt><dd>${rsW(m.per_day_rs)}</dd>
      <dt>Expected by ${dmy(m.to)}</dt><dd><b>${rsW(m.forecast_rs)}</b> · ${usd(m.forecast_usd)}</dd>
      <dt>Your monthly limit</dt><dd>${lim ? `<b>${rsW(lim)}</b> · ${usd(m.limit_usd)} · ${m.limit_pct}% used, ${rsW(m.limit_left_rs)} left` : "No limit set"}</dd></dl>
      ${lim ? `<div class="bill__meter${+m.limit_pct >= 80 ? " bill__meter--warn" : ""}"><i style="width:${Math.min(100, +m.limit_pct)}%"></i></div>` : ""}`;
    $("#billLast").innerHTML = `<dl class="bill__dl">
      <dt>Billing month</dt><dd>${dmy(l.from)} – ${dmy(l.to)}</dd>
      <dt>Spent</dt><dd><b>${rsW(l.spent_rs)}</b> · ${usd(l.spent_usd)}</dd>
      <dt>Compared with this month</dt><dd>${+l.spent_rs ? `${rsW(m.forecast_rs)} expected this month, ${+m.forecast_rs >= +l.spent_rs ? "up" : "down"} ${Math.abs(Math.round((+m.forecast_rs - +l.spent_rs) / +l.spent_rs * 100))}%` : "Nothing was spent last month"}</dd></dl>`;
    const t = a.topups || [];
    $("#billTopups").innerHTML = t.length ? `<div class="bill__list">${t.map(x => `<div class="bill__row" data-cr="${x.id}"><b>${usd(x.usd)}</b><span>${dmy(x.at)}${x.note ? " · " + esc(x.note) : ""}</span><span class="hint">${rsW(x.usd * b.rate)}</span><button class="mini" type="button" data-crdel aria-label="Remove this top-up">Remove</button></div>`).join("")}
      <div class="bill__row bill__row--t"><b>${usd(a.loaded_usd)}</b><span>Loaded in all</span><span class="hint">${rsW(a.loaded_rs)}</span><span></span></div></div>`
      : `<div class="empty">No top-ups recorded yet. Add each amount you load into the Claude account.</div>`;
    if (!$("#billAt").value) $("#billAt").value = new Date().toLocaleDateString("en-CA", { timeZone: "Asia/Karachi" });
  }
  $("#billAdd").addEventListener("submit", async e => {
    e.preventDefault();
    const v = +$("#billUsd").value; if (!(v > 0)) return toast("Type the amount in dollars", 1);
    const { data } = await sb.rpc("ai_credit_add", { p_usd: v, p_at: $("#billAt").value || null, p_note: $("#billNote").value.trim() || null });
    if (!data || !data.ok) return toast("Couldn't add it", 1);
    $("#billUsd").value = ""; $("#billNote").value = ""; toast(`Top-up of ${usd(v)} added`); loadBill();
  });
  $("#billTopups").addEventListener("click", async e => {
    const b = e.target.closest("[data-crdel]"); if (!b) return;
    if (!b.dataset.sure) { b.dataset.sure = "1"; btnText(b, "Tap again to remove"); setTimeout(() => { delete b.dataset.sure; btnText(b, "Remove"); }, 3000); return; }
    const { data } = await sb.rpc("ai_credit_remove", { p_id: +b.closest("[data-cr]").dataset.cr });
    if (data && data.ok) { toast("Removed"); loadBill(); }
  });
  /* ---------- spot checks: how often, and how close the AI was ---------- */
  let SP = null;
  async function loadSpot() { const { data } = await sb.rpc("spot_stats"); if (data && data.ok) { SP = data; drawSpot(); } }
  function drawSpot() {
    $("#spotRate").textContent = Math.round(SP.rate) + " in 100"; $(".ai-mode--spot").classList.toggle("ai-mode--on", SP.rate > 0);
    $("#spotN").textContent = SP.done ? `Last 90 days: ${SP.done} checked · AI within 1 mark in ${Math.round(SP.within1 / SP.done * 100)}% · off by ${(+SP.avg_diff).toFixed(1)} marks on average${SP.ai_higher || SP.ai_lower ? ` · AI higher ${SP.ai_higher}×, lower ${SP.ai_lower}×` : ""}${SP.pending ? ` · ${SP.pending} waiting` : ""}`
      : SP.pending ? `${SP.pending} waiting under Papers, Spot checks` : "";
  }
  $("#aiCard").addEventListener("click", async e => { const b = e.target.closest("[data-spr]"); if (!b || !SP) return;
    const v = Math.max(0, Math.min(50, Math.round(SP.rate) + +b.dataset.spr)); if (v === Math.round(SP.rate)) return;
    const { data } = await sb.rpc("spot_rate_set", { p_rate: v }); if (!data || !data.ok) return toast("Couldn't change it", 1); SP = data; drawSpot();
    toast(v ? `${v} in every 100 practice answers will be spot-checked` : "Spot checks are off"); });

  /* ---------- Sir's weekly report: one week against the week before, and every week of the year ---------- */
  let WK = null, wkI = -1;
  async function loadWeekly() {
    const { data } = await sb.rpc("sir_weekly");
    if (!data || !data.ok) return;
    WK = data.weeks.concat([{ week: data.now.from, data: data.now, live: true }]);
    if (wkI < 0 || wkI >= WK.length) wkI = Math.max(0, WK.length - 2);
    drawWeekly();
  }
  const wkLabel = w => { const a = new Date(w.week + "T00:00:00"), b = new Date(a.getTime() + 6 * 864e5); return `${a.toLocaleDateString("en-GB", { day: "numeric", month: "short" })} – ${b.toLocaleDateString("en-GB", { day: "numeric", month: "short" })}${w.live ? " (so far)" : ""}`; };
  function drawWeekly() {
    const w = WK[wkI], d = w.data, p = (WK[wkI - 1] || {}).data || null;
    $("#wkPick").innerHTML = WK.map((x, i) => `<option value="${i}"${i === wkI ? " selected" : ""}>${esc(wkLabel(x))}</option>`).slice().reverse().join("");
    const ch = (a, b, unit = "", good = 1) => { if (b == null || a == null) return ""; const v = Math.round((a - b) * 10) / 10; if (!v) return `<small class="wk-d">same as last week</small>`;
      return `<small class="wk-d ${v * good > 0 ? "up" : "down"}">${v > 0 ? "▲ +" : "▼ "}${Math.abs(v)}${unit} vs last week</small>`; };
    const att = d.att_present + d.att_late + d.att_absent, attP = att ? Math.round((d.att_present + d.att_late) / att * 100) : null;
    const pAtt = p ? p.att_present + p.att_late + p.att_absent : 0, pAttP = pAtt ? Math.round((p.att_present + p.att_late) / pAtt * 100) : null;
    $("#wkKpi").innerHTML = [
      [d.answers, `Answers marked (${d.practice} practice · ${d.tests} tests)`, ch(d.answers, p && p.answers)],
      [d.avg != null ? Math.round(d.avg) + "%" : "–", "Average mark", ch(d.avg, p && p.avg, " pts")],
      [d.test_avg != null ? Math.round(d.test_avg) + "%" : "–", "Average test mark", ch(d.test_avg, p && p.test_avg, " pts")],
      [`${d.active} of ${d.students}`, "Students who sent answers", ch(d.active, p && p.active)],
      [d.quiet, "Quiet: nothing sent in 2 weeks", ch(d.quiet, p && p.quiet, "", -1), d.quiet > 0],
      [attP != null ? attP + "%" : "–", `Attendance (${d.att_absent} absences)`, ch(attP, pAttP, " pts")],
      [d.new_students, "New students", ""],
      isSir() ? [rs(+d.ai_rs || 0), `AI cost (${d.ai_checks} student checks)`, ch(+d.ai_rs, p && +p.ai_rs, "", -1)] : [d.ai_checks, "Student AI checks", ""]]
      .map(([v, l, c, warn]) => `<div class="stat${warn ? " stat--warn" : ""}"><b>${esc(String(v))}</b><span>${esc(l)}</span>${c}</div>`).join("");
    const pts = (k, f) => WK.map(x => ({ v: x.data[k] == null ? 0 : Math.round(+x.data[k]), label: new Date(x.week + "T00:00:00").toLocaleDateString("en-GB", { day: "numeric", month: "short" }),
      tip: `<b>${esc(wkLabel(x))}</b><span>${f(x.data)}</span>` }));
    barChart($("#wkAvg"), pts("avg", x => x.avg == null ? "nothing marked" : `average ${Math.round(x.avg)}% · ${x.answers} answers`), { every: 2, name: "Average mark per week", small: true });
    barChart($("#wkN"), pts("answers", x => `${x.answers} marked · ${x.practice} practice · ${x.tests} tests`), { every: 2, name: "Answers marked per week", small: true });
    const hb = (rows, empty) => rows.length ? rows.map(([n, sub, pct, v]) => `<div class="hbar"><span class="hbar__n">${esc(n)}${sub ? `<small>${esc(sub)}</small>` : ""}</span><span class="hbar__t"><i style="width:${Math.max(2, pct)}%"></i></span><span class="hbar__v"><b>${esc(v)}</b></span></div>`).join("") : `<div class="empty">${empty}</div>`;
    const GN = { q1: "Q1 passages & Hadiths", a: "Part (a) knowledge", b: "Part (b) understanding", full: "Whole questions" };
    $("#wkCampus").innerHTML = hb((d.by_campus || []).map(c => [c.campus, `${c.n} ${c.n === 1 ? "answer" : "answers"}`, c.avg, c.avg + "%"]), "Nothing marked this week.");
    $("#wkTask").innerHTML = hb((d.by_task || []).map(t => [GN[t.g] || t.g, `${t.n} ${t.n === 1 ? "answer" : "answers"}`, t.avg, t.avg + "%"]), "Nothing marked this week.");
    const mmax = Math.max(1, ...(d.mistakes || []).map(m => m.n));
    $("#wkMist").innerHTML = hb((d.mistakes || []).map(m => [MISTN[m.kind] || m.kind, `${m.students} ${m.students === 1 ? "student" : "students"}`, m.n / mmax * 100, m.n + "×"]), "Counted from new checks: nothing yet this week.");
    const mvRow = (x, up) => `<div class="wk-mv"><b>${esc(x.name)}</b><span class="mono">${esc(x.id)}</span><span class="${up ? "up" : "down"}">${up ? "▲ +" : "▼ "}${Math.abs(x.d)} pts</span><small>${x.was}% → ${x.now}%</small></div>`;
    $("#wkMoves").innerHTML = (d.up || []).length || (d.down || []).length ? `${(d.up || []).map(x => mvRow(x, true)).join("")}${(d.down || []).map(x => mvRow(x, false)).join("")}` : `<div class="empty">No test averages changed this week.</div>`;
  }
  $("#wkPick").addEventListener("change", e => { wkI = +e.target.value; drawWeekly(); });

  /* ---------- progress reports to parents ---------- */
  let REP = null;
  async function loadRep() {
    const { data } = await sb.rpc("reports_admin");
    if (!data || !data.ok) return; REP = data; drawRep();
  }
  function drawRep() {
    const d = REP;
    $("#repOn").setAttribute("aria-checked", d.on ? "true" : "false"); $("#repOnBox").classList.toggle("ai-mode--on", !!d.on);
    $$("[data-w]", $("#repWeeks")).forEach(b => { b.classList.toggle("mini--on", +b.dataset.w === d.weeks); b.setAttribute("aria-pressed", +b.dataset.w === d.weeks ? "true" : "false"); });
    $("#repState").innerHTML = d.on ? `<span class="pill pill--on">Every ${d.weeks} weeks</span>` : `<span class="pill">Off</span>`;
    $("#repKpi").innerHTML = [[d.sent_30, "Reports made in the last 30 days"], [d.parents_30, "Parents who got one"], [d.last ? ago(d.last) : "–", "Last report"]]
      .map(([v, l]) => `<div class="stat"><b>${esc(String(v))}</b><span>${esc(l)}</span></div>`).join("");
  }
  async function repSet(args, msg) { const { data } = await sb.rpc("reports_set", args); if (!data || !data.ok) return toast("Couldn't change it", 1); REP = data; drawRep(); toast(msg); }
  $("#repOn").addEventListener("click", () => REP && repSet({ p_on: !REP.on }, REP.on ? "Progress reports are off" : "Progress reports are on"));
  $("#repWeeks").addEventListener("click", e => { const b = e.target.closest("[data-w]"); if (!b || !REP || +b.dataset.w === REP.weeks) return; repSet({ p_weeks: +b.dataset.w }, `Parents get a report every ${b.dataset.w} weeks`); });
  const MISTN = { wrong_fact: "Wrong facts", missing_detail: "Missing detail", no_names_dates: "No names or dates", out_of_order: "Events out of order", no_evidence: "No Qur'an or Hadith evidence", history_in_b: "History instead of significance in (b)", no_example_today: "No example from today", not_developed: "Points not developed", off_question: "Off the question" };
  $("#repPrevF").addEventListener("submit", async e => {
    e.preventDefault();
    if (!SIR_STU) { const { data } = await sb.from("students").select("id, syllabus, p:profiles!students_id_fkey(login_id, full_name, status)").limit(3000); SIR_STU = (data || []).filter(r => r.p).sort((x, y) => x.p.full_name.localeCompare(y.p.full_name)); }
    $("#ownSL2").innerHTML = SIR_STU.map(r => `<option value="${esc(r.p.login_id)}">${esc(r.p.full_name)}</option>`).join("");
    const v = $("#repPrevS").value.trim().toUpperCase(), st = SIR_STU.find(r => r.p.login_id.toUpperCase() === v || r.p.full_name.toUpperCase() === v);
    if (!st) return toast("Pick a student from the list", 1);
    const { data: d } = await sb.rpc("report_preview", { p_student: st.id });
    if (!d || d.ok === false) return toast("Couldn't work it out", 1);
    const diff = d.avg != null && d.prev_avg != null ? d.avg - d.prev_avg : null, att = d.att_present + d.att_late + d.att_absent;
    $("#repPrev").innerHTML = `<div class="rp-pv"><b>${esc(st.p.full_name)} · ${new Date(d.from).toLocaleDateString("en-GB", { day: "numeric", month: "short" })} – ${new Date(d.to).toLocaleDateString("en-GB", { day: "numeric", month: "short" })}</b>
      <div class="stats">${[[d.answers, `Answers marked (${d.practice} practice · ${d.tests_n} tests)`], [d.avg != null ? Math.round(d.avg) + "%" : "–", "Average" + (diff != null ? ` (${diff >= 0 ? "+" : ""}${Math.round(diff)} pts)` : "")],
        [d.best != null ? Math.round(d.best) + "%" : "–", "Best"], [d.position ? d.position + (d.of ? " of " + d.of : "") : "–", "Class position" + (d.position_before ? ` (was ${d.position_before})` : "")],
        [att ? Math.round((d.att_present + d.att_late) / att * 100) + "%" : "–", `Attendance (${d.att_present} present · ${d.att_late} late · ${d.att_absent} absent)`], [d.checks_used, "AI checks used"]]
        .map(([v, l]) => `<div class="stat"><b>${esc(String(v))}</b><span>${esc(l)}</span></div>`).join("")}</div>
      ${(d.mistakes || []).length ? `<p class="hint">Top mistakes: ${d.mistakes.map(m => `${esc(MISTN[m.kind] || m.kind)} ×${m.n}`).join(" · ")}</p>` : ""}</div>`;
  });

  /* ---------- students asking for more checks this month (each one is decided for that student only) ---------- */
  let RQ = null;
  async function loadReq() {
    const { data } = await sb.rpc("check_requests_admin");
    if (!data || !data.ok) return; RQ = data.list || []; drawReq();
  }
  function drawReq() {
    const box = $("#aiReq"), pend = RQ.filter(r => r.pending), done = RQ.filter(r => !r.pending);
    const tn = $("#anTabAiN"); if (tn) { tn.hidden = !pend.length; tn.textContent = pend.length; tn.title = `${pend.length} ${pend.length === 1 ? "request" : "requests"} for more checks waiting`; }
    const n = (p, t) => [p ? `${p} practice ${p === 1 ? "check" : "checks"}` : "", t ? `${t} ${t === 1 ? "test" : "tests"}` : ""].filter(Boolean).join(" + ") || "nothing";
    box.hidden = !RQ.length;
    box.innerHTML = `<div class="rq__h"><b>Requests for more checks</b>${pend.length ? `<span class="pill pill--new">${pend.length} waiting</span>` : ""}</div>
      ${pend.length ? pend.map(r => `
      <div class="rq__i" data-rq="${r.id}">
        <div class="rq__who"><b>${esc(r.name)}</b><span class="mono">${esc(r.login_id)}</span><span>${esc(r.campus || "")}</span><span class="hint">${ago(r.at)}</span></div>
        <p class="rq__ask">Asks for <b>${esc(n(r.practice, r.tests))}</b> this month</p>
        <blockquote class="rq__why">${esc(r.reason)}</blockquote>
        <p class="hint">This month: ${r.used} of ${r.limit} practice checks used · ${r.tests_used} of ${r.test_limit} ${r.test_limit === 1 ? "test" : "tests"}${r.asked_before ? ` · asked ${r.asked_before} ${r.asked_before === 1 ? "time" : "times"} before (last 4 months)` : " · first request"}</p>
        ${r.file ? `<button class="mini" type="button" data-rqf="${esc(r.file)}">See the timetable / date sheet</button>` : ""}
        <div class="rq__set">
          <span>Give</span>
          <div class="stepper"><button class="mini" type="button" data-rqp="-1" aria-label="One fewer">−</button><b data-rqpv>${r.practice}</b><button class="mini" type="button" data-rqp="1" aria-label="One more">+</button></div><span>practice</span>
          <div class="stepper"><button class="mini" type="button" data-rqt="-1" aria-label="One fewer">−</button><b data-rqtv>${r.tests}</b><button class="mini" type="button" data-rqt="1" aria-label="One more">+</button></div><span>tests</span>
        </div>
        <div class="fld"><label class="sr-only" for="rqN${r.id}">Note to the student</label><input id="rqN${r.id}" data-rqn maxlength="300" placeholder="Note to the student (optional), e.g. Good luck with your mocks"></div>
        <div class="rq__go"><button class="mini mini--ok" type="button" data-rqok>Give these checks</button><button class="mini" type="button" data-rqno>Decline</button><span class="hint">This month only, for this student only. About Rs 10 a check from the monthly AI total.</span></div>
      </div>`).join("") : `<div class="empty">No requests waiting.</div>`}
      ${done.length ? `<details class="rq__old"><summary class="hint">Recent decisions (${done.length})</summary>${done.map(r => `<div class="rq__o"><b>${esc(r.name)}</b> <span class="mono">${esc(r.login_id)}</span> · asked ${esc(n(r.practice, r.tests))} · ${r.state === "granted" ? `<span class="pill pill--on">gave ${esc(n(r.granted_practice, r.granted_tests))}</span>` : `<span class="pill">declined</span>`} <span class="hint">${ago(r.decided_at)}</span></div>`).join("")}</details>` : ""}`;
  }
  $("#aiReq").addEventListener("click", async e => {
    const f = e.target.closest("[data-rqf]");
    if (f) { const w = window.open("", "_blank"); const { data } = await sb.storage.from("papers").createSignedUrl(f.dataset.rqf, 600);
      if (data && data.signedUrl) { if (w) w.location = data.signedUrl; else location.href = data.signedUrl; } else { if (w) w.close(); toast("Couldn't open the file", 1); } return; }
    const row = e.target.closest("[data-rq]"); if (!row) return;
    const r = RQ.find(x => String(x.id) === row.dataset.rq); if (!r) return;
    const sp = e.target.closest("[data-rqp]"), st = e.target.closest("[data-rqt]");
    if (sp) { const b = $("[data-rqpv]", row); b.textContent = Math.max(0, Math.min(10, +b.textContent + +sp.dataset.rqp)); return; }
    if (st) { const b = $("[data-rqtv]", row); b.textContent = Math.max(0, Math.min(2, +b.textContent + +st.dataset.rqt)); return; }
    const ok = e.target.closest("[data-rqok]"), no = e.target.closest("[data-rqno]"); if (!ok && !no) return;
    const p = ok ? +$("[data-rqpv]", row).textContent : 0, t = ok ? +$("[data-rqtv]", row).textContent : 0, note = $("[data-rqn]", row).value.trim();
    if (ok && p + t === 0) return toast("Choose at least one check, or press Decline", 1);
    if (no && !(await ask({ title: `Decline ${r.name.split(" ")[0]}'s request?`, text: `They get a notification that you can't add more checks this month${note ? ", with your note" : ""}.`, ok: "Decline", danger: true }))) return;
    const { data } = await sb.rpc("check_request_decide", { p_id: r.id, p_practice: p, p_tests: t, p_note: note || null });
    if (!data || !data.ok) return data && data.reason === "extra_max" ? toast("That's more than 20 extra checks (or 4 tests) for one month", 1) : aiRefused(data);
    toast(ok ? `${r.name.split(" ")[0]} now has ${p ? p + " more practice" : ""}${p && t ? " + " : ""}${t ? t + " more " + (t === 1 ? "test" : "tests") : ""} this month` : "Declined. The student has been told.");
    loadAi();
  });
  /* ---------- tests: half-price evening batch, and holding marks until Sir releases them ---------- */
  let BT = null;
  async function loadDefaults() {
    const { data } = await sb.rpc("ai_defaults_get"); if (!data || !data.ok) return;
    const n = data.changed; $("#aiDefN").textContent = n ? `${n} ${n === 1 ? "setting is" : "settings are"} different from the defaults now` : "Everything is on the defaults";
    $(".ai-mode--def").classList.toggle("ai-mode--on", !n); btnText($("#aiDef"), n ? "Restore defaults" : "On defaults"); $("#aiDef").disabled = !n;
  }
  $("#aiDef").addEventListener("click", async () => {
    if (!(await ask({ title: "Put every AI setting back to Sir's defaults?", text: "Careful AI, 5 practice checks + 1 test a month, practice in the batch every hour and tests every 2 hours and pm, Rs 60 per student, Rs 2,500 for the month, 5 spot checks in 100, 1 unchecked test, parents' reports every 4 weeks. Extra checks you gave students stay as they are.", ok: "Restore defaults" }))) return;
    const { data } = await sb.rpc("ai_defaults_restore"); if (!data || !data.ok) return toast(data && data.reason === "not_allowed" ? "Sign in with 2-step verification to change this" : "Couldn't restore them", 1);
    toast("Back on Sir's default settings"); loadAi();
  });
  async function loadBatch() {
    loadDefaults(); loadSched();
    const { data } = await sb.rpc("ai_batch_status");
    if (!data || !data.ok) return; BT = data; drawBatch();
  }
  // a batch time in Karachi, e.g. "3 pm"
  const bTime = t => t ? new Date(t).toLocaleString("en-GB", { hour: "numeric", hour12: true, timeZone: "Asia/Karachi" }).replace(/^0/, "12") : "next";
  function drawBatch() {
    const d = BT, sw = (el, on) => el.setAttribute("aria-checked", on ? "true" : "false");
    sw($("#aiBatch"), d.batch); sw($("#aiHold"), d.hold);
    $$("[data-pb]", $("#aiPb")).forEach(b => { b.classList.toggle("mini--on", b.dataset.pb === d.practice); b.setAttribute("aria-pressed", b.dataset.pb === d.practice ? "true" : "false"); });
    $("#aiUn").textContent = d.unchecked_per; $(".ai-mode--un").classList.toggle("ai-mode--on", d.unchecked_per > 0);
    $("#aiUnN").textContent = d.unchecked_month ? `${d.unchecked_month} ${d.unchecked_month === 1 ? "test came" : "tests came"} to you unchecked this month` : "None this month";
    $("#aiPbN").textContent = !d.batch && d.practice !== "off" ? "Needs the half-price batch above to be on" : d.practice_now ? `On now: next practice batch at ${bTime(d.next && d.next.practice)}` : d.practice === "half" ? "Starts when half of this month's budget is used" : "";
    $(".ai-mode--batch").classList.toggle("ai-mode--on", !!d.batch); $(".ai-mode--hold").classList.toggle("ai-mode--on", !!d.hold);
    const parts = [];
    const qp = d.queued_practice ?? 0, qt = d.queued_tests ?? 0;
    if (qt) parts.push(`<b>${qt}</b> ${qt === 1 ? "test waits" : "tests wait"} for the ${bTime(d.next && d.next.test)} batch`);
    if (qp) parts.push(`<b>${qp}</b> ${qp === 1 ? "answer waits" : "answers wait"} for ${d.batch ? `the ${bTime(d.next && d.next.practice)} batch` : "checking"}`);
    const qa = d.queued_ta ?? 0;
    if (qa) parts.push(`<b>${qa}</b> assistant ${qa === 1 ? "recheck waits" : "rechecks wait"} for the ${d.next && d.next.ta ? hhmm(d.next.ta) : ":35"} batch`);
    if (d.sent) parts.push(`<b>${d.sent}</b> being checked now (usually done within the hour)`);
    if (d.held) parts.push(`<b>${d.held}</b> approved ${d.held === 1 ? "mark is" : "marks are"} held from students`);
    if (!parts.length) parts.push(d.last ? `Nothing waiting. Last batch: ${d.last.n} ${d.last.n === 1 ? "answer" : "answers"}, ${new Date(d.last.at).toLocaleString("en-GB", { day: "numeric", month: "short", hour: "numeric", minute: "2-digit" })}.` : "No tests waiting.");
    $("#aiBatchSt").innerHTML = parts.join(" · ");
    $("#aiBatchNow").hidden = !d.queued;
    const rl = $("#aiRelease"); rl.hidden = !d.held; btnText(rl, `Release ${d.held} held ${d.held === 1 ? "mark" : "marks"}`);
  }
  /* ---------- the test batch hours and "return tests without approval": Sir and the manager set them,
     every TA sees them above their test list ---------- */
  let SCHED = null, HRS = null;
  const hName = h => h === 0 ? "12 am" : h === 12 ? "12 pm" : h < 12 ? h + " am" : (h - 12) + " pm";
  const hWords = hs => hs.length === 24 ? "every hour" : hs.length === 12 && hs.every(h => h % 2 === 0) ? "every 2 hours, day and night" : hs.map(hName).join(", ");
  async function loadSched() {
    const { data } = await sb.rpc("batch_schedule");
    SCHED = data && data.ok ? data : null; HRS = SCHED ? new Set(SCHED.hours) : null; drawSched(); return SCHED;
  }
  function drawSched() {
    const d = SCHED, g = $("#gateSched");
    if (g) {
      g.hidden = !d;
      if (d) {
        const nx = d.next_test ? new Date(d.next_test) : null, nh = nx ? +nx.toLocaleString("en-GB", { hour: "numeric", hour12: false, timeZone: "Asia/Karachi" }) : -1;
        const back = nx ? hhmm(+nx + 36e5) : "";
        const mode = d.test_return === "all" ? `<b class="gs-mode gs-mode--on">Every test goes to students without approval</b>`
          : d.test_return === "confident" ? `<b class="gs-mode gs-mode--on">Sure tests go to students without approval</b> · doubtful ones come to you`
          : `<b class="gs-mode">You approve every test</b> · marks come back to you to release`;
        g.innerHTML = `<div class="gs-top"><span class="gs-ic" aria-hidden="true"><svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round"><circle cx="12" cy="12" r="9"/><path d="M12 7v5l3 2"/></svg></span>
          <div><b>Next batch ${nx ? hhmm(nx) : "—"}</b><small>${d.batch_on ? `Checked marks are back ${d.test_return === "off" ? "with you" : "with the students"} by about ${back}` : "Batching is off: each test is checked as soon as it's approved"}</small></div>
          ${d.in_batch ? `<span class="gs-n">${d.in_batch} in this batch</span>` : ""}</div>
          <div class="gs-hrs" aria-label="Test batch hours, Karachi time">${d.hours.map(h => `<span class="gs-h${h === nh ? " gs-h--next" : ""}">${hName(h)}</span>`).join("")}</div>
          <p class="gs-m">${mode}</p>`;
      }
    }
    const grid = $("#aiHours");
    if (grid && d) {
      grid.innerHTML = Array.from({ length: 24 }, (_, h) => `<button type="button" class="hr${HRS.has(h) ? " hr--on" : ""}" data-h="${h}" aria-pressed="${HRS.has(h)}">${hName(h)}</button>`).join("");
      const same = HRS.size === d.hours.length && d.hours.every(h => HRS.has(h));
      $("#aiHoursSave").disabled = same || !HRS.size;
      $("#aiHoursN").textContent = !HRS.size ? "Tick at least one hour" : `${HRS.size} ${HRS.size === 1 ? "batch" : "batches"} a day · ${hWords([...HRS].sort((a, b) => a - b))}${same ? "" : " · not saved yet"}`;
    }
    const rt = $("#aiRet");
    if (rt && d) {
      $$("[data-rt]", rt).forEach(b => { const on = b.dataset.rt === d.test_return; b.classList.toggle("mini--on", on); b.setAttribute("aria-pressed", on ? "true" : "false"); });
      $(".ai-ret").classList.toggle("ai-mode--on", d.test_return !== "off");
      $("#aiRetN").textContent = d.test_return === "off" ? (d.waiting ? `${d.waiting} ${d.waiting === 1 ? "test is" : "tests are"} waiting for approval now` : "") : "On: tests skip the TA's approval";
    }
  }
  $("#aiHours") && $("#aiHours").addEventListener("click", e => { const b = e.target.closest("[data-h]"); if (!b || !HRS) return; const h = +b.dataset.h; HRS.has(h) ? HRS.delete(h) : HRS.add(h); drawSched(); });
  $$(".ai-hours [data-hp]").forEach(b => b.addEventListener("click", () => {
    if (!SCHED) return; HRS = new Set(b.dataset.hp === "even" ? [0, 2, 4, 6, 8, 10, 12, 14, 16, 18, 20, 22] : [9, 11, 13, 15, 17, 19, 21]); drawSched(); }));
  $("#aiHoursSave") && $("#aiHoursSave").addEventListener("click", async () => {
    const { data } = await sb.rpc("test_batch_hours_set", { p_hours: [...HRS] });
    if (!data || !data.ok) return toast("Couldn't save the hours", 1);
    toast(`Tests are now checked at ${hWords(data.hours)}. Next batch ${hhmm(data.next)}`); loadSched(); loadBatch();
  });
  $("#aiRet") && $("#aiRet").addEventListener("click", async e => {
    const b = e.target.closest("[data-rt]"); if (!b || !SCHED || b.dataset.rt === SCHED.test_return) return;
    const m = b.dataset.rt, w = SCHED.waiting || 0;
    const txt = m === "off" ? "New tests wait for the campus TA to approve them again, and their marks come back to the TA to release. Tests already in a batch still go straight to students."
      : (m === "all" ? "Every test the AI marks goes straight to the student, even when the AI isn't sure. " : "Tests the AI is sure about go straight to the student; the doubtful ones still come to the TA. ")
        + `Tests skip the TA's approval and go into the next batch (${hhmm(SCHED.next_test)}).` + (w ? ` The ${w} ${w === 1 ? "test" : "tests"} waiting for approval now ${w === 1 ? "goes" : "go"} in too, and tests already checked go to the students.` : " Tests already checked go to the students.");
    if (!(await ask({ title: m === "off" ? "Bring back TA approval?" : m === "all" ? "Send every test without approval?" : "Send sure tests without approval?", text: txt, ok: m === "off" ? "Turn it off" : "Turn it on" }))) return;
    const { data } = await sb.rpc("ai_test_return_set", { p_mode: m });
    if (!data || !data.ok) return toast("Couldn't change it", 1);
    const bits = [data.to_batch ? `${data.to_batch} into the next batch` : "", data.sent ? `${data.sent} sent to students` : "", data.released ? `${data.released} released` : ""].filter(Boolean);
    toast(m === "off" ? "Tests wait for TA approval again" : "Tests now go without approval" + (bits.length ? ": " + bits.join(", ") : ""));
    loadSched(); loadBatch(); if ($("#gateCard")) loadGate();
  });
  async function batchSet(args, msg) {
    const { data } = await sb.rpc("ai_batch_set", args);
    if (!data || !data.ok) return toast("Couldn't change it", 1);
    toast(msg); loadBatch();
  }
  $("#aiCard").addEventListener("click", async e => { const b = e.target.closest("[data-un]"); if (!b || !BT) return;
    const v = Math.max(0, Math.min(3, BT.unchecked_per + +b.dataset.un)); if (v === BT.unchecked_per) return;
    const { data } = await sb.rpc("ai_unchecked_set", { p_n: v }); if (!data || !data.ok) return toast("Couldn't change it", 1);
    toast(v ? `Each student can send ${v} unchecked ${v === 1 ? "test" : "tests"} a month` : "Students can't send tests unchecked"); loadBatch(); });
  $("#aiPb").addEventListener("click", async e => { const b = e.target.closest("[data-pb]"); if (!b || !BT || b.dataset.pb === BT.practice) return;
    const { data } = await sb.rpc("ai_practice_batch_set", { p_mode: b.dataset.pb }); if (!data || !data.ok) return toast("Couldn't change it", 1);
    toast(b.dataset.pb === "off" ? "Practice is always checked straight away" : b.dataset.pb === "always" ? "Practice now goes in the half-price batch every hour" : "Practice goes to the batch once half the month's budget is used"); loadBatch(); });
  $("#aiBatch").addEventListener("click", () => { if (!BT) return;
    batchSet({ p_batch: !BT.batch }, BT.batch ? "Tests are now checked as soon as they're sent (full price)" : "Tests now wait for the next batch at half price"); });
  $("#aiHold").addEventListener("click", async () => { if (!BT) return;
    if (BT.hold && BT.held && !(await ask({ title: "Stop holding marks?", text: `New approvals go straight to students again. The ${BT.held} ${BT.held === 1 ? "mark" : "marks"} already held stay hidden until you press "Release".`, ok: "Stop holding" }))) return;
    batchSet({ p_hold: !BT.hold }, BT.hold ? "Approved test marks go straight to students again" : "Approved test marks are now held until you release them"); });
  $("#aiBatchNow").addEventListener("click", async () => {
    if (!(await ask({ title: "Check the waiting answers now?", text: "Tests and practice are sent off now instead of at the next batch time, still at half price. Results usually come back within the hour.", ok: "Check now" }))) return;
    const { data } = await sb.rpc("ai_batch_now");
    if (!data || !data.ok) return toast(data && data.reason === "none" ? "Nothing is waiting" : "Couldn't send them", 1);
    toast(`Sent ${data.n} ${data.n === 1 ? "answer" : "answers"} for checking`); setTimeout(loadBatch, 4000);
  });
  $("#aiRelease").addEventListener("click", async () => { if (!BT || !BT.held) return;
    if (!(await ask({ title: `Release ${BT.held} held ${BT.held === 1 ? "mark" : "marks"}?`, text: "Students and parents see these test marks and get the usual notification, all at once.", ok: "Release them" }))) return;
    const { data } = await sb.rpc("ai_release_held");
    if (!data || !data.ok) return toast("Couldn't release them", 1);
    toast(`${data.n} ${data.n === 1 ? "mark" : "marks"} released to students`); loadBatch();
  });

  /* ---------- what the checker has learned from Sir's own corrections ---------- */
  const LN_TAG = { marks_too_high: "Gave too many marks", marks_too_low: "Gave too few marks", content_too_high: "Too generous on content",
    content_too_low: "Too strict on content", language_too_high: "Too generous on style and accuracy", language_too_low: "Too strict on style and accuracy",
    missed_errors: "Missed mistakes you pointed out", invented_errors: "Called things mistakes that weren't", wrong_quote: "Quoted words that aren't in the answer",
    feedback_language: "Its wording or terms were wrong", feedback_too_harsh: "Comments too harsh", feedback_too_soft: "Comments too soft",
    feedback_unclear: "Comments unclear", wrong_task_or_scheme: "Wrong task or mark scheme", missed_strength: "Missed what the student did well",
    model_answer: "Model answer needed rewriting" };
  const LN_GROUP = { passage: "Q1 passages & Hadiths", part_a: "Part (a) knowledge", part_b: "Part (b) understanding", full: "Whole questions", other: "Other tasks" };
  let LN = null;
  async function loadLearn() {
    const { data } = await sb.rpc("marking_learning");
    if (!data || !data.ok) return; LN = data; drawLearn();
  }
  function drawLearn() {
    const d = LN, ms = d.months || [], cur = ms[ms.length - 1], prev = ms[ms.length - 2];
    const thisMonth = new Date().toISOString().slice(0, 7), now = cur && cur.month === thisMonth ? cur : null;
    const pct = (a, b) => b ? Math.round(a / b * 100) + "%" : "–";
    $("#lnWait").textContent = d.waiting ? `${d.waiting} still being sorted` : "";
    $("#lnKpi").innerHTML = [
      [now ? now.papers : 0, "Tests you approved this month"],
      [now ? pct(now.changed, now.papers) : "–", "You changed the AI's work"],
      [now ? (+now.avg_diff).toFixed(1) : "–", "Average marks you changed" + (now && prev ? ` (last month ${(+prev.avg_diff).toFixed(1)})` : "")],
      [now ? pct(now.within_1, now.papers) : "–", "AI within 1 mark of you"],
      [(d.rules || []).filter(r => r.active).length, "Rules on"]]
      .map(([v, l]) => `<div class="stat"><b>${esc(String(v))}</b><span>${esc(l)}</span></div>`).join("");
    const mname = m => new Date(m + "-01T00:00:00").toLocaleDateString("en-GB", { month: "short", year: "numeric" });
    $("#lnMonths").innerHTML = ms.length ? `<div class="ai-kinds"><div class="ai-k ai-k--h"><span>Month</span><span>Tests</span><span>You changed</span><span>Avg marks changed</span><span>AI within 1 mark</span></div>${ms.slice().reverse().map(m => `
      <div class="ai-k"><span>${esc(mname(m.month))}<small>${m.higher ? `AI too generous ${m.higher}×` : ""}${m.lower && m.higher ? " · " : ""}${m.lower ? `too strict ${m.lower}×` : ""}</small></span><span>${m.papers}</span><span>${pct(m.changed, m.papers)}</span><b>${(+m.avg_diff).toFixed(1)}</b><span>${pct(m.within_1, m.papers)}</span></div>`).join("")}</div>
      <p class="hint">If the checker is learning your style, "Avg marks changed" goes down month by month.</p>`
      : `<div class="empty">Nothing yet. It starts once you approve tests the AI marked.</div>`;
    const state = r => r.mode === "off" ? "Off (you switched it off)" : r.mode === "on" ? "Reference · you switched it on" : r.active ? `Reference · seen on ${r.evidence} papers, used in every check (Haiku and Sonnet)` : r.evidence < 4 ? `Seen on ${r.evidence} paper${r.evidence === 1 ? "" : "s"} · becomes a reference after the 4th` : "Faded: not seen in the last 3 months";
    $("#lnRules").innerHTML = (d.rules || []).length ? d.rules.map(r => `
      <div class="ai-mode ln-rule${r.active ? " ai-mode--on" : ""}" data-lr="${r.id}">
        <div><b data-lrt>${esc(r.text)}</b>
          <small>${esc(LN_GROUP[r.task_group] || r.task_group)} · ${esc(LN_TAG[r.tag] || r.tag)} · seen in ${r.evidence} ${r.evidence === 1 ? "test" : "tests"} from ${r.students} ${r.students === 1 ? "student" : "students"}${r.against ? ` · ${r.against} the other way` : ""}${r.edited ? " · reworded by you" : ""}</small>
          <small>${esc(state(r))}${r.active && r.since_on ? ` · <span class="ln-warn">the AI still did this ${r.since_on}× since it turned on</span>` : ""}</small>
          <span class="ln-acts"><button class="mini" type="button" data-lredit>Reword</button>${r.mode !== "auto" ? `<button class="mini" type="button" data-lrauto>Back to automatic</button>` : ""}</span></div>
        <button class="sw" type="button" role="switch" aria-checked="${r.active ? "true" : "false"}" data-lrsw aria-label="Use this rule"></button></div>`).join("")
      : `<div class="empty">No references yet. When you (or an assistant) make the same kind of change on more than 3 papers, it becomes a reference, and every later check follows it, the cheaper Haiku checks too.</div>`;
    $("#lnBuild").innerHTML = (d.building || []).length ? `<div class="ln-build">${d.building.slice(0, 12).map(b => `
      <div class="hbar"><span class="hbar__n">${esc(LN_TAG[b.tag] || b.tag)}<small>${esc(LN_GROUP[b.task_group] || b.task_group)}</small></span><span class="hbar__t"><i style="width:${Math.min(100, b.n / 3 * 100)}%"></i></span><span class="hbar__v"><b>${Math.min(b.n, 3)} of 3</b> tests · ${Math.min(b.students, 2)} of 2 students</span></div>`).join("")}</div>`
      : `<div class="empty">Nothing building up yet.</div>`;
  }
  $("#learnCard").addEventListener("click", async e => {
    const row = e.target.closest("[data-lr]"); if (!row || !LN) return;
    const r = (LN.rules || []).find(x => String(x.id) === row.dataset.lr); if (!r) return;
    const set = async (args, msg) => {
      const { data } = await sb.rpc("marking_rule_set", { p_id: r.id, ...args });
      if (!data || !data.ok) return toast(data && data.reason === "text" ? "Write a little more for the rule." : "Couldn't change it", 1);
      toast(msg); loadLearn();
    };
    if (e.target.closest("[data-lrsw]")) return set({ p_mode: r.active ? "off" : "on" }, r.active ? "Rule switched off. The checker stops using it." : "Rule switched on.");
    if (e.target.closest("[data-lrauto]")) return set({ p_mode: "auto" }, "Back to automatic: it's on while your corrections keep showing it.");
    if (e.target.closest("[data-lredit]")) {
      const t = $("[data-lrt]", row); if (row.querySelector("textarea")) return;
      t.outerHTML = `<div class="fld"><textarea rows="3" maxlength="300" data-lrin>${esc(r.text)}</textarea></div><span class="ln-acts"><button class="mini mini--ok" type="button" data-lrsave>Save wording</button><button class="mini" type="button" data-lrcancel>Cancel</button></span>`;
      $("[data-lrin]", row).focus(); return;
    }
    if (e.target.closest("[data-lrcancel]")) return drawLearn();
    if (e.target.closest("[data-lrsave]")) return set({ p_text: $("[data-lrin]", row).value.trim() }, "Saved. The checker uses your wording from now on.");
  });
  function drawAi() {
    ["by_task", "by_kind", "by_ta", "daily", "students"].forEach(k => { AI[k] = AI[k] || []; });
    const a = AI, atLimit = a.students.filter(x => x.used >= x.limit).length;
    $("#aiSec").innerHTML = a.two_step
      ? `<span class="sec2__i sec2__i--on" aria-hidden="true"><svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2.2" stroke-linecap="round" stroke-linejoin="round"><path d="M12 3l7 3v5c0 4.5-3 8.3-7 10-4-1.7-7-5.5-7-10V6z"/><path d="m9 12 2 2 4-4"/></svg></span><div><b>2-step sign-in is on</b><span>Your panel needs your password and the code from your phone. Raising a limit or the budget is locked behind it.</span></div>`
      : `<span class="sec2__i" aria-hidden="true"><svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2.2" stroke-linecap="round" stroke-linejoin="round"><path d="M12 3l7 3v5c0 4.5-3 8.3-7 10-4-1.7-7-5.5-7-10V6z"/><path d="M12 8v5M12 16.5v.01"/></svg></span><div><b>Turn on 2-step sign-in</b><span>Then someone with your password still can't open this panel or raise AI limits without your phone. Needed before any limit or budget can go up.</span></div><button class="mini mini--on" id="aiSecOn" type="button">Set it up</button>`;
    $("#aiSec").classList.toggle("sec2--on", !!a.two_step);
    const per = +a.rs_per_student_check || 6, own = +a.recheck_rs || 0;
    const tlim = a.test_limit ?? 1, srs = Math.round(+a.student_rs_setting || per * (a.limit_default + tlim));
    $("#aiCap").innerHTML = `Each student gets <b>${a.limit_default} practice checks + ${tlim} ${tlim === 1 ? "test" : "tests"} a month</b>, all on the AI you chose above. A typed careful check costs Rs 7 to 12 straight away, or Rs 3.5 to 6 in the half-price batch (about Rs 30 for all six with Sir's defaults), a standard one under Rs 1. <b>Rs ${srs}</b> is only a safety ceiling, with room for all six on the careful AI; only long photo compositions every time come near it. A student only gets more checks when you give them more.<br>Your rechecks and the papers you check yourself come from <b>your own total: ${(a.rechecks || 0) + (a.sir_checks || 0)} this month · ${rs(own)}</b> (included in the AI bill above).`;
    const sw = (el, on) => { el.setAttribute("aria-checked", on ? "true" : "false"); };
    sw($("#aiDirect"), a.direct);
    const pickSeg = (box, v) => $$("[data-m]", box).forEach(b => { b.classList.toggle("mini--on", b.dataset.m === v); b.setAttribute("aria-pressed", b.dataset.m === v ? "true" : "false"); });
    pickSeg($("#aiModelPractice"), a.model_practice || "careful"); pickSeg($("#aiModelTest"), a.model_test || "careful"); drawAiNow(a);
    sb.rpc("ta_recheck_get").then(({ data: tr }) => { if (tr && tr.ok) { TAR = tr.mode; pickSeg($("#aiTaRecheck"), tr.mode); } });
    const lim = a.limit_default, tl = a.test_limit ?? 1, val = +a.check_value || 10;
    $("#aiTests").textContent = tl; $("#aiStuRs").textContent = "Rs " + srs;
    $("#aiLimitNote").textContent = lim ? `Students see "${lim} + ${tl}": ${lim} practice ${lim === 1 ? "check" : "checks"} and ${tl} ${tl === 1 ? "test" : "tests"}.`
      : `0: students only get the practice checks you give them below. Assignments and tests don't use them.`;
    $("#aiStuNote").textContent = `All six checks cost about Rs 30 in the half-price batches, or Rs 51 straight away. Keep this at Rs 60 or more so every check stays careful.`;
    $(".ai-mode--rush").classList.toggle("ai-mode--on", !!a.direct);
    $("#aiDirectN").textContent = a.direct_month ? `${a.direct_month} ${a.direct_month === 1 ? "test" : "tests"} sent straight to students this month` : "";
    $("#aiState").innerHTML = a.on ? `<span class="pill pill--on">On</span>` : `<span class="pill">Paused</span>`;
    btnText($("#aiToggle"), a.on ? "Pause" : "Turn on");
    $("#aiLimit").textContent = a.limit_default;
    if (document.activeElement !== $("#aiBudget")) $("#aiBudget").value = +a.budget_rs ? Math.round(a.budget_rs) : "";
    const w = $("#aiWarn"); w.hidden = !a.failed;
    w.textContent = a.failed ? `${a.failed} AI ${a.failed === 1 ? "check" : "checks"} didn't go through this month (for example, no API key yet, or Claude was busy). Those answers came to you under Papers, and the students got their checks back.` : "";
    const budget = +a.budget_rs, pct = budget ? Math.min(100, Math.round(a.cost_rs / budget * 100)) : null;
    $("#aiKpi").innerHTML = [
      [rs(a.cost_rs), "AI bill this month" + (budget ? ` · ${pct}% of budget` : "")], [rs(a.forecast_rs), "Expected for the whole month"],
      [rs(+a.student_rs_month || 0), `Students' checks · ${a.checks}`], [rs(+a.recheck_rs || 0), "Your own checks and rechecks"],
      [rs(+a.ta_recheck_rs || 0), `Assistants' rechecks · ${a.ta_rechecks || 0}`],
      [a.checks ? rs((+a.student_rs_month || 0) / a.checks) : "–", "Average per student check"],
      [a.students.length ? rs((+a.student_rs_month || 0) / a.students.length) : "–", "Average per student this month"],
      [atLimit, "Students at their limit", atLimit > 0]]
      .map(([v, l, warn]) => `<div class="stat${warn ? " stat--warn" : ""}"><b>${esc(String(v))}</b><span>${esc(l)}</span></div>`).join("");
    const start = new Date(a.month_start), days = [];
    for (let d = 1; d <= a.days_in_month; d++) {
      const iso = `${start.getFullYear()}-${String(start.getMonth() + 1).padStart(2, "0")}-${String(d).padStart(2, "0")}`, x = a.daily.find(r => r.d === iso);
      days.push({ v: x ? x.n : 0, label: String(d), tip: `<b>${d} ${start.toLocaleDateString("en-GB", { month: "short" })}</b><span>${x ? x.n : 0} checks</span><span>${rs(x ? x.cost_rs : 0)}</span>` });
    }
    barChart($("#aiDaily"), days, { every: 5, name: "AI checks per day", small: true });
    const tmax = Math.max(1, ...a.by_task.map(t => +t.cost_rs));
    $("#aiTask").innerHTML = a.by_task.length ? a.by_task.map(t => `<div class="hbar"><span class="hbar__n">${esc(TASKN[t.task] || t.task)}</span><span class="hbar__t"><i style="width:${+t.cost_rs / tmax * 100}%"></i></span><span class="hbar__v"><b>${rs(+t.cost_rs)}</b> · ${t.n} checks</span></div>`).join("")
      : `<div class="empty">No AI checks yet this month.</div>`;
    const tier = k => k.careful === true ? "careful" : k.careful === false ? "standard" : (k.careful || "standard");
    const KIND = k => k.kind === "sir" ? `Your own check · ${tier(k)} AI`
      : k.kind === "learn" ? "Learning from your corrections"
      : k.kind === "calibrate" ? "Accuracy tests (setup)"
      : k.kind === "recheck" ? "Your recheck · careful AI"
      : k.kind === "ta" ? "Assistant's recheck · careful AI"
      : `Student ${k.mode === "practice" ? "practice" : "test"} · ${tier(k)} AI`;
    const kinds = (a.by_kind || []).slice().sort((x, y) => (x.kind === "check" ? 0 : 1) - (y.kind === "check" ? 0 : 1) || y.n - x.n);
    $("#aiKinds").innerHTML = kinds.length ? `<div class="ai-kinds"><div class="ai-k ai-k--h"><span>Kind of check</span><span>How many</span><span>Average</span><span>Highest</span><span>Total</span></div>${kinds.map(k => `
      <div class="ai-k"><span>${esc(KIND(k))}<small>${k.kind === "check" ? "student's allowance" : k.kind === "ta" ? "your total · asked by assistants" : "your own total"}</small></span><span>${k.n}</span><b>${rs(+k.avg_rs)}</b><span>${rs(+k.max_rs)}</span><span>${rs(+k.cost_rs)}</span></div>`).join("")}</div>`
      : `<div class="empty">Nothing yet this month. As a guide: standard AI about Rs 0.4 typed, about Rs 1 with photos; careful AI about Rs 9.</div>`;
    loadAsgCost();
    const tas = a.by_ta || [];
    $("#aiTa").innerHTML = tas.length ? `<div class="ai-kinds ai-ta"><div class="ai-k ai-k--h"><span>Assistant</span><span>Rechecks</span><span>Average</span><span>Last one</span><span>Total</span></div>${tas.map(t => `
      <div class="ai-k"><span>${esc(t.name)}<small>${esc(t.login_id)}${t.campuses && t.campuses.length ? " · " + esc(t.campuses.join(", ")) : ""}${t.failed ? ` · ${t.failed} didn't go through` : ""}</small></span><span>${t.n}</span><b>${t.avg_rs != null ? rs(+t.avg_rs) : "–"}</b><span>${ago(t.last_at)}</span><span>${rs(+t.cost_rs)}</span></div>`).join("")}
      <div class="ai-k ai-k--t"><span>All assistants</span><span>${a.ta_rechecks || 0}</span><b>${a.ta_rechecks ? rs((+a.ta_recheck_rs || 0) / a.ta_rechecks) : "–"}</b><span></span><span>${rs(+a.ta_recheck_rs || 0)}</span></div></div>`
      : `<div class="empty">No assistant has rechecked a paper this month. When one does, it shows here with its cost.</div>`;
    $("#aiStudents").innerHTML = a.students.length ? `<div class="ai-stu">${a.students.map(x => `
      <div class="ai-row" data-ais="${esc(x.id)}">
        <div class="ai-row__w"><b>${esc(x.name)}</b><span class="mono">${esc(x.login_id)}</span><span>${esc(x.campus || "")}</span></div>
        <div class="ai-row__m"><span class="meter${x.used >= x.limit ? " meter--full" : ""}"><i style="width:${x.limit ? Math.min(100, x.used / x.limit * 100) : 100}%"></i></span><span><b>${x.used}</b> of ${x.limit} practice${x.extra ? ` (+${x.extra} this month)` : ""}${x.custom ? " (custom)" : ""}${x.test_limit != null ? ` · <b>${x.tests_used || 0}</b> of ${x.test_limit} ${x.test_limit === 1 ? "test" : "tests"}` : ""} · ${rs(+x.cost_rs)} of Rs ${Math.round(+x.budget_rs)}</span></div>
        <div class="ai-row__a"><button class="mini" data-aiadd="2" type="button" title="This month only">+2 checks</button>${x.custom ? `<button class="mini" data-aidef type="button">Back to ${a.limit_default}</button>` : ""}</div>
      </div>`).join("")}</div>` : `<div class="empty">No student has used an AI check this month yet.</div>`;
  }
  /* assignments in the Costs tab: this month, each assignment, each campus, and how many went over a student's budget */
  async function loadAsgCost() {
    const el = $("#aiAsg"); if (!el) return;
    const { data: c } = await sb.rpc("assignment_costs");
    if (!c || !c.ok) return el.innerHTML = `<div class="empty">Couldn't load the assignment costs.</div>`;
    const M = c.month, list = (c.list || []).filter(x => x.n_m || x.n_all);
    if (!M.n && !list.length) return el.innerHTML = `<div class="empty">No assignment has been checked yet. Each one is a single extra check per student, at half price in the batch: about Rs 0.5–1 with the standard AI, about Rs 4–5 with the careful AI.</div>`;
    const cm = Math.max(1, ...list.map(x => +x.cost_m));
    el.innerHTML = `<div class="ac-top"><div><b>${rs(+M.cost)}</b><span>this month · ${M.n} ${M.n === 1 ? "check" : "checks"}</span></div><div><b>${M.n ? rs(+M.avg) : "–"}</b><span>average a check</span></div><div><b>${M.students}</b><span>${M.students === 1 ? "student" : "students"}</span></div><div><b>${M.careful}</b><span>careful AI · <b>${M.standard}</b> standard</span></div>${M.over ? `<div class="ac-over"><b>${M.over}</b><span>checked after the student's money ran out (standard AI)</span></div>` : ""}<div><b>${rs(+c.all.cost)}</b><span>all time · ${c.all.n} checks</span></div></div>
      ${list.length ? `<div class="ai-kinds ac-list"><div class="ai-k ai-k--h"><span>Assignment</span><span>Checks</span><span>Average</span><span>All time</span><span>This month</span></div>${list.map(x => `
        <div class="ai-k"><span>${esc(x.title)}<small>out of ${x.max}${x.careful_m ? ` · ${x.careful_m} careful` : ""}${x.over_m ? ` · <b class="a--bad">${x.over_m} over budget</b>` : ""}</small><span class="ac-bar"><i style="width:${+x.cost_m / cm * 100}%"></i></span></span><span>${x.n_m}</span><b>${x.avg_m != null ? rs(+x.avg_m) : "–"}</b><span>${rs(+x.cost_all)}</span><span>${rs(+x.cost_m)}</span></div>`).join("")}</div>` : ""}
      ${(c.campuses || []).length ? `<div class="ac-camps">${c.campuses.map(x => `<span class="ac-camp"><b>${esc(x.campus)}</b>${rs(+x.cost)} · ${x.n} ${x.n === 1 ? "check" : "checks"}</span>`).join("")}</div>` : ""}`;
  }
  $("#aiToggle").addEventListener("click", async () => {
    if (!AI) return;
    const on = !AI.on;
    if (on && !(await ask({ title: "Turn on AI checking?", text: "Make sure the Claude API key has been added in Supabase first. The AI checker page opens again for students. Without the key, answers simply come to you to mark, and no checks are used.", ok: "Turn on" }))) return;
    if (!on && !(await ask({ title: "Pause the AI checker?", text: "The AI checker page will say it's paused for an upgrade, and students can't send new answers until you turn it back on. Their past checks stay. Nothing is charged while it's off.", ok: "Pause it", danger: true }))) return;
    const { data } = await sb.rpc("ai_admin_set", { p_on: on }); if (!data || !data.ok) return aiRefused(data);
    toast(on ? "AI checking is on" : "AI checker paused. The page now says it's being upgraded."); loadAi();
  });
  /* Sir's two marking switches */
  async function aiMode(key, on) {
    const { data } = await sb.rpc("ai_mode_set", key === "precise" ? { p_precise: on } : { p_direct: on });
    if (!data || !data.ok) return toast("Couldn't change it", 1);
    AI[key] = on; drawAi();
    toast(key === "precise" ? (on ? "Precise marking is on: tests are checked by the careful AI" : "Precise marking is off: tests are checked the standard way")
      : on ? "Rush mode is on: confident tests go straight to students" : "Rush mode is off: tests wait for you again");
  }
  /* one-tap switch: Haiku (standard) or Sonnet (careful) for both practice and tests */
  function drawAiNow(a) {
    const box = $("#aiNow"); if (!box || !a) return;
    const p = a.model_practice || "careful", t = a.model_test || "careful", both = p === t;
    const name = m => m === "careful" ? "Sonnet" : "Haiku";
    box.hidden = false; box.dataset.m = both ? p : "mixed";
    $("#aiNowName").textContent = both ? "Claude " + name(p) + (p === "standard" ? " · testing" : "") : "Mixed";
    $("#aiNowSub").textContent = both ? (p === "careful" ? "Careful marking, about Rs 10 a check" : "Standard marking, about Rs 0.7 a check") : "Practice: " + name(p) + " · Tests: " + name(t);
    const to = both && p === "standard" ? "careful" : "standard";
    const btn = $("#aiNowBtn"); btn.dataset.to = to; btn.textContent = "Switch to " + name(to);
  }
  $("#aiTaRecheck").addEventListener("click", async e => { const b = e.target.closest("[data-m]"); if (!b || b.dataset.m === TAR) return;
    const { data } = await sb.rpc("ta_recheck_set", { p_mode: b.dataset.m }); if (!data || !data.ok) return toast("Couldn't change it", 1);
    TAR = data.mode; pickSeg($("#aiTaRecheck"), TAR);
    toast(TAR === "none" ? "Assistants can't recheck now: rechecks are yours only" : TAR === "standard" ? "Assistants can recheck with the standard AI (Haiku) only" : "Assistants can recheck with both: standard (Haiku) and premium (Sonnet)"); });
  $("#aiNowBtn").addEventListener("click", () => { if (!AI) return; const to = $("#aiNowBtn").dataset.to;
    aiModels({ p_practice: to, p_test: to }, to === "careful" ? "Practice and tests are now checked by Claude Sonnet" : "Practice and tests are now checked by Claude Haiku"); });
  /* which AI checks practice answers and tests, tests a month, and the most one student can cost */
  async function aiModels(args, msg) {
    const { data } = await sb.rpc("ai_models_set", args);
    if (!data || !data.ok) return aiRefused(data);
    toast(msg); loadAi();
  }
  $("#aiModelPractice").addEventListener("click", e => { const b = e.target.closest("[data-m]"); if (!b || !AI || b.dataset.m === AI.model_practice) return;
    aiModels({ p_practice: b.dataset.m }, b.dataset.m === "careful" ? "Practice answers are now checked by the careful AI" : "Practice answers are now checked by the standard AI"); });
  $("#aiModelTest").addEventListener("click", e => { const b = e.target.closest("[data-m]"); if (!b || !AI || b.dataset.m === AI.model_test) return;
    aiModels({ p_test: b.dataset.m }, b.dataset.m === "careful" ? "Tests are now checked by the careful AI" : "Tests are now checked by the standard AI"); });
  $("#aiDirect").addEventListener("click", async () => {
    if (!AI) return;
    if (!AI.direct && !(await ask({ title: "Turn on rush mode?", text: "Tests will be checked by the careful AI, and the ones it is sure about go straight to the student with a small \"Marked with AI\" line, without waiting for you. Anything it isn't sure about still comes to you. You can turn it off any time.", ok: "Turn on rush mode" }))) return;
    aiMode("direct", !AI.direct);
  });
  $("#aiOwn").addEventListener("click", () => sirCheck());
  const aiCardClick = async e => {
    const tt = e.target.closest("[data-ait]"), rr = e.target.closest("[data-air]");
    if (tt && AI) { const v = Math.max(0, Math.min(4, (AI.test_limit ?? 1) + +tt.dataset.ait)); if (v === (AI.test_limit ?? 1)) return toast(v ? "4 tests is the most a month" : "Already none", 1);
      return aiModels({ p_test_limit: v }, `${v} ${v === 1 ? "test" : "tests"} per student a month`); }
    if (rr && AI) { const cur = Math.round(+AI.student_rs_setting || 60), v = Math.max(10, Math.min(300, cur + +rr.dataset.air)); if (v === cur) return;
      return aiModels({ p_student_rs: v }, `Each student can cost up to Rs ${v} a month`); }
    const st = e.target.closest("[data-ail]");
    if (st && AI) {
      const v = Math.max(0, Math.min(AI.max_limit_default || 20, AI.limit_default + +st.dataset.ail));
      if (v === AI.limit_default) return toast(`${AI.max_limit_default || 20} is the most per student`, 1);
      const { data } = await sb.rpc("ai_admin_set", { p_limit: v }); if (!data || !data.ok) return aiRefused(data);
      AI.limit_default = v; $("#aiLimit").textContent = v; clearTimeout(drawAi._t); drawAi._t = setTimeout(loadAi, 600); return;
    }
    const row = e.target.closest("[data-ais]"); if (!row) return;
    const x = AI.students.find(s => s.id === row.dataset.ais); if (!x) return;
    const add = e.target.closest("[data-aiadd]"), def = e.target.closest("[data-aidef]");
    if (!add && !def) return;
    const { data } = def ? await sb.rpc("set_student_ai_limit", { p_student: x.id, p_limit: null }) : await sb.rpc("ai_give_extra", { p_student: x.id, p_practice: +add.dataset.aiadd, p_tests: 0 });
    if (!data || !data.ok) return data && data.reason === "extra_max" ? toast("That's the most extra checks for one month", 1) : aiRefused(data);
    toast(def ? `${x.name} is back to ${AI.limit_default} checks` : `${x.name} now has ${data.limit} practice checks this month`); loadAi();
  };
  $("#aiCard").addEventListener("click", aiCardClick); $("#aiCostCard").addEventListener("click", aiCardClick);
  /* ---------- give practice checks: one student, a campus, a course or everyone (this month) ---------- */
  let AG_N = 3, AG_SC = "student";
  async function agStudents() {
    if (!SIR_STU) {
      const { data } = await sb.from("students").select("id, syllabus, campus_id, p:profiles!students_id_fkey(login_id, full_name, status)").limit(3000);
      const mine = isAdmin() ? null : new Set(CAMPUSES.filter(c => MYCAMPUS.includes(c.id) && c.papers_to_assistants).map(c => c.id));
      SIR_STU = (data || []).filter(r => r.p && r.p.status === "active" && (!mine || mine.has(r.campus_id))).sort((x, y) => x.p.full_name.localeCompare(y.p.full_name));
    }
    $("#agStuL").innerHTML = SIR_STU.map(r => `<option value="${esc(r.p.login_id)}">${esc(r.p.full_name)}</option>`).join("");
  }
  function agScope(sc) {
    AG_SC = sc; $$("#agScope [data-sc]").forEach(b => { b.classList.toggle("mini--on", b.dataset.sc === sc); b.setAttribute("aria-pressed", b.dataset.sc === sc ? "true" : "false"); });
    $("#agStuF").hidden = sc !== "student"; $("#agCampF").hidden = sc !== "campus"; $("#agCourseF").hidden = sc !== "course";
    if (sc === "campus") $("#agCamp").innerHTML = CAMPUSES.filter(c => c.active && (isAdmin() || MYCAMPUS.includes(c.id))).map(c => `<option value="${esc(c.id)}">${esc(c.name)}</option>`).join("");
    if (sc === "student") agStudents();
  }
  $("#agScope").addEventListener("click", e => { const b = e.target.closest("[data-sc]"); if (b) agScope(b.dataset.sc); });
  $("#agStu").addEventListener("focus", agStudents, { once: true });
  $("#aiGrant").addEventListener("click", e => { const b = e.target.closest("[data-agn]"); if (!b) return; AG_N = Math.max(1, Math.min(10, AG_N + +b.dataset.agn)); $("#agN").textContent = AG_N; });
  $("#agGo").addEventListener("click", async () => {
    const args = { p_n: AG_N, p_scope: AG_SC }; let who = "";
    if (AG_SC === "student") {
      const v = $("#agStu").value.trim().toLowerCase(); await agStudents();
      const x = SIR_STU.find(r => r.p.login_id.toLowerCase() === v) || SIR_STU.find(r => r.p.full_name.toLowerCase() === v);
      if (!x) return toast("Pick a student from the list", 1); args.p_student = x.id; who = x.p.full_name;
    } else if (AG_SC === "campus") { args.p_campus = $("#agCamp").value; if (!args.p_campus) return toast("Choose a campus", 1); who = "every student at " + $("#agCamp").selectedOptions[0].textContent; }
    else if (AG_SC === "course") { args.p_course = $("#agCourse").value; who = "every " + $("#agCourse").selectedOptions[0].textContent + " student"; }
    else who = "every student";
    if (AG_SC !== "student" && !(await ask({ title: `Give ${AG_N} practice ${AG_N === 1 ? "check" : "checks"} to ${who}?`, text: "For this month. Each student is told they can send their own practice questions. A careful check costs about Rs 5–10 in the batch.", ok: "Give checks" }))) return;
    const b = $("#agGo"); b.disabled = true;
    const { data, error } = await sb.rpc("ai_grant_checks", args); b.disabled = false;
    if (error || !data || !data.ok) return data && data.reason === "sir_only" ? toast("Only Sir can give checks to a course or everyone", 1) : aiRefused(data || {});
    toast(`${AG_N} ${AG_N === 1 ? "check" : "checks"} given to ${data.students} ${data.students === 1 ? "student" : "students"}`); $("#agStu").value = ""; loadAi();
  });
  $("#aiBudgetF").addEventListener("submit", async e => {
    e.preventDefault();
    const v = Math.max(0, Math.round(+$("#aiBudget").value || 0));
    const { data } = await sb.rpc("ai_admin_set", { p_budget: v }); if (!data || !data.ok) return aiRefused(data);
    toast(v ? `Monthly AI budget: Rs ${v.toLocaleString()}` : "No monthly budget limit"); loadAi();
  });
  /* ---------- Sir checks a student's paper himself: his own total, never the student's ---------- */
  let SIR_STU = null, CAN_UP = false;
  const OWN_TASKS = [["Paper 1 · Qur'an, the Prophet, first community", [["p1q1", "Q1 · Qur'anic passages (themes + importance)", 8], ["p1a", "Q2–5 · part (a)", 10], ["p1b", "Q2–5 · part (b)", 4], ["p1full", "Q2–5 · whole question", 14]]],
    ["Paper 2 · Hadiths, Caliphs, faith and pillars", [["p2q1", "Q1 · Hadiths (teaching + action)", 8], ["p2a", "Q2–5 · part (a)", 10], ["p2b", "Q2–5 · part (b)", 4], ["p2full", "Q2–5 · whole question", 14]]],
    ["", [["other", "Something else", ""]]]];
  function ownShrink(file) {
    return new Promise(res => {
      if (file.type === "application/pdf") return res(file.size <= 9.5e6 ? file : null);
      if (!/^image\//.test(file.type)) return res(null);
      if (/^image\/(jpeg|png|webp)$/.test(file.type) && file.size < 900 * 1024) return res(file);
      const url = URL.createObjectURL(file), img = new Image();
      img.onload = () => {
        const k = Math.min(1, 1600 / Math.max(img.naturalWidth, img.naturalHeight)), c = document.createElement("canvas");
        c.width = Math.round(img.naturalWidth * k); c.height = Math.round(img.naturalHeight * k);
        c.getContext("2d").drawImage(img, 0, 0, c.width, c.height); URL.revokeObjectURL(url);
        c.toBlob(b => res(b), "image/jpeg", .85);
      };
      img.onerror = () => { URL.revokeObjectURL(url); res(null); };
      img.src = url;
    });
  }
  async function sirCheck(pre) {
    if (!CAN_UP) return;
    if (!SIR_STU) {
      const { data } = await sb.from("students").select("id, syllabus, campus_id, p:profiles!students_id_fkey(login_id, full_name, status)").limit(3000);
      /* an assistant only sees students of the campuses they check papers for */
      const mine = isAdmin() ? null : new Set(CAMPUSES.filter(c => MYCAMPUS.includes(c.id) && c.papers_to_assistants).map(c => c.id));
      SIR_STU = (data || []).filter(r => r.p && r.p.status === "active" && (!mine || mine.has(r.campus_id))).sort((x, y) => x.p.full_name.localeCompare(y.p.full_name));
    }
    const b = modal("Check a paper yourself", `
      <form id="ownF" class="own" novalidate>
        <div class="fld"><label for="ownS">Student</label><input id="ownS" list="ownSL" placeholder="Type a name or ID, e.g. MFM-1024" autocomplete="off" value="${esc(pre || "")}"><datalist id="ownSL">${SIR_STU.map(r => `<option value="${esc(r.p.login_id)}">${esc(r.p.full_name)}</option>`).join("")}</datalist><span class="hint" id="ownSN"></span></div>
        <div class="own__seg" role="radiogroup" aria-label="Test or practice"><label class="chk"><input type="radio" name="ownM" value="test" checked>Test</label><label class="chk"><input type="radio" name="ownM" value="practice">Practice</label></div>
        <div class="grid3">
          <div class="fld"><label for="ownT">Task</label><select id="ownT">${OWN_TASKS.map(([g, xs]) => (g ? `<optgroup label="${g}">` : "") + xs.map(([v, t, m]) => `<option value="${v}" data-max="${m}"${v === "p1full" ? " selected" : ""}>${esc(t)}</option>`).join("") + (g ? "</optgroup>" : "")).join("")}</select></div>
          <div class="fld"><label for="ownQn">Question number <small>(optional)</small></label><input id="ownQn" maxlength="40" placeholder="e.g. Q2(b)"></div>
          <div class="fld"><label for="ownMx">Marks</label><input id="ownMx" type="number" inputmode="decimal" min="1" max="100" step="0.5" value="25"></div>
        </div>
        <div class="fld"><label for="ownQ">The question</label><textarea id="ownQ" rows="3" maxlength="6000" placeholder="Paste or type the question"></textarea>
          <label class="chk own__tick"><input type="checkbox" id="ownQP">The question is on the first page I'm adding</label></div>
        <div class="fld"><label for="ownA">The student's answer <small>(type it, or add photos / PDF below)</small></label><textarea id="ownA" rows="5" maxlength="20000"></textarea></div>
        <div class="fld"><label>Pages <small>(photos or PDF, up to 20)</small></label><input id="ownP" type="file" accept="image/jpeg,image/png,image/webp,application/pdf" multiple><span class="hint" id="ownPN"></span></div>
        <div class="own__how" role="radiogroup" aria-label="How carefully">
          <label class="own__opt"><input type="radio" name="ownW" value="standard" checked><span><b>Standard check</b><small>About Rs 0.4 typed, about Rs 1 with photos</small></span></label>
          <label class="own__opt"><input type="radio" name="ownW" value="careful"><span><b>Careful check</b><small>More exact marks and comments · about Rs 10</small></span></label>
          <label class="own__opt"><input type="radio" name="ownW" value="best"><span><b>Best check</b><small>For midterms and mocks · the most exact · about Rs 20</small></span></label>
        </div>
        <label class="chk own__batch"><input type="checkbox" id="ownB" checked>Half price: add it to the next batch (on by default). Untick only if it must be checked straight away at full price.</label>
        <p class="hint">${isAdmin() ? "Charged to your own total" : "Paid from Sir Fazil's total"}, never the student's. The result waits in Papers for you to edit and approve; the student sees nothing until you do.</p>
        <div class="msg msg--bad" id="ownE" hidden></div>
        <button class="btn" type="submit" id="ownGo">Check it</button>
      </form>`);
    const sIn = b.querySelector("#ownS"), sN = b.querySelector("#ownSN"), tSel = b.querySelector("#ownT"), mx = b.querySelector("#ownMx"), files = b.querySelector("#ownP");
    const who = () => { const v = sIn.value.trim().toUpperCase(); return SIR_STU.find(r => r.p.login_id.toUpperCase() === v) || SIR_STU.find(r => r.p.full_name.toUpperCase() === v); };
    const showWho = () => { const r = who(); sN.textContent = r ? `${r.p.full_name} · ${r.syllabus || ""}` : sIn.value.trim() ? "Pick a student from the list" : ""; };
    sIn.addEventListener("input", showWho); showWho();
    tSel.addEventListener("change", () => { const m = tSel.selectedOptions[0].dataset.max; if (m) mx.value = m; });
    files.addEventListener("change", () => { const n = files.files.length; b.querySelector("#ownPN").textContent = n ? `${n} file${n > 1 ? "s" : ""} chosen${n > 20 ? " · only the first 20 are used" : ""}` : ""; });
    setTimeout(() => (pre ? b.querySelector("#ownQ") : sIn).focus(), 80);
    b.querySelector("#ownF").addEventListener("submit", async e => {
      e.preventDefault();
      const err = b.querySelector("#ownE"), go = b.querySelector("#ownGo"), r = who();
      const q = b.querySelector("#ownQ").value.trim(), qp = b.querySelector("#ownQP").checked, ans = b.querySelector("#ownA").value.trim(), list = [...files.files].slice(0, 20), max = +mx.value;
      const bad = !r ? "Pick the student from the list." : !(max >= 1 && max <= 100) ? "Marks must be between 1 and 100."
        : !q && !(qp && list.length) ? "Add the question, or tick that it's on the first page." : !ans && !list.length ? "Add the answer: type it, or add photos or a PDF." : "";
      if (bad) return showErr(err, bad);
      err.hidden = true; go.disabled = true; btnText(go, list.length ? "Uploading…" : "Sending…");
      const paths = [];
      for (let i = 0; i < list.length; i++) {
        const f = await ownShrink(list[i]);
        if (!f) { go.disabled = false; btnText(go, "Check it"); return showErr(err, `${list[i].name} can't be read. Use JPG, PNG or PDF (iPhone photos: share them as JPG).`); }
        const ext = f.type === "application/pdf" ? "pdf" : f.type === "image/png" ? "png" : f.type === "image/webp" ? "webp" : "jpg";
        const path = `${r.id}/sir-${Date.now()}-${i + 1}.${ext}`;
        const { error } = await sb.storage.from("papers").upload(path, f, { contentType: f.type || "image/jpeg", upsert: false });
        if (error) { go.disabled = false; btnText(go, "Check it"); return showErr(err, "Couldn't upload " + list[i].name + ". Check your internet and try again."); }
        paths.push(path);
      }
      const want = b.querySelector("input[name=ownW]:checked").value, mode = b.querySelector("input[name=ownM]:checked").value;
      const { data, error } = await sb.rpc("sir_check", { p: { student: r.id, mode, want, task: tSel.value, paper: tSel.selectedOptions[0].textContent, question_no: b.querySelector("#ownQn").value.trim(),
        max, question: q, question_in_pages: qp && paths.length > 0, answer: ans, pages: paths, batch: b.querySelector("#ownB").checked } });
      go.disabled = false; btnText(go, "Check it");
      if (error || !data || !data.ok) {
        const why = data && data.reason;
        return showErr(err, why === "budget" ? (isAdmin() ? "This month's AI budget is used up. Raise it in Insights first." : "This month's AI budget is used up. Ask Sir Fazil to raise it.") : why === "not_allowed" ? "That student isn't on a campus you check papers for." : why === "slow_down" ? "That's 60 of your own checks today. Try again tomorrow."
          : why === "no_student" ? "That student wasn't found." : error && /question_missing/.test(error.message) ? "Add the question, or tick that it's on the first page." : "Couldn't send it. Try again.");
      }
      const inBatch = b.querySelector("#ownB").checked;
      if (inBatch) { if (!isAdmin()) { toast(`${r.p.full_name.split(" ")[0]}'s paper is in the next 2-hourly batch. It comes back to you in Papers.`); b.querySelector("#ownA").value = ""; files.value = ""; b.querySelector("#ownPN").textContent = ""; sIn.value = ""; showWho(); sIn.focus(); return; }
        toast(`${r.p.full_name.split(" ")[0]}'s paper is in the next 2-hourly batch. Add the next one.`);
        b.querySelector("#ownA").value = ""; files.value = ""; b.querySelector("#ownPN").textContent = ""; sIn.value = ""; showWho(); sIn.focus(); loadBatch(); return; }
      closeModal(); toast(`Checking ${r.p.full_name.split(" ")[0]}'s paper. It lands in Papers in about a minute.`);
      setTimeout(() => { if (document.body.dataset.tab === "papers") LOAD.papers(); else if (document.body.dataset.tab === "insights") loadAi(); }, 45000);
    });
  }
  $("#pOwn").addEventListener("click", () => sirCheck());
  /* ---------- Part 2: every student test waits for the campus TA, runs in the next batch, comes back to the TA,
     and goes to students only when the TA releases the batch: Pending → Approved → AI Checked → Released ---------- */
  let GATE = null;
  async function loadGate() {
    const card = $("#gateCard"); if (!card) return;
    const [{ data }] = await Promise.all([sb.rpc("gate_list", { p_campus: $("#pCampus").value || null }), loadSched()]);
    GATE = data && data.ok ? data : null;
    card.hidden = !GATE; if (!GATE) return;
    const nb = GATE.next_batch ? hhmm(GATE.next_batch) : "the next batch";
    $("#gateSteps").innerHTML = [["pending", GATE.pending, "Pending", "waiting for you", "awaiting_ta"], ["approved", GATE.approved, "Approved", "checked at " + nb, ""],
      ["checked", GATE.checked, "AI Checked", "for you to review", "review"], ["ready", GATE.ready, "Ready", "approved, not released", "ready"]]
      .map(([k, n, t, s, f]) => `<button type="button" class="gate-step gate-step--${k}${n ? " gate-step--on" : ""}"${f ? ` data-gf="${f}"` : " disabled"}><b>${n}</b><span>${t}</span><small>${s}</small></button>`).join('<i class="gate-ar" aria-hidden="true">›</i>');
    $("#gateRel").hidden = !GATE.ready; btnText($("#gateRel"), `Release batch (${GATE.ready})`);
    const rows = GATE.rows || [];
    $("#gateList").innerHTML = !rows.length ? `<div class="empty">No tests waiting for approval.${GATE.released_7d ? ` ${GATE.released_7d} released this week.` : ""}</div>` : `
      <div class="gate-bar"><label class="chk"><input type="checkbox" id="gateAll"> All ${rows.length}</label>
        <button class="mini mini--ok" type="button" id="gateGo" disabled>Approve – check in next batch</button></div>
      ${rows.map(r => `<div class="row gate-row" data-g="${r.id}"><label class="chk"><input type="checkbox" value="${r.id}" aria-label="Choose ${esc(r.name)}"></label>
        <div class="row__m"><b>${esc(r.name)} <span class="hint mono">${esc(r.login_id)}</span></b><span>${esc(r.paper || "Test")}${r.max_marks ? " · " + esc(r.max_marks) + " marks" : ""} · ${esc(campusName(r.campus_id))} · ${r.typed ? "typed" : r.pages + (r.pages === 1 ? " page" : " pages")} · ${ago(r.at)}</span></div>
        <div class="row__a"><button class="mini" type="button" data-gview>Open</button><button class="mini" type="button" data-gb>Send back</button></div>
        ${r.pages ? `<div class="pv gate-pics" data-gpics="${r.id}" data-mode="thumbs"></div>` : ""}</div>`).join("")}`;
    const ids = rows.filter(r => r.pages).map(r => r.id);
    if (ids.length) {
      const { data: im } = await sb.from("submissions").select("id, image_paths").in("id", ids);
      (im || []).forEach(x => { const b = $(`#gateList [data-gpics="${x.id}"]`); if (b && x.image_paths && x.image_paths.length) { b.dataset.imgs = JSON.stringify(x.image_paths); paperImgs(b); } });
    }
  }
  const gateSel = () => $$("#gateList .gate-row input:checked").map(i => i.value);
  async function gateApprove(ids) {
    if (!ids.length) return;
    const { data } = await sb.rpc("gate_approve", { p_ids: ids });
    if (!data || !data.ok) return toast(data && data.reason === "ai_off" ? "The AI checker is paused. Turn it on in Analytics first." : "Couldn't approve them", 1);
    toast(`${data.n} ${data.n === 1 ? "test" : "tests"} approved: checked in the ${data.next_batch ? hhmm(data.next_batch) : "next"} batch. The marks come back to you.`);
    LOAD.papers();
  }
  async function gateBack(id, name) {
    const b = modal("Send this test back", `<form id="gbF" novalidate><p class="hint">${esc(name)} gets this month's test back and sees your reason. Use it for a photo of the question paper, the wrong student, unreadable pages, or a practice answer sent as a test.</p>
      <div class="fld"><label for="gbR">Reason for the student</label><input id="gbR" maxlength="400" placeholder="e.g. These pages are blurred. Take the photos again in good light."></div>
      <div class="msg msg--bad" id="gbE" hidden></div><button class="btn" type="submit">Send it back</button></form>`);
    setTimeout(() => b.querySelector("#gbR").focus(), 60);
    b.querySelector("#gbF").addEventListener("submit", async e => {
      e.preventDefault(); const why = b.querySelector("#gbR").value.trim();
      if (why.length < 5) return showErr(b.querySelector("#gbE"), "Write the reason, so the student knows what to fix.");
      const { data } = await sb.rpc("gate_return", { p_id: id, p_reason: why });
      if (!data || !data.ok) return showErr(b.querySelector("#gbE"), "Couldn't send it back. Someone may have approved it already.");
      closeModal(); toast("Sent back. The student has this month's test again."); LOAD.papers();
    });
  }
  $("#gateCard").addEventListener("change", e => {
    if (e.target.id === "gateAll") $$("#gateList .gate-row input").forEach(i => { i.checked = e.target.checked; });
    const n = gateSel().length, go = $("#gateGo"); if (go) { go.disabled = !n; btnText(go, n ? `Approve ${n} – check in next batch` : "Approve – check in next batch"); }
  });
  $("#gateCard").addEventListener("click", async e => {
    const f = e.target.closest("[data-gf]"); if (f) { $("#pStatus").value = f.dataset.gf; return LOAD.papers(); }
    if (e.target.closest("#gateGo")) return gateApprove(gateSel());
    const row = e.target.closest("[data-g]");
    if (row && e.target.closest("[data-gb]")) { const r = (GATE.rows || []).find(x => x.id === row.dataset.g); return gateBack(row.dataset.g, r ? r.name : "this student"); }
    if (row && e.target.closest("[data-gview]")) { $("#pStatus").value = "awaiting_ta"; await LOAD.papers(); const c = $(`#pHost [data-p="${row.dataset.g}"]`); if (c) c.scrollIntoView({ block: "start", behavior: "smooth" }); return; }
    if (e.target.closest("#gateRel")) {
      if (!(await ask({ title: `Release ${GATE.ready} ${GATE.ready === 1 ? "test" : "tests"} to students?`, text: "Each student (and their parents) gets their marks and a notification now.", ok: "Release them" }))) return;
      const { data } = await sb.rpc("gate_release", { p_campus: $("#pCampus").value || null });
      if (!data || !data.ok) return toast("Couldn't release them", 1);
      toast(`${data.n} ${data.n === 1 ? "test" : "tests"} released to students`); LOAD.papers(); loadStats();
    }
  });

  /* ---------- TAs recheck AI-checked papers Sir sends them, then send them to students together ---------- */
  let TA = [], TA_NAME = {};
  async function loadTa() {
    const { data } = await sb.rpc("ta_overview"); TA = Array.isArray(data) ? data : []; TA_NAME = Object.fromEntries(TA.map(t => [t.id, t.name]));
    const card = $("#taCard"), me = TA.find(t => t.id === ME.id);
    card.hidden = !(isAdmin() ? TA.length : me);
    if (card.hidden) return;
    if (!isAdmin()) {
      $("#taT").textContent = "Papers Sir Fazil sent you";
      $("#taS").textContent = "They're already checked by the AI. Open them (Papers, Sent to me), change anything that's wrong and approve. Approved papers wait here; send them to the students together when you've finished.";
      $("#taList").innerHTML = `<div class="ta-me"><div class="stats">${[[me.todo, "To recheck"], [me.ready, "Rechecked, waiting to send"], [me.sent, "Sent in the last 30 days"]].map(([v, l]) => `<div class="stat"><b>${v}</b><span>${l}</span></div>`).join("")}</div>
        <div class="row__a">${me.todo ? `<button class="mini mini--on" type="button" data-tago>Open my papers</button>` : ""}${me.ready ? `<button class="mini mini--ok" type="button" data-tarel="${me.id}">Send ${me.ready} rechecked ${me.ready === 1 ? "paper" : "papers"} to students</button>` : ""}</div></div>`;
      return;
    }
    $("#taList").innerHTML = `<div class="ai-kinds"><div class="ai-k ai-k--h"><span>TA</span><span>To recheck</span><span>Ready to send</span><span>Sent (30 days)</span><span>Marks changed</span></div>${TA.map(t => `
      <div class="ai-k" data-ta="${t.id}"><span>${esc(t.name)}<small>${esc(t.login_id)}</small><span class="row__a">${t.todo ? `<button class="mini" type="button" data-taback>Take back ${t.todo}</button>` : ""}${t.ready ? `<button class="mini mini--ok" type="button" data-tarel="${t.id}">Send their ${t.ready} to students</button>` : ""}</span></span><span>${t.todo}</span><b>${t.ready}</b><span>${t.sent}</span><span>${t.sent ? `${t.changed} of ${t.sent}` : "–"}</span></div>`).join("")}</div>`;
  }
  $("#taCard").addEventListener("click", async e => {
    if (e.target.closest("[data-tago]")) { $("#pStatus").value = "mine"; pgTab("papers", "approve"); return LOAD.papers(); }
    const rel = e.target.closest("[data-tarel]");
    if (rel) {
      const t = TA.find(x => x.id === rel.dataset.tarel);
      if (!(await ask({ title: `Send ${t.ready} rechecked ${t.ready === 1 ? "paper" : "papers"} to students?`, text: "Each student (and their parents, for tests) gets their marks and a notification now.", ok: "Send them" }))) return;
      const { data } = await sb.rpc("ta_release", { p_ta: t.id }); if (!data || !data.ok) return toast("Couldn't send them", 1);
      toast(`${data.n} ${data.n === 1 ? "paper" : "papers"} sent to students`); return LOAD.papers();
    }
    const back = e.target.closest("[data-taback]");
    if (back) { const id = back.closest("[data-ta]").dataset.ta, t = TA.find(x => x.id === id);
      if (!(await ask({ title: `Take back ${t.todo} papers from ${t.name}?`, text: "Only the ones they haven't rechecked yet. They come back to your own list.", ok: "Take them back" }))) return;
      const { data } = await sb.rpc("papers_unassign", { p_ta: id }); if (!data || !data.ok) return toast("Couldn't take them back", 1);
      toast(`${data.n} papers back with you`); return LOAD.papers(); }
  });
  $("#taSend").addEventListener("click", async () => {
    if (!TA.length) return toast("Add a TA under Assistants first", 1);
    const b = modal("Send papers to a TA", `
      <form id="taF" class="own" novalidate>
        <div class="grid2"><div class="fld"><label for="taW">TA</label><select id="taW">${TA.map(t => `<option value="${t.id}">${esc(t.name)} (${esc(t.login_id)}) · ${t.todo} to recheck now</option>`).join("")}</select></div>
          <div class="fld"><label for="taM">Which papers</label><select id="taM"><option value="">All AI-checked papers waiting for approval</option><option value="test">Tests only</option>${MK.map(m => `<option value="mock:${m.id}">Mock: ${esc(m.title)}</option>`).join("")}</select></div></div>
        <div class="grid2"><div class="fld"><label for="taC">Campus</label><select id="taC"><option value="">Every campus</option>${CAMPUSES.filter(c => c.kind !== "crash").map(c => `<option value="${c.id}">${esc(c.name)}</option>`).join("")}</select></div>
          <div class="fld"><label for="taN">How many</label><select id="taN"><option value="">All of them</option><option value="5">5 at random</option><option value="10" selected>10 at random</option><option value="20">20 at random</option><option value="30">30 at random</option><option value="custom">Another number…</option></select><input id="taNc" type="number" min="1" max="500" placeholder="Number" hidden></div></div>
        <p class="hint" id="taAv">Counting…</p>
        <p class="hint">Only papers the AI has already checked and that nobody has approved. When the TA approves one, it waits; they send their papers to the students together.</p>
        <div class="msg msg--bad" id="taE" hidden></div>
        <button class="btn" type="submit" id="taGo">Send to the TA</button>
      </form>`);
    const sel = () => { const m = b.querySelector("#taM").value; return { mock: m.startsWith("mock:") ? m.slice(5) : "", mode: m === "test" ? "test" : "any", campus: b.querySelector("#taC").value }; };
    const count = async () => { const { data } = await sb.rpc("papers_assignable", { p: sel() }); b.querySelector("#taAv").textContent = `${data || 0} ${data === 1 ? "paper fits" : "papers fit"} this choice.`; };
    ["#taM", "#taC"].forEach(id => b.querySelector(id).addEventListener("change", count)); count();
    b.querySelector("#taN").addEventListener("change", e => { b.querySelector("#taNc").hidden = e.target.value !== "custom"; });
    b.querySelector("#taF").addEventListener("submit", async e => {
      e.preventDefault();
      const nv = b.querySelector("#taN").value, n = nv === "custom" ? +b.querySelector("#taNc").value : nv ? +nv : null;
      if (nv === "custom" && !(n >= 1)) return showErr(b.querySelector("#taE"), "Enter how many papers to send.");
      const { data } = await sb.rpc("papers_assign", { p: { ...sel(), ta: b.querySelector("#taW").value, count: n } });
      if (!data || !data.ok) return showErr(b.querySelector("#taE"), "Couldn't send them. Try again.");
      if (!data.n) return showErr(b.querySelector("#taE"), "No papers fit this choice right now.");
      closeModal(); toast(`${data.n} ${data.n === 1 ? "paper" : "papers"} sent to ${b.querySelector("#taW").selectedOptions[0].textContent.split(" (")[0]}. They've been told.`); LOAD.papers();
    });
  });

  /* ---------- mocks Sir opens for a campus: students upload, the AI he chose checks, he approves ---------- */
  let MK = [];
  const MODEL_N = { standard: "Standard AI", careful: "Careful AI", best: "Best AI" };
  async function loadMocks() {
    if (!isAdmin()) return;
    const { data } = await sb.rpc("mocks_admin"); if (!data || !data.ok) return; MK = data.list || []; drawMocks();
    const sel = $("#pMock"); if (sel) { const v = sel.value; sel.innerHTML = `<option value="">Every paper</option>` + MK.map(m => `<option value="${m.id}">Mock: ${esc(m.title)}</option>`).join(""); sel.value = v; }
  }
  function drawMocks() {
    $("#mkList").innerHTML = MK.length ? MK.map(m => {
      const pct = m.students ? Math.round(m.sent / m.students * 100) : 0;
      return `<div class="mk" data-mk="${m.id}">
        <div class="mk__h"><b>${esc(m.title)}</b><span class="pill ${m.open ? "pill--on" : ""}">${m.open ? "Open" : "Closed"}</span><span class="hint">${esc(m.campus)} · careful AI · ${m.collect ? "collected, then checked together" : "checked each night"}${m.hold ? " · marks held" : ""}${m.closes ? ` · closes ${new Date(new Date(m.closes) - 1).toLocaleDateString("en-GB", { day: "numeric", month: "short" })}` : ""}</span></div>
        <div class="hbar"><span class="hbar__n">Sent<small>${m.sent} of ${m.students} students</small></span><span class="hbar__t"><i style="width:${pct}%"></i></span><span class="hbar__v"><b>${pct}%</b></span></div>
        <p class="hint">${m.waiting ? `<b>${m.waiting} waiting to be checked</b> · ` : ""}${m.checking ? `${m.checking} being checked · ` : ""}${m.to_approve ? `<b>${m.to_approve} to approve</b> · ` : ""}${m.held ? `${m.held} approved and held · ` : ""}${m.approved ? `${m.approved} released · ` : ""}${m.avg != null ? `average ${m.avg}% · ` : ""}AI cost ${rs(+m.cost_rs || 0)}</p>
        ${m.collect ? `<ol class="mk-steps">
          <li class="${m.checked_at ? "done" : m.waiting ? "now" : ""}"><b>Check all</b><span>${m.waiting ? `${m.waiting} ${m.waiting === 1 ? "paper is" : "papers are"} waiting. They're checked together by the careful AI at half price, about ${rs(m.waiting * 9)}.` : m.checked_at ? `Done ${ago(m.checked_at)}.` : "Waiting for students to upload."}</span>${m.waiting ? `<button class="mini mini--on" type="button" data-mka>Check all ${m.waiting} now</button>` : ""}</li>
          <li class="${m.reviewed >= 1 ? "done" : m.to_approve ? "now" : ""}"><b>Approve the first ones yourself</b><span>Open about 10 in Papers, fix any marks or comments the AI got wrong, and approve them. ${m.reviewed ? `${m.reviewed} approved so far, ${m.changed} changed.` : ""}</span>${m.to_approve ? `<button class="mini" type="button" data-mkp>See its papers</button>` : ""}</li>
          <li class="${m.guidance ? "done" : m.reviewed ? "now" : ""}"><b>Notes for the rest</b><span>Tell the checker how you want the rest marked, or let the AI write the notes from your corrections.</span>
            <div class="fld"><label class="sr-only" for="mkG${m.id}">Your notes for the rest of this mock</label><textarea id="mkG${m.id}" rows="4" maxlength="3000" data-mkg placeholder="e.g. Most students only used one text: keep Reading at Level 3 or below unless both texts are used.">${esc(m.guidance || m.guidance_ai || "")}</textarea></div>
            ${!m.guidance && m.guidance_ai ? `<span class="hint">Written by the AI from your corrections ${ago(m.guidance_ai_at)}. Edit it if you like, then save.</span>` : ""}
            <span class="row__a"><button class="mini" type="button" data-mkn${m.reviewed >= 2 ? "" : " disabled title=\"Approve at least 2 papers first\""}>Write notes from my corrections</button><button class="mini mini--on" type="button" data-mks>Save notes</button></span></li>
          <li class="${m.rechecked_at ? "done" : m.guidance && m.to_approve ? "now" : ""}"><b>Recheck the rest with your notes</b><span>${m.to_approve ? `${m.to_approve} ${m.to_approve === 1 ? "paper you haven't" : "papers you haven't"} approved yet get checked again with your notes, about ${rs(m.to_approve * 9)}. Papers you approved stay as they are.` : "Nothing left to recheck."}${m.rechecked_at ? ` Last done ${ago(m.rechecked_at)}.` : ""}</span>${m.to_approve ? `<button class="mini mini--pro" type="button" data-mkrr${m.guidance ? "" : " disabled title=\"Save your notes first\""}>Recheck ${m.to_approve} with my notes</button>` : ""}</li>
          <li class="${m.held === 0 && m.approved ? "done" : m.held ? "now" : ""}"><b>Approve the rest, then release</b><span>${m.hold ? "Marks stay hidden until you release the whole mock." : "Each student sees their marks as you approve them."}</span></li>
        </ol>` : ""}
        <div class="row__a">${!m.collect && (m.to_approve || m.held || m.approved) ? `<button class="mini mini--on" type="button" data-mkp>See its papers</button>` : ""}${m.held ? `<button class="mini mini--ok" type="button" data-mkr>Release ${m.held} ${m.held === 1 ? "mark" : "marks"}</button>` : ""}<button class="mini" type="button" data-mkc>${m.open ? "Close it" : "Open it again"}</button></div>
      </div>`; }).join("") : `<div class="empty">No mocks yet. Press "Open a mock" to start one.</div>`;
  }
  $("#mkList").addEventListener("click", async e => {
    const row = e.target.closest("[data-mk]"); if (!row) return; const m = MK.find(x => x.id === row.dataset.mk); if (!m) return;
    if (e.target.closest("[data-mkp]")) { $("#pMock").value = m.id; $("#pStatus").value = "all"; pgTab("papers", "approve"); LOAD.papers(); $("#pHost").scrollIntoView({ block: "start", behavior: "smooth" }); return; }
    if (e.target.closest("[data-mkr]")) {
      if (!(await ask({ title: `Release ${m.title} marks?`, text: `${m.held} ${m.held === 1 ? "student and their parents get" : "students and their parents get"} their marks and a notification now.`, ok: "Release" }))) return;
      const { data } = await sb.rpc("mock_release", { p_mock: m.id }); if (!data || !data.ok) return toast("Couldn't release them", 1);
      toast(`${data.n} ${data.n === 1 ? "mark" : "marks"} released`); return loadMocks();
    }
    if (e.target.closest("[data-mka]")) {
      if (!(await ask({ title: `Check all ${m.waiting} papers of ${m.title}?`, text: `They're checked together by the careful AI at half price, about ${rs(m.waiting * 9)} from your total. Results usually come back within the hour.`, ok: "Check all" }))) return;
      const { data } = await sb.rpc("mock_check_all", { p_mock: m.id });
      if (!data || !data.ok) return toast(data && data.reason === "budget" ? `Not enough left in this month's AI budget (need about ${rs(data.need)}, ${rs(data.left)} left). Raise it under Analytics.` : "Couldn't send them", 1);
      toast(`${data.n} papers sent for checking`); return loadMocks();
    }
    if (e.target.closest("[data-mks]")) {
      const g = $("[data-mkg]", row).value.trim();
      const { data } = await sb.rpc("mock_save", { p: { id: m.id, guidance: g } }); if (!data || !data.ok) return toast("Couldn't save the notes", 1);
      toast(g ? "Notes saved. Every paper of this mock checked from now on follows them." : "Notes cleared"); return loadMocks();
    }
    if (e.target.closest("[data-mkn]")) {
      const { data } = await sb.rpc("mock_notes_from_fixes", { p_mock: m.id });
      if (!data || !data.ok) return toast(data && data.reason === "few" ? "Approve at least 2 papers of this mock first" : "Couldn't start it", 1);
      toast("Writing notes from your corrections. They appear here in about half a minute.");
      return setTimeout(loadMocks, 25000);
    }
    if (e.target.closest("[data-mkrr]")) {
      if (!(await ask({ title: `Recheck ${m.to_approve} papers with your notes?`, text: `Every paper of ${m.title} you haven't approved yet is checked again by the careful AI with your notes, about ${rs(m.to_approve * 9)} from your total. Papers you've approved stay as they are; the first result of each is kept so you can compare.`, ok: "Recheck them" }))) return;
      const { data } = await sb.rpc("mock_recheck_rest", { p_mock: m.id });
      if (!data || !data.ok) return toast(data && data.reason === "no_notes" ? "Save your notes first" : data && data.reason === "budget" ? `Not enough left in this month's AI budget (need about ${rs(data.need)}).` : "Couldn't send them", 1);
      toast(`${data.n} papers sent to be rechecked with your notes`); return loadMocks();
    }
    if (e.target.closest("[data-mkc]")) {
      const { data } = await sb.rpc("mock_save", { p: m.open ? { id: m.id, closed: true } : { id: m.id, closed: false, closes: "" } }); if (!data || !data.ok) return toast("Couldn't change it", 1);
      toast(m.open ? "Closed. Students can't upload it any more." : "Open again, with no closing date."); return loadMocks();
    }
  });
  $("#mkNew").addEventListener("click", () => {
    const tomorrow = new Date(Date.now() + 7 * 864e5).toISOString().slice(0, 10);
    const b = modal("Open a mock", `
      <form id="mkF" class="own" novalidate>
        <div class="grid2"><div class="fld"><label for="mkT">Title</label><input id="mkT" maxlength="120" placeholder="e.g. November mock: Paper 1"></div>
          <div class="fld"><label for="mkC">For</label><select id="mkC"><option value="">Every campus</option>${CAMPUSES.filter(c => c.kind !== "crash").map(c => `<option value="${c.id}">${esc(c.name)}</option>`).join("")}</select></div></div>
        <div class="grid3">
          <div class="fld"><label for="mkK">Task</label><select id="mkK">${OWN_TASKS.map(([g, xs]) => (g ? `<optgroup label="${g}">` : "") + xs.map(([v, t, mx]) => `<option value="${v}" data-max="${mx}"${v === "p1full" ? " selected" : ""}>${esc(t)}</option>`).join("") + (g ? "</optgroup>" : "")).join("")}</select></div>
          <div class="fld"><label for="mkM">Marks</label><input id="mkM" type="number" min="1" max="100" step="0.5" value="25"></div>
          <div class="fld"><label for="mkD">Students upload by</label><input id="mkD" type="date" value="${tomorrow}"></div>
        </div>
        <div class="fld"><label for="mkQ">The question</label><textarea id="mkQ" rows="4" maxlength="6000" placeholder="Paste the question exactly as students see it"></textarea></div>
        <div class="own__how" role="radiogroup" aria-label="When the papers are checked">
          <label class="own__opt"><input type="radio" name="mkWhen" value="collect" checked><span><b>Collect them all, then I press "Check all"</b><small>Best for mocks: check every paper together, approve the first ones, then recheck the rest with your notes</small></span></label>
          <label class="own__opt"><input type="radio" name="mkWhen" value="each"><span><b>Check each paper as it comes in</b><small>In the next 2-hourly batch</small></span></label>
        </div>
        <p class="hint">Mocks are always checked by the careful AI in the half-price batch: about Rs 5.5 a paper plus Rs 0.75 a photo page.</p>
        <label class="chk"><input type="checkbox" id="mkH" checked>Hold the marks until I release the whole mock (untick to send each one when you approve it)</label>
        <label class="chk"><input type="checkbox" id="mkN" checked>Tell the students now (notification)</label>
        <p class="hint">Paid from your own total, never the students' checks. Every paper waits in Papers for you to approve.</p>
        <div class="msg msg--bad" id="mkE" hidden></div>
        <button class="btn" type="submit" id="mkGo">Open the mock</button>
      </form>`);
    const k = b.querySelector("#mkK"), mx = b.querySelector("#mkM"); k.addEventListener("change", () => { const v = k.selectedOptions[0].dataset.max; if (v) mx.value = v; });
    b.querySelector("#mkF").addEventListener("submit", async e => {
      e.preventDefault();
      const err = b.querySelector("#mkE"), title = b.querySelector("#mkT").value.trim(), q = b.querySelector("#mkQ").value.trim(), max = +mx.value;
      const bad = title.length < 2 ? "Give the mock a title." : !(max >= 1 && max <= 100) ? "Marks must be between 1 and 100." : !q ? "Add the question." : "";
      if (bad) return showErr(err, bad);
      const { data } = await sb.rpc("mock_save", { p: { title, campus: b.querySelector("#mkC").value, task: k.value, max, question: q,
        collect: b.querySelector("input[name=mkWhen]:checked").value === "collect", hold: b.querySelector("#mkH").checked, notify: b.querySelector("#mkN").checked, closes: b.querySelector("#mkD").value } });
      if (!data || !data.ok) return showErr(err, "Couldn't open it. Try again.");
      closeModal(); toast(`Mock open${data.told ? `. ${data.told} ${data.told === 1 ? "student was" : "students were"} told.` : "."}`); loadMocks();
    });
  });

  /* ---------- a whole class at once: each file is named with the student's ID (MFM-1024.pdf, or MFM-1024-1.jpg,
     MFM-1024-2.jpg for several pages); every student's paper goes into the half-price batch together ---------- */
  async function sirClass() {
    if (!CAN_UP) return;
    if (!SIR_STU) {
      const { data } = await sb.from("students").select("id, syllabus, campus_id, p:profiles!students_id_fkey(login_id, full_name, status)").limit(3000);
      /* an assistant only sees students of the campuses they check papers for */
      const mine = isAdmin() ? null : new Set(CAMPUSES.filter(c => MYCAMPUS.includes(c.id) && c.papers_to_assistants).map(c => c.id));
      SIR_STU = (data || []).filter(r => r.p && r.p.status === "active" && (!mine || mine.has(r.campus_id))).sort((x, y) => x.p.full_name.localeCompare(y.p.full_name));
    }
    const b = modal("Check a whole class", `
      <form id="clsF" class="own" novalidate>
        <p class="hint">Scan or photograph each student's answer and name each file with their student ID: <b>MFM-1024.pdf</b>, or <b>MFM-1024-1.jpg</b>, <b>MFM-1024-2.jpg</b> for several pages. Every paper gets the same question, task and marks.</p>
        <div class="own__seg" role="radiogroup" aria-label="Test or practice"><label class="chk"><input type="radio" name="clsM" value="test" checked>Test or mock</label><label class="chk"><input type="radio" name="clsM" value="practice">Practice</label></div>
        <div class="grid3">
          <div class="fld"><label for="clsT">Task</label><select id="clsT">${OWN_TASKS.map(([g, xs]) => (g ? `<optgroup label="${g}">` : "") + xs.map(([v, t, m]) => `<option value="${v}" data-max="${m}"${v === "p1full" ? " selected" : ""}>${esc(t)}</option>`).join("") + (g ? "</optgroup>" : "")).join("")}</select></div>
          <div class="fld"><label for="clsQn">Paper name <small>(optional)</small></label><input id="clsQn" maxlength="60" placeholder="e.g. November mock"></div>
          <div class="fld"><label for="clsMx">Marks</label><input id="clsMx" type="number" inputmode="decimal" min="1" max="100" step="0.5" value="25"></div>
        </div>
        <div class="fld"><label for="clsQ">The question</label><textarea id="clsQ" rows="3" maxlength="6000" placeholder="Paste or type the question"></textarea>
          <label class="chk own__tick"><input type="checkbox" id="clsQP">The question is on the first page of every file</label></div>
        <div class="fld"><label>Papers <small>(photos or PDFs, named by student ID)</small></label><input id="clsP" type="file" accept="image/jpeg,image/png,image/webp,application/pdf" multiple></div>
        <div id="clsList"></div>
        <div class="own__how" role="radiogroup" aria-label="How carefully">
          <label class="own__opt"><input type="radio" name="clsW" value="standard"><span><b>Standard</b><small>About Rs 0.4 a paper in the batch, plus Rs 0.04 a page</small></span></label>
          <label class="own__opt"><input type="radio" name="clsW" value="careful" checked><span><b>Careful</b><small>About Rs 5.5 a paper in the batch, plus Rs 0.75 a page</small></span></label>
          <label class="own__opt"><input type="radio" name="clsW" value="best"><span><b>Best</b><small>Second opinion · about Rs 11 a paper in the batch, plus Rs 1.5 a page</small></span></label>
        </div>
        <label class="chk"><input type="checkbox" id="clsB" checked>Half price: check them all together as soon as they're sent (usually back within the hour). Untick to check each one straight away at full price.</label>
        ${isAdmin() ? `<label class="chk"><input type="checkbox" id="clsH" checked>Keep the marks until I send the whole class (untick to send each one as I approve it)</label>` : `<p class="hint"><b>The papers come back to you.</b> Approve each one, then send the class its marks together from <b>Class tests</b>: now, or at a time you set.</p>`}
        <p class="hint">${isAdmin() ? "Charged to your own total" : "Paid from Sir Fazil's total"}, never the students'. Every paper waits in Papers for you to review and approve.</p>
        <div class="msg msg--bad" id="clsE" hidden></div>
        <button class="btn" type="submit" id="clsGo" disabled>Choose the papers first</button>
      </form>`);
    const files = b.querySelector("#clsP"), tSel = b.querySelector("#clsT"), mx = b.querySelector("#clsMx"), go = b.querySelector("#clsGo");
    let groups = [];
    tSel.addEventListener("change", () => { const m = tSel.selectedOptions[0].dataset.max; if (m) mx.value = m; });
    files.addEventListener("change", () => {
      const by = new Map(), bad = [];
      [...files.files].forEach(f => {
        const m = f.name.match(/MFM-?(\d+)(?:[-_ ](\d+))?/i);
        if (!m) return bad.push([f.name, "no student ID in the name"]);
        const id = "MFM-" + m[1], st = SIR_STU.find(r => r.p.login_id.toUpperCase() === id);
        if (!st) return bad.push([f.name, id + " isn't an active student"]);
        if (!by.has(st.id)) by.set(st.id, { st, pages: [] });
        by.get(st.id).pages.push({ f, n: m[2] ? +m[2] : 0 });
      });
      groups = [...by.values()].map(g => (g.pages.sort((a, b) => a.n - b.n || a.f.name.localeCompare(b.f.name)), g)).sort((a, b) => a.st.p.full_name.localeCompare(b.st.p.full_name));
      const over = groups.filter(g => g.pages.length > 20);
      b.querySelector("#clsList").innerHTML = `<div class="cls-l">${groups.map(g => `<div class="cls-r${g.pages.length > 20 ? " bad" : ""}"><b>${esc(g.st.p.full_name)}</b><span class="mono">${esc(g.st.p.login_id)}</span><span>${g.pages.length} ${g.pages.length === 1 ? "file" : "files"}${g.pages.length > 20 ? " · more than 20, only the first 20 are used" : ""}</span><span class="cls-s" data-cls="${g.st.id}"></span></div>`).join("")}
        ${bad.map(([n, w]) => `<div class="cls-r bad"><b>${esc(n)}</b><span>${esc(w)}</span><span>skipped</span></div>`).join("")}</div>`;
      go.disabled = !groups.length; btnText(go, groups.length ? `Check ${groups.length} ${groups.length === 1 ? "paper" : "papers"}` : "Choose the papers first");
      if (over.length) toast(`${over.length} ${over.length === 1 ? "student has" : "students have"} more than 20 files`, 1);
    });
    b.querySelector("#clsF").addEventListener("submit", async e => {
      e.preventDefault();
      const err = b.querySelector("#clsE"), q = b.querySelector("#clsQ").value.trim(), qp = b.querySelector("#clsQP").checked, max = +mx.value;
      const bad = !groups.length ? "Choose the papers first." : !(max >= 1 && max <= 100) ? "Marks must be between 1 and 100." : !q && !qp ? "Add the question, or tick that it's on the first page of every file." : "";
      if (bad) return showErr(err, bad);
      err.hidden = true; go.disabled = true;
      const want = b.querySelector("input[name=clsW]:checked").value, mode = b.querySelector("input[name=clsM]:checked").value, batch = b.querySelector("#clsB").checked;
      const name = b.querySelector("#clsQn").value.trim(), paper = (name ? name + " · " : "") + tSel.selectedOptions[0].textContent;
      const { data: cg } = await sb.rpc("class_new", { p: { name: paper, task: tSel.value, max, mode, hold: isAdmin() ? b.querySelector("#clsH").checked : true } });
      if (!cg || !cg.ok) { go.disabled = false; return showErr(err, cg && cg.reason === "slow_down" ? "That's 40 classes today. Try again tomorrow." : "Couldn't start the class. Try again."); }
      let ok = 0, failed = 0;
      for (let k = 0; k < groups.length; k++) {
        const g = groups[k], cell = b.querySelector(`[data-cls="${g.st.id}"]`); btnText(go, `Sending ${k + 1} of ${groups.length}…`); cell.textContent = "uploading…";
        const paths = []; let fail = "";
        for (let i = 0; i < Math.min(20, g.pages.length); i++) {
          const f = await ownShrink(g.pages[i].f); if (!f) { fail = "a file can't be read"; break; }
          const ext = f.type === "application/pdf" ? "pdf" : f.type === "image/png" ? "png" : f.type === "image/webp" ? "webp" : "jpg";
          const path = `${g.st.id}/sir-${Date.now()}-${i + 1}.${ext}`;
          const { error } = await sb.storage.from("papers").upload(path, f, { contentType: f.type || "image/jpeg", upsert: false });
          if (error) { fail = "upload failed"; break; } paths.push(path);
        }
        if (!fail) {
          const { data, error } = await sb.rpc("sir_check", { p: { student: g.st.id, mode, want, task: tSel.value, paper, max, question: q, question_in_pages: qp, answer: "", pages: paths, batch, when: "hour", group: cg.id } });
          if (error || !data || !data.ok) fail = data && data.reason === "budget" ? "AI budget used up" : data && data.reason === "not_allowed" ? "not your campus" : data && data.reason === "duplicate" ? "already in this class" : data && data.reason === "slow_down" ? "daily limit reached" : "couldn't send";
        }
        cell.textContent = fail ? "✗ " + fail : "✓ sent"; cell.className = "cls-s " + (fail ? "bad" : "ok"); fail ? failed++ : ok++;
        if (fail === "AI budget used up" || fail === "daily limit reached") { failed += groups.length - k - 1; break; }
      }
      btnText(go, `${ok} sent${failed ? ` · ${failed} not sent` : ""}`);
      if (batch && ok) await sb.rpc("class_check_now", { p_group: cg.id });
      toast(batch ? `${ok} ${ok === 1 ? "paper is" : "papers are"} being checked together now, usually within the hour. Find them in Class tests.` : `${ok} ${ok === 1 ? "paper is" : "papers are"} being checked now.`, failed > 0);
      if (isAdmin() && AI) loadBatch(); setTimeout(() => { if (document.body.dataset.tab === "papers") LOAD.papers(); }, 1500);
    });
  }
  /* ---------- class tests: scan a class with the camera (a few photos, then the student's ID, then the next
     student), the AI checks the whole class together at half price, the uploader approves each paper, then
     sends the class its marks together: now, or at a date and time they set ---------- */
  async function sirStudents() {
    if (SIR_STU) return SIR_STU;
    const { data } = await sb.from("students").select("id, syllabus, campus_id, gr_no, p:profiles!students_id_fkey(login_id, full_name, status)").limit(3000);
    /* an assistant only sees students of the campuses they check papers for */
    const mine = isAdmin() ? null : new Set(CAMPUSES.filter(c => MYCAMPUS.includes(c.id) && c.papers_to_assistants).map(c => c.id));
    SIR_STU = (data || []).filter(r => r.p && r.p.status === "active" && (!mine || mine.has(r.campus_id))).sort((x, y) => x.p.full_name.localeCompare(y.p.full_name));
    return SIR_STU;
  }
  /* "1024", "xa1024", "XA 1024" and "MFM-1024" all mean MFM-1024; a picked name from the list arrives as its ID */
  const scanId = v => { v = String(v || "").trim().toUpperCase().replace(/\s+/g, ""); if (/^\d{2,6}$/.test(v)) return "MFM-" + v; if (/^XA\d+$/.test(v)) return "MFM-" + v.slice(2); return v; };
  const SCAN_KEY = () => "mfm-scan-" + ME.id;
  let SCAN = null, SCAN_Q = Promise.resolve(), SCAN_CUR = [];
  function scanStore() {
    try {
      if (!SCAN) return localStorage.removeItem(SCAN_KEY());
      const keep = SCAN.items.filter(i => i.state !== "sent");
      if (!keep.length && !SCAN.started) return localStorage.removeItem(SCAN_KEY());
      localStorage.setItem(SCAN_KEY(), JSON.stringify({ meta: SCAN.meta, at: SCAN.at, items: keep.map(i => ({ key: i.key, sid: i.sid, login: i.login, name: i.name, n: i.n, paths: i.paths || [], state: i.state === "ready" || i.state === "error" ? "ready" : "lost" })) }));
    } catch (e) {}
  }
  function scanLoad() { try { const d = JSON.parse(localStorage.getItem(SCAN_KEY()) || "null"); return d && d.meta && Array.isArray(d.items) ? d : null; } catch (e) { return null; } }
  const SCAN_TXT = { uploading: "uploading…", ready: "ready", failed: "didn't upload", lost: "photos lost: scan again", sending: "sending…", sent: "sent to the AI", error: "" };
  const scanExt = f => f.type === "application/pdf" ? "pdf" : f.type === "image/png" ? "png" : f.type === "image/webp" ? "webp" : "jpg";
  function scanUpload(it) {
    it.state = "uploading"; it.err = ""; scanPaint();
    SCAN_Q = SCAN_Q.then(async () => {
      if (!SCAN || !SCAN.items.includes(it)) return;
      const paths = [];
      for (let i = 0; i < it.files.length; i++) {
        const f = await ownShrink(it.files[i]);
        if (!f) { it.state = "failed"; it.err = "a photo can't be read (use JPG, PNG or PDF)"; return scanPaint(); }
        const path = `${it.sid}/scan-${Date.now()}-${i + 1}.${scanExt(f)}`;
        let error = null;
        for (let t = 0; t < 3; t++) {
          ({ error } = await sb.storage.from("papers").upload(path, f, { contentType: f.type || "image/jpeg", upsert: true }));
          if (!error) break; await new Promise(r => setTimeout(r, 1500 * (t + 1)));
        }
        if (error) { it.state = "failed"; it.err = "check the internet, then tap Retry"; return scanPaint(); }
        paths.push(path);
      }
      it.paths = paths; it.state = "ready"; scanStore(); scanPaint();
    });
  }
  const scanBusy = () => SCAN && SCAN.items.some(i => i.state === "uploading" || i.state === "sending");
  addEventListener("beforeunload", e => { if (scanBusy()) { e.preventDefault(); e.returnValue = ""; } });

  async function scanClass() {
    if (!CAN_UP) return;
    await sirStudents();
    if (SCAN && SCAN.started) return scanStep2();
    const old = scanLoad();
    if (old && old.items.length) {
      const b = modal("Scan a class", `<div class="scan-resume"><p><b>${esc(old.meta.name)}</b> has <b>${old.items.length}</b> ${old.items.length === 1 ? "student" : "students"} scanned and not sent to the AI yet${old.at ? ` (started ${when(old.at)})` : ""}.</p>
        ${old.items.some(i => i.state === "lost") ? `<p class="hint">${old.items.filter(i => i.state === "lost").length} of them hadn't finished uploading when the page closed. They're marked so you can scan them again.</p>` : ""}
        <div class="scan-resume__a"><button class="btn" type="button" id="scRes">Carry on scanning</button><button class="btn btn--ghost" type="button" id="scNew">Start a new class</button></div></div>`);
      b.querySelector("#scRes").onclick = () => { SCAN = { meta: old.meta, at: old.at, started: true, items: old.items.map(i => ({ ...i, files: null })) }; scanStep2(); };
      b.querySelector("#scNew").onclick = async () => {
        if (!(await ask({ title: `Throw away ${old.meta.name}?`, text: `The ${old.items.length} scanned ${old.items.length === 1 ? "paper" : "papers"} won't be checked.`, ok: "Start a new class", danger: true }))) return;
        SCAN = null; scanStore(); scanStep1();
      };
      return;
    }
    scanStep1();
  }

  function scanStep1(pre) {
    const m = pre || {};
    const taskOpts = OWN_TASKS.map(([g, xs]) => (g ? `<optgroup label="${g}">` : "") + xs.map(([v, t, mx]) => `<option value="${v}" data-max="${mx}"${v === (m.task || "p1full") ? " selected" : ""}>${esc(t)}</option>`).join("") + (g ? "</optgroup>" : "")).join("");
    const b = modal("Scan a class · 1 of 2: the test", `
      <form id="sc1" class="own" novalidate>
        <ol class="scan-how"><li><b>Set the test</b> once: the question, task and marks.</li><li><b>Scan</b> each student: photos of their pages, then their student ID.</li><li><b>Send</b> the whole class to the AI together, approve, then send the marks.</li></ol>
        <div class="fld"><label for="scName">Test name <span class="rq">*</span></label><input id="scName" maxlength="80" placeholder="e.g. Narrative test · 25 Nov" value="${esc(m.name || "")}"></div>
        <div class="own__seg" role="radiogroup" aria-label="Test or practice"><label class="chk"><input type="radio" name="scM" value="test"${m.mode !== "practice" ? " checked" : ""}>Test or mock</label><label class="chk"><input type="radio" name="scM" value="practice"${m.mode === "practice" ? " checked" : ""}>Practice</label></div>
        <div class="grid2">
          <div class="fld"><label for="scT">Task</label><select id="scT">${taskOpts}</select></div>
          <div class="fld"><label for="scMx">Marks</label><input id="scMx" type="number" inputmode="decimal" min="1" max="100" step="0.5" value="${m.max || 25}"></div>
        </div>
        <div class="fld"><label for="scQ">The question</label><textarea id="scQ" rows="3" maxlength="6000" placeholder="Paste or type the question every student answered">${esc(m.question || "")}</textarea>
          <label class="chk own__tick"><input type="checkbox" id="scQP"${m.qp ? " checked" : ""}>The question is on each student's first photo instead</label></div>
        <div class="own__how" role="radiogroup" aria-label="How carefully">
          <label class="own__opt"><input type="radio" name="scW" value="standard"${m.want === "standard" ? " checked" : ""}><span><b>Standard</b><small>About Rs 1 a paper with photos</small></span></label>
          <label class="own__opt"><input type="radio" name="scW" value="careful"${!m.want || m.want === "careful" ? " checked" : ""}><span><b>Careful</b><small>Closer marks and comments · about Rs 6 a paper</small></span></label>
          <label class="own__opt"><input type="radio" name="scW" value="best"${m.want === "best" ? " checked" : ""}><span><b>Best</b><small>Second opinion, for mocks · about Rs 12 a paper</small></span></label>
        </div>
        <div class="fld"><span class="lbl">When the AI checks them</span>
          <div class="scan-when">
            <label class="own__opt"><input type="radio" name="scWhen" value="now"${m.when !== "later" ? " checked" : ""}><span><b>As soon as I send them</b><small>All together, half price · back in about an hour</small></span></label>
            <label class="own__opt"><input type="radio" name="scWhen" value="later"${m.when === "later" ? " checked" : ""}><span><b>At the next 2-hourly batch</b><small>2 pm, 4 pm, 6 pm and so on, half price</small></span></label>
          </div></div>
        ${isAdmin() ? `<label class="chk"><input type="checkbox" id="scH"${m.hold !== false ? " checked" : ""}>Keep the marks until I send the whole class (untick to send each one as I approve it)</label>` : `<p class="hint">Every paper comes back to you. Approve them, then send the class its marks together from <b>Class tests</b>, straight away or at a time you set.</p>`}
        <p class="hint">${isAdmin() ? "Charged to your own total" : "Paid from Sir Fazil's total"}, never the students'.</p>
        <div class="msg msg--bad" id="sc1E" hidden></div>
        <button class="btn btn--wide" type="submit">Start scanning</button>
      </form>`);
    const tSel = b.querySelector("#scT"), mx = b.querySelector("#scMx");
    tSel.addEventListener("change", () => { const v = tSel.selectedOptions[0].dataset.max; if (v) mx.value = v; });
    setTimeout(() => b.querySelector("#scName").focus(), 80);
    b.querySelector("#sc1").addEventListener("submit", e => {
      e.preventDefault();
      const name = b.querySelector("#scName").value.trim(), q = b.querySelector("#scQ").value.trim(), qp = b.querySelector("#scQP").checked, max = +mx.value;
      const bad = name.length < 2 ? "Give the test a name, so you can find it later." : !(max >= 1 && max <= 100) ? "Marks must be between 1 and 100." : !q && !qp ? "Add the question, or tick that it's on each student's first photo." : "";
      if (bad) return showErr(b.querySelector("#sc1E"), bad);
      const meta = { name, mode: b.querySelector("input[name=scM]:checked").value, task: tSel.value, taskName: tSel.selectedOptions[0].textContent, max, question: q, qp,
        want: b.querySelector("input[name=scW]:checked").value, when: b.querySelector("input[name=scWhen]:checked").value, hold: isAdmin() ? b.querySelector("#scH").checked : true };
      if (SCAN && SCAN.started) { SCAN.meta = meta; scanStore(); return scanStep2(); }
      SCAN = { meta, at: new Date().toISOString(), started: true, items: [] }; scanStore(); scanStep2();
    });
  }

  function scanPaint() {
    const host = $("#scList"); if (!host || !SCAN) return;
    const items = SCAN.items.filter(i => i.state !== "sent"), sent = SCAN.items.filter(i => i.state === "sent").length, pages = items.reduce((n, i) => n + (i.n || 0), 0);
    $("#scCount").textContent = `${items.length} ${items.length === 1 ? "student" : "students"} · ${pages} ${pages === 1 ? "page" : "pages"}${sent ? ` · ${sent} sent` : ""}`;
    host.innerHTML = items.length ? items.slice().reverse().map(i => `<div class="scan-row is-${i.state}" data-sk="${i.key}"><span class="scan-row__n">${SCAN.items.indexOf(i) + 1}</span>
      <span class="scan-row__w"><b>${esc(i.name)}</b><small><span class="mono">${esc(i.login)}</span> · ${i.n} ${i.n === 1 ? "page" : "pages"}</small></span>
      <span class="scan-row__s">${esc(i.state === "error" ? i.err : SCAN_TXT[i.state] + (i.state === "failed" && i.err ? ": " + i.err : ""))}</span>
      <span class="scan-row__a">${i.state === "failed" && i.files ? `<button class="mini" type="button" data-skr>Retry</button>` : ""}${i.state !== "sending" ? `<button class="mini mini--bad" type="button" data-skx aria-label="Remove ${esc(i.name)}">Remove</button>` : ""}</span></div>`).join("")
      : `<div class="empty">No students yet. Photograph the first student's pages above.</div>`;
    const ready = items.filter(i => i.state === "ready" || i.state === "error").length, wait = items.filter(i => i.state === "uploading").length, go = $("#scGo");
    go.disabled = !ready || wait > 0 || items.some(i => i.state === "sending");
    btnText(go, items.some(i => i.state === "sending") ? "Sending…" : wait ? `Uploading ${wait}…` : ready ? `Send ${ready} to the AI` : "Scan a student first");
    const lost = items.filter(i => i.state === "lost" || i.state === "failed").length;
    $("#scWarn").hidden = !lost; $("#scWarn").textContent = lost ? `${lost} ${lost === 1 ? "student needs" : "students need"} scanning again before they can be sent. Sending now skips them.` : "";
  }

  function scanStep2() {
    const M = SCAN.meta;
    const b = modal("Scan a class · 2 of 2: scan", `
      <div class="scan">
        <div class="scan-top"><span><b>${esc(M.name)}</b><small>${esc(M.taskName)} · out of ${M.max} · ${M.mode === "test" ? "test" : "practice"}</small></span><button class="mini" type="button" id="scEdit">Edit test</button></div>
        <div class="scan-cur">
          <div class="scan-cur__h"><b>Student <span id="scNo">${SCAN.items.filter(i => i.state !== "sent").length + 1}</span></b><span class="hint">Pages in order, then their ID</span></div>
          <div class="scan-pages" id="scPages"></div>
          <div class="scan-add">
            <label class="btn scan-cam"><input type="file" id="scCam" accept="image/*" capture="environment" hidden><svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round" stroke-linejoin="round" aria-hidden="true"><path d="M4 8.5A2.5 2.5 0 0 1 6.5 6h1.8l1.4-2h4.6l1.4 2h1.8A2.5 2.5 0 0 1 20 8.5v9a2.5 2.5 0 0 1-2.5 2.5h-11A2.5 2.5 0 0 1 4 17.5z"/><circle cx="12" cy="12.5" r="3.5"/></svg><span>Take a photo</span></label>
            <label class="btn btn--ghost"><input type="file" id="scGal" accept="image/jpeg,image/png,image/webp,application/pdf" multiple hidden><span>From gallery or PDF</span></label>
          </div>
          <div class="fld scan-camp"><label for="scC">Campus <small class="muted">for GR numbers</small></label><select id="scC"><option value="">Any campus</option>${CAMPUSES.filter(c => SIR_STU.some(r => r.campus_id === c.id)).map(c => `<option value="${esc(c.id)}"${M.campus === c.id ? " selected" : ""}>${esc(c.name)}</option>`).join("")}</select></div>
          <div class="fld scan-id"><label for="scS">Student ID or GR</label><input id="scS" list="scSL" placeholder="1024, MFM-1024, GR 536 or a name" autocomplete="off" autocapitalize="characters" enterkeyhint="done">
            <datalist id="scSL">${SIR_STU.map(r => `<option value="${esc(r.p.login_id)}">${esc(r.p.full_name)}${r.gr_no ? " · GR " + esc(r.gr_no) : ""}</option>`).join("")}</datalist><span class="hint" id="scSN"></span></div>
          <button class="btn btn--wide" type="button" id="scNext" disabled>Save and next student</button>
        </div>
        <div class="scan-list-h"><b>Scanned</b><span class="hint" id="scCount"></span></div>
        <div class="scan-list" id="scList"></div>
        <div class="msg msg--warn" id="scWarn" hidden></div>
        <div class="msg msg--bad" id="scE" hidden></div>
        <div class="scan-foot"><button class="btn btn--ghost" type="button" id="scLater">Finish later</button><button class="btn" type="button" id="scGo" disabled>Scan a student first</button></div>
      </div>`);
    const pagesEl = b.querySelector("#scPages"), sIn = b.querySelector("#scS"), sN = b.querySelector("#scSN"), next = b.querySelector("#scNext");
    const cSel = b.querySelector("#scC");
    /* the student: their ID first, then a name, then a GR / roll number (in the picked campus; across campuses only if it's unique) */
    const byGr = raw => { const k = grKey(raw); if (!k) return null; const hits = SIR_STU.filter(r => r.gr_no && grKey(r.gr_no) === k && (!cSel.value || r.campus_id === cSel.value)); return hits.length === 1 ? hits[0] : null; };
    const who = () => { const raw = sIn.value.trim(), id = scanId(raw), gr = /^gr\b/i.test(raw);
      return (!gr && SIR_STU.find(r => r.p.login_id.toUpperCase() === id)) || (!gr && raw.length > 2 ? SIR_STU.find(r => r.p.full_name.toUpperCase() === raw.toUpperCase()) : null) || byGr(raw); };
    cSel.addEventListener("change", () => { M.campus = cSel.value; scanStore && scanStore(); sIn.dispatchEvent(new Event("input")); });
    const urls = new Map();
    const paintCur = () => {
      urls.forEach((u, f) => { if (!SCAN_CUR.includes(f)) { URL.revokeObjectURL(u); urls.delete(f); } });
      pagesEl.innerHTML = SCAN_CUR.length ? SCAN_CUR.map((f, i) => {
        if (!urls.has(f) && f.type !== "application/pdf") urls.set(f, URL.createObjectURL(f));
        return `<figure class="scan-pg" data-pg="${i}">${f.type === "application/pdf" ? `<span class="scan-pdf">PDF</span>` : `<img src="${urls.get(f)}" alt="Page ${i + 1}">`}
          <figcaption>${i + 1}</figcaption><span class="scan-pg__a">${i ? `<button type="button" data-pgl aria-label="Move page ${i + 1} earlier">‹</button>` : ""}<button type="button" data-pgx aria-label="Remove page ${i + 1}">×</button>${i < SCAN_CUR.length - 1 ? `<button type="button" data-pgr aria-label="Move page ${i + 1} later">›</button>` : ""}</span></figure>`;
      }).join("") : `<p class="scan-pages__e">No pages yet</p>`;
      const r = who(), dup = r && SCAN.items.find(i => i.sid === r.id && i.state !== "sent"), raw = sIn.value.trim();
      sN.className = "hint" + (raw && (!r || dup) ? " bad" : "");
      const grN = !r && raw ? SIR_STU.filter(x => x.gr_no && grKey(x.gr_no) === grKey(raw) && (!cSel.value || x.campus_id === cSel.value)).length : 0;
      sN.textContent = !raw ? "" : !r ? (grN > 1 ? `GR ${raw.replace(/^gr\s*/i, "")} is at ${grN} campuses: pick the campus above` : SIR_STU.length && /^MFM-\d+$/.test(scanId(raw)) ? `${scanId(raw)} isn't ${isAdmin() ? "an active student" : "a student on your campuses"}` : "Pick a student from the list")
        : dup ? `${r.p.full_name} is already scanned (student ${SCAN.items.indexOf(dup) + 1}). Saving replaces those pages.` : `${r.p.full_name} · ${r.p.login_id}${r.gr_no ? " · GR " + r.gr_no : ""} · ${campusName(r.campus_id)}`;
      next.disabled = !SCAN_CUR.length || !r;
      btnText(next, !SCAN_CUR.length ? "Add their pages first" : !r ? "Type their student ID" : `Save ${r.p.full_name.split(" ")[0]} (${SCAN_CUR.length} ${SCAN_CUR.length === 1 ? "page" : "pages"}) and next`);
    };
    const add = list => { const room = 20 - SCAN_CUR.length; [...list].slice(0, Math.max(0, room)).forEach(f => SCAN_CUR.push(f)); if (list.length > room) toast("20 pages is the most for one student", 1); paintCur(); };
    b.querySelector("#scCam").addEventListener("change", e => { add(e.target.files); e.target.value = ""; });
    b.querySelector("#scGal").addEventListener("change", e => { add(e.target.files); e.target.value = ""; });
    pagesEl.addEventListener("click", e => {
      const fig = e.target.closest("[data-pg]"); if (!fig) return; const i = +fig.dataset.pg;
      if (e.target.closest("[data-pgx]")) SCAN_CUR.splice(i, 1);
      else if (e.target.closest("[data-pgl]")) [SCAN_CUR[i - 1], SCAN_CUR[i]] = [SCAN_CUR[i], SCAN_CUR[i - 1]];
      else if (e.target.closest("[data-pgr]")) [SCAN_CUR[i + 1], SCAN_CUR[i]] = [SCAN_CUR[i], SCAN_CUR[i + 1]];
      else return; paintCur();
    });
    sIn.addEventListener("input", paintCur);
    sIn.addEventListener("keydown", e => { if (e.key === "Enter") { e.preventDefault(); if (!next.disabled) next.click(); } });
    next.addEventListener("click", () => {
      const r = who(); if (!r || !SCAN_CUR.length) return;
      const dup = SCAN.items.find(i => i.sid === r.id && i.state !== "sent");
      if (dup) SCAN.items.splice(SCAN.items.indexOf(dup), 1);
      const it = { key: Date.now().toString(36) + Math.random().toString(36).slice(2, 6), sid: r.id, login: r.p.login_id, name: r.p.full_name, n: SCAN_CUR.length, files: SCAN_CUR.slice(), paths: [], state: "uploading" };
      SCAN.items.push(it); SCAN_CUR = []; sIn.value = ""; scanStore(); scanUpload(it); paintCur();
      b.querySelector("#scNo").textContent = SCAN.items.filter(i => i.state !== "sent").length + 1;
      toast(`${it.name.split(" ")[0]} saved. Next student.`);
      b.querySelector(".scan-cur").scrollIntoView({ block: "start", behavior: "smooth" });
    });
    b.querySelector("#scList").addEventListener("click", async e => {
      const row = e.target.closest("[data-sk]"); if (!row) return; const it = SCAN.items.find(i => i.key === row.dataset.sk); if (!it) return;
      if (e.target.closest("[data-skr]")) return scanUpload(it);
      if (e.target.closest("[data-skx]")) {
        if (!(await ask({ title: `Remove ${it.name}?`, text: "Their scanned pages won't be checked. Scan them again to add them back.", ok: "Remove", danger: true }))) return;
        SCAN.items.splice(SCAN.items.indexOf(it), 1); scanStore(); scanPaint(); $("#scNo").textContent = SCAN.items.filter(i => i.state !== "sent").length + 1;
      }
    });
    b.querySelector("#scEdit").onclick = () => scanStep1(SCAN.meta);
    b.querySelector("#scLater").onclick = () => { closeModal(); toast(scanBusy() ? "Saved. Keep this page open until the uploads finish." : "Saved on this device. Tap Scan a class to carry on."); };
    b.querySelector("#scGo").onclick = () => scanSend(b);
    paintCur(); scanPaint();
    setTimeout(() => { if (!SCAN_CUR.length && matchMedia("(pointer:fine)").matches) sIn.focus(); }, 120);
  }

  async function scanSend(b) {
    const M = SCAN.meta, list = SCAN.items.filter(i => i.state === "ready" || i.state === "error"), err = b.querySelector("#scE");
    if (!list.length) return;
    const skip = SCAN.items.filter(i => i.state === "lost" || i.state === "failed").length;
    if (!(await ask({ title: `Send ${list.length} ${list.length === 1 ? "paper" : "papers"} to the AI?`,
      text: `${M.name}: ${M.when === "now" ? "they're checked together straight away, at half price, usually within the hour" : "they're checked at the next 2-hourly batch, at half price"}. You get a notification when they're ready to approve.${skip ? ` ${skip} not uploaded ${skip === 1 ? "is" : "are"} left here to scan again.` : ""}`, ok: "Send them" }))) return;
    err.hidden = true;
    if (!SCAN.group) {
      const { data } = await sb.rpc("class_new", { p: { name: M.name, task: M.task, max: M.max, mode: M.mode, hold: M.hold } });
      if (!data || !data.ok) return showErr(err, data && data.reason === "slow_down" ? "That's 40 classes today. Try again tomorrow." : "Couldn't start the class. Check the internet and try again.");
      SCAN.group = data.id; scanStore();
    }
    let ok = 0, stop = "";
    for (const it of list) {
      it.state = "sending"; scanPaint();
      const { data, error } = await sb.rpc("sir_check", { p: { student: it.sid, mode: M.mode, want: M.want, task: M.task, paper: M.name, max: M.max,
        question: M.question, question_in_pages: M.qp, answer: "", pages: it.paths, batch: true, when: M.when === "now" ? "hour" : "later", group: SCAN.group } });
      const why = data && data.reason;
      if (!error && data && data.ok) { it.state = "sent"; ok++; }
      else if (why === "duplicate") { it.state = "sent"; }
      else {
        it.state = "error"; it.err = why === "budget" ? "AI budget used up" : why === "not_allowed" ? "not on your campuses" : why === "slow_down" ? "daily limit reached" : why === "released" ? "class already sent" : "couldn't send, try again";
        if (why === "budget" || why === "slow_down") { stop = why; break; }
      }
      scanStore(); scanPaint();
    }
    SCAN.items.filter(i => i.state === "sending").forEach(i => { i.state = "ready"; });
    let kicked = 0;
    if (ok && M.when === "now") { const { data } = await sb.rpc("class_check_now", { p_group: SCAN.group }); kicked = data && data.ok ? data.n : 0; }
    const left = SCAN.items.filter(i => i.state !== "sent").length;
    scanStore(); scanPaint();
    if (stop) showErr(err, stop === "budget" ? (isAdmin() ? "This month's AI budget is used up. Raise it in Analytics, then send the rest." : "This month's AI budget is used up. Ask Sir Fazil to raise it, then send the rest.") : "The daily limit is reached. Send the rest tomorrow.");
    if (!left) {
      const gname = M.name, n = SCAN.items.length; SCAN = null; scanStore();
      modal("Sent to the AI", `<div class="scan-done"><div class="scan-done__ic" aria-hidden="true">✓</div><h4>${n} ${n === 1 ? "paper" : "papers"} from ${esc(gname)} ${n === 1 ? "is" : "are"} with the AI</h4>
        <p>${kicked ? "They're being checked together now, usually within the hour." : M.when === "now" ? "They're checked together in the next batch, usually within the hour." : "They're checked at the next 2-hourly batch."} You'll get a notification when they're ready.</p>
        <ol class="scan-how"><li>Open <b>Class tests</b>, then <b>Approve its papers</b>, and check each mark.</li><li>Tap <b>Send marks now</b>, or <b>Set a time</b> for the whole class to get them together.</li></ol>
        <button class="btn btn--wide" type="button" id="scSeeCl">See class tests</button></div>`).querySelector("#scSeeCl").onclick = () => { closeModal(); go("papers"); pgTab("papers", "classes"); loadClasses(); };
    } else if (ok) toast(`${ok} sent. ${left} still here.`, 1);
    if (document.body.dataset.tab === "papers") loadClasses();
  }

  /* ---------- the class tests list: progress, approve, check now, send now or at a time ---------- */
  let CLASSES = [];
  const clWhen = t => new Date(t).toLocaleString("en-GB", { weekday: "short", day: "numeric", month: "short", hour: "numeric", minute: "2-digit", hour12: true, timeZone: "Asia/Karachi" });
  async function loadClasses() {
    if (!CAN_UP || !$("#clList")) return;
    const { data } = await sb.rpc("class_list", { p_days: 60 }); CLASSES = Array.isArray(data) ? data : [];
    const gs = $("#pGroup"), was = gs.value;
    gs.innerHTML = `<option value="">Every class test</option>` + CLASSES.map(c => `<option value="${c.id}">${esc(c.name)}</option>`).join(""); gs.value = CLASSES.some(c => c.id === was) ? was : "";
    const draft = scanLoad(), live = SCAN && SCAN.started ? SCAN : null, d = live || draft;
    const dn = d ? d.items.filter(i => i.state !== "sent").length : 0;
    $("#clList").innerHTML = (dn ? `<button class="cl-draft" type="button" data-cldraft><b>${esc(d.meta.name)}</b><span>${dn} ${dn === 1 ? "student" : "students"} scanned, not sent to the AI yet · carry on</span></button>` : "") +
      (CLASSES.length ? CLASSES.map(c => {
        const t = Math.max(1, c.total), seg = (n, k) => n ? `<i class="cl-bar__${k}" style="width:${(n / t * 100).toFixed(2)}%"></i>` : "";
        const future = c.release_at && new Date(c.release_at) > new Date(), done = c.released_at && !c.held;
        const state = !c.total ? `<span class="pill">empty</span>` : future ? `<span class="pill pill--sir">Sends ${esc(clWhen(c.release_at))}</span>` : c.released_at ? `<span class="pill pill--on">Sent ${esc(clWhen(c.released_at))}</span>`
          : c.hold ? `<span class="pill pill--new">Marks not sent yet</span>` : `<span class="pill">Each sent as approved</span>`;
        return `<div class="cl-row" data-cl="${c.id}">
          <div class="cl-row__h"><b>${esc(c.name)}</b>${state}</div>
          <p class="hint">${c.task ? esc((OWN_TASKS.flatMap(g => g[1]).find(x => x[0] === c.task) || [, c.task])[1]) + " · " : ""}out of ${+c.max || "?"} · ${c.total} ${c.total === 1 ? "student" : "students"}${c.campuses && c.campuses.length ? " · " + esc(c.campuses.join(", ")) : ""}${isAdmin() && !c.mine ? " · by " + esc(c.by || "a TA") : ""} · ${esc(when(c.at))}</p>
          <div class="cl-bar" role="img" aria-label="${c.waiting + c.checking} with the AI, ${c.to_approve} to approve, ${c.held} approved and waiting, ${c.sent} sent">${seg(c.waiting + c.checking, "ai")}${seg(c.to_approve, "do")}${seg(c.held, "hold")}${seg(c.sent, "sent")}</div>
          <p class="cl-stats">${c.waiting ? `<span><i class="dot dot--ai"></i>${c.waiting} waiting for the AI</span>` : ""}${c.checking ? `<span><i class="dot dot--ai"></i>${c.checking} being checked</span>` : ""}${c.to_approve ? `<span><i class="dot dot--do"></i><b>${c.to_approve} to approve</b></span>` : ""}${c.held ? `<span><i class="dot dot--hold"></i>${c.held} approved, waiting to send</span>` : ""}${c.sent ? `<span><i class="dot dot--sent"></i>${c.sent} sent${c.returned ? ` (${c.returned} returned)` : ""}</span>` : ""}${c.avg != null ? `<span>class average ${c.avg}%</span>` : ""}${isAdmin() && +c.cost_rs ? `<span>AI ${rs(+c.cost_rs)}</span>` : ""}</p>
          ${future && c.to_approve ? `<p class="hint">Papers you approve after ${esc(clWhen(c.release_at))} go to the student straight away.</p>` : ""}
          <div class="row__a">${c.to_approve ? `<button class="mini mini--on" type="button" data-clp>Approve its papers</button>` : c.total ? `<button class="mini" type="button" data-clp>See its papers</button>` : ""}
            ${c.waiting ? `<button class="mini" type="button" data-clnow>Check them now</button>` : ""}
            ${c.held ? `<button class="mini mini--ok" type="button" data-clsend>Send ${c.held} ${c.held === 1 ? "mark" : "marks"} now</button>` : ""}
            ${c.hold && !c.released_at && c.total ? `<button class="mini" type="button" data-clat>${future ? "Change the time" : "Set a time"}</button>` : ""}
            ${future ? `<button class="mini mini--bad" type="button" data-clx>Cancel the time</button>` : ""}</div>
        </div>`; }).join("") : (dn ? "" : `<div class="empty">No class tests yet. Tap <b>Scan a class</b> to start one.</div>`));
  }
  $("#clList").addEventListener("click", async e => {
    if (e.target.closest("[data-cldraft]")) return scanClass();
    const row = e.target.closest("[data-cl]"); if (!row) return; const c = CLASSES.find(x => x.id === row.dataset.cl); if (!c) return;
    if (e.target.closest("[data-clp]")) { $("#pGroup").value = c.id; $("#pStatus").value = c.to_approve ? "review" : "all"; pgTab("papers", "approve"); LOAD.papers(); return; }
    if (e.target.closest("[data-clnow]")) {
      const { data } = await sb.rpc("class_check_now", { p_group: c.id });
      toast(data && data.ok ? `${data.n} ${data.n === 1 ? "paper is" : "papers are"} being checked now, usually within the hour` : "Nothing waiting to check", !(data && data.ok)); return loadClasses();
    }
    if (e.target.closest("[data-clsend]")) {
      if (!(await ask({ title: `Send ${c.name} marks now?`, text: `${c.held} ${c.held === 1 ? "student and their parents get" : "students and their parents get"} their marks and a notification now.${c.to_approve ? ` The ${c.to_approve} not approved yet go out as soon as you approve them.` : ""}`, ok: "Send now" }))) return;
      const { data } = await sb.rpc("class_release", { p_group: c.id }); if (!data || !data.ok) return toast("Couldn't send them", 1);
      toast(`${data.n} ${data.n === 1 ? "mark" : "marks"} sent`); return loadClasses();
    }
    if (e.target.closest("[data-clx]")) {
      const { data } = await sb.rpc("class_release", { p_group: c.id, p_cancel: true }); toast(data && data.ok ? "Time cancelled. The marks wait until you send them." : "Couldn't cancel it", !(data && data.ok)); return loadClasses();
    }
    if (e.target.closest("[data-clat]")) {
      const pk = d => { const z = new Date(d.getTime() + 5 * 3600e3); return z.toISOString().slice(0, 16); };   // datetime-local in Pakistan time
      const at = (days, h) => { const k = new Date(Date.now() + 5 * 3600e3); k.setUTCDate(k.getUTCDate() + days); k.setUTCHours(h, 0, 0, 0); return new Date(k.getTime() - 5 * 3600e3); };
      const quick = [["Tonight 8 pm", at(0, 20)], ["Tomorrow 9 am", at(1, 9)], ["Tomorrow 5 pm", at(1, 17)], ["In 2 days, 9 am", at(2, 9)]].filter(q => q[1] > new Date(Date.now() + 5 * 60e3));
      const b = modal(`When does ${c.name} get its marks?`, `<form id="clAtF" novalidate>
        <p class="hint">Every approved mark in this class goes to the students and their parents at this time, together. Papers approved after it go straight out.</p>
        <div class="cl-quick">${quick.map(q => `<button class="mini" type="button" data-q="${pk(q[1])}">${q[0]}</button>`).join("")}</div>
        <div class="fld"><label for="clAt">Date and time (Pakistan time)</label><input id="clAt" type="datetime-local" min="${pk(new Date())}" max="${pk(new Date(Date.now() + 59 * 864e5))}" value="${c.release_at ? pk(new Date(c.release_at)) : quick[0] ? pk(quick[0][1]) : ""}"></div>
        <div class="msg msg--bad" id="clAtE" hidden></div><button class="btn btn--wide" type="submit">Set the time</button></form>`);
      b.querySelector(".cl-quick").addEventListener("click", ev => { const q = ev.target.closest("[data-q]"); if (q) b.querySelector("#clAt").value = q.dataset.q; });
      b.querySelector("#clAtF").addEventListener("submit", async ev => {
        ev.preventDefault(); const v = b.querySelector("#clAt").value; if (!v) return showErr(b.querySelector("#clAtE"), "Pick a date and time.");
        const t = new Date(v + ":00+05:00"); if (!(t > new Date(Date.now() + 2 * 60e3))) return showErr(b.querySelector("#clAtE"), "Pick a time later than now.");
        const { data } = await sb.rpc("class_release", { p_group: c.id, p_at: t.toISOString() });
        if (!data || !data.ok) return showErr(b.querySelector("#clAtE"), data && data.reason === "too_far" ? "Pick a time within the next 60 days." : "Couldn't set it. Try again.");
        closeModal(); toast(`${c.name}: marks go out ${clWhen(t)}`); loadClasses();
      });
    }
  });
  $("#clScan").addEventListener("click", () => scanClass());
  $("#pScan").addEventListener("click", () => scanClass());
  $("#aiScan").addEventListener("click", () => scanClass());
  $("#clFiles").addEventListener("click", () => sirClass());
  $("#pGroup").addEventListener("change", () => LOAD.papers());
  $("#aiClass").addEventListener("click", () => sirClass());
  $("#pClass").addEventListener("click", () => sirClass());
  /* the database said no: explain why, and offer 2-step sign-in when that's what's missing */
  function aiRefused(d) {
    const r = d && d.reason;
    if (r === "need_2fa") { toast("Turn on 2-step sign-in first: raising AI limits needs it", 1); return setup2fa(); }
    toast(r === "need_code" ? "Sign in again with your 6-digit code" : r === "slow_down" ? "Too many raises today. Try again tomorrow." :
      r === "limit" ? `The most is ${d.max} checks` : r === "budget" ? `The most is Rs ${(+d.max).toLocaleString()} a month` : "Couldn't change it", 1);
  }
  /* turning on 2-step sign-in: scan the QR with Google Authenticator / Microsoft Authenticator, type the code */
  async function setup2fa(forced = false, who = "", role = "") {
    const { data: fl } = await sb.auth.mfa.listFactors();
    for (const f of ((fl && fl.all) || []).filter(f => f.status !== "verified")) await sb.auth.mfa.unenroll({ factorId: f.id });
    const { data, error } = await sb.auth.mfa.enroll({ factorType: "totp", issuer: "MFM Admin", friendlyName: ((ME && ME.name) || who || "Admin").split(" ")[0] + "'s phone " + new Date().toISOString().slice(0, 16).replace("T", " ") });
    if (error || !data) {
      if (forced) { await sb.auth.signOut(); $("#fLogin").hidden = false; return showErr($("#gErr"), "Couldn't start the 2-step setup. Sign in again to try once more."); }
      return toast(error && /verified|aal2/i.test(error.message) ? "2-step sign-in is already on" : "Couldn't start the setup. Try again.", 1);
    }
    const qr = String(data.totp.qr_code || ""), src = qr.startsWith("data:") ? qr : "data:image/svg+xml;utf8," + encodeURIComponent(qr);
    document.body.classList.toggle("mdl-locked", forced);
    const ta = forced && role === "assistant", first = String(who || (ME && ME.name) || "").split(" ")[0];
    const uri = String(data.totp.uri || ""), key = String(data.totp.secret || "");
    const STORE = { ga: ["Google Authenticator", "https://play.google.com/store/apps/details?id=com.google.android.apps.authenticator2", "https://apps.apple.com/app/google-authenticator/id388497605"],
      ms: ["Microsoft Authenticator", "https://play.google.com/store/apps/details?id=com.azure.authenticator", "https://apps.apple.com/app/microsoft-authenticator/id983156458"] };
    const apps = Object.values(STORE).map(([n, pl, as]) => `<div class="tfa__app"><b>${n}</b><a class="mini" href="${pl}" target="_blank" rel="noopener">Android · Play Store</a><a class="mini" href="${as}" target="_blank" rel="noopener">iPhone · App Store</a></div>`).join("");
    const b = modal(ta ? "Verify your TA account" : forced && role === "manager" ? "Verify your manager account" : forced ? "Verify your account to continue" : "Turn on 2-step sign-in", `
      ${forced ? `<div class="tfa__top"><b>${first ? esc(first) + ", one" : "One"} quick step before you start</b><span>Every ${role === "manager" ? "staff" : "TA"} account now needs a 6-digit code from an app on your phone. Your password alone can't open the panel, so nobody else can use your account. It takes about 2 minutes, and you only do it once.</span></div>` : ""}
      <ol class="tfa">
        <li><b>Download an authenticator app</b><span>Free. Pick one and install it on your phone.</span><div class="tfa__apps">${apps}</div></li>
        <li><b>Add your account to the app</b>
          <span>Open the app and tap <i>+</i> → <i>Scan a QR code</i>, then point your phone at this code.</span>
          <div class="tfa__qr"><img alt="QR code for the authenticator app" src="${esc(src)}"></div>
          <span class="tfa__or">On this phone already? Tap the button instead of scanning.</span>
          <div class="tfa__alt">${uri ? `<a class="btn btn--sm" href="${esc(uri)}">Add to my authenticator app</a>` : ""}<button class="mini" type="button" id="tfaCopy">Copy the setup key</button></div>
          <details><summary>Typing the key by hand?</summary><span class="hint">In the app choose <i>Enter a setup key</i>, name it "MFM Admin", and type:</span><code class="tfa__key">${esc(key.replace(/(.{4})/g, "$1 ").trim())}</code></details></li>
        <li><b>Type the 6-digit code from the app</b><span>The app shows a new code every 30 seconds. Type the one showing now.</span>
          <form id="tfaF" class="tfa__f"><input id="tfaC" class="code-in" inputmode="numeric" autocomplete="one-time-code" maxlength="6" placeholder="123456" aria-label="6-digit code"><button class="btn" type="submit">${forced ? "Verify and continue" : "Turn on"}</button></form>
          <div class="msg msg--bad" id="tfaE" hidden></div></li>
      </ol>
      <p class="hint">From now on, each sign-in asks for your password and then the code in the app. Lost or changed your phone? Ask Sir Fazil's website team to reset it.</p>
      ${forced ? `<p style="margin-top:10px"><button class="mini" type="button" id="tfaOut">Sign out</button></p>` : ""}`);
    const cp = b.querySelector("#tfaCopy"); if (cp) cp.addEventListener("click", async () => { try { await navigator.clipboard.writeText(key); toast("Setup key copied. Paste it in the app."); } catch (e) { b.querySelector("details").open = true; } });
    const out = b.querySelector("#tfaOut"); if (out) out.addEventListener("click", async () => { document.body.classList.remove("mdl-locked"); await sb.auth.signOut(); location.reload(); });
    const inp = b.querySelector("#tfaC"); setTimeout(() => inp.focus(), 80);
    inp.addEventListener("input", () => { inp.value = inp.value.replace(/\D/g, "").slice(0, 6); });
    b.querySelector("#tfaF").addEventListener("submit", async e => {
      e.preventDefault();
      if (!/^\d{6}$/.test(inp.value)) return showErr(b.querySelector("#tfaE"), "Enter the 6 digits from the app.");
      const bad = await verifyCode(data.id, inp.value); inp.value = "";
      if (bad) return showErr(b.querySelector("#tfaE"), bad);
      document.body.classList.remove("mdl-locked"); closeModal(); toast(forced ? "Your account is verified. Welcome in." : "2-step sign-in is on. Next time you'll be asked for the code.");
      if (forced) { $("#fLogin").hidden = false; return start(); }
      if (isAdmin()) loadAi();
    });
  }
  $("#aiCard").addEventListener("click", e => { if (e.target.closest("#aiSecOn")) setup2fa(); });
  /* your account: tap your ID (top right) for 2-step sign-in, from any page */
  $("#whoAmI").addEventListener("click", async () => {
    const f = await totpFactor();
    const b = modal("Your account", `
      <div class="acct"><b>${esc(ME.name || "")}</b><span class="hint">${esc(ME.login_id || "")} · ${isSir() ? "Admin" : isAdmin() ? "Manager" : "Assistant"}</span></div>
      <div class="sec2 ${f ? "sec2--on" : ""}" style="margin-top:14px">
        <div><b>2-step sign-in is ${f ? "on" : "off"}</b><span class="hint">${f
          ? "Every sign-in asks for your password and the 6-digit code from your phone."
          : "Add a 6-digit code from your phone to every sign-in, so your password alone can't open this panel." + (isAdmin() ? " Needed before AI limits or the budget can go up." : "")}</span></div>
        ${f ? "" : `<button class="btn" type="button" id="acct2fa">Set it up</button>`}
      </div>
      ${f ? `<p class="hint" style="margin-top:12px">Lost your phone? The website team can reset it from Supabase.</p>` : ""}`);
    const go = b.querySelector("#acct2fa"); if (go) go.addEventListener("click", () => { closeModal(); setup2fa(); });
  });
  $("#csvAi").addEventListener("click", () => {
    if (!AI) return toast("Open Analytics first", 1);
    csv(`ai-usage-${AI.month_start.slice(0, 7)}`, ["Student", "ID", "Campus", "Checks used", "Limit", "Cost (Rs)"],
      AI.students.map(x => [x.name, x.login_id, x.campus || "", x.used, x.limit, (+x.cost_rs).toFixed(2)]));
  });

  let anRz; addEventListener("resize", () => { clearTimeout(anRz); anRz = setTimeout(() => { if (AN && document.body.dataset.tab === "insights") { drawAnalytics(); AI && drawAi(); } }, 200); });
  $("#csvTeam").addEventListener("click", () => {
    if (!AN) return toast("Open Analytics first", 1);
    csv(`assistants-${AN.days}-days`, ["Assistant", "ID", "Campuses", "Score", "Rating", "Queries given", "Answered", "Typical reply (h)", "Within 2h", "Enrolled", "Closed", "Waiting > 1 day", "Classes marked", "Papers reviewed", "Days active"],
      (AN.assistants || []).map(a => { const s = scoreTA(a); return [a.name, a.login_id, (a.campuses || []).join("; "), s.score ?? "", s.label, a.assigned, a.contacted, a.median_reply_h ?? "", a.within_2h, a.enrolled, a.closed, a.untouched_24h, a.attendance_days, a.papers_reviewed, a.active_days]; }));
  });

  /* ================================================================= FIND A STUDENT (top bar) */
  $("#gFind").addEventListener("submit", async e => {
    e.preventDefault();
    const v = $("#gFindIn").value.trim(); if (!v) return;
    if (/^p-?\d+$/i.test(v)) { $("#gFindIn").blur(); return openParent("P-" + v.replace(/\D/g, "")); }
    $("#stSearch").value = v; go("students"); pgTab("students", "list");
    await (LOAD._stu || LOAD.students());
    const hit = filteredStudents();
    if (hit.length === 1) openStudent(hit[0].id);
    else if (!hit.length) toast("No student matches " + v, 1);
    $("#gFindIn").blur();
  });

  /* ================================================================= STUDENT PROFILE: progress, devices, attendance */
  /* a parent login by its ID (P-12): who it covers, and a new password when they've lost theirs */
  async function openParent(pid) {
    const { data: p } = await sb.from("profiles").select("id, full_name, login_id, phone, status, role").eq("login_id", pid).eq("role", "parent").maybeSingle();
    if (!p) return toast(`No parent login ${pid}`, 1);
    const { data: kids } = await sb.rpc("parent_children_of", { p_parent: p.id });
    const b = modal(p.full_name || pid, `
      <div class="cred"><div class="cred__f"><span>Parent ID</span><b class="mono">${esc(p.login_id)}</b></div>
        <div class="cred__f"><span>Phone</span><b>${esc(p.phone || "—")}</b></div>
        <div class="cred__f"><span>Children</span><b>${kids && kids.length ? kids.map(k => esc(k.login_id + " · " + k.full_name)).join("<br>") : "—"}</b></div></div>
      <div class="filters" style="margin-top:14px"><button class="btn" type="button" data-ppw>New password</button></div>`);
    b.querySelector("[data-ppw]").addEventListener("click", async () => {
      if (!(await ask({ title: `Give ${p.login_id} a new password?`, text: "The old one stops working straight away. The new one shows once, here.", ok: "New password" }))) return;
      const x = await fn("admin-users", { action: "reset_password", user_id: p.id });
      if (!x || !x.ok) return toast(REASON[x && x.reason] || "Couldn't reset it", 1);
      modal("New password", credCard("parent", x.name, x.login_id, x.password, x.phone, x.email, x.mailed));
    });
  }
  async function openStudent(id) {
    const r = SROWS.find(x => x.id === id);
    const b = modal(r ? r.p.full_name : "Student", skel(3));
    const [{ data: p }, { data: dv }] = await Promise.all([
      sb.rpc("student_progress", { p_student: id }),
      sb.from("student_devices").select("device_id, label, first_at, last_at").eq("student_id", id).order("last_at", { ascending: false })]);
    if (!p || !p.ok) { b.innerHTML = `<div class="msg msg--bad">Couldn't open this student.</div>`; return; }
    const a = p.attendance || [], last30 = a.filter(x => (Date.now() - new Date(x.d)) / 864e5 <= 30), n = s => last30.filter(x => x.s === s).length;
    const res = (p.results || []).slice().reverse();
    b.innerHTML = `
      <div class="sp-head"><span class="av av--lg">${esc(initials(p.name))}</span><div><b class="mono">${esc(p.id)}</b><span>${esc(p.campus || "No campus")} · ${esc(p.syllabus || "")}${p.session ? " · " + esc(p.session) : ""}</span>
        <span>${esc(p.phone || "")}${(p.parents || []).length ? " · Parent " + p.parents.map(esc).join(", ") : ""}</span></div>
        <a class="mini mini--wa" href="${waLink(p.phone, "Assalam o Alaikum " + p.name + ", ")}" target="_blank" rel="noopener">${ICON.wa}</a></div>
      <div class="stats sp-stats">
        <div class="stat"><b>${p.avg != null ? Math.round(p.avg) + "%" : "–"}</b><span>Average</span></div>
        <div class="stat"><b>${p.position ? "#" + p.position : "–"}</b><span>Overall</span></div>
        <div class="stat"><b>${p.campus_position ? "#" + p.campus_position : "–"}</b><span>In campus</span></div>
        <div class="stat"><b>${n("present")}</b><span>Present 30d</span></div>
        <div class="stat${n("absent") ? " stat--warn" : ""}"><b>${n("absent")}</b><span>Absent 30d</span></div>
        <div class="stat"><b>${(p.waiting || []).length}</b><span>Waiting</span></div>
      </div>
      <h4 class="sp-h">Devices <span class="pill">${(dv || []).length} of ${p.max_devices}</span></h4>
      <p class="hint">A student can be signed in on this many phones or laptops. Lectures only play on these.</p>
      <div class="sp-dev">
        <div class="stepper"><button class="mini" data-dmax="-1" aria-label="Allow one device fewer"${p.max_devices <= 1 ? " disabled" : ""}>−</button><b>${p.max_devices}</b><button class="mini" data-dmax="1" aria-label="Allow one more device"${p.max_devices >= 10 ? " disabled" : ""}>+</button><span class="hint">allowed</span></div>
        ${(dv || []).length ? `<button class="mini mini--bad" data-dall>Reset all devices</button>` : ""}
      </div>
      ${(dv || []).map(d => `<div class="row"><div class="row__m"><b>${esc(d.label || "Device")}</b><span>First ${when(d.first_at)} · last used ${ago(d.last_at)}</span></div><div class="row__a"><button class="mini" data-drm="${esc(d.device_id)}">Remove</button></div></div>`).join("") || `<div class="empty">Not signed in on any device yet.</div>`}
      <h4 class="sp-h">Attendance</h4>
      ${a.length ? `<div class="sp-dots">${a.slice(0, 40).reverse().map(x => `<i class="${x.s}" title="${esc(x.d)}: ${x.s}"></i>`).join("")}</div>${(p.alerts || []).length ? `<p class="hint" style="color:var(--bad)">3-absence alert sent to parents (${esc(p.alerts[0])}).</p>` : ""}` : `<div class="empty">No marked classes yet.</div>`}
      <h4 class="sp-h">Results</h4>
      ${res.length ? res.slice(0, 12).map(x => `<div class="row"><div class="row__m"><b>${esc(x.paper)}</b><span>${x.mode === "test" ? "Test" : "Practice"} · ${when(x.at)}${x.comment ? " · " + esc(x.comment) : ""}</span></div><span class="pill ${x.status === "approved" ? "pill--on" : "pill--warn"}">${x.status === "approved" ? x.marks + "/" + x.max : "returned"}</span></div>`).join("") : `<div class="empty">No marked papers yet.</div>`}
      ${isAdmin() ? `<h4 class="sp-h">AI checks this month</h4><div class="sp-ai" id="spAi"><span class="hint">Loading…</span></div>` : `<h4 class="sp-h">Extra AI checks</h4>
      <div class="sp-xtra" id="spX"><p class="hint" id="spXn">Loading…</p>
        <form id="spXf" class="sp-xtra__f" novalidate>
          <label>Practice <select id="spXp">${[0, 1, 2, 3, 5, 10, 15, 20].map(n => `<option${n === 2 ? " selected" : ""}>${n}</option>`).join("")}</select></label>
          <label>Tests <select id="spXt">${[0, 1, 2, 3, 4].map(n => `<option>${n}</option>`).join("")}</select></label>
          <input id="spXr" maxlength="300" placeholder="Why (optional), e.g. preparing for mocks">
          <button class="mini mini--ok" type="submit">Give</button></form></div>`}
      <div class="sp-act"><button class="mini" data-pnew>New password</button>${isAdmin() ? `<button class="mini mini--bad" data-pdel>Delete student</button>` : ""}</div>`;
    const drawAiLimit = async () => {
      const box = b.querySelector("#spAi"); if (!box) return;
      const { data: q } = await sb.rpc("student_ai", { p_student: id });
      if (!q || !q.ok) { box.innerHTML = ""; return; }
      box.innerHTML = `<span class="meter${q.used >= q.limit ? " meter--full" : ""}"><i style="width:${q.limit ? Math.min(100, q.used / q.limit * 100) : 100}%"></i></span>
        <span><b>${q.used}</b> of ${q.limit} used${q.custom ? " (custom limit)" : ""}${q.budget_rs != null ? ` · ${rs(+q.cost_rs)} of Rs ${Math.round(+q.budget_rs)}` : ""}</span>
        <div class="stepper"><button class="mini" data-ailim="-1" aria-label="One check fewer"${q.limit <= 0 ? " disabled" : ""}>−</button><b>${q.limit}</b><button class="mini" data-ailim="1" aria-label="One check more"${q.limit >= (q.max || 30) ? " disabled" : ""}>+</button></div>
        ${q.custom ? `<button class="mini" data-ailim="def">Back to ${q.default}</button>` : ""}`;
      box.dataset.limit = q.limit;
    };
    drawAiLimit();
    /* TAs: extra checks from their own 100 a month (Sir has no pool), at most 20 practice + 4 tests per student a month */
    const drawX = async () => { const n = b.querySelector("#spXn"); if (!n) return; const { data: x } = await sb.rpc("ta_extra_left");
      n.textContent = x && x.ok ? `You can give ${Math.max(0, x.cap - x.used)} more of your ${x.cap} extra checks this month (all your students together).` : ""; };
    drawX();
    const xf = b.querySelector("#spXf");
    if (xf) xf.addEventListener("submit", async e => {
      e.preventDefault();
      const pr = +b.querySelector("#spXp").value, te = +b.querySelector("#spXt").value;
      if (!pr && !te) return toast("Choose how many checks", 1);
      const { data: x } = await sb.rpc("ta_give_extra", { p_student: id, p_practice: pr, p_tests: te, p_reason: b.querySelector("#spXr").value.trim() || null });
      if (!x || !x.ok) return toast(x && x.reason === "ta_cap" ? `Only ${x.left} of your ${x.cap} left this month` : x && x.reason === "extra_max" ? "That's more than 20 extra checks (or 4 tests) for one student this month" : x && x.reason === "campus_not_yours" ? "This student isn't at your campus" : "Couldn't give them", 1);
      toast(`${p.name} now has ${x.limit} practice ${x.limit === 1 ? "check" : "checks"} and ${x.test_limit} ${x.test_limit === 1 ? "test" : "tests"} this month`);
      b.querySelector("#spXr").value = ""; drawX();
    });
    b.onclick = async e => {
      const al = e.target.closest("[data-ailim]");
      if (al) {
        const cur = +b.querySelector("#spAi").dataset.limit, v = al.dataset.ailim === "def" ? null : Math.max(0, cur + +al.dataset.ailim);
        const { data: r } = await sb.rpc("set_student_ai_limit", { p_student: id, p_limit: v });
        if (!r || !r.ok) return aiRefused(r);
        toast(`${p.name}: ${r.limit} AI checks this month`); return drawAiLimit();
      }
      const m = e.target.closest("[data-dmax]");
      if (m) { const x = (await sb.rpc("set_max_devices", { p_student: id, p_max: p.max_devices + +m.dataset.dmax })).data; if (!x || !x.ok) return toast("Couldn't change it", 1); toast("Now " + (p.max_devices + +m.dataset.dmax) + " devices allowed"); if (r) r.max_devices = p.max_devices + +m.dataset.dmax; return openStudent(id); }
      const one = e.target.closest("[data-drm]"), all = e.target.closest("[data-dall]");
      if (one || all) {
        if (all && !(await ask({ title: `Reset all of ${p.name}'s devices?`, text: "They sign in again on the phones they use.", ok: "Reset devices" }))) return;
        const { data: x, error } = await sb.rpc("reset_devices", { p_student: id, p_device: one ? one.dataset.drm : null });
        if (error || !x || !x.ok) return toast(error && /function/i.test(error.message) ? "Device reset needs the last database step (see setup notes)." : "Couldn't reset", 1);
        toast(all ? "Devices reset" : "Device removed"); return openStudent(id);
      }
      if (e.target.closest("[data-pnew]")) {
        if (!(await ask({ title: `Give ${p.name} a new password?`, text: "The old one stops working straight away.", ok: "New password" }))) return;
        const x = await fn("admin-users", { action: "reset_password", user_id: id });
        if (!x || !x.ok) return toast(REASON[x && x.reason] || "Couldn't reset it", 1);
        modal("New password", credCard("student", x.name, x.login_id, x.password, x.phone, x.email, x.mailed));
      }
      if (e.target.closest("[data-pdel]")) {
        if (!(await ask({ title: `Delete ${p.name} for good?`, text: "Their login, attendance and papers are removed. If their parent has no other children here, the parent login goes too. This can't be undone.", ok: "Delete", danger: true, word: "DELETE" }))) return;
        const x = await fn("admin-users", { action: "delete_user", user_id: id });
        if (!x || !x.ok) return toast("Couldn't delete", 1);
        closeModal(); toast(x.parents_removed && x.parents_removed.length ? `Deleted, with their parent login ${x.parents_removed.join(", ")}` : "Student deleted");
        loadStats(); LOADED.students && LOAD.students();
      }
    };
  }

  /* ================================================================= CSV EXPORTS (open in Excel or Google Sheets) */
  /* ---------- student activity: time on the website, checks, scores ---------- */
  let ACT = null, ACT_DAYS = 7, ACT_Q = "", ACT_SORT = "m_period";
  const AREA_N = { lectures: "Watching lectures", books: "Notes and books", papers: "Past papers", practice: "Timed practice", ai_checker: "AI checker", portal: "Portal", website: "Website pages" };
  const hm = m => { m = Math.round(+m || 0); return m < 60 ? `${m} min` : `${Math.floor(m / 60)} h${m % 60 ? " " + (m % 60) + " m" : ""}`; };
  const seen = t => t ? ago(t) : "never";
  async function loadAct() {
    const host = $("#actHost"); if (!host) return;
    if (!ACT) host.innerHTML = skel(3);
    const { data, error } = await sb.rpc("activity_dashboard", { p_days: ACT_DAYS });
    if (error || !data || !data.ok) { host.innerHTML = `<div class="empty">Couldn't load student activity. Try again.</div>`; return; }
    ACT = data; drawAct();
  }
  function drawAct() {
    const d = ACT, host = $("#actHost"); if (!d || !host) return;
    const per = d.days === 1 ? "24 hours" : d.days + " days", mine = d.scope !== "all";
    $("#actS").textContent = mine ? `Your campus students: how long they spend on the website and portal, and who's doing the most. Time counts only while a student is signed in and actually using a page.`
      : "How long students spend on the website and portal, what they use, and who's doing the most. Time counts only while a student is signed in and actually using a page, never a tab left open.";
    const stat = (v, t, h) => `<div class="stat"${h ? ` title="${esc(h)}"` : ""}><b>${v}</b><span>${t}</span></div>`;
    const kpi = `<div class="stats act-kpi">
      ${stat(`${d.active_24}<small>/${d.students}</small>`, "Active in 24 hours")}
      ${stat(hm(d.minutes_24), "Time in 24 hours")}
      ${stat(d.checks_24, "AI checks in 24 hours", `${d.checkers_24} students used them`)}
      ${stat(d.tests_24, "Tests in 24 hours")}
      ${d.days > 1 ? stat(`${d.active_period}<small>/${d.students}</small>`, `Active in ${per}`) : ""}
      ${d.days > 1 ? stat(hm(d.minutes_period), `Time in ${per}`) : ""}
      ${stat(d.checks_month, "AI checks this month")}</div>`;
    const days = d.by_day || [], top = Math.max(1, ...days.map(x => +x.minutes));
    const chart = days.length > 1 ? `<div class="act-ch" aria-label="Minutes each day">${days.map(x => `<span title="${esc(fmtDay(x.day))}: ${hm(x.minutes)}, ${x.active} active"><i style="height:${Math.max(x.minutes ? 4 : 1, x.minutes / top * 100)}%"></i><small>${esc(fmtDay(x.day, days.length > 10))}</small></span>`).join("")}</div>` : "";
    const ar = d.areas || [], amax = Math.max(1, ...ar.map(a => +a.minutes));
    const areas = ar.length ? ar.map(a => `<div class="hbar"><span class="hbar__n">${esc(AREA_N[a.area] || a.area)}</span><span class="hbar__t"><i style="width:${Math.max(2, a.minutes / amax * 100)}%"></i></span><span class="hbar__v"><b>${hm(a.minutes)}</b></span></div>`).join("") : `<div class="empty">No time recorded in the last ${per} yet.</div>`;
    const who = s => `<span class="act-who"><b>${esc(s.full_name || "Student")}</b><small>${esc(s.login_id || "")}${!mine && s.campus ? " · " + esc(s.campus) : ""}</small></span>`;
    const top10 = (t, list, val, none) => `<div class="act-top"><h4>${t}</h4>${list && list.length ? `<ol>${list.map(s => `<li>${who(s)}<span class="act-v">${val(s)}</span></li>`).join("")}</ol>` : `<p class="hint">${none}</p>`}</div>`;
    const tops = `<div class="grid3 act-tops">
      ${top10("Most attention", d.top_time, s => hm(s.m_period), `No time recorded in ${per}.`)}
      ${top10("Most AI checks", d.top_checks, s => `${s.checks_month}<small> this month</small>`, "No AI checks this month yet.")}
      ${top10("Highest scores", d.top_marks, s => `${Math.round(s.avg30)}%<small> · ${s.marked30} ${s.marked30 === 1 ? "paper" : "papers"}</small>`, "Needs at least 2 marked papers in 30 days.")}</div>`;
    host.innerHTML = `${kpi}
      <div class="grid2 act-two"><div><h4 class="act-h">Time each day</h4>${chart || `<p class="hint">Pick 7 or 30 days to see each day.</p>`}</div><div><h4 class="act-h">What they spent it on</h4>${areas}</div></div>
      <h4 class="act-h">Top 10 · ${per}</h4>${tops}
      <div class="act-list"><div class="card__h"><h4 class="act-h">Every student</h4><span class="sp"><input class="act-q" id="actQ" type="search" placeholder="Search name or ID" value="${esc(ACT_Q)}" aria-label="Search students"></span></div><div id="actRows"></div></div>`;
    drawActRows();
  }
  function fmtDay(day, short) { const t = new Date(day + "T00:00:00"); return short ? String(t.getDate()) : t.toLocaleDateString("en-GB", { weekday: "short", day: "numeric" }); }
  function actRows() {
    const q = ACT_Q.toLowerCase();
    return (ACT.list || []).filter(s => !q || (s.full_name || "").toLowerCase().includes(q) || (s.login_id || "").toLowerCase().includes(q))
      .sort((a, b) => ACT_SORT === "name" ? String(a.full_name).localeCompare(b.full_name) : ACT_SORT === "last_at" ? new Date(b.last_at || 0) - new Date(a.last_at || 0) : (+b[ACT_SORT] || 0) - (+a[ACT_SORT] || 0));
  }
  function drawActRows() {
    const el = $("#actRows"); if (!el || !ACT) return;
    const per = ACT.days === 1 ? "24 h" : ACT.days + " days", rows = actRows();
    const th = (k, t) => `<th><button type="button" class="act-sort${ACT_SORT === k ? " on" : ""}" data-asort="${k}">${t}</button></th>`;
    el.innerHTML = rows.length ? `<div class="scrollx"><table class="tbl act-tbl"><thead><tr>${th("name", "Student")}${th("m_period", "Time · " + per)}${th("m_24", "24 h")}${th("checks_month", "Checks · month")}${th("avg30", "Average · 30 days")}${th("last_at", "Last seen")}</tr></thead><tbody>
      ${rows.slice(0, 300).map(s => `<tr class="${s.m_period ? "" : "act-quiet"}"><td>${`<span class="act-who"><b>${esc(s.full_name || "Student")}</b><small>${esc(s.login_id || "")}${ACT.scope === "all" && s.campus ? " · " + esc(s.campus) : ""}</small></span>`}</td><td><b>${hm(s.m_period)}</b></td><td>${hm(s.m_24)}</td><td>${s.checks_month || 0}${s.checks_24 ? ` <small class="hint">(${s.checks_24} today)</small>` : ""}</td><td>${s.avg30 != null ? Math.round(s.avg30) + "%" : "–"}</td><td>${seen(s.last_at)}</td></tr>`).join("")}</tbody></table></div>`
      : `<div class="empty">${ACT_Q ? "No student matches that search." : "No students yet."}</div>`;
  }
  document.addEventListener("click", e => {
    const r = e.target.closest("#actRange [data-ad]");
    if (r) { ACT_DAYS = +r.dataset.ad; $$("#actRange .mini").forEach(x => x.classList.toggle("mini--on", x === r)); return loadAct(); }
    const so = e.target.closest("[data-asort]"); if (so) { ACT_SORT = so.dataset.asort; return drawActRows(); }
    if (e.target.closest("#csvAct") && ACT) csv("student-activity", ["Name", "Login ID", "Campus", `Minutes (${ACT.days} days)`, "Minutes (24 h)", "AI checks this month", "AI checks (24 h)", "Average % (30 days)", "Marked papers (30 days)", "Last seen"],
      actRows().map(s => [s.full_name, s.login_id, s.campus, Math.round(s.m_period || 0), Math.round(s.m_24 || 0), s.checks_month || 0, s.checks_24 || 0, s.avg30 != null ? Math.round(s.avg30) : "", s.marked30 || 0, s.last_at ? new Date(s.last_at).toLocaleString("en-GB") : ""]));
  });
  document.addEventListener("input", e => { if (e.target.id === "actQ") { ACT_Q = e.target.value.trim(); drawActRows(); } });

  function csv(name, head, rows) {
    /* cells that start like a formula are made plain text, so a name like "=cmd" can't run in Excel */
    const cell = v => { let t = v == null ? "" : String(v); if (/^[=+\-@\t\r]/.test(t)) t = "'" + t; return /[",\n\r]/.test(t) ? '"' + t.replace(/"/g, '""') + '"' : t; };
    const body = [head].concat(rows).map(r => r.map(cell).join(",")).join("\r\n");
    const a = document.createElement("a"); a.href = URL.createObjectURL(new Blob(["\ufeff" + body], { type: "text/csv;charset=utf-8" }));
    a.download = `${name}-${todayPK()}.csv`; document.body.appendChild(a); a.click();
    setTimeout(() => { URL.revokeObjectURL(a.href); a.remove(); }, 800);
    toast(rows.length + (rows.length === 1 ? " row" : " rows") + " exported");
  }
  const dt = t => t ? new Date(t).toLocaleString("en-GB", { timeZone: "Asia/Karachi", day: "2-digit", month: "short", year: "numeric", hour: "2-digit", minute: "2-digit" }) : "";
  $("#csvStudents").addEventListener("click", async () => {
    if (!SROWS.length) await (LOAD._stu || LOAD.students());
    csv("students", ["Student ID", "Name", "WhatsApp", "Email", "Campus", "Syllabus", "Exam session", "School", "Parent ID", "Parent phone", "Status", "Joined", "Last signed in", "Devices allowed"],
      filteredStudents().map(r => { const par = (r.parents || []).map(x => x.parent).filter(Boolean)[0] || {};
        return [r.p.login_id, r.p.full_name, r.p.phone, r.p.email, campusName(r.campus_id), r.syllabus, r.exam_session, r.school, par.login_id, par.phone || r.parent_phone, r.p.status, r.joined_at, dt(r.p.last_seen_at), r.max_devices]; }));
  });
  $("#csvResults").addEventListener("click", async () => {
    const { data, error } = await sb.from("submissions").select("paper, mode, status, final_marks, ai_max, teacher_comment, created_at, reviewed_at, campus_id, st:students!inner(p:profiles!students_id_fkey(login_id, full_name))")
      .in("status", ["approved", "returned"]).order("reviewed_at", { ascending: false }).limit(5000);
    if (error) return toast(error.message, 1);
    csv("results", ["Student ID", "Name", "Campus", "Paper", "Type", "Status", "Marks", "Out of", "Comment", "Sent", "Marked"],
      (data || []).map(x => [x.st && x.st.p && x.st.p.login_id, x.st && x.st.p && x.st.p.full_name, campusName(x.campus_id), x.paper, x.mode, x.status, x.final_marks, x.ai_max || 50, x.teacher_comment, dt(x.created_at), dt(x.reviewed_at)]));
  });
  $("#csvQueries").addEventListener("click", () => {
    const owner = id => { const t = (TROWS || []).find(x => x.assistant_id === id); return t ? t.full_name + " (" + t.login_id + ")" : ""; };
    csv("queries", ["Received", "Name", "WhatsApp", "Email", "Parent phone", "Syllabus", "Session", "Campus", "School", "GR no.", "Status", "With", "Note"],
      QROWS.map(q => [dt(q.created_at), q.name, q.phone, q.email, q.parent_phone, q.syllabus, q.exam_session, q.campus_id ? campusName(q.campus_id) : q.campus_text, q.school, q.gr_no, q.status, owner(q.assigned_to), q.note]));
  });
  /* one row per student, one column per marked class day of the month: P / A / L */
  $("#csvAtt").addEventListener("click", async () => {
    const cid = $("#aCampus").value, month = ($("#aDate").value || todayPK()).slice(0, 7);
    if (!cid) return toast("Pick a campus first", 1);
    const end = new Date(+month.slice(0, 4), +month.slice(5, 7), 0).getDate();
    const [{ data: st }, { data: at }] = await Promise.all([
      sb.from("students").select("id, p:profiles!students_id_fkey(login_id, full_name)").eq("campus_id", cid),
      sb.from("attendance").select("student_id, class_date, status").eq("campus_id", cid).gte("class_date", month + "-01").lte("class_date", month + "-" + end)]);
    const days = [...new Set((at || []).map(x => x.class_date))].sort();
    const map = {}; (at || []).forEach(x => { map[x.student_id + x.class_date] = x.status; });
    const rows = (st || []).filter(x => x.p).sort((a, b) => a.p.full_name.localeCompare(b.p.full_name)).map(x => {
      const m = days.map(d => ({ present: "P", absent: "A", late: "L" })[map[x.id + d]] || "");
      return [x.p.login_id, x.p.full_name].concat(m, [m.filter(v => v === "P").length, m.filter(v => v === "A").length, m.filter(v => v === "L").length]);
    });
    csv(`attendance-${campusName(cid).replace(/[^A-Za-z0-9]+/g, "-")}-${month}`, ["Student ID", "Name"].concat(days.map(d => d.slice(8) + " " + new Date(d + "T00:00").toLocaleDateString("en-GB", { month: "short" })), ["Present", "Absent", "Late"]), rows);
  });
  $("#csvLog").addEventListener("click", async () => {
    const { data, error } = await sb.from("activity_log").select("at, action, entity, entity_id, actor_role, detail, actor:profiles!activity_log_actor_id_fkey(login_id, full_name)").order("at", { ascending: false }).limit(5000);
    if (error) return toast(error.message, 1);
    csv("activity", ["When", "Who", "ID", "Role", "What", "Details"], (data || []).map(l => [dt(l.at), l.actor && l.actor.full_name, l.actor && l.actor.login_id, l.actor_role, ACTION[l.action] || (l.action + " " + (l.entity || "")), l.detail ? JSON.stringify(l.detail).slice(0, 500) : ""]));
  });

  /* ================================================================= FEE SLIPS · AI, EMAILS, EXTEND ACCESS (0079) */
  let FEEAI = null;
  async function loadFeeAi() {
    const { data: f } = await sb.rpc("fee_ai_admin"); if (!f || !f.ok) { $("#feeAiCard").hidden = true; return; }
    FEEAI = f; $("#feeAiCard").hidden = false;
    $("#feeAiState").innerHTML = f.on ? `<span class="pill pill--on">On</span>` : `<span class="pill">Off · TAs check by eye</span>`;
    $("#feeAiToggle").textContent = f.on ? "Turn off" : "Turn on"; $("#feeAiToggle").hidden = !f.sir;
    const m = f.month, ml = f.mail;
    $("#feeAiBody").innerHTML = `<div class="kv fee-kv">
        <div><b>${m.checked}</b><span>slips checked this month</span></div>
        <div><b>${m.auto}</b><span>approved by AI</span></div>
        <div><b>${m.to_ta}</b><span>sent to a TA</span></div>
        <div><b>${m.wrong}</b><span>marked wrong by a TA</span></div>
        ${m.cost_rs != null ? `<div><b>${rs2(+m.cost_rs)}</b><span>this month (${m.gate} quick photo checks included)</span></div>` : ""}
      </div>
      <h4 class="fee-h">Login emails <small class="hint">· ${f.cap} a day. 35 or fewer left: parents go on WhatsApp. 15 or fewer: only logins the AI makes are emailed</small></h4>
      <div class="kv fee-kv"><div><b>${ml.today}</b><span>today</span></div><div><b>${ml.week}</b><span>last 7 days</span></div><div><b>${ml.month}</b><span>this month</span></div>
        <div><b>${ml.queued}</b><span>waiting</span></div><div><b class="${ml.failed ? "bad" : ""}">${ml.failed}</b><span>failed this month</span></div></div>
      <div class="fld fee-grace"><label for="feeGrace">Grace period after a month ends <small>(days)</small></label>
        <span class="row__a"><input id="feeGrace" type="number" min="0" max="60" value="${f.grace}" style="max-width:90px"${f.sir ? "" : " disabled"}>${f.sir ? `<button class="mini" type="button" id="feeGraceGo">Save</button>` : ""}</span>
        <span class="hint">A slip opens the portal for 30 days from its date, plus these days. Slips older than that make no login. Minimum fee read from a slip: Rs ${f.min_rs}.</span></div>`;
    $("#feeGraceGo")?.addEventListener("click", async () => {
      const { data } = await sb.rpc("fee_ai_set", { p_on: null, p_grace: +$("#feeGrace").value }); toast(data && data.ok ? "Grace period saved" : "Couldn't save", !(data && data.ok)); loadFeeAi();
    });
  }
  $("#feeAiToggle").addEventListener("click", async () => {
    if (!FEEAI) return;
    if (FEEAI.on && !(await ask({ title: "Turn off AI fee-slip checks?", text: "New slips go to the campus TAs to check by eye, as before. Nothing already approved changes.", ok: "Turn off" }))) return;
    const { data } = await sb.rpc("fee_ai_set", { p_on: !FEEAI.on, p_grace: null }); toast(data && data.ok ? (FEEAI.on ? "AI fee checks off" : "AI fee checks on") : "Couldn't change it", !(data && data.ok)); loadFeeAi();
  });
  /* extend access for a whole group (Sir: any campus or everyone; a TA: their own campuses) */
  async function fillExt() {
    const cs = isAdmin() ? CAMPUSES.filter(c => c.active && c.kind !== "crash") : CAMPUSES.filter(c => MYCAMPUS.includes(c.id));
    $("#extCampus").innerHTML = (isAdmin() ? `<option value="">Everyone, every campus</option>` : "") + cs.map(c => `<option value="${c.id}">${esc(c.name)}</option>`).join("");
    const { data } = await sb.from("students").select("exam_session").not("exam_session", "is", null).limit(1000);
    const ss = [...new Set((data || []).map(x => x.exam_session))].sort();
    $("#extSession").innerHTML = `<option value="">Every session</option>` + ss.map(x => `<option>${esc(x)}</option>`).join("");
  }
  $("#fExt").addEventListener("submit", async e => {
    e.preventDefault();
    const p = { campus: $("#extCampus").value || null, session: $("#extSession").value || null, days: +$("#extDays").value, reason: $("#extWhy").value.trim() };
    if (!(p.days >= 1 && p.days <= 120)) return toast("Enter 1 to 120 days", 1);
    const { data: pv } = await sb.rpc("access_extend", { p: { ...p, preview: true } });
    if (!pv || !pv.ok) return toast("Couldn't count the students", 1);
    if (!(await ask({ title: `Give ${pv.count} student${pv.count === 1 ? "" : "s"} ${p.days} more days?`, text: `${p.campus ? campusName(p.campus) : "Every campus"}${p.session ? " · " + p.session : ""}. Locked students are opened again and everyone is told${p.reason ? ` (“${p.reason}”)` : ""}.`, ok: "Extend access" }))) return;
    const { data } = await sb.rpc("access_extend", { p });
    if (!data || !data.ok) return toast("Couldn't extend it", 1);
    toast(`${data.count} student${data.count === 1 ? "" : "s"} have ${p.days} more days`); $("#extWhy").value = "";
  });
  { const old = LOAD.students; LOAD.students = (...a) => { fillExt().catch(() => {}); return old(...a); }; }


  /* ================================================================= ORDERS, CHECKS, FREE CHECKS, READERS, NEW YEAR (0091–0093) */
  const rsN = n => "Rs " + Number(n || 0).toLocaleString("en-PK");
  const ORD = { new: "New", waiting_slip: "No slip yet", paid: "Paid", dispatched: "Sent", collected: "Collected", done: "Done", cancelled: "Cancelled" };
  const SLIP = { waiting: "Slip being read", sent: "Slip being read", ok: "Payment right", doubtful: "Check the slip", not_slip: "Not a payment", unpaid: "Short or failed", dup: "Used before", old: "Old slip", failed: "Couldn't read", off: "Checker off" };
  async function loadShop() { loadOrders(); loadShopSet(); loadFreeAdm(); loadReaders(); if (isSir()) loadYear(); }
  async function loadOrders() {
    const kind = $("#ordKind").value, st = $("#ordState").value;
    let q = sb.from("queries").select("id, created_at, kind, name, phone, parent_phone, email, items, sections, amount_rs, pay_method, delivery, address, city, campus_id, order_state, ai_state, ai, exam_session, student_id, mail_state, slip_path")
      .in("kind", kind ? [kind] : ["course", "book"]).not("amount_rs", "is", null).order("created_at", { ascending: false }).limit(150);
    if (st === "open") q = q.in("order_state", ["new", "paid", "dispatched"]); else if (st === "done") q = q.in("order_state", ["done", "collected", "cancelled"]);
    const { data, error } = await q;
    if (error) { $("#ordBody").innerHTML = `<p class="hint">${esc(error.message)}</p>`; return; }
    if (!data || !data.length) { $("#ordBody").innerHTML = `<p class="hint">No orders here yet.</p>`; return; }
    $("#ordBody").innerHTML = `<div class="tbl-w"><table class="tbl ord-t"><thead><tr><th>#</th><th>Who</th><th>What</th><th>Amount</th><th>How</th><th>State</th><th></th></tr></thead><tbody>${data.map(o => {
      const what = o.kind === "course" ? "Lectures · " + (o.sections || []).map(x => "S" + x).join(", ") : (o.items || []).map(i => `${esc(i.title || i.id)}${i.q > 1 ? " ×" + i.q : ""}`).join("<br>");
      const how = o.pay_method === "bank" ? "Bank transfer" : o.pay_method === "cod" ? "Cash on delivery" : "Pay at campus";
      const where = o.delivery === "courier" ? `Courier · ${esc(o.city || "")}<br><small>${esc(o.address || "")}</small>` : o.delivery === "campus" ? `Collect · ${esc(campusName(o.campus_id) || "")}` : (o.exam_session ? esc(o.exam_session) : "");
      const slip = o.pay_method === "bank" && o.ai_state ? `<br><span class="pill${o.ai_state === "ok" ? " pill--on" : ["doubtful", "unpaid", "dup", "not_slip", "old"].includes(o.ai_state) ? " pill--bad" : ""}" title="${esc((o.ai && o.ai.reason) || "")}">${SLIP[o.ai_state] || o.ai_state}</span>` : "";
      const acts = o.kind === "book" ? ["dispatched", "collected", "done", "cancelled"].filter(x => x !== o.order_state).map(x => `<button class="mini" type="button" data-ord="${o.id}" data-st="${x}">${ORD[x]}</button>`).join("")
        : (o.ai_state && o.ai_state !== "ok" && o.order_state !== "paid" ? `<button class="mini" type="button" data-grant="${o.id}">Payment is right: open the lectures</button>` : "");
      return `<tr><td>${o.id}<br><small>${dt(o.created_at)}</small></td><td><b>${esc(o.name)}</b><br><small>${esc(o.phone)}${o.parent_phone ? " · parent " + esc(o.parent_phone) : ""}<br>${esc(o.email || "")}</small></td><td>${what}</td><td>${rsN(o.amount_rs)}</td><td>${how}<br><small>${where}</small>${slip}</td><td>${ORD[o.order_state] || o.order_state || ""}${o.mail_state === "sent" ? "<br><small>Email sent</small>" : ""}</td><td class="ord-a">${acts}${isAdmin() ? DELBTN(`data-orddel="${o.id}" data-name="${esc(o.name)}" data-slip="${esc(o.slip_path || "")}"`, "Delete") : ""}</td></tr>`;
    }).join("")}</tbody></table></div>`;
  }
  $("#ordKind").addEventListener("change", loadOrders); $("#ordState").addEventListener("change", loadOrders);
  document.addEventListener("click", async e => {
    const b = e.target.closest("[data-ord]");
    if (b) { const { data } = await sb.rpc("order_set_state", { p_query: +b.dataset.ord, p_state: b.dataset.st, p_note: null }); toast(data && data.ok ? "Order updated" : "Couldn't update it", !(data && data.ok)); loadOrders(); return; }
    const od = e.target.closest("[data-orddel]");
    if (od) { if (await deleteQuery(+od.dataset.orddel, od.dataset.name, "order", od.dataset.slip, "Anything already opened or sent stays.")) loadOrders(); return; }
    const g = e.target.closest("[data-grant]");
    if (g) {
      if (!(await ask({ title: "Open these lectures by hand?", text: "Only if you've checked the money reached Sir's account. The student's login is made (or their sections added) and emailed.", ok: "Open them" }))) return;
      const { data: s0 } = await sb.from("queries").select("student_id").eq("id", +g.dataset.grant).maybeSingle();
      if (!s0 || !s0.student_id) { toast("Make the login from Queries first, then press this again.", 1); return; }
      const { data } = await sb.rpc("course_grant", { p_query: +g.dataset.grant, p_student: s0.student_id }); toast(data && data.ok ? "Lectures opened" : "Couldn't open them", !(data && data.ok)); loadOrders();
    }
  });
  let SHOP = null;
  async function loadShopSet() {
    const { data, error } = await sb.rpc("shop_settings"); if (error || !data) { $("#shopBody").innerHTML = `<p class="hint">${esc(error ? error.message : "Not available yet")}</p>`; return; }
    SHOP = data; const sir = isSir(), dis = sir ? "" : " disabled";
    $("#shopState").innerHTML = data.fee_ai_on === "on" ? `<span class="pill pill--on">Slip checker on</span>` : `<span class="pill">Slip checker off</span>`;
    const num = (id, label, v, hint) => `<div class="fld"><label for="${id}">${label}</label><input id="${id}" type="number" min="0" max="300" value="${v}" style="max-width:100px"${dis}><span class="hint">${hint}</span></div>`;
    $("#shopBody").innerHTML = `<div class="sh-grid">
        ${num("shMonth", "Campus students · checks a month", data.month_checks, "Refills on the 1st of every month.")}
        ${num("shSec", "Recorded lectures · checks per section", data.section_checks, "Until their exam.")}
        ${num("shAll", "All 8 sections · checks", data.all_checks, "Instead of 8 × the per-section number.")}
        ${num("shFree", "Free checks on the website", data.free_checks, "Per student, counted by number, email and phone.")}
        <div class="fld"><label for="shOn">Slip checker</label><select id="shOn"${dis}><option value="on"${data.fee_ai_on === "on" ? " selected" : ""}>On: reads every slip</option><option value="off"${data.fee_ai_on !== "on" ? " selected" : ""}>Off: the team checks by eye</option></select></div>
        <div class="fld"><label for="shModel">Which checker reads slips</label><select id="shModel"${dis}><option value="careful"${data.fee_model !== "standard" ? " selected" : ""}>Careful (Sonnet)</option><option value="standard"${data.fee_model === "standard" ? " selected" : ""}>Standard (Haiku), cheaper</option></select></div>
      </div>
      ${sir ? `<button class="btn" type="button" id="shSave">Save</button>` : ""}
      <div class="pay-acct"><h4>Account all payments go to</h4>
        <p class="hint">Shown on every payment step of the website (lectures, notes, online crash courses and workshops). The slip checker matches every slip to this account, so change it here the moment the account changes.</p>
        <div class="grid2">
          <div class="fld"><label for="payT">Account title</label><input id="payT" maxlength="80" value="${esc(data.pay_title || "")}"${dis}></div>
          <div class="fld"><label for="payI">IBAN</label><input id="payI" maxlength="34" value="${esc(data.pay_iban || "")}"${dis} style="font-family:ui-monospace,monospace"></div>
          <div class="fld"><label for="payB">Bank &amp; branch</label><input id="payB" maxlength="120" value="${esc(data.pay_bank || "")}"${dis}></div>
          <div class="fld"><label for="payN">Account number (optional)</label><input id="payN" maxlength="24" inputmode="numeric" value="${esc(data.pay_number || "")}"${dis}></div>
        </div>
        ${sir ? `<button class="btn btn--ghost" type="button" id="paySave">Change the account…</button>` : `<p class="hint">Only Sir can change this.</p>`}
      </div>`;
    $("#paySave")?.addEventListener("click", async () => {
      const p = { title: $("#payT").value, iban: $("#payI").value, bank: $("#payB").value, number: $("#payN").value };
      if (!/^PK\d{2}[A-Z]{4}[0-9A-Z]{16}$/.test(p.iban.replace(/\s/g, "").toUpperCase())) return toast("That IBAN doesn't look right: PK, 2 digits, 4 letters, then 16 more.", 1);
      if (!(await ask({ title: "Change the payment account?", text: `From now on every student pays to ${p.title.toUpperCase()} · ${p.iban.replace(/\s/g, "").toUpperCase()}. Slips sent to the old account will be marked for a check by eye.`, ok: "Continue" }))) return;
      const f = await totpFactor(); if (!f) return toast("Set up your authenticator app first (Settings → 2-step sign-in).", 1);
      const code = await ask({ title: "Enter the code from your authenticator app", text: "Changing the payment account needs a fresh code.", ok: "Check the code", input: { label: "6-digit code", placeholder: "123456" } });
      if (!code || !/^\d{6}$/.test(String(code).trim())) return toast("Enter the 6-digit code.", 1);
      const bad = await verifyCode(f.id, String(code).trim()); if (bad) return toast(bad, 1);
      const { data: r, error } = await sb.rpc("pay_details_set", { p });
      const why = { code_needed: "The code has expired. Try again.", title: "Add the account title.", iban: "That IBAN doesn't look right.", bank: "Add the bank and branch.", number: "That account number doesn't look right." };
      if (error || !r || !r.ok) return toast(error ? error.message : why[r && r.reason] || "Couldn't change it.", 1);
      toast("Saved. The website and the slip checker use the new account now."); loadShopSet();
    });
    $("#shSave")?.addEventListener("click", async () => {
      const p = { month_checks: $("#shMonth").value, section_checks: $("#shSec").value, all_checks: $("#shAll").value, free_checks: $("#shFree").value, fee_ai_on: $("#shOn").value, fee_model: $("#shModel").value };
      const { error } = await sb.rpc("shop_settings_set", { p }); toast(error ? error.message : "Saved. The website shows the new numbers now.", !!error); loadShopSet();
    });
  }
  async function loadFreeAdm() {
    const { data, error } = await sb.rpc("free_check_admin"); if (error || !data) { $("#fcAdmBody").innerHTML = `<p class="hint">${esc(error ? error.message : "")}</p>`; return; }
    $("#fcAdmN").textContent = `${data.month} this month · ${data.limit} each`;
    const rows = data.rows || [];
    $("#fcAdmBody").innerHTML = !rows.length ? `<p class="hint">No free checks yet.</p>` : `<div class="tbl-w"><table class="tbl"><thead><tr><th>#</th><th>Who</th><th>Exam</th><th>Type</th><th>State</th></tr></thead><tbody>${rows.map(r => `<tr><td>FC-${r.id}<br><small>${dt(r.at)}</small></td><td><b>${esc(r.name)}</b><br><small>${esc(r.phone)} · ${esc(r.phone2)}<br>${esc(r.email)}</small></td><td>${esc(r.exam || "")}<br><small>${esc(r.session || "")}</small></td><td>${r.mode === "team" ? "Team, 24 h" : "Instant"}</td><td>${esc(r.status || "")}${r.marks != null ? `<br><b>${r.marks}/${r.max ?? ""}</b>` : ""}${r.seen ? "<br><small>Seen</small>" : ""}</td></tr>`).join("")}</tbody></table></div>`;
  }
  async function loadReaders() {
    const { data, error } = await sb.from("readers").select("id, created_at, name, phone, email, opens, last_at, blocked").order("created_at", { ascending: false }).limit(200);
    if (error) { $("#rdBody").innerHTML = `<p class="hint">${esc(error.message)}</p>`; return; }
    $("#rdN").textContent = `${(data || []).length}${(data || []).length === 200 ? "+" : ""} readers`;
    $("#rdBody").innerHTML = !(data || []).length ? `<p class="hint">Nobody has opened the free notes yet.</p>` : `<div class="tbl-w"><table class="tbl"><thead><tr><th>Who</th><th>Since</th><th>Visits</th><th></th></tr></thead><tbody>${data.map(r => `<tr><td><b>${esc(r.name)}</b><br><small>${esc(r.phone)} · ${esc(r.email)}</small></td><td>${dt(r.created_at)}${r.last_at ? `<br><small>last ${dt(r.last_at)}</small>` : ""}</td><td>${r.opens}</td><td>${isSir() ? `<button class="mini" type="button" data-rdblock="${r.id}" data-b="${r.blocked ? 0 : 1}">${r.blocked ? "Unblock" : "Block"}</button>` : r.blocked ? "Blocked" : ""}</td></tr>`).join("")}</tbody></table></div>`;
  }
  document.addEventListener("click", async e => { const b = e.target.closest("[data-rdblock]"); if (!b) return; const { error } = await sb.from("readers").update({ blocked: b.dataset.b === "1" }).eq("id", +b.dataset.rdblock); toast(error ? error.message : "Saved", !!error); loadReaders(); });
  async function loadYear() {
    $("#yrCard").hidden = false;
    const { data } = await sb.rpc("year_preview");
    if (!data) { $("#yrBody").innerHTML = `<p class="hint">Not available yet.</p>`; return; }
    $("#yrBody").innerHTML = `<div class="kv fee-kv"><div><b>${data.students}</b><span>students</span></div><div><b>${data.parents}</b><span>parents</span></div><div><b>${data.papers}</b><span>papers</span></div><div><b>${data.queries}</b><span>forms and orders</span></div><div><b>${data.free_checks}</b><span>free checks</span></div></div>
      ${data.two_step ? `<button class="btn btn--bad" type="button" id="yrGo">Start a new year…</button>` : `<p class="hint">Set up your authenticator app first (Settings → 2-step sign-in). Starting a new year needs a code from it.</p>`}`;
    $("#yrGo")?.addEventListener("click", startYear);
  }
  async function startYear() {
    if (!(await ask({ title: "Start a new year?", text: "Every student and parent login is deleted, with their papers, marks, checks, attendance, fee slips, orders, free checks and messages. Nobody can undo this, not even the developer. Do this only after the CIE exams, once results and records are saved.", ok: "Continue", danger: true }))) return;
    const f = await totpFactor(); if (!f) return toast("Set up your authenticator app first.", 1);
    const code = await ask({ title: "Enter the code from your authenticator app", text: "The 6-digit code for Sir Fazil's admin.", ok: "Check the code", input: { label: "6-digit code", placeholder: "123456" } });
    if (!code || !/^\d{6}$/.test(String(code).trim())) return toast("Enter the 6-digit code.", 1);
    const bad = await verifyCode(f.id, String(code).trim()); if (bad) return toast(bad, 1);
    if (!(await ask({ title: "Last check: delete this year's students?", text: "Type START NEW YEAR to confirm.", ok: "Start the new year", danger: true, word: "START NEW YEAR" }))) return;
    const { data, error } = await sb.rpc("start_new_year", { p_confirm: "START NEW YEAR" });
    if (error || !data || !data.ok) return toast(error ? error.message : data && data.reason === "code_needed" ? "The code has expired. Start again." : "Couldn't start the new year.", 1);
    toast(`New year started: ${data.students} students and ${data.parents} parents removed.`); loadShop(); loadStats && loadStats();
  }


  /* ================================================================= SEND A NOTIFICATION (0094) */
  const AUD = { everyone: "Everyone", visitors: "Website visitors", students: "Students", parents: "Parents" };
  const BK = { news: "News", crash: "Crash course", workshop: "Workshop", reminder: "Day-before reminder" };
  const bcPrev = () => { $("#bcPT").textContent = $("#bcTitle").value.trim() || "Your title"; $("#bcPB").textContent = $("#bcBody").value.trim() || "Your message"; $("#bcTn").textContent = $("#bcTitle").value.length + "/70"; $("#bcBn").textContent = $("#bcBody").value.length + "/220"; };
  ["#bcTitle", "#bcBody"].forEach(x => $(x).addEventListener("input", bcPrev));
  $("#bcWhen").addEventListener("change", () => { $("#bcAtF").hidden = $("#bcWhen").value !== "later"; });
  $("#bcKind").addEventListener("change", () => { if ($("#bcKind").value === "crash") $("#bcLink").value = "/crash-course"; });
  async function loadBc() {
    const { data, error } = await sb.rpc("broadcast_admin");
    if (error || !data) { $("#bcList").innerHTML = `<p class="hint">${esc(error ? error.message : "Not available yet")}</p>`; return; }
    $("#bcReach").innerHTML = `<span class="pill">${data.visitors} visitors</span> <span class="pill">${data.students} students</span> <span class="pill">${data.parents} parents</span>`;
    const rows = data.rows || [];
    $("#bcList").innerHTML = !rows.length ? `<p class="hint">Nothing sent yet.</p>` : `<div class="tbl-w"><table class="tbl"><thead><tr><th>When</th><th>Notification</th><th>To</th><th>Reached</th><th></th></tr></thead><tbody>${rows.map(r => `<tr><td>${dt(r.send_at)}<br><small>${r.cancelled ? "Cancelled" : r.sent_at ? "Sent" : "Scheduled"}</small></td><td><span class="pill">${BK[r.kind] || r.kind}</span><br><b>${esc(r.title)}</b>${r.body ? `<br><small>${esc(r.body)}</small>` : ""}</td><td>${AUD[r.audience] || r.audience}</td><td>${r.sent_at ? `${r.sent_people} people · ${r.sent_phones} phones` : "—"}</td><td>${!r.sent_at && !r.cancelled ? `<button class="mini" type="button" data-bccancel="${r.id}">Cancel</button>` : ""}</td></tr>`).join("")}</tbody></table></div>`;
  }
  $("#bcF").addEventListener("submit", async e => {
    e.preventDefault();
    const title = $("#bcTitle").value.trim(); if (title.length < 3) return toast("Add a title", 1);
    const later = $("#bcWhen").value === "later", at = $("#bcAt").value, ev = $("#bcEv").value;
    if (later && !at) return toast("Pick when to send it", 1);
    const p = { kind: $("#bcKind").value, audience: $("#bcAud").value, title, body: $("#bcBody").value.trim(), link: $("#bcLink").value,
      send_at: later ? new Date(at).toISOString() : null, event_at: ev ? new Date(ev).toISOString() : null };
    if (!(await ask({ title: later ? "Schedule this notification?" : "Send this notification now?", text: `“${title}” to ${AUD[p.audience].toLowerCase()}${ev ? ", with a reminder the day before the event" : ""}.`, ok: later ? "Schedule" : "Send" }))) return;
    const { data, error } = await sb.rpc("broadcast_create", { p });
    if (error || !data || !data.ok) return toast(error ? error.message : "Couldn't send it", 1);
    toast(later ? "Scheduled" : "Sent"); $("#bcF").reset(); $("#bcAtF").hidden = true; bcPrev(); loadBc();
  });
  document.addEventListener("click", async e => { const b = e.target.closest("[data-bccancel]"); if (!b) return; const { data } = await sb.rpc("broadcast_cancel", { p_id: +b.dataset.bccancel }); toast(data && data.ok ? "Cancelled" : "Couldn't cancel", !(data && data.ok)); loadBc(); });

  /* ================================================================= INSTALL AS APP */
  let deferred = null;
  function initInstall() {
    if ("serviceWorker" in navigator) navigator.serviceWorker.register("/sw.js").catch(() => {});
    addEventListener("beforeinstallprompt", e => { e.preventDefault(); deferred = e; if (!localStorage.getItem("mfm-inst-later")) $("#instBar").hidden = false; });
    const ios = /iphone|ipad|ipod/i.test(navigator.userAgent) && !navigator.standalone;
    if (ios && !localStorage.getItem("mfm-inst-later")) { $("#instBar").hidden = false; $("#instBar span").textContent = "Install on iPhone: tap Share, then “Add to Home Screen”."; $("#btnInstall").hidden = true; }
  }
  $("#btnInstall").addEventListener("click", async () => { if (!deferred) return; deferred.prompt(); await deferred.userChoice; deferred = null; $("#instBar").hidden = true; });
  $("#btnInstallX").addEventListener("click", () => { $("#instBar").hidden = true; try { localStorage.setItem("mfm-inst-later", "1"); } catch (e) {} });

  /* re-check the session when the app comes back to the front (paused / banned staff are dropped) */
  document.addEventListener("visibilitychange", async () => {
    if (document.hidden || !ME) return;
    const { data } = await sb.rpc("touch_session");
    if (!data || !data.ok || data.status !== "active") { await sb.auth.signOut(); location.reload(); }
    else loadStats();
  });
  sb.auth.onAuthStateChange(ev => { if (ev === "SIGNED_OUT" && ME) location.reload(); });

  start();
})();

/* tab strips: on phones they slide sideways. A fade shows which side has more, the open tab stays in view,
   and on a laptop a narrow strip can be dragged with the mouse (Dec 2026). */
(function () {
  "use strict";
  const sel = ".tabsA, .an-tabs";
  const over = s => s.scrollWidth > s.clientWidth + 2;
  function edge(s) { const m = over(s); s.classList.toggle("sx-l", m && s.scrollLeft > 4); s.classList.toggle("sx-r", m && s.scrollLeft + s.clientWidth < s.scrollWidth - 4); }
  function center(s, smooth) {
    const on = s.querySelector('.on, [aria-selected="true"]'); if (!on || !over(s)) return edge(s);
    const left = on.offsetLeft - (s.clientWidth - on.offsetWidth) / 2;
    s.scrollTo({ left: Math.max(0, left), behavior: smooth && !matchMedia("(prefers-reduced-motion: reduce)").matches ? "smooth" : "auto" });
    edge(s); setTimeout(() => edge(s), 400);
  }
  function wire(s) {
    if (s._sx) return; s._sx = true;
    s.addEventListener("scroll", () => edge(s), { passive: true });
    new MutationObserver(ms => { if (ms.some(m => m.attributeName === "class" || m.attributeName === "aria-selected")) center(s, true); })
      .observe(s, { subtree: true, attributes: true, attributeFilter: ["class", "aria-selected"] });
    /* mouse drag: a press that moves more than 6px scrolls the strip and does not click the tab under it */
    let x0 = 0, l0 = 0, down = false, moved = false;
    s.addEventListener("pointerdown", e => { if (e.pointerType !== "mouse" || !over(s)) return; down = true; moved = false; x0 = e.clientX; l0 = s.scrollLeft; });
    addEventListener("pointermove", e => { if (!down) return; const dx = e.clientX - x0; if (!moved && Math.abs(dx) > 6) { moved = true; s.classList.add("sx-drag"); } if (moved) s.scrollLeft = l0 - dx; });
    addEventListener("pointerup", () => { if (!down) return; down = false; s.classList.remove("sx-drag"); if (moved) setTimeout(() => { moved = false; }, 0); });
    s.addEventListener("click", e => { if (moved) { e.stopPropagation(); e.preventDefault(); } }, true);
    center(s, false);
  }
  const all = () => document.querySelectorAll(sel).forEach(wire);
  const refresh = () => document.querySelectorAll(sel).forEach(s => center(s, false));
  if (document.readyState === "loading") document.addEventListener("DOMContentLoaded", all); else all();
  addEventListener("resize", refresh);
  /* strips inside panes that were hidden measure 0 wide: re-centre when a pane opens */
  addEventListener("hashchange", () => setTimeout(() => { all(); refresh(); }, 60));
})();
