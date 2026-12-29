# HANDOVER: read this first (state on 17 Dec 2026)

This file is for whoever continues the work (another Claude account or a developer). It covers **both repos**:

| Repo | What | Hosting | Branch that is live |
|---|---|---|---|
| `hashirykw/MFM` | Public website + student / parent portal, mohammadfazilmaniya.com | Vercel, deploys `main` | `main` |
| `hashirykw/ADMIN-MFM` (this repo) | Admin panel (admin.mohammadfazilmaniya.com) + **all Supabase SQL and edge functions** | Vercel, deploys `main` | `main` |

Supabase project: **MFM**, id `xgrqzlfmnkdosbaahkvn` (`https://xgrqzlfmnkdosbaahkvn.supabase.co`).
The website's publishable key is in `MFM/config.js` (safe to be public; RLS protects data).

The client is **Sir Mohammad Fazil Maniya** (O Level Islamiyat 2058 / IGCSE 0493, Karachi). The work is done for him by
**Sharjeel (Nexlyr)**, who gives the instructions.

## Standing rules from Sharjeel (follow them)

1. **Push finished changes straight to `main`** in both repos. Don't stop to ask first.
2. **No push notifications or "done" pings** to any device. Just reply in the chat, briefly.
3. **Students must never see the word "AI"** anywhere on the website or portal, with one exception: the phrase
   *"Instant check through our trained AI, in 30 minutes"*. The other choice is *"Checked by an experienced team within
   24 hours"*. Run `node tools/check-wording.mjs` in the MFM repo before every push. It must pass.
   (The admin panel, for Sir and his team, may say AI.)
4. The **GR / roll number** is asked only at **TP Core (Jauhar), TP Core (Gulshan) and TP Core × TCR (North Nazimabad)**
   (`campuses.gr_required`, migration 0110, Sharjeel 20 Dec 2026). Every other campus has no GR. One WhatsApp number
   can make only **one** student account (sign-up refused with `phone_taken`; parent numbers are not limited).
5. Notifications, pop-ups and cards must match **the website theme**: grid paper `rgba(20,26,22,.045)` 22px lines,
   ink `#141A16`, green `#195739`, white cards, Archivo Wide uppercase headings + Archivo body. **Not** green-and-gold.
6. Replies to Sharjeel: short. He often writes from his phone.

## How to apply changes

- **SQL**: put a new numbered file in `supabase/migrations/` (next number: **0128**) and apply it with the Supabase MCP
  `apply_migration` tool (it can ask for a confirmation that only shows in the Claude **desktop** app; if it times out,
  ask Sharjeel to open the chat on his computer). Don't push DDL through `execute_sql`.
  Many migrations patch existing functions by text replacement of `pg_get_functiondef(...)`; they raise an
  exception if the anchor text isn't found. Keep that pattern.
- **Edge functions** (`supabase/functions/*`): deploy with the MCP `deploy_edge_function`, **`verify_jwt: false` for all of
  them** (they check their own secrets or origins). `slip-check` is deployed with entrypoint `slip-check/index.ts` and
  files `slip-check/index.ts`, `slip-check/cors.ts`, `_shared/logins.ts`. `fee-slip` and `push` use `index.ts` + `cors.ts`.
  `ai-mark` is a single `index.ts`. (The deployed copies of slip-check, logins.ts and ai-mark had comment lines removed to fit
  the tool; behaviour is identical to the repo.) `admin-users` also imports `_shared/logins.ts` (last deployed before the
  Dec 2026 changes; redeploy it if you change `createStudent`).
- Syntax-check TypeScript before deploying (Deno may not be installable in the sandbox):
  a small Node script with `typescript.transpileModule` and `reportDiagnostics` works.
- Settings live in `private.settings` (key/value). Read them in SQL with `private.ai_setting('key','default')`.

## What is live now (applied 15–16 Dec 2026)

Migrations **0091–0098** are applied. Edge functions deployed: `fee-slip` v3, `slip-check` v4 (21 Dec), `push` v1 (new),
`ai-mark` v2. VAPID push keys were created (`push {"init":true}` returned ready). The Gmail sender is connected
(`gmail_hook_url` + `gmail_hook_secret` in `private.settings`; a test email went out "via gmail").

