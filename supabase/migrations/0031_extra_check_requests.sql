-- =====================================================================================
-- 0031 · students ask Sir for more checks; Sir gives them to that one student, for this month only
--
--   * students.ai_extra / ai_extra_tests count only in the month stored in ai_extra_month, so they
--     drop back to normal on the 1st by themselves.
--   * A student asks (request_checks): how many practice checks (1-10) and tests (0-2), why, and
--     optionally a photo / PDF of their timetable or date sheet (papers/<their id>/request-*.jpg).
--     One open request at a time, 3 a month. Sir is notified.
--   * Sir gives or declines (check_request_decide); the student is notified, with his note.
--     Giving checks needs 2-step sign-in, like any other raise (private.ai_raise_ok).
--   * The admin "+2 checks" button now also gives extra checks for this month only (ai_give_extra).
-- =====================================================================================
alter table public.students add column if not exists ai_extra int not null default 0;
alter table public.students add column if not exists ai_extra_tests int not null default 0;
alter table public.students add column if not exists ai_extra_month date;

create table if not exists public.check_requests (
  id bigint generated always as identity primary key,
  student_id uuid not null references public.students(id) on delete cascade,
  created_at timestamptz not null default now(),
  practice int not null default 0 check (practice between 0 and 10),
  tests int not null default 0 check (tests between 0 and 2),
  reason text not null default '',
  file_path text,
  state text not null default 'pending' check (state in ('pending', 'granted', 'declined')),
  granted_practice int, granted_tests int, sir_note text, decided_by uuid, decided_at timestamptz);
create index if not exists check_requests_student on public.check_requests (student_id, created_at desc);
create index if not exists check_requests_pending on public.check_requests (state) where state = 'pending';
alter table public.check_requests enable row level security;
create policy cr_read on public.check_requests for select to authenticated using (student_id = (select auth.uid()) or private.is_admin());
revoke insert, update, delete on public.check_requests from anon, authenticated;

create or replace function private.ai_month_key() returns date language sql stable security definer set search_path to ''
as $$ select (private.ai_month_start() at time zone 'Asia/Karachi')::date $$;
create or replace function private.ai_extra(p_student uuid) returns int language sql stable security definer set search_path to ''
as $$ select coalesce((select ai_extra from public.students where id = p_student and ai_extra_month = private.ai_month_key()), 0) $$;
create or replace function private.ai_extra_tests(p_student uuid) returns int language sql stable security definer set search_path to ''
as $$ select coalesce((select ai_extra_tests from public.students where id = p_student and ai_extra_month = private.ai_month_key()), 0) $$;
create or replace function private.ai_limit_for(p_student uuid) returns integer language sql stable security definer set search_path to ''
as $$ select coalesce((select ai_limit from public.students where id = p_student), private.ai_setting('ai_limit_default', '10')::int) + private.ai_extra(p_student) $$;
create or replace function private.ai_test_limit_for(p_student uuid) returns integer language sql stable security definer set search_path to ''
as $$ select private.ai_test_limit() + private.ai_extra_tests(p_student) $$;
create or replace function private.ai_student_budget(p_student uuid) returns numeric language sql stable security definer set search_path to ''
as $$ select (private.ai_limit_for(p_student) + private.ai_test_limit_for(p_student)) * private.ai_check_value() $$;

-- swaps one exact piece of text in a function's definition and re-creates it
create or replace function private.patch_fn(p_fn regprocedure, p_from text, p_to text) returns text language plpgsql security definer set search_path to ''
as $$
declare d text := pg_get_functiondef(p_fn);
begin
  if position(p_from in d) = 0 then
    if position(p_to in d) > 0 then return 'already'; end if;
    raise exception 'patch text not found in %', p_fn;
  end if;
  execute replace(d, p_from, p_to);
  return 'ok';
end $$;
revoke execute on function private.patch_fn(regprocedure, text, text) from public, anon, authenticated;

