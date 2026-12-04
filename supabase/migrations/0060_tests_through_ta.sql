-- =====================================================================================
-- 0060 · Part 2: a student's test goes through the campus TA, in batches
--   Pending      the student uploads; it waits in the campus TA's queue (status awaiting_ta)
--   Approved     the TA approves it: it joins the next half-price batch (every 2 hours: 2 pm, 4 pm, 6 pm…)
--   AI Checked   the AI's result comes back to the TA only (ai_done, or approved and held)
--   Released     the TA releases the batch: students and parents get their marks
-- The month's test is counted at upload (so the limit and the money cap still apply) and given
-- back if the TA sends the test back. Rush mode never skips the TA for these tests.
-- Practice answers, Sir's own uploads, class tests and mocks work as before.
-- =====================================================================================

alter table public.submissions add column if not exists ta_gate boolean not null default false;
alter table public.submissions drop constraint if exists submissions_status_check;
alter table public.submissions add constraint submissions_status_check
  check (status = any (array['awaiting_ta','marking','ai_done','pending_review','approved','returned','incomplete']));
create index if not exists submissions_gate on public.submissions (campus_id, status) where ta_gate;

-- the whole guard, with the TA step added (see 0060 header)
CREATE OR REPLACE FUNCTION public.submission_guard()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare v_budget numeric; v_human boolean; v_mk record;
begin
  if tg_op = 'INSERT' then
    select s.campus_id, s.syllabus into new.campus_id, new.syllabus from public.students s where s.id = new.student_id;
    new.final_marks := null; new.reviewed_by := null; new.reviewed_at := null; new.created_at := now();
    new.paper := left(new.paper, 160);
    new.ai_marks := null; new.ai_max := null; new.ai_feedback := null; new.ai_model_answer := null;
    new.ai_model := null; new.ai_cost_rs := null; new.ai_counted := false; new.teacher_comment := null;
    new.returned_reason := null; new.ai_first := null; new.recheck_state := null; new.recheck_at := null; new.recheck_cost_rs := null; new.ai_direct := false;
    new.batch_state := null; new.batch_id := null; new.batch_meta := null; new.batch_tries := 0; new.held := false; new.ta_gate := false; new.mock_wait := false; new.unchecked_why := null; new.assigned_to := null; new.assigned_at := null;
    if coalesce(current_setting('xa.sir', true), '') <> '1' then new.by_sir := false; new.sir_want := null; new.want_best := false; end if;
    new.question := nullif(btrim(left(new.question, 6000)), '');
    new.question_no := nullif(btrim(left(new.question_no, 40)), '');
    new.question_in_pages := coalesce(new.question_in_pages, false) and coalesce(array_length(new.image_paths, 1), 0) > 0;
    if new.question is null and not new.question_in_pages then
      raise exception 'question_missing' using errcode = 'P0001', hint = 'Add the question, or tick that it is in your pages.';
    end if;
    if coalesce(array_length(new.image_paths, 1), 0) > 20 then
      raise exception 'too_many_pages' using errcode = 'P0001';
    end if;
    new.status := 'pending_review';
    if new.mock_id is not null and coalesce(current_setting('xa.sir', true), '') <> '1' then
      select * into v_mk from public.mocks m where m.id = new.mock_id;
      if v_mk.id is null or v_mk.closed or now() < v_mk.opens_at or (v_mk.closes_at is not null and now() > v_mk.closes_at)
         or (v_mk.campus_id is not null and v_mk.campus_id is distinct from new.campus_id) then
        raise exception 'mock_closed' using errcode = 'P0001';
      end if;
      if exists (select 1 from public.submissions s where s.student_id = new.student_id and s.mock_id = new.mock_id) then
        raise exception 'mock_done' using errcode = 'P0001';
      end if;
      if private.ai_setting('ai_marking', 'off') <> 'on' then raise exception 'ai_off' using errcode = 'P0001'; end if;
      v_budget := private.ai_setting('ai_budget_rs', '0')::numeric;
      if v_budget > 0 and private.ai_month_cost() >= v_budget then raise exception 'ai_full' using errcode = 'P0001'; end if;
      new.mode := 'test'; new.task := v_mk.task; new.max_marks := v_mk.max_marks; new.paper := left(v_mk.title, 160);
      new.by_sir := true; new.sir_want := case when v_mk.model = 'standard' then 'standard' else 'careful' end; new.want_best := v_mk.model = 'best';
      new.status := 'marking'; new.ai_counted := false;
      new.sir_want := 'careful'; new.want_best := false;
      if v_mk.collect then new.mock_wait := true; else new.batch_state := 'later'; end if;
      return new;
    end if;
    if coalesce(current_setting('xa.sir', true), '') = '1' then
      new.by_sir := true; new.status := 'marking';
      if coalesce(current_setting('xa.batch', true), '') = '1' then new.batch_state := 'later'; end if;
    elsif private.ai_setting('ai_marking', 'off') = 'on' then
      perform private.ai_sweep();
      v_budget := private.ai_setting('ai_budget_rs', '0')::numeric;
      if new.mode = 'test' and coalesce(new.to_sir, false) then
        -- the AI can't take this test (this month's test used, or the month's money used up): the student may send it
        -- to Sir to check himself, a few times a month at most (setting ai_unchecked_tests)
        new.unchecked_why := case when private.ai_tests_used(new.student_id) >= private.ai_test_limit_for(new.student_id) then 'test_limit'
                                  when v_budget > 0 and private.ai_month_cost() >= v_budget then 'ai_full' end;
        if new.unchecked_why is null then raise exception 'not_needed' using errcode = 'P0001'; end if;
        if (select count(*) from public.submissions s where s.student_id = new.student_id and s.unchecked_why is not null and s.created_at >= private.ai_month_start())
           >= private.ai_setting('ai_unchecked_tests', '1')::int then
          raise exception 'unchecked_limit' using errcode = 'P0001';
        end if;
        new.status := 'pending_review'; new.ai_counted := false;
      elsif new.mode = 'test' then
        -- a test always gets its AI check before it reaches Sir, so it is refused rather than sent unchecked
        if private.ai_tests_used(new.student_id) >= private.ai_test_limit_for(new.student_id) then
          raise exception 'test_limit' using errcode = 'P0001',
            hint = 'You have sent this month''s ' || case when private.ai_test_limit_for(new.student_id) = 1 then 'test' else private.ai_test_limit_for(new.student_id) || ' tests' end || '. The next one opens on the 1st.';
        elsif v_budget > 0 and private.ai_month_cost() >= v_budget then
          raise exception 'ai_full' using errcode = 'P0001',
            hint = 'AI checking is full for this month. Sir Fazil has been told; please try again in a day or two.';
        end if;
        -- Part 2: a student's test waits for the campus TA to approve it; the TA's approval puts it in the
        -- next half-price batch. The month's test is counted now and given back if the TA sends it back.
        new.status := 'awaiting_ta'; new.ai_counted := true; new.ta_gate := true;
      elsif private.ai_used(new.student_id) >= private.ai_limit_for(new.student_id) then
        raise exception 'ai_limit' using errcode = 'P0001',
          hint = 'You have used all ' || private.ai_limit_for(new.student_id) || ' practice checks this month.';
      elsif (v_budget > 0 and private.ai_month_cost() >= v_budget)
         or private.ai_student_spent(new.student_id) >= private.ai_student_budget(new.student_id) - 1 then
        null;
      else
        new.status := 'marking'; new.ai_counted := true;
        -- half the month's money used (or Sir chose always): practice waits for the next 3-hourly half-price batch too
        if private.practice_batch_now() then new.batch_state := 'queued'; end if;
      end if;
    elsif new.mode = 'test' then
      raise exception 'ai_off' using errcode = 'P0001', hint = 'The AI checker is paused. Please send your test when it is back.';
    end if;
  else
    v_human := auth.uid() is not null and coalesce(current_setting('xa.system', true), '') <> '1';
    new.student_id := old.student_id; new.campus_id := old.campus_id; new.created_at := old.created_at;
    new.question := old.question; new.question_in_pages := old.question_in_pages; new.task := old.task;
    if v_human then
      new.ai_counted := old.ai_counted; new.ai_cost_rs := old.ai_cost_rs; new.ai_model := old.ai_model;
      new.ai_first := old.ai_first; new.recheck_cost_rs := old.recheck_cost_rs;
      new.recheck_state := old.recheck_state; new.recheck_at := old.recheck_at; new.ai_direct := old.ai_direct; new.by_sir := old.by_sir; new.sir_want := old.sir_want; new.recheck_by := old.recheck_by; new.recheck_req_at := old.recheck_req_at; new.recheck_was_sir := old.recheck_was_sir; new.recheck_done_at := old.recheck_done_at;
      new.batch_state := old.batch_state; new.batch_id := old.batch_id; new.batch_meta := old.batch_meta; new.batch_tries := old.batch_tries; new.want_best := old.want_best; new.mock_wait := old.mock_wait; new.unchecked_why := old.unchecked_why; new.to_sir := old.to_sir; new.class_group := old.class_group; new.ta_gate := old.ta_gate;
      if old.status = 'awaiting_ta' or new.status = 'awaiting_ta' then new.status := old.status; end if; if not private.is_admin() then new.assigned_to := old.assigned_to; new.assigned_at := old.assigned_at; end if;
      if new.status = 'incomplete' and old.status <> 'incomplete' then new.status := old.status; end if;
      -- hold: a test Sir approves waits until he releases the class's marks together
      if new.status = 'approved' and old.status in ('ai_done', 'pending_review') and new.mode = 'test' and (new.ta_gate or private.ai_setting('ai_hold', 'off') = 'on' or exists (select 1 from public.mocks mk where mk.id = new.mock_id and mk.hold) or (new.assigned_to is not null and new.assigned_to = auth.uid())
           or exists (select 1 from public.class_groups g where g.id = new.class_group and g.hold))
         and not exists (select 1 from public.class_groups g where g.id = new.class_group and g.release_at is not null and g.release_at <= now()) then
        new.held := true;
      else
        new.held := old.held;
      end if;
    end if;
    if new.status in ('approved','returned') and old.status not in ('approved','returned') then
      new.reviewed_by := auth.uid(); new.reviewed_at := now();
    end if;
  end if;
  return new;
