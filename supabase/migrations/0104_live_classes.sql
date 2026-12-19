-- 0104 · Live classes with a moderated chat (19 Dec 2026)
-- Sir goes live on YouTube (unlisted), pastes the link + a title in the admin panel and picks who can watch:
-- every student, a syllabus (2058 / 0493) and/or campuses. Matching students get a notification and watch in the
-- portal with a chat beside the stream. Sir, managers and assistants can close/open the chat, delete a message
-- and mute a student for this class or from now on. Ending the class can save it under Lectures.
-- All writes go through the functions below; tables are read-only to clients (row security decides who sees what),
-- and the three tables are in the realtime publication so the portal updates live.

create table if not exists public.live_classes (
  id uuid primary key default gen_random_uuid(),
  title text not null check (length(btrim(title)) between 3 and 120),
  youtube_id text not null check (youtube_id ~ '^[A-Za-z0-9_-]{11}$'),
  all_students boolean not null default false,
  syllabi text[] not null default '{}',
  campus_ids uuid[] not null default '{}',
  status text not null default 'live' check (status in ('live', 'ended')),
  chat_open boolean not null default true,
  started_at timestamptz not null default now(),
  ended_at timestamptz,
  created_by uuid default auth.uid(),
  lecture_id uuid references public.lectures(id) on delete set null,
  check (all_students or cardinality(syllabi) > 0 or cardinality(campus_ids) > 0)
);
create index if not exists live_classes_status on public.live_classes (status, started_at desc);

create table if not exists public.live_chat (
  id bigint generated always as identity primary key,
  live_id uuid not null references public.live_classes(id) on delete cascade,
  user_id uuid not null,
  name text not null,
  staff boolean not null default false,
  body text not null,
  created_at timestamptz not null default now(),
  deleted_at timestamptz,
  deleted_by uuid,
  check (deleted_at is not null or length(body) between 1 and 300)
);
create index if not exists live_chat_live on public.live_chat (live_id, id);

create table if not exists public.live_mutes (
  id bigint generated always as identity primary key,
  live_id uuid references public.live_classes(id) on delete cascade,   -- null = muted in every class from now on
  student_id uuid not null references public.profiles(id) on delete cascade,
  muted_by uuid default auth.uid(),
  at timestamptz not null default now()
);
create unique index if not exists live_mutes_one on public.live_mutes (student_id, live_id) where live_id is not null;
create unique index if not exists live_mutes_always on public.live_mutes (student_id) where live_id is null;

/* who may watch a class: staff always; a student when active and in the class's audience */
create or replace function private.live_can_watch(p_live uuid) returns boolean
language sql stable security definer set search_path to '' as $$
  select private.is_admin() or private.is_assistant() or exists (
    select 1 from public.live_classes l
      join public.profiles p on p.id = auth.uid() and p.role = 'student' and p.status = 'active'
      join public.students s on s.id = p.id
     where l.id = p_live
       and (l.all_students or s.syllabus = any (l.syllabi) or s.campus_id = any (l.campus_ids)))
$$;
create or replace function private.live_staff() returns boolean
language sql stable security definer set search_path to '' as $$ select private.is_admin() or private.is_assistant() $$;

alter table public.live_classes enable row level security;
alter table public.live_chat enable row level security;
alter table public.live_mutes enable row level security;
revoke all on public.live_classes, public.live_chat, public.live_mutes from anon, authenticated;
grant select on public.live_classes, public.live_chat, public.live_mutes to authenticated;

drop policy if exists live_read on public.live_classes;
create policy live_read on public.live_classes for select to authenticated using (private.live_can_watch(id));
drop policy if exists live_chat_read on public.live_chat;
create policy live_chat_read on public.live_chat for select to authenticated using (private.live_can_watch(live_id));
drop policy if exists live_mutes_read on public.live_mutes;
create policy live_mutes_read on public.live_mutes for select to authenticated using (student_id = auth.uid() or private.live_staff());
drop policy if exists staff_2step on public.live_classes;
create policy staff_2step on public.live_classes as restrictive for all to authenticated using ((select private.staff_ok())) with check ((select private.staff_ok()));
drop policy if exists staff_2step on public.live_chat;
create policy staff_2step on public.live_chat as restrictive for all to authenticated using ((select private.staff_ok())) with check ((select private.staff_ok()));
drop policy if exists staff_2step on public.live_mutes;
create policy staff_2step on public.live_mutes as restrictive for all to authenticated using ((select private.staff_ok())) with check ((select private.staff_ok()));

do $$ begin
  if not exists (select 1 from pg_publication_tables where pubname = 'supabase_realtime' and tablename = 'live_classes') then
    alter publication supabase_realtime add table public.live_classes; end if;
  if not exists (select 1 from pg_publication_tables where pubname = 'supabase_realtime' and tablename = 'live_chat') then
    alter publication supabase_realtime add table public.live_chat; end if;
  if not exists (select 1 from pg_publication_tables where pubname = 'supabase_realtime' and tablename = 'live_mutes') then
    alter publication supabase_realtime add table public.live_mutes; end if;
