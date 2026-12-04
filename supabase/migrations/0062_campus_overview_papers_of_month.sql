-- =====================================================================================
-- 0062 · Campuses at a glance, and the papers of the month
--   campus_overview()     one row per campus ("Online, directly with Sir Fazil" included): students, new this
--                         month, registrations to check, this month's tests at each step, average mark.
--                         Sir sees every campus; a TA sees their own.
--   papers_of_month(m)    the month's best test, the funniest and the weakest, from released test marks.
--                         "Funniest" uses the humour score (0–10) the checker now gives each test (ai-mark).
--                         It never affects marks and lives in paper_humour, which students and parents can't
--                         read (ai_feedback is visible to them). Sir sees all campuses, a TA their own.
--   On the 1st of each month (00:10 in Karachi) Sir is told last month's three.
-- =====================================================================================

create table if not exists public.paper_humour (
  submission_id uuid primary key references public.submissions(id) on delete cascade,
  score smallint not null check (score between 0 and 10),
  note text check (note is null or length(note) <= 300),
  at timestamptz not null default now());
alter table public.paper_humour enable row level security;
revoke all on public.paper_humour from anon, authenticated;
grant select on public.paper_humour to authenticated;
create policy humour_staff on public.paper_humour for select to authenticated
  using (exists (select 1 from public.submissions s where s.id = submission_id and private.can_review_campus(s.campus_id)));
create policy staff_2step on public.paper_humour as restrictive for all to authenticated using ((select private.staff_ok()));

create or replace function public.campus_overview() returns jsonb
language sql stable security definer set search_path = '' as $$
  with m as (select (date_trunc('month', now() at time zone 'Asia/Karachi') at time zone 'Asia/Karachi') as t0),
  vis as (
    select c.* from public.campuses c
    where (private.is_admin() and (c.active or c.kind = 'direct'))
       or (private.is_assistant() and c.id in (select private.my_campus_ids()))),
  st as (
    select s.campus_id, count(*) n, count(*) filter (where s.joined_at >= (select t0 from m)::date) n_new
    from public.students s join public.profiles p on p.id = s.id and p.status = 'active' and p.role = 'student' group by 1),
  q as (
    select campus_id, count(*) n from public.queries
    where verify_state = 'pending' and status in ('new', 'contacted') group by 1),
  t as (
    select s.campus_id,
      count(*) n,
      count(*) filter (where s.status = 'awaiting_ta') pending,
      count(*) filter (where s.status = 'marking') checking,
      count(*) filter (where s.status in ('ai_done', 'pending_review') or (s.status = 'approved' and s.held)) to_review,
      count(*) filter (where s.status in ('approved', 'returned') and not s.held and s.final_marks is not null) released,
      round(avg(s.final_marks / nullif(coalesce(s.max_marks, s.ai_max), 0) * 100)
            filter (where s.status in ('approved', 'returned') and not s.held and s.final_marks is not null)) avg_pct
    from public.submissions s where s.mode = 'test' and s.created_at >= (select t0 from m) group by 1)
  select case when not (private.is_admin() or private.is_assistant()) then '[]'::jsonb else
    coalesce(jsonb_agg(jsonb_build_object(
      'id', v.id, 'name', v.name, 'kind', v.kind, 'brand', v.brand,
      'students', coalesce(st.n, 0), 'new', coalesce(st.n_new, 0), 'to_verify', coalesce(q.n, 0),
      'tests', coalesce(t.n, 0), 'pending', coalesce(t.pending, 0), 'checking', coalesce(t.checking, 0),
      'to_review', coalesce(t.to_review, 0), 'released', coalesce(t.released, 0),
      'avg_pct', t.avg_pct,
      'tas', (select coalesce(jsonb_agg(split_part(p.full_name, ' ', 1) order by p.full_name), '[]'::jsonb)
              from public.assistant_campuses ac join public.profiles p on p.id = ac.assistant_id and p.status = 'active' and p.role = 'assistant'
              where ac.campus_id = v.id))
      order by (v.kind = 'direct') desc, coalesce(st.n, 0) desc, v.sort, v.name), '[]'::jsonb) end
  from vis v left join st on st.campus_id = v.id left join q on q.campus_id = v.id left join t on t.campus_id = v.id
$$;
grant execute on function public.campus_overview() to authenticated;