end $function$;

-- a new test tells the TAs who approve tests for that campus (Sir, when the campus has none)
create or replace function private.announce_gate(p_sub public.submissions) returns void
language plpgsql security definer set search_path = '' as $$
declare v_name text; n int := 0; r record;
begin
  select p.full_name into v_name from public.profiles p where p.id = p_sub.student_id;
  if exists (select 1 from public.campuses c where c.id = p_sub.campus_id and c.papers_to_assistants) then
    for r in select ac.assistant_id from public.assistant_campuses ac
             join public.profiles p on p.id = ac.assistant_id and p.status = 'active' and p.role = 'assistant' and p.can_review_papers
             where ac.campus_id = p_sub.campus_id loop
      insert into public.notifications (recipient_id, kind, title, body, link, ref)
      values (r.assistant_id, 'paper', 'Test to approve: ' || coalesce(v_name, 'a student'), p_sub.paper, '/#papers', p_sub.id);
      n := n + 1;
    end loop;
  end if;
  if n = 0 then
    insert into public.notifications (recipient_id, kind, title, body, link, ref)
    select p.id, 'paper', 'Test to approve: ' || coalesce(v_name, 'a student'), p_sub.paper, '/#papers', p_sub.id
    from public.profiles p where p.role = 'admin' and p.status = 'active';
  end if;