end $$;

/* a YouTube link or id → the 11-character video id (watch?v=, youtu.be/, /live/, /embed/, /shorts/) */
create or replace function private.yt_id(p text) returns text
language sql immutable set search_path to '' as $$
  select coalesce(
    substring(p from '(?:v=|youtu\.be/|/live/|/embed/|/shorts/)([A-Za-z0-9_-]{11})'),
    case when btrim(p) ~ '^[A-Za-z0-9_-]{11}$' then btrim(p) end)
$$;

/* Sir (or a manager) starts a class: who can watch + notifications to them */
create or replace function public.live_start(p jsonb) returns jsonb
language plpgsql security definer set search_path to '' as $$
declare
  v_title text := btrim(left(coalesce(p->>'title', ''), 120));
  v_yt text := private.yt_id(coalesce(p->>'url', ''));
  v_all boolean := coalesce((p->>'all')::boolean, false);
  v_syl text[] := array(select x from jsonb_array_elements_text(coalesce(p->'syllabi', '[]')) x where x in ('2058', '0493'));
  v_camp uuid[] := array(select x::uuid from jsonb_array_elements_text(coalesce(p->'campuses', '[]')) x where x ~ '^[0-9a-f-]{36}$');
  v_id uuid; n int;
begin
  if not private.is_admin() then return jsonb_build_object('ok', false, 'reason', 'not_allowed'); end if;
  if length(v_title) < 3 then return jsonb_build_object('ok', false, 'reason', 'title'); end if;
  if v_yt is null then return jsonb_build_object('ok', false, 'reason', 'link'); end if;
  if not v_all and cardinality(v_syl) = 0 and cardinality(v_camp) = 0 then return jsonb_build_object('ok', false, 'reason', 'audience'); end if;
  insert into public.live_classes (title, youtube_id, all_students, syllabi, campus_ids)
  values (v_title, v_yt, v_all, v_syl, v_camp) returning id into v_id;
  insert into public.notifications (recipient_id, kind, title, body, link, ref)
  select p2.id, 'live', 'Sir Fazil is live now', v_title || ' · tap to join the class', '/portal#live', v_id
    from public.profiles p2 join public.students s on s.id = p2.id
   where p2.role = 'student' and p2.status = 'active'
     and (v_all or s.syllabus = any (v_syl) or s.campus_id = any (v_camp));
  get diagnostics n = row_count;
  insert into public.activity_log (actor_id, actor_role, action, entity, entity_id, detail)
  values (auth.uid(), 'admin', 'live.start', 'live_class', v_id::text, jsonb_build_object('title', v_title, 'notified', n));
  return jsonb_build_object('ok', true, 'id', v_id, 'youtube_id', v_yt, 'notified', n);
end $$;

/* end a class; optionally save the recording under Lectures (same YouTube video) */
create or replace function public.live_end(p_id uuid, p_save boolean default true, p_topic text default null) returns jsonb
language plpgsql security definer set search_path to '' as $$
declare l public.live_classes; v_lec uuid;
begin
  if not private.is_admin() then return jsonb_build_object('ok', false, 'reason', 'not_allowed'); end if;
  select * into l from public.live_classes where id = p_id for update;
  if l.id is null then return jsonb_build_object('ok', false, 'reason', 'none'); end if;
  if p_save and l.lecture_id is null then
    insert into public.lectures (syllabus, topic, title, youtube_id, courses, kind, yt_kind, published, created_by, sort)
    values (coalesce(l.syllabi[1], '2058'), coalesce(nullif(btrim(left(p_topic, 80)), ''), 'Live classes'), l.title, l.youtube_id,
            case when cardinality(l.syllabi) > 0 then l.syllabi else array['2058', '0493'] end,
            'video', 'unlisted', true, auth.uid(), 0)
    returning id into v_lec;
  end if;
  update public.live_classes set status = 'ended', ended_at = coalesce(ended_at, now()), chat_open = false,
         lecture_id = coalesce(lecture_id, v_lec) where id = p_id;
  insert into public.activity_log (actor_id, actor_role, action, entity, entity_id, detail)
  values (auth.uid(), 'admin', 'live.end', 'live_class', p_id::text, jsonb_build_object('saved', v_lec is not null));
  return jsonb_build_object('ok', true, 'lecture_id', coalesce(l.lecture_id, v_lec));
end $$;

