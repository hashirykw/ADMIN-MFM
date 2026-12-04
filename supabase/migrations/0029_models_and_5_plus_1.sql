-- =====================================================================================
-- 0029 · Sir chooses the model, "5 + 1" checks a month, best model for mocks, rules after 3 tests
--
--   ai_model_practice / ai_model_test   'standard' (Haiku) or 'careful' (Sonnet, the default for both)
--   ai_limit_default 5 practice checks + ai_test_limit 1 test a month, inside ai_student_rs (Rs 60).
--   One check is worth ai_student_rs / (5 + 1) = Rs 10. Practice checks always leave room for the
--   month's test, so a test is never squeezed onto the standard model; when a student's money runs
--   low, practice falls back to the standard model instead of stopping.
--   A test past the month's limit still goes to Sir, just without an AI check.
--   Sir's own checks can use 'best' (Opus) for midterms and mocks, from his own total.
--   A kind of change becomes a rule after 3 tests from at least 2 students (was 4 from 3).
-- =====================================================================================

insert into private.settings values ('ai_limit_default', '5') on conflict (key) do update set value = '5';
insert into private.settings values ('ai_test_limit', '1') on conflict (key) do nothing;
insert into private.settings values ('ai_model_practice', 'careful') on conflict (key) do nothing;
insert into private.settings values ('ai_model_test', 'careful') on conflict (key) do nothing;
insert into private.settings values ('ai_student_rs', '60') on conflict (key) do nothing;

create or replace function private.ai_test_limit() returns int
language sql stable security definer set search_path = '' as $$
  select greatest(0, least(4, private.ai_setting('ai_test_limit', '1')::int))
$$;
-- what one check is worth for a student: the monthly Rs split over the default practice checks + tests
create or replace function private.ai_check_value() returns numeric
language sql stable security definer set search_path = '' as $$
  select round(least(20, greatest(1, private.ai_setting('ai_student_rs', '60')::numeric
    / greatest(1, private.ai_setting('ai_limit_default', '5')::int + private.ai_test_limit()))), 2)
$$;
-- practice checks only (tests have their own count)
create or replace function private.ai_used(p_student uuid) returns int
language sql stable security definer set search_path = '' as $$
  select count(*)::int from public.submissions
  where student_id = p_student and ai_counted and mode = 'practice' and created_at >= private.ai_month_start()
$$;
create or replace function private.ai_tests_used(p_student uuid) returns int
language sql stable security definer set search_path = '' as $$
  select count(*)::int from public.submissions
  where student_id = p_student and ai_counted and mode = 'test' and created_at >= private.ai_month_start()
$$;
create or replace function private.ai_student_budget(p_student uuid) returns numeric
language sql stable security definer set search_path = '' as $$
  select (private.ai_limit_for(p_student) + private.ai_test_limit()) * private.ai_check_value()
$$;
revoke execute on function private.ai_test_limit(), private.ai_check_value(), private.ai_tests_used(uuid) from public, anon, authenticated;

