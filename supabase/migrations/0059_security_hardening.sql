-- =====================================================================================
-- 0059 · security hardening
--   1. 2-step sign-in is required for Sir and every TA. Without the 6-digit code a staff login
--      reads and changes nothing: one restrictive rule on every table and on file storage, plus
--      the role checks every function already uses.
--   2. TAs can give extra AI checks, at most 100 a month each (setting ta_extra_month), inside
--      the same per-student caps Sir has (20 practice + 4 tests a month). Direct edits stay blocked.
--   3. The old "pending admin" rule that made a new login with a listed email an admin is removed.
--   4. Website forms are limited per network as well as per phone, so spam from one place can't
--      fill the site-wide limit and lock real students out.
--   5. Lectures: Sir is told when one student login opens lectures from many networks in a day
--      (a shared login).
-- =====================================================================================

-- ---------------------------------------------------------------- 1. 2-step for all staff
create or replace function private.is_admin() returns boolean
language sql stable security definer set search_path = '' as $$
  select coalesce((select p.role = 'admin' from public.profiles p where p.id = auth.uid() and p.status = 'active'), false)
     and private.aal2()
$$;

create or replace function private.is_assistant() returns boolean
language sql stable security definer set search_path = '' as $$
  select coalesce((select p.role = 'assistant' from public.profiles p where p.id = auth.uid() and p.status = 'active'), false)
     and private.aal2()
$$;

create or replace function private.my_campus_ids() returns setof uuid
language sql stable security definer set search_path = '' as $$
  select ac.campus_id from public.assistant_campuses ac
  join public.profiles p on p.id = ac.assistant_id and p.status = 'active'
  where ac.assistant_id = auth.uid() and private.aal2()
$$;

-- staff without the code get a "locked" role, so no rule written for 'admin' or 'assistant' matches them
create or replace function private.my_role() returns text
language sql stable security definer set search_path = '' as $$
  select case when p.role in ('admin', 'assistant') and not private.aal2() then p.role || '_locked' else p.role end
  from public.profiles p where p.id = auth.uid() and p.status = 'active'
$$;

-- the server code (admin-users) asks this before acting for Sir or a TA
create or replace function public.admin_session_ok(p_uid uuid, p_aal text) returns boolean
language sql stable security definer set search_path = '' as $$
  select p_aal = 'aal2' and private.has_2fa(p_uid)
$$;
revoke execute on function public.admin_session_ok(uuid, text) from public, anon, authenticated;

-- true for students, parents and visitors; for Sir and TAs only once the 6-digit code is in
create or replace function private.staff_ok() returns boolean
language sql stable security definer set search_path = '' as $$
  select private.aal2()
      or coalesce((select p.role not in ('admin', 'assistant') from public.profiles p where p.id = auth.uid()), true)
$$;
grant execute on function private.staff_ok() to authenticated, anon;

do $$
declare t record;
begin
  for t in select c.relname from pg_class c join pg_namespace n on n.oid = c.relnamespace
           where n.nspname = 'public' and c.relkind = 'r' and c.relrowsecurity loop
    execute format('drop policy if exists staff_2step on public.%I', t.relname);
    execute format('create policy staff_2step on public.%I as restrictive for all to authenticated using ((select private.staff_ok())) with check ((select private.staff_ok()))', t.relname);
  end loop;
end $$;
drop policy if exists staff_2step on storage.objects;
create policy staff_2step on storage.objects as restrictive for all to authenticated
  using ((select private.staff_ok())) with check ((select private.staff_ok()));

-- the panel asks this first: set up the code (no authenticator yet) or type it (has one)
create or replace function public.touch_session() returns jsonb
language plpgsql security definer set search_path = '' as $$
declare v_last timestamptz; v_p public.profiles; v_staff boolean; v_has boolean;
begin
  select * into v_p from public.profiles where id = auth.uid();
  if v_p.id is null then return jsonb_build_object('ok', false); end if;
  v_last := v_p.last_seen_at;
  update public.profiles set last_seen_at = now() where id = auth.uid();
  if v_last is null or v_last < now() - interval '15 minutes' then
    insert into public.activity_log (actor_id, actor_role, action) values (auth.uid(), v_p.role, 'signin');
  end if;
  v_staff := v_p.role in ('admin', 'assistant'); v_has := private.has_2fa(v_p.id);
  return jsonb_build_object('ok', true, 'role', v_p.role, 'status', v_p.status, 'name', v_p.full_name, 'login_id', v_p.login_id,
    'two_step', v_has,
    'setup_needed', v_staff and not v_has,
    'code_needed', v_staff and v_has and not private.aal2());
end $$;

-- ---------------------------------------------------------------- 2. TAs: up to 100 extra checks a month
insert into private.settings (key, value) values ('ta_extra_month', '100') on conflict (key) do nothing;

