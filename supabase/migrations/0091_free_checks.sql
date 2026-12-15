-- 0091 · free answer checks for website visitors (not registered students)
--
--   * Every visitor gets a few free checks (Sir sets how many: setting 'free_checks', default 5), counted by
--     phone numbers, email and the device they sent from.
--   * They upload a photo of the question and up to 5 pages of their answer (or type them) to papers/free/<device>/,
--     and choose Instant (straight back once marked, about 30 minutes) or Team (an experienced team approves it,
--     within 24 hours).
--   * The answer is a normal practice row in submissions under one hidden account, "Free checks (website)",
--     so the same checker, prompts, review screen and approvals work unchanged. Contact details live in
--     public.free_checks, next to the submission.
--   * The visitor sees the result by phone + email (any device) or automatically on the device they sent from.

-- ---------------------------------------------------------------- the hidden account the free checks belong to
do $mig$
declare v_id uuid;
begin
  select (value)::uuid into v_id from private.settings where key = 'free_student_id';
  if v_id is null then
    v_id := gen_random_uuid();
    insert into auth.users (id, instance_id, aud, role, email, encrypted_password, email_confirmed_at,
                            raw_app_meta_data, raw_user_meta_data, created_at, updated_at, is_sso_user, is_anonymous)
    values (v_id, '00000000-0000-0000-0000-000000000000', 'authenticated', 'authenticated',
            'free-checks+' || replace(v_id::text, '-', '') || '@mohammadfazilmaniya.com', '', now(),
            '{"provider":"email","providers":["email"]}', '{"system":"free_checks"}', now(), now(), false, false);
    insert into public.profiles (id, role, login_id, full_name, status, can_review_papers)
    values (v_id, 'student', 'free-checks-' || left(replace(v_id::text, '-', ''), 8), 'Free checks (website)', 'active', false);
    insert into public.students (id, syllabus, max_devices, board_hidden, demo, note)
    values (v_id, '2058', 1, true, true, 'Holds the free answer checks sent from the website by visitors. Nobody signs in to it.');
    insert into private.settings (key, value) values ('free_student_id', v_id::text);
  end if;
  insert into private.settings (key, value) values ('free_checks', '5') on conflict (key) do nothing;
end $mig$;

create or replace function private.free_student()
returns uuid language sql stable security definer set search_path = '' as $$
  select (select value from private.settings where key = 'free_student_id')::uuid
$$;

create or replace function private.free_limit()
returns integer language sql stable security definer set search_path = '' as $$
  select greatest(0, least(50, coalesce(nullif(private.ai_setting('free_checks', '5'), '')::int, 5)))
$$;

create or replace function private.free_hash(p text)
returns text language sql stable security definer set search_path = '' as $$
  select case when coalesce(p, '') = '' then null
              else left(encode(extensions.digest(p || ':' || private.ai_setting('ai_hook_secret', 'sxa'), 'sha256'), 'hex'), 32) end
$$;

-- ---------------------------------------------------------------- contact details beside each free check
create table if not exists public.free_checks (
  id bigint generated always as identity primary key,
  created_at timestamptz not null default now(),
  submission_id uuid references public.submissions(id) on delete cascade,
  name text not null check (length(name) between 2 and 60),
  email text not null check (length(email) <= 120),
  phone text not null check (length(phone) <= 20),
  phone2 text not null check (length(phone2) <= 20),
  exam text check (length(exam) <= 40),
  exam_session text check (length(exam_session) <= 40),
  mode text not null check (mode in ('instant', 'team')),
  device_hash text,
  ip_hash text,
  seen_at timestamptz
);
create index if not exists free_checks_phone on public.free_checks (private.phone10(phone));
create index if not exists free_checks_phone2 on public.free_checks (private.phone10(phone2));
create index if not exists free_checks_email on public.free_checks (lower(email));
create index if not exists free_checks_device on public.free_checks (device_hash);
create index if not exists free_checks_sub on public.free_checks (submission_id);
alter table public.free_checks enable row level security;
drop policy if exists free_checks_staff_read on public.free_checks;
create policy free_checks_staff_read on public.free_checks for select to authenticated using (private.is_admin() or private.is_assistant());
revoke insert, update, delete on public.free_checks from anon, authenticated;
grant select on public.free_checks to authenticated;

-- ---------------------------------------------------------------- photos: visitors may add files under papers/free/<device>/ only
drop policy if exists papers_free_upload on storage.objects;
create policy papers_free_upload on storage.objects for insert to anon, authenticated
  with check (bucket_id = 'papers' and name ~ '^free/[0-9a-f]{32}/[0-9a-f-]{36}\.jpg$');

