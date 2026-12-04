-- =====================================================================================
-- 0036 · mocks: collect every paper first, check them all together, let Sir's first corrections
--        guide the rest · tests sent to Sir unchecked, only when the AI can't take them
--
--   Mocks (always the careful AI, always the half-price batch):
--     1. "Collect first" (default): papers wait unchecked (mock_wait) until Sir presses "Check all".
--     2. Check all: every waiting paper goes into the batch together.
--     3. Sir approves the first papers, fixing whatever the AI got wrong.
--     4. Notes for the rest: Sir writes them, or the AI writes them from his corrections (mocks.guidance_ai),
--        and he edits and saves them (mocks.guidance). They are added to the instructions for this mock.
--     5. Recheck the rest: every paper he hasn't approved yet is checked again with his notes, in the batch.
--   Unchecked tests: when a student has used this month's test, or the month's money is used up, they can
--     still send a test to Sir to check himself, at most ai_unchecked_tests a month (1 by default, 0 = never).
--     Sir can then mark it by hand or check it with the careful AI from his own total.
-- =====================================================================================
alter table public.submissions add column if not exists mock_wait boolean not null default false;
alter table public.submissions add column if not exists to_sir boolean not null default false;
alter table public.submissions add column if not exists unchecked_why text;
alter table public.mocks add column if not exists collect boolean not null default true;
alter table public.mocks add column if not exists guidance text;
alter table public.mocks add column if not exists guidance_ai text;
alter table public.mocks add column if not exists guidance_ai_at timestamptz;
alter table public.mocks add column if not exists checked_at timestamptz;
alter table public.mocks add column if not exists rechecked_at timestamptz;
update public.mocks set model = 'careful' where model <> 'careful';
insert into private.settings values ('ai_unchecked_tests', '1') on conflict (key) do nothing;

-- the guard
select private.patch_fn('public.submission_guard()'::regprocedure, 'new.batch_tries := 0; new.held := false;',
  'new.batch_tries := 0; new.held := false; new.mock_wait := false; new.unchecked_why := null;');
select private.patch_fn('public.submission_guard()'::regprocedure,
  E'      if v_mk.batch then new.batch_state := ''queued''; end if;\n      return new;',
  E'      new.sir_want := ''careful''; new.want_best := false;\n      if v_mk.collect then new.mock_wait := true; else new.batch_state := ''queued''; end if;\n      return new;');
select private.patch_fn('public.submission_guard()'::regprocedure, 'new.want_best := old.want_best;',
  'new.want_best := old.want_best; new.mock_wait := old.mock_wait; new.unchecked_why := old.unchecked_why; new.to_sir := old.to_sir;');
select private.patch_fn('public.submission_guard()'::regprocedure,
  E'      if new.mode = ''test'' then\n',
  E'      if new.mode = ''test'' and coalesce(new.to_sir, false) then\n'
  || E'        -- the AI can''t take this test (this month''s test used, or the month''s money used up): the student may send it\n'
  || E'        -- to Sir to check himself, a few times a month at most (setting ai_unchecked_tests)\n'
  || E'        new.unchecked_why := case when private.ai_tests_used(new.student_id) >= private.ai_test_limit_for(new.student_id) then ''test_limit''\n'
  || E'                                  when v_budget > 0 and private.ai_month_cost() >= v_budget then ''ai_full'' end;\n'
  || E'        if new.unchecked_why is null then raise exception ''not_needed'' using errcode = ''P0001''; end if;\n'
  || E'        if (select count(*) from public.submissions s where s.student_id = new.student_id and s.unchecked_why is not null and s.created_at >= private.ai_month_start())\n'
  || E'           >= private.ai_setting(''ai_unchecked_tests'', ''1'')::int then\n'
  || E'          raise exception ''unchecked_limit'' using errcode = ''P0001'';\n'
  || E'        end if;\n'
  || E'        new.status := ''pending_review''; new.ai_counted := false;\n'
  || E'      elsif new.mode = ''test'' then\n');

select private.patch_fn('public.submission_ai_wake()'::regprocedure, 'if new.status <> ''marking'' or new.batch_state is not null', 'if new.status <> ''marking'' or new.batch_state is not null or new.mock_wait');
select private.patch_fn('private.ai_sweep()'::regprocedure, 'where s.status = ''marking'' and s.batch_state is null and s.created_at < now() - interval ''12 minutes'';',
  'where s.status = ''marking'' and s.batch_state is null and not s.mock_wait and s.created_at < now() - interval ''12 minutes'';');
