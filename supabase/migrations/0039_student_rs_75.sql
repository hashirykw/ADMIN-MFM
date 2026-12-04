-- Per-student safety ceiling Rs 75 (Sir's choice), down from 120. To keep all 5 practice checks + 1 test on the
-- careful AI inside it, ai_reserve now keeps a realistic amount aside for the test (at most Rs 9, a careful check
-- in the half-price batch) and lets a check go ahead when 80% of its worst-case booking fits (real checks cost
-- about 70% of the worst case; the booking is replaced by the real cost afterwards).
update private.settings set value = '75' where key = 'ai_student_rs';
select private.patch_fn('public.ai_reserve(uuid,text,jsonb)'::regprocedure,
  'v_tests_left * private.ai_check_value()', 'v_tests_left * least(private.ai_check_value(), 9)');
select private.patch_fn('public.ai_reserve(uuid,text,jsonb)'::regprocedure,
  'v_w > 0 and v_w <= v_room', 'v_w > 0 and v_w * 0.8 <= v_room');
