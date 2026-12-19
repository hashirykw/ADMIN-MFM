-- 0108 · MFM-00 is Sir's test portal, with its own parent login P-0 (19 Dec 2026)
-- MFM-00 is a test account (demo), not a real student: it stays off the leaderboard (board_hidden) and out of
-- the campus student counts in the admin Overview. Its parent login is now P-0 (new), and P-1 keeps only
-- Hashir's real portal MFM-1. P-0 is created with a random password nobody knows: set it from the admin panel
-- (Students → MFM-00 → parent → Reset password), which shows the new password once.
do $$
declare v uuid; kid uuid; p1 uuid; src text;
  a text := 'on p.id = s.id and p.status = ''active'' and p.role = ''student''';
begin
  select id into kid from public.profiles where login_id = 'MFM-00';
  select id into p1 from public.profiles where login_id = 'P-1';
  if kid is null then raise exception '0108: MFM-00 not found'; end if;
  select id into v from public.profiles where login_id = 'P-0';
  if v is null then
    v := gen_random_uuid();
    insert into auth.users (id, instance_id, aud, role, email, encrypted_password, email_confirmed_at, raw_app_meta_data, raw_user_meta_data, created_at, updated_at)
    values (v, '00000000-0000-0000-0000-000000000000', 'authenticated', 'authenticated', 'p-0@login.mohammadfazilmaniya.com',
            extensions.crypt(encode(extensions.gen_random_bytes(24), 'base64'), extensions.gen_salt('bf')), now(),
            '{"role":"parent","provider":"email","providers":["email"]}', '{"login_id":"P-0","email_verified":true}', now(), now());
    insert into auth.identities (id, user_id, provider, provider_id, identity_data, created_at, updated_at)
    values (gen_random_uuid(), v, 'email', v::text, jsonb_build_object('sub', v::text, 'email', 'p-0@login.mohammadfazilmaniya.com', 'email_verified', false, 'phone_verified', false), now(), now());
    insert into public.profiles (id, role, full_name, login_id, status, created_by)
    values (v, 'parent', 'Parent of MFM-00 (test)', 'P-0', 'active', (select id from public.profiles where login_id = 'HASHIR'));
  end if;
  if p1 is not null then delete from public.parent_links where parent_id = p1 and student_id = kid; end if;
  insert into public.parent_links (parent_id, student_id) values (v, kid) on conflict do nothing;
  update public.students set demo = true, board_hidden = true where id = kid;

  /* test portals (demo) don't count as students in the campus overview */
  src := pg_get_functiondef('public.campus_overview'::regproc);
  if position(a || ' and not s.demo' in src) = 0 then
    if position(a in src) = 0 then raise exception '0108: anchor not found in campus_overview'; end if;
    execute replace(src, a, a || ' and not s.demo');
  end if;
end $$;