create table if not exists public.extra_grants (
  id bigint generated always as identity primary key,
  at timestamptz not null default now(),
  month date not null,
  granted_by uuid not null references public.profiles(id) on delete cascade,
  student_id uuid not null references public.students(id) on delete cascade,
  practice int not null default 0 check (practice >= 0),
  tests int not null default 0 check (tests >= 0),
  reason text check (reason is null or length(reason) <= 300)
);
create index if not exists extra_grants_by_month on public.extra_grants (granted_by, month);
create index if not exists extra_grants_student on public.extra_grants (student_id);
alter table public.extra_grants enable row level security;
create policy eg_read on public.extra_grants for select to authenticated
  using (private.is_admin() or granted_by = (select auth.uid()));
create policy staff_2step on public.extra_grants as restrictive for all to authenticated
  using ((select private.staff_ok())) with check ((select private.staff_ok()));
grant select on public.extra_grants to authenticated;

-- the guard: only Sir changes AI limits by hand; the TA route below sets xa.system while it writes
create or replace function public.student_ai_limit_guard() returns trigger
language plpgsql set search_path = '' as $$
begin
  if auth.uid() is not null and not private.is_admin() and coalesce(current_setting('xa.system', true), '') <> '1'
     and (new.ai_limit is distinct from old.ai_limit
          or new.ai_extra is distinct from old.ai_extra
          or new.ai_extra_tests is distinct from old.ai_extra_tests
          or new.ai_extra_month is distinct from old.ai_extra_month) then
    raise exception 'only Sir can change AI limits' using errcode = '42501';
  end if;
  return new;
end $$;

-- how many of this month's 100 the calling TA has left
create or replace function public.ta_extra_left() returns jsonb
language sql stable security definer set search_path = '' as $$
  select jsonb_build_object('ok', private.is_assistant() or private.is_admin(),
    'cap', private.ai_setting('ta_extra_month', '100')::int,
    'used', coalesce((select sum(g.practice + g.tests) from public.extra_grants g
                      where g.granted_by = auth.uid() and g.month = private.ai_month_key()), 0))
$$;
grant execute on function public.ta_extra_left() to authenticated;

create or replace function public.ta_give_extra(p_student uuid, p_practice int default 0, p_tests int default 0, p_reason text default null)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare m date := private.ai_month_key(); v_cap int := private.ai_setting('ta_extra_month', '100')::int; v_used int; v_n int;
        v_campus uuid; v_name text;
begin
  if private.is_admin() then return private.ai_give_extra(p_student, p_practice, p_tests); end if;
  if not private.is_assistant() then return jsonb_build_object('ok', false, 'reason', 'not_allowed'); end if;
  p_practice := coalesce(p_practice, 0); p_tests := coalesce(p_tests, 0); v_n := p_practice + p_tests;
  if p_practice < 0 or p_tests < 0 then return jsonb_build_object('ok', false, 'reason', 'limit'); end if;
  if v_n = 0 then return jsonb_build_object('ok', true); end if;
  select s.campus_id into v_campus from public.students s where s.id = p_student;
  if v_campus is null or not (v_campus in (select private.my_campus_ids())) then
    return jsonb_build_object('ok', false, 'reason', 'campus_not_yours');
  end if;
  perform pg_advisory_xact_lock(hashtext('ta_extra:' || auth.uid()::text));
  select coalesce(sum(g.practice + g.tests), 0) into v_used from public.extra_grants g where g.granted_by = auth.uid() and g.month = m;
  if v_used + v_n > v_cap then
    return jsonb_build_object('ok', false, 'reason', 'ta_cap', 'cap', v_cap, 'left', greatest(v_cap - v_used, 0));
  end if;
  -- the same per-student ceiling Sir works under
  if private.ai_extra(p_student) + p_practice > 20 or private.ai_extra_tests(p_student) + p_tests > 4 then
    return jsonb_build_object('ok', false, 'reason', 'extra_max', 'max', 20, 'max_tests', 4);
  end if;
  perform set_config('xa.system', '1', true);
  update public.students set
    ai_extra = case when ai_extra_month = m then ai_extra else 0 end + p_practice,
    ai_extra_tests = case when ai_extra_month = m then ai_extra_tests else 0 end + p_tests,
    ai_extra_month = m
  where id = p_student;
  perform set_config('xa.system', '', true);
  insert into public.extra_grants (month, granted_by, student_id, practice, tests, reason)
  values (m, auth.uid(), p_student, p_practice, p_tests, nullif(left(btrim(coalesce(p_reason, '')), 300), ''));
  insert into public.activity_log (actor_id, actor_role, action, entity, entity_id, detail)
  values (auth.uid(), 'assistant', 'ai.extra', 'student', p_student::text, jsonb_build_object('practice', p_practice, 'tests', p_tests, 'reason', p_reason));
  select p.full_name into v_name from public.profiles p where p.id = p_student;
  perform public.notify(p_student, 'paper', 'You have more checks this month',
    case when p_practice > 0 then p_practice || ' practice ' || case when p_practice = 1 then 'check' else 'checks' end else '' end
    || case when p_practice > 0 and p_tests > 0 then ' and ' else '' end
    || case when p_tests > 0 then p_tests || ' ' || case when p_tests = 1 then 'test' else 'tests' end else '' end || ' added.', '/ai-checker');
  return jsonb_build_object('ok', true, 'left', v_cap - v_used - v_n, 'limit', private.ai_limit_for(p_student), 'test_limit', private.ai_test_limit_for(p_student));
