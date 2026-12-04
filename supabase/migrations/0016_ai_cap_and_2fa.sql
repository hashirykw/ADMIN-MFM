-- =====================================================================================
-- 0016 · A hard money cap per student, and a 6-digit code from Sir's phone
--
-- MONEY
--   Every student can spend at most Rs 6 per AI check in a month: Rs 60 for the usual 10.
--   Before each check the server books the most that check could possibly cost
--   (exact input tokens + the longest reply allowed). The booking only goes through if it
--   leaves Rs 1 for each of the student's checks still to come. If the strong model
--   (Sonnet) doesn't fit, the cheap one (Haiku) is booked instead; if even that doesn't fit,
--   the answer goes to Sir. So a student can never cost more than Rs 60, whatever they send.
--   Bookings happen one at a time (a lock), so two answers sent at once can't both sneak in.
--
-- SIR'S ACCOUNT
--   Once Sir turns on 2-step sign-in (an authenticator app), every Sir-only power in the
--   database needs a session that has passed the 6-digit code. A stolen password alone
--   opens nothing.
--   Anything that can cost more money (turning AI on, a higher limit, a bigger budget,
--   removing the budget) ALWAYS needs 2-step sign-in, has fixed ceilings that can't be
--   raised from the panel at all, is limited to 40 changes a day, and leaves Sir a
--   notification. Lowering anything or turning AI off is always one tap.
-- =====================================================================================

-- ------------------------------------------------------------------ 2-step sign-in
create or replace function private.has_2fa(p_uid uuid) returns boolean
language sql stable security definer set search_path = '' as $$
  select exists (select 1 from auth.mfa_factors f where f.user_id = p_uid and f.status = 'verified')
$$;
create or replace function private.aal2() returns boolean
language sql stable set search_path = '' as $$
  select coalesce(auth.jwt() ->> 'aal', '') = 'aal2'
$$;

-- Sir counts as Sir only if this session passed the code (once 2-step sign-in is on)
create or replace function private.is_admin() returns boolean
language sql stable security definer set search_path = '' as $$
  select coalesce((select p.role = 'admin' from public.profiles p where p.id = auth.uid() and p.status = 'active'), false)
     and (private.aal2() or not private.has_2fa(auth.uid()))
$$;
create or replace function private.my_role() returns text
language sql stable security definer set search_path = '' as $$
  select case when p.role = 'admin' and not private.aal2() and private.has_2fa(p.id) then 'admin_locked' else p.role end
  from public.profiles p where p.id = auth.uid() and p.status = 'active'
$$;
-- for anything that costs money: Sir, with 2-step sign-in on AND used in this session
create or replace function private.is_admin_strong() returns boolean
language sql stable security definer set search_path = '' as $$
  select private.is_admin() and private.aal2() and private.has_2fa(auth.uid())
$$;
revoke execute on function private.has_2fa(uuid), private.aal2(), private.is_admin_strong() from public, anon, authenticated;

-- the admin-users function asks this with the caller's id and token level
create or replace function public.admin_session_ok(p_uid uuid, p_aal text) returns boolean
language sql stable security definer set search_path = '' as $$
  select p_aal = 'aal2' or not private.has_2fa(p_uid)
$$;
revoke execute on function public.admin_session_ok(uuid, text) from public, anon, authenticated;
grant  execute on function public.admin_session_ok(uuid, text) to service_role;

-- touch_session tells the panel when the code is still needed
create or replace function public.touch_session() returns jsonb
language plpgsql security definer set search_path = '' as $$
declare v_last timestamptz; v_p public.profiles;
begin
  select * into v_p from public.profiles where id = auth.uid();
  if v_p.id is null then return jsonb_build_object('ok', false); end if;
  v_last := v_p.last_seen_at;
  update public.profiles set last_seen_at = now() where id = auth.uid();
  if v_last is null or v_last < now() - interval '15 minutes' then
    insert into public.activity_log (actor_id, actor_role, action) values (auth.uid(), v_p.role, 'signin');
  end if;
  return jsonb_build_object('ok', true, 'role', v_p.role, 'status', v_p.status, 'name', v_p.full_name, 'login_id', v_p.login_id,
    'two_step', private.has_2fa(v_p.id), 'code_needed', private.has_2fa(v_p.id) and not private.aal2());
end $$;

-- ------------------------------------------------------------------ money per student
alter table public.ai_usage add column if not exists pending boolean not null default false;

create or replace function private.ai_student_spent(p_student uuid) returns numeric
language sql stable security definer set search_path = '' as $$
  select coalesce(sum(cost_rs), 0) from public.ai_usage where student_id = p_student and at >= private.ai_month_start()
$$;
-- Rs 6 a check, fixed here (not a setting): 10 checks = Rs 60
create or replace function private.ai_student_budget(p_student uuid) returns numeric
language sql stable security definer set search_path = '' as $$
  select private.ai_limit_for(p_student) * 6.0
