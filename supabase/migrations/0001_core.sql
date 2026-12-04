-- =====================================================================================
-- Sir Fazil Maniya · mohammadfazilmaniya.com · core schema
-- Roles: admin (Sir), assistant (TA per campus), student, parent.
-- Every table has Row Level Security on. The browser only ever holds the public
-- (publishable) key; accounts are created by the `admin-users` edge function, which is
-- the only place the secret key exists.
-- =====================================================================================

create extension if not exists pgcrypto;

-- ----------------------------------------------------------------- campuses
create table public.campuses (
  id                    uuid primary key default gen_random_uuid(),
  name                  text not null unique,
  kind                  text not null check (kind in ('school','evening','online','direct','crash')),
  area                  text,
  sort                  int  not null default 0,
  active                boolean not null default true,
  papers_to_assistants  boolean not null default true,   -- Sir's switch: do this campus's TAs get AI-checked papers?
  created_at            timestamptz not null default now()
);

-- ----------------------------------------------------------------- people
create table public.profiles (
  id            uuid primary key references auth.users(id) on delete cascade,
  role          text not null check (role in ('admin','assistant','student','parent')),
  login_id      text not null unique,                          -- MFM-1042 · TA-03 · P-1042 · ADMIN
  full_name     text not null,
  phone         text,
  email         text,
  status        text not null default 'active' check (status in ('active','paused','banned')),
  can_review_papers boolean not null default true,             -- per-assistant switch (Sir)
  created_by    uuid references public.profiles(id) on delete set null,
  created_at    timestamptz not null default now(),
  last_seen_at  timestamptz
);
create index on public.profiles (role);

create table public.assistant_campuses (
  assistant_id uuid not null references public.profiles(id) on delete cascade,
  campus_id    uuid not null references public.campuses(id) on delete cascade,
  primary key (assistant_id, campus_id)
);
create index on public.assistant_campuses (campus_id);

create table public.students (
  id            uuid primary key references public.profiles(id) on delete cascade,
  syllabus      text check (syllabus in ('2058','0493')),
  exam_session  text,
  campus_id     uuid references public.campuses(id) on delete set null,
  school        text,
  parent_phone  text,
  note          text,                 -- private to Sir and the campus TA
  joined_at     date not null default current_date
);
create index on public.students (campus_id);

create table public.parent_links (
  parent_id  uuid not null references public.profiles(id) on delete cascade,
  student_id uuid not null references public.students(id) on delete cascade,
  primary key (parent_id, student_id)
);
create index on public.parent_links (student_id);

-- ----------------------------------------------------------------- queries (website form)
create table public.queries (
  id            bigint generated always as identity primary key,
  created_at    timestamptz not null default now(),
  kind          text not null default 'register' check (kind in ('register','crash','existing','book','other')),
  name          text not null check (length(name) between 2 and 80),
  phone         text not null check (length(phone) between 7 and 20),
  email         text check (email is null or length(email) <= 120),
  parent_phone  text check (parent_phone is null or length(parent_phone) <= 20),
  syllabus      text check (syllabus is null or length(syllabus) <= 40),
  exam_session  text check (exam_session is null or length(exam_session) <= 40),
  campus_id     uuid references public.campuses(id) on delete set null,
  campus_text   text check (campus_text is null or length(campus_text) <= 80),
  school        text check (school is null or length(school) <= 120),
  note          text check (note is null or length(note) <= 1000),
  status        text not null default 'new' check (status in ('new','contacted','enrolled','closed')),
  assigned_to   uuid references public.profiles(id) on delete set null,
  assigned_at   timestamptz,
  handled_by    uuid references public.profiles(id) on delete set null,
  handled_at    timestamptz,
  student_id    uuid references public.students(id) on delete set null
);
create index on public.queries (assigned_to, status);
create index on public.queries (campus_id);

-- ----------------------------------------------------------------- attendance
-- Only MARKED classes exist here. A day nobody marks has no row, so it can never
-- produce an absence, an alert or anything a parent sees.
create table public.attendance (
  id          bigint generated always as identity primary key,
  student_id  uuid not null references public.students(id) on delete cascade,
  campus_id   uuid references public.campuses(id) on delete set null,
  class_date  date not null,
  status      text not null check (status in ('present','absent','late')),
  marked_by   uuid references public.profiles(id) on delete set null,
  marked_at   timestamptz not null default now(),
  unique (student_id, class_date)
);
create index on public.attendance (student_id, class_date desc);

