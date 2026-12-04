-- =====================================================================================
-- 0037 · Sir sends AI-checked papers to a TA to recheck
--   * papers_assign: Sir picks a TA and which papers (a mock, a campus, tests only or all), and how many:
--     all of them or a random number. They must already be checked by the AI and waiting for approval.
--   * The TA sees them under Papers ("Sent to me", from any campus), changes what's needed and approves.
--     A paper a TA approves is held: the TA sends their rechecked papers to students together
--     (ta_release), not one by one. Sir can release them too.
--   * Only Sir's own corrections teach the checker (setting ai_learn_from), never a TA's.
-- =====================================================================================
alter table public.submissions add column if not exists assigned_to uuid references public.profiles(id) on delete set null;
alter table public.submissions add column if not exists assigned_at timestamptz;
create index if not exists submissions_assigned on public.submissions (assigned_to) where assigned_to is not null;

alter policy sub_review on public.submissions
  using (private.can_review_campus(campus_id) or assigned_to = (select auth.uid()))
  with check (private.can_review_campus(campus_id) or assigned_to = (select auth.uid()));
alter policy sub_student_read on public.submissions using (
  ((student_id = (select auth.uid())) and (((mode = 'practice') and not held) or ((status in ('approved', 'returned')) and not held)))
  or private.can_review_campus(campus_id) or assigned_to = (select auth.uid())
  or ((private.my_role() = 'parent') and status = 'approved' and mode = 'test' and not held
      and exists (select 1 from public.parent_links l where l.parent_id = (select auth.uid()) and l.student_id = submissions.student_id)));

-- guard: new answers start unassigned; only Sir can change who has a paper; a TA's approval is held
select private.patch_fn('public.submission_guard()'::regprocedure, 'new.mock_wait := false; new.unchecked_why := null;',
  'new.mock_wait := false; new.unchecked_why := null; new.assigned_to := null; new.assigned_at := null;');
select private.patch_fn('public.submission_guard()'::regprocedure, 'new.to_sir := old.to_sir;',
  'new.to_sir := old.to_sir; if not private.is_admin() then new.assigned_to := old.assigned_to; new.assigned_at := old.assigned_at; end if;');
select private.patch_fn('public.submission_guard()'::regprocedure,
  'or exists (select 1 from public.mocks mk where mk.id = new.mock_id and mk.hold)) then',
  'or exists (select 1 from public.mocks mk where mk.id = new.mock_id and mk.hold) or (new.assigned_to is not null and new.assigned_to = auth.uid())) then');

create or replace function public.papers_assign(p jsonb) returns jsonb language plpgsql security definer set search_path to ''
as $$
declare v_ta uuid := nullif(p ->> 'ta', '')::uuid; v_n int := nullif(p ->> 'count', '')::int; n int; v_name text;
begin
  if not private.is_admin() then return jsonb_build_object('ok', false, 'reason', 'not_allowed'); end if;
  if not exists (select 1 from public.profiles where id = v_ta and role = 'assistant' and status = 'active') then return jsonb_build_object('ok', false, 'reason', 'ta'); end if;
  perform set_config('xa.system', '1', true);
  with pick as (
    select s.id from public.submissions s
    where s.status in ('ai_done', 'pending_review') and s.ai_marks is not null and s.assigned_to is null and s.recheck_state is distinct from 'running'
      and (nullif(p ->> 'mock', '') is null or s.mock_id = (p ->> 'mock')::uuid)
      and (nullif(p ->> 'campus', '') is null or s.campus_id = (p ->> 'campus')::uuid)
      and (coalesce(p ->> 'mode', 'any') = 'any' or s.mode = p ->> 'mode')
    order by random() limit coalesce(v_n, 100000))
  update public.submissions s set assigned_to = v_ta, assigned_at = now() from pick where s.id = pick.id;
  get diagnostics n = row_count;
  perform set_config('xa.system', '', true);
  if n > 0 then
    perform public.notify(v_ta, 'paper', 'Sir Fazil sent you ' || n || ' ' || case when n = 1 then 'paper' else 'papers' end || ' to recheck',
      'They are already checked by the AI. Recheck them under Papers, Sent to me, then send them to the students together.', '/#papers');
  end if;
  select full_name into v_name from public.profiles where id = v_ta;
  insert into public.activity_log (actor_id, actor_role, action, entity, detail) values (auth.uid(), 'admin', 'paper.assign', 'submission', jsonb_build_object('ta', v_name, 'n', n));
  return jsonb_build_object('ok', true, 'n', n);
