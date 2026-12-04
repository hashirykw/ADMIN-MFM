-- =====================================================================================
-- 0020 · Sir's two marking switches, and a hard Rs 60 a month per student
--
--   ai_precise  on/off  tests are checked by the careful (stronger) AI first; if the student's
--                       Rs 60 hasn't room for it, the test is checked by the standard AI instead
--   ai_direct   on/off  "rush mode": a test the AI is confident about goes straight to the student
--                       (approved, with a small "marked with AI" line); anything unsure still goes to Sir
--   ai_student_rs       Rs 60 for the usual 10 checks (0021 turns this into Rs 6 per check, so the
--                       only way past Rs 60 is Sir granting extra checks)
--
--   The student still sees 10 checks a month (10 circles); the rupees are the hard limit underneath.
--   Sir's rechecks stay on his own total (0019) and never touch a student's Rs 60.
-- =====================================================================================
insert into private.settings values ('ai_precise', 'off') on conflict (key) do nothing;
insert into private.settings values ('ai_direct', 'off') on conflict (key) do nothing;
insert into private.settings values ('ai_student_rs', '60') on conflict (key) do nothing;

alter table public.submissions add column if not exists ai_direct boolean not null default false;

-- one student's monthly money: never more than Rs 60, however many checks Sir allows them
create or replace function private.ai_student_budget(p_student uuid)
returns numeric language sql stable security definer set search_path = '' as $$
  select least(60, greatest(0, private.ai_setting('ai_student_rs', '60')::numeric))
$$;

-- keep Rs 1.5 aside for each check the student still has (a standard check never costs more),
-- so one careful test can't eat the cheap checks they're owed
do $$
declare d text := pg_get_functiondef('public.ai_reserve'::regproc);
begin
  if position('v_after * 1.0' in d) > 0 then
    execute replace(d, 'v_after * 1.0', 'v_after * 1.5');
  end if;
end $$;

-- the marking function reads the switches with its secret
create or replace function public.ai_config()
returns jsonb language sql stable security definer set search_path = '' as $$
  select jsonb_build_object('secret', private.ai_setting('ai_hook_secret', ''),
    'precise', private.ai_setting('ai_precise', 'off') = 'on',
    'direct', private.ai_setting('ai_direct', 'off') = 'on')
$$;
revoke execute on function public.ai_config() from public, anon, authenticated;

-- Sir's card shows the switches
do $$
declare d text := pg_get_functiondef('public.ai_admin'::regproc);
begin
  if position('''precise''' in d) = 0 then
    d := replace(d, '''budget_rs'', private.ai_setting(''ai_budget_rs'', ''0'')::numeric,',
      '''budget_rs'', private.ai_setting(''ai_budget_rs'', ''0'')::numeric,
    ''precise'', private.ai_setting(''ai_precise'', ''off'') = ''on'',
    ''direct'', private.ai_setting(''ai_direct'', ''off'') = ''on'',
    ''student_rs'', private.ai_student_budget(null),
    ''direct_month'', (select count(*) from public.submissions where ai_direct and created_at >= m0),');
    execute d;
  end if;
end $$;

-- Sir flips the switches (admins only; neither raises what anyone can spend)
create or replace function public.ai_mode_set(p_precise boolean default null, p_direct boolean default null)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare v_was boolean := private.ai_setting('ai_direct', 'off') = 'on';
begin
  if not private.is_admin() then return jsonb_build_object('ok', false, 'reason', 'not_allowed'); end if;
  if p_precise is not null then
    insert into private.settings values ('ai_precise', case when p_precise then 'on' else 'off' end) on conflict (key) do update set value = excluded.value;
  end if;
  if p_direct is not null then
    insert into private.settings values ('ai_direct', case when p_direct then 'on' else 'off' end) on conflict (key) do update set value = excluded.value;
  end if;
  insert into public.activity_log (actor_id, actor_role, action, entity, detail)
  values (auth.uid(), 'admin', 'ai.mode', 'settings', jsonb_strip_nulls(jsonb_build_object('precise', p_precise, 'direct', p_direct)));
  if p_direct is true and not v_was then
    perform public.notify_admins('security', 'Rush mode is on',
      'Tests the AI is sure about now go straight to students. Turn it off in Papers when the rush is over.', null);
  end if;
  return jsonb_build_object('ok', true);
end $$;
revoke execute on function public.ai_mode_set(boolean, boolean) from public, anon;
grant execute on function public.ai_mode_set(boolean, boolean) to authenticated;

-- the student's 10 circles, and whether there's money left for an AI check
create or replace function public.my_ai_quota()
returns jsonb language sql stable security definer set search_path = '' as $$
  select case when private.my_role() = 'student' then jsonb_build_object('ok', true,
    'on', private.ai_setting('ai_marking', 'off') = 'on',
    'used', private.ai_used(auth.uid()), 'limit', private.ai_limit_for(auth.uid()),
    'room', private.ai_student_spent(auth.uid()) < private.ai_student_budget(auth.uid()) - 1.5)
  else jsonb_build_object('ok', false) end
$$;

-- the student's list: a result Sir didn't review himself carries the small "marked with AI" line
create or replace function public.my_checks()
returns jsonb language sql stable security definer set search_path = '' as $$
  select coalesce(jsonb_agg(x order by x->>'at' desc), '[]') from (
    select jsonb_build_object('id', s.id, 'paper', s.paper, 'mode', s.mode, 'status', s.status, 'at', s.created_at,
      'question_no', s.question_no, 'task', s.task, 'pages', coalesce(array_length(s.image_paths, 1), 0),
      'marks', case when s.status in ('approved', 'returned') then s.final_marks end,
      'max', case when s.status in ('approved', 'returned') then coalesce(s.max_marks, s.ai_max) end,
      'feedback', case when s.status in ('approved', 'returned') then s.ai_feedback end,
      'model_answer', case when s.status in ('approved', 'returned') then s.ai_model_answer end,
      'reason', case when s.status = 'incomplete' then s.returned_reason end,
      'by_ai', s.status = 'approved' and s.reviewed_by is null and s.ai_marks is not null,
      'comment', s.teacher_comment) x
    from public.submissions s
    where s.student_id = auth.uid() and private.my_role() = 'student'
    order by s.created_at desc limit 20) t
$$;

-- the panel can't fake the rush-mode flag
do $$
declare d text := pg_get_functiondef('public.submission_guard'::regproc);
begin
  if position('ai_direct' in d) = 0 then
    d := replace(d, 'new.recheck_cost_rs := null;', 'new.recheck_cost_rs := null; new.ai_direct := false;');
    d := replace(d, 'new.recheck_state := old.recheck_state; new.recheck_at := old.recheck_at;',
                    'new.recheck_state := old.recheck_state; new.recheck_at := old.recheck_at; new.ai_direct := old.ai_direct;');
    execute d;
  end if;
end $$;
