-- 0048: practice answers go in the half-price batch every hour, around the clock (Pakistan time).
-- 12 am and 12 pm are already covered by the tests job (ai_batch_tick(true) also sends waiting practice),
-- so the practice job runs at every other hour. Karachi is UTC+5 with no daylight saving, so :00 UTC is :00 PKT.
select cron.alter_job((select jobid from cron.job where jobname = 'ai-batch-practice'), schedule := '0 0-6,8-18,20-23 * * *');

create or replace function public.ai_batch_times()
 returns jsonb language sql stable security definer set search_path to ''
as $function$
  with k as (select (now() at time zone 'Asia/Karachi') t)
  select jsonb_build_object(
    'practice', (select (date_trunc('hour', t) + interval '1 hour') at time zone 'Asia/Karachi' from k),
    'test', (select (date_trunc('hour', t) + make_interval(hours => 12 - extract(hour from t)::int % 12)) at time zone 'Asia/Karachi' from k))
$function$;

-- Sir's half-budget alert mentions the practice batch: say every hour
select private.patch_fn('private.ai_cap_watch()'::regprocedure,
  'practice answers also go in the half-price batch every 3 hours.',
  'practice answers also go in the half-price batch every hour.');