select private.patch_fn('public.my_mocks()'::regprocedure, '''status'', case when s.held then ''ai_done''', '''status'', case when s.mock_wait then ''received'' when s.held then ''ai_done''');
select private.patch_fn('public.my_ai_quota()'::regprocedure, '''practice_batch'',',
  '''unchecked_left'', greatest(0, private.ai_setting(''ai_unchecked_tests'', ''1'')::int - (select count(*) from public.submissions s where s.student_id = auth.uid() and s.unchecked_why is not null and s.created_at >= private.ai_month_start())), ''practice_batch'',');
select private.patch_fn('public.ai_batch_status()'::regprocedure, '''held'', (select count(*) from public.submissions where held),',
  '''held'', (select count(*) from public.submissions where held), ''unchecked_month'', (select count(*) from public.submissions where unchecked_why is not null and created_at >= private.ai_month_start()), ''unchecked_per'', private.ai_setting(''ai_unchecked_tests'', ''1'')::int,');
select private.patch_fn('public.mocks_admin()'::regprocedure,
  '''checking'', (select count(*) from public.submissions s where s.mock_id = m.id and s.status = ''marking''),',
  '''checking'', (select count(*) from public.submissions s where s.mock_id = m.id and s.status = ''marking'' and not s.mock_wait),'
  || ' ''waiting'', (select count(*) from public.submissions s where s.mock_id = m.id and s.mock_wait),'
  || ' ''reviewed'', (select count(*) from public.submissions s where s.mock_id = m.id and s.status in (''approved'', ''returned'')),'
  || ' ''changed'', (select count(*) from public.marking_corrections c join public.submissions s on s.id = c.submission_id where s.mock_id = m.id and c.changed),'
  || ' ''collect'', m.collect, ''guidance'', m.guidance, ''guidance_ai'', m.guidance_ai, ''guidance_ai_at'', m.guidance_ai_at, ''checked_at'', m.checked_at, ''rechecked_at'', m.rechecked_at,');
select private.patch_fn('public.mock_save(jsonb)'::regprocedure,
  'insert into public.mocks (title, campus_id, task, max_marks, question, model, batch, hold, closes_at, created_by)',
  'insert into public.mocks (title, campus_id, task, max_marks, question, model, batch, hold, closes_at, created_by, collect)');
select private.patch_fn('public.mock_save(jsonb)'::regprocedure,
  'btrim(p ->> ''question''), coalesce(nullif(p ->> ''model'', ''''), ''careful''), coalesce((p ->> ''batch'')::boolean, true), coalesce((p ->> ''hold'')::boolean, true), v_close, auth.uid())',
  'btrim(p ->> ''question''), ''careful'', true, coalesce((p ->> ''hold'')::boolean, true), v_close, auth.uid(), coalesce((p ->> ''collect'')::boolean, true))');
select private.patch_fn('public.mock_save(jsonb)'::regprocedure,
  'update public.mocks set closed = coalesce((p ->> ''closed'')::boolean, closed),',
  'update public.mocks set guidance = case when p ? ''guidance'' then nullif(btrim(left(p ->> ''guidance'', 3000)), '''') else guidance end, closed = coalesce((p ->> ''closed'')::boolean, closed),');

-- check every collected paper of a mock together, in the half-price batch
create or replace function public.mock_check_all(p_mock uuid) returns jsonb language plpgsql security definer set search_path to ''
as $$
declare n int; v_cap numeric := private.ai_setting('ai_budget_rs', '0')::numeric; v_est numeric;
begin
  if not private.is_admin() then return jsonb_build_object('ok', false, 'reason', 'not_allowed'); end if;
  select count(*) into n from public.submissions where mock_id = p_mock and mock_wait;
  if n = 0 then return jsonb_build_object('ok', false, 'reason', 'none'); end if;
  v_est := n * 9;
  if v_cap > 0 and private.ai_month_cost() + v_est > v_cap then return jsonb_build_object('ok', false, 'reason', 'budget', 'need', v_est, 'left', greatest(0, v_cap - private.ai_month_cost())); end if;
  perform set_config('xa.system', '1', true);
  update public.submissions set mock_wait = false, batch_state = 'queued' where mock_id = p_mock and mock_wait;
  perform set_config('xa.system', '', true);
  update public.mocks set checked_at = now() where id = p_mock;
  perform private.ai_batch_kick('send');
  insert into public.activity_log (actor_id, actor_role, action, entity, entity_id, detail) values (auth.uid(), 'admin', 'mock.check_all', 'mock', p_mock::text, jsonb_build_object('n', n));
  return jsonb_build_object('ok', true, 'n', n, 'est', v_est);
end $$;

-- every paper of the mock Sir hasn't approved yet is checked again, with his notes, in the batch
create or replace function public.mock_recheck_rest(p_mock uuid) returns jsonb language plpgsql security definer set search_path to ''
as $$
declare n int; v_cap numeric := private.ai_setting('ai_budget_rs', '0')::numeric; v_est numeric;
begin
  if not private.is_admin() then return jsonb_build_object('ok', false, 'reason', 'not_allowed'); end if;
  if not exists (select 1 from public.mocks where id = p_mock and nullif(btrim(guidance), '') is not null) then return jsonb_build_object('ok', false, 'reason', 'no_notes'); end if;
  select count(*) into n from public.submissions where mock_id = p_mock and status in ('ai_done', 'pending_review') and recheck_state is distinct from 'running';
  if n = 0 then return jsonb_build_object('ok', false, 'reason', 'none'); end if;
  v_est := n * 9;
  if v_cap > 0 and private.ai_month_cost() + v_est > v_cap then return jsonb_build_object('ok', false, 'reason', 'budget', 'need', v_est, 'left', greatest(0, v_cap - private.ai_month_cost())); end if;
  perform set_config('xa.system', '1', true);
  update public.submissions set ai_first = coalesce(ai_first, jsonb_build_object('marks', ai_marks, 'max', ai_max, 'feedback', ai_feedback, 'model_answer', ai_model_answer, 'model', ai_model, 'cost_rs', ai_cost_rs)),
    status = 'marking', batch_state = 'queued', batch_tries = 0
  where mock_id = p_mock and status in ('ai_done', 'pending_review') and recheck_state is distinct from 'running';
  perform set_config('xa.system', '', true);
  update public.mocks set rechecked_at = now() where id = p_mock;
  perform private.ai_batch_kick('send');
  insert into public.activity_log (actor_id, actor_role, action, entity, entity_id, detail) values (auth.uid(), 'admin', 'mock.recheck_rest', 'mock', p_mock::text, jsonb_build_object('n', n));
  return jsonb_build_object('ok', true, 'n', n, 'est', v_est);
end $$;

-- ask the AI to turn Sir's corrections on this mock's first papers into notes for the rest
create or replace function public.mock_notes_from_fixes(p_mock uuid) returns jsonb language plpgsql security definer set search_path to ''
as $$
declare n int;
begin
  if not private.is_admin() then return jsonb_build_object('ok', false, 'reason', 'not_allowed'); end if;
  select count(*) into n from public.marking_corrections c join public.submissions s on s.id = c.submission_id where s.mock_id = p_mock;
  if n < 2 then return jsonb_build_object('ok', false, 'reason', 'few', 'n', n); end if;
  perform net.http_post(url := 'https://xgrqzlfmnkdosbaahkvn.supabase.co/functions/v1/ai-mark', body := jsonb_build_object('mock_notes', p_mock),
    headers := jsonb_build_object('Content-Type', 'application/json', 'x-ai-secret', private.ai_setting('ai_hook_secret', '')), timeout_milliseconds := 5000);
  return jsonb_build_object('ok', true, 'n', n);
end $$;

create or replace function public.ai_unchecked_set(p_n int) returns jsonb language plpgsql security definer set search_path to ''
as $$
begin
  if not private.is_admin() then return jsonb_build_object('ok', false, 'reason', 'not_allowed'); end if;
  if p_n not between 0 and 3 then return jsonb_build_object('ok', false, 'reason', 'n'); end if;
  insert into private.settings values ('ai_unchecked_tests', p_n::text) on conflict (key) do update set value = excluded.value;
  return jsonb_build_object('ok', true, 'n', p_n);
end $$;

revoke execute on function public.mock_check_all(uuid), public.mock_recheck_rest(uuid), public.mock_notes_from_fixes(uuid), public.ai_unchecked_set(int) from public, anon;
grant execute on function public.mock_check_all(uuid), public.mock_recheck_rest(uuid), public.mock_notes_from_fixes(uuid), public.ai_unchecked_set(int) to authenticated;
