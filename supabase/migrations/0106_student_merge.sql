-- 0106 · Suggested merges for students with two portals (19 Dec 2026)
-- A student who signed up twice (e.g. once through their school, once through their coaching campus) has two portals.
-- The system only SUGGESTS pairs (same phone, or same name + same GR); an assistant or Sir checks both and presses
-- Merge or Decline. Nothing is merged automatically. A declined pair is never suggested again.
-- Merging moves everything onto the portal kept (papers, marks, attendance, lectures watched, parent links, devices,
-- messages), links the student to both campuses (assistants of both see them), adds the two monthly check limits,
-- and pauses the second login (never deleted). Sir can undo: the second login comes back and the kept portal's
-- limit and campuses return to what they were; moved papers stay on the kept portal.

alter table public.students add column if not exists extra_campus_ids uuid[] not null default '{}';

create table if not exists public.student_merges (
  id uuid primary key default gen_random_uuid(),
  keep_id uuid not null references public.profiles(id) on delete cascade,
  drop_id uuid not null references public.profiles(id) on delete cascade,
  decided text not null check (decided in ('merged', 'declined')),
  by_id uuid default auth.uid(),
  at timestamptz not null default now(),
  detail jsonb not null default '{}',
  undone_at timestamptz,
  check (keep_id <> drop_id)
);
create unique index if not exists student_merges_pair on public.student_merges (least(keep_id, drop_id), greatest(keep_id, drop_id)) where undone_at is null;
alter table public.student_merges enable row level security;
revoke all on public.student_merges from anon, authenticated;
grant select on public.student_merges to authenticated;
drop policy if exists merges_read on public.student_merges;
create policy merges_read on public.student_merges for select to authenticated using (private.is_admin() or private.is_assistant());
drop policy if exists staff_2step on public.student_merges;
create policy staff_2step on public.student_merges as restrictive for all to authenticated using ((select private.staff_ok())) with check ((select private.staff_ok()));

/* assistants see (and may update) a student linked to any of their campuses, main or extra */
do $$
declare src text := pg_get_functiondef('private.can_see_student'::regproc);
  a text := 's.campus_id in (select private.my_campus_ids())';
  b text := '(s.campus_id in (select private.my_campus_ids()) or s.extra_campus_ids && array(select private.my_campus_ids()))';
begin
  if position(b in src) > 0 then return; end if;
  if position(a in src) = 0 then raise exception '0106: anchor not found in can_see_student'; end if;
  execute replace(src, a, b);
end $$;
drop policy if exists students_ta_upd on public.students;
create policy students_ta_upd on public.students for update to authenticated
  using (private.is_assistant() and (campus_id in (select private.my_campus_ids()) or extra_campus_ids && array(select private.my_campus_ids())))
  with check (private.is_assistant() and (campus_id in (select private.my_campus_ids()) or extra_campus_ids && array(select private.my_campus_ids())));

/* may this staff member decide on these two students? Sir: always; an assistant: if either is on their campuses */
create or replace function private.merge_can(a uuid, b uuid) returns boolean
language sql stable security definer set search_path to '' as $$
  select private.is_admin() or (private.is_assistant() and exists (
    select 1 from public.students s where s.id in (a, b)
       and (s.campus_id in (select private.my_campus_ids()) or s.extra_campus_ids && array(select private.my_campus_ids()))))
$$;

/* one side of a suggested pair, as the admin panel shows it */
create or replace function private.merge_card(p_id uuid) returns jsonb
language sql stable security definer set search_path to '' as $$
  select jsonb_build_object(
    'id', s.id, 'login_id', p.login_id, 'name', p.full_name, 'phone', p.phone, 'email', p.email, 'status', p.status,
    'campus', (select c.name from public.campuses c where c.id = s.campus_id), 'gr', s.gr_no, 'syllabus', s.syllabus,
    'joined', p.created_at, 'paid_until', s.paid_until,
    'papers', (select count(*) from public.submissions x where x.student_id = s.id),
    'approved', (select count(*) from public.submissions x where x.student_id = s.id and x.status = 'approved'),
    'avg', (select round(avg(100.0 * x.final_marks / nullif(x.max_marks, 0))) from public.submissions x where x.student_id = s.id and x.status = 'approved' and x.mode = 'test'),
    'slip', (select jsonb_build_object('path', q.slip_path, 'at', q.slip_at, 'state', q.verify_state) from public.queries q
              where q.student_id = s.id and q.slip_path is not null and q.slip_deleted_at is null order by q.slip_at desc nulls last limit 1))
  from public.students s join public.profiles p on p.id = s.id where s.id = p_id