end $$;

create or replace function public.submission_new() returns trigger
language plpgsql security definer set search_path = '' as $$
begin
  if new.status = 'pending_review' then perform private.announce_paper(new);
  elsif new.status = 'awaiting_ta' then perform private.announce_gate(new); end if;
  return null;
end $$;

-- where a TA-gated test is: pending, approved, checked, released (or returned)
create or replace function private.gate_stage(s public.submissions) returns text
language sql immutable set search_path = '' as $$
  select case
    when not s.ta_gate then null
    when s.status = 'awaiting_ta' then 'pending'
    when s.status = 'marking' then 'approved'
    when s.status in ('ai_done', 'pending_review') or (s.status = 'approved' and s.held) then 'checked'
    when s.status = 'returned' and s.ai_marks is null then 'sent_back'
    when s.status in ('approved', 'returned') then 'released'
    else 'checked' end
$$;

-- the TA's (or Sir's) queue: counts at each step for the campuses they look after, and the pending tests
create or replace function public.gate_list(p_campus uuid default null) returns jsonb
language sql stable security definer set search_path = '' as $$
  with mine as (
    select s.* from public.submissions s
    where s.ta_gate and private.can_review_campus(s.campus_id) and (p_campus is null or s.campus_id = p_campus)
      and s.created_at > now() - interval '90 days')
  select case when not (private.is_admin() or private.is_assistant()) then jsonb_build_object('ok', false, 'reason', 'not_allowed') else
  jsonb_build_object('ok', true,
    'pending', (select count(*) from mine m where private.gate_stage(m) = 'pending'),
    'approved', (select count(*) from mine m where private.gate_stage(m) = 'approved'),
    'checked', (select count(*) from mine m where private.gate_stage(m) = 'checked' and m.status <> 'approved'),
    'ready', (select count(*) from mine m where m.status = 'approved' and m.held),
    'released_7d', (select count(*) from mine m where private.gate_stage(m) = 'released' and m.reviewed_at > now() - interval '7 days'),
    'next_batch', public.ai_batch_times()->'test',
    'rows', coalesce((select jsonb_agg(jsonb_build_object('id', m.id, 'name', p.full_name, 'login_id', p.login_id,
                 'campus_id', m.campus_id, 'paper', m.paper, 'question_no', m.question_no, 'task', m.task,
                 'max_marks', m.max_marks, 'at', m.created_at, 'pages', coalesce(array_length(m.image_paths, 1), 0),
                 'typed', m.answer_text is not null) order by m.created_at)
               from mine m join public.profiles p on p.id = m.student_id where m.status = 'awaiting_ta'), '[]'::jsonb)) end
