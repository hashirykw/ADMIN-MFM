-- 0101 · every batch within 30 minutes, and today's checker settings become the defaults
--   * assistants' and Sir's batch rechecks go at :05 and :35 (the cron already ran then; the booking time only used :35)
--   * finished batches are collected every 5 minutes (was 10), so a batch comes back sooner
--   * ai_defaults (what "Reset to defaults" restores) = the settings in use on 19 Dec 2026, incl. assistants: standard only
create or replace function private.ta_batch_next()
returns timestamptz language sql stable set search_path = '' as $$
  select case
    when now() < date_trunc('hour', now()) + interval '5 minutes' then date_trunc('hour', now()) + interval '5 minutes'
    when now() < date_trunc('hour', now()) + interval '35 minutes' then date_trunc('hour', now()) + interval '35 minutes'
    else date_trunc('hour', now()) + interval '65 minutes' end
$$;

do $mig$
declare d text := pg_get_functiondef('public.paper_recheck_batch'::regproc);
begin
  if position('''ready_by'', v_next + interval ''1 hour''' in d) = 0 then raise exception 'paper_recheck_batch changed'; end if;
  execute replace(d, '''ready_by'', v_next + interval ''1 hour''', '''ready_by'', v_next + interval ''30 minutes''');
end $mig$;

select cron.alter_job(jobid, schedule := '*/5 * * * *') from cron.job where jobname = 'ai-batch-tick';

insert into private.settings (key, value)
select 'ai_defaults', jsonb_object_agg(key, value)::text from private.settings
 where key in ('ai_hold','ai_direct','ai_marking','ai_precise','ai_budget_rs','ai_spot_rate','ai_model_test','ai_model_practice',
               'ai_student_rs','ai_test_batch','ai_test_limit','ai_limit_default','ai_practice_batch','ai_unchecked_tests',
               'ai_test_return','ai_ta_first_rs','ta_recheck','report_on','report_weeks')
on conflict (key) do update set value = excluded.value;
