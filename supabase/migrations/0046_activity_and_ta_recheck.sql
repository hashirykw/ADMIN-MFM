-- =====================================================================================
-- 0046 · Student activity, and TAs' hourly rechecks
--
-- ACTIVITY
--   * public.student_activity: seconds a signed-in student is active on the site, per hour and area
--     (lectures, books, papers, practice, ai_checker, portal, website). Written only by track_time(),
--     which the site calls about once a minute while the student is really using the page.
--   * Parents see it in every progress report ('activity' in report_build) and live (student_activity_summary).
--   * Sir sees everyone, and each TA sees the students of their own campuses (activity_dashboard):
--     active in the last 24 hours, checks used, top 10 by time, by checks and by marks, every student's time.
--
-- TA RECHECKS
--   * A TA (or Sir) can send an AI-checked paper back for a recheck in the next TA batch, which runs every
--     hour at :35. It's checked like Sir's own checks (paid from Sir's total, never the student's), then
--     comes back to the TA with a notification. While waiting: batch_state 'ta'.
-- =====================================================================================

-- ---------------------------------------------------------------- activity
create table if not exists public.student_activity (
  student_id uuid not null references public.students(id) on delete cascade,
  hr timestamptz not null,
  area text not null,
  seconds int not null default 0 check (seconds between 0 and 3600),
  primary key (student_id, hr, area)
);
create index if not exists student_activity_hr on public.student_activity (hr);
alter table public.student_activity enable row level security;   -- no policies: read and written only through the functions below

create or replace function public.track_time(p_area text, p_seconds int) returns jsonb
language plpgsql security definer set search_path to ''
as $$
declare v_area text := case when p_area in ('lectures', 'books', 'papers', 'practice', 'ai_checker', 'portal', 'website') then p_area else 'website' end;
        v_s int := least(greatest(coalesce(p_seconds, 0), 0), 300);
begin
  if private.my_role() is distinct from 'student' then return jsonb_build_object('ok', true, 'skip', true); end if;
  if v_s = 0 then return jsonb_build_object('ok', true); end if;
  insert into public.student_activity (student_id, hr, area, seconds) values (auth.uid(), date_trunc('hour', now()), v_area, v_s)
  on conflict (student_id, hr, area) do update set seconds = least(3600, public.student_activity.seconds + excluded.seconds);
  return jsonb_build_object('ok', true);
end $$;
revoke execute on function public.track_time(text, int) from public, anon;
grant execute on function public.track_time(text, int) to authenticated;

-- one student's time between two moments
create or replace function private.activity_json(p_student uuid, t0 timestamptz, t1 timestamptz) returns jsonb
language sql stable security definer set search_path to ''
as $$
  select jsonb_build_object(
    'minutes', coalesce(round(sum(a.seconds) / 60.0), 0),
    'days', count(distinct (a.hr at time zone 'Asia/Karachi')::date),
    'last_at', max(a.hr),
    'areas', coalesce((select jsonb_agg(jsonb_build_object('area', x.area, 'minutes', x.m) order by x.m desc)
       from (select b.area, round(sum(b.seconds) / 60.0) m from public.student_activity b
             where b.student_id = p_student and b.hr >= t0 and b.hr < t1 group by b.area having sum(b.seconds) >= 30) x), '[]'))
  from public.student_activity a where a.student_id = p_student and a.hr >= t0 and a.hr < t1
$$;
revoke execute on function private.activity_json(uuid, timestamptz, timestamptz) from public, anon, authenticated;