$$;
revoke execute on function private.ai_student_spent(uuid), private.ai_student_budget(uuid) from public, anon, authenticated;

-- the gate on every new answer: limit, Sir's monthly budget, and the student's Rs 60
create or replace function public.submission_guard() returns trigger
language plpgsql security definer set search_path = '' as $$
declare v_budget numeric;
begin
  if tg_op = 'INSERT' then
    select s.campus_id, s.syllabus into new.campus_id, new.syllabus from public.students s where s.id = new.student_id;
    new.final_marks := null; new.reviewed_by := null; new.reviewed_at := null; new.created_at := now();
    new.paper := left(new.paper, 160);
    new.ai_marks := null; new.ai_max := null; new.ai_feedback := null; new.ai_model_answer := null;
    new.ai_model := null; new.ai_cost_rs := null; new.ai_counted := false; new.teacher_comment := null;
    new.status := 'pending_review';                      -- AI off, or no money left: Sir / assistants mark it
    if private.ai_setting('ai_marking', 'off') = 'on' then
      v_budget := private.ai_setting('ai_budget_rs', '0')::numeric;
      if private.ai_used(new.student_id) >= private.ai_limit_for(new.student_id) then
        raise exception 'ai_limit' using errcode = 'P0001',
          hint = 'You have used all ' || private.ai_limit_for(new.student_id) || ' AI checks this month.';
      elsif (v_budget > 0 and private.ai_month_cost() >= v_budget)
         or private.ai_student_spent(new.student_id) >= private.ai_student_budget(new.student_id) - 1 then
        null;                                            -- money reached: hand-marked, check not used
      else
        new.status := 'marking'; new.ai_counted := true;
      end if;
    end if;
  else
    new.student_id := old.student_id; new.campus_id := old.campus_id; new.created_at := old.created_at;
    if auth.uid() is not null then
      new.ai_counted := old.ai_counted; new.ai_cost_rs := old.ai_cost_rs; new.ai_model := old.ai_model;
    end if;
    if new.status in ('approved','returned') and old.status not in ('approved','returned') then
      new.reviewed_by := auth.uid(); new.reviewed_at := now();
    end if;
  end if;
  return new;
end $$;

-- book the most a check could cost, before calling Claude (server only)
--   p_options: [{model, worst, max_out}, ...] best first
create or replace function public.ai_reserve(p_sub uuid, p_task text, p_options jsonb) returns jsonb
language plpgsql security definer set search_path = '' as $$
declare s public.submissions; v_spent numeric; v_budget numeric; v_after int; v_room numeric;
        v_cap numeric; v_total numeric; o jsonb; v_w numeric; v_id bigint;
begin
  select * into s from public.submissions where id = p_sub;
  if s.id is null or s.status <> 'marking' then return jsonb_build_object('ok', false, 'reason', 'gone'); end if;
  perform pg_advisory_xact_lock(hashtextextended('ai-money', 0));      -- one booking at a time
  v_spent  := private.ai_student_spent(s.student_id);
  v_budget := private.ai_student_budget(s.student_id);
  v_after  := greatest(0, private.ai_limit_for(s.student_id) - private.ai_used(s.student_id));   -- checks still to come
  v_room   := v_budget - v_spent - v_after * 1.0;                       -- keep Rs 1 for each of them
  v_cap    := private.ai_setting('ai_budget_rs', '0')::numeric;
  v_total  := private.ai_month_cost();
  for o in select value from jsonb_array_elements(coalesce(p_options, '[]')) loop
    v_w := (o ->> 'worst')::numeric;
    if v_w is not null and v_w > 0 and v_w <= v_room and (v_cap = 0 or v_total + v_w <= v_cap) then
      insert into public.ai_usage (submission_id, student_id, model, task, cost_rs, ok, pending, note)
      values (s.id, s.student_id, left(o ->> 'model', 60), left(p_task, 30), v_w, true, true, 'booked')
      returning id into v_id;
      return jsonb_build_object('ok', true, 'id', v_id, 'model', o ->> 'model', 'max_out', (o ->> 'max_out')::int, 'room', round(v_room, 2));
    end if;
  end loop;
  return jsonb_build_object('ok', false, 'reason', 'student_budget', 'room', round(v_room, 2));
end $$;
-- the real cost replaces the booking (server only)
create or replace function public.ai_settle(p_id bigint, p_in int, p_out int, p_cost numeric, p_ok boolean, p_note text) returns void
language sql security definer set search_path = '' as $$
  update public.ai_usage set input_tokens = greatest(0, p_in), output_tokens = greatest(0, p_out),
    cost_rs = greatest(0, p_cost), ok = p_ok, pending = false, note = left(p_note, 300)
  where id = p_id and pending