-- the gate on every new answer: practice limit, test limit, money
create or replace function public.submission_guard() returns trigger
language plpgsql security definer set search_path = '' as $$
declare v_budget numeric;
begin
  if tg_op = 'INSERT' then
    select s.campus_id, s.syllabus into new.campus_id, new.syllabus from public.students s where s.id = new.student_id;
    new.final_marks := null; new.reviewed_by := null; new.reviewed_at := null; new.created_at := now();
    new.paper := left(new.paper, 160);
    new.ai_marks := null; new.ai_max := null; new.ai_feedback := null; new.ai_model_answer := null;
    new.ai_model := null; new.ai_cost_rs := null; new.ai_counted := false; new.teacher_comment := null;
    new.returned_reason := null; new.ai_first := null; new.recheck_state := null; new.recheck_at := null; new.recheck_cost_rs := null; new.ai_direct := false;
    if coalesce(current_setting('xa.sir', true), '') <> '1' then new.by_sir := false; new.sir_want := null; end if;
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
    if coalesce(current_setting('xa.sir', true), '') = '1' then
      new.by_sir := true; new.status := 'marking';
    elsif private.ai_setting('ai_marking', 'off') = 'on' then
      perform private.ai_sweep();
      v_budget := private.ai_setting('ai_budget_rs', '0')::numeric;
      if new.mode = 'test' then
        -- past the month's tests: still goes to Sir, just without an AI check
        if private.ai_tests_used(new.student_id) < private.ai_test_limit()
           and not (v_budget > 0 and private.ai_month_cost() >= v_budget)
           and private.ai_student_spent(new.student_id) < private.ai_student_budget(new.student_id) - 1 then
          new.status := 'marking'; new.ai_counted := true;
        end if;
      elsif private.ai_used(new.student_id) >= private.ai_limit_for(new.student_id) then
        raise exception 'ai_limit' using errcode = 'P0001',
          hint = 'You have used all ' || private.ai_limit_for(new.student_id) || ' practice checks this month.';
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
    if auth.uid() is not null and coalesce(current_setting('xa.system', true), '') <> '1' then
      new.ai_counted := old.ai_counted; new.ai_cost_rs := old.ai_cost_rs; new.ai_model := old.ai_model;
      new.ai_first := old.ai_first; new.recheck_cost_rs := old.recheck_cost_rs;
      new.recheck_state := old.recheck_state; new.recheck_at := old.recheck_at; new.ai_direct := old.ai_direct; new.by_sir := old.by_sir; new.sir_want := old.sir_want;
      if new.status = 'incomplete' and old.status <> 'incomplete' then new.status := old.status; end if;
    end if;
    if new.status in ('approved','returned') and old.status not in ('approved','returned') then
      new.reviewed_by := auth.uid(); new.reviewed_at := now();
    end if;
  end if;
  return new;
end $$;

-- booking: practice leaves room for the month's remaining tests (at a full check's value) and a
-- standard-model fallback for each remaining practice check
create or replace function public.ai_reserve(p_sub uuid, p_task text, p_options jsonb) returns jsonb
language plpgsql security definer set search_path = '' as $$
declare s public.submissions; v_spent numeric; v_budget numeric; v_room numeric; v_prac_left int; v_tests_left int;
        v_cap numeric; v_total numeric; o jsonb; v_w numeric; v_id bigint;
begin
  select * into s from public.submissions where id = p_sub;
  if s.id is null or s.status <> 'marking' then return jsonb_build_object('ok', false, 'reason', 'gone'); end if;
  perform pg_advisory_xact_lock(hashtextextended('ai-money', 0));
  v_spent  := private.ai_student_spent(s.student_id);
  v_budget := private.ai_student_budget(s.student_id);
  v_prac_left  := greatest(0, private.ai_limit_for(s.student_id) - private.ai_used(s.student_id));
  v_tests_left := greatest(0, private.ai_test_limit() - private.ai_tests_used(s.student_id));
  v_room   := v_budget - v_spent - v_prac_left * 1.2 - v_tests_left * private.ai_check_value();
  v_cap    := private.ai_setting('ai_budget_rs', '0')::numeric;
  v_total  := private.ai_month_cost();
  for o in select value from jsonb_array_elements(coalesce(p_options, '[]')) loop
    v_w := (o ->> 'worst')::numeric;
    if v_w is not null and v_w > 0 and v_w <= v_room and (v_cap = 0 or v_total + v_w <= v_cap) then
      insert into public.ai_usage (submission_id, student_id, model, task, cost_rs, ok, pending, note)
      values (s.id, s.student_id, left(o ->> 'model', 60), left(p_task, 30), v_w, true, true, 'booked')
      returning id into v_id;
      return jsonb_build_object('ok', true, 'id', v_id, 'model', o ->> 'model', 'max_out', (o ->> 'max_out')::int, 'room', round(v_room, 2));
    end if;
  end loop;
  return jsonb_build_object('ok', false, 'reason', 'student_budget', 'room', round(v_room, 2));
end $$;

-- the student's own allowance: "5 + 1"
create or replace function public.my_ai_quota() returns jsonb
language sql stable security definer set search_path = '' as $$
  select case when private.my_role() = 'student' then jsonb_build_object('ok', true,
    'on', private.ai_setting('ai_marking', 'off') = 'on',
    'used', private.ai_used(auth.uid()), 'limit', private.ai_limit_for(auth.uid()),
    'tests_used', private.ai_tests_used(auth.uid()), 'test_limit', private.ai_test_limit(),
    'room', private.ai_student_spent(auth.uid()) < private.ai_student_budget(auth.uid()) - 1.5)
  else jsonb_build_object('ok', false) end