$$;
grant execute on function public.gate_list(uuid) to authenticated;

-- "Approve – check in next batch": the chosen pending tests join the next half-price batch
create or replace function public.gate_approve(p_ids uuid[]) returns jsonb
language plpgsql security definer set search_path = '' as $$
declare n int;
begin
  if not (private.is_admin() or private.is_assistant()) then return jsonb_build_object('ok', false, 'reason', 'not_allowed'); end if;
  if private.ai_setting('ai_marking', 'off') <> 'on' then return jsonb_build_object('ok', false, 'reason', 'ai_off'); end if;
  perform set_config('xa.system', '1', true);
  update public.submissions s set status = 'marking', batch_state = 'later', batch_tries = 0
   where s.id = any (p_ids) and s.ta_gate and s.status = 'awaiting_ta' and private.can_review_campus(s.campus_id);
  get diagnostics n = row_count;
  perform set_config('xa.system', '', true);
  if n > 0 then
    insert into public.activity_log (actor_id, actor_role, action, entity, detail)
    values (auth.uid(), case when private.is_admin() then 'admin' else 'assistant' end, 'paper.gate_approve', 'submission',
            jsonb_build_object('n', n, 'ids', to_jsonb(p_ids)));
  end if;
  return jsonb_build_object('ok', true, 'n', n, 'next_batch', public.ai_batch_times()->'test');
end $$;
grant execute on function public.gate_approve(uuid[]) to authenticated;

-- "Send back": not a real test, wrong student, unreadable... The student gets the month's test back.
create or replace function public.gate_return(p_id uuid, p_reason text) returns jsonb
language plpgsql security definer set search_path = '' as $$
declare v_reason text := nullif(left(btrim(coalesce(p_reason, '')), 400), ''); n int;
begin
  if not (private.is_admin() or private.is_assistant()) then return jsonb_build_object('ok', false, 'reason', 'not_allowed'); end if;
  if v_reason is null then return jsonb_build_object('ok', false, 'reason', 'reason'); end if;
  perform set_config('xa.system', '1', true);
  update public.submissions s set status = 'returned', returned_reason = v_reason, ai_counted = false,
         reviewed_by = auth.uid(), reviewed_at = now()
   where s.id = p_id and s.ta_gate and s.status = 'awaiting_ta' and private.can_review_campus(s.campus_id);
  get diagnostics n = row_count;
  perform set_config('xa.system', '', true);
  if n = 0 then return jsonb_build_object('ok', false, 'reason', 'gone'); end if;
  insert into public.activity_log (actor_id, actor_role, action, entity, entity_id, detail)
  values (auth.uid(), case when private.is_admin() then 'admin' else 'assistant' end, 'paper.gate_return', 'submission', p_id::text,
          jsonb_build_object('reason', v_reason));
  return jsonb_build_object('ok', true);
end $$;
grant execute on function public.gate_return(uuid, text) to authenticated;

