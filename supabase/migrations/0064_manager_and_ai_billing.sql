-- =====================================================================================
-- 0064 · A manager, and a clearer AI bill
--   manager   an admin login marked is_manager: Sir's full control of the panel (students, TAs, papers, queries, campuses,
--             settings) and the same 2-step sign-in, but no AI money: no costs, budget, credit or per-student spend.
--             Only Sir changes roles, and only Sir pauses, deletes or resets a manager or admin.
--   billing   Sir's AI account at a glance: this month's dates, this month and last month, the monthly limit,
--             the credit loaded into the Claude account (top-ups) and what's left of it.
-- =====================================================================================

-- ---------------------------------------------------------------- the role
-- The manager is an admin login with is_manager set: every admin rule lets him in (full control), and the few
-- Sir-only things (AI money, staff roles) check private.is_sir(). Added as a flag so no existing rule is replaced.
alter table public.profiles add column if not exists is_manager boolean not null default false;

create or replace function private.is_sir() returns boolean
language sql stable security definer set search_path = '' as $$
  select coalesce((select p.role = 'admin' and not p.is_manager from public.profiles p where p.id = auth.uid() and p.status = 'active'), false)
     and private.aal2()
$$;
grant execute on function private.is_sir() to authenticated, anon;

-- the panel is told "manager", so it hides the money
select private.patch_fn('public.touch_session()'::regprocedure,
  $x$'role', v_p.role,$x$, $x$'role', case when v_p.is_manager then 'manager' else v_p.role end,$x$);

-- the manager gets the same notifications as Sir, except AI money and security alerts
create or replace function public.notify_admins(p_kind text, p_title text, p_body text default null, p_link text default null)
returns void language sql security definer set search_path = '' as $$
  insert into public.notifications (recipient_id, kind, title, body, link)
  select p.id, p_kind, p_title, p_body, p_link from public.profiles p
  where p.role = 'admin' and p.status = 'active' and not (p.is_manager and p_kind in ('ai', 'security'))
$$;

-- only Sir makes or unmakes a manager, changes anyone's role, or pauses an admin; nobody can make themselves Sir
create or replace function private.profile_role_guard() returns trigger
language plpgsql security definer set search_path = '' as $$
begin
  if auth.uid() is not null and coalesce(current_setting('xa.system', true), '') <> '1' and not private.is_sir() then
    if new.role is distinct from old.role or new.is_manager is distinct from old.is_manager
       or (old.role = 'admin' and (new.status is distinct from old.status or new.login_id is distinct from old.login_id)) then
      raise exception 'only Sir can change this' using errcode = '42501';
    end if;
  end if;
  return new;
end $$;
create or replace trigger profiles_role_guard before update on public.profiles for each row execute function private.profile_role_guard();

-- ---------------------------------------------------------------- AI money: Sir only
alter policy aiu_admin_read on public.ai_usage using (private.is_sir());
alter policy aib_admin_read on public.ai_batches using (private.is_sir());

