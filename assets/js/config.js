/* =====================================================================
   Sir Fazil Maniya · admin panel settings. THE ONLY FILE WITH ADDRESSES.
   The publishable key is meant to be public: Row Level Security on every
   table decides what each signed-in person can see. NEVER put the secret
   (service_role / sb_secret_…) key here or anywhere a browser can load.
   ===================================================================== */
window.MFM = {
  SUPABASE_URL: "https://xgrqzlfmnkdosbaahkvn.supabase.co",
  SUPABASE_KEY: "sb_publishable_X8jX1yaiIyIcHNMoHUcZCg_FjWYwZCX",
  LOGIN_DOMAIN: "login.mohammadfazilmaniya.com",   // IDs sign in as <id>@this (never shown to anyone)
  SITE: "https://mohammadfazilmaniya.com",
  ADMIN_URL: "https://admin.mohammadfazilmaniya.com",
  WA_TEAM: "923332488819",
  VAPID_PUBLIC: ""                               // set when phone push notifications are switched on
};