$$;

create or replace function public.merge_suggestions() returns jsonb
language plpgsql stable security definer set search_path to '' as $$
declare v jsonb;
begin
  if not (private.is_admin() or private.is_assistant()) then return '[]'::jsonb; end if;
  with st as (
    select s.id, s.gr_no, p.full_name, p.phone, p.created_at
      from public.students s join public.profiles p on p.id = s.id
     where p.role = 'student' and p.status in ('active', 'fee_due') and not coalesce(s.demo, false)),
  pairs as (
    select a.id aid, b.id bid,
           case when length(private.phone10(a.phone)) >= 10 and private.phone10(a.phone) = private.phone10(b.phone) then 'phone' else 'name_gr' end why,
           case when a.created_at <= b.created_at then a.id else b.id end older
      from st a join st b on a.id < b.id
     where (length(private.phone10(a.phone)) >= 10 and private.phone10(a.phone) = private.phone10(b.phone))
        or (lower(btrim(a.full_name)) = lower(btrim(b.full_name)) and private.gr_norm(a.gr_no) is not null and private.gr_norm(a.gr_no) = private.gr_norm(b.gr_no)))
  select coalesce(jsonb_agg(jsonb_build_object('why', why, 'a', private.merge_card(older), 'b', private.merge_card(case when older = aid then bid else aid end)) order by why), '[]'::jsonb)
    into v
    from pairs
   where private.merge_can(aid, bid)
     and not exists (select 1 from public.student_merges m where m.undone_at is null
                      and least(m.keep_id, m.drop_id) = least(aid, bid) and greatest(m.keep_id, m.drop_id) = greatest(aid, bid));
  return v;
end $$;

create or replace function public.student_merge_decline(p_a uuid, p_b uuid) returns jsonb
language plpgsql security definer set search_path to '' as $$
begin
  if not private.merge_can(p_a, p_b) then return jsonb_build_object('ok', false, 'reason', 'not_allowed'); end if;
  insert into public.student_merges (keep_id, drop_id, decided) values (p_a, p_b, 'declined') on conflict do nothing;
  insert into public.activity_log (actor_id, actor_role, action, entity, entity_id, detail)
  values (auth.uid(), case when private.is_admin() then 'admin' else 'assistant' end, 'student.merge_declined', 'student', p_a::text, jsonb_build_object('other', p_b));
  return jsonb_build_object('ok', true);
end $$;

create or replace function public.student_merge(p_keep uuid, p_drop uuid) returns jsonb
language plpgsql security definer set search_path to '' as $$
declare
  k public.students; d public.students; dp public.profiles; def int := private.ai_setting('ai_limit_default', '20')::int;
  t record; r record; moved jsonb := '{}'; n_m int; n_d int; n_k int; v_id uuid;
