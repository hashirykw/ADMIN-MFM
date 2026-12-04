-- what assignment checking costs: this month and all time, per assignment and per campus, for the Costs tab
alter table public.ai_usage add column if not exists over_budget boolean not null default false;
select private.patch_fn('public.ai_reserve(uuid,text,jsonb)'::regprocedure,
  E'      insert into public.ai_usage (submission_id, student_id, model, task, cost_rs, ok, pending, note)\n      values (s.id, s.student_id, left(o ->> ''model'', 60), left(p_task, 30), (o ->> ''worst'')::numeric, true, true, ''booked · assignment over budget'')',
  E'      insert into public.ai_usage (submission_id, student_id, model, task, cost_rs, ok, pending, note, over_budget)\n      values (s.id, s.student_id, left(o ->> ''model'', 60), left(p_task, 30), (o ->> ''worst'')::numeric, true, true, ''booked · assignment over budget'', true)');

create or replace function public.assignment_costs() returns jsonb
language plpgsql stable security definer set search_path = '' as $$
declare v_m timestamptz := private.ai_month_start();
begin
  if not private.is_admin() then return jsonb_build_object('ok', false, 'reason', 'not_allowed'); end if;
  return (with u as (
      select u.cost_rs, u.at, u.over_budget, u.model, s.lecture_id, s.campus_id, s.student_id
        from public.ai_usage u join public.submissions s on s.id = u.submission_id
       where s.lecture_id is not null and (u.ok or u.pending)),
    m as (select * from u where at >= v_m)
    select jsonb_build_object('ok', true,
      'month', jsonb_build_object('n', (select count(*) from m), 'cost', round(coalesce((select sum(cost_rs) from m), 0), 1),
        'avg', round(coalesce((select avg(cost_rs) from m), 0), 2), 'over', (select count(*) from m where over_budget),
        'careful', (select count(*) from m where model ilike '%sonnet%' or model ilike '%opus%'), 'standard', (select count(*) from m where model ilike '%haiku%'),
        'students', (select count(distinct student_id) from m)),
      'all', jsonb_build_object('n', (select count(*) from u), 'cost', round(coalesce((select sum(cost_rs) from u), 0), 1)),
      'list', coalesce((select jsonb_agg(x order by (x->>'cost_m')::numeric desc, x->>'title') from (
        select jsonb_build_object('id', l.id, 'title', l.title, 'max', l.cw_max,
          'n_m', count(m.*), 'cost_m', round(coalesce(sum(m.cost_rs), 0), 1), 'avg_m', round(avg(m.cost_rs), 2),
          'over_m', count(m.*) filter (where m.over_budget),
          'careful_m', count(m.*) filter (where m.model ilike '%sonnet%' or m.model ilike '%opus%'),
          'n_all', (select count(*) from u where u.lecture_id = l.id), 'cost_all', round(coalesce((select sum(cost_rs) from u where u.lecture_id = l.id), 0), 1)) x
        from public.lectures l left join m on m.lecture_id = l.id
        where l.kind = 'assignment'
        group by l.id, l.title, l.cw_max) z), '[]'::jsonb),
      'campuses', coalesce((select jsonb_agg(jsonb_build_object('campus', coalesce(c.name, 'No campus'), 'n', t.n, 'cost', t.cost) order by t.cost desc) from (
        select m.campus_id, count(*) n, round(sum(m.cost_rs), 1) cost from m group by m.campus_id) t left join public.campuses c on c.id = t.campus_id), '[]'::jsonb)));
end $$;
revoke execute on function public.assignment_costs() from public, anon;
grant execute on function public.assignment_costs() to authenticated;
