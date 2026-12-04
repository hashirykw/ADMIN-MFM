-- =====================================================================================
-- 0082 · Sir's own portal account (MFM-00) and this year's campus list
--
-- 1. MFM-00 "Sir Fazil Maniya": a student account Sir, the manager and every TA open from the panel
--    ("Open the portal", admin-users · open_portal) without a password. students.demo marks it:
--    it never appears in rosters, counts or rankings, never goes fee due, has no device limit, and
--    can switch its own syllabus and campus (demo_switch) to see what any student sees.
-- 2. The forms list only this year's campuses, in Sir's order (school, coaching, online). The others
--    stay in the panel and keep their students; they just leave the sign-up list.
--    The North Nazimabad branch is now called "TPC × TCR" (its old names still match).
-- =====================================================================================

alter table public.students add column if not exists demo boolean not null default false;

-- staff never see the demo student in lists, rosters or exports; the account itself still sees its row
drop policy if exists students_hide_demo on public.students;
create policy students_hide_demo on public.students as restrictive for select to authenticated
  using (not demo or id = auth.uid());

-- rankings and positions leave it out
create or replace function private.student_avgs(p_until timestamptz default null)
returns table(student_id uuid, campus_id uuid, avg50 numeric)
language sql stable security definer set search_path = '' as $$
  select s.student_id, st.campus_id, avg(s.final_marks / nullif(coalesce(s.max_marks, s.ai_max, 50), 0) * 50)
  from public.submissions s join public.students st on st.id = s.student_id and not st.demo
  join public.profiles p on p.id = s.student_id and p.status = 'active'
  where s.status = 'approved' and s.mode = 'test' and s.final_marks is not null and not s.held
    and (p_until is null or s.reviewed_at <= p_until)
  group by s.student_id, st.campus_id
$$;

-- the panel's tiles leave it out
create or replace function public.dashboard_stats()
returns jsonb language sql stable security definer set search_path = '' as $$
  select case when private.is_admin() then jsonb_build_object(
      'students', (select count(*) from public.students where not demo),
      'open_queries', (select count(*) from public.queries where status in ('new','contacted')),
      'to_verify', (select count(*) from public.queries where verify_state = 'pending' and status in ('new','contacted')),
      'papers_waiting', (select count(*) from public.submissions where status in ('pending_review', 'awaiting_ta')),
      'assistants', (select count(*) from public.profiles where role = 'assistant' and status = 'active'),
      'signed_in_7d', (select count(*) from public.profiles p where p.role = 'student' and p.last_seen_at > now() - interval '7 days'
                         and not exists (select 1 from public.students s where s.id = p.id and s.demo)),
      'absent_today', (select count(*) from public.attendance where class_date = current_date and status = 'absent'))
  when private.is_assistant() then jsonb_build_object(
      'students', (select count(*) from public.students where not demo and campus_id in (select private.my_campus_ids())),
      'open_queries', (select count(*) from public.queries where status in ('new','contacted') and (assigned_to = auth.uid() or campus_id in (select private.my_campus_ids()))),
      'to_verify', (select count(*) from public.queries where verify_state = 'pending' and status in ('new','contacted') and (assigned_to = auth.uid() or campus_id in (select private.my_campus_ids()))),
      'papers_waiting', (select count(*) from public.submissions s where s.status in ('pending_review', 'awaiting_ta') and private.can_review_campus(s.campus_id)),
      'absent_today', (select count(*) from public.attendance a where a.class_date = current_date and a.status = 'absent' and a.campus_id in (select private.my_campus_ids())))
  else '{}'::jsonb end
$$;

-- MFM-00 switches what it sees: any syllabus, any campus on this year's list (or none)
create or replace function public.demo_switch(p_syllabus text, p_campus text)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare v_cid uuid;
begin
  if not exists (select 1 from public.students where id = auth.uid() and demo) then return jsonb_build_object('ok', false, 'reason', 'not_allowed'); end if;
  if p_syllabus is not null and p_syllabus not in ('2058', '0493') then return jsonb_build_object('ok', false, 'reason', 'syllabus'); end if;
  if nullif(btrim(coalesce(p_campus, '')), '') is not null then
    select id into v_cid from public.campuses where active and lower(name) = lower(btrim(p_campus)) limit 1;
    if v_cid is null then return jsonb_build_object('ok', false, 'reason', 'campus'); end if;
  end if;
  update public.students set syllabus = coalesce(p_syllabus, syllabus),
         campus_id = case when p_campus is null then campus_id else v_cid end
   where id = auth.uid();
  return jsonb_build_object('ok', true);
end $$;
revoke all on function public.demo_switch(text, text) from public;
grant execute on function public.demo_switch(text, text) to authenticated;

-- ---------------------------------------------------------------- this year's campuses (Sir Fazil's order: school, evening, online)
with listed(name, s) as (values
  ('Head Start School System', 10), ('Froebel''s Education Centre', 20), ('Credo School', 30), ('The Academy', 40),
  ('TP Core (Jauhar)', 110), ('TP Core (Gulshan)', 120), ('TP Core × TCR (North Nazimabad)', 130), ('TP Core × Burraq (Defence)', 140), ('Maniya''s (Bahadurabad)', 150),
  ('Forte Institute', 210), ('Gives', 220), ('Max Academy', 230))
update public.campuses c
   set signup = exists (select 1 from listed l where l.name = c.name),
       sort = coalesce((select l.s from listed l where l.name = c.name), 1000 + coalesce(c.sort, 0))
 where c.kind <> 'crash';

create or replace function public.signup_campuses()
returns jsonb language sql stable security definer set search_path = '' as $$
  select coalesce(jsonb_agg(jsonb_build_object('name', c.name, 'kind', c.kind, 'area', c.area,
           'code', c.kind in ('school', 'evening', 'online'), 'aliases', coalesce(to_jsonb(c.aliases), '[]'::jsonb))
         order by c.sort nulls last, c.name), '[]'::jsonb)
  from public.campuses c where c.active and c.signup and c.kind <> 'crash'
$$;


