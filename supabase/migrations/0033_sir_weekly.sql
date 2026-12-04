-- =====================================================================================
-- 0033 · Sir's weekly report: every Monday, last week's figures compared with the week before,
--        kept for the whole year so the year-end review can compare week by week.
--   * private.week_stats(monday): answers marked, average %, tests, active / new / quiet students,
--     attendance, AI cost, average by campus and by kind of task, the class's most common mistakes,
--     and the students who moved up or down the most.
--   * cron 'sir-weekly' Monday 9:05 am Karachi time saves last week (sir_weeks) and tells Sir.
--   * public.sir_weekly() gives the admin panel the saved weeks plus this week so far.
-- =====================================================================================
create table if not exists public.sir_weeks (week_start date primary key, data jsonb not null, created_at timestamptz not null default now());
alter table public.sir_weeks enable row level security;
create policy sw_read on public.sir_weeks for select to authenticated using (private.is_admin());
revoke insert, update, delete on public.sir_weeks from anon, authenticated;

create or replace function private.week_stats(p_start date) returns jsonb language plpgsql stable security definer set search_path to ''
as $$
declare
  t0 timestamptz := (p_start::timestamp at time zone 'Asia/Karachi');
  t1 timestamptz := ((p_start + 7)::timestamp at time zone 'Asia/Karachi');
  v jsonb;
begin
  with m as (
    select s.*, round(s.final_marks / nullif(coalesce(s.max_marks, s.ai_max), 0) * 100, 1) pct
    from public.submissions s
    where s.status in ('approved', 'returned') and not s.held and s.final_marks is not null
      and coalesce(s.reviewed_at, s.created_at) >= t0 and coalesce(s.reviewed_at, s.created_at) < t1),
  sent as (select * from public.submissions where created_at >= t0 and created_at < t1 and not by_sir),
  act as (select pr.id from public.profiles pr where pr.role = 'student' and pr.status = 'active'),
  att as (select status, count(*) n from public.attendance where class_date >= p_start and class_date < p_start + 7 group by status),
  mk as (
    select e ->> 'kind' kind, sum(least(60, greatest(0, (e ->> 'count')::int))) n, count(distinct m.student_id) students
    from m, jsonb_array_elements(case when jsonb_typeof(m.ai_feedback -> 'error_kinds') = 'array' then m.ai_feedback -> 'error_kinds' else '[]' end) e
    where (e ->> 'count') ~ '^\d+$' and e ->> 'kind' <> 'other' group by 1),
  a1 as (select * from private.student_avgs(t1)), a0 as (select * from private.student_avgs(t0)),
  mv as (select a1.student_id, round(a1.avg50 * 2, 1) now_, round(a0.avg50 * 2, 1) was, round((a1.avg50 - a0.avg50) * 2, 1) d
         from a1 join a0 using (student_id) where a1.avg50 <> a0.avg50)
  select jsonb_build_object(
    'from', p_start, 'to', p_start + 6,
    'answers', (select count(*) from m), 'practice', (select count(*) from m where mode = 'practice'), 'tests', (select count(*) from m where mode = 'test'),
    'avg', (select round(avg(pct), 1) from m), 'test_avg', (select round(avg(pct), 1) from m where mode = 'test'),
    'sent', (select count(*) from sent), 'by_sir', (select count(*) from public.submissions where by_sir and created_at >= t0 and created_at < t1),
    'students', (select count(*) from act), 'active', (select count(distinct student_id) from sent),
    'quiet', (select count(*) from act where not exists (select 1 from public.submissions s where s.student_id = act.id and s.created_at >= t1 - interval '14 days' and s.created_at < t1)),
    'new_students', (select count(*) from public.students st join act on act.id = st.id where st.joined_at >= p_start and st.joined_at < p_start + 7),
    'att_present', coalesce((select n from att where status = 'present'), 0), 'att_late', coalesce((select n from att where status = 'late'), 0),
    'att_absent', coalesce((select n from att where status = 'absent'), 0),
    'ai_rs', (select round(coalesce(sum(cost_rs), 0), 1) from public.ai_usage where at >= t0 and at < t1),
    'ai_checks', (select count(*) from public.ai_usage where at >= t0 and at < t1 and kind = 'check' and ok),
    'requests', (select count(*) from public.check_requests where created_at >= t0 and created_at < t1),
    'by_campus', coalesce((select jsonb_agg(jsonb_build_object('campus', coalesce(c.name, 'No campus'), 'n', x.n, 'avg', x.a) order by x.a desc nulls last)
      from (select campus_id, count(*) n, round(avg(pct)) a from m group by 1) x left join public.campuses c on c.id = x.campus_id), '[]'),
    'by_task', coalesce((select jsonb_agg(jsonb_build_object('g', g, 'n', n, 'avg', a) order by n desc) from (select private.task_group_of(task) g, count(*) n, round(avg(pct)) a from m group by 1) x where g <> 'other'), '[]'),
    'mistakes', coalesce((select jsonb_agg(jsonb_build_object('kind', kind, 'n', n, 'students', students) order by n desc) from (select * from mk order by n desc limit 6) z), '[]'),
    'up', coalesce((select jsonb_agg(jsonb_build_object('name', p.full_name, 'id', p.login_id, 'now', mv.now_, 'was', mv.was, 'd', mv.d) order by mv.d desc)
      from (select * from mv where d > 0 order by d desc limit 5) mv join public.profiles p on p.id = mv.student_id), '[]'),
    'down', coalesce((select jsonb_agg(jsonb_build_object('name', p.full_name, 'id', p.login_id, 'now', mv.now_, 'was', mv.was, 'd', mv.d) order by mv.d)
      from (select * from mv where d < 0 order by d limit 5) mv join public.profiles p on p.id = mv.student_id), '[]'))
  into v;
  return v;
