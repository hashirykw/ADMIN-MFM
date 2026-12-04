-- =====================================================================================
-- 0014 · AI marking with a monthly limit and a budget, all controlled by Sir
--
--   · each student gets N AI checks a calendar month (Karachi time). Default 10. Only Sir
--     can change the default or one student's limit. The 11th answer is refused here, in
--     the database, so no trick in the browser gets around it.
--   · Sir can set a monthly budget in rupees: once this month's AI cost reaches it, new
--     answers go to Sir / the assistants to mark by hand (and don't use up a check).
--   · every AI call is recorded (model, tokens, cost in Rs) in ai_usage. Only Sir can read it.
--   · a new answer that needs AI marking wakes the ai-mark function (secret header, like push).
--   · students only see a TEST's marks once Sir has approved it (AI marks stay hidden till then).
-- =====================================================================================
insert into private.settings values
  ('ai_limit_default', '10'),
  ('ai_budget_rs', '0'),
  ('ai_hook_secret', replace(gen_random_uuid()::text, '-', '') || replace(gen_random_uuid()::text, '-', ''))
on conflict do nothing;

alter table public.students    add column ai_limit int check (ai_limit is null or ai_limit between 0 and 300);
alter table public.submissions add column ai_counted boolean not null default false;
alter table public.submissions add column ai_model text check (ai_model is null or length(ai_model) <= 60);
alter table public.submissions add column ai_cost_rs numeric(10, 3);
create index on public.submissions (student_id, created_at) where ai_counted;

create table public.ai_usage (
  id            bigint generated always as identity primary key,
  at            timestamptz not null default now(),
  submission_id uuid references public.submissions(id) on delete set null,
  student_id    uuid references public.students(id) on delete set null,
  model         text not null,
  task          text,
  input_tokens  int not null default 0,
  output_tokens int not null default 0,
  cost_rs       numeric(10, 3) not null default 0,
  ok            boolean not null default true,
  note          text
);
create index on public.ai_usage (at);
alter table public.ai_usage enable row level security;
create policy aiu_admin_read on public.ai_usage for select to authenticated using (private.is_admin());
revoke insert, update, delete on public.ai_usage from anon, authenticated;

-- ------------------------------------------------------------------ helpers (not callable from the API)
create or replace function private.ai_month_start() returns timestamptz
language sql stable set search_path = '' as $$
  select (date_trunc('month', now() at time zone 'Asia/Karachi')) at time zone 'Asia/Karachi'
$$;
create or replace function private.ai_setting(p_key text, p_default text) returns text
language sql stable security definer set search_path = '' as $$
  select coalesce((select value from private.settings where key = p_key), p_default)
$$;
create or replace function private.ai_limit_for(p_student uuid) returns int
language sql stable security definer set search_path = '' as $$
  select coalesce((select ai_limit from public.students where id = p_student), private.ai_setting('ai_limit_default', '10')::int)
$$;
create or replace function private.ai_used(p_student uuid) returns int
language sql stable security definer set search_path = '' as $$
  select count(*)::int from public.submissions
  where student_id = p_student and ai_counted and created_at >= private.ai_month_start()
$$;
create or replace function private.ai_month_cost() returns numeric
language sql stable security definer set search_path = '' as $$
  select coalesce(sum(cost_rs), 0) from public.ai_usage where at >= private.ai_month_start()
$$;
revoke execute on function private.ai_month_start(), private.ai_setting(text, text), private.ai_limit_for(uuid),
  private.ai_used(uuid), private.ai_month_cost() from public, anon, authenticated;

-- ------------------------------------------------------------------ the gate on every new answer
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
    new.status := 'pending_review';                      -- AI off, or over budget: Sir / assistants mark it
    if private.ai_setting('ai_marking', 'off') = 'on' then
      v_budget := private.ai_setting('ai_budget_rs', '0')::numeric;
      if v_budget > 0 and private.ai_month_cost() >= v_budget then
        null;                                            -- budget reached: hand-marked, check not used
      elsif private.ai_used(new.student_id) >= private.ai_limit_for(new.student_id) then
        raise exception 'ai_limit' using errcode = 'P0001',
          hint = 'You have used all ' || private.ai_limit_for(new.student_id) || ' AI checks this month.';
      else
        new.status := 'marking'; new.ai_counted := true;
      end if;
    end if;
  else
    new.student_id := old.student_id; new.campus_id := old.campus_id; new.created_at := old.created_at;
    -- the check count and the AI's cost are written by the server only, never by a signed-in user
    if auth.uid() is not null then
      new.ai_counted := old.ai_counted; new.ai_cost_rs := old.ai_cost_rs; new.ai_model := old.ai_model;
    end if;
    if new.status in ('approved','returned') and old.status not in ('approved','returned') then
      new.reviewed_by := auth.uid(); new.reviewed_at := now();
    end if;
  end if;
  return new;
end $$;

-- a new answer for the AI → wake the ai-mark function
create or replace function public.submission_ai_wake() returns trigger
language plpgsql security definer set search_path = '' as $$
begin
  if new.status <> 'marking' or to_regnamespace('net') is null then return null; end if;
  execute 'select net.http_post(url := $1, body := $2, headers := $3, timeout_milliseconds := 5000)'
    using 'https://xgrqzlfmnkdosbaahkvn.supabase.co/functions/v1/ai-mark',
          jsonb_build_object('id', new.id),
          jsonb_build_object('Content-Type', 'application/json', 'x-ai-secret', private.ai_setting('ai_hook_secret', ''));
  return null;
end $$;
create trigger submissions_ai_wake after insert on public.submissions for each row execute function public.submission_ai_wake();
revoke execute on function public.submission_ai_wake() from public, anon, authenticated;

-- parents hear about TEST marks; practice is just practice. Students hear about both.
create or replace function public.submission_route() returns trigger
language plpgsql security definer set search_path = '' as $$
declare v_name text; r record;
begin
  if new.status in ('ai_done','pending_review') and old.status = 'marking' then
    perform private.announce_paper(new);
  elsif new.status in ('approved','returned') and old.status not in ('approved','returned') then
    select p.full_name into v_name from public.profiles p where p.id = new.student_id;
    perform public.notify(new.student_id, 'paper',
      case when new.status = 'returned' then 'Your paper came back with comments'
           when new.mode = 'practice' and new.reviewed_by is null then 'Your practice answer is checked'
           else 'Your marks are ready' end,
      new.paper || coalesce(': ' || new.final_marks || '/' || coalesce(new.ai_max, 50), ''), '/ai-checker#mine');
    if new.status = 'approved' and new.mode = 'test' then
      for r in select l.parent_id from public.parent_links l join public.profiles p on p.id = l.parent_id and p.status = 'active'
               where l.student_id = new.student_id loop
        perform public.notify(r.parent_id, 'marks', split_part(v_name, ' ', 1) || '''s marks are in',
          new.paper || coalesce(': ' || new.final_marks || '/' || coalesce(new.ai_max, 50), ''), '/parent');
      end loop;
    end if;
    insert into public.activity_log (actor_id, actor_role, action, entity, entity_id, detail)
    values (auth.uid(), coalesce((select role from public.profiles where id = auth.uid()), 'ai'), 'paper.' || new.status, 'submission', new.id::text,
            jsonb_build_object('marks', new.final_marks, 'student', v_name, 'mode', new.mode));
  end if;
  return null;
end $$;

-- a student sees their own practice answers, and a test only once it's approved or returned
alter policy sub_student_read on public.submissions using (
  (student_id = auth.uid() and (mode = 'practice' or status in ('approved', 'returned')))
  or private.can_review_campus(campus_id)
  or (private.my_role() = 'parent' and status = 'approved' and mode = 'test'
      and exists (select 1 from public.parent_links l where l.parent_id = auth.uid() and l.student_id = submissions.student_id)));

-- ------------------------------------------------------------------ the student's own view
create or replace function public.my_ai_quota() returns jsonb
language sql stable security definer set search_path = '' as $$
  select case when private.my_role() = 'student' then jsonb_build_object('ok', true,
    'on', private.ai_setting('ai_marking', 'off') = 'on',
    'used', private.ai_used(auth.uid()), 'limit', private.ai_limit_for(auth.uid()))
  else jsonb_build_object('ok', false) end
$$;
create or replace function public.my_checks() returns jsonb
language sql stable security definer set search_path = '' as $$
  select coalesce(jsonb_agg(x order by x->>'at' desc), '[]') from (
    select jsonb_build_object('id', s.id, 'paper', s.paper, 'mode', s.mode, 'status', s.status, 'at', s.created_at,
      'marks', case when s.status in ('approved', 'returned') then s.final_marks end,
      'max', case when s.status in ('approved', 'returned') then s.ai_max end,
      'feedback', case when s.status in ('approved', 'returned') then s.ai_feedback end,
      'model_answer', case when s.status in ('approved', 'returned') then s.ai_model_answer end,
      'comment', s.teacher_comment) x
    from public.submissions s
    where s.student_id = auth.uid() and private.my_role() = 'student'
    order by s.created_at desc limit 20) t
$$;

-- ------------------------------------------------------------------ Sir only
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
    'month_start', m0, 'day', d_in, 'days_in_month', d_all,
    'cost_rs', private.ai_month_cost(),
    'forecast_rs', round(private.ai_month_cost() / d_in * d_all),
    'checks', (select count(*) from public.ai_usage where at >= m0 and ok),
    'failed', (select count(*) from public.ai_usage where at >= m0 and not ok),
    'by_task', coalesce((select jsonb_agg(jsonb_build_object('task', coalesce(task, 'other'), 'n', n, 'cost_rs', c) order by n desc)
      from (select task, count(*) n, sum(cost_rs) c from public.ai_usage where at >= m0 and ok group by task) t), '[]'),
    'by_model', coalesce((select jsonb_agg(jsonb_build_object('model', model, 'n', n, 'cost_rs', c) order by c desc)
      from (select model, count(*) n, sum(cost_rs) c from public.ai_usage where at >= m0 group by model) t), '[]'),
    'daily', coalesce((select jsonb_agg(jsonb_build_object('d', d, 'n', n, 'cost_rs', c) order by d)
      from (select (at at time zone 'Asia/Karachi')::date d, count(*) n, sum(cost_rs) c from public.ai_usage where at >= m0 and ok group by 1) t), '[]'),
    'students', coalesce((select jsonb_agg(x order by (x->>'used')::int desc, x->>'name') from (
        select jsonb_build_object('id', st.id, 'name', p.full_name, 'login_id', p.login_id, 'campus', c.name,
          'used', private.ai_used(st.id), 'limit', private.ai_limit_for(st.id), 'custom', st.ai_limit is not null,
          'cost_rs', coalesce((select sum(u.cost_rs) from public.ai_usage u where u.student_id = st.id and u.at >= m0), 0)) x
        from public.students st join public.profiles p on p.id = st.id and p.status = 'active'
        left join public.campuses c on c.id = st.campus_id
        where exists (select 1 from public.submissions s where s.student_id = st.id and s.ai_counted and s.created_at >= m0)
           or st.ai_limit is not null) t), '[]'));
end $$;

create or replace function public.ai_admin_set(p_on boolean default null, p_limit int default null, p_budget numeric default null) returns jsonb
language plpgsql security definer set search_path = '' as $$
begin
  if not private.is_admin() then return jsonb_build_object('ok', false, 'reason', 'not_allowed'); end if;
  if p_limit is not null and (p_limit < 0 or p_limit > 300) then return jsonb_build_object('ok', false, 'reason', 'limit'); end if;
  if p_budget is not null and (p_budget < 0 or p_budget > 10000000) then return jsonb_build_object('ok', false, 'reason', 'budget'); end if;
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
  values (auth.uid(), 'admin', 'ai.settings', 'settings', jsonb_strip_nulls(jsonb_build_object('on', p_on, 'limit', p_limit, 'budget_rs', p_budget)));
  return jsonb_build_object('ok', true);
end $$;

create or replace function public.set_student_ai_limit(p_student uuid, p_limit int) returns jsonb
language plpgsql security definer set search_path = '' as $$
begin
  if not private.is_admin() then return jsonb_build_object('ok', false, 'reason', 'not_allowed'); end if;
  if p_limit is not null and (p_limit < 0 or p_limit > 300) then return jsonb_build_object('ok', false, 'reason', 'limit'); end if;
  update public.students set ai_limit = p_limit where id = p_student;
  if not found then return jsonb_build_object('ok', false, 'reason', 'not_found'); end if;
  insert into public.activity_log (actor_id, actor_role, action, entity, entity_id, detail)
  values (auth.uid(), 'admin', 'ai.student_limit', 'student', p_student::text, jsonb_build_object('limit', p_limit));
  return jsonb_build_object('ok', true, 'limit', private.ai_limit_for(p_student), 'used', private.ai_used(p_student));
end $$;

-- assistants can edit a student's details, but never their AI limit
create or replace function public.student_ai_limit_guard() returns trigger
language plpgsql set search_path = '' as $$
begin
  if new.ai_limit is distinct from old.ai_limit and auth.uid() is not null and not private.is_admin() then
    raise exception 'only Sir can change AI limits' using errcode = '42501';
  end if;
  return new;
end $$;
create trigger students_ai_limit_guard before update on public.students for each row execute function public.student_ai_limit_guard();
revoke execute on function public.student_ai_limit_guard() from public, anon;

-- the ai-mark function (server key) reads its secret here
create or replace function public.ai_config() returns jsonb
language sql stable security definer set search_path = '' as $$
  select jsonb_build_object('secret', private.ai_setting('ai_hook_secret', ''))
$$;

revoke execute on function public.my_ai_quota(), public.my_checks(), public.ai_admin(),
  public.ai_admin_set(boolean, int, numeric), public.set_student_ai_limit(uuid, int), public.ai_config() from public, anon;
grant  execute on function public.my_ai_quota(), public.my_checks(), public.ai_admin(),
  public.ai_admin_set(boolean, int, numeric), public.set_student_ai_limit(uuid, int) to authenticated;
revoke execute on function public.ai_config() from authenticated;
grant  execute on function public.ai_config() to service_role;
