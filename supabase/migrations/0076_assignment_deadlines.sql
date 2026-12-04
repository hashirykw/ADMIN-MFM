-- Assignment deadlines: Sir can give everyone more time, or one student more time (TAs can for their own campuses' students).
-- A reminder goes to students who haven't sent it a day before it's due; once it's due, every student who missed it
-- and their parents are told. Extending the deadline lets the reminders and missed notices go again for the new date.
-- The parents' progress report now has an Assignments part: set, sent, sent late, missed and the average.

create table if not exists public.assignment_ext (
  lecture_id uuid not null references public.lectures(id) on delete cascade,
  student_id uuid not null references public.students(id) on delete cascade,
  due_at timestamptz not null, by_id uuid, at timestamptz not null default now(),
  primary key (lecture_id, student_id));
alter table public.assignment_ext enable row level security;
create policy ae_read on public.assignment_ext for select to authenticated using (private.can_see_student(student_id));
revoke insert, update, delete on public.assignment_ext from anon, authenticated;

create table if not exists public.assignment_notices (
  lecture_id uuid not null references public.lectures(id) on delete cascade,
  student_id uuid not null references public.students(id) on delete cascade,
  kind text not null check (kind in ('remind', 'missed')), at timestamptz not null default now(),
  primary key (lecture_id, student_id, kind));
alter table public.assignment_notices enable row level security;
revoke all on public.assignment_notices from anon, authenticated;

-- a student's own deadline: the later of the assignment's and any extra time they were given
create or replace function private.a_due(p_lecture uuid, p_student uuid) returns timestamptz
language sql stable security definer set search_path = '' as $$
  select case when l.due_at is null then null else greatest(l.due_at, (select e.due_at from public.assignment_ext e where e.lecture_id = l.id and e.student_id = p_student)) end
  from public.lectures l where l.id = p_lecture
$$;
revoke execute on function private.a_due(uuid, uuid) from public, anon, authenticated;

-- late is judged against the student's own deadline
select private.patch_fn('public.submission_guard()'::regprocedure,
  E'      if v_as.due_at is not null and now() > v_as.due_at then\n',
  E'      if v_as.due_at is not null and now() > private.a_due(v_as.id, new.student_id) then\n');

-- everyone gets more time: the new date, and (if asked) a notification to everyone who hasn't sent it
create or replace function public.assignment_extend(p_lecture uuid, p_due timestamptz, p_notify boolean default true) returns jsonb
language plpgsql security definer set search_path = '' as $$
declare v_l public.lectures; n int := 0; r record;
begin
  if not private.is_admin() then return jsonb_build_object('ok', false, 'reason', 'not_allowed'); end if;
  select * into v_l from public.lectures where id = p_lecture and kind = 'assignment';
  if v_l.id is null then return jsonb_build_object('ok', false, 'reason', 'gone'); end if;
  if p_due is null or p_due < now() - interval '1 day' then return jsonb_build_object('ok', false, 'reason', 'date'); end if;
  update public.lectures set due_at = p_due where id = v_l.id;
  -- reminders and missed notices can go again for the new date
  delete from public.assignment_notices where lecture_id = v_l.id;
  if p_notify and v_l.published and p_due > now() then
    for r in select st.id from public.students st join public.profiles p on p.id = st.id and p.status = 'active' and p.role = 'student'
             where st.syllabus = any (v_l.courses) and not exists (select 1 from public.submissions s where s.lecture_id = v_l.id and s.student_id = st.id) loop
      perform public.notify(r.id, 'lecture', 'More time: ' || v_l.title,
        'Now due ' || to_char(private.a_due(v_l.id, r.id) at time zone 'Asia/Karachi', 'Dy DD Mon, HH12:MI am') || '. Do it, photograph it and send it from the AI checker.', '/portal#assignments');
      n := n + 1;
    end loop;
  end if;
  insert into public.activity_log (actor_id, actor_role, action, entity, entity_id, detail)
  values (auth.uid(), private.my_role(), 'assignment.extend', 'lectures', v_l.id::text, jsonb_build_object('from', v_l.due_at, 'to', p_due, 'told', n));
  return jsonb_build_object('ok', true, 'due', p_due, 'told', n);
end $$;
revoke execute on function public.assignment_extend(uuid, timestamptz, boolean) from public, anon;
grant execute on function public.assignment_extend(uuid, timestamptz, boolean) to authenticated;

-- one student gets more time (Sir, or the TA of that student's campus); null takes the extra time away
create or replace function public.assignment_extend_student(p_lecture uuid, p_student uuid, p_due timestamptz) returns jsonb
language plpgsql security definer set search_path = '' as $$
declare v_l public.lectures; v_ok boolean;
begin
  select * into v_l from public.lectures where id = p_lecture and kind = 'assignment';
  if v_l.id is null then return jsonb_build_object('ok', false, 'reason', 'gone'); end if;
  v_ok := private.is_admin() or (private.is_assistant() and exists (select 1 from public.students st where st.id = p_student and st.campus_id in (select private.my_campus_ids())));
  if not v_ok then return jsonb_build_object('ok', false, 'reason', 'not_allowed'); end if;
  if exists (select 1 from public.submissions s where s.lecture_id = p_lecture and s.student_id = p_student) then return jsonb_build_object('ok', false, 'reason', 'sent'); end if;
  if p_due is null then
    delete from public.assignment_ext where lecture_id = p_lecture and student_id = p_student;
  else
    if p_due < now() then return jsonb_build_object('ok', false, 'reason', 'date'); end if;
    insert into public.assignment_ext (lecture_id, student_id, due_at, by_id) values (p_lecture, p_student, p_due, auth.uid())
      on conflict (lecture_id, student_id) do update set due_at = excluded.due_at, by_id = excluded.by_id, at = now();
    delete from public.assignment_notices where lecture_id = p_lecture and student_id = p_student;
    perform public.notify(p_student, 'lecture', 'More time: ' || v_l.title,
      'You can now send it until ' || to_char(p_due at time zone 'Asia/Karachi', 'Dy DD Mon, HH12:MI am') || '.', '/portal#assignments');
  end if;
  insert into public.activity_log (actor_id, actor_role, action, entity, entity_id, detail)
  values (auth.uid(), private.my_role(), 'assignment.extend_student', 'students', p_student::text, jsonb_build_object('lecture', v_l.title, 'to', p_due));
  return jsonb_build_object('ok', true, 'due', p_due);
end $$;
revoke execute on function public.assignment_extend_student(uuid, uuid, timestamptz) from public, anon;
grant execute on function public.assignment_extend_student(uuid, uuid, timestamptz) to authenticated;

-- every 15 minutes: a reminder a day before, and a missed notice (student and parents) once it's past due
create or replace function private.assignment_tick() returns integer
language plpgsql security definer set search_path = '' as $$
declare r record; p record; n int := 0; v_first text;
begin
  for r in
    select l.id lid, l.title, st.id sid, pr.full_name, private.a_due(l.id, st.id) due
      from public.lectures l
      join public.students st on st.syllabus = any (l.courses)
      join public.profiles pr on pr.id = st.id and pr.status = 'active' and pr.role = 'student'
     where l.kind = 'assignment' and l.published and l.due_at is not null and l.created_at < now() - interval '1 hour'
       and l.due_at > now() - interval '30 days'
       and not exists (select 1 from public.submissions s where s.lecture_id = l.id and s.student_id = st.id) loop
    if r.due > now() and r.due <= now() + interval '24 hours'
       and not exists (select 1 from public.assignment_notices x where x.lecture_id = r.lid and x.student_id = r.sid and x.kind = 'remind') then
      insert into public.assignment_notices (lecture_id, student_id, kind) values (r.lid, r.sid, 'remind');
      perform public.notify(r.sid, 'lecture', 'Due soon: ' || r.title,
        'Due ' || to_char(r.due at time zone 'Asia/Karachi', 'Dy DD Mon, HH12:MI am') || '. Photograph your work and send it from the AI checker.', '/portal#assignments');
      n := n + 1;
    elsif r.due <= now()
       and not exists (select 1 from public.assignment_notices x where x.lecture_id = r.lid and x.student_id = r.sid and x.kind = 'missed') then
      insert into public.assignment_notices (lecture_id, student_id, kind) values (r.lid, r.sid, 'missed');
      perform public.notify(r.sid, 'lecture', 'Missed: ' || r.title,
        'It was due ' || to_char(r.due at time zone 'Asia/Karachi', 'Dy DD Mon, HH12:MI am') || ' and you haven''t sent it. Your parents have been told too.', '/portal#assignments');
      v_first := split_part(r.full_name, ' ', 1);
      for p in select l.parent_id from public.parent_links l join public.profiles pp on pp.id = l.parent_id and pp.status = 'active' where l.student_id = r.sid loop
        perform public.notify(p.parent_id, 'assignment', v_first || ' didn''t send an assignment',
          r.title || ' was due ' || to_char(r.due at time zone 'Asia/Karachi', 'Dy DD Mon, HH12:MI am') || '. Please remind ' || v_first || ' to do it and send it.', '/parent');
      end loop;
      n := n + 1;
    end if;
  end loop;
  return n;
end $$;
revoke execute on function private.assignment_tick() from public, anon, authenticated;
select cron.schedule('assignment-tick', '*/15 * * * *', 'select private.assignment_tick()');

-- the parents' progress report: an Assignments part for the assignments due (or set, if no due date) in that period
select private.patch_fn('private.report_build(uuid,date,date)'::regprocedure,
  E'    ''comment'', (select teacher_comment',
  E'    ''assignments'', (select jsonb_build_object(''set'', count(*), ''sent'', count(s.id), ''late'', count(s.id) filter (where s.late),\n'
  || E'        ''missed'', count(*) filter (where s.id is null and l.due_at is not null and private.a_due(l.id, p_student) < least(t1, now())),\n'
  || E'        ''avg'', round(avg(s.final_marks / nullif(s.max_marks, 0) * 100) filter (where s.status = ''approved'' and not s.held)),\n'
  || E'        ''list'', coalesce(jsonb_agg(jsonb_build_object(''title'', l.title, ''due'', l.due_at, ''sent'', s.id is not null, ''late'', coalesce(s.late, false),\n'
  || E'          ''missed'', s.id is null and l.due_at is not null and private.a_due(l.id, p_student) < least(t1, now()),\n'
  || E'          ''pct'', case when s.status = ''approved'' and not s.held then round(s.final_marks / nullif(s.max_marks, 0) * 100) end) order by coalesce(l.due_at, l.created_at)), ''[]''))\n'
  || E'      from public.lectures l left join public.submissions s on s.lecture_id = l.id and s.student_id = p_student\n'
  || E'      where l.kind = ''assignment'' and l.published and (select st.syllabus from public.students st where st.id = p_student) = any (l.courses)\n'
  || E'        and coalesce(l.due_at, l.created_at) >= t0 and coalesce(l.due_at, l.created_at) < t1),\n'
  || E'    ''comment'', (select teacher_comment');

-- the student's own deadline everywhere they see it, and 'missed' in the reports
create or replace function public.my_lessons() returns jsonb
language sql stable security definer set search_path = '' as $$
  select coalesce(jsonb_agg(jsonb_build_object('id', l.id, 'topic', l.topic, 'title', l.title, 'minutes', l.minutes, 'sort', l.sort,
      'kind', l.kind, 'notes', jsonb_array_length(l.notes), 'classwork', l.classwork is not null,
      'watched', exists (select 1 from public.lecture_views v where v.lecture_id = l.id and v.student_id = auth.uid()), 'at', l.created_at,
      'stars', f.stars, 'remark', f.remark,
      'due', case when l.due_at is null then null else greatest(l.due_at, (select e.due_at from public.assignment_ext e where e.lecture_id = l.id and e.student_id = auth.uid())) end, 'late_ok', l.late_ok, 'max', l.cw_max,
      'a', case when l.kind = 'assignment' then private.a_state(s) end,
      'marks', case when l.kind = 'assignment' and private.a_state(s) = 'marked' then s.final_marks end, 'late', s.late)
    order by l.topic, l.sort, l.title), '[]'::jsonb)
  from public.lectures l
  left join public.lecture_feedback f on f.lecture_id = l.id and f.student_id = auth.uid()
  left join public.submissions s on s.lecture_id = l.id and s.student_id = auth.uid()
  where l.published and private.my_role() = 'student'
    and (select st.syllabus from public.students st where st.id = auth.uid()) = any (l.courses)
$$;


create or replace function public.lecture_extras(p_lecture uuid) returns jsonb
language plpgsql security definer set search_path = '' as $$
declare v_l public.lectures; v_p public.profiles; v_syl text; v_s public.submissions; v_due timestamptz;
begin
  select * into v_p from public.profiles where id = auth.uid();
  if v_p.id is null then return jsonb_build_object('ok', false, 'reason', 'no_student'); end if;
  if v_p.status <> 'active' then return jsonb_build_object('ok', false, 'reason', 'paused'); end if;
  select * into v_l from public.lectures where id = p_lecture;
  if v_l.id is null or (not v_l.published and not private.is_admin()) then return jsonb_build_object('ok', false, 'reason', 'no_lecture'); end if;
  if v_p.role = 'student' then
    select s.syllabus into v_syl from public.students s where s.id = v_p.id;
    if v_syl is null or not (v_syl = any (v_l.courses)) then return jsonb_build_object('ok', false, 'reason', 'wrong_syllabus'); end if;
    if v_l.kind in ('notes', 'assignment') then
      insert into public.lecture_views (student_id, lecture_id) values (v_p.id, v_l.id)
        on conflict (student_id, lecture_id) do update set opens = public.lecture_views.opens + 1, last_at = now();
    end if;
    select * into v_s from public.submissions s where s.lecture_id = v_l.id and s.student_id = v_p.id;
    v_due := case when v_l.due_at is null then null else greatest(v_l.due_at, (select e.due_at from public.assignment_ext e where e.lecture_id = v_l.id and e.student_id = v_p.id)) end;
  elsif not (private.is_admin() or private.is_assistant()) then
    return jsonb_build_object('ok', false, 'reason', 'no_student');
  end if;
  return jsonb_build_object('ok', true, 'id', v_l.id, 'kind', v_l.kind, 'topic', v_l.topic, 'title', v_l.title,
    'notes', v_l.notes, 'classwork', v_l.classwork, 'task', v_l.cw_task, 'max', v_l.cw_max,
    'due', coalesce(v_due, v_l.due_at), 'late_ok', v_l.late_ok, 'release', v_l.release, 'extended', coalesce(v_due > v_l.due_at, false),
    'open', v_l.kind = 'assignment' and (v_l.due_at is null or now() <= coalesce(v_due, v_l.due_at) or v_l.late_ok),
    'mine', case when v_s.id is null then null else jsonb_build_object('id', v_s.id, 'state', private.a_state(v_s), 'late', v_s.late, 'at', v_s.created_at,
      'marks', case when private.a_state(v_s) = 'marked' then v_s.final_marks end, 'max', v_s.max_marks) end);
end $$;


create or replace function public.assignment_student(p_student uuid default null) returns jsonb
language plpgsql stable security definer set search_path = '' as $$
declare v_id uuid := coalesce(p_student, auth.uid()); v_syl text; v_p record;
begin
  if v_id is null or not private.can_see_student(v_id) then return jsonb_build_object('ok', false, 'reason', 'not_allowed'); end if;
  select st.syllabus, pr.full_name, pr.login_id, c.name campus into v_p
    from public.students st join public.profiles pr on pr.id = st.id left join public.campuses c on c.id = st.campus_id where st.id = v_id;
  if v_p.syllabus is null then return jsonb_build_object('ok', false, 'reason', 'no_student'); end if;
  return jsonb_build_object('ok', true, 'id', v_id, 'name', v_p.full_name, 'login_id', v_p.login_id, 'campus', v_p.campus,
    'list', coalesce((select jsonb_agg(jsonb_build_object('id', l.id, 'title', l.title, 'topic', l.topic, 'due', case when l.due_at is null then null else greatest(l.due_at, (select e.due_at from public.assignment_ext e where e.lecture_id = l.id and e.student_id = v_id)) end, 'max', l.cw_max, 'at', l.created_at,
        'missed', s.id is null and l.due_at is not null and greatest(l.due_at, (select e.due_at from public.assignment_ext e where e.lecture_id = l.id and e.student_id = v_id)) < now(),
        'state', private.a_state(s), 'late', coalesce(s.late, false), 'sent_at', s.created_at,
        'marks', case when private.a_state(s) = 'marked' then s.final_marks end,
        'pct', case when private.a_state(s) = 'marked' then round(s.final_marks / nullif(s.max_marks, 0) * 100) end,
        'class_pct', (select round(avg(x.final_marks / nullif(x.max_marks, 0) * 100)) from public.submissions x
                       where x.lecture_id = l.id and x.status = 'approved' and not x.held))
      order by l.sort, l.created_at)
      from public.lectures l left join public.submissions s on s.lecture_id = l.id and s.student_id = v_id
      where l.kind = 'assignment' and l.published and v_p.syllabus = any (l.courses)), '[]'::jsonb));
end $$;
revoke execute on function public.assignment_student(uuid) from public, anon;
grant execute on function public.assignment_student(uuid) to authenticated;


create or replace function public.assignments_report(p_lecture uuid default null, p_campus uuid default null) returns jsonb
language plpgsql stable security definer set search_path = '' as $$
declare v_admin boolean := private.is_admin(); v_ta boolean := private.is_assistant(); v_l public.lectures;
begin
  if not (v_admin or v_ta) then return jsonb_build_object('ok', false, 'reason', 'not_allowed'); end if;
  if p_lecture is null then
    return jsonb_build_object('ok', true, 'admin', v_admin, 'list', coalesce((
      with sc as (select st.id, st.syllabus, st.campus_id from public.students st join public.profiles p on p.id = st.id and p.role = 'student' and p.status = 'active'
                   where (v_admin or st.campus_id in (select private.my_campus_ids())) and (p_campus is null or st.campus_id = p_campus))
      select jsonb_agg(jsonb_build_object('id', l.id, 'title', l.title, 'topic', l.topic, 'courses', to_jsonb(l.courses), 'due', l.due_at, 'late_ok', l.late_ok,
          'release', l.release, 'model', l.a_model, 'max', l.cw_max, 'published', l.published, 'at', l.created_at,
          'students', (select count(*) from sc where sc.syllabus = any (l.courses)),
          'sent', (select count(*) from public.submissions s join sc on sc.id = s.student_id where s.lecture_id = l.id),
          'late', (select count(*) from public.submissions s join sc on sc.id = s.student_id where s.lecture_id = l.id and s.late),
          'missed', case when l.due_at is null then 0 else (select count(*) from sc where sc.syllabus = any (l.courses) and greatest(l.due_at, (select e.due_at from public.assignment_ext e where e.lecture_id = l.id and e.student_id = sc.id)) < now()
                     and not exists (select 1 from public.submissions s where s.lecture_id = l.id and s.student_id = sc.id)) end,
          'checking', (select count(*) from public.submissions s join sc on sc.id = s.student_id where s.lecture_id = l.id and s.status = 'marking'),
          'waiting', (select count(*) from public.submissions s join sc on sc.id = s.student_id where s.lecture_id = l.id and s.status in ('ai_done', 'pending_review')),
          'marked', (select count(*) from public.submissions s join sc on sc.id = s.student_id where s.lecture_id = l.id and s.status = 'approved' and not s.held),
          'avg', (select round(avg(s.final_marks / nullif(s.max_marks, 0) * 100)) from public.submissions s join sc on sc.id = s.student_id
                   where s.lecture_id = l.id and s.status = 'approved' and not s.held),
          'cost_rs', case when v_admin then (select round(coalesce(sum(u.cost_rs), 0), 1) from public.ai_usage u join public.submissions s on s.id = u.submission_id
                   where s.lecture_id = l.id and (u.ok or u.pending)) end)
        order by l.sort desc, l.created_at desc)
      from public.lectures l where l.kind = 'assignment'), '[]'::jsonb),
      'campuses', coalesce((select jsonb_agg(x order by x->>'campus') from (
        select jsonb_build_object('id', c.id, 'campus', c.name,
          'students', count(distinct st.id),
          'sent', count(s.id), 'marked', count(s.id) filter (where s.status = 'approved' and not s.held),
          'due', (select count(*) from public.lectures l join public.students st2 on st2.syllabus = any (l.courses) and st2.campus_id = c.id
                   join public.profiles p2 on p2.id = st2.id and p2.status = 'active' and p2.role = 'student'
                   where l.kind = 'assignment' and l.published),
          'avg', round(avg(s.final_marks / nullif(s.max_marks, 0) * 100) filter (where s.status = 'approved' and not s.held))) x
        from public.campuses c join public.students st on st.campus_id = c.id
        join public.profiles p on p.id = st.id and p.status = 'active' and p.role = 'student'
        left join public.submissions s on s.student_id = st.id and s.lecture_id is not null
        where (v_admin or c.id in (select private.my_campus_ids())) and (p_campus is null or c.id = p_campus)
        group by c.id, c.name) z), '[]'::jsonb));
  end if;
  select * into v_l from public.lectures where id = p_lecture and kind = 'assignment';
  if v_l.id is null then return jsonb_build_object('ok', false, 'reason', 'gone'); end if;
  return jsonb_build_object('ok', true, 'admin', v_admin, 'id', v_l.id, 'title', v_l.title, 'due', v_l.due_at, 'max', v_l.cw_max, 'release', v_l.release,
    'rows', coalesce((select jsonb_agg(jsonb_build_object('student_id', st.id, 'name', p.full_name, 'login_id', p.login_id, 'campus_id', st.campus_id, 'campus', c.name,
        'state', case when s.id is null and v_l.due_at is not null and greatest(v_l.due_at, x.due_at) < now() then 'missed' else private.a_state(s) end, 'sub_id', s.id, 'ext', x.due_at, 'late', coalesce(s.late, false), 'sent_at', s.created_at,
        'marks', coalesce(case when s.status = 'approved' then s.final_marks end, s.ai_marks), 'final', s.status = 'approved' and not s.held,
        'pct', round(coalesce(case when s.status = 'approved' then s.final_marks end, s.ai_marks) / nullif(s.max_marks, 0) * 100))
      order by c.name, (s.id is null), coalesce(case when s.status = 'approved' then s.final_marks end, s.ai_marks) desc nulls last, p.full_name)
      from public.students st join public.profiles p on p.id = st.id and p.role = 'student' and p.status = 'active'
      left join public.campuses c on c.id = st.campus_id
      left join public.submissions s on s.student_id = st.id and s.lecture_id = v_l.id
      left join public.assignment_ext x on x.student_id = st.id and x.lecture_id = v_l.id
      where st.syllabus = any (v_l.courses) and (v_admin or st.campus_id in (select private.my_campus_ids())) and (p_campus is null or st.campus_id = p_campus)), '[]'::jsonb));
end $$;
revoke execute on function public.assignments_report(uuid, uuid) from public, anon;
grant execute on function public.assignments_report(uuid, uuid) to authenticated;