begin
  if p_keep = p_drop then return jsonb_build_object('ok', false, 'reason', 'same'); end if;
  if not private.merge_can(p_keep, p_drop) then return jsonb_build_object('ok', false, 'reason', 'not_allowed'); end if;
  select * into k from public.students where id = p_keep for update;
  select * into d from public.students where id = p_drop for update;
  select * into dp from public.profiles where id = p_drop;
  if k.id is null or d.id is null or dp.role <> 'student' then return jsonb_build_object('ok', false, 'reason', 'student'); end if;
  if dp.status not in ('active', 'fee_due') then return jsonb_build_object('ok', false, 'reason', 'already'); end if;
  if exists (select 1 from public.student_merges m where m.undone_at is null and m.decided = 'merged' and m.drop_id in (p_keep, p_drop)) then
    return jsonb_build_object('ok', false, 'reason', 'already'); end if;
  perform set_config('xa.system', '1', true);
  /* move every row; where the kept portal already has the same row (same date, same lecture...), the kept one wins */
  for t in select * from (values
      ('public.submissions', 'student_id', 'keep'), ('public.attendance', 'student_id', 'delete'), ('public.lecture_views', 'student_id', 'delete'),
      ('public.lecture_feedback', 'student_id', 'delete'), ('public.parent_links', 'student_id', 'delete'), ('public.student_devices', 'student_id', 'delete'),
      ('public.student_activity', 'student_id', 'delete'), ('public.progress_reports', 'student_id', 'delete'), ('public.assignment_ext', 'student_id', 'delete'),
      ('public.assignment_notices', 'student_id', 'delete'), ('public.absence_alerts', 'student_id', 'delete'), ('public.live_mutes', 'student_id', 'delete'),
      ('public.ai_usage', 'student_id', 'keep'), ('public.check_requests', 'student_id', 'keep'), ('public.extra_grants', 'student_id', 'keep'),
      ('public.marking_corrections', 'student_id', 'keep'), ('public.queries', 'student_id', 'keep'), ('public.reviews', 'student_id', 'keep'),
      ('public.notifications', 'recipient_id', 'keep'), ('public.live_chat', 'user_id', 'keep'), ('public.mail_out', 'user_id', 'keep')) x(tbl, col, on_dup)
  loop
    n_m := 0; n_d := 0; n_k := 0;
    for r in execute format('select ctid from %s where %I = $1', t.tbl, t.col) using p_drop loop
      begin
        execute format('update %s set %I = $1 where ctid = $2', t.tbl, t.col) using p_keep, r.ctid; n_m := n_m + 1;
      exception when unique_violation then
        if t.on_dup = 'delete' then execute format('delete from %s where ctid = $1', t.tbl) using r.ctid; n_d := n_d + 1; else n_k := n_k + 1; end if;
      end;
    end loop;
    if n_m + n_d + n_k > 0 then moved := moved || jsonb_build_object(split_part(t.tbl, '.', 2), jsonb_build_object('moved', n_m, 'dropped', n_d, 'left', n_k)); end if;
  end loop;
  /* the kept portal: both campuses, both monthly limits, the later fee date, both bought sections */
  update public.students set
    extra_campus_ids = array(select distinct x from unnest(k.extra_campus_ids || d.extra_campus_ids || array[d.campus_id]) x where x is not null and x is distinct from k.campus_id),
    ai_limit = coalesce(k.ai_limit, def) + coalesce(d.ai_limit, def),
    ai_extra = coalesce(k.ai_extra, 0) + coalesce(d.ai_extra, 0),
    ai_extra_tests = coalesce(k.ai_extra_tests, 0) + coalesce(d.ai_extra_tests, 0),
    paid_until = greatest(k.paid_until, d.paid_until),
    course_until = greatest(k.course_until, d.course_until),
    course_sections = array(select distinct x from unnest(coalesce(k.course_sections, '{}') || coalesce(d.course_sections, '{}')) x),
    gr_no = coalesce(k.gr_no, d.gr_no), gr_kind = coalesce(k.gr_kind, d.gr_kind)
   where id = p_keep;
  update public.profiles set status = 'paused' where id = p_drop;
  insert into public.student_merges (keep_id, drop_id, decided, detail)
  values (p_keep, p_drop, 'merged', jsonb_build_object('moved', moved, 'drop_login', dp.login_id, 'drop_status', dp.status,
          'before', jsonb_build_object('extra_campus_ids', k.extra_campus_ids, 'ai_limit', k.ai_limit, 'ai_extra', k.ai_extra, 'ai_extra_tests', k.ai_extra_tests,
                                       'paid_until', k.paid_until, 'course_until', k.course_until, 'course_sections', k.course_sections, 'gr_no', k.gr_no))))
  returning id into v_id;
  insert into public.activity_log (actor_id, actor_role, action, entity, entity_id, detail)
  values (auth.uid(), case when private.is_admin() then 'admin' else 'assistant' end, 'student.merged', 'student', p_keep::text,
          jsonb_build_object('second_login', dp.login_id, 'moved', moved));
  insert into public.notifications (recipient_id, kind, title, body, link)
  values (p_keep, 'account', 'Your two portals are now one', 'Your papers, marks and attendance from ' || dp.login_id || ' are all here now. Sign in with this ID from now on.', '/portal');
  perform set_config('xa.system', '', true);
  return jsonb_build_object('ok', true, 'id', v_id, 'moved', moved);