-- ---------------------------------------------------------------- submission_guard: a free check skips the student quotas
do $mig$
declare d text := pg_get_functiondef('public.submission_guard'::regproc);
        a text := '    new.speed := case when new.mode = ''practice'' and new.lecture_id is null and new.mock_id is null then ''reviewed'' end;';
begin
  if position('xa.free' in d) > 0 then return; end if;
  if position(a in d) = 0 then raise exception 'submission_guard changed: anchor not found'; end if;
  d := replace(d, a, a || E'\n'
    || E'    if coalesce(current_setting(''xa.free'', true), '''') = ''1'' then\n'
    || E'      -- a website visitor''s free check: Instant goes straight back once marked, Team waits for an approval\n'
    || E'      new.mode := ''practice''; new.lecture_id := null; new.mock_id := null; new.to_sir := false; new.class_group := null;\n'
    || E'      new.speed := case when current_setting(''xa.free_speed'', true) = ''quick'' then ''quick'' else ''reviewed'' end;\n'
    || E'      if coalesce(array_length(new.image_paths, 1), 0) > 10 then raise exception ''too_many_pages'' using errcode = ''P0001''; end if;\n'
    || E'      if new.question is null and not new.question_in_pages and coalesce(new.answer_text, '''') = '''' then raise exception ''question_missing'' using errcode = ''P0001''; end if;\n'
    || E'      new.status := ''pending_review'';\n'
    || E'      if private.ai_setting(''ai_marking'', ''off'') = ''on'' then\n'
    || E'        v_budget := private.ai_setting(''ai_budget_rs'', ''0'')::numeric;\n'
    || E'        if not (v_budget > 0 and private.ai_month_cost() >= v_budget) then new.status := ''marking''; end if;\n'
    || E'      end if;\n'
    || E'      return new;\n'
    || E'    end if;');
  execute d;
end $mig$;

-- ---------------------------------------------------------------- what the website calls
create or replace function public.free_check_config()
returns jsonb language sql stable security definer set search_path = '' as $$
  select jsonb_build_object('limit', private.free_limit(), 'on', private.free_student() is not null)
$$;

create or replace function public.free_check_submit(p jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare
  v_stu uuid := private.free_student();
  v_name text := btrim(left(coalesce(p->>'name', ''), 60));
  v_email text := lower(btrim(left(coalesce(p->>'email', ''), 120)));
  v_p1 text := regexp_replace(coalesce(p->>'phone', ''), '[^0-9+]', '', 'g');
  v_p2 text := regexp_replace(coalesce(p->>'phone2', ''), '[^0-9+]', '', 'g');
  v_mode text := case when p->>'mode' = 'team' then 'team' else 'instant' end;
  v_dev text := lower(coalesce(p->>'device', ''));
  v_devh text; v_ip text := private.client_ip_hash();
  v_q text := nullif(btrim(left(coalesce(p->>'question', ''), 3000)), '');
  v_a text := nullif(btrim(left(coalesce(p->>'answer', ''), 15000)), '');
  v_qn int := greatest(0, least(5, coalesce((p->>'question_photos')::int, 0)));
  v_imgs text[] := '{}'; v_x text; v_used int; v_lim int := private.free_limit(); v_sub uuid; v_id bigint; v_n int;
begin
  if v_stu is null then return jsonb_build_object('ok', false, 'reason', 'off'); end if;
  if v_dev !~ '^[0-9a-f]{32}$' then return jsonb_build_object('ok', false, 'reason', 'device'); end if;
  v_devh := private.free_hash(v_dev);
  if length(v_name) < 2 or v_name !~ '[[:alpha:]].*[[:alpha:]]' then return jsonb_build_object('ok', false, 'reason', 'name'); end if;
  if v_email !~ '^[^@\s]+@[^@\s]+\.[a-z]{2,}$' then return jsonb_build_object('ok', false, 'reason', 'email'); end if;
  if length(private.phone10(v_p1)) < 10 or length(private.phone10(v_p2)) < 10 then return jsonb_build_object('ok', false, 'reason', 'phone'); end if;
  if private.phone10(v_p1) = private.phone10(v_p2) then return jsonb_build_object('ok', false, 'reason', 'same_phone'); end if;

  -- a burst from one network or one number is refused
  if v_ip is not null and (select count(*) from public.rate_limits where key = 'fc:' || v_ip and at > now() - interval '1 hour') >= 15 then
    return jsonb_build_object('ok', false, 'reason', 'too_many');
  end if;

  -- the free checks this person has already used: same device, either number, or email
  select count(*) into v_used from public.free_checks f
   where f.device_hash = v_devh or lower(f.email) = v_email
      or private.phone10(f.phone) in (private.phone10(v_p1), private.phone10(v_p2))
      or private.phone10(f.phone2) in (private.phone10(v_p1), private.phone10(v_p2));
  if v_used >= v_lim then return jsonb_build_object('ok', false, 'reason', 'used', 'limit', v_lim); end if;

  -- the photos must be this device's own uploads
  for v_x in select jsonb_array_elements_text(coalesce(p->'images', '[]'::jsonb)) loop
    if v_x !~ ('^free/' || v_dev || '/[0-9a-f-]{36}\.jpg$') then return jsonb_build_object('ok', false, 'reason', 'photo'); end if;
    if not exists (select 1 from storage.objects o where o.bucket_id = 'papers' and o.name = v_x) then return jsonb_build_object('ok', false, 'reason', 'photo'); end if;
    v_imgs := v_imgs || v_x;
  end loop;
  v_n := coalesce(array_length(v_imgs, 1), 0);
  if v_n > 10 then return jsonb_build_object('ok', false, 'reason', 'too_many_pages'); end if;
  v_qn := least(v_qn, v_n);
  if v_q is null and v_qn = 0 then return jsonb_build_object('ok', false, 'reason', 'question'); end if;
  if v_a is null and v_n - v_qn = 0 then return jsonb_build_object('ok', false, 'reason', 'answer'); end if;
  if v_qn > 0 then
    v_q := coalesce(v_q || E'\n\n', '') || '(The question is in the first ' || case when v_qn = 1 then 'photo' else v_qn || ' photos' end
           || '; the student''s answer is in the ' || case when v_n - v_qn > 0 then 'photos after it' else 'typed answer' end || '.)';
  end if;

  insert into public.rate_limits (key) values ('fc:' || coalesce(v_ip, v_devh));
  perform set_config('xa.free', '1', true);
  perform set_config('xa.free_speed', case when v_mode = 'instant' then 'quick' else 'reviewed' end, true);
  insert into public.submissions (student_id, mode, paper, question, question_in_pages, image_paths, answer_text, task)
  values (v_stu, 'practice', left('Free check · ' || v_name || ' · ' || v_p1, 160), v_q, v_qn > 0, v_imgs, v_a, 'other')
  returning id into v_sub;
  perform set_config('xa.free', '', true);
  insert into public.free_checks (submission_id, name, email, phone, phone2, exam, exam_session, mode, device_hash, ip_hash)
  values (v_sub, v_name, v_email, left(v_p1, 20), left(v_p2, 20), left(p->>'exam', 40), left(p->>'session', 40), v_mode, v_devh, v_ip)
  returning id into v_id;
  return jsonb_build_object('ok', true, 'id', v_id, 'ref', 'FC-' || v_id, 'mode', v_mode, 'left', greatest(0, v_lim - v_used - 1), 'limit', v_lim);
end $$;

-- one row as the visitor sees it: marks and comments only once it is checked
create or replace function private.free_view(f public.free_checks, s public.submissions)
returns jsonb language sql stable security definer set search_path = '' as $$
  select jsonb_build_object(
    'id', f.id, 'ref', 'FC-' || f.id, 'at', f.created_at, 'mode', f.mode,
    'state', case when s.id is null then 'checking'
                  when s.status = 'approved' and not coalesce(s.held, false) then 'checked'
                  when s.status = 'returned' then 'returned' else 'checking' end,
    'seen', f.seen_at is not null,
    'question', left(coalesce(s.question, ''), 800),
    'pages', coalesce(array_length(s.image_paths, 1), 0)
  ) || case when s.status = 'approved' and not coalesce(s.held, false) then jsonb_build_object(
    'marks', s.final_marks, 'max', coalesce(s.max_marks, s.ai_max),
    'band', s.ai_feedback->>'band', 'summary', s.ai_feedback->>'summary',
    'points', coalesce(s.ai_feedback->'points', '[]'::jsonb), 'next', coalesce(s.ai_feedback->'next_steps', '[]'::jsonb),
    'model', s.ai_model_answer, 'comment', s.teacher_comment)
  when s.status = 'returned' then jsonb_build_object('comment', coalesce(s.teacher_comment, s.returned_reason)) else '{}'::jsonb end
$$;

-- "See your checked answer": phone + email, from any device
create or replace function public.free_check_lookup(p jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare v_ph text := private.phone10(p->>'phone'); v_em text := lower(btrim(coalesce(p->>'email', ''))); v_ip text := private.client_ip_hash();
begin
  if length(v_ph) < 10 or v_em !~ '@' then return jsonb_build_object('ok', false, 'reason', 'details'); end if;
  if (select count(*) from public.rate_limits where key = 'fcl:' || coalesce(v_ip, v_ph) and at > now() - interval '1 hour') >= 40 then
    return jsonb_build_object('ok', false, 'reason', 'too_many');
  end if;
  insert into public.rate_limits (key) values ('fcl:' || coalesce(v_ip, v_ph));
  return jsonb_build_object('ok', true, 'checks', coalesce((
    select jsonb_agg(private.free_view(f, s) order by f.created_at desc)
      from public.free_checks f left join public.submissions s on s.id = f.submission_id
     where lower(f.email) = v_em and (private.phone10(f.phone) = v_ph or private.phone10(f.phone2) = v_ph)), '[]'::jsonb));
end $$;

-- the device it was sent from: is anything checked? (no details needed)
create or replace function public.free_check_status(p jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare v_dev text := lower(coalesce(p->>'device', '')); v_h text;
begin
  if v_dev !~ '^[0-9a-f]{32}$' then return jsonb_build_object('ok', false); end if;
  v_h := private.free_hash(v_dev);
  return jsonb_build_object('ok', true, 'limit', private.free_limit(),
    'used', (select count(*) from public.free_checks f where f.device_hash = v_h),
    'checks', coalesce((select jsonb_agg(private.free_view(f, s) order by f.created_at desc)
      from public.free_checks f left join public.submissions s on s.id = f.submission_id where f.device_hash = v_h), '[]'::jsonb));
end $$;

create or replace function public.free_check_seen(p jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare v_dev text := lower(coalesce(p->>'device', ''));
begin
  if v_dev !~ '^[0-9a-f]{32}$' then return jsonb_build_object('ok', false); end if;
  update public.free_checks set seen_at = now() where id = (p->>'id')::bigint and device_hash = private.free_hash(v_dev) and seen_at is null;
  return jsonb_build_object('ok', true);
end $$;

-- ---------------------------------------------------------------- Sir: how many free checks, and the list
create or replace function public.free_check_admin()
returns jsonb language plpgsql stable security definer set search_path = '' as $$
begin
  if not (private.is_admin() or private.is_assistant()) then raise exception 'not allowed' using errcode = '42501'; end if;
  return jsonb_build_object('limit', private.free_limit(), 'student', private.free_student(),
    'month', (select count(*) from public.free_checks where created_at >= date_trunc('month', now())),
    'rows', coalesce((select jsonb_agg(jsonb_build_object('id', f.id, 'at', f.created_at, 'name', f.name, 'email', f.email,
             'phone', f.phone, 'phone2', f.phone2, 'exam', f.exam, 'session', f.exam_session, 'mode', f.mode,
             'submission', f.submission_id, 'status', s.status, 'marks', s.final_marks, 'max', coalesce(s.max_marks, s.ai_max), 'seen', f.seen_at)
             order by f.created_at desc)
      from (select * from public.free_checks order by created_at desc limit 200) f left join public.submissions s on s.id = f.submission_id), '[]'::jsonb));
end $$;

create or replace function public.free_check_set_limit(p_limit integer)
returns jsonb language plpgsql security definer set search_path = '' as $$
begin
  if not private.is_admin() then raise exception 'only Sir can change this' using errcode = '42501'; end if;
  if p_limit is null or p_limit < 0 or p_limit > 50 then raise exception 'bad_limit' using errcode = 'P0001', hint = 'Between 0 and 50.'; end if;
  insert into private.settings (key, value) values ('free_checks', p_limit::text) on conflict (key) do update set value = excluded.value;
  insert into public.activity_log (actor_id, actor_role, action, entity, entity_id, detail)
  values (auth.uid(), 'admin', 'free_checks.limit', 'setting', 'free_checks', jsonb_build_object('limit', p_limit));
  return jsonb_build_object('ok', true, 'limit', p_limit);
end $$;

revoke execute on function private.free_student(), private.free_limit(), private.free_hash(text), private.free_view(public.free_checks, public.submissions) from public, anon, authenticated;
revoke execute on function public.free_check_config(), public.free_check_submit(jsonb), public.free_check_lookup(jsonb), public.free_check_status(jsonb),
  public.free_check_seen(jsonb), public.free_check_admin(), public.free_check_set_limit(integer) from public;
grant execute on function public.free_check_config(), public.free_check_submit(jsonb), public.free_check_lookup(jsonb), public.free_check_status(jsonb),
  public.free_check_seen(jsonb) to anon, authenticated;
grant execute on function public.free_check_admin(), public.free_check_set_limit(integer) to authenticated;