-- "Release batch": every checked-and-approved test of the TA's campuses goes to students together
create or replace function public.gate_release(p_campus uuid default null) returns jsonb
language plpgsql security definer set search_path = '' as $$
declare n int;
begin
  if not (private.is_admin() or private.is_assistant()) then return jsonb_build_object('ok', false, 'reason', 'not_allowed'); end if;
  perform set_config('xa.system', '1', true);
  update public.submissions s set held = false
   where s.ta_gate and s.held and s.status = 'approved' and private.can_review_campus(s.campus_id)
     and (p_campus is null or s.campus_id = p_campus);
  get diagnostics n = row_count;
  perform set_config('xa.system', '', true);
  insert into public.activity_log (actor_id, actor_role, action, entity, detail)
  values (auth.uid(), case when private.is_admin() then 'admin' else 'assistant' end, 'paper.gate_release', 'submission',
          jsonb_build_object('n', n, 'campus', p_campus));
  return jsonb_build_object('ok', true, 'n', n);
end $$;
grant execute on function public.gate_release(uuid) to authenticated;

-- the student's list shows the four steps for these tests
create or replace function public.my_checks() returns jsonb
language sql stable security definer set search_path = '' as $$
  select coalesce(jsonb_agg(x order by x->>'at' desc), '[]') from (
    select jsonb_build_object('id', s.id, 'paper', s.paper, 'mode', s.mode,
      'status', case when s.status = 'awaiting_ta' then 'awaiting_ta' when s.held then 'ai_done' when s.batch_state is not null then 'queued' else s.status end,
      'stage', private.gate_stage(s), 'at', s.created_at,
      'question_no', s.question_no, 'task', s.task, 'pages', coalesce(array_length(s.image_paths, 1), 0),
      'marks', case when s.status in ('approved', 'returned') and not s.held then s.final_marks end,
      'max', case when s.status in ('approved', 'returned') and not s.held then coalesce(s.max_marks, s.ai_max) end,
      'feedback', case when s.status in ('approved', 'returned') and not s.held then s.ai_feedback end,
      'model_answer', case when s.status in ('approved', 'returned') and not s.held then s.ai_model_answer end,
      'reason', case when s.status = 'incomplete' or (s.ta_gate and s.status = 'returned') then s.returned_reason end,
      'lite', s.status = 'approved' and s.mode = 'practice' and not s.by_sir and s.ai_model = 'claude-haiku-5-5' and private.ai_setting('ai_model_practice', 'careful') = 'careful', 'by_ai', s.status = 'approved' and s.reviewed_by is null and s.ai_marks is not null,
      'comment', case when s.held then null else s.teacher_comment end) x
    from public.submissions s
    where s.student_id = auth.uid() and private.my_role() = 'student'
    order by s.created_at desc limit 20) t
$$;


-- ---------------------------------------------------------------- tests are checked every 2 hours
-- The half-price test batch runs at every even hour in Karachi (12 am, 2 am … 2 pm, 4 pm, 6 pm … 10 pm),
-- instead of only 12 am and 12 pm. Karachi is UTC+5, so even Karachi hours are odd UTC hours.
-- Practice keeps its hourly batch: the test job also sends waiting practice, so practice runs on the other hours.
select cron.schedule('ai-batch-tests', '0 1-23/2 * * *', 'select private.ai_batch_tick(true)');
select cron.schedule('ai-batch-practice', '0 0-22/2 * * *', 'select private.ai_batch_practice()');

create or replace function public.ai_batch_times() returns jsonb
language sql stable security definer set search_path = '' as $$
  with k as (select (now() at time zone 'Asia/Karachi') t)
  select jsonb_build_object(
    'practice', (select (date_trunc('hour', t) + interval '1 hour') at time zone 'Asia/Karachi' from k),
    'test', (select (date_trunc('hour', t) + make_interval(hours => 2 - extract(hour from t)::int % 2)) at time zone 'Asia/Karachi' from k))
$$;

-- ---------------------------------------------------------------- the portal's "waiting" list
-- a test waiting for the TA's approval shows there too (the live version from 0055, plus awaiting_ta)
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
               from public.submissions s where s.student_id = sid and (s.status in ('awaiting_ta', 'marking', 'ai_done', 'pending_review') or s.held)), '[]'),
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
