-- =====================================================================================
-- 0055 · Held results stay out of rankings and progress until they're released
-- Written back on 26 Nov 2026 from the live database, where this was applied without being saved in the
-- repo (found with supabase/checks/live_vs_repo.sql). Copied exactly from live; already applied there,
-- and running it again changes nothing.
--   student_avgs      a held test (approved, not yet released) doesn't count in a student's average or position
--   student_progress  the same for the progress page; held tests show under "waiting"; each result carries its task
-- =====================================================================================

CREATE OR REPLACE FUNCTION private.student_avgs(p_until timestamp with time zone DEFAULT NULL::timestamp with time zone)
 RETURNS TABLE(student_id uuid, campus_id uuid, avg50 numeric)
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
  select s.student_id, st.campus_id, avg(s.final_marks / nullif(coalesce(s.max_marks, s.ai_max, 50), 0) * 50)
  from public.submissions s join public.students st on st.id = s.student_id
  join public.profiles p on p.id = s.student_id and p.status = 'active'
  where s.status = 'approved' and s.mode = 'test' and s.final_marks is not null and not s.held
    and (p_until is null or s.reviewed_at <= p_until)
  group by s.student_id, st.campus_id
$function$;

CREATE OR REPLACE FUNCTION public.student_progress(p_student uuid DEFAULT NULL::uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare sid uuid := coalesce(p_student, auth.uid()); v jsonb; v_me numeric; v_pos int; v_cpos int; v_campus uuid; v_hist jsonb := '[]'; r record; v_board jsonb := null;
begin
  if not private.can_see_student(sid) then return jsonb_build_object('ok', false); end if;
  select st.campus_id into v_campus from public.students st where st.id = sid;
  select a.avg50 into v_me from private.student_avgs() a where a.student_id = sid;
  if v_me is not null then
    select 1 + count(*) into v_pos  from private.student_avgs() a where a.avg50 > v_me;
    select 1 + count(*) into v_cpos from private.student_avgs() a where a.avg50 > v_me and a.campus_id is not distinct from v_campus;
    for r in select s.reviewed_at from public.submissions s
             where s.student_id = sid and s.status = 'approved' and s.mode = 'test' and s.final_marks is not null and not s.held order by s.reviewed_at loop
      v_hist := v_hist || to_jsonb((select 1 + count(*) from private.student_avgs(r.reviewed_at) a
                                    where a.avg50 > (select b.avg50 from private.student_avgs(r.reviewed_at) b where b.student_id = sid)));
    end loop;
  end if;
  if sid = auth.uid() then
    select jsonb_agg(jsonb_build_object('me', a.student_id = sid, 'name',
             case when st.board_hidden and a.student_id <> sid then 'Hidden student'
                  else split_part(p.full_name, ' ', 1) || coalesce(' ' || left(nullif(split_part(p.full_name, ' ', 2), ''), 1) || '.', '') end,
             'campus', c.name, 'campus_id', a.campus_id, 'avg', round(a.avg50 * 2, 1)) order by a.avg50 desc)
      into v_board
    from private.student_avgs() a join public.profiles p on p.id = a.student_id
    join public.students st on st.id = a.student_id left join public.campuses c on c.id = a.campus_id;
  end if;
  select jsonb_build_object('ok', true,
    'id', p.login_id, 'name', p.full_name, 'phone', p.phone, 'syllabus', st.syllabus, 'session', st.exam_session,
    'campus', c.name, 'campus_id', st.campus_id, 'campus_kind', c.kind, 'joined', st.joined_at,
    'max_devices', st.max_devices, 'devices', (select count(*) from public.student_devices d where d.student_id = sid),
    'board_hidden', st.board_hidden,
    'avg', round(v_me * 2, 1), 'position', v_pos, 'campus_position', v_cpos, 'positions', v_hist, 'board', v_board,
    'results', coalesce((select jsonb_agg(jsonb_build_object('paper', s.paper, 'mode', s.mode, 'at', s.reviewed_at,
                 'marks50', round(s.final_marks / nullif(coalesce(s.max_marks, s.ai_max, 50), 0) * 50, 1), 'marks', s.final_marks, 'max', coalesce(s.max_marks, s.ai_max, 50),
                 'comment', s.teacher_comment, 'status', s.status, 'task', s.task) order by s.reviewed_at)
               from public.submissions s where s.student_id = sid and s.status in ('approved', 'returned') and not s.held), '[]'),
    'waiting', coalesce((select jsonb_agg(jsonb_build_object('paper', s.paper, 'mode', s.mode, 'at', s.created_at) order by s.created_at desc)
               from public.submissions s where s.student_id = sid and (s.status in ('marking', 'ai_done', 'pending_review') or s.held)), '[]'),
    'attendance', coalesce((select jsonb_agg(jsonb_build_object('d', a.class_date, 's', a.status) order by a.class_date desc)
               from (select class_date, status from public.attendance where student_id = sid order by class_date desc limit 60) a), '[]'),
    'alerts', coalesce((select jsonb_agg(x.third_absence order by x.third_absence desc) from public.absence_alerts x where x.student_id = sid), '[]'),
    'parents', case when sid = auth.uid() or private.can_manage_student(sid) then
               coalesce((select jsonb_agg(pp.login_id) from public.parent_links l join public.profiles pp on pp.id = l.parent_id where l.student_id = sid), '[]') end,
    'announcements', coalesce((select jsonb_agg(jsonb_build_object('title', n.title, 'body', n.body, 'at', n.created_at) order by n.created_at desc)
               from (select * from public.announcements an where an.campus_id is null or an.campus_id = st.campus_id order by an.created_at desc limit 8) n), '[]'))
    into v
  from public.profiles p join public.students st on st.id = p.id left join public.campuses c on c.id = st.campus_id
  where p.id = sid;
  return v;
end $function$;