create table public.absence_alerts (       -- one alert per streak of 3
  student_id     uuid not null references public.students(id) on delete cascade,
  third_absence  date not null,
  sent_at        timestamptz not null default now(),
  primary key (student_id, third_absence)
);

-- ----------------------------------------------------------------- crash courses (website reads these)
create table public.crash_courses (
  id          uuid primary key default gen_random_uuid(),
  title       text not null check (length(title) between 3 and 120),
  codes       text[] not null default '{}',
  starts      date not null,
  campuses    text[] not null default '{}',
  note        text check (note is null or length(note) <= 200),
  published   boolean not null default true,
  created_by  uuid references public.profiles(id) on delete set null,
  created_at  timestamptz not null default now(),
  updated_at  timestamptz not null default now()
);

-- ----------------------------------------------------------------- lectures (unlisted YouTube)
create table public.lectures (
  id          uuid primary key default gen_random_uuid(),
  syllabus    text not null check (syllabus in ('2058','0493','all')),
  topic       text not null,
  title       text not null,
  youtube_id  text not null check (youtube_id ~ '^[A-Za-z0-9_-]{6,20}$'),
  minutes     int,
  sort        int not null default 0,
  published   boolean not null default true,
  created_by  uuid references public.profiles(id) on delete set null,
  created_at  timestamptz not null default now()
);

-- ----------------------------------------------------------------- papers (AI checking)
create table public.submissions (
  id              uuid primary key default gen_random_uuid(),
  student_id      uuid not null references public.students(id) on delete cascade,
  campus_id       uuid references public.campuses(id) on delete set null,   -- copied from the student
  mode            text not null check (mode in ('practice','test')),
  syllabus        text,
  paper           text not null,                 -- question / task title
  answer_text     text check (answer_text is null or length(answer_text) <= 20000),
  image_paths     text[] not null default '{}',  -- private storage paths
  ai_marks        numeric, ai_max numeric,
  ai_feedback     jsonb,
  ai_model_answer text,
  status          text not null default 'marking'
                  check (status in ('marking','ai_done','pending_review','approved','returned')),
  final_marks     numeric,
  teacher_comment text,
  reviewed_by     uuid references public.profiles(id) on delete set null,
  reviewed_at     timestamptz,
  created_at      timestamptz not null default now()
);
create index on public.submissions (campus_id, status);
create index on public.submissions (student_id, created_at desc);

-- ----------------------------------------------------------------- notifications, push, activity
create table public.notifications (
  id            bigint generated always as identity primary key,
  recipient_id  uuid not null references public.profiles(id) on delete cascade,
  kind          text not null,
  title         text not null,
  body          text,
  link          text,
  created_at    timestamptz not null default now(),
  read_at       timestamptz
);
create index on public.notifications (recipient_id, created_at desc);

create table public.push_subscriptions (
  id          bigint generated always as identity primary key,
  profile_id  uuid not null references public.profiles(id) on delete cascade,
  endpoint    text not null unique,
  p256dh      text not null,
  auth        text not null,
  created_at  timestamptz not null default now()
);

create table public.activity_log (
  id          bigint generated always as identity primary key,
  at          timestamptz not null default now(),
  actor_id    uuid references public.profiles(id) on delete set null,
  actor_role  text,
  action      text not null,
  entity      text,
  entity_id   text,
  detail      jsonb
);
create index on public.activity_log (actor_id, at desc);
create index on public.activity_log (at desc);

create table public.rate_limits (           -- website form flood protection
  key  text not null,
  at   timestamptz not null default now()
);
create index on public.rate_limits (key, at desc);

