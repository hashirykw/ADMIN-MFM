-- 0102 · Staff-only functions can no longer be called by a signed-out visitor (19 Dec 2026)
-- Every one of these already refuses anyone who isn't Sir or an assistant (they check inside and answer
-- "not_allowed"), so nothing changes for real users. This is a second lock: a visitor with the public key
-- can't even reach them now. Signed-in users keep EXECUTE (the checks inside still decide), and the
-- server (service_role) keeps it for edge functions and cron.
do $$
declare
  f record;
  names text[] := array[
    'ai_batch_now','ai_batch_set','ai_batch_status','ai_billing','ai_credit_add','ai_credit_remove','ai_release_held',
    'ai_test_return_set','batch_schedule','branch_set','branch_unset','campus_code_new','campus_codes_list','campus_overview',
    'class_check_now','class_list','class_new','class_release','event_signups','events_admin','gate_approve','gate_list',
    'gate_release','gate_return','lecture_feedback_of','lecture_feedback_summary','lectures_bulk_add','papers_of_month',
    'pay_details_set','query_selfie','query_verify','ta_extra_left','test_batch_hours_set','can_upload_tests'];
  n int := 0;
begin
  for f in
    select p.oid::regprocedure as sig
    from pg_proc p join pg_namespace s on s.oid = p.pronamespace
    where s.nspname = 'public' and p.proname = any (names)
  loop
    execute format('revoke execute on function %s from public, anon', f.sig);
    execute format('grant execute on function %s to authenticated, service_role', f.sig);
    n := n + 1;
  end loop;
  if n < array_length(names, 1) then
    raise exception '0102: expected at least % functions, found %', array_length(names, 1), n;
  end if;
end $$;
