# Sir Fazil Maniya — Teacher Portal (ADMIN-MFM)

> **Continuing this project? Read `HANDOVER.md` first.**


Private admin panel for **mohammadfazilmaniya.com** (Sir Fazil Maniya · O Level Islamiyat 2058 / IGCSE 0493),
served at **admin.mohammadfazilmaniya.com**. Static site (no build step) on Vercel, with Supabase for auth, data and
server functions.

**Built the same way as Sir Xahid Anwer's panel (ADMIN-ZAHID-ANWER), feature for feature, in Sir Fazil's folio design**:
white paper and black ink (Paper) or near-black and deep green (Ink), his book green, matte gold used sparingly,
silver hairlines, Archivo Wide headings with the handwritten accent, the notebook grid and paper texture.

What is different from Sir Xahid's:
- **Syllabuses** 2058 (O Level) and 0493 (IGCSE). Student IDs `MFM-1`, `MFM-2`… in sign-up order; parents `P-1`…;
  new passwords look like `MFM-2058-K7M4-Q9P2`. Sir's own portal account is `MFM-00`.
- **Campuses** from the website's config: Head Start, Froebel's, Credo, The Academy (schools); TP Core Jauhar, Gulshan,
  TP Core × TCR North Nazimabad, TP Core × Burraq Defence, Maniya's Bahadurabad (evening); Forte, Gives, Max (online);
  plus "Online, directly with Sir Fazil" and Crash course. Change them in the Campuses tab.
- **AI checker** marks Islamiyat (`supabase/functions/ai-mark`): the Cambridge four-level scheme per Assessment
  Objective, part (a) out of 10 (Q1 out of 4), part (b) out of 4, Q1 out of 8. Tasks are the website's:
  `p1q1 p1a p1b p1full p2q1 p2a p2b p2full other`. It lists factual slips (wrong names, dates, events) instead of
  grammar, and never marks spelling or transliteration. Tests: AI checks → the campus TA approves → released.
- **Money switches start OFF** (AI marking, fee-slip AI) until the Claude key is set (migration 0084).
- `tests/fixture_campuses.sql` adds a few test-only campuses so the same access tests run unchanged.

The rest of this file is the shared documentation, written for Sir Xahid's panel and renamed.

## Who sees what

| Role | Signs in with | Sees |
|---|---|---|
| **Admin** (Sir) | `ADMIN` + password | Everything: all campuses, queries, students, attendance, papers, lectures, crash courses, the team, campus switches, the activity log |
| **Assistant** | `TA-01`, `TA-02`… | Only the campuses Sir assigned: their queries, their students, attendance, papers (if Sir allows) |
| **Student** | `MFM-1001`… | Their own portal on the main site |
| **Parent** | `P-1001`… | Their own child's attendance and absence alerts |

## How things flow

- **Queries.** A form for a campus goes to that campus's assistant (the least busy one if there are several). Online or non-campus queries go to the least busy assistant overall. Sir sees all of them and can reassign.
- **Attendance.** Only days an assistant actually marks count. After **3 marked absences in a row**, the parent gets one alert in the parent portal, and Sir and the campus assistants get a notification. Unmarked days send nothing.
- **AI-checked papers.** A paper from a campus goes to that campus's assistants and Sir. Sir can turn this off per campus (Campuses tab) or per assistant (Team tab).
- **Crash courses.** Saving in the Crash tab rebuilds the public site so the dates and campuses show up there and in Google.
- **New logins.** Adding a student creates the student and parent IDs. Each gets a ready-to-send WhatsApp button and an automatic email.

## Also included

- **Find any student** from the top bar: type `MFM-1042`, just `1042`, a name or a phone number.
- **Student profile**: average, position, attendance, results, parents, and their **devices**. Sir or the campus assistant can raise or lower the device limit (default 2), remove one device or reset all.
- **CSV exports** (open in Excel or Google Sheets): students, results, queries, a campus's attendance for the month (one column per class day), and the activity log.
- **Announcements**: Sir to everyone or one campus; an assistant to their own campuses. Students (and parents, if ticked) get them in their portal and on their phone.
- **Notifications everywhere**: a bell in the panel, the student portal and the parent portal, plus lock-screen alerts on phones once someone taps *Turn on* (on iPhone, after adding the site to the home screen). The `push` function sends them; its keys are made on the server and never leave it.