-- =====================================================================================
-- helpers (SECURITY DEFINER, fixed search_path so they can't be hijacked)
-- =====================================================================================
create or replace function public.my_role() returns text
language sql stable security definer set search_path = '' as $$
  select p.role from public.profiles p where p.id = auth.uid() and p.status = 'active'
$$;

create or replace function public.is_admin() returns boolean
language sql stable security definer set search_path = '' as $$
  select coalesce((select p.role = 'admin' from public.profiles p where p.id = auth.uid() and p.status = 'active'), false)
$$;

create or replace function public.is_assistant() returns boolean
language sql stable security definer set search_path = '' as $$
  select coalesce((select p.role = 'assistant' from public.profiles p where p.id = auth.uid() and p.status = 'active'), false)
$$;

create or replace function public.my_campus_ids() returns setof uuid
language sql stable security definer set search_path = '' as $$
  select ac.campus_id from public.assistant_campuses ac
  join public.profiles p on p.id = ac.assistant_id and p.status = 'active'
  where ac.assistant_id = auth.uid()
$$;

-- can the signed-in person see this student at all?
create or replace function public.can_see_student(sid uuid) returns boolean
language sql stable security definer set search_path = '' as $$
  select public.is_admin()
      or (sid = auth.uid() and public.my_role() = 'student')
      or (public.is_assistant() and exists (select 1 from public.students s where s.id = sid and s.campus_id in (select public.my_campus_ids())))
      or (public.my_role() = 'parent' and exists (select 1 from public.parent_links l where l.parent_id = auth.uid() and l.student_id = sid))
$$;

-- may the signed-in assistant see this campus's papers?
create or replace function public.can_review_campus(cid uuid) returns boolean
language sql stable security definer set search_path = '' as $$
  select public.is_admin()
      or (public.is_assistant()
          and cid in (select public.my_campus_ids())
          and exists (select 1 from public.campuses c where c.id = cid and c.papers_to_assistants)
          and exists (select 1 from public.profiles p where p.id = auth.uid() and p.can_review_papers))
$$;

-- write one line to the activity log (definer: nobody can insert directly)
create or replace function public.log_activity(p_action text, p_entity text default null, p_entity_id text default null, p_detail jsonb default null)
returns void language plpgsql security definer set search_path = '' as $$
begin
  insert into public.activity_log (actor_id, actor_role, action, entity, entity_id, detail)
  values (auth.uid(), (select role from public.profiles where id = auth.uid()), p_action, p_entity, p_entity_id, p_detail);
end $$;

-- notify one person
create or replace function public.notify(p_to uuid, p_kind text, p_title text, p_body text default null, p_link text default null)
returns void language sql security definer set search_path = '' as $$
  insert into public.notifications (recipient_id, kind, title, body, link) values (p_to, p_kind, p_title, p_body, p_link)
$$;

create or replace function public.notify_admins(p_kind text, p_title text, p_body text default null, p_link text default null)
returns void language sql security definer set search_path = '' as $$
  insert into public.notifications (recipient_id, kind, title, body, link)
  select p.id, p_kind, p_title, p_body, p_link from public.profiles p where p.role = 'admin' and p.status = 'active'
$$;

revoke execute on function public.notify(uuid,text,text,text,text) from public, anon, authenticated;
revoke execute on function public.notify_admins(text,text,text,text) from public, anon, authenticated;
revoke execute on function public.log_activity(text,text,text,jsonb) from public, anon;

-- =====================================================================================
-- Row Level Security
-- =====================================================================================
alter table public.campuses            enable row level security;
alter table public.profiles            enable row level security;
alter table public.assistant_campuses  enable row level security;
alter table public.students            enable row level security;
alter table public.parent_links        enable row level security;
alter table public.queries             enable row level security;
alter table public.attendance          enable row level security;
alter table public.absence_alerts      enable row level security;
alter table public.crash_courses       enable row level security;
alter table public.lectures            enable row level security;
alter table public.submissions         enable row level security;
alter table public.notifications       enable row level security;
alter table public.push_subscriptions  enable row level security;
alter table public.activity_log        enable row level security;
alter table public.rate_limits         enable row level security;   -- no policies: nobody reads it from outside

-- campuses: names are public (website dropdowns); only Sir edits
create policy campuses_read  on public.campuses for select to anon, authenticated using (active or public.is_admin());
create policy campuses_admin on public.campuses for all    to authenticated using (public.is_admin()) with check (public.is_admin());

-- profiles: you see yourself; Sir sees everyone; a TA sees the students and parents of their campuses
create policy profiles_self  on public.profiles for select to authenticated using (id = auth.uid());
create policy profiles_admin on public.profiles for all    to authenticated using (public.is_admin()) with check (public.is_admin());
create policy profiles_ta    on public.profiles for select to authenticated using (
  public.is_assistant() and (
    exists (select 1 from public.students s where s.id = profiles.id and s.campus_id in (select public.my_campus_ids()))
    or exists (select 1 from public.parent_links l join public.students s on s.id = l.student_id
               where l.parent_id = profiles.id and s.campus_id in (select public.my_campus_ids()))
  ));
create policy profiles_parent_kids on public.profiles for select to authenticated using (
  exists (select 1 from public.parent_links l where l.parent_id = auth.uid() and l.student_id = profiles.id));
-- (no self-update policy: role, status and login_id can only change through Sir / the edge function)

create policy ac_self  on public.assistant_campuses for select to authenticated using (assistant_id = auth.uid());
create policy ac_admin on public.assistant_campuses for all    to authenticated using (public.is_admin()) with check (public.is_admin());

create policy students_read  on public.students for select to authenticated using (public.can_see_student(id));
create policy students_admin on public.students for all    to authenticated using (public.is_admin()) with check (public.is_admin());
create policy students_ta_upd on public.students for update to authenticated
  using (public.is_assistant() and campus_id in (select public.my_campus_ids()))
  with check (public.is_assistant() and campus_id in (select public.my_campus_ids()));

create policy pl_read  on public.parent_links for select to authenticated using (parent_id = auth.uid() or public.can_see_student(student_id));
create policy pl_admin on public.parent_links for all    to authenticated using (public.is_admin()) with check (public.is_admin());

-- queries: anon can't touch the table at all (they go through submit_query); Sir sees all; a TA sees their own
create policy q_admin on public.queries for all to authenticated using (public.is_admin()) with check (public.is_admin());
create policy q_ta_read on public.queries for select to authenticated
  using (public.is_assistant() and (assigned_to = auth.uid() or campus_id in (select public.my_campus_ids())));
create policy q_ta_upd on public.queries for update to authenticated
  using (public.is_assistant() and (assigned_to = auth.uid() or campus_id in (select public.my_campus_ids())))
  with check (public.is_assistant() and (assigned_to = auth.uid() or campus_id in (select public.my_campus_ids())));

-- attendance: TAs mark their campuses; students and parents read their own marked days only
create policy att_read  on public.attendance for select to authenticated using (public.can_see_student(student_id));
create policy att_admin on public.attendance for all    to authenticated using (public.is_admin()) with check (public.is_admin());
create policy att_ta_ins on public.attendance for insert to authenticated with check (
  public.is_assistant() and exists (select 1 from public.students s where s.id = student_id and s.campus_id in (select public.my_campus_ids())));
create policy att_ta_upd on public.attendance for update to authenticated
  using (public.is_assistant() and exists (select 1 from public.students s where s.id = student_id and s.campus_id in (select public.my_campus_ids())))
  with check (public.is_assistant() and exists (select 1 from public.students s where s.id = student_id and s.campus_id in (select public.my_campus_ids())));
create policy att_ta_del on public.attendance for delete to authenticated
  using (public.is_assistant() and exists (select 1 from public.students s where s.id = student_id and s.campus_id in (select public.my_campus_ids())));

create policy aa_admin on public.absence_alerts for select to authenticated using (public.can_see_student(student_id));

-- crash courses: the website (anon) reads published ones; Sir edits
create policy cc_public on public.crash_courses for select to anon, authenticated using (published or public.is_admin());
create policy cc_admin  on public.crash_courses for all    to authenticated using (public.is_admin()) with check (public.is_admin());

-- lectures: active students, staff; Sir edits
create policy lec_read on public.lectures for select to authenticated using (
  public.is_admin() or public.is_assistant()
  or (published and public.my_role() = 'student'
      and (syllabus = 'all' or syllabus = (select s.syllabus from public.students s where s.id = auth.uid()))));
create policy lec_admin on public.lectures for all to authenticated using (public.is_admin()) with check (public.is_admin());

-- papers: student sees own; TA sees their campuses' (if Sir allows); Sir sees all
create policy sub_student_read on public.submissions for select to authenticated using (
  student_id = auth.uid() or public.can_review_campus(campus_id)
  or (public.my_role() = 'parent' and status = 'approved' and exists (select 1 from public.parent_links l where l.parent_id = auth.uid() and l.student_id = submissions.student_id)));
create policy sub_student_ins on public.submissions for insert to authenticated with check (
  student_id = auth.uid() and public.my_role() = 'student' and status = 'marking'
  and reviewed_by is null and final_marks is null);
create policy sub_review on public.submissions for update to authenticated
  using (public.can_review_campus(campus_id)) with check (public.can_review_campus(campus_id));
create policy sub_admin on public.submissions for delete to authenticated using (public.is_admin());

-- notifications: only your own; you may only mark them read
create policy n_read on public.notifications for select to authenticated using (recipient_id = auth.uid());
create policy n_upd  on public.notifications for update to authenticated using (recipient_id = auth.uid()) with check (recipient_id = auth.uid());

create policy push_own on public.push_subscriptions for all to authenticated using (profile_id = auth.uid()) with check (profile_id = auth.uid());

create policy log_admin on public.activity_log for select to authenticated using (public.is_admin());

-- column guards: a reader of notifications can only change read_at
revoke update on public.notifications from authenticated;
grant  update (read_at) on public.notifications to authenticated;
-- a TA can only change a query's workflow fields
revoke update on public.queries from authenticated;
grant  update (status, handled_by, handled_at, student_id, note) on public.queries to authenticated;
grant  update on public.queries to service_role;
-- the anon key can never write anywhere directly
revoke insert, update, delete on all tables in schema public from anon;

-- =====================================================================================
-- triggers
-- =====================================================================================

-- updated_at
create or replace function public.touch_updated_at() returns trigger language plpgsql set search_path = '' as $$
begin new.updated_at := now(); return new; end $$;
create trigger crash_touch before update on public.crash_courses for each row execute function public.touch_updated_at();

-- queries: route to the right assistant the moment they arrive
--   * campus with its own active assistant(s): that campus's least-busy assistant
--   * online direct / crash course / unknown / campus with nobody: the least-busy assistant overall
--   Sir always gets a notification.
create or replace function public.route_query() returns trigger
language plpgsql security definer set search_path = '' as $$
declare v_kind text; v_ta uuid; v_campus text;
begin
  select c.kind, c.name into v_kind, v_campus from public.campuses c where c.id = new.campus_id;
  if new.assigned_to is null then
    if new.campus_id is not null and coalesce(v_kind,'') not in ('direct','crash') then
      select ac.assistant_id into v_ta
      from public.assistant_campuses ac join public.profiles p on p.id = ac.assistant_id and p.status = 'active' and p.role = 'assistant'
      where ac.campus_id = new.campus_id
      order by (select count(*) from public.queries q where q.assigned_to = ac.assistant_id and q.status in ('new','contacted')),
               (select max(q.assigned_at) from public.queries q where q.assigned_to = ac.assistant_id) nulls first, random()
      limit 1;
    end if;
    if v_ta is null then
      select p.id into v_ta from public.profiles p
      where p.role = 'assistant' and p.status = 'active'
      order by (select count(*) from public.queries q where q.assigned_to = p.id and q.status in ('new','contacted')),
               (select max(q.assigned_at) from public.queries q where q.assigned_to = p.id) nulls first, random()
      limit 1;
    end if;
    new.assigned_to := v_ta;
    new.assigned_at := case when v_ta is null then null else now() end;
  end if;
  return new;
end $$;
create trigger queries_route before insert on public.queries for each row execute function public.route_query();

create or replace function public.announce_query() returns trigger
language plpgsql security definer set search_path = '' as $$
declare v_campus text := coalesce((select c.name from public.campuses c where c.id = new.campus_id), new.campus_text, 'Online');
begin
  perform public.notify_admins('query', 'New ' || case new.kind when 'crash' then 'crash course ' else '' end || 'query: ' || new.name,
                               v_campus || coalesce(' · ' || new.syllabus, ''), '/#queries');
  if new.assigned_to is not null then
    perform public.notify(new.assigned_to, 'query', 'New query for you: ' || new.name,
                          v_campus || coalesce(' · ' || new.syllabus, ''), '/#queries');
  end if;
  insert into public.activity_log (actor_id, actor_role, action, entity, entity_id, detail)
  values (null, 'website', 'query.received', 'query', new.id::text,
          jsonb_build_object('campus', v_campus, 'assigned_to', new.assigned_to));
  return null;
end $$;
create trigger queries_announce after insert on public.queries for each row execute function public.announce_query();

-- attendance: copy campus, then check for 3 marked absences in a row
create or replace function public.attendance_defaults() returns trigger
language plpgsql security definer set search_path = '' as $$
begin
  if new.campus_id is null then select s.campus_id into new.campus_id from public.students s where s.id = new.student_id; end if;
  new.marked_by := coalesce(auth.uid(), new.marked_by);
  new.marked_at := now();
  return new;
end $$;
create trigger attendance_defaults before insert or update on public.attendance for each row execute function public.attendance_defaults();

create or replace function public.check_absences() returns trigger
language plpgsql security definer set search_path = '' as $$
declare v_last3 text[]; v_dates date[]; v_fourth text; v_name text; r record;
begin
  if new.status <> 'absent' then return null; end if;
  -- the latest three MARKED classes, newest first
  select array_agg(status order by class_date desc), array_agg(class_date order by class_date desc)
    into v_last3, v_dates
  from (select status, class_date from public.attendance where student_id = new.student_id order by class_date desc limit 3) t;
  if coalesce(array_length(v_last3,1),0) < 3 or v_last3 <> array['absent','absent','absent'] then return null; end if;
  if new.class_date <> v_dates[1] then return null; end if;   -- only when the newest class completes the streak
  -- the class before the streak must not be an absence (one alert per streak of three)
  select status into v_fourth from public.attendance where student_id = new.student_id and class_date < v_dates[3]
    order by class_date desc limit 1;
  if v_fourth = 'absent' then return null; end if;
  insert into public.absence_alerts (student_id, third_absence) values (new.student_id, v_dates[1]) on conflict do nothing;
  if not found then return null; end if;
  select p.full_name into v_name from public.profiles p where p.id = new.student_id;
  for r in select l.parent_id from public.parent_links l join public.profiles p on p.id = l.parent_id and p.status = 'active'
           where l.student_id = new.student_id loop
    perform public.notify(r.parent_id, 'absence', v_name || ' missed 3 classes in a row',
      'Absent on ' || to_char(v_dates[3], 'DD Mon') || ', ' || to_char(v_dates[2], 'DD Mon') || ' and ' || to_char(v_dates[1], 'DD Mon') ||
      '. Please contact Sir Fazil''s team if anything is wrong.', '/parent#attendance');
  end loop;
  perform public.notify_admins('absence', v_name || ' missed 3 classes in a row', 'Parents have been notified.', '/#attendance');
  for r in select ac.assistant_id from public.assistant_campuses ac where ac.campus_id = new.campus_id loop
    perform public.notify(r.assistant_id, 'absence', v_name || ' missed 3 classes in a row', 'Parents have been notified.', '/#attendance');
  end loop;
  return null;
end $$;
create trigger attendance_absences after insert or update of status on public.attendance for each row execute function public.check_absences();

-- papers: stamp the campus and protect AI / review fields from the student
create or replace function public.submission_guard() returns trigger
language plpgsql security definer set search_path = '' as $$
begin
  if tg_op = 'INSERT' then
    select s.campus_id, s.syllabus into new.campus_id, new.syllabus from public.students s where s.id = new.student_id;
    new.status := 'marking'; new.final_marks := null; new.reviewed_by := null; new.reviewed_at := null;
  else
    new.student_id := old.student_id; new.campus_id := old.campus_id; new.created_at := old.created_at;
    if new.status in ('approved','returned') and old.status not in ('approved','returned') then
      new.reviewed_by := auth.uid(); new.reviewed_at := now();
    end if;
  end if;
  return new;
end $$;
create trigger submissions_guard before insert or update on public.submissions for each row execute function public.submission_guard();

create or replace function public.submission_route() returns trigger
language plpgsql security definer set search_path = '' as $$
declare v_name text; v_allow boolean; r record;
begin
  -- a paper reaches reviewers once the AI has marked it
  if new.status in ('ai_done','pending_review') and old.status = 'marking' then
    select p.full_name into v_name from public.profiles p where p.id = new.student_id;
    perform public.notify_admins('paper', case when new.mode = 'test' then 'Test to approve: ' else 'Paper checked: ' end || v_name,
                                 new.paper, '/#papers');
    select c.papers_to_assistants into v_allow from public.campuses c where c.id = new.campus_id;
    if coalesce(v_allow, false) then
      for r in select ac.assistant_id from public.assistant_campuses ac
               join public.profiles p on p.id = ac.assistant_id and p.status = 'active' and p.can_review_papers
               where ac.campus_id = new.campus_id loop
        perform public.notify(r.assistant_id, 'paper', case when new.mode = 'test' then 'Test to approve: ' else 'Paper checked: ' end || v_name,
                              new.paper, '/#papers');
      end loop;
    end if;
  elsif new.status in ('approved','returned') and old.status not in ('approved','returned') then
    perform public.notify(new.student_id, 'paper', case when new.status = 'approved' then 'Your marks are ready' else 'Your paper came back with comments' end,
                          new.paper, '/portal#results');
    insert into public.activity_log (actor_id, actor_role, action, entity, entity_id, detail)
    values (auth.uid(), (select role from public.profiles where id = auth.uid()), 'paper.' || new.status, 'submission', new.id::text,
            jsonb_build_object('marks', new.final_marks, 'student', v_name));
  end if;
  return null;
end $$;
create trigger submissions_route after update of status on public.submissions for each row execute function public.submission_route();

-- activity log for everything staff change
create or replace function public.audit() returns trigger
language plpgsql security definer set search_path = '' as $$
declare v_id text;
begin
  if auth.uid() is null then return null; end if;               -- website / system writes are logged elsewhere
  v_id := coalesce((case when tg_op = 'DELETE' then to_jsonb(old) else to_jsonb(new) end) ->> 'id',
                   (case when tg_op = 'DELETE' then to_jsonb(old) else to_jsonb(new) end) ->> 'student_id');
  insert into public.activity_log (actor_id, actor_role, action, entity, entity_id, detail)
  values (auth.uid(), (select role from public.profiles where id = auth.uid()), lower(tg_op), tg_table_name, v_id,
          case when tg_op = 'UPDATE' then jsonb_build_object('before', to_jsonb(old), 'after', to_jsonb(new))
               when tg_op = 'DELETE' then to_jsonb(old) else to_jsonb(new) end);
  return null;
end $$;
create trigger audit_students   after insert or update or delete on public.students       for each row execute function public.audit();
create trigger audit_attendance after insert or update or delete on public.attendance     for each row execute function public.audit();
create trigger audit_queries    after update or delete            on public.queries        for each row execute function public.audit();
create trigger audit_crash      after insert or update or delete on public.crash_courses  for each row execute function public.audit();
create trigger audit_lectures   after insert or update or delete on public.lectures       for each row execute function public.audit();
create trigger audit_campuses   after insert or update or delete on public.campuses       for each row execute function public.audit();
create trigger audit_ac         after insert or delete            on public.assistant_campuses for each row execute function public.audit();
create trigger audit_profiles   after update or delete            on public.profiles       for each row execute function public.audit();

-- =====================================================================================
-- RPCs
-- =====================================================================================

-- the website registration form (anon). Rate limited, validated, routed by trigger.
create or replace function public.submit_query(p jsonb) returns jsonb
language plpgsql security definer set search_path = '' as $$
declare v_phone text := regexp_replace(coalesce(p->>'phone',''), '[^0-9+]', '', 'g');
        v_campus uuid; v_id bigint; v_recent int;
begin
  if length(v_phone) < 10 then return jsonb_build_object('ok', false, 'reason', 'phone'); end if;
  if length(trim(coalesce(p->>'name',''))) < 2 then return jsonb_build_object('ok', false, 'reason', 'name'); end if;
  -- at most 3 forms per phone per hour, 200 per hour site-wide
  select count(*) into v_recent from public.rate_limits where key = 'q:' || v_phone and at > now() - interval '1 hour';
  if v_recent >= 3 then return jsonb_build_object('ok', false, 'reason', 'too_many'); end if;
  select count(*) into v_recent from public.rate_limits where key like 'q:%' and at > now() - interval '1 hour';
  if v_recent >= 200 then return jsonb_build_object('ok', false, 'reason', 'busy'); end if;
  insert into public.rate_limits (key) values ('q:' || v_phone);
  delete from public.rate_limits where at < now() - interval '1 day';

  select c.id into v_campus from public.campuses c where lower(c.name) = lower(trim(coalesce(p->>'campus','')));
  insert into public.queries (kind, name, phone, email, parent_phone, syllabus, exam_session, campus_id, campus_text, school, note)
  values (case when p->>'kind' in ('register','crash','existing','book','other') then p->>'kind' else 'register' end,
          left(trim(p->>'name'), 80), left(v_phone, 20), nullif(left(trim(coalesce(p->>'email','')), 120), ''),
          nullif(left(regexp_replace(coalesce(p->>'parent_phone',''), '[^0-9+]', '', 'g'), 20), ''),
          nullif(left(p->>'syllabus', 40), ''), nullif(left(p->>'session', 40), ''), v_campus,
          case when v_campus is null then nullif(left(p->>'campus', 80), '') end,
          nullif(left(p->>'school', 120), ''), nullif(left(p->>'note', 1000), ''))
  returning id into v_id;
  return jsonb_build_object('ok', true, 'id', v_id);
end $$;
revoke execute on function public.submit_query(jsonb) from public;
grant  execute on function public.submit_query(jsonb) to anon, authenticated;

-- called by every app on open: last seen + sign-in log (once per 15 min)
create or replace function public.touch_session() returns jsonb
language plpgsql security definer set search_path = '' as $$
declare v_last timestamptz; v_p public.profiles;
begin
  select * into v_p from public.profiles where id = auth.uid();
  if v_p.id is null then return jsonb_build_object('ok', false); end if;
  v_last := v_p.last_seen_at;
  update public.profiles set last_seen_at = now() where id = auth.uid();
  if v_last is null or v_last < now() - interval '15 minutes' then
    insert into public.activity_log (actor_id, actor_role, action) values (auth.uid(), v_p.role, 'signin');
  end if;
  return jsonb_build_object('ok', true, 'role', v_p.role, 'status', v_p.status, 'name', v_p.full_name, 'login_id', v_p.login_id);
end $$;
revoke execute on function public.touch_session() from public, anon;
grant  execute on function public.touch_session() to authenticated;

-- Sir's eye on every assistant
create or replace function public.assistant_overview() returns table (
  assistant_id uuid, login_id text, full_name text, status text, can_review_papers boolean, campuses text[],
  open_queries bigint, handled_7d bigint, avg_response_hours numeric, attendance_marked_7d bigint,
  papers_reviewed_7d bigint, actions_7d bigint, last_seen_at timestamptz)
language sql stable security definer set search_path = '' as $$
  select p.id, p.login_id, p.full_name, p.status, p.can_review_papers,
    array(select c.name from public.assistant_campuses ac join public.campuses c on c.id = ac.campus_id where ac.assistant_id = p.id order by c.name),
    (select count(*) from public.queries q where q.assigned_to = p.id and q.status in ('new','contacted')),
    (select count(*) from public.queries q where q.handled_by = p.id and q.handled_at > now() - interval '7 days'),
    (select round(avg(extract(epoch from (q.handled_at - q.created_at)) / 3600)::numeric, 1) from public.queries q where q.handled_by = p.id and q.handled_at is not null),
    (select count(*) from public.attendance a where a.marked_by = p.id and a.marked_at > now() - interval '7 days'),
    (select count(*) from public.submissions s where s.reviewed_by = p.id and s.reviewed_at > now() - interval '7 days'),
    (select count(*) from public.activity_log l where l.actor_id = p.id and l.at > now() - interval '7 days'),
    p.last_seen_at
  from public.profiles p
  where p.role = 'assistant' and public.is_admin()
  order by p.full_name
$$;
revoke execute on function public.assistant_overview() from public, anon;
grant  execute on function public.assistant_overview() to authenticated;

-- dashboard numbers (scoped to what the caller may see)
create or replace function public.dashboard_stats() returns jsonb
language sql stable security definer set search_path = '' as $$
  select case when public.is_admin() then jsonb_build_object(
      'students', (select count(*) from public.students),
      'open_queries', (select count(*) from public.queries where status in ('new','contacted')),
      'papers_waiting', (select count(*) from public.submissions where status = 'pending_review'),
      'assistants', (select count(*) from public.profiles where role = 'assistant' and status = 'active'),
      'signed_in_7d', (select count(*) from public.profiles where role = 'student' and last_seen_at > now() - interval '7 days'),
      'absent_today', (select count(*) from public.attendance where class_date = current_date and status = 'absent'))
  when public.is_assistant() then jsonb_build_object(
      'students', (select count(*) from public.students where campus_id in (select public.my_campus_ids())),
      'open_queries', (select count(*) from public.queries where status in ('new','contacted') and (assigned_to = auth.uid() or campus_id in (select public.my_campus_ids()))),
      'papers_waiting', (select count(*) from public.submissions s where s.status = 'pending_review' and public.can_review_campus(s.campus_id)),
      'absent_today', (select count(*) from public.attendance a where a.class_date = current_date and a.status = 'absent' and a.campus_id in (select public.my_campus_ids())))
  else '{}'::jsonb end
$$;
revoke execute on function public.dashboard_stats() from public, anon;
grant  execute on function public.dashboard_stats() to authenticated;

-- IDs: MFM-1001… for students (P- + same number for their parent), TA-01… for assistants
create sequence public.student_no start 1001;
create sequence public.assistant_no start 1;
revoke all on sequence public.student_no, public.assistant_no from public, anon, authenticated;

-- website: published, upcoming crash courses only
create or replace view public.crash_public with (security_invoker = true) as
  select title, codes, starts, campuses, note from public.crash_courses
  where published and starts >= (now() at time zone 'Asia/Karachi')::date order by starts;
grant select on public.crash_public to anon, authenticated;

-- realtime for the panel bell
do $$ begin
  if exists (select 1 from pg_publication where pubname = 'supabase_realtime') then
    alter publication supabase_realtime add table public.notifications, public.queries, public.submissions;
  end if;
end $$;
