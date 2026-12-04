-- =====================================================================================
-- 0043 · Tests wait for the 12 am / 12 pm batch, practice goes every 3 hours
--   A test (and a mock paper, or Sir's own check sent to the batch) now waits with batch_state 'later'.
--   The checker only picks up 'queued' answers, so the 3-hourly practice batches leave tests alone.
--   At 12 am and 12 pm (ai-batch-tests) every 'later' answer becomes 'queued' and the whole queue
--   is sent. "Check waiting answers now" and switching the test batch off release them too.
--   Students still see 'queued' for both (my_checks / my_mocks show any batch_state as queued).
--   (The 'only' option 0042 added to ai_batch_kick isn't used: the live checker reads only 'queued'.)
-- =====================================================================================
alter table public.submissions drop constraint if exists submissions_batch_state_check;
alter table public.submissions add constraint submissions_batch_state_check
  check (batch_state is null or batch_state in ('queued', 'later', 'sent'));

-- new tests, mock papers and Sir's batch checks wait for 12 o'clock
select private.patch_fn('public.submission_guard()'::regprocedure,
  $f$if v_mk.collect then new.mock_wait := true; else new.batch_state := 'queued'; end if;$f$,
  $f$if v_mk.collect then new.mock_wait := true; else new.batch_state := 'later'; end if;$f$);
select private.patch_fn('public.submission_guard()'::regprocedure,
  $f$if coalesce(current_setting('xa.batch', true), '') = '1' then new.batch_state := 'queued'; end if;$f$,
  $f$if coalesce(current_setting('xa.batch', true), '') = '1' then new.batch_state := 'later'; end if;$f$);
select private.patch_fn('public.submission_guard()'::regprocedure,
  $f$if private.ai_setting('ai_test_batch', 'on') = 'on' then new.batch_state := 'queued'; end if;$f$,
  $f$if private.ai_setting('ai_test_batch', 'on') = 'on' then new.batch_state := 'later'; end if;$f$);
select private.patch_fn('public.submission_guard()'::regprocedure,
  'practice waits for the 9 pm half-price batch too', 'practice waits for the next 3-hourly half-price batch too');

-- move everything waiting for 12 o'clock into the queue
create or replace function private.ai_batch_release_later() returns int language plpgsql security definer set search_path to ''
as $$
declare n int;
begin
  perform set_config('xa.system', '1', true);
  update public.submissions set batch_state = 'queued' where batch_state = 'later' and status = 'marking';
  get diagnostics n = row_count;
  perform set_config('xa.system', '', true);
  return n;
end $$;
revoke execute on function private.ai_batch_release_later() from public, anon, authenticated;

-- every 10 minutes: collect finished batches, and send answers being tried again (or everything when
-- Sir has switched the batch off). At 12 am and 12 pm (p_evening): release the tests and send it all.
create or replace function private.ai_batch_tick(p_evening boolean default false) returns void language plpgsql security definer set search_path to ''
as $$
declare v_off boolean := private.ai_setting('ai_test_batch', 'on') <> 'on';
begin
  if exists (select 1 from public.ai_batches where state = 'sent') then perform private.ai_batch_kick('poll'); end if;
  if p_evening or v_off then perform private.ai_batch_release_later(); end if;
  if not exists (select 1 from public.submissions where batch_state = 'queued' and status = 'marking') then return; end if;
  if p_evening or v_off
     or exists (select 1 from public.submissions where batch_state = 'queued' and status = 'marking' and batch_tries > 0) then
    perform private.ai_batch_kick('send');
  end if;
end $$;

-- every 3 hours between the test times: send the queue (practice, retries, mock "check all")
create or replace function private.ai_batch_practice() returns void language plpgsql security definer set search_path to ''
as $$
begin
  if exists (select 1 from public.submissions where batch_state = 'queued' and status = 'marking') then
    perform private.ai_batch_kick('send');
  end if;
end $$;
revoke execute on function private.ai_batch_practice() from public, anon, authenticated;

-- Sir's "Check waiting answers now": tests too
create or replace function public.ai_batch_now() returns jsonb language plpgsql security definer set search_path to ''
as $$
declare n int;
begin
  if not private.is_admin() then return jsonb_build_object('ok', false, 'reason', 'not_allowed'); end if;
  perform private.ai_batch_release_later();
  select count(*) into n from public.submissions where batch_state = 'queued' and status = 'marking';
  if n = 0 then return jsonb_build_object('ok', false, 'reason', 'none'); end if;
  perform private.ai_batch_kick('send');
  insert into public.activity_log (actor_id, actor_role, action, entity, detail) values (auth.uid(), 'admin', 'ai.batch_now', 'settings', jsonb_build_object('n', n));
  return jsonb_build_object('ok', true, 'n', n);
end $$;

create or replace function public.ai_batch_status() returns jsonb language sql stable security definer set search_path to ''
as $$
  select case when not private.is_admin() then jsonb_build_object('ok', false) else jsonb_build_object('ok', true,
    'batch', private.ai_setting('ai_test_batch', 'on') = 'on',
    'hold', private.ai_setting('ai_hold', 'off') = 'on',
    'practice', private.ai_setting('ai_practice_batch', 'half'),
    'practice_now', private.practice_batch_now(),
    'queued', (select count(*) from public.submissions where batch_state in ('queued', 'later') and status = 'marking'),
    'queued_practice', (select count(*) from public.submissions where batch_state = 'queued' and status = 'marking'),
    'queued_tests', (select count(*) from public.submissions where batch_state = 'later' and status = 'marking'),
    'next', public.ai_batch_times(),
    'sent', (select count(*) from public.submissions where batch_state = 'sent'),
    'held', (select count(*) from public.submissions where held),
    'unchecked_month', (select count(*) from public.submissions where unchecked_why is not null and created_at >= private.ai_month_start()),
    'unchecked_per', private.ai_setting('ai_unchecked_tests', '1')::int,
    'test_alert_at', private.ai_setting('test_alert_at', '100')::int,
    'last', (select jsonb_build_object('at', created_at, 'n', n, 'state', state, 'ended', ended_at) from public.ai_batches order by created_at desc limit 1)) end
$$;

-- tests already waiting go to 'later' so tonight's 3-hourly practice runs leave them for 12 o'clock
do $$ begin
  perform set_config('xa.system', '1', true);
  update public.submissions set batch_state = 'later' where batch_state = 'queued' and status = 'marking' and (mode = 'test' or by_sir) and batch_tries = 0;
  perform set_config('xa.system', '', true);
end $$;
