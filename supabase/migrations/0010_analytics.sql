-- =====================================================================================
-- 0010 · analytics for Sir: queries per day and how each assistant handles them
-- Keeps the moment a query was FIRST answered (later status changes don't overwrite it),
-- and when it was enrolled or closed, so reply times and conversion are fair.
-- =====================================================================================
alter table public.queries add column first_contact_at timestamptz;
alter table public.queries add column enrolled_at timestamptz;
alter table public.queries add column closed_at timestamptz;

-- what's already there: the best we know
update public.queries set first_contact_at = coalesce(handled_at, now()) where status <> 'new' and first_contact_at is null;
update public.queries set enrolled_at = coalesce(handled_at, now()) where status = 'enrolled' and enrolled_at is null;
update public.queries set closed_at = coalesce(handled_at, now()) where status = 'closed' and closed_at is null;

create or replace function public.query_milestones() returns trigger
language plpgsql security definer set search_path = '' as $$
begin
  if new.status is distinct from old.status then
    if old.status = 'new' and new.status <> 'new' and new.first_contact_at is null then new.first_contact_at := now(); end if;
    if new.status = 'enrolled' and old.status <> 'enrolled' then
      new.enrolled_at := now(); new.first_contact_at := coalesce(new.first_contact_at, now());
    end if;
    if new.status = 'closed' and old.status <> 'closed' then
      new.closed_at := now(); new.first_contact_at := coalesce(new.first_contact_at, now());
    end if;
  end if;
  -- reassigning restarts the reply clock for the new assistant, if nobody had answered yet
  if new.assigned_to is distinct from old.assigned_to and new.first_contact_at is null then new.assigned_at := coalesce(new.assigned_at, now()); end if;
  -- these are kept by the database only
  if old.first_contact_at is not null then new.first_contact_at := old.first_contact_at; end if;
  return new;
end $$;
create trigger queries_milestones before update on public.queries for each row execute function public.query_milestones();
revoke execute on function public.query_milestones() from public, anon, authenticated;

-- Sir's analytics for the last p_days days (Karachi time). Admin only.
create or replace function public.analytics(p_days int default 30) returns jsonb
language plpgsql stable security definer set search_path = '' as $$
declare d int := least(greatest(coalesce(p_days, 30), 1), 365);
        t0 timestamptz := ((now() at time zone 'Asia/Karachi')::date - (d - 1)) at time zone 'Asia/Karachi';
begin
  if not private.is_admin() then return jsonb_build_object('ok', false); end if;
  return jsonb_build_object('ok', true, 'days', d, 'since', t0,
    'daily', (select jsonb_agg(jsonb_build_object('d', day,
                'received', (select count(*) from public.queries q where (q.created_at at time zone 'Asia/Karachi')::date = day),
                'contacted', (select count(*) from public.queries q where (q.first_contact_at at time zone 'Asia/Karachi')::date = day),
                'enrolled', (select count(*) from public.queries q where (q.enrolled_at at time zone 'Asia/Karachi')::date = day)) order by day)
              from generate_series((t0 at time zone 'Asia/Karachi')::date, (now() at time zone 'Asia/Karachi')::date, interval '1 day') g(day0),
                   lateral (select g.day0::date as day) x),
    'hours', (select jsonb_agg(coalesce(c, 0) order by h) from generate_series(0, 23) h
              left join (select extract(hour from q.created_at at time zone 'Asia/Karachi')::int hh, count(*) c from public.queries q where q.created_at >= t0 group by 1) z on z.hh = h),
    'totals', (select jsonb_build_object(
                'received', count(*),
                'contacted', count(*) filter (where first_contact_at is not null),
                'enrolled', count(*) filter (where status = 'enrolled'),
                'closed', count(*) filter (where status = 'closed'),
                'open', count(*) filter (where status in ('new', 'contacted')),
                'untouched_24h', count(*) filter (where status = 'new' and coalesce(assigned_at, created_at) < now() - interval '24 hours'),
                'unassigned', count(*) filter (where assigned_to is null and status = 'new'),
                'median_reply_h', round((percentile_cont(.5) within group (order by extract(epoch from first_contact_at - coalesce(assigned_at, created_at)) / 3600)
                                        filter (where first_contact_at is not null))::numeric, 1))
              from public.queries where created_at >= t0),
    'by_campus', (select coalesce(jsonb_agg(x order by x->>'received' desc), '[]') from (
                select jsonb_build_object('campus', coalesce(c.name, q.campus_text, 'Online / not given'), 'received', count(*),
                       'enrolled', count(*) filter (where q.status = 'enrolled')) x
                from public.queries q left join public.campuses c on c.id = q.campus_id
                where q.created_at >= t0 group by coalesce(c.name, q.campus_text, 'Online / not given')) s),
    'by_kind', (select coalesce(jsonb_object_agg(kind, n), '{}') from (select kind, count(*) n from public.queries where created_at >= t0 group by kind) k),
    'assistants', (select coalesce(jsonb_agg(a order by a->>'name'), '[]') from (
      select jsonb_build_object(
        'id', p.id, 'name', p.full_name, 'login_id', p.login_id, 'status', p.status, 'last_seen_at', p.last_seen_at,
        'campuses', array(select c.name from public.assistant_campuses ac join public.campuses c on c.id = ac.campus_id where ac.assistant_id = p.id order by c.name),
        'assigned', count(q.id),
        'contacted', count(q.id) filter (where q.first_contact_at is not null),
        'enrolled', count(q.id) filter (where q.status = 'enrolled'),
        'closed', count(q.id) filter (where q.status = 'closed'),
        'waiting', count(q.id) filter (where q.status = 'new'),
        'untouched_24h', count(q.id) filter (where q.status = 'new' and coalesce(q.assigned_at, q.created_at) < now() - interval '24 hours'),
        'within_2h', count(q.id) filter (where q.first_contact_at is not null and q.first_contact_at - coalesce(q.assigned_at, q.created_at) <= interval '2 hours'),
        'median_reply_h', round((percentile_cont(.5) within group (order by extract(epoch from q.first_contact_at - coalesce(q.assigned_at, q.created_at)) / 3600)
                                 filter (where q.first_contact_at is not null))::numeric, 1),
        'attendance_days', (select count(distinct (a.class_date, a.campus_id)) from public.attendance a where a.marked_by = p.id and a.marked_at >= t0),
        'papers_reviewed', (select count(*) from public.submissions s where s.reviewed_by = p.id and s.reviewed_at >= t0),
        'review_h', (select round(avg(extract(epoch from s.reviewed_at - s.created_at) / 3600)::numeric, 1) from public.submissions s where s.reviewed_by = p.id and s.reviewed_at >= t0),
        'actions', (select count(*) from public.activity_log l where l.actor_id = p.id and l.at >= t0),
        'active_days', (select count(distinct (l.at at time zone 'Asia/Karachi')::date) from public.activity_log l where l.actor_id = p.id and l.at >= t0)) a
      from public.profiles p
      left join public.queries q on q.assigned_to = p.id and q.created_at >= t0
      where p.role = 'assistant'
      group by p.id) s));
end $$;
revoke execute on function public.analytics(int) from public, anon;
grant execute on function public.analytics(int) to authenticated;
