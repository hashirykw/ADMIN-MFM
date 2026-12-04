-- 0065 · a check that failed (the AI's reply was cut off, the API was down...) gave the student nothing,
-- so it no longer counts against the student's own monthly money. It still counts in the academy's
-- monthly total (ai_month_cost), which is what Sir pays. A booking still in progress (pending) counts,
-- so two checks can't both squeeze into the same rupees.
create or replace function private.ai_student_spent(p_student uuid)
 returns numeric
 language sql
 stable security definer
 set search_path to ''
as $function$
  select coalesce(sum(cost_rs), 0) from public.ai_usage
  where student_id = p_student and kind = 'check' and at >= private.ai_month_start() and (ok or pending)
$function$;