| Migration | What it does |
|---|---|
| 0091 free_checks | Free answer checks for website visitors (5 each by default, setting `free_checks`): hidden "Free checks (website)" student, `public.free_checks`, uploads to `papers/free/<device>/`, RPCs `free_check_submit / lookup / status / seen / admin / set_limit`. |
| 0092 courses_orders_year | Prices in `public.shop_items` (section Rs 3,000; Paper 1 or 2 Rs 11,000; all 8 Rs 20,000; notes packs Rs 2,000, full Study Pack Rs 8,000). Recorded-lecture buyers (`kind 'course'`): only their sections open, 10 checks per section / 100 for all 8, until their exam (`course_until`). Campus students: 20 checks a month. Upgrades pay only the difference. Notes orders (`kind 'book'`): bank+slip, cash on delivery or pay at campus. `order_quote`, `submit_order`, `course_grant`, `order_set_state`, `shop_settings(_set)`. **Start new year** (`start_new_year('START NEW YEAR')`, Sir only, fresh TOTP code within 10 min) wipes students, parents, papers, queries, free checks, etc. |
| 0093 free_notes_reader | Free online reading of Sir's 4 notes booklets: `public.readers`, `reader_join`, `reader_ok` (used by `MFM/api/book.js`). |
| 0094 broadcasts_visitor_push | Website visitors can allow notifications (`visitor_push`); Sir sends notifications from the admin panel (`broadcasts`, `broadcast_create/cancel/admin`), day-before reminders at 6 pm, cron `broadcast-tick` every 5 min. |
| 0095 notes_knowledge | `public.note_chunks` + `notes_for()`: Sir's notes / model answers / marking schemes as the checker's reference (**table is still empty**, see To do). |
| 0096 events | Crash courses **and** workshops in `crash_courses` (kind, campus/online, dates or "when" text, weeks, time, venue, area, Maps link, joining link, fee, seats, sign-ups open). `events_public()` for the website, `event_register(p)` for sign-ups, `event_signups()` for the team, pass states (`paid` → `pass_sent`). Payment account: `pay_details()` (public) and `pay_details_set(p)` (Sir + fresh authenticator code). Seeded: "16-week crash course" (Starts January 2027, the 5 evening campuses) and "Exam workshop" (online, third week of April 2027, fee not set). |
| 0097 free_check_pdf | Free checks accept a PDF (`papers/free/<device>/<uuid>.pdf`) as well as photos. Typed answers are no longer sent by the website. |
| 0098 events_both_sessions | Events can be `mode` campus / online / **both**; `sessions` jsonb = dates per place (`[{place, starts, ends, when, time, venue, area, map}]`, place = campus name or `Online`); `soon` = "announcing soon" (sign-ups wait); `campus_fee_rs` (paid at campus) and `fee_rs` (online, paid to Sir's account). `events_public` and `event_register` rewritten; a paid sign-up through fee-slip with no place is the online seat. Both seeded events set to `both`. |

## The main flows

- **Fee slips / payments** (`fee-slip` → `slip-check`): the website uploads a slip to the private `slips` bucket and
  makes the query. Every 15 minutes (cron `slip-tick`) `slip-check` batches waiting slips to Claude (model by setting
  `fee_model`: `standard` = Haiku, `careful` = Sonnet) and judges them:
  - campus registrations: slip is real and recent (amount not checked, campus fees differ) → login made + emailed;
    a bad selfie still lets the email go.
  - orders to Sir's account (lectures, notes, paid online events): exact amount or more, payee = the account in
    `pay_title/pay_iban/pay_bank`, successful, not reused, not edited, within `order_slip_days`.
    Lectures → login + sections opened + email. Notes → order `paid` + email. Events → `paid` + "seat confirmed" email; a
    TA then sends the **pass** on WhatsApp from the admin panel (Crash & workshops → Sign-ups & passes) and marks it sent.
- **Emails** go from Sir's Gmail (`fazil.maniya89@gmail.com`) through the Apps Script web app in `tools/gmail-sender.gs`
  (deployed by Sharjeel; URL + secret in settings). Fallback: Resend if `RESEND_API_KEY` is set. Daily cap `fee_mail_cap`.
- **Paper checking** (`ai-mark`): Cambridge levels; model answer about 450–550 words for 10-mark part (a), 120–180 for
  part (b) (Sir's rule: ~500 words, 2.5–3 pages). It looks up `notes_for()` and uses Sir's own material when present.
- **Payment account**: Sir changes it in the admin panel (Analytics → Orders & checks → "Account all payments go to",
  needs his authenticator code). The website's bank card (`MFM/config.js` → `C.payCard`) reads `pay_details()` live, and
  the slip checker matches against it.

## Admin panel map (assets/js/app.js, index.html)

- Crash & workshops pane (`data-pane="crash"`): tabs Add or edit / All of them / **Sign-ups & passes**. TAs see only the
  sign-ups tab ("Workshop passes" in their menu).
- Analytics → **shop** tab: orders, check allowances, free checks, readers, payment account, **Start new year**.
- Analytics → **notify** tab: send a notification (phone preview), sent / scheduled list.

## To do / waiting on Sharjeel or Sir

1. **Load Sir's notes into `note_chunks`** so the checker writes model answers in his words:
   `tools/notes-ingest.py --site https://mohammadfazilmaniya.com --pass <48-hex reading pass> --books nt-...`
   (make a reading pass by joining the free reader on the site; the script OCRs each page with tesseract, 1.7 s per page,
   and writes `notes.sql`; load it with `execute_sql` in chunks). The **workbooks / marking schemes** need PDFs from Sir
   or the `BOOKS_KEY` from Vercel (`--pdf book=path`).
2. **Crash course details**: exact start date, timings, venues, Maps links and fee: Sir enters them in the admin panel.
   **Workshop**: about 4 days in the third week of April 2027, paid, fee not decided; Sir sets dates, days, time and fee.
3. Facebook: the site uses the share link `https://www.facebook.com/share/1A18qs2DM8/`. Sharjeel wants the
   "Islamiyat with MFM" page (2.3K followers); swap in its direct link in `MFM/config.js` and the footers when he sends it.
4. Optional: redeploy `admin-users` so it carries the latest `_shared/logins.ts`.

## 17 Dec 2026: topics from Sir's notes
- The lecture form's Topic list offers the 8 notes sections, and Title suggests that section's topics, named exactly as in Sir's notes
  (`assets/js/notes-topics.js`, a copy of the website's `assets/folio/notes-topics.js`; keep them the same). Existing lectures were renamed
  to "The First Islamic Community" to match. The student portal still finds lectures saved under the older section names.

### 17 Dec: one venue for the workshop (migration 0099, applied)
- Crash course form has "In person at: The campuses / One venue in Karachi". One venue hides the campus ticks and shows a venue box (name, area, Google Maps link); the in-person session is stored as place `Venue in Karachi` and the venue details in `venue`, `area`, `map_url`. A new workshop starts as one venue. Leave the venue box empty until it is fixed; the website then says "being finalised".
- 0099 switched the live Exam workshop to one venue (campuses emptied, sessions = Venue in Karachi + Online). Mode labels now read "In person + online / In person only / Online only".

### 18 Dec: the checker marks against Sir Fazil's notes (LIVE: ai-mark v3, 283 note rows loaded)
- `ai-mark/index.ts`: the part (a), part (b) and Question 1 schemes now follow Sir's booklets. Part (a) uses four levels with his six-point checklist (details, correct facts, relevant, references, well sequenced, concise; 500+ words, 3+ paragraphs). Part (b) uses **two levels** (3-4, 1-2), as in his notes, with reasons, examples and benefit (150+ words). Q1 follows his passage and Hadith rules (2 + 2 marks each; theme with an Arabic word and a reference; daily-life examples; no "should"). Model answers are paragraphs with no headings, written from his material. The notes budget is 5,200 words.
- `tools/notes/chunks.py` (run in the folder with the booklets' text and parse.py's notes.json) builds the reference: 283 rows in `note_chunks`, one per topic (the question in all its past-paper versions + Sir's full ANS (A)/(B), cut into parts of at most ~1,300 words), plus 8 rows of his writing rules and the levels of response. It writes notes-1..3.sql, which replace the rows for books nt-1-12, nt-1-34, nt-2-12 and nt-2-34. The SQL is not in the repo because it is Sir's paid notes text.
- Done 18 Dec: ai-mark v3 deployed (checked byte for byte against the repo). note_chunks holds 275 model_answer and 8 marking_scheme rows (1.32 M characters), loaded through a one-time function `notes-load`, now a stub that answers 410 (it can be deleted in the dashboard). notes_for() picks the right topic first in spot checks (Abyssinia → 1.3 Q6, Bilal → 1.4 Q8, angels → 2.4 Q4, Abu Bakr's election → 2.3 Q1).
- The live marking schemes come from private.settings guide_part_a / guide_part_b / guide_passage / guide_general, which override the code's A_SCHEME etc. They already hold Sir's checklists and the two-level part (b).
- `calibrate` requests don't add the notes (only real papers do).
- To reload after the notes change: re-run parse.py, chunks.py, then send the rows to a loader again (the workspace can reach xgrqzlfmnkdosbaahkvn.supabase.co since 18 Dec).

## 18 Dec 2026 (later): safety sweep counts from when checking starts (0100)
- `submissions.marking_at` is set by trigger `submissions_zmark` on insert, when a paper goes (back) to 'marking', and when it leaves the queue to be checked now (batch_state → null). Nobody can set it by hand.
- `private.ai_sweep()` now counts its 12 minutes from `coalesce(marking_at, created_at)`. Before this, a queued or re-sent paper older than 12 minutes could be swept to Sir mid-check, and the paid result was thrown away (finish() only saves while status = 'marking').
- MFM-00 (Sir's demo account, 4d9d85c9…) has `ai_limit = 300`, so Sir can put papers through his own portal. The overall monthly cap (ai_budget_rs) still applies.
- 21 recheck papers (paper "Recheck · …") are under MFM-00, all marked, waiting in Papers.

### 19 Dec 2026 — security pass
- **0101** batches back within 30 minutes (TA rechecks at :05/:35, `ai-batch-tick` every 5 min); current settings saved as the defaults.
- **0102** staff-only functions (34: `gate_*`, `class_*`, `ai_credit_*`, `pay_details_set`, …) can no longer be called signed-out (EXECUTE revoked from `anon`/`public`; they still check roles inside).
- **0103** site-wide ceiling: past 120 free answer checks in an hour, new ones get "too many, try later".
- Checked live: signed-out visitors read only campuses / crash courses / shop items; a student sees only their own rows and files; a parent only their linked children; Sir's login without the 2-step code sees nothing.
- Still to do by hand: turn on **Leaked password protection** (Supabase → Authentication → Passwords). Optional: a site-wide hourly cap in `slip-check` `gate()` (it trusts `x-forwarded-for` for its 40/hour limit).
- **0104 live classes**: `live_classes`, `live_chat`, `live_mutes` (row security; realtime). Sir (admin) starts/ends with `live_start` / `live_end` (end saves a lecture, topic "Live classes"); Sir, managers and assistants moderate with `live_chat_set`, `live_msg_delete`, `live_mute` (class or always), `live_unmute`. Students write only through `live_say` (watching, live, chat open, not muted, 3 s apart, 12/min). Admin UI `assets/js/live.js` (Live tab); portal UI in the MFM repo `assets/campus/live.js` + `live.css`.
- **0105**: class chat private by default (`live_classes.chat_public`); a student sees their own messages + the team's; Sir switches "Chat shown to students" with `live_chat_public`.
- **0107 planned live classes**: `live_schedule` (row security like `live_classes`), `live_plan` / `live_unplan` / `live_plan_started` (admin only), `live_for_child(p_student)` for parents (no video ids). Admin UI: "Planned classes" in the Live tab; portal UI: `live.js` + the Live classes section in the MFM repo. Planning sends no notification. Tests: `LENIENT=1 python3 tests/live_schedule_test.py`.
- **0106 merges** (applied 19 Dec, fixed a bracket before applying): `students.extra_campus_ids`; assistants of an extra campus see the student (`can_see_student`, `students_ta_upd`). `merge_suggestions()` pairs active students with the same phone, or same name + GR; staff decide with `student_merge(keep, drop)` / `student_merge_decline(a, b)`; Sir undoes with `student_merge_undo(id)`; `merge_history()`. Merge moves rows from 21 tables (duplicates on the same day/lecture keep the kept portal's row), adds limits, links campuses, pauses the second login. Tested in a rolled-back transaction: suggested by phone, attendance moved (1) and deduplicated (1), limit 20+20=40, second try refused, undo restores limit 20 and the second login.
- **0108**: MFM-00 is Sir's test portal (demo + board_hidden; left out of the campus overview counts). Its parent login is **P-0** (created 19 Dec with a random password nobody knows); P-1 keeps only MFM-1. Set P-0's password from the admin top search: type `P-0` → New password.
- **0109** `parent_children_of(parent)`: the top search opens a parent login by its ID (P-12) with its children and a New password button (admin-users `reset_password` already handles parents).

## 21 Dec 2026: Sir Fazil's Assistant answers from the notes; topic pages
- **0113** (applied): question bank for the site's assistant. `bot_qa` (question, answer, topic, chunk_id, source seed/live, hits, hidden), `bot_calls` (rate limit log), `bot_vocab` (words of the notes) + `bot_alias` (common spellings: badar→badr, namaz→prayer, hadees→hadith), `bot_batches`. `bot_fix` corrects spelling, `bot_find` matches a question to the bank (trigram), `bot_notes` finds note sections, `bot_add` / `bot_hit`. Extensions pg_trgm + fuzzystrmatch.
- **ask-mfm** edge function (verify_jwt off): bank match (similarity ≥ 0.6) → else answers only from Sir's notes (Haiku, structured output) and saves the answer to the bank; 30 questions per IP per hour, 2,500 a day. `{"mode":"seed"|"collect","token":<private.settings bot_seed_token>}` seeds the bank from every note section with the Batches API. Seeded 21 Dec: all 283 sections, **3,486 questions** (English, typo and Roman Urdu variants). Hide a bad answer with `update bot_qa set hidden = true where id = …`.
- **0114** (applied): `notes_key(title)` and `notes_topic(section, key)` (public, read-only) for the website's topic pages `/notes/<topic>` (MFM repo `api/topic.js`): the topic's exam question and up to 18 proper-English questions and answers, an even share from each part of the topic. All 200 topics have answers; 177 have 8 or more.
- To do: the ai-mark function file has the 0112 mark-allocation wording but was not redeployed.
- **0115** (21 Dec): every registration slip that came with a selfie failed in the batch ("invalid base64 data": `query_selfie_b64` returned Postgres' 76-character base64 lines). They went back to waiting and were resent every 15 minutes, so no login and no email. Fixed in SQL; queries 30 and 31 were then judged, enrolled and emailed. `slip-diag` (temporary function, needs the `x-ai-secret` header) shows a batch's per-item errors: `{"id":"msgbatch_…"}`.
- **slip-check v4** (21 Dec): an errored batch item now records why (`queries.ai.batch_error`, function log "slip batch item") and after 3 failed tries becomes **doubtful** with the reason, so a TA sees it instead of it looping. The files are now `slip-check/index.ts` (requests), `core.ts` (the checking), `env.ts` (key and webhook secret), `cors.ts`, and `_shared/logins.ts` = `logins_base.ts` (settings, mail sending) + `logins_rest.ts` (emails, createStudent). These are the deployed copies (comments were stripped earlier to fit). Deploying any function that uses `_shared/logins.ts` must include all three logins files.

## 24 Dec 2026: lectures know their section (0116)
- **0116** (applied): `lectures.section` is filled from the topic on insert and when the topic changes. `lecture_open()` uses it to decide what a section buyer can watch, and nothing set it before, so section buyers would have seen no lectures.
- Sir's 110 recorded lectures are loaded (24 Dec). The SQL that loaded them holds the video ids, so it stays out of this public repo; Hashir has it.
- **0117** (applied): "Online, directly with Sir Fazil" (kind `direct`) has a campus code like the others, needs it to register, and is open for registration. See or change the code in Campuses → Join codes.
- **0118** (applied): `lecture_views.seen/pct/pos`, `lecture_progress()` and `pct` in `my_lessons()`. The portal also keeps a copy on the student's device.
- **0119** (applied): `campus_code_check(p_campus, p_code)` for the registration form's Campus step: right or wrong only, 25 wrong tries an hour per connection.

- **0120** (applied): the selfie is optional in `submit_query`, `renewal_query` and `fee_slip_send`. Without one `has_selfie` is false and the panel shows "no selfie (skipped)"; the slip check approves as usual. Ask for one with "Ask new selfie".

### 24 Dec: logins are emailed first, TAs create them in one step (migration 0121, applied; admin-users v3, slip-check v5)
- **Create login** now shows to a TA on a pending registration of their own campus. It opens one form; pressing it records "on my roster" in the TA's name (`query_verify`) and makes the login. No TA had ever made one before: the button was hidden until "On my roster" was pressed.
- `createStudent` only queues the emails (student, and parent when there is an email); the panel then calls admin-users `send_mail`. Anything left goes with the 15-minute job. `mail_claim` stops two senders sending the same email.
- Email levels (`mail_level()`, settings `mail_parent_min` 35 and `mail_manual_min` 15, out of `mail_day_cap` 90): 1 = student + parent emailed; 2 = student only, parent on WhatsApp; 3 = only logins the AI makes are emailed.
- `queries.parent_mail`: queued / sent / whatsapp (still to send) / done. Queries filter "Parent login to send"; admin-users `login_card` opens a saved login to send again.
- An existing parent login is only emailed to the address already on that login, never to one typed on a new form.

## 28 Dec 2026: the slip checker reads fee cards; clear Delete buttons (migration 0122, applied; slip-check v6)
- **Why cards were refused:** the model thinks before it answers and that counts towards `max_tokens`. At 600, 49 of 160 slips (mostly handwritten cards) were
  cut off, the answer was empty, and the code saved it as "not a payment". The upload check (`gate`) had the same fault on 169 of 264 photos and let them all through.
  Now: `MAX_OUT` 6000, answers follow a fixed JSON schema (`output_config.format`), and an unfinished answer is **never judged**: it goes again, then to a TA after 3 tries.
- Files: `slip-check/read.ts` (new: prompts, schemas, `buildCheck`, `verdict`, `replay`) and `core.ts` (batches, approving, orders). Deploy with **all 8** files.
- **Card rules:** the latest filled line with a signature, initials, stamp or "paid" plus a month or date = paid, even if the amount can't be read, the campus isn't printed
  or the date is a scribble (then the month counts). Unpaid challans (no stamp or paid mark) are `unpaid`, not approved.
- The same student sending the form twice is no longer called "another student"; the second form says which query already made the login.
- If a TA makes the login first, the slip stays "correct" instead of turning "doubtful (already_made)".
- **To test rule changes safely:** POST `{"replay":[query ids]}` (max 8, keep to 3-4 at once) to slip-check with the `x-ai-secret` header (send it with `net.http_post` as `slip_tick` does).
  It reads those slips again and returns the verdicts; nothing is saved, approved or emailed. Slips are deleted 24 h after checking, so test on fresh ones.
- 0122: other names for Gives (Global Immersive Virtual Education), TP Core × TCR (The Classroom) and Burraq; 16 old sign-ups with no slip no longer show "waiting for the AI".
- Panel: a red **Delete query** button on every query, and **Delete** on orders and crash/workshop sign-ups (Sir and managers only; asks first; removes the slip photo too).
- 0123 (applied): old queries relabelled honestly (49 cut-off checks, 6 where the TA was first, same-student repeats); the originals are in `ai.old_state` / `ai.old_reason`.
### 28 Dec: Ask to fix, and assistants can delete (0124, 0125 applied; new function fix-item v1)
- **Ask to fix** on every query (kind existing) and every student: tick what's wrong (slip, selfie, name, numbers, emails, GR, session) → `fix_ask` makes a one-time link
  (only its hash is stored, 14 days) → `fix-item {a:"mail"}` emails it once from Sir's Gmail, or share it on WhatsApp. A new ask replaces the older link.
- The student opens `mohammadfazilmaniya.com/fix#t=…` (MFM repo `fix.html`, `assets/campus/fix.js|css`), sees only those boxes, and `fix_save` updates the query and/or the student.
  A new slip goes back to `ai_state = waiting`, so a right one is approved by itself. A corrected email sends a bounced login again. The TA (or whoever asked) is notified.
- Changing a parent's number or email here doesn't change an existing **parent login**; use the student's profile for that.
- These emails count in the daily cap (`mail_out.kind = 'fix'`).
- **0125**: TAs can delete queries of their own campuses (and the slip photo). `activity_log` keeps a full copy (action `delete`, entity `queries`). Orders and sign-ups: Sir and managers only.
- Tests: `LENIENT=1 python3 tests/fix_test.py`.
- **0126 (applied): the link goes by itself.** Cron `fix-auto` (every 5 min) → `private.fix_auto()`: a slip judged `not_slip`, `unpaid` or `old` gets the "send it again" email, once per form,
  only for forms still open, and only while more than `mail_manual_min` emails are left today. `doubtful`, `dup` and `campus` stay with the team. Off: `private.settings` `fix_auto` = `off`.
- **0127 (applied)**: new branch **TP Core (Online)** (kind online, own join code, same TAs as Forte, no GR asked). On the website it reads "The Professionals Core Online" / "TP Core Online".

### 29 Dec 2026: the assistant and exam questions (0128, ask-mfm v4)

- `bot_core` strips exam wording ("Define", "(a)", "[10]", "Write an account of"), `bot_key` keeps the words worth searching the notes for. `bot_find` / `bot_notes` use them.
- `ask-mfm`: 6000 output tokens (2000 cut off two-part questions), questions up to 700 characters, answers part (a) and (b) together, saves each answer under the student's own words too.
  `bot_calls.how` is now `empty` when the notes don't cover a question (it used to be logged as `live`).