end $$;

-- how many papers fit a choice, before Sir sends them
create or replace function public.papers_assignable(p jsonb) returns int language sql stable security definer set search_path to ''
as $$
  select case when not private.is_admin() then 0 else (select count(*)::int from public.submissions s
    where s.status in ('ai_done', 'pending_review') and s.ai_marks is not null and s.assigned_to is null and s.recheck_state is distinct from 'running'
      and (nullif(p ->> 'mock', '') is null or s.mock_id = (p ->> 'mock')::uuid)
      and (nullif(p ->> 'campus', '') is null or s.campus_id = (p ->> 'campus')::uuid)
      and (coalesce(p ->> 'mode', 'any') = 'any' or s.mode = p ->> 'mode')) end
$$;

-- each TA: papers to recheck, rechecked and waiting to go out, sent this month
create or replace function public.ta_overview() returns jsonb language sql stable security definer set search_path to ''
as $$
  select case when not (private.is_admin() or private.is_assistant()) then '[]'::jsonb else coalesce((
    select jsonb_agg(jsonb_build_object('id', p.id, 'name', p.full_name, 'login_id', p.login_id,
      'todo', (select count(*) from public.submissions s where s.assigned_to = p.id and s.status in ('ai_done', 'pending_review')),
      'ready', (select count(*) from public.submissions s where s.assigned_to = p.id and s.held),
      'sent', (select count(*) from public.submissions s where s.assigned_to = p.id and s.status in ('approved', 'returned') and not s.held and s.reviewed_at > now() - interval '30 days'),
      'changed', (select count(*) from public.submissions s where s.assigned_to = p.id and s.status in ('approved', 'returned') and s.final_marks is distinct from s.ai_marks and s.reviewed_at > now() - interval '30 days'))
      order by p.full_name)
    from public.profiles p where p.role = 'assistant' and p.status = 'active' and (private.is_admin() or p.id = auth.uid())), '[]') end
$$;

-- a TA sends the papers they've rechecked to the students, all together
create or replace function public.ta_release(p_ta uuid default null) returns jsonb language plpgsql security definer set search_path to ''
as $$
declare v_ta uuid := case when private.is_admin() then coalesce(p_ta, auth.uid()) else auth.uid() end; n int;
begin
  if not (private.is_admin() or private.is_assistant()) then return jsonb_build_object('ok', false, 'reason', 'not_allowed'); end if;
  perform set_config('xa.system', '1', true);
  update public.submissions set held = false where assigned_to = v_ta and held and status in ('approved', 'returned');
  get diagnostics n = row_count;
  perform set_config('xa.system', '', true);
  insert into public.activity_log (actor_id, actor_role, action, entity, detail) values (auth.uid(), case when private.is_admin() then 'admin' else 'assistant' end, 'paper.ta_release', 'submission', jsonb_build_object('n', n));
  return jsonb_build_object('ok', true, 'n', n);
end $$;

-- Sir takes papers back from a TA (only the ones not yet rechecked)
create or replace function public.papers_unassign(p_ta uuid) returns jsonb language plpgsql security definer set search_path to ''
as $$
declare n int;
begin
  if not private.is_admin() then return jsonb_build_object('ok', false, 'reason', 'not_allowed'); end if;
  perform set_config('xa.system', '1', true);
  update public.submissions set assigned_to = null, assigned_at = null where assigned_to = p_ta and status in ('ai_done', 'pending_review');
  get diagnostics n = row_count;
  perform set_config('xa.system', '', true);
  return jsonb_build_object('ok', true, 'n', n);
end $$;

revoke execute on function public.papers_assign(jsonb), public.papers_assignable(jsonb), public.ta_overview(), public.ta_release(uuid), public.papers_unassign(uuid) from public, anon;
grant execute on function public.papers_assign(jsonb), public.papers_assignable(jsonb), public.ta_overview(), public.ta_release(uuid), public.papers_unassign(uuid) to authenticated;
