-- 0089 · the page is /paper-checker (never "AI checker"); registered students' practice is always reviewed
--   * notification links point to /paper-checker (the old address redirects too)
--   * a registered student's practice check is always 'reviewed': an assistant approves it, no Quick, and the
--     23-hour automatic release is switched off (Quick will only be for the public free check)
do $mig$
declare f text; d text;
begin
  foreach f in array array['public.ai_grant_checks','public.check_request_decide','public.mock_save','public.spot_review','public.submission_route','public.ta_give_extra'] loop
    d := pg_get_functiondef(f::regproc);
    d := replace(d, '/ai-checker', '/paper-checker');
    execute d;
  end loop;
  d := pg_get_functiondef('public.submission_guard'::regproc);
  if position('and new.speed in (''quick'', ''reviewed'') then new.speed end;' in d) = 0 then raise exception 'submission_guard changed'; end if;
  d := replace(d, 'and new.speed in (''quick'', ''reviewed'') then new.speed end;', 'then ''reviewed'' end;');
  execute d;
end $mig$;

select cron.unschedule(jobid) from cron.job where jobname = 'practice-autorelease';
