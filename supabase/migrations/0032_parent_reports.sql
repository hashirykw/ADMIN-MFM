-- =====================================================================================
-- 0032 · progress reports for parents, in figures, every few weeks
--
--   * Default: every 4 weeks. The first one is 4 weeks after the student joined (before the second
--     renewal); Sir can switch reports off or set every 2, 3 or 4 weeks (settings report_on, report_weeks).
--   * Built once a day at 9 am Karachi time (cron 'parent-reports') for every active student who is
--     due; each report is saved (progress_reports) and every linked parent gets a notification.
--   * Everything in a report is a number from the database: answers marked, average %, the change
--     from the previous period, each test's mark, best mark, class position then and now, attendance,
--     checks used, average by kind of task, and the top 3 mistakes with how many times they happened.
-- =====================================================================================
insert into private.settings values ('report_on', 'on') on conflict (key) do nothing;
insert into private.settings values ('report_weeks', '4') on conflict (key) do nothing;

create table if not exists public.progress_reports (
  id bigint generated always as identity primary key,
  student_id uuid not null references public.students(id) on delete cascade,
  period_start date not null, period_end date not null,
  created_at timestamptz not null default now(),
  data jsonb not null,
  unique (student_id, period_end));
create index if not exists progress_reports_student on public.progress_reports (student_id, period_end desc);
alter table public.progress_reports enable row level security;
create policy pr_read on public.progress_reports for select to authenticated using (private.can_see_student(student_id));
revoke insert, update, delete on public.progress_reports from anon, authenticated;

create or replace function private.task_group_of(t text) returns text language sql immutable set search_path to ''
as $$ select case when t in ('narrative', 'descriptive', 'argumentative') then 'comp' when t in ('directed', 'esl', 'extended') then 'dir'
                  when t = 'summary' then 'sum' when t in ('short', 'effects') then 'read' else 'other' end $$;

create or replace function private.today_pk() returns date language sql stable set search_path to ''
as $$ select (now() at time zone 'Asia/Karachi')::date $$;

-- one report: every figure for one student between two dates (Karachi days, both included)
create or replace function private.report_build(p_student uuid, p_from date, p_to date) returns jsonb language plpgsql stable security definer set search_path to ''
as $$
declare
  t0 timestamptz := (p_from::timestamp at time zone 'Asia/Karachi');
  t1 timestamptz := ((p_to + 1)::timestamp at time zone 'Asia/Karachi');
  len interval := t1 - t0;
  v jsonb; v_me numeric; v_me0 numeric; v_pos int; v_pos0 int; v_n int;
begin
  select a.avg50 into v_me from private.student_avgs(t1) a where a.student_id = p_student;
  if v_me is not null then select 1 + count(*) into v_pos from private.student_avgs(t1) a where a.avg50 > v_me; end if;
  select a.avg50 into v_me0 from private.student_avgs(t0) a where a.student_id = p_student;
  if v_me0 is not null then select 1 + count(*) into v_pos0 from private.student_avgs(t0) a where a.avg50 > v_me0; end if;
  select count(*) into v_n from private.student_avgs(t1);
  with m as (   -- marked answers in this period and the one before
    select s.*, coalesce(s.reviewed_at, s.created_at) at_, round(s.final_marks / nullif(coalesce(s.max_marks, s.ai_max), 0) * 100, 1) pct
    from public.submissions s
    where s.student_id = p_student and s.status in ('approved', 'returned') and not s.held and s.final_marks is not null
      and coalesce(s.reviewed_at, s.created_at) >= t0 - len and coalesce(s.reviewed_at, s.created_at) < t1),
  cur as (select * from m where at_ >= t0), prev as (select * from m where at_ < t0),
  att as (select status, count(*) n from public.attendance where student_id = p_student and class_date between p_from and p_to group by status),
  mk as (
    select e ->> 'kind' kind, sum(least(60, greatest(0, (e ->> 'count')::int))) n, count(distinct c.id) answers
    from cur c, jsonb_array_elements(case when jsonb_typeof(c.ai_feedback -> 'error_kinds') = 'array' then c.ai_feedback -> 'error_kinds' else '[]' end) e
    where (e ->> 'count') ~ '^\d+$' and e ->> 'kind' <> 'other' group by 1)
  select jsonb_build_object(
    'from', p_from, 'to', p_to, 'weeks', round(extract(epoch from len) / 604800),
    'answers', (select count(*) from cur), 'practice', (select count(*) from cur where mode = 'practice'), 'tests_n', (select count(*) from cur where mode = 'test'),
    'avg', (select round(avg(pct), 1) from cur), 'prev_avg', (select round(avg(pct), 1) from prev), 'prev_answers', (select count(*) from prev),
    'best', (select max(pct) from cur),
    'tests', coalesce((select jsonb_agg(jsonb_build_object('paper', paper, 'at', at_, 'marks', final_marks, 'max', coalesce(max_marks, ai_max), 'pct', pct) order by at_) from cur where mode = 'test'), '[]'),
    'by_task', coalesce((select jsonb_agg(jsonb_build_object('g', g, 'n', n, 'avg', a) order by g) from (select private.task_group_of(task) g, count(*) n, round(avg(pct)) a from cur group by 1) x where g <> 'other'), '[]'),
    'position', v_pos, 'position_before', v_pos0, 'of', v_n,
    'att_present', coalesce((select n from att where status = 'present'), 0), 'att_late', coalesce((select n from att where status = 'late'), 0),
    'att_absent', coalesce((select n from att where status = 'absent'), 0),
    'checks_used', (select count(*) from public.submissions where student_id = p_student and ai_counted and created_at >= t0 and created_at < t1),
    'mistakes', coalesce((select jsonb_agg(jsonb_build_object('kind', kind, 'n', n, 'answers', answers) order by n desc) from (select * from mk order by n desc limit 3) z), '[]'),
    'comment', (select teacher_comment from cur where teacher_comment is not null and btrim(teacher_comment) <> '' order by at_ desc limit 1))
  into v;
  return v;