-- the month's three. p_month is any day in that month (default: this month so far).
-- p_all = every campus (Sir, and the month-start note); otherwise only campuses the caller reviews.
create or replace function private.papers_pick(p_month date, p_all boolean) returns jsonb
language sql stable security definer set search_path = '' as $$
  with m as (select date_trunc('month', p_month)::date d),
  w as (select d, (d::timestamp at time zone 'Asia/Karachi') t0,
               ((d + interval '1 month')::timestamp at time zone 'Asia/Karachi') t1 from m),
  pool as (
    select s.id, coalesce(s.reviewed_at, s.created_at) at_,
           s.final_marks / coalesce(s.max_marks, s.ai_max) * 100 pct, coalesce(s.max_marks, s.ai_max) mx,
           h.score humour,
           jsonb_build_object('id', s.id, 'name', p.full_name, 'login_id', p.login_id, 'campus', c.name, 'campus_id', s.campus_id,
             'paper', s.paper, 'task', s.task, 'marks', s.final_marks, 'max', coalesce(s.max_marks, s.ai_max),
             'pct', round(s.final_marks / coalesce(s.max_marks, s.ai_max) * 100),
             'at', coalesce(s.reviewed_at, s.created_at), 'summary', left(s.ai_feedback ->> 'summary', 400),
             'humour', h.score, 'humour_note', h.note) j
    from w, public.submissions s
    join public.profiles p on p.id = s.student_id
    left join public.campuses c on c.id = s.campus_id
    left join public.paper_humour h on h.submission_id = s.id
    where s.mode = 'test' and s.status in ('approved', 'returned') and not s.held and s.final_marks is not null
      and coalesce(s.max_marks, s.ai_max) > 0
      and coalesce(s.reviewed_at, s.created_at) >= w.t0 and coalesce(s.reviewed_at, s.created_at) < w.t1
      and (p_all or private.can_review_campus(s.campus_id))),
  best as (select id, j from pool order by pct desc, mx desc, at_ limit 1),
  fun as (select j from pool where humour >= 5 order by humour desc, pct desc, at_ limit 1),
  low as (select j from pool where id is distinct from (select id from best) order by pct, mx desc, at_ limit 1)
  select jsonb_build_object('ok', true, 'month', (select d from w), 'done', (select t1 from w) <= now(),
    'papers', (select count(*) from pool),
    'best', (select j from best), 'funniest', (select j from fun), 'weakest', (select j from low))
$$;
revoke execute on function private.papers_pick(date, boolean) from public, anon, authenticated;

create or replace function public.papers_of_month(p_month date default null) returns jsonb
language sql stable security definer set search_path = '' as $$
  select case when not (private.is_admin() or private.is_assistant()) then jsonb_build_object('ok', false, 'reason', 'not_allowed')
    else private.papers_pick(coalesce(p_month, (now() at time zone 'Asia/Karachi')::date), private.is_admin()) end
$$;
grant execute on function public.papers_of_month(date) to authenticated;

-- 00:10 on the 1st in Karachi: tell Sir last month's three
create or replace function private.papers_of_month_tick() returns void
language plpgsql security definer set search_path = '' as $$
declare k timestamp := now() at time zone 'Asia/Karachi'; r jsonb; v_body text;
begin
  if extract(day from k) <> 1 then return; end if;
  r := private.papers_pick((k - interval '1 day')::date, true);
  if coalesce((r ->> 'papers')::int, 0) = 0 then return; end if;
  v_body := concat_ws(' · ',
    'Best: ' || (r -> 'best' ->> 'name') || ' ' || (r -> 'best' ->> 'pct') || '%',
    'Funniest: ' || (r -> 'funniest' ->> 'name'),
    'Weakest: ' || (r -> 'weakest' ->> 'name') || ' ' || (r -> 'weakest' ->> 'pct') || '%');
  insert into public.notifications (recipient_id, kind, title, body, link)
  select p.id, 'paper', 'Papers of ' || to_char(k - interval '1 day', 'FMMonth') || ' are in', v_body, '/#home'
  from public.profiles p where p.role = 'admin' and p.status = 'active';
end $$;
revoke execute on function private.papers_of_month_tick() from public, anon, authenticated;
-- Karachi is UTC+5, so 00:10 there is 19:10 UTC the day before; the tick only acts when it is the 1st in Karachi
select cron.schedule('papers-of-month', '10 19 * * *', 'select private.papers_of_month_tick()');