/* chat controls: Sir, managers and assistants */
create or replace function public.live_chat_set(p_id uuid, p_open boolean) returns jsonb
language plpgsql security definer set search_path to '' as $$
begin
  if not private.live_staff() then return jsonb_build_object('ok', false, 'reason', 'not_allowed'); end if;
  update public.live_classes set chat_open = p_open where id = p_id and status = 'live';
  if not found then return jsonb_build_object('ok', false, 'reason', 'none'); end if;
  return jsonb_build_object('ok', true, 'open', p_open);
end $$;

create or replace function public.live_mute(p_live uuid, p_student uuid, p_forever boolean default false) returns jsonb
language plpgsql security definer set search_path to '' as $$
begin
  if not private.live_staff() then return jsonb_build_object('ok', false, 'reason', 'not_allowed'); end if;
  if not exists (select 1 from public.profiles where id = p_student and role = 'student') then return jsonb_build_object('ok', false, 'reason', 'student'); end if;
  if p_forever then
    insert into public.live_mutes (live_id, student_id) values (null, p_student) on conflict do nothing;
  else
    insert into public.live_mutes (live_id, student_id) values (p_live, p_student) on conflict do nothing;
  end if;
  return jsonb_build_object('ok', true);
end $$;

create or replace function public.live_unmute(p_live uuid, p_student uuid) returns jsonb
language plpgsql security definer set search_path to '' as $$
begin
  if not private.live_staff() then return jsonb_build_object('ok', false, 'reason', 'not_allowed'); end if;
  delete from public.live_mutes where student_id = p_student and (live_id is null or live_id = p_live);
  return jsonb_build_object('ok', true);
end $$;

create or replace function public.live_msg_delete(p_msg bigint) returns jsonb
language plpgsql security definer set search_path to '' as $$
begin
  if not private.live_staff() then return jsonb_build_object('ok', false, 'reason', 'not_allowed'); end if;
  update public.live_chat set deleted_at = now(), deleted_by = auth.uid(), body = '' where id = p_msg and deleted_at is null;
  return jsonb_build_object('ok', found);
end $$;

/* send a chat message: must be watching, class live, chat open (staff can always speak), not muted, not too fast */
create or replace function public.live_say(p_live uuid, p_body text) returns jsonb
language plpgsql security definer set search_path to '' as $$
declare
  v_body text := btrim(regexp_replace(left(coalesce(p_body, ''), 600), '[[:cntrl:]]+', ' ', 'g'));
  v_staff boolean := private.live_staff(); l public.live_classes; v_name text; v_last timestamptz; n int;
begin
  if not private.live_can_watch(p_live) then return jsonb_build_object('ok', false, 'reason', 'not_allowed'); end if;
  select * into l from public.live_classes where id = p_live;
  if l.status <> 'live' then return jsonb_build_object('ok', false, 'reason', 'ended'); end if;
  if not l.chat_open and not v_staff then return jsonb_build_object('ok', false, 'reason', 'closed'); end if;
  if length(v_body) = 0 then return jsonb_build_object('ok', false, 'reason', 'empty'); end if;
  if length(v_body) > 300 then return jsonb_build_object('ok', false, 'reason', 'long'); end if;
  if not v_staff then
    if exists (select 1 from public.live_mutes where student_id = auth.uid() and (live_id is null or live_id = p_live)) then
      return jsonb_build_object('ok', false, 'reason', 'muted'); end if;
    select max(created_at), count(*) filter (where created_at > now() - interval '1 minute') into v_last, n
      from public.live_chat where live_id = p_live and user_id = auth.uid() and created_at > now() - interval '1 minute';
    if v_last > now() - interval '3 seconds' or n >= 12 then return jsonb_build_object('ok', false, 'reason', 'slow'); end if;
  end if;
  select case when v_staff then coalesce(nullif(btrim(full_name), ''), 'Team')
              else split_part(btrim(full_name), ' ', 1) || coalesce(' ' || left(nullif(split_part(btrim(full_name), ' ', 2), ''), 1) || '.', '') end
    into v_name from public.profiles where id = auth.uid();
  insert into public.live_chat (live_id, user_id, name, staff, body) values (p_live, auth.uid(), coalesce(v_name, 'Student'), v_staff, v_body);
  return jsonb_build_object('ok', true);
end $$;

revoke execute on function public.live_start(jsonb), public.live_end(uuid, boolean, text), public.live_chat_set(uuid, boolean),
  public.live_mute(uuid, uuid, boolean), public.live_unmute(uuid, uuid), public.live_msg_delete(bigint), public.live_say(uuid, text) from public, anon;
grant execute on function public.live_start(jsonb), public.live_end(uuid, boolean, text), public.live_chat_set(uuid, boolean),
  public.live_mute(uuid, uuid, boolean), public.live_unmute(uuid, uuid), public.live_msg_delete(bigint), public.live_say(uuid, text) to authenticated, service_role;
revoke execute on function private.live_can_watch(uuid), private.live_staff() from public, anon;
grant execute on function private.live_can_watch(uuid), private.live_staff() to authenticated, service_role;
