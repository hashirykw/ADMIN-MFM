-- =====================================================================================
-- Safety check before this update (0058–0061) changes anything.
-- Every function this update replaces must still be as the repo has it after 0057, compared on its code
-- (comments and spacing ignored). On 26 Nov 2026 live_vs_repo.sql found the live database had 4 fixes the
-- repo didn't; they're now saved as 0055 and 0056, so live and the repo match. If something changes on
-- live again before this runs, nothing is changed and the error names the functions: run
-- supabase/checks/live_vs_repo.sql (read-only) to see them, so they can be folded into this update.
-- To run anyway (only after checking those differences), first run in the same session:
--     select set_config('xa.allow_drift', 'on', false);
-- =====================================================================================
-- (Sir Xahid's live-drift preflight check is not needed on a fresh MFM database)

-- Assistants could raise a student's AI allowance by editing the student row directly
-- (students_ta_upd lets them update their campus's students, and the guard only watched ai_limit).
-- A TA could set ai_extra / ai_extra_tests for the month and give a student hundreds of checks,
-- held back only by the whole site's monthly cap. Extra checks are Sir's call alone
-- (ai_give_extra and check_request_decide, both admin-only), so the guard now covers every
-- column that changes how much AI a student gets.
create or replace function public.student_ai_limit_guard()
returns trigger language plpgsql set search_path = '' as $$
begin
  if auth.uid() is not null and not private.is_admin()
     and (new.ai_limit is distinct from old.ai_limit
          or new.ai_extra is distinct from old.ai_extra
          or new.ai_extra_tests is distinct from old.ai_extra_tests
          or new.ai_extra_month is distinct from old.ai_extra_month) then
    raise exception 'only Sir can change AI limits' using errcode = '42501';
  end if;
  return new;
end $$;

-- These run from pg_cron or inside other functions, never from a browser. The private schema
-- isn't exposed by the API today, but if it ever were, anyone could call them (report_build hands
-- back any student's report). Remove the default execute grant from the web roles.
revoke execute on function private.ai_batch_tick(boolean) from public, anon, authenticated;
revoke execute on function private.ai_cap_watch() from public, anon, authenticated;
revoke execute on function private.class_tick() from public, anon, authenticated;
revoke execute on function private.reports_tick() from public, anon, authenticated;
revoke execute on function private.weekly_tick() from public, anon, authenticated;
revoke execute on function private.weekly_save(date) from public, anon, authenticated;
revoke execute on function private.week_stats(date) from public, anon, authenticated;
revoke execute on function private.report_build(uuid, date, date) from public, anon, authenticated;
revoke execute on function private.class_release_rows(uuid) from public, anon, authenticated;