end $$;

-- every morning: build the reports that are due and tell the parents
create or replace function private.reports_tick() returns int language plpgsql security definer set search_path to ''
as $$
declare r record; w int := greatest(2, least(4, private.ai_setting('report_weeks', '4')::int)); today date := private.today_pk();
        v_from date; v_to date; v jsonb; n int := 0; p record; v_name text;
begin
  if private.ai_setting('report_on', 'on') <> 'on' then return 0; end if;
  for r in select st.id, st.joined_at, pr.full_name,
                  (select max(x.period_end) from public.progress_reports x where x.student_id = st.id) last_end
           from public.students st join public.profiles pr on pr.id = st.id
           where pr.status = 'active' and pr.role = 'student' and st.joined_at is not null loop
    v_to := coalesce(r.last_end, r.joined_at) + w * 7;
    continue when v_to > today;
    -- a long gap (a new setting, or reports were off): report on the latest period instead of an old one
    if v_to + w * 7 <= today then v_to := today; end if;
    v_from := greatest(coalesce(r.last_end + 1, r.joined_at), v_to - w * 7 + 1);
    v := private.report_build(r.id, v_from, v_to);
    insert into public.progress_reports (student_id, period_start, period_end, data) values (r.id, v_from, v_to, v) on conflict do nothing;
    v_name := split_part(r.full_name, ' ', 1);
    for p in select l.parent_id from public.parent_links l join public.profiles pp on pp.id = l.parent_id and pp.status = 'active' where l.student_id = r.id loop
      perform public.notify(p.parent_id, 'report', v_name || '''s progress report is ready',
        to_char(v_from, 'DD Mon') || ' – ' || to_char(v_to, 'DD Mon') || ': ' || coalesce((v ->> 'answers'), '0') || ' answers marked'
        || coalesce(', average ' || (v ->> 'avg') || '%', '') || '.', '/parent#report');
    end loop;
    n := n + 1;
  end loop;
  return n;
end $$;

create or replace function public.student_reports(p_student uuid) returns jsonb language sql stable security definer set search_path to ''
as $$
  select case when not private.can_see_student(p_student) then '[]'::jsonb else coalesce((
    select jsonb_agg(jsonb_build_object('id', id, 'from', period_start, 'to', period_end, 'at', created_at, 'data', data) order by period_end desc)
    from (select * from public.progress_reports where student_id = p_student order by period_end desc limit 13) r), '[]') end
$$;

create or replace function public.reports_admin() returns jsonb language sql stable security definer set search_path to ''
as $$
  select case when not private.is_admin() then jsonb_build_object('ok', false) else jsonb_build_object('ok', true,
    'on', private.ai_setting('report_on', 'on') = 'on', 'weeks', private.ai_setting('report_weeks', '4')::int,
    'sent_30', (select count(*) from public.progress_reports where created_at > now() - interval '30 days'),
    'parents_30', (select count(distinct l.parent_id) from public.progress_reports r join public.parent_links l on l.student_id = r.student_id where r.created_at > now() - interval '30 days'),
    'last', (select max(created_at) from public.progress_reports)) end
$$;

create or replace function public.reports_set(p_on boolean default null, p_weeks int default null) returns jsonb language plpgsql security definer set search_path to ''
as $$
begin
  if not private.is_admin() then return jsonb_build_object('ok', false, 'reason', 'not_allowed'); end if;
  if p_weeks is not null and p_weeks not between 2 and 4 then return jsonb_build_object('ok', false, 'reason', 'weeks'); end if;
  if p_on is not null then insert into private.settings values ('report_on', case when p_on then 'on' else 'off' end) on conflict (key) do update set value = excluded.value; end if;
  if p_weeks is not null then insert into private.settings values ('report_weeks', p_weeks::text) on conflict (key) do update set value = excluded.value; end if;
  insert into public.activity_log (actor_id, actor_role, action, entity, detail)
  values (auth.uid(), 'admin', 'reports.settings', 'settings', jsonb_strip_nulls(jsonb_build_object('on', p_on, 'weeks', p_weeks)));
  return public.reports_admin();
end $$;

-- Sir can see what a report would say for any student right now (nothing is saved or sent)
create or replace function public.report_preview(p_student uuid) returns jsonb language plpgsql stable security definer set search_path to ''
as $$
declare w int := greatest(2, least(4, private.ai_setting('report_weeks', '4')::int));
begin
  if not private.is_admin() then return jsonb_build_object('ok', false); end if;
  return private.report_build(p_student, private.today_pk() - w * 7 + 1, private.today_pk());
end $$;

revoke execute on function public.student_reports(uuid), public.reports_admin(), public.reports_set(boolean, int), public.report_preview(uuid) from public, anon;
grant execute on function public.student_reports(uuid), public.reports_admin(), public.reports_set(boolean, int), public.report_preview(uuid) to authenticated;

select cron.schedule('parent-reports', '0 4 * * *', 'select private.reports_tick()');   -- 9 am Karachi time