select private.patch_fn('public.ai_admin_set(boolean, integer, numeric)'::regprocedure,
  $x$if p_budget is not null and (p_budget < 0$x$,
  $x$if p_budget is not null and not private.is_sir() then return jsonb_build_object('ok', false, 'reason', 'sir_only'); end if;
  if p_budget is not null and (p_budget < 0$x$);
select private.patch_fn('public.ai_models_set(text, text, integer, numeric)'::regprocedure,
  $x$if p_student_rs is not null and (p_student_rs < 10$x$,
  $x$if p_student_rs is not null and not private.is_sir() then return jsonb_build_object('ok', false, 'reason', 'sir_only'); end if;
  if p_student_rs is not null and (p_student_rs < 10$x$);

-- the AI settings page: the manager sees the settings and the counts, never the rupees
select private.patch_fn('public.ai_admin()'::regprocedure,
  $x$declare m0 timestamptz := private.ai_month_start(); d_in int; d_all int;$x$,
  $x$declare m0 timestamptz := private.ai_month_start(); d_in int; d_all int; v jsonb;$x$);
select private.patch_fn('public.ai_admin()'::regprocedure,
  $x$return jsonb_build_object('ok', true,$x$, $x$v := jsonb_build_object('ok', true,$x$);
select private.patch_fn('public.ai_admin()'::regprocedure,
  E'\'[]\'));\nend $function$',
  E'\'[]\'));\n  if private.is_sir() then return v; end if;\n'
  || E'  return (v - array[\'budget_rs\', \'student_rs\', \'student_rs_setting\', \'check_value\', \'rs_per_check\', \'rs_per_student_check\', \'max_budget\',\n'
  || E'                   \'cost_rs\', \'forecast_rs\', \'recheck_rs\', \'ta_recheck_rs\', \'student_rs_month\', \'by_ta\', \'by_kind\', \'by_task\', \'by_model\', \'cheap\'])\n'
  || E'    || jsonb_build_object(\'manager\', true,\n'
  || E'         \'students\', coalesce((select jsonb_agg(s - \'cost_rs\' - \'budget_rs\') from jsonb_array_elements(v -> \'students\') s), \'[]\'::jsonb),\n'
  || E'         \'daily\', coalesce((select jsonb_agg(d - \'cost_rs\') from jsonb_array_elements(v -> \'daily\') d), \'[]\'::jsonb));\nend $function$');

-- ---------------------------------------------------------------- the Claude account: credit loaded
create table if not exists public.ai_credit (
  id bigint generated always as identity primary key,
  at date not null,
  usd numeric(10, 2) not null check (usd > 0 and usd <= 10000),
  note text check (note is null or length(note) <= 120),
  added_by uuid references public.profiles(id) on delete set null,
  created_at timestamptz not null default now());
alter table public.ai_credit enable row level security;
create policy staff_2step on public.ai_credit as restrictive for all to authenticated using ((select private.staff_ok())) with check ((select private.staff_ok()));
revoke all on public.ai_credit from anon, authenticated;
insert into private.settings (key, value) values ('usd_rate', '300') on conflict (key) do nothing;
-- what Sir loaded so far: $10, then $20
insert into public.ai_credit (at, usd, note)
select d, u, n from (values ('2026-11-11'::date, 10.00, 'First top-up'), ('2026-11-26'::date, 20.00, 'Second top-up')) v(d, u, n)
where not exists (select 1 from public.ai_credit);

create or replace function public.ai_billing() returns jsonb
language plpgsql stable security definer set search_path = '' as $$
declare k timestamp := now() at time zone 'Asia/Karachi';
        m0 date := date_trunc('month', k)::date; m1 date := (date_trunc('month', k) + interval '1 month - 1 day')::date;
        p0 date := (date_trunc('month', k) - interval '1 month')::date; p1 date := (date_trunc('month', k) - interval '1 day')::date;
        rate numeric := greatest(1, private.ai_setting('usd_rate', '300')::numeric);
        v_this numeric; v_last numeric; v_all numeric; v_loaded numeric; v_today numeric; v_7 numeric;
        d_in int := extract(day from k)::int; d_all int := extract(day from (date_trunc('month', k) + interval '1 month - 1 day'))::int;
        v_budget numeric := private.ai_setting('ai_budget_rs', '0')::numeric; v_per_day numeric;
begin
  if not private.is_sir() then return jsonb_build_object('ok', false, 'reason', 'not_allowed'); end if;
  select coalesce(sum(cost_rs) filter (where (at at time zone 'Asia/Karachi')::date >= m0), 0),
         coalesce(sum(cost_rs) filter (where (at at time zone 'Asia/Karachi')::date between p0 and p1), 0),
         coalesce(sum(cost_rs), 0),
         coalesce(sum(cost_rs) filter (where (at at time zone 'Asia/Karachi')::date = k::date), 0),
         coalesce(sum(cost_rs) filter (where at > now() - interval '7 days'), 0)
    into v_this, v_last, v_all, v_today, v_7
    from public.ai_usage;
  select coalesce(sum(usd), 0) into v_loaded from public.ai_credit;
  v_per_day := v_this / greatest(d_in, 1);
  return jsonb_build_object('ok', true, 'rate', rate,
    'month', jsonb_build_object('from', m0, 'to', m1, 'day', d_in, 'days', d_all, 'days_left', d_all - d_in,
      'spent_rs', round(v_this, 2), 'spent_usd', round(v_this / rate, 2),
      'per_day_rs', round(v_per_day, 2), 'forecast_rs', round(v_per_day * d_all, 2), 'forecast_usd', round(v_per_day * d_all / rate, 2),
      'today_rs', round(v_today, 2), 'last7_rs', round(v_7, 2),
      'limit_rs', v_budget, 'limit_usd', case when v_budget > 0 then round(v_budget / rate, 2) end,
      'limit_pct', case when v_budget > 0 then round(v_this / v_budget * 100, 1) end,
      'limit_left_rs', case when v_budget > 0 then round(greatest(v_budget - v_this, 0), 2) end),
    'last_month', jsonb_build_object('from', p0, 'to', p1, 'spent_rs', round(v_last, 2), 'spent_usd', round(v_last / rate, 2)),
    'account', jsonb_build_object('loaded_usd', v_loaded, 'loaded_rs', round(v_loaded * rate),
      'spent_usd', round(v_all / rate, 2), 'spent_rs', round(v_all, 2),
      'left_usd', round(v_loaded - v_all / rate, 2), 'left_rs', round(v_loaded * rate - v_all),
      'days_left', case when v_per_day > 0 then floor((v_loaded * rate - v_all) / v_per_day) end,
      'first_use', (select min(at) from public.ai_usage),
      'topups', coalesce((select jsonb_agg(jsonb_build_object('id', id, 'at', at, 'usd', usd, 'note', note) order by at, id) from public.ai_credit), '[]'::jsonb)));
end $$;
grant execute on function public.ai_billing() to authenticated;

create or replace function public.ai_credit_add(p_usd numeric, p_at date default null, p_note text default null) returns jsonb
language plpgsql security definer set search_path = '' as $$
begin
  if not private.is_sir() then return jsonb_build_object('ok', false, 'reason', 'not_allowed'); end if;
  if p_usd is null or p_usd <= 0 or p_usd > 10000 then return jsonb_build_object('ok', false, 'reason', 'amount'); end if;
  insert into public.ai_credit (at, usd, note, added_by)
  values (coalesce(p_at, (now() at time zone 'Asia/Karachi')::date), round(p_usd, 2), nullif(left(btrim(coalesce(p_note, '')), 120), ''), auth.uid());
  insert into public.activity_log (actor_id, actor_role, action, entity, detail)
  values (auth.uid(), 'admin', 'ai.credit', 'settings', jsonb_build_object('usd', p_usd, 'at', p_at));
  return jsonb_build_object('ok', true);
end $$;
grant execute on function public.ai_credit_add(numeric, date, text) to authenticated;

create or replace function public.ai_credit_remove(p_id bigint) returns jsonb
language plpgsql security definer set search_path = '' as $$
begin
  if not private.is_sir() then return jsonb_build_object('ok', false, 'reason', 'not_allowed'); end if;
  delete from public.ai_credit where id = p_id;
  return jsonb_build_object('ok', found);
end $$;
grant execute on function public.ai_credit_remove(bigint) to authenticated;
