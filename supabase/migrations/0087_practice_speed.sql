-- 0087 · free practice checks: the student picks Quick or Reviewed
--
--   quick    → the AI checks it in the next half-price batch (about 1–2 hours) and it goes straight to the
--              student, no approval ("Checked by AI").
--   reviewed → the AI checks it, then an assistant (or Sir) approves it; if nobody has approved it 23 hours after it
--              was sent, it goes to the student on its own with the AI's marks.
-- Only for a student's own practice checks (not tests, mocks, assignments or Sir's own checks).

alter table public.submissions add column if not exists speed text check (speed in ('quick', 'reviewed'));
grant insert (speed), select (speed) on public.submissions to authenticated;

-- submission_guard: keep speed only on a student's own practice; staff can't change it; quick ones skip approval
do $mig$
declare d text := pg_get_functiondef('public.submission_guard'::regproc);
        a1 text := 'new.question_in_pages := coalesce(new.question_in_pages, false) and coalesce(array_length(new.image_paths, 1), 0) > 0;';
        a2 text := 'new.ta_gate := old.ta_gate;';
        a3 text := '    if not v_human and old.status = ''marking'' and new.status = ''approved'' and new.lecture_id is not null';
begin
  if position(a1 in d) = 0 or position(a2 in d) = 0 or position(a3 in d) = 0 then raise exception 'submission_guard changed: anchors not found'; end if;
  d := replace(d, a1, a1 || E'\n    new.speed := case when new.mode = ''practice'' and new.lecture_id is null and new.mock_id is null and new.speed in (''quick'', ''reviewed'') then new.speed end;');
  d := replace(d, a2, a2 || ' new.speed := old.speed;');
  d := replace(d, a3, E'    -- a Quick practice check goes straight to the student once the AI has marked it\n'
    || E'    if not v_human and old.status = ''marking'' and new.status in (''ai_done'', ''pending_review'') and new.mode = ''practice'' and new.speed = ''quick''\n'
    || E'       and not coalesce(new.by_sir, false) and new.mock_id is null and new.lecture_id is null and new.ai_marks is not null then\n'
    || E'      new.status := ''approved''; new.final_marks := new.ai_marks; new.ai_direct := true; new.held := false;\n'
    || E'    end if;\n' || a3);
  execute d;
end $mig$;

-- a Reviewed practice check nobody has approved 23 hours after it was sent goes to the student on its own
create or replace function private.practice_autorelease()
returns integer language plpgsql security definer set search_path = '' as $$
declare n integer;
begin
  perform set_config('xa.system', '1', true);
  update public.submissions
     set status = 'approved', final_marks = ai_marks, ai_direct = true, held = false
   where mode = 'practice' and speed is not null and status in ('ai_done', 'pending_review')
     and ai_marks is not null and created_at < now() - interval '23 hours'
     and not coalesce(case when recheck_by is not null then recheck_was_sir else by_sir end, false);
  get diagnostics n = row_count;
  perform set_config('xa.system', '', true);
  return n;
end $$;
revoke execute on function private.practice_autorelease() from public, anon, authenticated;

select cron.unschedule(jobid) from cron.job where jobname = 'practice-autorelease';
select cron.schedule('practice-autorelease', '*/15 * * * *', 'select private.practice_autorelease()');

-- the student's list shows which way each practice check goes
do $mig$
declare d text := pg_get_functiondef('public.my_checks'::regproc);
        a text := '''stage'', private.gate_stage(s),';
begin
  if position(a in d) = 0 then raise exception 'my_checks changed'; end if;
  if position('''speed'', s.speed' in d) = 0 then d := replace(d, a, '''speed'', s.speed, ' || a); execute d; end if;
end $mig$;