end $$;
revoke execute on function public.ta_give_extra(uuid, int, int, text) from public, anon;
grant execute on function public.ta_give_extra(uuid, int, int, text) to authenticated;

-- ---------------------------------------------------------------- 3. no more automatic admins
drop trigger if exists on_auth_user_pending_admin on auth.users;
drop function if exists private.promote_pending_admin();
drop table if exists private.pending_admins;

-- ---------------------------------------------------------------- 4. per-network limits
-- a salted fingerprint of the visitor's network address (the address itself is never stored)
create or replace function private.client_ip_hash() returns text
language plpgsql stable security definer set search_path = '' as $$
declare h json; ip text;
begin
  begin h := nullif(current_setting('request.headers', true), '')::json; exception when others then h := null; end;
  ip := btrim(split_part(coalesce(h->>'cf-connecting-ip', h->>'x-real-ip', h->>'x-forwarded-for', ''), ',', 1));
  if ip = '' then return null; end if;
  return left(encode(extensions.digest(ip || ':' || private.ai_setting('ai_hook_secret', 'sxa'), 'sha256'), 'hex'), 24);
end $$;
revoke execute on function private.client_ip_hash() from public, anon, authenticated;

-- ---------------------------------------------------------------- 5. shared lecture logins
create or replace function public.get_lecture(p_lecture uuid, p_device text) returns jsonb
language plpgsql security definer set search_path = '' as $$
declare v_l public.lectures; v_p public.profiles; v_syl text; v_recent int; v_ip text := private.client_ip_hash(); v_nets int;
begin
  select * into v_p from public.profiles where id = auth.uid();
  if v_p.id is null then return jsonb_build_object('ok', false, 'reason', 'no_student'); end if;
  if v_p.status <> 'active' then return jsonb_build_object('ok', false, 'reason', 'paused'); end if;
  select * into v_l from public.lectures where id = p_lecture;
  if v_l.id is null or (not v_l.published and not private.is_admin()) then return jsonb_build_object('ok', false, 'reason', 'no_lecture'); end if;
  if v_p.role = 'student' then
    if not exists (select 1 from public.student_devices d where d.student_id = v_p.id and d.device_id = p_device) then
      return jsonb_build_object('ok', false, 'reason', 'device');
    end if;
    select s.syllabus into v_syl from public.students s where s.id = v_p.id;
    if v_syl is null or not (v_syl = any (v_l.courses)) then return jsonb_build_object('ok', false, 'reason', 'wrong_syllabus'); end if;
    select count(*) into v_recent from public.rate_limits where key = 'lec:' || v_p.id and at > now() - interval '1 hour';
    if v_recent >= 40 then return jsonb_build_object('ok', false, 'reason', 'too_many'); end if;
    insert into public.rate_limits (key) values ('lec:' || v_p.id);
    -- networks this login used today; 5 or more is a shared login, Sir hears once a day
    if v_ip is not null and not exists (select 1 from public.rate_limits where key = 'lip:' || v_p.id || ':' || v_ip and at > now() - interval '1 day') then
      insert into public.rate_limits (key) values ('lip:' || v_p.id || ':' || v_ip);
      select count(*) into v_nets from public.rate_limits where key like 'lip:' || v_p.id || ':%' and at > now() - interval '1 day';
      if v_nets >= 5 and not exists (select 1 from public.rate_limits where key = 'lshare:' || v_p.id and at > now() - interval '1 day') then
        insert into public.rate_limits (key) values ('lshare:' || v_p.id);
        insert into public.notifications (recipient_id, kind, title, body, link)
        select a.id, 'student', 'Login may be shared: ' || v_p.login_id,
               v_p.full_name || ' opened lectures from ' || v_nets || ' different networks today.', '/#students'
        from public.profiles a where a.role = 'admin' and a.status = 'active';
        insert into public.activity_log (actor_id, actor_role, action, entity, entity_id, detail)
        values (v_p.id, 'student', 'lecture.shared', 'student', v_p.id::text, jsonb_build_object('networks', v_nets));
      end if;
    end if;
    insert into public.lecture_views (student_id, lecture_id) values (v_p.id, v_l.id)
      on conflict (student_id, lecture_id) do update set opens = public.lecture_views.opens + 1, last_at = now();
    update public.student_devices set last_at = now() where student_id = v_p.id and device_id = p_device;
  elsif not private.is_admin() then
    return jsonb_build_object('ok', false, 'reason', 'no_student');
  end if;
  return jsonb_build_object('ok', true, 'id', v_l.id, 'topic', v_l.topic, 'title', v_l.title,
    'minutes', v_l.minutes, 'v', private.veil(v_l.youtube_id), 'student_id', v_p.login_id, 'name', v_p.full_name);
end $$;
