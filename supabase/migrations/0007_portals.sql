-- =====================================================================================
-- 0007 · portals go live
--   A. device limits per student (Sir / campus TA can raise or reset)
--   B. progress for the student and parent portals (results, rank, attendance, board)
--   C. AI-checker submissions land in Papers straight away (until AI marking is switched on)
--   D. more notifications: parents on approved marks, students on new lectures, announcements
--   E. phone push: every new notification is pushed to that person's phones
-- =====================================================================================

-- pg_net lets the database call the push function (Supabase has it; skipped where it isn't available)
do $$ begin
  if exists (select 1 from pg_available_extensions where name = 'pg_net') then create extension if not exists pg_net; end if;
end $$;

-- ------------------------------------------------------------------ settings + secrets (server only)
create table private.settings (key text primary key, value text not null);
insert into private.settings values ('ai_marking', 'off'), ('push_hook_secret', replace(gen_random_uuid()::text, '-', '') || replace(gen_random_uuid()::text, '-', ''))
  on conflict do nothing;
revoke all on private.settings from public, anon, authenticated;

-- ================================================================== A. devices
alter table public.students add column max_devices  int not null default 2 check (max_devices between 1 and 10);
alter table public.students add column board_hidden boolean not null default false;

create table public.student_devices (
  student_id uuid not null references public.students(id) on delete cascade,
  device_id  text not null check (length(device_id) between 16 and 80),
  label      text check (label is null or length(label) <= 80),
  first_at   timestamptz not null default now(),
  last_at    timestamptz not null default now(),
  primary key (student_id, device_id)
);
alter table public.student_devices enable row level security;
create policy sd_read on public.student_devices for select to authenticated
  using (private.is_admin() or student_id = auth.uid()
         or (private.is_assistant() and exists (select 1 from public.students s where s.id = student_id and s.campus_id in (select private.my_campus_ids()))));
revoke insert, update, delete on public.student_devices from anon, authenticated;

-- a staff member who may manage this student (Sir, or a TA of the student's campus)
create or replace function private.can_manage_student(sid uuid) returns boolean
language sql stable security definer set search_path = '' as $$
  select private.is_admin()
      or (private.is_assistant() and exists (select 1 from public.students s where s.id = sid and s.campus_id in (select private.my_campus_ids())))
$$;
grant execute on function private.can_manage_student(uuid) to authenticated, service_role;

-- called on every student sign-in and portal open
create or replace function public.register_device(p_device text, p_label text default null) returns jsonb
language plpgsql security definer set search_path = '' as $$
declare v_max int; v_n int;
begin
  if private.my_role() is distinct from 'student' then return jsonb_build_object('ok', true); end if;
  if p_device is null or length(p_device) not between 16 and 80 then return jsonb_build_object('ok', false, 'reason', 'device'); end if;
  update public.student_devices set last_at = now(), label = coalesce(left(p_label, 80), label)
   where student_id = auth.uid() and device_id = p_device;
  if found then return jsonb_build_object('ok', true); end if;
  select s.max_devices into v_max from public.students s where s.id = auth.uid();
  select count(*) into v_n from public.student_devices where student_id = auth.uid();
  if v_n >= coalesce(v_max, 2) then return jsonb_build_object('ok', false, 'reason', 'device_limit', 'max', v_max); end if;
  insert into public.student_devices (student_id, device_id, label) values (auth.uid(), p_device, left(p_label, 80));
  insert into public.activity_log (actor_id, actor_role, action, entity, entity_id, detail)
  values (auth.uid(), 'student', 'device.added', 'student', auth.uid()::text, jsonb_build_object('label', left(p_label, 80), 'count', v_n + 1));
  return jsonb_build_object('ok', true, 'new', true);
end $$;

create or replace function public.set_max_devices(p_student uuid, p_max int) returns jsonb
language plpgsql security definer set search_path = '' as $$
begin
  if not private.can_manage_student(p_student) then return jsonb_build_object('ok', false, 'reason', 'not_allowed'); end if;
  if p_max not between 1 and 10 then return jsonb_build_object('ok', false, 'reason', 'range'); end if;
  update public.students set max_devices = p_max where id = p_student;
  return jsonb_build_object('ok', true);
end $$;


-- lecture video only for a registered device (replaces the one-argument version)
create or replace function public.get_lecture(p_lecture uuid, p_device text) returns jsonb
language plpgsql security definer set search_path = '' as $$
declare v_l public.lectures; v_p public.profiles; v_syl text; v_recent int;
begin
  select * into v_p from public.profiles where id = auth.uid();
  if v_p.id is null then return jsonb_build_object('ok', false, 'reason', 'no_student'); end if;
  if v_p.status <> 'active' then return jsonb_build_object('ok', false, 'reason', 'paused'); end if;
  select * into v_l from public.lectures where id = p_lecture;
  if v_l.id is null or (not v_l.published and v_p.role <> 'admin') then return jsonb_build_object('ok', false, 'reason', 'no_lecture'); end if;
  if v_p.role = 'student' then
    if not exists (select 1 from public.student_devices d where d.student_id = v_p.id and d.device_id = p_device) then
      return jsonb_build_object('ok', false, 'reason', 'device');
    end if;
    select s.syllabus into v_syl from public.students s where s.id = v_p.id;
    if v_l.syllabus <> 'all' and v_l.syllabus is distinct from v_syl then return jsonb_build_object('ok', false, 'reason', 'wrong_syllabus'); end if;
    select count(*) into v_recent from public.rate_limits where key = 'lec:' || v_p.id and at > now() - interval '1 hour';
    if v_recent >= 40 then return jsonb_build_object('ok', false, 'reason', 'too_many'); end if;
    insert into public.rate_limits (key) values ('lec:' || v_p.id);
    insert into public.lecture_views (student_id, lecture_id) values (v_p.id, v_l.id)
      on conflict (student_id, lecture_id) do update set opens = public.lecture_views.opens + 1, last_at = now();
    update public.student_devices set last_at = now() where student_id = v_p.id and device_id = p_device;
  elsif v_p.role <> 'admin' then
    return jsonb_build_object('ok', false, 'reason', 'no_student');
  end if;
  return jsonb_build_object('ok', true, 'id', v_l.id, 'syllabus', v_l.syllabus, 'topic', v_l.topic, 'title', v_l.title,
    'minutes', v_l.minutes, 'video', v_l.youtube_id, 'student_id', v_p.login_id, 'name', v_p.full_name);
end $$;
revoke execute on function public.get_lecture(uuid) from public, anon, authenticated;

-- ================================================================== B. progress
create or replace function private.student_avgs(p_until timestamptz default null)
returns table (student_id uuid, campus_id uuid, avg50 numeric)
language sql stable security definer set search_path = '' as $$
  select s.student_id, st.campus_id, avg(s.final_marks / nullif(coalesce(s.ai_max, 50), 0) * 50)
  from public.submissions s join public.students st on st.id = s.student_id
  join public.profiles p on p.id = s.student_id and p.status = 'active'
  where s.status = 'approved' and s.mode = 'test' and s.final_marks is not null
    and (p_until is null or s.reviewed_at <= p_until)
  group by s.student_id, st.campus_id
$$;

create or replace function public.student_progress(p_student uuid default null) returns jsonb
language plpgsql stable security definer set search_path = '' as $$
declare sid uuid := coalesce(p_student, auth.uid()); v jsonb; v_me numeric; v_pos int; v_cpos int; v_campus uuid; v_hist jsonb := '[]'; r record; v_board jsonb := null;
begin
  if not private.can_see_student(sid) then return jsonb_build_object('ok', false); end if;
  select st.campus_id into v_campus from public.students st where st.id = sid;

  select a.avg50 into v_me from private.student_avgs() a where a.student_id = sid;
  if v_me is not null then
    select 1 + count(*) into v_pos  from private.student_avgs() a where a.avg50 > v_me;
    select 1 + count(*) into v_cpos from private.student_avgs() a where a.avg50 > v_me and a.campus_id is not distinct from v_campus;
    -- position after each of this student's approved tests
    for r in select s.reviewed_at from public.submissions s
             where s.student_id = sid and s.status = 'approved' and s.mode = 'test' and s.final_marks is not null order by s.reviewed_at loop
      v_hist := v_hist || to_jsonb((select 1 + count(*) from private.student_avgs(r.reviewed_at) a
                                    where a.avg50 > (select b.avg50 from private.student_avgs(r.reviewed_at) b where b.student_id = sid)));
    end loop;
  end if;

  -- the leaderboard (first name + initial only) is shown to the student themself
  if sid = auth.uid() then
    select jsonb_agg(jsonb_build_object('me', a.student_id = sid, 'name',
             case when st.board_hidden and a.student_id <> sid then 'Hidden student'
                  else split_part(p.full_name, ' ', 1) || coalesce(' ' || left(nullif(split_part(p.full_name, ' ', 2), ''), 1) || '.', '') end,
             'campus', c.name, 'campus_id', a.campus_id, 'avg', round(a.avg50 * 2, 1)) order by a.avg50 desc)
      into v_board
    from private.student_avgs() a join public.profiles p on p.id = a.student_id
    join public.students st on st.id = a.student_id left join public.campuses c on c.id = a.campus_id;
  end if;

  select jsonb_build_object('ok', true,
    'id', p.login_id, 'name', p.full_name, 'phone', p.phone, 'syllabus', st.syllabus, 'session', st.exam_session,
    'campus', c.name, 'campus_id', st.campus_id, 'campus_kind', c.kind, 'joined', st.joined_at,
    'max_devices', st.max_devices, 'devices', (select count(*) from public.student_devices d where d.student_id = sid),
    'board_hidden', st.board_hidden,
    'avg', round(v_me * 2, 1), 'position', v_pos, 'campus_position', v_cpos, 'positions', v_hist, 'board', v_board,
    'results', coalesce((select jsonb_agg(jsonb_build_object('paper', s.paper, 'mode', s.mode, 'at', s.reviewed_at,
                 'marks50', round(s.final_marks / nullif(coalesce(s.ai_max, 50), 0) * 50, 1), 'marks', s.final_marks, 'max', coalesce(s.ai_max, 50),
                 'comment', s.teacher_comment, 'status', s.status) order by s.reviewed_at)
               from public.submissions s where s.student_id = sid and s.status in ('approved', 'returned')), '[]'),
    'waiting', coalesce((select jsonb_agg(jsonb_build_object('paper', s.paper, 'mode', s.mode, 'at', s.created_at) order by s.created_at desc)
               from public.submissions s where s.student_id = sid and s.status in ('marking', 'ai_done', 'pending_review')), '[]'),
    'attendance', coalesce((select jsonb_agg(jsonb_build_object('d', a.class_date, 's', a.status) order by a.class_date desc)
               from (select class_date, status from public.attendance where student_id = sid order by class_date desc limit 60) a), '[]'),
    'alerts', coalesce((select jsonb_agg(x.third_absence order by x.third_absence desc) from public.absence_alerts x where x.student_id = sid), '[]'),
    'parents', case when sid = auth.uid() or private.can_manage_student(sid) then
               coalesce((select jsonb_agg(pp.login_id) from public.parent_links l join public.profiles pp on pp.id = l.parent_id where l.student_id = sid), '[]') end,
    'announcements', coalesce((select jsonb_agg(jsonb_build_object('title', n.title, 'body', n.body, 'at', n.created_at) order by n.created_at desc)
               from (select * from public.announcements an where an.campus_id is null or an.campus_id = st.campus_id order by an.created_at desc limit 8) n), '[]'))
    into v
  from public.profiles p join public.students st on st.id = p.id left join public.campuses c on c.id = st.campus_id
  where p.id = sid;
  return v;
end $$;

create or replace function public.set_board_hidden(p_hidden boolean) returns void
language sql security definer set search_path = '' as $$
  update public.students set board_hidden = coalesce(p_hidden, false) where id = auth.uid() and private.my_role() = 'student'
$$;

-- a parent's children
create or replace function public.my_children() returns table (student_id uuid, login_id text, full_name text)
language sql stable security definer set search_path = '' as $$
  select p.id, p.login_id, p.full_name from public.parent_links l join public.profiles p on p.id = l.student_id
  where l.parent_id = auth.uid() and private.my_role() = 'parent' order by p.full_name
$$;

-- ================================================================== D. announcements
create table public.announcements (
  id         bigint generated always as identity primary key,
  campus_id  uuid references public.campuses(id) on delete cascade,     -- null = every student
  title      text not null check (length(title) between 2 and 120),
  body       text check (body is null or length(body) <= 600),
  to_parents boolean not null default true,
  created_by uuid references public.profiles(id) on delete set null,
  created_at timestamptz not null default now()
);
alter table public.announcements enable row level security;
create policy an_read on public.announcements for select to authenticated using (
  private.is_admin()
  or (private.is_assistant() and (campus_id is null or campus_id in (select private.my_campus_ids())))
  or exists (select 1 from public.students s where s.id = auth.uid() and (announcements.campus_id is null or s.campus_id = announcements.campus_id))
  or exists (select 1 from public.parent_links l join public.students s on s.id = l.student_id
             where l.parent_id = auth.uid() and (announcements.campus_id is null or s.campus_id = announcements.campus_id)));
revoke insert, update, delete on public.announcements from anon, authenticated;

create or replace function public.announce(p_campus uuid, p_title text, p_body text default null, p_to_parents boolean default true) returns jsonb
language plpgsql security definer set search_path = '' as $$
declare v_id bigint; v_n int := 0; r record;
begin
  if not (private.is_admin() or (private.is_assistant() and p_campus is not null and p_campus in (select private.my_campus_ids()))) then
    return jsonb_build_object('ok', false, 'reason', 'not_allowed');
  end if;
  if length(trim(coalesce(p_title, ''))) < 2 then return jsonb_build_object('ok', false, 'reason', 'title'); end if;
  insert into public.announcements (campus_id, title, body, to_parents, created_by)
  values (p_campus, left(trim(p_title), 120), nullif(left(trim(coalesce(p_body, '')), 600), ''), coalesce(p_to_parents, true), auth.uid())
  returning id into v_id;
  for r in select st.id from public.students st join public.profiles p on p.id = st.id and p.status = 'active'
           where p_campus is null or st.campus_id = p_campus loop
    perform public.notify(r.id, 'announcement', left(trim(p_title), 120), nullif(left(trim(coalesce(p_body, '')), 600), ''), '/portal');
    v_n := v_n + 1;
  end loop;
  if coalesce(p_to_parents, true) then
    for r in select distinct l.parent_id from public.parent_links l join public.students st on st.id = l.student_id
             join public.profiles p on p.id = l.parent_id and p.status = 'active'
             where p_campus is null or st.campus_id = p_campus loop
      perform public.notify(r.parent_id, 'announcement', left(trim(p_title), 120), nullif(left(trim(coalesce(p_body, '')), 600), ''), '/parent');
    end loop;
  end if;
  insert into public.activity_log (actor_id, actor_role, action, entity, entity_id, detail)
  values (auth.uid(), private.my_role(), 'announcement.sent', 'announcement', v_id::text, jsonb_build_object('title', left(p_title, 120), 'campus', p_campus, 'students', v_n));
  return jsonb_build_object('ok', true, 'students', v_n);
end $$;

-- ================================================================== C. submissions from the AI checker
alter policy sub_student_ins on public.submissions with check (
  student_id = auth.uid() and private.my_role() = 'student' and reviewed_by is null and final_marks is null);

create or replace function public.submission_guard() returns trigger
language plpgsql security definer set search_path = '' as $$
begin
  if tg_op = 'INSERT' then
    select s.campus_id, s.syllabus into new.campus_id, new.syllabus from public.students s where s.id = new.student_id;
    -- with AI marking off, every answer goes straight to Sir / the campus TA to mark
    new.status := case when (select value from private.settings where key = 'ai_marking') = 'on' then 'marking' else 'pending_review' end;
    new.final_marks := null; new.reviewed_by := null; new.reviewed_at := null; new.created_at := now();
    new.paper := left(new.paper, 160);
  else
    new.student_id := old.student_id; new.campus_id := old.campus_id; new.created_at := old.created_at;
    if new.status in ('approved','returned') and old.status not in ('approved','returned') then
      new.reviewed_by := auth.uid(); new.reviewed_at := now();
    end if;
  end if;
  return new;
end $$;

-- who hears about a paper that needs marking (respects Sir's campus and per-TA switches)
create or replace function private.announce_paper(p_sub public.submissions) returns void
language plpgsql security definer set search_path = '' as $$
declare v_name text; v_allow boolean; r record; v_t text;
begin
  select p.full_name into v_name from public.profiles p where p.id = p_sub.student_id;
  v_t := case when p_sub.mode = 'test' then 'Test to approve: ' else 'Paper to check: ' end || v_name;
  perform public.notify_admins('paper', v_t, p_sub.paper, '/#papers');
  select c.papers_to_assistants into v_allow from public.campuses c where c.id = p_sub.campus_id;
  if coalesce(v_allow, false) then
    for r in select ac.assistant_id from public.assistant_campuses ac
             join public.profiles p on p.id = ac.assistant_id and p.status = 'active' and p.can_review_papers
             where ac.campus_id = p_sub.campus_id loop
      perform public.notify(r.assistant_id, 'paper', v_t, p_sub.paper, '/#papers');
    end loop;
  end if;
end $$;

create or replace function public.submission_new() returns trigger
language plpgsql security definer set search_path = '' as $$
begin
  if new.status = 'pending_review' then perform private.announce_paper(new); end if;
  return null;
end $$;
create trigger submissions_new after insert on public.submissions for each row execute function public.submission_new();

create or replace function public.submission_route() returns trigger
language plpgsql security definer set search_path = '' as $$
declare v_name text; r record;
begin
  if new.status in ('ai_done','pending_review') and old.status = 'marking' then
    perform private.announce_paper(new);
  elsif new.status in ('approved','returned') and old.status not in ('approved','returned') then
    select p.full_name into v_name from public.profiles p where p.id = new.student_id;
    perform public.notify(new.student_id, 'paper', case when new.status = 'approved' then 'Your marks are ready' else 'Your paper came back with comments' end,
                          new.paper, '/portal#results');
    if new.status = 'approved' then
      for r in select l.parent_id from public.parent_links l join public.profiles p on p.id = l.parent_id and p.status = 'active'
               where l.student_id = new.student_id loop
        perform public.notify(r.parent_id, 'marks', split_part(v_name, ' ', 1) || '''s marks are in',
          new.paper || coalesce(': ' || new.final_marks || '/' || coalesce(new.ai_max, 50), ''), '/parent');
      end loop;
    end if;
    insert into public.activity_log (actor_id, actor_role, action, entity, entity_id, detail)
    values (auth.uid(), (select role from public.profiles where id = auth.uid()), 'paper.' || new.status, 'submission', new.id::text,
            jsonb_build_object('marks', new.final_marks, 'student', v_name));
  end if;
  return null;
end $$;

-- new lecture → that syllabus's students hear about it
create or replace function public.lecture_new() returns trigger
language plpgsql security definer set search_path = '' as $$
declare r record;
begin
  if new.published and (tg_op = 'INSERT' or not old.published) then
    for r in select st.id from public.students st join public.profiles p on p.id = st.id and p.status = 'active'
             where new.syllabus = 'all' or st.syllabus = new.syllabus loop
      perform public.notify(r.id, 'lecture', 'New lecture: ' || new.title, new.topic, '/portal#lectures');
    end loop;
  end if;
  return null;
end $$;
create trigger lectures_new after insert or update of published on public.lectures for each row execute function public.lecture_new();


create or replace function public.push_public_key() returns text
language sql stable security definer set search_path = '' as $$ select value from private.settings where key = 'vapid_public' $$;

-- server-only helpers for the `push` edge function
create or replace function public.push_config() returns jsonb
language sql stable security definer set search_path = '' as $$
  select jsonb_object_agg(key, value) from private.settings where key in ('vapid_public', 'vapid_private', 'push_hook_secret')
$$;
create or replace function public.push_set_vapid(p_public text, p_private text) returns boolean
language plpgsql security definer set search_path = '' as $$
begin
  if exists (select 1 from private.settings where key = 'vapid_public') then return false; end if;
  insert into private.settings values ('vapid_public', p_public), ('vapid_private', p_private);
  return true;
end $$;
create or replace function public.push_targets(p_id bigint) returns jsonb
language sql stable security definer set search_path = '' as $$
  select jsonb_build_object('title', n.title, 'body', n.body, 'link', n.link, 'kind', n.kind, 'role', p.role,
    'subs', coalesce((select jsonb_agg(jsonb_build_object('endpoint', s.endpoint, 'p256dh', s.p256dh, 'auth', s.auth))
                      from public.push_subscriptions s where s.profile_id = n.recipient_id), '[]'))
  from public.notifications n join public.profiles p on p.id = n.recipient_id where n.id = p_id
$$;

-- every new notification for someone with a phone registered → ask the push function to deliver it
create or replace function public.notification_push() returns trigger
language plpgsql security definer set search_path = '' as $$
begin
  if to_regnamespace('net') is null then return null; end if;
  if not exists (select 1 from public.push_subscriptions s where s.profile_id = new.recipient_id) then return null; end if;
  execute 'select net.http_post(url := $1, body := $2, headers := $3)'
    using 'https://xgrqzlfmnkdosbaahkvn.supabase.co/functions/v1/push',
          jsonb_build_object('id', new.id),
          jsonb_build_object('Content-Type', 'application/json',
                             'x-push-secret', (select value from private.settings where key = 'push_hook_secret'));
  return null;
end $$;
create trigger notifications_push after insert on public.notifications for each row execute function public.notification_push();

-- ================================================================== who may call what
revoke execute on function public.lecture_new(), public.submission_new(), public.notification_push() from public, anon, authenticated;
revoke execute on function public.register_device(text, text), public.set_max_devices(uuid, int),
  public.get_lecture(uuid, text), public.student_progress(uuid), public.set_board_hidden(boolean), public.my_children(),
  public.announce(uuid, text, text, boolean) from public, anon;
grant execute on function public.register_device(text, text), public.set_max_devices(uuid, int),
  public.get_lecture(uuid, text), public.student_progress(uuid), public.set_board_hidden(boolean), public.my_children(),
  public.announce(uuid, text, text, boolean) to authenticated;
grant execute on function public.push_public_key() to anon, authenticated;
revoke execute on function public.push_config(), public.push_set_vapid(text, text), public.push_targets(bigint)
  from public, anon, authenticated;
grant execute on function public.push_config(), public.push_set_vapid(text, text), public.push_targets(bigint) to service_role;
revoke all on function private.student_avgs(timestamptz) from public, anon, authenticated;
revoke execute on function private.announce_paper(public.submissions) from public, anon, authenticated;
do $$ begin
  if exists (select 1 from pg_publication where pubname = 'supabase_realtime') then
    alter publication supabase_realtime add table public.announcements;
  end if;
end $$;
