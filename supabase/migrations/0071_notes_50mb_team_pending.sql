-- 1) class notes: up to 50 MB a file (the most the free plan allows per file)
update storage.buckets set file_size_limit = 52428800 where id = 'notes';

-- 2) what is waiting with each assistant, for Sir's progress bars:
--    registrations to verify, fee slips to check, other open queries, tests to approve and AI rechecks running,
--    how long the oldest has waited, how many are over a day old, and what they cleared in the last 7 days.
--    A last row shows what waits with no assistant (Sir's own).
create or replace function public.assistant_pending() returns jsonb
language plpgsql stable security definer set search_path = '' as $$
declare v_rows jsonb; v_sir jsonb;
begin
  if not private.is_admin() then return jsonb_build_object('ok', false, 'reason', 'not_allowed'); end if;

  with ta as (
    select p.id, p.full_name, p.login_id, p.status, p.last_seen_at, p.can_review_papers,
           array(select c.name from public.assistant_campuses ac join public.campuses c on c.id = ac.campus_id where ac.assistant_id = p.id order by c.name) campuses
      from public.profiles p where p.role = 'assistant' and p.status <> 'deleted'
  ), q as (
    select q.assigned_to, q.created_at,
           case when q.verify_state = 'pending' then 'regs'
                when q.slip_path is not null and q.slip_checked_at is null and q.slip_deleted_at is null then 'slips'
                else 'other' end k
      from public.queries q
     where q.status in ('new', 'contacted') or q.verify_state = 'pending'
  ), t as (
    select ac.assistant_id, s.created_at
      from public.submissions s join public.assistant_campuses ac on ac.campus_id = s.campus_id
     where s.mode = 'test' and s.status in ('ai_done', 'pending_review') and not s.by_sir
  ), r as (
    select s.recheck_by, s.created_at from public.submissions s where s.recheck_by is not null and s.status = 'marking' and s.batch_state is not null
  ), all_p as (
    select assigned_to who, created_at from q where assigned_to is not null
    union all select t.assistant_id, t.created_at from t join ta on ta.id = t.assistant_id and ta.can_review_papers
  )
  select coalesce(jsonb_agg(x order by (x->>'pending')::int desc, x->>'name'), '[]'::jsonb) into v_rows from (
    select jsonb_build_object(
      'id', ta.id, 'name', ta.full_name, 'login_id', ta.login_id, 'status', ta.status, 'last_seen_at', ta.last_seen_at,
      'campuses', to_jsonb(ta.campuses), 'reviews_papers', ta.can_review_papers,
      'regs',  (select count(*) from q where q.assigned_to = ta.id and q.k = 'regs'),
      'slips', (select count(*) from q where q.assigned_to = ta.id and q.k = 'slips'),
      'other', (select count(*) from q where q.assigned_to = ta.id and q.k = 'other'),
      'tests', case when ta.can_review_papers then (select count(*) from t where t.assistant_id = ta.id) else 0 end,
      'rechecks', (select count(*) from r where r.recheck_by = ta.id),
      'pending', (select count(*) from all_p where all_p.who = ta.id),
      'over_day', (select count(*) from all_p where all_p.who = ta.id and all_p.created_at < now() - interval '1 day'),
      'oldest', (select min(created_at) from all_p where all_p.who = ta.id),
      'done_7d', (select count(*) from public.queries x where x.handled_by = ta.id and x.handled_at > now() - interval '7 days')
               + (select count(*) from public.queries x where x.verified_by = ta.id and x.verified_at > now() - interval '7 days'
                    and x.handled_by is distinct from ta.id)
               + (select count(*) from public.submissions x where x.reviewed_by = ta.id and x.reviewed_at > now() - interval '7 days')) x
      from ta) z;

  select jsonb_build_object(
    'regs',  (select count(*) from public.queries q where q.assigned_to is null and q.verify_state = 'pending'),
    'other', (select count(*) from public.queries q where q.assigned_to is null and q.status in ('new', 'contacted') and q.verify_state is distinct from 'pending'),
    'tests', (select count(*) from public.submissions s where s.mode = 'test' and s.status in ('ai_done', 'pending_review')
                and (s.by_sir or not exists (select 1 from public.assistant_campuses ac join public.profiles p on p.id = ac.assistant_id
                                              where ac.campus_id = s.campus_id and p.role = 'assistant' and p.status = 'active' and p.can_review_papers))),
    'oldest', (select min(q.created_at) from public.queries q where q.assigned_to is null and (q.status in ('new', 'contacted') or q.verify_state = 'pending')))
    into v_sir;

  return jsonb_build_object('ok', true, 'team', v_rows, 'sir', v_sir);
end $$;
revoke execute on function public.assistant_pending() from public, anon;
grant execute on function public.assistant_pending() to authenticated;
