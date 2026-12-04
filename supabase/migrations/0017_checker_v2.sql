-- =====================================================================================
-- 0017 · AI checker v2
--   * students send the QUESTION with the answer, say which task / question it is and how
--     many marks it carries (the AI marks out of exactly that)
--   * up to 10 pages per answer: photos and / or PDF
--   * 'incomplete': the AI couldn't find the question (or the answer). The student gets it
--     back with the reason and the check is NOT counted; nothing goes to Sir.
--   * Sir can set "out of" when he marks by hand, so students never see "10/" with no total
--   * one total everywhere: coalesce(max_marks, ai_max, 50)
--   * answers stuck in 'marking' (function timed out) go to Sir after 12 minutes, check refunded
-- =====================================================================================

alter table public.submissions add column if not exists question text;
alter table public.submissions add column if not exists question_in_pages boolean not null default false;
alter table public.submissions add column if not exists question_no text;
alter table public.submissions add column if not exists task text;
alter table public.submissions add column if not exists max_marks numeric;
alter table public.submissions add column if not exists returned_reason text;

alter table public.submissions drop constraint if exists submissions_question_check;
alter table public.submissions add constraint submissions_question_check check (question is null or length(question) <= 6000);
alter table public.submissions drop constraint if exists submissions_question_no_check;
alter table public.submissions add constraint submissions_question_no_check check (question_no is null or length(question_no) <= 40);
alter table public.submissions drop constraint if exists submissions_task_check;
alter table public.submissions add constraint submissions_task_check check (task is null or task in
  ('short', 'summary', 'effects', 'extended', 'directed', 'narrative', 'descriptive', 'argumentative', 'esl', 'other'));
alter table public.submissions drop constraint if exists submissions_max_marks_check;
alter table public.submissions add constraint submissions_max_marks_check check (max_marks is null or (max_marks > 0 and max_marks <= 100));
alter table public.submissions drop constraint if exists submissions_returned_reason_check;
alter table public.submissions add constraint submissions_returned_reason_check check (returned_reason is null or length(returned_reason) <= 400);
alter table public.submissions drop constraint if exists submissions_status_check;
alter table public.submissions add constraint submissions_status_check check (status in
  ('marking', 'ai_done', 'pending_review', 'approved', 'returned', 'incomplete'));

-- -------------------------------------------------------------------------------- guard
create or replace function public.submission_guard()
returns trigger language plpgsql security definer set search_path = '' as $$
declare v_budget numeric;
begin
  if tg_op = 'INSERT' then
    select s.campus_id, s.syllabus into new.campus_id, new.syllabus from public.students s where s.id = new.student_id;
    new.final_marks := null; new.reviewed_by := null; new.reviewed_at := null; new.created_at := now();
    new.paper := left(new.paper, 160);
    new.ai_marks := null; new.ai_max := null; new.ai_feedback := null; new.ai_model_answer := null;
    new.ai_model := null; new.ai_cost_rs := null; new.ai_counted := false; new.teacher_comment := null;
    new.returned_reason := null;
    new.question := nullif(btrim(left(new.question, 6000)), '');
    new.question_no := nullif(btrim(left(new.question_no, 40)), '');
    new.question_in_pages := coalesce(new.question_in_pages, false) and coalesce(array_length(new.image_paths, 1), 0) > 0;
    if new.question is null and not new.question_in_pages then
      raise exception 'question_missing' using errcode = 'P0001', hint = 'Add the question, or tick that it is in your pages.';
    end if;
    if coalesce(array_length(new.image_paths, 1), 0) > 10 then
      raise exception 'too_many_pages' using errcode = 'P0001';
    end if;
    new.status := 'pending_review';
    if private.ai_setting('ai_marking', 'off') = 'on' then
      perform private.ai_sweep();
      v_budget := private.ai_setting('ai_budget_rs', '0')::numeric;
      if private.ai_used(new.student_id) >= private.ai_limit_for(new.student_id) then
        raise exception 'ai_limit' using errcode = 'P0001',
          hint = 'You have used all ' || private.ai_limit_for(new.student_id) || ' AI checks this month.';
      elsif (v_budget > 0 and private.ai_month_cost() >= v_budget)
         or private.ai_student_spent(new.student_id) >= private.ai_student_budget(new.student_id) - 1 then
        null;
      else
        new.status := 'marking'; new.ai_counted := true;
      end if;
    end if;
  else
    new.student_id := old.student_id; new.campus_id := old.campus_id; new.created_at := old.created_at;
    new.question := old.question; new.question_in_pages := old.question_in_pages; new.task := old.task;
    if auth.uid() is not null then
      new.ai_counted := old.ai_counted; new.ai_cost_rs := old.ai_cost_rs; new.ai_model := old.ai_model;
      if new.status = 'incomplete' and old.status <> 'incomplete' then new.status := old.status; end if;
    end if;
    if new.status in ('approved','returned') and old.status not in ('approved','returned') then
      new.reviewed_by := auth.uid(); new.reviewed_at := now();
    end if;
  end if;
  return new;
end $$;

