/* Sir Fazil Maniya · admin panel service worker
   Makes the panel installable, keeps the shell (HTML, CSS, JS, fonts) for a fast start, shows push
   notifications and opens the right tab when one is tapped. Data from Supabase is NEVER cached. */
const VERSION = "mfm-admin-2026-12-19i";
const SHELL = ["/", "/assets/css/admin.css", "/assets/js/config.js", "/assets/js/supabase.js", "/assets/js/notes-topics.js", "/assets/js/app.js", "/assets/js/live.js", "/assets/js/merge.js", "/assets/js/theme.js", "/assets/img/mfm-mark.svg",
  "/assets/fonts/onest-latin-400-normal.woff2", "/assets/fonts/onest-latin-500-normal.woff2", "/assets/fonts/onest-latin-600-normal.woff2", "/assets/fonts/onest-latin-700-normal.woff2",
  "/assets/fonts/unbounded-latin-700-normal.woff2", "/assets/icons/icon-192.png"];
self.addEventListener("install", e => e.waitUntil(caches.open(VERSION).then(c => c.addAll(SHELL)).then(() => self.skipWaiting())));
self.addEventListener("activate", e => e.waitUntil(caches.keys().then(ks => Promise.all(ks.filter(k => k !== VERSION).map(k => caches.delete(k)))).then(() => self.clients.claim())));
self.addEventListener("fetch", e => {
  const u = new URL(e.request.url);
  if (e.request.method !== "GET" || u.origin !== location.origin) return;     // Supabase calls go straight to the network
  if (/^\/(auth|rest|storage|functions)\/v1\//.test(u.pathname)) return;     // ...and so do the ones forwarded through this domain (never cached)
  e.respondWith(fetch(e.request).then(r => { if (r.ok) { const c = r.clone(); caches.open(VERSION).then(x => x.put(e.request, c)); } return r; })
    .catch(() => caches.match(e.request, { ignoreSearch: true }).then(h => h || caches.match("/"))));
});
self.addEventListener("push", e => {
  let d = {}; try { d = e.data.json(); } catch (x) { d = { title: e.data ? e.data.text() : "Sir Fazil Maniya" }; }
  e.waitUntil(self.registration.showNotification(d.title || "Sir Fazil Maniya", { body: d.body || "", icon: "/assets/icons/icon-192.png", badge: "/assets/icons/icon-192.png", data: { link: d.url || d.link || "/" }, tag: d.tag }));
});
self.addEventListener("notificationclick", e => {
  e.notification.close();
  const link = (e.notification.data && e.notification.data.link) || "/";
  e.waitUntil(self.clients.matchAll({ type: "window", includeUncontrolled: true }).then(ws => {
    for (const w of ws) { if ("focus" in w) { w.navigate(link); return w.focus(); } }
    return self.clients.openWindow(link);
  }));
});
