-- 0107 · Planned live classes (19 Dec 2026)
-- Sir plans a class ahead (title, day and time, length, a note, who it's for). It shows under "Live classes" in the portal
-- for those students and their parents. When he goes live from a planned class, the plan is linked to the live class
-- and leaves the list. Only new objects: nothing from 0104/0105 changes. Planning a class sends no notification
-- (live_start still notifies when the class begins).

create table if not exists public.live_schedule (
  id uuid primary key default gen_random_uuid(),
  title text not null check (length(btrim(title)) between 3 and 120),
  note text not null default '' check (length(note) <= 240),
  starts_at timestamptz not null,
  minutes int not null default 60 check (minutes between 10 and 300),
  all_students boolean not null default false,
  syllabi text[] not null default '{}',
  campus_ids uuid[] not null default '{}',
  live_id uuid references public.live_classes(id) on delete set null,
  created_by uuid default auth.uid(),
  created_at timestamptz not null default now(),
  check (all_students or cardinality(syllabi) > 0 or cardinality(campus_ids) > 0)
);
create index if not exists live_schedule_next on public.live_schedule (starts_at) where live_id is null;

create or replace function private.live_plan_can_see(p_plan uuid) returns boolean
language sql stable security definer set search_path to '' as $$
  select private.live_staff() or exists (
    select 1 from public.live_schedule l
      join public.profiles p on p.id = auth.uid() and p.role = 'student' and p.status = 'active'
      join public.students s on s.id = p.id
     where l.id = p_plan and (l.all_students or s.syllabus = any (l.syllabi) or s.campus_id = any (l.campus_ids)))
$$;

alter table public.live_schedule enable row level security;
revoke all on public.live_schedule from anon, authenticated;
grant select on public.live_schedule to authenticated;
drop policy if exists live_schedule_read on public.live_schedule;
create policy live_schedule_read on public.live_schedule for select to authenticated using (private.live_plan_can_see(id));
drop policy if exists staff_2step on public.live_schedule;
create policy staff_2step on public.live_schedule as restrictive for all to authenticated
  using ((select private.staff_ok())) with check ((select private.staff_ok()));

do $$ begin
  if not exists (select 1 from pg_publication_tables where pubname = 'supabase_realtime' and tablename = 'live_schedule') then
    alter publication supabase_realtime add table public.live_schedule; end if;
end $$;

/* Sir (or a manager) plans a class, or changes one he planned (p.id) */
create or replace function public.live_plan(p jsonb) returns jsonb
language plpgsql security definer set search_path to '' as $$
declare
  v_title text := btrim(left(coalesce(p->>'title', ''), 120));
  v_note text := btrim(left(coalesce(p->>'note', ''), 240));
  v_at timestamptz; v_min int;
  v_all boolean := coalesce((p->>'all')::boolean, false);
  v_syl text[] := array(select x from jsonb_array_elements_text(coalesce(p->'syllabi', '[]')) x where x in ('2058', '0493'));
  v_camp uuid[] := array(select x::uuid from jsonb_array_elements_text(coalesce(p->'campuses', '[]')) x where x ~ '^[0-9a-f-]{36}$');
  v_id uuid := nullif(p->>'id', '')::uuid;
begin
  if not private.is_admin() then return jsonb_build_object('ok', false, 'reason', 'not_allowed'); end if;
  if length(v_title) < 3 then return jsonb_build_object('ok', false, 'reason', 'title'); end if;
  begin v_at := (p->>'starts_at')::timestamptz; exception when others then v_at := null; end;
  if v_at is null or v_at < now() or v_at > now() + interval '1 year' then return jsonb_build_object('ok', false, 'reason', 'time'); end if;
  v_min := least(300, greatest(10, case when p->>'minutes' ~ '^\d{1,3}$' then (p->>'minutes')::int else 60 end));
  if not v_all and cardinality(v_syl) = 0 and cardinality(v_camp) = 0 then return jsonb_build_object('ok', false, 'reason', 'audience'); end if;
  if v_id is null then
    insert into public.live_schedule (title, note, starts_at, minutes, all_students, syllabi, campus_ids)
    values (v_title, v_note, v_at, v_min, v_all, v_syl, v_camp) returning id into v_id;
  else
    update public.live_schedule set title = v_title, note = v_note, starts_at = v_at, minutes = v_min,
           all_students = v_all, syllabi = v_syl, campus_ids = v_camp where id = v_id and live_id is null;
    if not found then return jsonb_build_object('ok', false, 'reason', 'none'); end if;
  end if;
  insert into public.activity_log (actor_id, actor_role, action, entity, entity_id, detail)
  values (auth.uid(), 'admin', 'live.plan', 'live_schedule', v_id::text, jsonb_build_object('title', v_title, 'at', v_at));
  return jsonb_build_object('ok', true, 'id', v_id);
end $$;

create or replace function public.live_unplan(p_id uuid) returns jsonb
language plpgsql security definer set search_path to '' as $$
begin
  if not private.is_admin() then return jsonb_build_object('ok', false, 'reason', 'not_allowed'); end if;
  delete from public.live_schedule where id = p_id and live_id is null;
  return jsonb_build_object('ok', found);
end $$;

/* a planned class has started: link it, so it leaves "Coming up" */
create or replace function public.live_plan_started(p_plan uuid, p_live uuid) returns jsonb
language plpgsql security definer set search_path to '' as $$
begin
  if not private.is_admin() then return jsonb_build_object('ok', false, 'reason', 'not_allowed'); end if;
  update public.live_schedule set live_id = p_live where id = p_plan and live_id is null
     and exists (select 1 from public.live_classes where id = p_live);
  return jsonb_build_object('ok', found);
end $$;

/* what a parent sees for one linked child: live now, coming up, past. No video ids, no chat. */
create or replace function public.live_for_child(p_student uuid) returns jsonb
language plpgsql stable security definer set search_path to '' as $$
declare v_syl text; v_camp uuid;
begin
  if not private.can_see_student(p_student) then return jsonb_build_object('ok', false); end if;
  select s.syllabus, s.campus_id into v_syl, v_camp from public.students s where s.id = p_student;
  return jsonb_build_object('ok', true,
    'now', (select jsonb_build_object('title', l.title, 'started_at', l.started_at) from public.live_classes l
             where l.status = 'live' and (l.all_students or v_syl = any (l.syllabi) or v_camp = any (l.campus_ids))
             order by l.started_at desc limit 1),
    'next', coalesce((select jsonb_agg(x) from (select l.title, l.note, l.starts_at, l.minutes from public.live_schedule l
             where l.live_id is null and l.starts_at + make_interval(mins => l.minutes) > now()
               and (l.all_students or v_syl = any (l.syllabi) or v_camp = any (l.campus_ids))
             order by l.starts_at limit 20) x), '[]'),
    'past', coalesce((select jsonb_agg(x) from (select l.title, l.started_at, l.lecture_id is not null as saved from public.live_classes l
             where l.status = 'ended' and (l.all_students or v_syl = any (l.syllabi) or v_camp = any (l.campus_ids))
             order by l.started_at desc limit 12) x), '[]'));
end $$;

revoke execute on function public.live_plan(jsonb), public.live_unplan(uuid), public.live_plan_started(uuid, uuid), public.live_for_child(uuid) from public, anon;
grant execute on function public.live_plan(jsonb), public.live_unplan(uuid), public.live_plan_started(uuid, uuid), public.live_for_child(uuid) to authenticated, service_role;
revoke execute on function private.live_plan_can_see(uuid) from public, anon;
grant execute on function private.live_plan_can_see(uuid) to authenticated, service_role;