$$;
revoke execute on function public.ai_reserve(uuid, text, jsonb), public.ai_settle(bigint, int, int, numeric, boolean, text) from public, anon, authenticated;
grant  execute on function public.ai_reserve(uuid, text, jsonb), public.ai_settle(bigint, int, int, numeric, boolean, text) to service_role;

-- ------------------------------------------------------------------ Sir's controls, locked down
create or replace function private.ai_raise_ok() returns text
language sql stable security definer set search_path = '' as $$
  select case
    when not private.is_admin() then 'not_allowed'
    when not private.has_2fa(auth.uid()) then 'need_2fa'
    when not private.aal2() then 'need_code'
    when (select count(*) from public.activity_log where actor_id = auth.uid() and action = 'ai.raise'
          and at > now() - interval '24 hours') >= 40 then 'slow_down'
    else null end
$$;
revoke execute on function private.ai_raise_ok() from public, anon, authenticated;

create or replace function public.ai_admin_set(p_on boolean default null, p_limit int default null, p_budget numeric default null) returns jsonb
language plpgsql security definer set search_path = '' as $$
declare v_on boolean := private.ai_setting('ai_marking', 'off') = 'on';
        v_lim int := private.ai_setting('ai_limit_default', '10')::int;
        v_bud numeric := private.ai_setting('ai_budget_rs', '0')::numeric;
        v_raise boolean; v_why text; v_what text;
begin
  if not private.is_admin() then return jsonb_build_object('ok', false, 'reason', 'not_allowed'); end if;
  -- fixed ceilings: no one can go past these from the panel
  if p_limit is not null and (p_limit < 0 or p_limit > 20) then return jsonb_build_object('ok', false, 'reason', 'limit', 'max', 20); end if;
  if p_budget is not null and (p_budget < 0 or p_budget > 100000) then return jsonb_build_object('ok', false, 'reason', 'budget', 'max', 100000); end if;
  v_raise := (p_on is true and not v_on)
          or (p_limit is not null and p_limit > v_lim)
          or (p_budget is not null and ((p_budget = 0 and v_bud > 0) or (v_bud > 0 and p_budget > v_bud)));
  if v_raise then
    v_why := private.ai_raise_ok();
    if v_why is not null then return jsonb_build_object('ok', false, 'reason', v_why); end if;
  end if;
  if p_on is not null then
    insert into private.settings values ('ai_marking', case when p_on then 'on' else 'off' end) on conflict (key) do update set value = excluded.value;
  end if;
  if p_limit is not null then
    insert into private.settings values ('ai_limit_default', p_limit::text) on conflict (key) do update set value = excluded.value;
  end if;
  if p_budget is not null then
    insert into private.settings values ('ai_budget_rs', round(p_budget)::text) on conflict (key) do update set value = excluded.value;
  end if;
  insert into public.activity_log (actor_id, actor_role, action, entity, detail)
  values (auth.uid(), 'admin', case when v_raise then 'ai.raise' else 'ai.settings' end, 'settings',
          jsonb_strip_nulls(jsonb_build_object('on', p_on, 'limit', p_limit, 'budget_rs', p_budget)));
  if v_raise then
    v_what := concat_ws(', ', case when p_on is true then 'AI checking turned on' end,
                              case when p_limit is not null then 'default limit ' || v_lim || ' → ' || p_limit end,
                              case when p_budget is not null then 'monthly budget ' || case when p_budget = 0 then 'removed' else 'Rs ' || round(p_budget) end end);
    perform public.notify_admins('security', 'AI settings raised', v_what || '. If this wasn''t you, change your password now.', null);
  end if;
  return jsonb_build_object('ok', true);
end $$;

create or replace function public.set_student_ai_limit(p_student uuid, p_limit int) returns jsonb
language plpgsql security definer set search_path = '' as $$
declare v_now int; v_new int; v_why text; v_name text;
begin
  if not private.is_admin() then return jsonb_build_object('ok', false, 'reason', 'not_allowed'); end if;
  if p_limit is not null and (p_limit < 0 or p_limit > 30) then return jsonb_build_object('ok', false, 'reason', 'limit', 'max', 30); end if;
  if not exists (select 1 from public.students where id = p_student) then return jsonb_build_object('ok', false, 'reason', 'not_found'); end if;
  v_now := private.ai_limit_for(p_student);
  v_new := coalesce(p_limit, private.ai_setting('ai_limit_default', '10')::int);
  if v_new > v_now then
    v_why := private.ai_raise_ok();
    if v_why is not null then return jsonb_build_object('ok', false, 'reason', v_why); end if;
  end if;
  update public.students set ai_limit = p_limit where id = p_student;
  insert into public.activity_log (actor_id, actor_role, action, entity, entity_id, detail)
  values (auth.uid(), 'admin', case when v_new > v_now then 'ai.raise' else 'ai.student_limit' end, 'student', p_student::text,
          jsonb_build_object('limit', p_limit, 'from', v_now, 'to', v_new));
  if v_new > v_now then
    select full_name into v_name from public.profiles where id = p_student;
    perform public.notify_admins('security', 'AI limit raised', coalesce(v_name, 'A student') || ': ' || v_now || ' → ' || v_new
      || ' checks this month. If this wasn''t you, change your password now.', null);
  end if;
  return jsonb_build_object('ok', true, 'limit', private.ai_limit_for(p_student), 'used', private.ai_used(p_student));