-- -------------------------------------------------------------------------------- route (notifications)
create or replace function public.submission_route()
returns trigger language plpgsql security definer set search_path = '' as $$
declare v_name text; r record; v_max numeric := coalesce(new.max_marks, new.ai_max, 50);
begin
  if new.status in ('ai_done','pending_review') and old.status = 'marking' then
    perform private.announce_paper(new);
  elsif new.status = 'incomplete' and old.status <> 'incomplete' then
    perform public.notify(new.student_id, 'paper', 'Your answer needs one more thing',
      left(new.paper || ': ' || coalesce(new.returned_reason, 'Add the question and send it again.'), 300), '/ai-checker#mine');
  elsif new.status in ('approved','returned') and old.status not in ('approved','returned') then
    select p.full_name into v_name from public.profiles p where p.id = new.student_id;
    perform public.notify(new.student_id, 'paper',
      case when new.status = 'returned' then 'Your paper came back with comments'
           when new.mode = 'practice' and new.reviewed_by is null then 'Your practice answer is checked'
           else 'Your marks are ready' end,
      new.paper || coalesce(': ' || new.final_marks || '/' || v_max, ''), '/ai-checker#mine');
    if new.status = 'approved' and new.mode = 'test' then
      for r in select l.parent_id from public.parent_links l join public.profiles p on p.id = l.parent_id and p.status = 'active'
               where l.student_id = new.student_id loop
        perform public.notify(r.parent_id, 'marks', split_part(v_name, ' ', 1) || '''s marks are in',
          new.paper || coalesce(': ' || new.final_marks || '/' || v_max, ''), '/parent');
      end loop;
    end if;
    insert into public.activity_log (actor_id, actor_role, action, entity, entity_id, detail)
    values (auth.uid(), coalesce((select role from public.profiles where id = auth.uid()), 'ai'), 'paper.' || new.status, 'submission', new.id::text,
            jsonb_build_object('marks', new.final_marks, 'student', v_name, 'mode', new.mode));
  end if;
  return null;
end $$;

-- -------------------------------------------------------------------------------- the student's own checks
create or replace function public.my_checks()
returns jsonb language sql stable security definer set search_path = '' as $$
  select coalesce(jsonb_agg(x order by x->>'at' desc), '[]') from (
    select jsonb_build_object('id', s.id, 'paper', s.paper, 'mode', s.mode, 'status', s.status, 'at', s.created_at,
      'question_no', s.question_no, 'task', s.task, 'pages', coalesce(array_length(s.image_paths, 1), 0),
      'marks', case when s.status in ('approved', 'returned') then s.final_marks end,
      'max', case when s.status in ('approved', 'returned') then coalesce(s.max_marks, s.ai_max) end,
      'feedback', case when s.status in ('approved', 'returned') then s.ai_feedback end,
      'model_answer', case when s.status in ('approved', 'returned') then s.ai_model_answer end,
      'reason', case when s.status = 'incomplete' then s.returned_reason end,
      'comment', s.teacher_comment) x
    from public.submissions s
    where s.student_id = auth.uid() and private.my_role() = 'student'
    order by s.created_at desc limit 20) t
$$;

-- -------------------------------------------------------------------------------- one total everywhere
create or replace function private.student_avgs(p_until timestamptz default null)
returns table(student_id uuid, campus_id uuid, avg50 numeric) language sql stable security definer set search_path = '' as $$
  select s.student_id, st.campus_id, avg(s.final_marks / nullif(coalesce(s.max_marks, s.ai_max, 50), 0) * 50)
  from public.submissions s join public.students st on st.id = s.student_id
  join public.profiles p on p.id = s.student_id and p.status = 'active'
  where s.status = 'approved' and s.mode = 'test' and s.final_marks is not null
    and (p_until is null or s.reviewed_at <= p_until)
  group by s.student_id, st.campus_id
$$;

do $$
declare d text := pg_get_functiondef('public.student_progress'::regproc);
begin
  if position('coalesce(s.max_marks, s.ai_max, 50)' in d) = 0 then
    d := replace(d, 'coalesce(s.ai_max, 50)', 'coalesce(s.max_marks, s.ai_max, 50)');
    execute d;
  end if;
end $$;

-- -------------------------------------------------------------------------------- stuck answers
-- An answer can only sit in 'marking' while ai-mark runs (a minute or two). If the function was
-- stopped (time limit, outage), after 12 minutes it goes to Sir to mark and the check is refunded.
create or replace function private.ai_sweep()
returns void language plpgsql security definer set search_path = '' as $$
begin
  update public.ai_usage u set pending = false, ok = false, note = 'timed out'
  where u.pending and u.at < now() - interval '12 minutes';
  update public.submissions s set status = 'pending_review', ai_counted = false
  where s.status = 'marking' and s.created_at < now() - interval '12 minutes';
end $$;
revoke execute on function private.ai_sweep() from public, anon, authenticated;

do $$
begin
  create extension if not exists pg_cron;
  perform cron.unschedule(jobid) from cron.job where jobname = 'ai-sweep';
  perform cron.schedule('ai-sweep', '*/5 * * * *', 'select private.ai_sweep()');
exception when others then
  raise notice 'pg_cron not available (%): stuck answers are swept when the next answer arrives', sqlerrm;
end $$;
