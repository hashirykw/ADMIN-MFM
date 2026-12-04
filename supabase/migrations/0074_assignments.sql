-- Assignments: a third kind of lesson. Sir uploads the assignment (PDF / photos) with its question and marks,
-- sets a due date, whether late answers are accepted, whether marks go straight to students or wait for him,
-- and which AI checks it. Students photograph their work and send it from the AI checker. Each assignment is
-- ONE extra check per student (it doesn't use their monthly practice checks); it is paid from the student's own
-- money for the month, and if that has run out it is still checked, with the standard model, so everyone gets marks.
-- Answers go in the next half-price practice batch (every 2 hours).

-- ---------------------------------------------------------------- lectures
alter table public.lectures add column if not exists due_at timestamptz;
alter table public.lectures add column if not exists late_ok boolean not null default true;
alter table public.lectures add column if not exists release text not null default 'direct';
alter table public.lectures add column if not exists a_model text not null default 'careful';
alter table public.lectures drop constraint if exists lectures_a_ok;
alter table public.lectures add constraint lectures_a_ok check (release in ('direct', 'sir') and a_model in ('standard', 'careful'));
alter table public.lectures drop constraint if exists lectures_kind_ok;
alter table public.lectures add constraint lectures_kind_ok check (kind in ('video', 'notes', 'assignment') and (kind <> 'video' or youtube_id is not null)
  and (kind <> 'assignment' or (classwork is not null and cw_max is not null))
  and jsonb_typeof(notes) = 'array' and jsonb_array_length(notes) <= 30 and (classwork is null or length(classwork) <= 6000)
  and (cw_max is null or (cw_max >= 1 and cw_max <= 100)));

-- ---------------------------------------------------------------- submissions
alter table public.submissions add column if not exists lecture_id uuid references public.lectures(id) on delete set null;
alter table public.submissions add column if not exists late boolean not null default false;
create unique index if not exists submissions_one_per_assignment on public.submissions (student_id, lecture_id) where lecture_id is not null;
create index if not exists submissions_lecture on public.submissions (lecture_id) where lecture_id is not null;

-- the guard: an assignment answer is checked once, in the next batch, from the student's money
select private.patch_fn('public.submission_guard()'::regprocedure, 'declare v_budget numeric; v_human boolean; v_mk record;', 'declare v_budget numeric; v_human boolean; v_mk record; v_as record;');
select private.patch_fn('public.submission_guard()'::regprocedure, 'new.unchecked_why := null; new.assigned_to := null; new.assigned_at := null;',
  'new.unchecked_why := null; new.assigned_to := null; new.assigned_at := null; new.late := false;');
select private.patch_fn('public.submission_guard()'::regprocedure, E'    if new.question is null and not new.question_in_pages then\n',
  E'    if new.lecture_id is not null then\n'
  || E'      select * into v_as from public.lectures l where l.id = new.lecture_id;\n'
  || E'      if v_as.id is null or v_as.kind <> ''assignment'' or not v_as.published or new.syllabus is null or not (new.syllabus = any (v_as.courses)) then\n'
  || E'        raise exception ''assignment_gone'' using errcode = ''P0001'', hint = ''This assignment isn''''t open for you.'';\n'
  || E'      end if;\n'
  || E'      if v_as.due_at is not null and now() > v_as.due_at then\n'
  || E'        if not v_as.late_ok then raise exception ''assignment_closed'' using errcode = ''P0001'', hint = ''The due date for this assignment has passed.''; end if;\n'
  || E'        new.late := true;\n'
  || E'      end if;\n'
  || E'      if exists (select 1 from public.submissions s where s.student_id = new.student_id and s.lecture_id = new.lecture_id) then\n'
  || E'        raise exception ''assignment_done'' using errcode = ''P0001'', hint = ''You have already sent this assignment.'';\n'
  || E'      end if;\n'
  || E'      if coalesce(array_length(new.image_paths, 1), 0) > 20 then raise exception ''too_many_pages'' using errcode = ''P0001''; end if;\n'
  || E'      new.mode := ''practice''; new.task := coalesce(v_as.cw_task, new.task); new.max_marks := v_as.cw_max;\n'
  || E'      new.paper := left(''Assignment · '' || v_as.title, 160); new.question := v_as.classwork; new.question_in_pages := false;\n'
  || E'      new.question_no := left(''Assignment'', 40); new.mock_id := null; new.to_sir := false; new.ai_counted := false;\n'
  || E'      if private.ai_setting(''ai_marking'', ''off'') = ''on'' then\n'
  || E'        new.status := ''marking''; new.batch_state := ''queued''; new.sir_want := v_as.a_model;\n'
  || E'      else\n'
  || E'        new.status := ''pending_review'';\n'
  || E'      end if;\n'
  || E'      return new;\n'
  || E'    end if;\n'
  || E'    if new.question is null and not new.question_in_pages then\n');
select private.patch_fn('public.submission_guard()'::regprocedure,
  'new.question := old.question; new.question_in_pages := old.question_in_pages; new.task := old.task;',
  'new.question := old.question; new.question_in_pages := old.question_in_pages; new.task := old.task; new.lecture_id := old.lecture_id; new.late := old.late;');
-- "wait for Sir": the AI's marks stay with Sir / the campus TA until approved
select private.patch_fn('public.submission_guard()'::regprocedure, E'    if v_human then\n',
  E'    if not v_human and old.status = ''marking'' and new.status = ''approved'' and new.lecture_id is not null\n'
  || E'       and exists (select 1 from public.lectures l where l.id = new.lecture_id and l.release = ''sir'') then\n'
  || E'      new.status := ''ai_done''; new.final_marks := null;\n'
  || E'    end if;\n'
  || E'    if v_human then\n');

-- money: an assignment may use all of the student's money left (nothing kept back for their other checks), and if
-- even that isn't enough it is still checked with the cheapest model on the list
select private.patch_fn('public.ai_reserve(uuid,text,jsonb)'::regprocedure, E'  v_cap    := private.ai_setting(''ai_budget_rs'', ''0'')::numeric;\n',
  E'  if s.lecture_id is not null then v_room := v_budget - v_spent; end if;\n  v_cap    := private.ai_setting(''ai_budget_rs'', ''0'')::numeric;\n');
select private.patch_fn('public.ai_reserve(uuid,text,jsonb)'::regprocedure, '(v_cap = 0 or v_total + v_w <= v_cap)', '(v_cap = 0 or v_total + v_w <= v_cap or s.lecture_id is not null)');
select private.patch_fn('public.ai_reserve(uuid,text,jsonb)'::regprocedure,
  E'  return jsonb_build_object(''ok'', false, ''reason'', ''student_budget'', ''room'', round(v_room, 2));\n',
  E'  if s.lecture_id is not null then\n'
  || E'    select x.value into o from jsonb_array_elements(coalesce(p_options, ''[]'')) with ordinality x(value, n) order by x.n desc limit 1;\n'
  || E'    if o is not null then\n'
  || E'      insert into public.ai_usage (submission_id, student_id, model, task, cost_rs, ok, pending, note)\n'
  || E'      values (s.id, s.student_id, left(o ->> ''model'', 60), left(p_task, 30), (o ->> ''worst'')::numeric, true, true, ''booked · assignment over budget'')\n'
  || E'      returning id into v_id;\n'
  || E'      return jsonb_build_object(''ok'', true, ''id'', v_id, ''model'', o ->> ''model'', ''max_out'', (o ->> ''max_out'')::int, ''room'', round(v_room, 2), ''over'', true);\n'
  || E'    end if;\n'
  || E'  end if;\n'
  || E'  return jsonb_build_object(''ok'', false, ''reason'', ''student_budget'', ''room'', round(v_room, 2));\n');

-- ---------------------------------------------------------------- notifications
create or replace function public.lecture_new() returns trigger
language plpgsql security definer set search_path = '' as $$
declare r record; v_t text;
begin
  if coalesce(current_setting('xa.quiet', true), '') = '1' then return null; end if;
  if new.published and (tg_op = 'INSERT' or not old.published) then
    v_t := case when new.kind = 'assignment' then 'New assignment: ' when new.kind = 'notes' then 'New class notes: ' else 'New lecture: ' end || new.title;
    for r in select st.id from public.students st join public.profiles p on p.id = st.id and p.status = 'active'
             where st.syllabus = any (new.courses) loop
      perform public.notify(r.id, 'lecture', v_t,
        case when new.kind = 'assignment' then 'Out of ' || trim(to_char(new.cw_max, 'FM999')) ||
               coalesce(' · due ' || to_char(new.due_at at time zone 'Asia/Karachi', 'Dy DD Mon, HH12:MI am'), '') || '. Do it, photograph it and send it from the AI checker.'
             else new.topic end,
        case when new.kind = 'assignment' then '/portal#assignments' else '/portal#lectures' end);
    end loop;
  end if;
  return null;
end $$;
revoke execute on function public.lecture_new() from public, anon, authenticated;

-- ---------------------------------------------------------------- the student's side
create or replace function private.a_state(s public.submissions) returns text
language sql immutable set search_path = '' as $$
  select case when s.id is null then 'todo'
              when s.status = 'approved' and not coalesce(s.held, false) then 'marked'
              when s.status = 'returned' then 'returned'
              when s.status = 'marking' then 'checking'
              when s.status = 'incomplete' then 'incomplete'
              else 'waiting' end
$$;

create or replace function public.my_lessons() returns jsonb
language sql stable security definer set search_path = '' as $$
  select coalesce(jsonb_agg(jsonb_build_object('id', l.id, 'topic', l.topic, 'title', l.title, 'minutes', l.minutes, 'sort', l.sort,
      'kind', l.kind, 'notes', jsonb_array_length(l.notes), 'classwork', l.classwork is not null,
      'watched', exists (select 1 from public.lecture_views v where v.lecture_id = l.id and v.student_id = auth.uid()), 'at', l.created_at,
      'stars', f.stars, 'remark', f.remark,
      'due', l.due_at, 'late_ok', l.late_ok, 'max', l.cw_max,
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
declare v_l public.lectures; v_p public.profiles; v_syl text; v_s public.submissions;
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
  elsif not (private.is_admin() or private.is_assistant()) then
    return jsonb_build_object('ok', false, 'reason', 'no_student');
  end if;
  return jsonb_build_object('ok', true, 'id', v_l.id, 'kind', v_l.kind, 'topic', v_l.topic, 'title', v_l.title,
    'notes', v_l.notes, 'classwork', v_l.classwork, 'task', v_l.cw_task, 'max', v_l.cw_max,
    'due', v_l.due_at, 'late_ok', v_l.late_ok, 'release', v_l.release,
    'open', v_l.kind = 'assignment' and (v_l.due_at is null or now() <= v_l.due_at or v_l.late_ok),
    'mine', case when v_s.id is null then null else jsonb_build_object('id', v_s.id, 'state', private.a_state(v_s), 'late', v_s.late, 'at', v_s.created_at,
      'marks', case when private.a_state(v_s) = 'marked' then v_s.final_marks end, 'max', v_s.max_marks) end);
end $$;

-- ---------------------------------------------------------------- reports
-- who may see a student's results: private.can_see_student (Sir, the campus TA, the student, a linked parent)

-- every assignment of one student, with the class average beside each (students, parents, TAs, Sir)
create or replace function public.assignment_student(p_student uuid default null) returns jsonb
language plpgsql stable security definer set search_path = '' as $$
declare v_id uuid := coalesce(p_student, auth.uid()); v_syl text; v_p record;
begin
  if v_id is null or not private.can_see_student(v_id) then return jsonb_build_object('ok', false, 'reason', 'not_allowed'); end if;
  select st.syllabus, pr.full_name, pr.login_id, c.name campus into v_p
    from public.students st join public.profiles pr on pr.id = st.id left join public.campuses c on c.id = st.campus_id where st.id = v_id;
  if v_p.syllabus is null then return jsonb_build_object('ok', false, 'reason', 'no_student'); end if;
  return jsonb_build_object('ok', true, 'id', v_id, 'name', v_p.full_name, 'login_id', v_p.login_id, 'campus', v_p.campus,
    'list', coalesce((select jsonb_agg(jsonb_build_object('id', l.id, 'title', l.title, 'topic', l.topic, 'due', l.due_at, 'max', l.cw_max, 'at', l.created_at,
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

-- Sir and TAs: every assignment with how many sent, are waiting, are marked and the average,
-- broken down by campus; or one assignment with every student on its courses (a TA sees only their campuses)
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
        'state', private.a_state(s), 'sub_id', s.id, 'late', coalesce(s.late, false), 'sent_at', s.created_at,
        'marks', coalesce(case when s.status = 'approved' then s.final_marks end, s.ai_marks), 'final', s.status = 'approved' and not s.held,
        'pct', round(coalesce(case when s.status = 'approved' then s.final_marks end, s.ai_marks) / nullif(s.max_marks, 0) * 100))
      order by c.name, (s.id is null), coalesce(case when s.status = 'approved' then s.final_marks end, s.ai_marks) desc nulls last, p.full_name)
      from public.students st join public.profiles p on p.id = st.id and p.role = 'student' and p.status = 'active'
      left join public.campuses c on c.id = st.campus_id
      left join public.submissions s on s.student_id = st.id and s.lecture_id = v_l.id
      where st.syllabus = any (v_l.courses) and (v_admin or st.campus_id in (select private.my_campus_ids())) and (p_campus is null or st.campus_id = p_campus)), '[]'::jsonb));
end $$;
revoke execute on function public.assignments_report(uuid, uuid) from public, anon;
grant execute on function public.assignments_report(uuid, uuid) to authenticated;