end $$;

-- ------------------------------------------------------------------ what Sir sees
create or replace function public.ai_admin() returns jsonb
language plpgsql stable security definer set search_path = '' as $$
declare m0 timestamptz := private.ai_month_start(); d_in int; d_all int;
begin
  if not private.is_admin() then return jsonb_build_object('ok', false); end if;
  d_in := greatest(1, extract(day from (now() at time zone 'Asia/Karachi'))::int);
  d_all := extract(day from (date_trunc('month', now() at time zone 'Asia/Karachi') + interval '1 month - 1 day'))::int;
  return jsonb_build_object('ok', true,
    'on', private.ai_setting('ai_marking', 'off') = 'on',
    'limit_default', private.ai_setting('ai_limit_default', '10')::int,
    'budget_rs', private.ai_setting('ai_budget_rs', '0')::numeric,
    'rs_per_check', 6, 'max_limit_default', 20, 'max_limit_student', 30, 'max_budget', 100000,
    'two_step', private.has_2fa(auth.uid()), 'code_ok', private.aal2(),
    'month_start', m0, 'day', d_in, 'days_in_month', d_all,
    'cost_rs', private.ai_month_cost(),
    'forecast_rs', round(private.ai_month_cost() / d_in * d_all),
    'checks', (select count(*) from public.ai_usage where at >= m0 and ok and not pending),
    'failed', (select count(*) from public.ai_usage where at >= m0 and not ok),
    'cheap', (select count(*) from public.ai_usage where at >= m0 and ok and not pending and model like 'claude-haiku%' and task <> 'short'),
    'by_task', coalesce((select jsonb_agg(jsonb_build_object('task', coalesce(task, 'other'), 'n', n, 'cost_rs', c) order by n desc)
      from (select task, count(*) n, sum(cost_rs) c from public.ai_usage where at >= m0 and ok group by task) t), '[]'),
    'by_model', coalesce((select jsonb_agg(jsonb_build_object('model', model, 'n', n, 'cost_rs', c) order by c desc)
      from (select model, count(*) n, sum(cost_rs) c from public.ai_usage where at >= m0 group by model) t), '[]'),
    'daily', coalesce((select jsonb_agg(jsonb_build_object('d', d, 'n', n, 'cost_rs', c) order by d)
      from (select (at at time zone 'Asia/Karachi')::date d, count(*) n, sum(cost_rs) c from public.ai_usage where at >= m0 and ok group by 1) t), '[]'),
    'students', coalesce((select jsonb_agg(x order by (x->>'used')::int desc, x->>'name') from (
        select jsonb_build_object('id', st.id, 'name', p.full_name, 'login_id', p.login_id, 'campus', c.name,
          'used', private.ai_used(st.id), 'limit', private.ai_limit_for(st.id), 'custom', st.ai_limit is not null,
          'cost_rs', private.ai_student_spent(st.id), 'budget_rs', private.ai_student_budget(st.id)) x
        from public.students st join public.profiles p on p.id = st.id and p.status = 'active'
        left join public.campuses c on c.id = st.campus_id
        where exists (select 1 from public.submissions s where s.student_id = st.id and s.ai_counted and s.created_at >= m0)
           or st.ai_limit is not null) t), '[]'));
end $$;

create or replace function public.student_ai(p_student uuid) returns jsonb
language sql stable security definer set search_path = '' as $$
  select case when private.is_admin() then jsonb_build_object('ok', true,
    'used', private.ai_used(p_student), 'limit', private.ai_limit_for(p_student),
    'custom', (select ai_limit is not null from public.students where id = p_student),
    'default', private.ai_setting('ai_limit_default', '10')::int,
    'cost_rs', private.ai_student_spent(p_student), 'budget_rs', private.ai_student_budget(p_student), 'max', 30)
  else jsonb_build_object('ok', false) end
$$;

-- ------------------------------------------------------------------ is the checker on? (public, for the AI checker page)
create or replace function public.ai_status() returns jsonb
language sql stable security definer set search_path = '' as $$
  select jsonb_build_object('on', private.ai_setting('ai_marking', 'off') = 'on')
$$;
revoke execute on function public.ai_status() from public;
grant  execute on function public.ai_status() to anon, authenticated;