-- every progress report now carries the period's activity, and the period before for comparison
select private.patch_fn('private.report_build(uuid,date,date)'::regprocedure,
  $f$'comment', (select teacher_comment$f$,
  $f$'activity', private.activity_json(p_student, t0, t1),
    'activity_prev_min', (select coalesce(round(sum(seconds) / 60.0), 0) from public.student_activity where student_id = p_student and hr >= t0 - len and hr < t0),
    'comment', (select teacher_comment$f$);

-- live: the last 7 days, for the parent (and the student, Sir, the student's TA)
create or replace function public.student_activity_summary(p_student uuid) returns jsonb
language plpgsql stable security definer set search_path to ''
as $$
declare v_ok boolean;
begin
  v_ok := auth.uid() = p_student or private.is_admin()
       or (private.is_assistant() and exists (select 1 from public.students s where s.id = p_student and s.campus_id in (select private.my_campus_ids())))
       or exists (select 1 from public.parent_links l where l.parent_id = auth.uid() and l.student_id = p_student);
  if not v_ok then return jsonb_build_object('ok', false); end if;
  return jsonb_build_object('ok', true,
    'week', private.activity_json(p_student, now() - interval '7 days', now()),
    'prev_week_min', (select coalesce(round(sum(seconds) / 60.0), 0) from public.student_activity where student_id = p_student and hr >= now() - interval '14 days' and hr < now() - interval '7 days'),
    'today_min', (select coalesce(round(sum(seconds) / 60.0), 0) from public.student_activity where student_id = p_student and hr >= (date_trunc('day', now() at time zone 'Asia/Karachi') at time zone 'Asia/Karachi')),
    'by_day', coalesce((select jsonb_agg(jsonb_build_object('day', d, 'minutes', m) order by d) from (
        select (hr at time zone 'Asia/Karachi')::date d, round(sum(seconds) / 60.0) m from public.student_activity
        where student_id = p_student and hr >= now() - interval '7 days' group by 1) x), '[]'));
end $$;
revoke execute on function public.student_activity_summary(uuid) from public, anon;
grant execute on function public.student_activity_summary(uuid) to authenticated;

-- Sir: everyone. A TA: the students of their own campuses.
create or replace function public.activity_dashboard(p_days int default 7) returns jsonb
language plpgsql stable security definer set search_path to ''
as $$
declare v_admin boolean := private.is_admin(); v_days int := least(greatest(coalesce(p_days, 7), 1), 90);
        t0 timestamptz := now() - make_interval(days => least(greatest(coalesce(p_days, 7), 1), 90)); v jsonb;
begin
  if not (v_admin or private.is_assistant()) then return jsonb_build_object('ok', false); end if;
  with st as (
    select s.id, p.full_name, p.login_id, s.campus_id, c.name campus
    from public.students s join public.profiles p on p.id = s.id and p.status = 'active' left join public.campuses c on c.id = s.campus_id
    where v_admin or s.campus_id in (select private.my_campus_ids())),
  act as (select a.* from public.student_activity a join st on st.id = a.student_id where a.hr >= least(t0, now() - interval '24 hours')),
  sub as (select x.* from public.submissions x join st on st.id = x.student_id where x.created_at >= least(t0, private.ai_month_start(), now() - interval '30 days')),
  per as (
    select st.id, st.full_name, st.login_id, st.campus,
      coalesce((select round(sum(a.seconds) / 60.0) from act a where a.student_id = st.id and a.hr >= t0), 0) m_period,
      coalesce((select round(sum(a.seconds) / 60.0) from act a where a.student_id = st.id and a.hr >= now() - interval '24 hours'), 0) m_24,
      (select max(a.hr) from public.student_activity a where a.student_id = st.id) last_at,
      (select count(*) from sub where sub.student_id = st.id and sub.ai_counted and sub.created_at >= private.ai_month_start()) checks_month,
      (select count(*) from sub where sub.student_id = st.id and sub.ai_counted and sub.created_at >= now() - interval '24 hours') checks_24,
      (select round(avg(sub.final_marks / nullif(coalesce(sub.max_marks, sub.ai_max), 0) * 100)) from sub
        where sub.student_id = st.id and sub.status in ('approved', 'returned') and not sub.held and sub.final_marks is not null and sub.created_at >= now() - interval '30 days') avg30,
      (select count(*) from sub where sub.student_id = st.id and sub.status in ('approved', 'returned') and not sub.held and sub.final_marks is not null and sub.created_at >= now() - interval '30 days') marked30
    from st)
  select jsonb_build_object('ok', true, 'days', v_days, 'scope', case when v_admin then 'all' else 'mine' end,
    'students', (select count(*) from st),
    'active_24', (select count(*) from per where m_24 > 0),
    'minutes_24', (select coalesce(sum(m_24), 0) from per),
    'active_period', (select count(*) from per where m_period > 0),
    'minutes_period', (select coalesce(sum(m_period), 0) from per),
    'checks_24', (select coalesce(sum(checks_24), 0) from per),
    'checkers_24', (select count(*) from per where checks_24 > 0),
    'tests_24', (select count(*) from sub where sub.mode = 'test' and sub.created_at >= now() - interval '24 hours'),
    'checks_month', (select coalesce(sum(checks_month), 0) from per),
    'areas', coalesce((select jsonb_agg(jsonb_build_object('area', area, 'minutes', m) order by m desc) from (
       select area, round(sum(seconds) / 60.0) m from act where hr >= t0 group by area) x), '[]'),
    'by_day', coalesce((select jsonb_agg(jsonb_build_object('day', d, 'minutes', m, 'active', n) order by d) from (
       select (hr at time zone 'Asia/Karachi')::date d, round(sum(seconds) / 60.0) m, count(distinct student_id) n from act where hr >= t0 group by 1) x), '[]'),
    'top_time', coalesce((select jsonb_agg(to_jsonb(x) order by x.m_period desc) from (select id, full_name, login_id, campus, m_period, last_at from per where m_period > 0 order by m_period desc limit 10) x), '[]'),
    'top_checks', coalesce((select jsonb_agg(to_jsonb(x) order by x.checks_month desc) from (select id, full_name, login_id, campus, checks_month from per where checks_month > 0 order by checks_month desc limit 10) x), '[]'),
    'top_marks', coalesce((select jsonb_agg(to_jsonb(x) order by x.avg30 desc) from (select id, full_name, login_id, campus, avg30, marked30 from per where marked30 >= 2 order by avg30 desc, marked30 desc limit 10) x), '[]'),
    'list', coalesce((select jsonb_agg(to_jsonb(x) order by x.m_period desc, x.full_name) from (select * from per order by m_period desc, full_name limit 600) x), '[]'))
  into v;
  return v;
end $$;
revoke execute on function public.activity_dashboard(int) from public, anon;
grant execute on function public.activity_dashboard(int) to authenticated;

-- ---------------------------------------------------------------- TA rechecks, every hour
alter table public.submissions add column if not exists recheck_by uuid references public.profiles(id) on delete set null;
alter table public.submissions add column if not exists recheck_req_at timestamptz;
alter table public.submissions add column if not exists recheck_was_sir boolean;
alter table public.submissions add column if not exists recheck_done_at timestamptz;

alter table public.submissions drop constraint if exists submissions_batch_state_check;
alter table public.submissions add constraint submissions_batch_state_check
  check (batch_state is null or batch_state in ('queued', 'later', 'ta', 'sent'));

-- nobody but the system changes who asked for a recheck
select private.patch_fn('public.submission_guard()'::regprocedure,
  'new.ai_direct := old.ai_direct; new.by_sir := old.by_sir; new.sir_want := old.sir_want;',
  'new.ai_direct := old.ai_direct; new.by_sir := old.by_sir; new.sir_want := old.sir_want; new.recheck_by := old.recheck_by; new.recheck_req_at := old.recheck_req_at; new.recheck_was_sir := old.recheck_was_sir; new.recheck_done_at := old.recheck_done_at;');

-- the next TA batch: every hour at :35
create or replace function private.ta_batch_next() returns timestamptz language sql stable set search_path to ''
as $$ select date_trunc('hour', now()) + interval '35 minutes' + case when now() >= date_trunc('hour', now()) + interval '35 minutes' then interval '1 hour' else interval '0' end $$;

create or replace function public.paper_recheck_batch(p_sub uuid) returns jsonb
language plpgsql security definer set search_path to ''
as $$
declare s public.submissions; v_cap numeric := private.ai_setting('ai_budget_rs', '0')::numeric; v_next timestamptz := private.ta_batch_next();
begin
  if not (private.is_admin() or private.is_assistant()) then return jsonb_build_object('ok', false, 'reason', 'not_allowed'); end if;
  select * into s from public.submissions where id = p_sub;
  if s.id is null then return jsonb_build_object('ok', false, 'reason', 'gone'); end if;
  if not (private.is_admin() or private.can_review_campus(s.campus_id) or s.assigned_to = auth.uid()) then return jsonb_build_object('ok', false, 'reason', 'not_allowed'); end if;
  if s.status not in ('ai_done', 'pending_review') then return jsonb_build_object('ok', false, 'reason', 'not_open'); end if;
  if s.recheck_state = 'running' or s.batch_state is not null then return jsonb_build_object('ok', false, 'reason', 'running'); end if;
  if v_cap > 0 and private.ai_month_cost() + 10 > v_cap then return jsonb_build_object('ok', false, 'reason', 'budget'); end if;
  perform set_config('xa.system', '1', true);
  update public.submissions set
    ai_first = coalesce(ai_first, jsonb_build_object('marks', ai_marks, 'max', ai_max, 'feedback', ai_feedback, 'model_answer', ai_model_answer, 'model', ai_model, 'cost_rs', ai_cost_rs)),
    recheck_was_sir = by_sir, by_sir = true, sir_want = coalesce(sir_want, 'careful'),
    status = 'marking', batch_state = 'ta', batch_tries = 0,
    recheck_by = auth.uid(), recheck_req_at = now(), recheck_done_at = null
  where id = p_sub;
  perform set_config('xa.system', '', true);
  insert into public.activity_log (actor_id, actor_role, action, entity, entity_id, detail)
  values (auth.uid(), case when private.is_admin() then 'admin' else 'assistant' end, 'paper.recheck_batch', 'submission', p_sub::text, jsonb_build_object('next', v_next));
  return jsonb_build_object('ok', true, 'next', v_next, 'ready_by', v_next + interval '1 hour');
end $$;
revoke execute on function public.paper_recheck_batch(uuid) from public, anon;
grant execute on function public.paper_recheck_batch(uuid) to authenticated;

-- every hour at :35: the TA rechecks go into the queue and are sent at half price
create or replace function private.ai_batch_ta() returns void language plpgsql security definer set search_path to ''
as $$
begin
  if not exists (select 1 from public.submissions where batch_state = 'ta' and status = 'marking') then return; end if;
  perform set_config('xa.system', '1', true);
  update public.submissions set batch_state = 'queued' where batch_state = 'ta' and status = 'marking';
  perform set_config('xa.system', '', true);
  perform private.ai_batch_kick('send');
end $$;
revoke execute on function private.ai_batch_ta() from public, anon, authenticated;

do $$ begin
  if exists (select 1 from cron.job where jobname = 'ai-batch-ta') then perform cron.unschedule('ai-batch-ta'); end if;
  perform cron.schedule('ai-batch-ta', '35 * * * *', 'select private.ai_batch_ta()');
end $$;

-- the recheck is back: put the paper back as it was, and tell whoever asked
create or replace function public.submission_recheck_back() returns trigger language plpgsql security definer set search_path to ''
as $$
declare v_name text;
begin
  if new.recheck_req_at is null then return null; end if;
  perform set_config('xa.system', '1', true);
  update public.submissions set by_sir = coalesce(new.recheck_was_sir, false), recheck_req_at = null, recheck_done_at = now() where id = new.id;
  perform set_config('xa.system', '', true);
  if new.recheck_by is not null then
    select full_name into v_name from public.profiles where id = new.student_id;
    insert into public.notifications (recipient_id, kind, title, body, link, ref)
    values (new.recheck_by, 'paper', 'Recheck ready: ' || coalesce(v_name, 'a student'), new.paper, '/#papers', new.id);
  end if;
  if new.mode = 'test' then perform private.test_alert_refresh(); end if;
  return null;
end $$;
revoke execute on function public.submission_recheck_back() from public, anon, authenticated;
drop trigger if exists submissions_recheck_back on public.submissions;
create trigger submissions_recheck_back after update of status on public.submissions
  for each row when (old.status = 'marking' and new.status <> 'marking') execute function public.submission_recheck_back();

-- Sir's batch bar counts TA rechecks too
create or replace function public.ai_batch_status() returns jsonb language sql stable security definer set search_path to ''
as $$
  select case when not private.is_admin() then jsonb_build_object('ok', false) else jsonb_build_object('ok', true,
    'batch', private.ai_setting('ai_test_batch', 'on') = 'on',
    'hold', private.ai_setting('ai_hold', 'off') = 'on',
    'practice', private.ai_setting('ai_practice_batch', 'half'),
    'practice_now', private.practice_batch_now(),
    'queued', (select count(*) from public.submissions where batch_state in ('queued', 'later', 'ta') and status = 'marking'),
    'queued_practice', (select count(*) from public.submissions where batch_state = 'queued' and status = 'marking'),
    'queued_tests', (select count(*) from public.submissions where batch_state = 'later' and status = 'marking'),
    'queued_ta', (select count(*) from public.submissions where batch_state = 'ta' and status = 'marking'),
    'next', public.ai_batch_times() || jsonb_build_object('ta', private.ta_batch_next()),
    'sent', (select count(*) from public.submissions where batch_state = 'sent'),
    'held', (select count(*) from public.submissions where held),
    'unchecked_month', (select count(*) from public.submissions where unchecked_why is not null and created_at >= private.ai_month_start()),
    'unchecked_per', private.ai_setting('ai_unchecked_tests', '1')::int,
    'test_alert_at', private.ai_setting('test_alert_at', '100')::int,
    'last', (select jsonb_build_object('at', created_at, 'n', n, 'state', state, 'ended', ended_at) from public.ai_batches order by created_at desc limit 1)) end
$$;

-- "Check waiting answers now" (and the 12 o'clock batch) send waiting TA rechecks too
select private.patch_fn('private.ai_batch_release_later()'::regprocedure,
  $f$where batch_state = 'later' and status = 'marking';$f$,
  $f$where batch_state in ('later', 'ta') and status = 'marking';$f$);
