-- 0047: assistants' rechecks are their own cost line.
-- Each AI recheck an assistant books (paper_recheck_batch, the hourly :35 batch) is tagged with that
-- assistant, so Sir sees who rechecked how many papers and what it cost, apart from his own checks.

alter table public.ai_usage add column if not exists ta_id uuid references public.profiles(id) on delete set null;
create index if not exists ai_usage_ta_idx on public.ai_usage (ta_id, at) where ta_id is not null;

-- the edge function books a recheck as kind 'recheck'; if the paper is in an assistant's recheck, tag it
create or replace function private.ai_usage_tag_ta() returns trigger language plpgsql security definer set search_path to ''
as $$
begin
  if new.kind = 'recheck' and new.submission_id is not null and new.ta_id is null then
    select s.recheck_by into new.ta_id from public.submissions s
     where s.id = new.submission_id and s.status = 'marking' and s.batch_state is not null and s.recheck_by is not null
       and s.recheck_req_at > coalesce(s.recheck_done_at, '-infinity'::timestamptz);
  end if;
  return new;
end $$;
drop trigger if exists ai_usage_tag_ta on public.ai_usage;
create trigger ai_usage_tag_ta before insert on public.ai_usage for each row execute function private.ai_usage_tag_ta();

-- Sir's "own checks and rechecks" no longer include the assistants'; theirs are listed apart
select private.patch_fn('public.ai_admin()'::regprocedure,
  $a$and u.kind = 'recheck' and not s.by_sir),$a$,
  $a$and u.kind = 'recheck' and u.ta_id is null and not s.by_sir),$a$);
select private.patch_fn('public.ai_admin()'::regprocedure,
  $a$'recheck_rs', private.ai_recheck_cost(),$a$,
  $a$'recheck_rs', (select coalesce(sum(cost_rs), 0) from public.ai_usage where kind = 'recheck' and ta_id is null and at >= m0),
    'ta_rechecks', (select count(*) from public.ai_usage where ta_id is not null and at >= m0 and ok and not pending),
    'ta_recheck_rs', (select coalesce(sum(cost_rs), 0) from public.ai_usage where ta_id is not null and at >= m0),
    'by_ta', coalesce((select jsonb_agg(jsonb_build_object('id', p.id, 'name', p.full_name, 'login_id', p.login_id, 'status', p.status,
        'n', t.n, 'failed', t.f, 'cost_rs', t.c, 'avg_rs', case when t.n > 0 then round(t.c / t.n, 2) end, 'last_at', t.last_at,
        'campuses', array(select c.name from public.assistant_campuses ac join public.campuses c on c.id = ac.campus_id where ac.assistant_id = p.id order by c.name)) order by t.c desc, p.full_name)
      from (select ta_id, count(*) filter (where ok and not pending) n, count(*) filter (where not ok) f, coalesce(sum(cost_rs), 0) c, max(at) last_at
              from public.ai_usage where ta_id is not null and at >= m0 group by ta_id) t
      join public.profiles p on p.id = t.ta_id), '[]'),$a$);
select private.patch_fn('public.ai_admin()'::regprocedure,
  $a$(select case when s.by_sir then 'sir' else u.kind end k,$a$,
  $a$(select case when u.ta_id is not null then 'ta' when s.by_sir then 'sir' else u.kind end k,$a$);

-- the Assistants page: this month's rechecks and their cost on each assistant's row
drop function if exists public.assistant_overview();
create function public.assistant_overview()
 returns table(assistant_id uuid, login_id text, full_name text, status text, can_review_papers boolean, can_train_ai boolean, campuses text[],
   open_queries bigint, handled_7d bigint, avg_response_hours numeric, attendance_marked_7d bigint, papers_reviewed_7d bigint, actions_7d bigint,
   last_seen_at timestamptz, tests_waiting bigint, corrections_30d bigint,
   rechecks_month bigint, recheck_rs_month numeric, rechecks_waiting bigint, rechecks_all bigint, recheck_rs_all numeric, papers_reviewed_month bigint)
 language sql stable security definer set search_path to ''
as $function$
  select p.id, p.login_id, p.full_name, p.status, p.can_review_papers, p.can_train_ai,
    array(select c.name from public.assistant_campuses ac join public.campuses c on c.id = ac.campus_id where ac.assistant_id = p.id order by c.name),
    (select count(*) from public.queries q where q.assigned_to = p.id and q.status in ('new','contacted')),
    (select count(*) from public.queries q where q.handled_by = p.id and q.handled_at > now() - interval '7 days'),
    (select round(avg(extract(epoch from (q.handled_at - q.created_at)) / 3600)::numeric, 1) from public.queries q where q.handled_by = p.id and q.handled_at is not null),
    (select count(*) from public.attendance a where a.marked_by = p.id and a.marked_at > now() - interval '7 days'),
    (select count(*) from public.submissions s where s.reviewed_by = p.id and s.reviewed_at > now() - interval '7 days'),
    (select count(*) from public.activity_log l where l.actor_id = p.id and l.at > now() - interval '7 days'),
    p.last_seen_at,
    (select count(*) from public.submissions s join public.assistant_campuses ac on ac.campus_id = s.campus_id and ac.assistant_id = p.id
      where s.mode = 'test' and s.status in ('ai_done', 'pending_review') and not s.by_sir),
    (select count(*) from public.marking_corrections m where m.reviewer_id = p.id and m.changed and m.at > now() - interval '30 days'),
    (select count(*) from public.ai_usage u where u.ta_id = p.id and u.at >= private.ai_month_start() and u.ok and not u.pending),
    (select coalesce(sum(u.cost_rs), 0) from public.ai_usage u where u.ta_id = p.id and u.at >= private.ai_month_start()),
    (select count(*) from public.submissions s where s.recheck_by = p.id and s.status = 'marking' and s.batch_state is not null),
    (select count(*) from public.ai_usage u where u.ta_id = p.id and u.ok and not u.pending),
    (select coalesce(sum(u.cost_rs), 0) from public.ai_usage u where u.ta_id = p.id),
    (select count(*) from public.submissions s where s.reviewed_by = p.id and s.reviewed_at >= private.ai_month_start())
  from public.profiles p
  where p.role = 'assistant' and private.is_admin()
  order by p.full_name
$function$;
revoke execute on function public.assistant_overview() from public, anon;
grant execute on function public.assistant_overview() to authenticated;