end $$;

/* Sir only: bring the second login back and the kept portal's limit and campuses back to what they were */
create or replace function public.student_merge_undo(p_id uuid) returns jsonb
language plpgsql security definer set search_path to '' as $$
declare m public.student_merges; b jsonb;
begin
  if not private.is_admin() then return jsonb_build_object('ok', false, 'reason', 'not_allowed'); end if;
  select * into m from public.student_merges where id = p_id and undone_at is null for update;
  if m.id is null then return jsonb_build_object('ok', false, 'reason', 'none'); end if;
  if m.decided = 'merged' then
    b := m.detail->'before';
    perform set_config('xa.system', '1', true);
    update public.students set
      extra_campus_ids = coalesce(array(select x::uuid from jsonb_array_elements_text(b->'extra_campus_ids') x), '{}'),
      ai_limit = (b->>'ai_limit')::int, ai_extra = coalesce((b->>'ai_extra')::int, 0), ai_extra_tests = coalesce((b->>'ai_extra_tests')::int, 0),
      paid_until = (b->>'paid_until')::date, course_until = (b->>'course_until')::date,
      course_sections = coalesce(array(select x from jsonb_array_elements_text(b->'course_sections') x), '{}'), gr_no = b->>'gr_no'
     where id = m.keep_id;
    update public.profiles set status = coalesce(m.detail->>'drop_status', 'active') where id = m.drop_id;
    perform set_config('xa.system', '', true);
  end if;
  update public.student_merges set undone_at = now() where id = p_id;
  insert into public.activity_log (actor_id, actor_role, action, entity, entity_id, detail)
  values (auth.uid(), 'admin', 'student.merge_undone', 'student', m.keep_id::text, jsonb_build_object('second', m.drop_id, 'was', m.decided));
  return jsonb_build_object('ok', true);
end $$;

/* recent decisions for the admin panel */
create or replace function public.merge_history() returns jsonb
language sql stable security definer set search_path to '' as $$
  select coalesce(jsonb_agg(jsonb_build_object('id', m.id, 'decided', m.decided, 'at', m.at, 'undone', m.undone_at is not null,
     'keep', (select jsonb_build_object('login_id', p.login_id, 'name', p.full_name) from public.profiles p where p.id = m.keep_id),
     'drop', (select jsonb_build_object('login_id', p.login_id, 'name', p.full_name) from public.profiles p where p.id = m.drop_id),
     'by', (select p.full_name from public.profiles p where p.id = m.by_id)) order by m.at desc), '[]'::jsonb)
  from (select * from public.student_merges where private.merge_can(keep_id, drop_id) order by at desc limit 40) m
$$;

revoke execute on function public.merge_suggestions(), public.student_merge(uuid, uuid), public.student_merge_decline(uuid, uuid),
  public.student_merge_undo(uuid), public.merge_history() from public, anon;
grant execute on function public.merge_suggestions(), public.student_merge(uuid, uuid), public.student_merge_decline(uuid, uuid),
  public.student_merge_undo(uuid), public.merge_history() to authenticated, service_role;
revoke execute on function private.merge_can(uuid, uuid), private.merge_card(uuid) from public, anon;
grant execute on function private.merge_can(uuid, uuid), private.merge_card(uuid) to authenticated, service_role;