end $$;

-- Monday of the week a day falls in (Karachi)
create or replace function private.monday_of(d date) returns date language sql immutable set search_path to ''
as $$ select d - ((extract(isodow from d)::int) - 1) $$;

create or replace function private.weekly_save(p_start date) returns jsonb language plpgsql security definer set search_path to ''
as $$
declare v jsonb := private.week_stats(p_start);
begin
  insert into public.sir_weeks (week_start, data) values (p_start, v) on conflict (week_start) do update set data = excluded.data, created_at = now();
  return v;
end $$;

create or replace function private.weekly_tick() returns void language plpgsql security definer set search_path to ''
as $$
declare w date := private.monday_of(private.today_pk()) - 7; v jsonb; p jsonb;
begin
  v := private.weekly_save(w);
  select data into p from public.sir_weeks where week_start = w - 7;
  perform public.notify_admins('report', 'Your weekly report is ready',
    to_char(w, 'DD Mon') || ' – ' || to_char(w + 6, 'DD Mon') || ': ' || (v ->> 'answers') || ' answers marked'
    || coalesce(', average ' || (v ->> 'avg') || '%', '')
    || coalesce(case when p ->> 'avg' is not null and v ->> 'avg' is not null then ' (' || case when (v ->> 'avg')::numeric >= (p ->> 'avg')::numeric then '+' else '' end
        || round((v ->> 'avg')::numeric - (p ->> 'avg')::numeric, 1) || ' pts)' end, '')
    || ', ' || (v ->> 'active') || ' of ' || (v ->> 'students') || ' students active.', '/#insights');
end $$;

create or replace function public.sir_weekly() returns jsonb language sql stable security definer set search_path to ''
as $$
  select case when not private.is_admin() then jsonb_build_object('ok', false) else jsonb_build_object('ok', true,
    'weeks', coalesce((select jsonb_agg(jsonb_build_object('week', week_start, 'data', data) order by week_start)
                       from (select * from public.sir_weeks order by week_start desc limit 53) w), '[]'),
    'now', private.week_stats(private.monday_of(private.today_pk()))) end
$$;
revoke execute on function public.sir_weekly() from public, anon;
grant execute on function public.sir_weekly() to authenticated;

select cron.schedule('sir-weekly', '5 4 * * 1', 'select private.weekly_tick()');   -- Monday 9:05 am Karachi time
-- the weeks since launch, so the charts start with history
select private.weekly_save(private.monday_of(private.today_pk()) - 7 * g) from generate_series(1, 8) g;
