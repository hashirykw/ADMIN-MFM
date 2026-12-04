-- =====================================================================================
-- 0035 · Sir's mocks for a campus · practice in the batch when the month is half spent ·
--        "quick checker" note · monthly cap Rs 2,500 · spot checks 5 in 100
--
--   * Sir opens a mock for one campus (or everyone): title, task, marks, question, which AI
--     (standard / careful / best), half-price batch or straight away, hold marks or not, closing date.
--     Students of that campus see it in the checker and upload their answer once. It is checked by
--     the AI Sir chose, from Sir's own total (not the student's checks), then waits for Sir to approve;
--     with hold on, he releases the whole mock's marks together.
--   * ai_practice_batch: 'off' | 'half' (default: once half the month's budget is used) | 'always'.
--     Then practice answers also wait for the 9 pm batch, at half price. Sir is told when it starts.
--   * my_checks.lite: a practice answer that got the standard AI because the student's money for the
--     month was running low (the checker shows a small line with "Ask Sir Fazil for more").
-- =====================================================================================
update private.settings set value = '2500' where key = 'ai_budget_rs';
update private.settings set value = '5' where key = 'ai_spot_rate';
insert into private.settings values ('ai_practice_batch', 'half') on conflict (key) do nothing;

create or replace function private.practice_batch_now() returns boolean language sql stable security definer set search_path to ''
as $$
  select private.ai_setting('ai_test_batch', 'on') = 'on' and case private.ai_setting('ai_practice_batch', 'half')
    when 'always' then true
    when 'half' then private.ai_setting('ai_budget_rs', '0')::numeric > 0 and private.ai_month_cost() >= private.ai_setting('ai_budget_rs', '0')::numeric * 0.5
    else false end
$$;
select private.patch_fn('public.submission_guard()'::regprocedure,
  E'      else\n        new.status := ''marking''; new.ai_counted := true;\n      end if;',
  E'      else\n        new.status := ''marking''; new.ai_counted := true;\n        -- half the month''s money used (or Sir chose always): practice waits for the 9 pm half-price batch too\n        if private.practice_batch_now() then new.batch_state := ''queued''; end if;\n      end if;');
select private.patch_fn('public.my_ai_quota()'::regprocedure, '''room'',', '''practice_batch'', private.practice_batch_now(), ''room'',');
select private.patch_fn('public.ai_batch_status()'::regprocedure, '''hold'', private.ai_setting(''ai_hold'', ''off'') = ''on'',',
  '''hold'', private.ai_setting(''ai_hold'', ''off'') = ''on'', ''practice'', private.ai_setting(''ai_practice_batch'', ''half''), ''practice_now'', private.practice_batch_now(),');
select private.patch_fn('public.my_checks()'::regprocedure, '''by_ai'', s.status = ''approved''',
  '''lite'', s.status = ''approved'' and s.mode = ''practice'' and not s.by_sir and s.ai_model = ''claude-haiku-5-5'' and private.ai_setting(''ai_model_practice'', ''careful'') = ''careful'', ''by_ai'', s.status = ''approved''');

create or replace function public.ai_practice_batch_set(p_mode text) returns jsonb language plpgsql security definer set search_path to ''
as $$
begin
  if not private.is_admin() then return jsonb_build_object('ok', false, 'reason', 'not_allowed'); end if;
  if p_mode not in ('off', 'half', 'always') then return jsonb_build_object('ok', false, 'reason', 'mode'); end if;
  insert into private.settings values ('ai_practice_batch', p_mode) on conflict (key) do update set value = excluded.value;
  insert into public.activity_log (actor_id, actor_role, action, entity, detail) values (auth.uid(), 'admin', 'ai.practice_batch', 'settings', jsonb_build_object('mode', p_mode));
  return jsonb_build_object('ok', true, 'now', private.practice_batch_now());
end $$;
revoke execute on function public.ai_practice_batch_set(text) from public, anon;
grant execute on function public.ai_practice_batch_set(text) to authenticated;

create or replace function private.ai_cap_watch() returns void language plpgsql security definer set search_path to ''
as $$
declare b numeric := private.ai_setting('ai_budget_rs', '0')::numeric; c numeric; pct numeric; lvl int; m text := to_char(private.ai_month_key(), 'YYYY-MM');
        was text := private.ai_setting('ai_cap_warned', ''); was_lvl int := 0;
begin
  if b <= 0 then return; end if;
  c := private.ai_month_cost(); pct := c / b * 100;
  lvl := case when pct >= 100 then 100 when pct >= 80 then 80 when pct >= 50 then 50 else 0 end;
  if split_part(was, ':', 1) = m then was_lvl := coalesce(nullif(split_part(was, ':', 2), '')::int, 0); end if;
  if lvl = 0 or lvl <= was_lvl then return; end if;
  insert into private.settings values ('ai_cap_warned', m || ':' || lvl) on conflict (key) do update set value = excluded.value;
  perform public.notify_admins('ai', case when lvl = 100 then 'AI budget used up' else 'AI budget ' || lvl || '% used' end,
    'Rs ' || round(c) || ' of Rs ' || round(b) || ' this month' || case when lvl = 100
      then '. New tests are refused and practice answers come to you to mark until the 1st, or until you raise the budget.'
      else ' (' || to_char(now() at time zone 'Asia/Karachi', 'DD Mon') || ').'
        || case when lvl = 50 and private.ai_setting('ai_practice_batch', 'half') = 'half' and private.ai_setting('ai_test_batch', 'on') = 'on'
                then ' From now on practice answers also wait for the 9 pm batch, at half price. You can switch this off under Analytics, AI checking.'
                else ' You can raise or lower it under Analytics, AI checking.' end end, '/#insights');
end $$;

-- ------------------------------------------------------------------ mocks
create table if not exists public.mocks (
  id uuid primary key default gen_random_uuid(),
  title text not null check (length(btrim(title)) between 2 and 120),
  campus_id uuid references public.campuses(id) on delete set null,
  task text not null, max_marks numeric not null check (max_marks between 1 and 100),
  question text, model text not null default 'careful' check (model in ('standard', 'careful', 'best')),
  batch boolean not null default true, hold boolean not null default true,
  opens_at timestamptz not null default now(), closes_at timestamptz, closed boolean not null default false,
  created_at timestamptz not null default now(), created_by uuid);
alter table public.mocks enable row level security;
create policy mk_read on public.mocks for select to authenticated using (private.is_admin());
revoke insert, update, delete on public.mocks from anon, authenticated;
alter table public.submissions add column if not exists mock_id uuid references public.mocks(id) on delete set null;
create unique index if not exists submissions_one_per_mock on public.submissions (student_id, mock_id) where mock_id is not null;

-- the guard: a student's mock answer is checked by Sir's chosen AI, from Sir's total, and waits for him
select private.patch_fn('public.submission_guard()'::regprocedure, 'declare v_budget numeric; v_human boolean;', 'declare v_budget numeric; v_human boolean; v_mk record;');
select private.patch_fn('public.submission_guard()'::regprocedure,
  E'    new.status := ''pending_review'';\n',
  E'    new.status := ''pending_review'';\n'
  || E'    if new.mock_id is not null and coalesce(current_setting(''xa.sir'', true), '''') <> ''1'' then\n'
  || E'      select * into v_mk from public.mocks m where m.id = new.mock_id;\n'
  || E'      if v_mk.id is null or v_mk.closed or now() < v_mk.opens_at or (v_mk.closes_at is not null and now() > v_mk.closes_at)\n'
  || E'         or (v_mk.campus_id is not null and v_mk.campus_id is distinct from new.campus_id) then\n'
  || E'        raise exception ''mock_closed'' using errcode = ''P0001'';\n'
  || E'      end if;\n'
  || E'      if exists (select 1 from public.submissions s where s.student_id = new.student_id and s.mock_id = new.mock_id) then\n'
  || E'        raise exception ''mock_done'' using errcode = ''P0001'';\n'
  || E'      end if;\n'
  || E'      if private.ai_setting(''ai_marking'', ''off'') <> ''on'' then raise exception ''ai_off'' using errcode = ''P0001''; end if;\n'
  || E'      v_budget := private.ai_setting(''ai_budget_rs'', ''0'')::numeric;\n'
  || E'      if v_budget > 0 and private.ai_month_cost() >= v_budget then raise exception ''ai_full'' using errcode = ''P0001''; end if;\n'
  || E'      new.mode := ''test''; new.task := v_mk.task; new.max_marks := v_mk.max_marks; new.paper := left(v_mk.title, 160);\n'
  || E'      new.by_sir := true; new.sir_want := case when v_mk.model = ''standard'' then ''standard'' else ''careful'' end; new.want_best := v_mk.model = ''best'';\n'
  || E'      new.status := ''marking''; new.ai_counted := false;\n'
  || E'      if v_mk.batch then new.batch_state := ''queued''; end if;\n'
  || E'      return new;\n'
  || E'    end if;\n');
select private.patch_fn('public.submission_guard()'::regprocedure,
  'and new.mode = ''test'' and private.ai_setting(''ai_hold'', ''off'') = ''on'' then',
  'and new.mode = ''test'' and (private.ai_setting(''ai_hold'', ''off'') = ''on'' or exists (select 1 from public.mocks mk where mk.id = new.mock_id and mk.hold)) then');

create or replace function public.my_mocks() returns jsonb language sql stable security definer set search_path to ''
as $$
  select coalesce(jsonb_agg(jsonb_build_object('id', m.id, 'title', m.title, 'task', m.task, 'max', m.max_marks, 'question', m.question,
      'closes', m.closes_at, 'done', s.id is not null, 'status', case when s.held then 'ai_done' when s.batch_state is not null then 'queued' else s.status end)
    order by m.closes_at nulls last, m.created_at), '[]')
  from public.mocks m join public.students st on st.id = auth.uid()
  left join public.submissions s on s.student_id = st.id and s.mock_id = m.id
  where private.my_role() = 'student' and not m.closed and now() >= m.opens_at and (m.closes_at is null or now() <= m.closes_at)
    and (m.campus_id is null or m.campus_id = st.campus_id)
$$;

create or replace function public.mocks_admin() returns jsonb language sql stable security definer set search_path to ''
as $$
  select case when not private.is_admin() then jsonb_build_object('ok', false) else jsonb_build_object('ok', true, 'list', coalesce((
    select jsonb_agg(jsonb_build_object('id', m.id, 'title', m.title, 'campus_id', m.campus_id, 'campus', coalesce(c.name, 'Every campus'), 'task', m.task, 'max', m.max_marks,
      'question', m.question, 'model', m.model, 'batch', m.batch, 'hold', m.hold, 'closes', m.closes_at, 'closed', m.closed, 'at', m.created_at,
      'open', not m.closed and (m.closes_at is null or now() <= m.closes_at),
      'students', (select count(*) from public.students st join public.profiles p on p.id = st.id and p.status = 'active' and p.role = 'student'
                   where m.campus_id is null or st.campus_id = m.campus_id),
      'sent', (select count(*) from public.submissions s where s.mock_id = m.id),
      'checking', (select count(*) from public.submissions s where s.mock_id = m.id and s.status = 'marking'),
      'to_approve', (select count(*) from public.submissions s where s.mock_id = m.id and s.status in ('ai_done', 'pending_review')),
      'approved', (select count(*) from public.submissions s where s.mock_id = m.id and s.status = 'approved' and not s.held),
      'held', (select count(*) from public.submissions s where s.mock_id = m.id and s.held),
      'avg', (select round(avg(s.final_marks / nullif(s.max_marks, 0) * 100)) from public.submissions s where s.mock_id = m.id and s.status = 'approved'),
      'cost_rs', (select round(coalesce(sum(u.cost_rs), 0), 1) from public.ai_usage u join public.submissions s on s.id = u.submission_id where s.mock_id = m.id))
      order by m.created_at desc)
    from (select * from public.mocks order by created_at desc limit 40) m left join public.campuses c on c.id = m.campus_id), '[]')) end
$$;

create or replace function public.mock_save(p jsonb) returns jsonb language plpgsql security definer set search_path to ''
as $$
declare v_id uuid := nullif(p ->> 'id', '')::uuid; v_close timestamptz; r record; n int := 0;
begin
  if not private.is_admin() then return jsonb_build_object('ok', false, 'reason', 'not_allowed'); end if;
  v_close := case when nullif(p ->> 'closes', '') is null then null else ((p ->> 'closes')::date + 1)::timestamp at time zone 'Asia/Karachi' end;
  if v_id is null then
    if coalesce(length(btrim(p ->> 'title')), 0) < 2 then return jsonb_build_object('ok', false, 'reason', 'title'); end if;
    if coalesce(btrim(p ->> 'question'), '') = '' then return jsonb_build_object('ok', false, 'reason', 'question'); end if;
    insert into public.mocks (title, campus_id, task, max_marks, question, model, batch, hold, closes_at, created_by)
    values (btrim(p ->> 'title'), nullif(p ->> 'campus', '')::uuid, coalesce(nullif(p ->> 'task', ''), 'p1full'), coalesce((p ->> 'max')::numeric, 14),
            btrim(p ->> 'question'), coalesce(nullif(p ->> 'model', ''), 'careful'), coalesce((p ->> 'batch')::boolean, true), coalesce((p ->> 'hold')::boolean, true), v_close, auth.uid())
    returning id into v_id;
    if coalesce((p ->> 'notify')::boolean, true) then
      for r in select st.id from public.students st join public.profiles pr on pr.id = st.id and pr.status = 'active' and pr.role = 'student'
               where nullif(p ->> 'campus', '') is null or st.campus_id = (p ->> 'campus')::uuid loop
        perform public.notify(r.id, 'paper', 'New mock from Sir Fazil: ' || btrim(p ->> 'title'),
          'Write it, then upload your answer in the AI checker' || coalesce(' by ' || to_char((p ->> 'closes')::date, 'DD Mon'), '') || '.', '/ai-checker#workspace');
        n := n + 1;
      end loop;
    end if;
    insert into public.activity_log (actor_id, actor_role, action, entity, entity_id, detail) values (auth.uid(), 'admin', 'mock.create', 'mock', v_id::text, jsonb_build_object('title', p ->> 'title', 'told', n));
    return jsonb_build_object('ok', true, 'id', v_id, 'told', n);
  end if;
  update public.mocks set closed = coalesce((p ->> 'closed')::boolean, closed), hold = coalesce((p ->> 'hold')::boolean, hold),
    closes_at = case when p ? 'closes' then v_close else closes_at end where id = v_id;
  return jsonb_build_object('ok', true, 'id', v_id);
end $$;

create or replace function public.mock_release(p_mock uuid) returns jsonb language plpgsql security definer set search_path to ''
as $$
declare n int;
begin
  if not private.is_admin() then return jsonb_build_object('ok', false, 'reason', 'not_allowed'); end if;
  perform set_config('xa.system', '1', true);
  update public.submissions set held = false where held and mock_id = p_mock;
  get diagnostics n = row_count;
  perform set_config('xa.system', '', true);
  insert into public.activity_log (actor_id, actor_role, action, entity, entity_id, detail) values (auth.uid(), 'admin', 'mock.release', 'mock', p_mock::text, jsonb_build_object('n', n));
  return jsonb_build_object('ok', true, 'n', n);
end $$;

revoke execute on function public.my_mocks(), public.mocks_admin(), public.mock_save(jsonb), public.mock_release(uuid) from public, anon;
grant execute on function public.my_mocks(), public.mocks_admin(), public.mock_save(jsonb), public.mock_release(uuid) to authenticated;

-- one answer can have up to 20 pages (was 10)
select private.patch_fn('public.submission_guard()'::regprocedure, 'if coalesce(array_length(new.image_paths, 1), 0) > 10 then', 'if coalesce(array_length(new.image_paths, 1), 0) > 20 then');
