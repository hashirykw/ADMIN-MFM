-- 0066 · once half of the month's AI budget is used, nothing is checked straight away at full price:
-- every check (practice, tests, Sir's and the TAs' own checks, and a retry after a failed batch) waits for
-- the next half-price batch, even if Sir switched batching off or unticked "half price".
create or replace function private.ai_half_used() returns boolean
language sql stable security definer set search_path to ''
as $$
  select private.ai_setting('ai_budget_rs', '0')::numeric > 0
     and private.ai_month_cost() >= private.ai_setting('ai_budget_rs', '0')::numeric * 0.5
$$;
create or replace function private.ai_batch_on() returns boolean
language sql stable security definer set search_path to ''
as $$ select private.ai_setting('ai_test_batch', 'on') = 'on' or private.ai_half_used() $$;
revoke execute on function private.ai_half_used(), private.ai_batch_on() from public, anon, authenticated;

select private.patch_fn('public.ai_config()'::regprocedure,
  $a$'test_batch', private.ai_setting('ai_test_batch', 'on') = 'on',$a$,
  $a$'test_batch', private.ai_batch_on(), 'half_used', private.ai_half_used(),$a$);
select private.patch_fn('private.practice_batch_now()'::regprocedure,
  $a$select private.ai_setting('ai_test_batch', 'on') = 'on' and case$a$,
  $a$select private.ai_half_used() or private.ai_batch_on() and case$a$);
select private.patch_fn('private.ai_batch_tick(boolean)'::regprocedure,
  $a$v_off boolean := private.ai_setting('ai_test_batch', 'on') <> 'on';$a$,
  $a$v_off boolean := not private.ai_batch_on();$a$);
select private.patch_fn('public.ai_batch_status()'::regprocedure,
  $a$'batch', private.ai_setting('ai_test_batch', 'on') = 'on',$a$,
  $a$'batch', private.ai_batch_on(), 'half_used', private.ai_half_used(),$a$);
-- Sir's / a TA's own check: half price whatever was ticked, once half the budget is used
select private.patch_fn('public.sir_check(jsonb)'::regprocedure,
  E'begin\n  v_want := case',
  E'begin\n  if private.ai_half_used() then p := jsonb_set(coalesce(p, \'{}\'::jsonb), \'{batch}\', \'true\'::jsonb); end if;\n  v_want := case');