$$;

-- the checker reads which model to use
create or replace function public.ai_config() returns jsonb
language sql stable security definer set search_path to '' as $$
  select jsonb_build_object('secret', private.ai_setting('ai_hook_secret', ''),
    'precise', private.ai_setting('ai_model_test', 'careful') = 'careful',
    'direct', private.ai_setting('ai_direct', 'off') = 'on',
    'model_practice', private.ai_setting('ai_model_practice', 'careful'),
    'model_test', private.ai_setting('ai_model_test', 'careful'),
    'guides', coalesce((select jsonb_object_agg(substr(key, 7), value) from private.settings where key like 'guide\_%' and nullif(btrim(value), '') is not null), '{}'::jsonb))
$$;
revoke execute on function public.ai_config() from public, anon, authenticated;

-- Sir: models, tests a month, and what each student may cost a month
create or replace function public.ai_models_set(p_practice text default null, p_test text default null, p_test_limit int default null, p_student_rs numeric default null)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare v_raise boolean; v_why text;
begin
  if not private.is_admin() then return jsonb_build_object('ok', false, 'reason', 'not_allowed'); end if;
  if p_practice is not null and p_practice not in ('standard', 'careful') then return jsonb_build_object('ok', false, 'reason', 'model'); end if;
  if p_test is not null and p_test not in ('standard', 'careful') then return jsonb_build_object('ok', false, 'reason', 'model'); end if;
  if p_test_limit is not null and (p_test_limit < 0 or p_test_limit > 4) then return jsonb_build_object('ok', false, 'reason', 'tests', 'max', 4); end if;
  if p_student_rs is not null and (p_student_rs < 10 or p_student_rs > 300) then return jsonb_build_object('ok', false, 'reason', 'student_rs', 'max', 300); end if;
  v_raise := (p_test_limit is not null and p_test_limit > private.ai_test_limit())
          or (p_student_rs is not null and p_student_rs > private.ai_setting('ai_student_rs', '60')::numeric);
  if v_raise then
    v_why := private.ai_raise_ok();
    if v_why is not null then return jsonb_build_object('ok', false, 'reason', v_why); end if;
  end if;
  if p_practice is not null then insert into private.settings values ('ai_model_practice', p_practice) on conflict (key) do update set value = excluded.value; end if;
  if p_test is not null then insert into private.settings values ('ai_model_test', p_test) on conflict (key) do update set value = excluded.value; end if;
  if p_test_limit is not null then insert into private.settings values ('ai_test_limit', p_test_limit::text) on conflict (key) do update set value = excluded.value; end if;
  if p_student_rs is not null then insert into private.settings values ('ai_student_rs', round(p_student_rs)::text) on conflict (key) do update set value = excluded.value; end if;
  insert into public.activity_log (actor_id, actor_role, action, entity, detail)
  values (auth.uid(), 'admin', case when v_raise then 'ai.raise' else 'ai.models' end, 'settings',
          jsonb_strip_nulls(jsonb_build_object('practice', p_practice, 'test', p_test, 'tests_a_month', p_test_limit, 'student_rs', p_student_rs)));
  if v_raise then
    perform public.notify_admins('security', 'AI settings raised',
      concat_ws(', ', case when p_test_limit is not null then 'tests a month: ' || p_test_limit end,
                      case when p_student_rs is not null then 'per student: Rs ' || round(p_student_rs) end) || '. If this wasn''t you, change your password now.', null);
  end if;
  return jsonb_build_object('ok', true);
end $$;
revoke execute on function public.ai_models_set(text, text, int, numeric) from public, anon;
grant execute on function public.ai_models_set(text, text, int, numeric) to authenticated;

-- Sir's own check: standard, careful or best (Opus, for midterms and mocks)
create or replace function public.sir_check(p jsonb) returns jsonb
language plpgsql security definer set search_path = '' as $$
declare v_st uuid; v_cap numeric := private.ai_setting('ai_budget_rs', '0')::numeric; v_id uuid;
        v_paths text[]; v_want text; v_path text; v_est numeric;