-- each student's own test limit (the monthly setting plus anything Sir gave them)
select private.patch_fn('public.my_ai_quota()'::regprocedure, '''test_limit'', private.ai_test_limit()', '''test_limit'', private.ai_test_limit_for(auth.uid())');
select private.patch_fn('public.submission_guard()'::regprocedure, 'private.ai_test_limit()', 'private.ai_test_limit_for(new.student_id)');
select private.patch_fn('public.ai_reserve(uuid,text,jsonb)'::regprocedure, 'private.ai_test_limit() - private.ai_tests_used(s.student_id)', 'private.ai_test_limit_for(s.student_id) - private.ai_tests_used(s.student_id)');
select private.patch_fn('public.ai_admin()'::regprocedure, '''tests_used'', private.ai_tests_used(st.id), ''test_limit'', private.ai_test_limit()',
  '''tests_used'', private.ai_tests_used(st.id), ''test_limit'', private.ai_test_limit_for(st.id), ''extra'', private.ai_extra(st.id), ''extra_tests'', private.ai_extra_tests(st.id)');

create or replace function private.ai_give_extra(p_student uuid, p_practice int, p_tests int) returns jsonb language plpgsql security definer set search_path to ''
as $$
declare m date := private.ai_month_key(); v_why text;
begin
  if coalesce(p_practice, 0) < 0 or coalesce(p_tests, 0) < 0 then return jsonb_build_object('ok', false, 'reason', 'limit'); end if;
  if coalesce(p_practice, 0) + coalesce(p_tests, 0) = 0 then return jsonb_build_object('ok', true); end if;
  v_why := private.ai_raise_ok();
  if v_why is not null then return jsonb_build_object('ok', false, 'reason', v_why); end if;
  if private.ai_extra(p_student) + coalesce(p_practice, 0) > 20 or private.ai_extra_tests(p_student) + coalesce(p_tests, 0) > 4 then
    return jsonb_build_object('ok', false, 'reason', 'extra_max', 'max', 20, 'max_tests', 4);
  end if;
  update public.students set
    ai_extra = case when ai_extra_month = m then ai_extra else 0 end + coalesce(p_practice, 0),
    ai_extra_tests = case when ai_extra_month = m then ai_extra_tests else 0 end + coalesce(p_tests, 0),
    ai_extra_month = m
  where id = p_student;
  insert into public.activity_log (actor_id, actor_role, action, entity, entity_id, detail)
  values (auth.uid(), 'admin', 'ai.extra', 'student', p_student::text, jsonb_build_object('practice', p_practice, 'tests', p_tests));
  return jsonb_build_object('ok', true, 'limit', private.ai_limit_for(p_student), 'test_limit', private.ai_test_limit_for(p_student));
end $$;

create or replace function public.ai_give_extra(p_student uuid, p_practice int default 0, p_tests int default 0) returns jsonb language plpgsql security definer set search_path to ''
as $$
begin
  if not private.is_admin() then return jsonb_build_object('ok', false, 'reason', 'not_allowed'); end if;
  return private.ai_give_extra(p_student, p_practice, p_tests);
end $$;

create or replace function public.request_checks(p_practice int, p_tests int, p_reason text, p_file text default null) returns jsonb language plpgsql security definer set search_path to ''
as $$
declare me uuid := auth.uid(); v_name text; v_id bigint; v_reason text := btrim(left(coalesce(p_reason, ''), 600));
begin
  if private.my_role() <> 'student' then return jsonb_build_object('ok', false, 'reason', 'not_allowed'); end if;
  if coalesce(p_practice, 0) not between 0 and 10 or coalesce(p_tests, 0) not between 0 and 2 or coalesce(p_practice, 0) + coalesce(p_tests, 0) = 0 then
    return jsonb_build_object('ok', false, 'reason', 'amount'); end if;
  if length(v_reason) < 10 then return jsonb_build_object('ok', false, 'reason', 'why'); end if;
  if p_file is not null and split_part(p_file, '/', 1) <> me::text then return jsonb_build_object('ok', false, 'reason', 'file'); end if;
  if exists (select 1 from public.check_requests where student_id = me and state = 'pending') then return jsonb_build_object('ok', false, 'reason', 'pending'); end if;
  if (select count(*) from public.check_requests where student_id = me and created_at >= private.ai_month_start()) >= 3 then
    return jsonb_build_object('ok', false, 'reason', 'too_many'); end if;
  insert into public.check_requests (student_id, practice, tests, reason, file_path) values (me, coalesce(p_practice, 0), coalesce(p_tests, 0), v_reason, p_file)
  returning id into v_id;
  select full_name into v_name from public.profiles where id = me;
  perform public.notify_admins('ai', 'Extra checks requested', coalesce(v_name, 'A student') || ' asks for '
    || concat_ws(' + ', case when p_practice > 0 then p_practice || ' practice ' || case when p_practice = 1 then 'check' else 'checks' end end,
                        case when p_tests > 0 then p_tests || ' ' || case when p_tests = 1 then 'test' else 'tests' end end)
    || ': ' || left(v_reason, 120), '/#insights');
  return jsonb_build_object('ok', true, 'id', v_id);
end $$;

create or replace function public.my_check_requests() returns jsonb language sql stable security definer set search_path to ''
as $$
  select coalesce(jsonb_agg(jsonb_build_object('id', id, 'at', created_at, 'practice', practice, 'tests', tests, 'reason', reason, 'state', state,
    'granted_practice', granted_practice, 'granted_tests', granted_tests, 'note', sir_note, 'decided_at', decided_at) order by created_at desc), '[]')
  from (select * from public.check_requests where student_id = auth.uid() order by created_at desc limit 5) r
$$;

create or replace function public.check_requests_admin() returns jsonb language sql stable security definer set search_path to ''
as $$
  select case when not private.is_admin() then jsonb_build_object('ok', false) else jsonb_build_object('ok', true, 'list', coalesce((
    select jsonb_agg(x order by x->>'pending' desc, x->>'at' desc) from (
      select jsonb_build_object('id', r.id, 'at', r.created_at, 'pending', r.state = 'pending', 'state', r.state, 'practice', r.practice, 'tests', r.tests,
        'reason', r.reason, 'file', r.file_path, 'granted_practice', r.granted_practice, 'granted_tests', r.granted_tests, 'note', r.sir_note, 'decided_at', r.decided_at,
        'student', r.student_id, 'name', p.full_name, 'login_id', p.login_id, 'campus', c.name,
        'used', private.ai_used(r.student_id), 'limit', private.ai_limit_for(r.student_id),
        'tests_used', private.ai_tests_used(r.student_id), 'test_limit', private.ai_test_limit_for(r.student_id),
        'asked_before', (select count(*) from public.check_requests o where o.student_id = r.student_id and o.id <> r.id and o.created_at > now() - interval '120 days')) x
      from public.check_requests r join public.profiles p on p.id = r.student_id join public.students st on st.id = r.student_id
      left join public.campuses c on c.id = st.campus_id
      where r.state = 'pending' or r.created_at > now() - interval '45 days'
      order by r.created_at desc limit 80) t), '[]')) end
$$;

create or replace function public.check_request_decide(p_id bigint, p_practice int, p_tests int, p_note text default null) returns jsonb language plpgsql security definer set search_path to ''
as $$
declare r record; v jsonb; v_grant boolean := coalesce(p_practice, 0) + coalesce(p_tests, 0) > 0; v_note text := nullif(btrim(left(coalesce(p_note, ''), 300)), '');
begin
  if not private.is_admin() then return jsonb_build_object('ok', false, 'reason', 'not_allowed'); end if;
  select * into r from public.check_requests where id = p_id for update;
  if r is null then return jsonb_build_object('ok', false, 'reason', 'not_found'); end if;
  if r.state <> 'pending' then return jsonb_build_object('ok', false, 'reason', 'done'); end if;
  if v_grant then
    v := private.ai_give_extra(r.student_id, coalesce(p_practice, 0), coalesce(p_tests, 0));
    if not (v ->> 'ok')::boolean then return v; end if;
  end if;
  update public.check_requests set state = case when v_grant then 'granted' else 'declined' end, granted_practice = coalesce(p_practice, 0), granted_tests = coalesce(p_tests, 0),
    sir_note = v_note, decided_by = auth.uid(), decided_at = now() where id = p_id;
  perform public.notify(r.student_id, 'ai',
    case when v_grant then 'Sir Fazil gave you more checks' else 'About your request for more checks' end,
    case when v_grant then concat_ws(' + ', case when p_practice > 0 then p_practice || ' more practice ' || case when p_practice = 1 then 'check' else 'checks' end end,
                                    case when p_tests > 0 then p_tests || ' more ' || case when p_tests = 1 then 'test' else 'tests' end end) || ' this month.'
         else 'Sir Fazil can''t add more checks this month.' end || coalesce(' ' || v_note, ''), '/ai-checker#workspace');
  if not v_grant then
    insert into public.activity_log (actor_id, actor_role, action, entity, entity_id, detail)
    values (auth.uid(), 'admin', 'ai.request_declined', 'student', r.student_id::text, jsonb_build_object('request', p_id));
  end if;
  return jsonb_build_object('ok', true, 'state', case when v_grant then 'granted' else 'declined' end);
end $$;

revoke execute on function private.ai_give_extra(uuid, int, int) from public, anon, authenticated;
revoke execute on function public.ai_give_extra(uuid, int, int) from public, anon;
revoke execute on function public.request_checks(int, int, text, text) from public, anon;
revoke execute on function public.my_check_requests() from public, anon;
revoke execute on function public.check_requests_admin() from public, anon;
revoke execute on function public.check_request_decide(bigint, int, int, text) from public, anon;
grant execute on function public.ai_give_extra(uuid, int, int), public.request_checks(int, int, text, text), public.my_check_requests(),
  public.check_requests_admin(), public.check_request_decide(bigint, int, int, text) to authenticated;
