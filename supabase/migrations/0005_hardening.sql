-- Hardening after the Supabase security advisor:
--  1. The access helpers move to a `private` schema the API never exposes, so nobody can
--     call them as /rest/v1/rpc/... endpoints. Row-level policies still use them (policies
--     point at the function itself, not its name).
--  2. Trigger functions and internal writers can't be called by anyone from outside.

create schema if not exists private;
revoke all on schema private from public;
grant usage on schema private to anon, authenticated, service_role;

alter function public.my_role()               set schema private;
alter function public.is_admin()              set schema private;
alter function public.is_assistant()          set schema private;
alter function public.my_campus_ids()         set schema private;
alter function public.can_see_student(uuid)   set schema private;
alter function public.can_review_campus(uuid) set schema private;

-- the two helpers that call other helpers by name
create or replace function private.can_see_student(sid uuid) returns boolean
language sql stable security definer set search_path = '' as $$
  select private.is_admin()
      or (sid = auth.uid() and private.my_role() = 'student')
      or (private.is_assistant() and exists (select 1 from public.students s where s.id = sid and s.campus_id in (select private.my_campus_ids())))
      or (private.my_role() = 'parent' and exists (select 1 from public.parent_links l where l.parent_id = auth.uid() and l.student_id = sid))
$$;

create or replace function private.can_review_campus(cid uuid) returns boolean
language sql stable security definer set search_path = '' as $$
  select private.is_admin()
      or (private.is_assistant()
          and cid in (select private.my_campus_ids())
          and exists (select 1 from public.campuses c where c.id = cid and c.papers_to_assistants)
          and exists (select 1 from public.profiles p where p.id = auth.uid() and p.can_review_papers))
$$;

-- policies run as the caller, so the caller must be able to execute the helpers
revoke all on all functions in schema private from public;
grant execute on all functions in schema private to anon, authenticated, service_role;

-- public RPCs that called the helpers by name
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
  where p.role = 'assistant' and private.is_admin()
  order by p.full_name
$$;

create or replace function public.dashboard_stats() returns jsonb
language sql stable security definer set search_path = '' as $$
  select case when private.is_admin() then jsonb_build_object(
      'students', (select count(*) from public.students),
      'open_queries', (select count(*) from public.queries where status in ('new','contacted')),
      'papers_waiting', (select count(*) from public.submissions where status = 'pending_review'),
      'assistants', (select count(*) from public.profiles where role = 'assistant' and status = 'active'),
      'signed_in_7d', (select count(*) from public.profiles where role = 'student' and last_seen_at > now() - interval '7 days'),
      'absent_today', (select count(*) from public.attendance where class_date = current_date and status = 'absent'))
  when private.is_assistant() then jsonb_build_object(
      'students', (select count(*) from public.students where campus_id in (select private.my_campus_ids())),
      'open_queries', (select count(*) from public.queries where status in ('new','contacted') and (assigned_to = auth.uid() or campus_id in (select private.my_campus_ids()))),
      'papers_waiting', (select count(*) from public.submissions s where s.status = 'pending_review' and private.can_review_campus(s.campus_id)),
      'absent_today', (select count(*) from public.attendance a where a.class_date = current_date and a.status = 'absent' and a.campus_id in (select private.my_campus_ids())))
  else '{}'::jsonb end
$$;

create or replace function public.reassign_query(p_id bigint, p_to uuid) returns void
language plpgsql security definer set search_path = '' as $$
declare v_name text;
begin
  if not private.is_admin() then raise exception 'not allowed'; end if;
  if not exists (select 1 from public.profiles where id = p_to and role = 'assistant' and status = 'active') then raise exception 'not an active assistant'; end if;
  update public.queries set assigned_to = p_to, assigned_at = now() where id = p_id returning name into v_name;
  perform public.notify(p_to, 'query', 'Query passed to you: ' || coalesce(v_name, ''), 'From Sir Fazil', '/#queries');
  insert into public.activity_log (actor_id, actor_role, action, entity, entity_id, detail)
  values (auth.uid(), 'admin', 'query.reassigned', 'queries', p_id::text, jsonb_build_object('to', p_to, 'name', v_name));
end $$;

-- trigger functions fire on their own; nobody needs to call them
revoke execute on function public.touch_updated_at()   from public, anon, authenticated;
revoke execute on function public.route_query()        from public, anon, authenticated;
revoke execute on function public.announce_query()     from public, anon, authenticated;
revoke execute on function public.attendance_defaults() from public, anon, authenticated;
revoke execute on function public.check_absences()     from public, anon, authenticated;
revoke execute on function public.submission_guard()   from public, anon, authenticated;
revoke execute on function public.submission_route()   from public, anon, authenticated;
revoke execute on function public.audit()              from public, anon, authenticated;
-- the activity log is written only by the database itself
revoke execute on function public.log_activity(text,text,text,jsonb) from public, anon, authenticated;

-- the only public entry points: the website form (anyone) and the panel's own calls (signed in)
revoke execute on function public.dashboard_stats()            from public, anon;
revoke execute on function public.assistant_overview()         from public, anon;
revoke execute on function public.reassign_query(bigint, uuid) from public, anon;
grant  execute on function public.dashboard_stats()            to authenticated;
grant  execute on function public.assistant_overview()         to authenticated;
grant  execute on function public.reassign_query(bigint, uuid) to authenticated;

-- new functions in public stop being callable by default
alter default privileges in schema public revoke execute on functions from public, anon, authenticated;