begin
  v_want := case when p ->> 'want' in ('careful', 'best') then p ->> 'want' else 'standard' end;
  if not private.is_admin() then return jsonb_build_object('ok', false, 'reason', 'not_allowed'); end if;
  select st.id into v_st from public.students st join public.profiles pr on pr.id = st.id
  where st.id::text = p ->> 'student' or upper(pr.login_id) = upper(coalesce(p ->> 'student', '')) limit 1;
  if v_st is null then return jsonb_build_object('ok', false, 'reason', 'no_student'); end if;
  if (select count(*) from public.submissions where by_sir and created_at > now() - interval '24 hours') >= 60 then
    return jsonb_build_object('ok', false, 'reason', 'slow_down');
  end if;
  v_est := (array[2, 15, 30])[array_position(array['standard', 'careful', 'best'], v_want)];
  if v_cap > 0 and private.ai_month_cost() + v_est > v_cap then
    return jsonb_build_object('ok', false, 'reason', 'budget');
  end if;
  select coalesce(array_agg(x), '{}') into v_paths from jsonb_array_elements_text(coalesce(p -> 'pages', '[]')) x;
  foreach v_path in array v_paths loop
    if split_part(v_path, '/', 1) <> v_st::text then return jsonb_build_object('ok', false, 'reason', 'pages'); end if;
  end loop;
  if coalesce(btrim(p ->> 'answer'), '') = '' and cardinality(v_paths) = 0 then return jsonb_build_object('ok', false, 'reason', 'no_answer'); end if;
  perform set_config('xa.sir', '1', true);
  insert into public.submissions (student_id, mode, paper, answer_text, image_paths, question, question_in_pages, question_no, task, max_marks, sir_want)
  values (v_st, case when p ->> 'mode' = 'practice' then 'practice' else 'test' end, left(coalesce(nullif(btrim(p ->> 'paper'), ''), 'Checked by Sir'), 160),
          nullif(btrim(left(p ->> 'answer', 20000)), ''), v_paths, p ->> 'question', coalesce((p ->> 'question_in_pages')::boolean, false),
          p ->> 'question_no', nullif(p ->> 'task', ''), nullif(p ->> 'max', '')::numeric, v_want)
  returning id into v_id;
  perform set_config('xa.sir', '', true);
  insert into public.activity_log (actor_id, actor_role, action, entity, entity_id, detail)
  values (auth.uid(), 'admin', 'paper.sir_check', 'submission', v_id::text, jsonb_build_object('want', v_want, 'student', v_st));
  return jsonb_build_object('ok', true, 'id', v_id);
end $$;

-- rules after 3 tests from at least 2 students (counts come from one function, no temporary table)
create or replace function private.marking_tag_counts(p_group text)
returns table (tag text, ev int, st int, last_at timestamptz, hint text)
language sql stable security definer set search_path = '' as $$
  select x->>'tag', count(distinct c.submission_id)::int, count(distinct c.student_id)::int, max(c.at),
         (array_agg(nullif(btrim(x->>'rule'), '') order by c.at desc) filter (where nullif(btrim(x->>'rule'), '') is not null))[1]
  from public.marking_corrections c, jsonb_array_elements(coalesce(c.tags, '[]'::jsonb)) x
  where c.counts and c.task_group = p_group and c.at > now() - interval '90 days' and coalesce(x->>'tag', 'other') <> 'other'
  group by x->>'tag'
$$;
create or replace function private.marking_rules_refresh(p_group text) returns void
language plpgsql security definer set search_path = '' as $$
begin
  insert into public.marking_rules (task_group, tag, rule_text, evidence, students, against, last_evidence_at)
  select p_group, g.tag, g.hint, g.ev, g.st, coalesce(o.ev, 0), g.last_at
  from private.marking_tag_counts(p_group) g left join private.marking_tag_counts(p_group) o on o.tag = private.tag_opposite(g.tag)
  where g.ev >= 3 and g.st >= 2 and coalesce(o.ev, 0) * 5 <= g.ev and g.hint is not null
  on conflict (task_group, tag) do nothing;
  update public.marking_rules r
     set evidence = coalesce(g.ev, 0), students = coalesce(g.st, 0), against = coalesce(o.ev, 0),
         last_evidence_at = coalesce(g.last_at, r.last_evidence_at)
    from public.marking_rules r2
    left join private.marking_tag_counts(p_group) g on g.tag = r2.tag
    left join private.marking_tag_counts(p_group) o on o.tag = private.tag_opposite(r2.tag)
   where r.id = r2.id and r.task_group = p_group;
  update public.marking_rules
     set active = mode = 'on' or (mode = 'auto' and evidence >= 3 and students >= 2 and against * 5 <= evidence),
         activated_at = case when not active and (mode = 'on' or (mode = 'auto' and evidence >= 3 and students >= 2 and against * 5 <= evidence)) then now() else activated_at end
   where task_group = p_group;