## Security

- Row-level security on every table. The browser only ever holds the **publishable** key.
- Creating users, resetting passwords and rebuilding the site run in edge functions that check the caller's role. The secret key lives only inside Supabase.
- Public sign-ups are off. The anonymous form can only call `submit_query`, which is rate-limited (3 per phone per hour).
- Strict CSP, no framing, HSTS, `noindex` everywhere.
- Every create, update and delete is written to the activity log.

## Setup (one-time)

1. **Database.** Run `supabase/migrations/0001` → `0016` in order. (`0008` holds the functions that delete rows, so Supabase asks you to confirm it; paste it into the SQL editor and press Run.) The `pg_net` extension must be on: the AI and push triggers use it, and without it new answers wait in "marking" with no error.
2. **Functions.** Deploy `admin-users`, `site-rebuild`, `push`, `fee-slip` and `ai-mark`, all with the JWT check off; each checks its caller itself (`ai-mark` is called by the database with the `x-ai-secret` header, so with the JWT check on every AI answer would be refused).
3. **Function secrets.** `RESEND_API_KEY`, `MAIL_FROM` (e.g. `Sir Fazil Maniya <noreply@mohammadfazilmaniya.com>`), `SITE_DEPLOY_HOOK` (the Vercel deploy hook for the main site; the site's build pulls crash courses with `scripts/crash-sync.mjs`), and `ANTHROPIC_API_KEY` for AI checking (added on the day with Sir; see the AI checker setup guide).
4. **Auth.** Turn off "Allow new users to sign up".
5. **First admin.** Create the auth user `admin@login.mohammadfazilmaniya.com`, then insert a `profiles` row with `role = 'admin'`, `login_id = 'ADMIN'`.
6. **Email.** Add the Resend DNS records for `mohammadfazilmaniya.com`.

## Tests

```bash
python3 tests/rls_test.py   # rebuilds a local Postgres with mock Supabase auth and checks ~70 access rules
```

## Files

- `index.html`, `assets/js/app.js`: the panel
- `assets/js/config.js`: public project URL and publishable key only
- `supabase/migrations/`: schema, RLS, triggers, RPCs, campuses seed
- `supabase/functions/`: `admin-users`, `site-rebuild`, `push`, `fee-slip`, `ai-mark` (deployed with the platform JWT check off because each function checks the caller itself)
- `sw.js`, `manifest.webmanifest`: installable app and push notifications

## November 2026 update: TA approval, campus checks, 2-step for staff

**Manager and AI bill (0064), live 26 Nov 2026 17:10**: the manager is an admin login with `profiles.is_manager = true`. Every admin rule
lets him in; AI money (ai_usage, ai_batches, ai_billing, credit, budget and per-student Rs) checks `private.is_sir()`. Only Sir changes roles
or the manager flag (trigger `profiles_role_guard`). Sir's "Your Claude account" card reads `ai_billing()`; top-ups live in `ai_credit`.
0063 turned off the GR repeat warning on the online-direct campus.

**Live since 26 Nov 2026, 13:40 Karachi time**: migrations 0058–0062 applied, the 4 functions deployed, both sites on `main`.
Also in this update: every registration needs the student's GR number (or roll / admission / school ID number) and a live selfie; a repeated GR at the same campus warns the student in red, who can still send after ticking that it's theirs, and the TA sees the match.

Run in this order (the website and panel expect the database first):

1. **Database**: apply `supabase/migrations/0058` to `0062` (SQL editor or `supabase db push`). 0055 and 0056 were
   written back from the live database on 26 Nov 2026 (4 fixes that had been applied there but never saved);
   they're already on live, so there's no need to run them again. 0058 starts with a safety check: if any function
   the update replaces differs on live (comments ignored), it stops before changing anything and names them. To see
   any difference between live and the repo, run `supabase/checks/live_vs_repo.sql` (read-only) in the SQL editor.
2. **Edge functions**: deploy `admin-users`, `ai-mark`, `fee-slip` (JWT verification **off**, as before) and `site-rebuild`.
3. **Panel and website**: merge the `ta-approval-and-verification` branch of both repos into `main`.

What changes:
- **Campuses at a glance and papers of the month** (Overview): every campus, online-direct first, with students,
  new joiners, registrations to check and this month's tests at each step. Each month the best, funniest and
  weakest released test are picked (Sir: all campuses, a TA: their own); Sir is told on the 1st. The funny score
  comes from the checker and is kept in a staff-only table, never shown to students or parents, never used for marks.
- **2-step sign-in is required** for Sir and every TA. A staff login without the 6-digit code reads and changes
  nothing (one restrictive rule on every table and on storage). The first sign-in after the update asks each TA to
  set up Google or Microsoft Authenticator. Lost phone: delete that user's factor in Supabase → Authentication.
- **TAs can give extra AI checks**: 100 a month each (setting `ta_extra_month`), at most 20 practice + 4 tests per
  student a month, from the student's profile. Editing the student row directly is refused.
- **Student tests go through the TA**: Pending → Approved (next half-price batch: every 2 hours, 2 pm, 4 pm, 6 pm…) → AI Checked
  (back to the TA only) → Released (the TA releases the batch). The month's test is counted at upload and given
  back if the TA sends it back. Practice, class tests, mocks and Sir's own checks are unchanged.
- **Campus join codes**: every school, evening and online campus has a code (Queries → Join codes). The website
  can't register a student under a campus without it. Registrations wait as "check roster" until that campus's
  TA confirms, moves or rejects them; logins can only be made after that. "Online, directly with Sir Fazil" needs
  no code and goes to its own TA (Waniya) and Sir.
- **Two different numbers**: student and parent numbers are both required and must differ (form, server and database).
- **New passwords** look like `MFM-2058-K7M4-Q9P2` (old ones keep working until reset).
- **Shared lecture logins**: Sir is notified when one student opens lectures from 5+ networks in a day.

Tests: `python3 tests/rls_test.py` and `python3 tests/flow_test.py` (local Postgres on /tmp:5433, see `tests/db.py`).

## December 2026 update: sign-up, AI fee slips, login emails (migration 0079)

**What changed**
- The website has Sign in and Register. "I'm a new student" (name, WhatsApp, email, selfie) lands in Queries as a *new student* lead. "I'm already a student" sends the details, campus, join code, GR, fee slip and a live selfie.
- A quick AI check refuses a cover or blank photo at upload. Every 15 minutes the careful AI (half-price batch) reads each slip and selfie. A correct slip makes the login and emails it, or renews the month. A doubtful, unpaid-balance, reused, too-old or other-campus slip goes to the campus TA in Queries with the AI's reason.
- Slips are valid for 30 days from their date plus Sir's grace period (default 10). The minimum read from a slip is Rs 3,500. The same photo twice: only the first student gets an ID.
- Renewing keeps the same password and sends no email. The renewing device signs in by itself and older devices are signed out.
- Login emails go through Resend's free plan, 90 a day (10 spare). The rest wait for the morning. A bounced email comes back to the TA as "Email failed".
- Admin: an AI line and new filters on Queries, the "Who covers each campus" cards (green, amber, red), TA jobs per campus (registrations, checking or both), campus rename and "On sign-up", Extend access in Students, and the Fee slips · AI card in the AI tab (Sir switches it on or off and sets the grace period).

**Setup**
1. Run `supabase/migrations/0079_signup_ai_fee_slips.sql`.
2. Deploy `slip-check` (new) and redeploy `fee-slip` and `admin-users`, each with the `supabase/functions/_shared` folder and the JWT check off.
3. Secrets: `RESEND_API_KEY`, `MAIL_FROM` and `ANTHROPIC_API_KEY` (already set). Optional: `RESEND_WEBHOOK_SECRET`, with a Resend webhook for bounced and complained emails pointing to `https://xgrqzlfmnkdosbaahkvn.supabase.co/functions/v1/slip-check?hook=resend`.
4. Tests: `python3 tests/signup_test.py` (plus `rls_test.py` and `flow_test.py`).
