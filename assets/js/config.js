/* =====================================================================
   Sir Fazil Maniya · admin panel settings. THE ONLY FILE WITH ADDRESSES.
   The publishable key is meant to be public: Row Level Security on every
   table decides what each signed-in person can see. NEVER put the secret
   (service_role / sb_secret_…) key here or anywhere a browser can load.
   ===================================================================== */
/* ---- reach the database through this site's own address ----
   Some networks (ISP or office firewalls) block *.supabase.co, which shows up as "Failed to fetch".
   The site's vercel.json forwards /auth/v1, /rest/v1, /storage/v1 and /functions/v1 to the database,
   so every call goes to this domain first and only falls back to supabase.co if that fails.
   Large file uploads still go straight to supabase.co (with this domain as the fallback). */
(function () {
  var D = "https://xgrqzlfmnkdosbaahkvn.supabase.co";
  if (!/^https:$/.test(location.protocol) || window.__mfmSbProxy) return;   // local preview keeps the direct address
  window.__mfmSbProxy = true;
  var P = location.origin;
  var up = function (u, m) { return /\/storage\/v1\/object\//.test(u) && /^(POST|PUT)$/i.test(m || "GET"); };
  var urlOf = function (i) { return typeof i === "string" ? i : (i && i.url) || String(i); };
  var swap = function (i, from, to) {
    var u = urlOf(i).replace(from, to);
    return typeof i === "string" || !(window.Request && i instanceof Request) ? u : new Request(u, i);
  };
  var of = window.fetch;
  if (of) window.fetch = function (input, init) {
    var u = urlOf(input);
    if (u.indexOf(D) !== 0) return of.apply(this, arguments);
    var m = (init && init.method) || (input && input.method) || "GET";
    var a = up(u, m) ? input : swap(input, D, P), b = up(u, m) ? swap(input, D, P) : input;
    return of(a, init).catch(function () { return of(b, init); });
  };
  var XO = window.XMLHttpRequest && XMLHttpRequest.prototype.open;
  if (XO) XMLHttpRequest.prototype.open = function (m, u) {
    if (typeof u === "string" && u.indexOf(D) === 0 && !up(u, m)) { var a = [].slice.call(arguments); a[1] = P + u.slice(D.length); return XO.apply(this, a); }
    return XO.apply(this, arguments);
  };
})();

window.MFM = {
  SUPABASE_URL: "https://xgrqzlfmnkdosbaahkvn.supabase.co",
  SUPABASE_KEY: "sb_publishable_X8jX1yaiIyIcHNMoHUcZCg_FjWYwZCX",
  LOGIN_DOMAIN: "login.mohammadfazilmaniya.com",   // IDs sign in as <id>@this (never shown to anyone)
  SITE: "https://mohammadfazilmaniya.com",
  ADMIN_URL: "https://admin.mohammadfazilmaniya.com",
  WA_TEAM: "923332488819",
  VAPID_PUBLIC: ""                               // set when phone push notifications are switched on
};