end $$;
revoke execute on function private.marking_tag_counts(text), private.marking_rules_refresh(text) from public, anon, authenticated;

-- Sir's AI card: models, tests a month, Rs per check, and the model tier of every check
-- (applied as a full create or replace of public.ai_admin() with these same additions)
do $do$
declare d text := pg_get_functiondef('public.ai_admin()'::regprocedure);
begin
  if position('model_practice' in d) = 0 then
    d := replace(d, $a$'precise', private.ai_setting('ai_precise', 'off') = 'on',$a$,
      $b$'precise', private.ai_setting('ai_model_test', 'careful') = 'careful',
    'model_practice', private.ai_setting('ai_model_practice', 'careful'), 'model_test', private.ai_setting('ai_model_test', 'careful'),
    'test_limit', private.ai_test_limit(), 'student_rs_setting', private.ai_setting('ai_student_rs', '60')::numeric, 'check_value', private.ai_check_value(),$b$);
    d := replace(d, $a$'rs_per_check', 6,$a$, $b$'rs_per_check', private.ai_check_value(),$b$);
    d := replace(d, $a$'rs_per_student_check', private.ai_student_budget(null) / greatest(1, private.ai_limit_for(null)),$a$,
      $b$'rs_per_student_check', private.ai_check_value(),$b$);
    d := replace(d, $a$u.model like 'claude-sonnet%' c,$a$,
      $b$case when u.model like 'claude-opus%' then 'best' when u.model like 'claude-sonnet%' then 'careful' else 'standard' end c,$b$);
    d := replace(d, $a$'used', private.ai_used(st.id), 'limit', private.ai_limit_for(st.id),$a$,
      $b$'used', private.ai_used(st.id), 'limit', private.ai_limit_for(st.id), 'tests_used', private.ai_tests_used(st.id), 'test_limit', private.ai_test_limit(),$b$);
    execute d;
  end if;
end $do$;

-- the whole AI bill stops at Rs 15,000 a month (Sir can raise or lower it in the admin panel)
insert into private.settings values ('ai_budget_rs', '15000') on conflict (key) do update set value = '15000';

-- calibrated guidance for the careful model (and the best model): it marks harder than the standard model
-- with the same notes, so its notes are softer on content and its error-rate table sits one step higher
insert into private.settings (key, value) values ('guide_general_careful', $g$Calibration notes (checked against marked Cambridge samples). Apply them before you settle a mark:
- Mark what is on the page. Reward what works at the level it works; don't hold back marks a level clearly earns.
- Content and Structure, narrative: a clear, complete story with a real problem, some feelings and a resolution, even if told simply and ending on a lesson, is Level 3 (5-6). Level 2 (3-4) is for stories that are confused, very thin, rushed or only partly on the task. Level 4 needs a range of features that work (scenes shown in detail, characters with personality, built tension, dialogue); Level 5 needs them working together for deliberate effect.
- Content and Structure, descriptive: a piece that mostly lists what was there or tells what the writer did, bought or ate is Level 2-3 (4-5). Level 4 needs real description (senses, precise detail, contrast) for every part the title asks for.
- Style and Accuracy: list every basic error in basic_errors, then work out the rate per 100 words:
    about 5 or more per 100 words: 4-5 (Level 2);
    about 4 per 100 words: 5-6;
    about 3 per 100 words: 6-7;
    about 2 per 100 words: 7-8 (Level 3);
    about 1 per 100 words: 8-10;
    almost none: Level 4 or 5, decided by range of sentences and vocabulary (10-12 for a range with some complex sentences, 13-15 only for a wide range, precise vocabulary and near-perfect accuracy).
  Then adjust by at most 1 for sentence range and vocabulary.
- For a summary, judge content by how many relevant ideas are covered, and writing by clarity, concision and own words; grammar matters only where it blurs meaning.$g$)
on conflict (key) do update set value = excluded.value;
insert into private.settings (key, value) select 'guide_general_best', value from private.settings where key = 'guide_general_careful'
on conflict (key) do update set value = excluded.value;
