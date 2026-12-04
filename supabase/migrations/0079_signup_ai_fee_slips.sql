-- =====================================================================================
-- 0079 · Sign up, AI fee-slip checks, auto logins, campus cover, bulk access (Dec 2026)
--
--  1. New-student leads: name, WhatsApp, email and a live selfie, nothing else (kind 'lead').
--  2. "Already a student": student email required; slip + selfie required; 50 sign-ups a day per device.
--  3. The careful AI reads every slip and selfie in a half-price batch every 15 minutes (slip-check function).
--     A correct slip makes the login with no TA; anything doubtful, unpaid, reused or for another
--     campus waits for the TA in the same Queries tab. Sir turns it on or off; it counts inside his AI total.
--  4. Logins are emailed (Resend, at most 90 a day; the rest wait for the next morning). The parent's
--     login goes on WhatsApp from the TA. A bounced email puts the query back with the TA.
--  5. The device that registered (or renewed) signs in by itself once approved. After a renewal the old
--     devices are signed out and only the renewing device stays.
--  6. A paid slip opens the portal for 30 days from its date, plus Sir's grace period (10 days to start).
--     Sir or a TA can extend a whole group (a campus, a session, everyone) by N days, e.g. before an exam.
--  7. Sir manages the campus list (add, rename, hide from sign-up); each TA gets a job per campus:
--     registrations, checking or both. A campus with no registrations TA still reaches someone.
--  8. Students can copy their own login (ID and the password made for them) from the portal.
-- =====================================================================================

-- ---------------------------------------------------------------- 1. columns
alter table public.queries drop constraint if exists queries_kind_check;
alter table public.queries add constraint queries_kind_check check (kind = any (array['register','crash','existing','book','other','lead']));
alter table public.queries
  add column if not exists ai_state text,
  add column if not exists ai jsonb,
  add column if not exists ai_batch text,
  add column if not exists ai_at timestamptz,
  add column if not exists slip_hash text,
  add column if not exists auto_approved boolean not null default false,
  add column if not exists claim_hash text,
  add column if not exists claimed_at timestamptz,
  add column if not exists device_hash text,
  add column if not exists renew_device text,
  add column if not exists mail_state text,
  add column if not exists mail_note text,
  add column if not exists parent_email text check (parent_email is null or length(parent_email) <= 120);
alter table public.queries drop constraint if exists queries_ai_state_check;
alter table public.queries add constraint queries_ai_state_check check (ai_state is null or ai_state = any (array['waiting','sent','ok','doubtful','not_slip','unpaid','dup','campus','old','off','failed']));
alter table public.queries drop constraint if exists queries_mail_state_check;
alter table public.queries add constraint queries_mail_state_check check (mail_state is null or mail_state = any (array['queued','sent','failed','none']));
create index if not exists queries_slip_hash on public.queries (slip_hash) where slip_hash is not null;
create index if not exists queries_ai_open on public.queries (ai_state) where ai_state in ('waiting','sent');

alter table public.students
  add column if not exists paid_until date,
  add column if not exists selfie_retake boolean not null default false,
  add column if not exists renew_device text;

alter table public.assistant_campuses add column if not exists jobs text not null default 'both';
alter table public.assistant_campuses drop constraint if exists assistant_campuses_jobs_check;
alter table public.assistant_campuses add constraint assistant_campuses_jobs_check check (jobs = any (array['both','registrations','checking']));

alter table public.campuses add column if not exists signup boolean not null default true;

-- the TA can't write the AI's verdict, the photo fingerprint or the sign-in claim
create or replace function private.query_verify_guard() returns trigger
language plpgsql set search_path to '' as $$
begin
  if auth.uid() is not null and coalesce(current_setting('xa.system', true), '') <> '1' then
    new.verify_state := old.verify_state; new.verified_by := old.verified_by; new.verified_at := old.verified_at;
    new.verify_note := old.verify_note; new.dup := old.dup; new.ip_hash := old.ip_hash; new.has_selfie := old.has_selfie;
    new.ai_state := old.ai_state; new.ai := old.ai; new.ai_batch := old.ai_batch; new.ai_at := old.ai_at; new.slip_hash := old.slip_hash;
    new.auto_approved := old.auto_approved; new.claim_hash := old.claim_hash; new.claimed_at := old.claimed_at;
    new.device_hash := old.device_hash; new.renew_device := old.renew_device; new.mail_state := old.mail_state; new.mail_note := old.mail_note;
    if old.verify_state = 'pending' and new.status = 'enrolled' and old.status <> 'enrolled' and not private.is_admin() then
      new.status := old.status;
    end if;
    if old.verify_state is not null and new.campus_id is distinct from old.campus_id and not private.is_admin() then
      new.campus_id := old.campus_id;
    end if;
  end if;
  return new;
end $$;

-- ---------------------------------------------------------------- 2. settings
insert into private.settings (key, value) values
  ('fee_ai_on', 'on'), ('fee_grace_days', '10'), ('mail_day_cap', '90'), ('fee_min_rs', '3500'), ('fee_days', '30')
on conflict (key) do nothing;

-- ---------------------------------------------------------------- 3. email out (queue + counter)
create table if not exists public.mail_out (
  id bigint generated always as identity primary key,
  at timestamptz not null default now(),
  user_id uuid references public.profiles(id) on delete cascade,
  query_id bigint references public.queries(id) on delete set null,
  to_email text not null check (length(to_email) <= 120),
  kind text not null default 'welcome' check (kind in ('welcome', 'reset')),
  state text not null default 'queued' check (state in ('queued', 'sent', 'failed')),
  tries int not null default 0,
  sent_at timestamptz,
  provider_id text,
  error text check (error is null or length(error) <= 300)
);
create index if not exists mail_out_queued on public.mail_out (at) where state = 'queued';
alter table public.mail_out enable row level security;
drop policy if exists mail_out_staff on public.mail_out;
create policy mail_out_staff on public.mail_out for select to authenticated using (private.is_admin());

-- ---------------------------------------------------------------- 4. login copies (student portal "My login")
-- The password made for a student or parent, kept encrypted so they can copy it from their own portal.
-- Only the owner reads it back (my_login); the key lives in Vault, never in a table or this repo.
create table if not exists private.login_copies (
  user_id uuid primary key references public.profiles(id) on delete cascade,
  enc bytea not null,
  at timestamptz not null default now()
);
do $$ begin
  if not exists (select 1 from vault.secrets where name = 'login_copy_key') then
    perform vault.create_secret(encode(extensions.gen_random_bytes(32), 'hex'), 'login_copy_key', 'Encrypts the copy of each student''s password for the portal');
  end if;
end $$;
create or replace function private.login_key() returns text language sql stable security definer set search_path to '' as $$
  select decrypted_secret from vault.decrypted_secrets where name = 'login_copy_key' limit 1
$$;
revoke execute on function private.login_key() from public, anon, authenticated;

create or replace function public.login_copy_set(p_user uuid, p_pw text) returns void
language plpgsql security definer set search_path to '' as $$
begin
  if p_user is null or p_pw is null or length(p_pw) > 60 then return; end if;
  insert into private.login_copies (user_id, enc, at) values (p_user, extensions.pgp_sym_encrypt(p_pw, private.login_key()), now())
  on conflict (user_id) do update set enc = excluded.enc, at = now();
end $$;
revoke execute on function public.login_copy_set(uuid, text) from public, anon, authenticated;
grant execute on function public.login_copy_set(uuid, text) to service_role;

create or replace function public.login_copy_get(p_user uuid) returns text
language sql stable security definer set search_path to '' as $$
  select extensions.pgp_sym_decrypt(enc, private.login_key()) from private.login_copies where user_id = p_user
$$;
revoke execute on function public.login_copy_get(uuid) from public, anon, authenticated;
grant execute on function public.login_copy_get(uuid) to service_role;

-- the signed-in student (or parent) only ever sees their own
create or replace function public.my_login() returns jsonb
language plpgsql stable security definer set search_path to '' as $$
declare v_id text; v_pw text;
begin
  if auth.uid() is null then return jsonb_build_object('ok', false); end if;
  select login_id into v_id from public.profiles where id = auth.uid() and role in ('student', 'parent');
  if v_id is null then return jsonb_build_object('ok', false); end if;
  select extensions.pgp_sym_decrypt(enc, private.login_key()) into v_pw from private.login_copies where user_id = auth.uid();
  return jsonb_build_object('ok', true, 'login_id', v_id, 'password', v_pw,
    'selfie_retake', coalesce((select selfie_retake from public.students where id = auth.uid()), false),
    'paid_until', (select paid_until from public.students where id = auth.uid()),
    'grace', private.ai_setting('fee_grace_days', '10')::int);
end $$;
revoke execute on function public.my_login() from public, anon;
grant execute on function public.my_login() to authenticated;

-- ---------------------------------------------------------------- 5. campuses: the list for sign-up, managed by Sir
create or replace function public.signup_campuses() returns jsonb
language sql stable security definer set search_path to '' as $$
  select coalesce(jsonb_agg(jsonb_build_object('name', c.name, 'kind', c.kind, 'area', c.area,
           'code', c.kind in ('school', 'evening', 'online'), 'aliases', coalesce(to_jsonb(c.aliases), '[]'::jsonb))
         order by (c.kind = 'direct') desc, c.sort nulls last, c.name), '[]'::jsonb)
  from public.campuses c where c.active and c.signup and c.kind <> 'crash'
$$;
grant execute on function public.signup_campuses() to anon, authenticated;

create or replace function public.campus_save(p jsonb) returns jsonb
language plpgsql security definer set search_path to '' as $$
declare v_id uuid := nullif(p->>'id', '')::uuid; v_name text := nullif(left(btrim(coalesce(p->>'name', '')), 80), '');
        v_kind text := coalesce(nullif(p->>'kind', ''), 'evening'); v_old public.campuses;
begin
  if not private.is_admin() then return jsonb_build_object('ok', false, 'reason', 'not_allowed'); end if;
  if v_kind not in ('school', 'evening', 'online', 'direct') then return jsonb_build_object('ok', false, 'reason', 'kind'); end if;
  if v_id is null then
    if v_name is null or length(v_name) < 3 then return jsonb_build_object('ok', false, 'reason', 'name'); end if;
    if exists (select 1 from public.campuses where lower(name) = lower(v_name)) then return jsonb_build_object('ok', false, 'reason', 'taken'); end if;
    insert into public.campuses (name, kind, area, sort, active, signup)
    values (v_name, v_kind, nullif(left(btrim(coalesce(p->>'area', '')), 80), ''), (select coalesce(max(sort), 0) + 1 from public.campuses), true, true)
    returning id into v_id;
    insert into public.activity_log (actor_id, actor_role, action, entity, entity_id, detail)
    values (auth.uid(), 'admin', 'campus.added', 'campus', v_id::text, jsonb_build_object('name', v_name, 'kind', v_kind));
    return jsonb_build_object('ok', true, 'id', v_id);
  end if;
  select * into v_old from public.campuses where id = v_id;
  if v_old.id is null then return jsonb_build_object('ok', false, 'reason', 'gone'); end if;
  if v_name is not null and lower(v_name) <> lower(v_old.name) and exists (select 1 from public.campuses where lower(name) = lower(v_name) and id <> v_id) then
    return jsonb_build_object('ok', false, 'reason', 'taken');
  end if;
  update public.campuses set
    name = coalesce(v_name, name),
    -- an old name still finds the campus (links already shared in class groups keep working)
    aliases = case when v_name is not null and lower(v_name) <> lower(v_old.name) then array(select distinct x from unnest(coalesce(aliases, '{}') || v_old.name) x) else aliases end,
    area = case when p ? 'area' then nullif(left(btrim(coalesce(p->>'area', '')), 80), '') else area end,
    signup = case when p ? 'signup' then coalesce((p->>'signup')::boolean, true) else signup end
  where id = v_id;
  insert into public.activity_log (actor_id, actor_role, action, entity, entity_id, detail)
  values (auth.uid(), 'admin', 'campus.changed', 'campus', v_id::text, p - 'id');
  return jsonb_build_object('ok', true, 'id', v_id);
end $$;
revoke execute on function public.campus_save(jsonb) from public, anon;
grant execute on function public.campus_save(jsonb) to authenticated;

-- each campus at a glance: who covers registrations and checking, and what is waiting
create or replace function public.campus_cover() returns jsonb
language sql stable security definer set search_path to '' as $$
  select case when not (private.is_admin() or private.is_assistant()) then '[]'::jsonb else coalesce(jsonb_agg(x order by x->>'sort_key'), '[]'::jsonb) end from (
    select jsonb_build_object('id', c.id, 'name', c.name, 'kind', c.kind, 'signup', c.signup, 'active', c.active,
      'sort_key', lpad(coalesce(c.sort, 999)::text, 4, '0') || c.name,
      'tas', coalesce((select jsonb_agg(jsonb_build_object('id', p.id, 'name', p.full_name, 'login_id', p.login_id, 'jobs', ac.jobs) order by p.full_name)
               from public.assistant_campuses ac join public.profiles p on p.id = ac.assistant_id and p.status = 'active'
              where ac.campus_id = c.id), '[]'::jsonb),
      'reg', exists (select 1 from public.assistant_campuses ac join public.profiles p on p.id = ac.assistant_id and p.status = 'active'
                      where ac.campus_id = c.id and ac.jobs in ('both', 'registrations')),
      'chk', exists (select 1 from public.assistant_campuses ac join public.profiles p on p.id = ac.assistant_id and p.status = 'active'
                      where ac.campus_id = c.id and ac.jobs in ('both', 'checking')),
      'waiting', (select count(*) from public.queries q where q.campus_id = c.id and q.status in ('new', 'contacted')),
      'students', (select count(*) from public.students s join public.profiles p on p.id = s.id where s.campus_id = c.id and p.status in ('active', 'fee_due'))) x
    from public.campuses c
    where c.active and (private.is_admin() or c.id in (select private.my_campus_ids()))
  ) t
$$;
revoke execute on function public.campus_cover() from public, anon;
grant execute on function public.campus_cover() to authenticated;

-- Sir gives a TA a campus and a job there (null job = take the campus away)
create or replace function public.ta_campus_set(p_ta uuid, p_campus uuid, p_jobs text) returns jsonb
language plpgsql security definer set search_path to '' as $$
begin
  if not private.is_admin() then return jsonb_build_object('ok', false, 'reason', 'not_allowed'); end if;
  if not exists (select 1 from public.profiles where id = p_ta and role = 'assistant') then return jsonb_build_object('ok', false, 'reason', 'not_ta'); end if;
  if p_jobs is null then
    delete from public.assistant_campuses where assistant_id = p_ta and campus_id = p_campus;
  elsif p_jobs in ('both', 'registrations', 'checking') then
    insert into public.assistant_campuses (assistant_id, campus_id, jobs) values (p_ta, p_campus, p_jobs)
    on conflict (assistant_id, campus_id) do update set jobs = excluded.jobs;
  else return jsonb_build_object('ok', false, 'reason', 'jobs'); end if;
  insert into public.activity_log (actor_id, actor_role, action, entity, entity_id, detail)
  values (auth.uid(), 'admin', 'ta.campus', 'profile', p_ta::text, jsonb_build_object('campus', p_campus, 'jobs', p_jobs));
  return jsonb_build_object('ok', true);
end $$;
revoke execute on function public.ta_campus_set(uuid, uuid, text) from public, anon;
grant execute on function public.ta_campus_set(uuid, uuid, text) to authenticated;

-- registrations go to a TA whose job there includes registrations; a campus with none still reaches
-- the least busy TA (and Sir is told), so a form can never sit with nobody again
create or replace function private.route_pick(p_campus uuid, p_kind text) returns uuid
language sql stable security definer set search_path to '' as $$
  select coalesce(
    (select ac.assistant_id
       from public.assistant_campuses ac join public.profiles p on p.id = ac.assistant_id and p.status = 'active' and p.role = 'assistant'
       join public.campuses c on c.id = ac.campus_id
      where ac.campus_id = p_campus and c.kind <> 'crash' and ac.jobs in ('both', 'registrations')
      order by (select count(*) from public.queries q where q.assigned_to = ac.assistant_id and q.status in ('new','contacted')),
               (select max(q.assigned_at) from public.queries q where q.assigned_to = ac.assistant_id) nulls first, random()
      limit 1),
    -- "Online, directly with Sir" with no TA on it waits for Sir himself, as before
    case when (select c.kind from public.campuses c where c.id = p_campus) = 'direct' then null
    else (select p.id from public.profiles p where p.role = 'assistant' and p.status = 'active'
        and not exists (select 1 from public.assistant_campuses x where x.assistant_id = p.id and x.campus_id = p_campus and x.jobs = 'checking')
      order by (select count(*) from public.queries q where q.assigned_to = p.id and q.status in ('new','contacted')),
               (select max(q.assigned_at) from public.queries q where q.assigned_to = p.id) nulls first, random()
      limit 1) end)
$$;

create or replace function public.route_query() returns trigger
language plpgsql security definer set search_path to '' as $$
declare v_has boolean;
begin
  if new.assigned_to is null then
    new.assigned_to := private.route_pick(new.campus_id, new.kind);
    new.assigned_at := case when new.assigned_to is null then null else now() end;
    if new.campus_id is not null and new.kind in ('existing', 'register', 'lead')
       and (select kind from public.campuses where id = new.campus_id) not in ('direct', 'crash') then
      select exists (select 1 from public.assistant_campuses ac join public.profiles p on p.id = ac.assistant_id and p.status = 'active'
                      where ac.campus_id = new.campus_id and ac.jobs in ('both', 'registrations')) into v_has;
      if not v_has then
        perform public.notify_admins('query', 'No TA for ' || coalesce((select name from public.campuses where id = new.campus_id), 'a campus'),
          new.name || '''s form went to the least busy TA. Give this campus a registrations TA in Campuses.', '/#queries');
      end if;
    end if;
  end if;
  return new;
end $$;

-- the queries already stuck with nobody go to the least busy TA now
update public.queries q set assigned_to = private.route_pick(q.campus_id, q.kind), assigned_at = now()
 where q.assigned_to is null and q.status in ('new', 'contacted');

-- ---------------------------------------------------------------- 6. the website forms
create or replace function public.submit_query(p jsonb) returns jsonb
language plpgsql security definer set search_path to '' as $$
declare v_phone text := regexp_replace(coalesce(p->>'phone',''), '[^0-9+]', '', 'g');
        v_parent text := nullif(regexp_replace(coalesce(p->>'parent_phone',''), '[^0-9+]', '', 'g'), '');
        v_kind text := case when p->>'kind' in ('register','crash','existing','book','other','lead') then p->>'kind' else 'register' end;
        v_server boolean := coalesce(auth.jwt()->>'role', '') = 'service_role';
        v_ip text := case when coalesce(auth.jwt()->>'role', '') = 'service_role' then nullif(left(p->>'ip_hash', 64), '') else private.client_ip_hash() end;
        v_dev text := nullif(left(regexp_replace(coalesce(p->>'device', ''), '[^A-Za-z0-9_-]', '', 'g'), 64), '');
        v_email text := lower(nullif(left(btrim(coalesce(p->>'email','')), 120), ''));
        v_claim text := nullif(left(regexp_replace(coalesce(p->>'claim', ''), '[^a-f0-9]', '', 'g'), 64), '');
        v_campus uuid; v_ckind text; v_id bigint; v_recent int; v_student boolean; v_code text; v_dup jsonb; v_img bytea;
        v_gr text := nullif(left(upper(btrim(regexp_replace(coalesce(p->>'gr_no', ''), '\s+', ' ', 'g'))), 30), '');
        v_grk text := case when p->>'gr_kind' in ('gr', 'roll', 'admission', 'student_id') then p->>'gr_kind' else 'gr' end;
begin
  if length(v_phone) < 10 then return jsonb_build_object('ok', false, 'reason', 'phone'); end if;
  if length(trim(coalesce(p->>'name',''))) < 2 then return jsonb_build_object('ok', false, 'reason', 'name'); end if;
  v_student := v_kind in ('register', 'existing');

  -- the student's own email is required from every student and every new-student lead
  if (v_kind = 'existing' or v_kind = 'lead') and (v_email is null or v_email !~ '^[^\s@]+@[^\s@]+\.[^\s@]{2,}$') then
    return jsonb_build_object('ok', false, 'reason', 'email');
  end if;

  select count(*) into v_recent from public.rate_limits where key = 'q:' || v_phone and at > now() - interval '1 hour';
  if v_recent >= 25 then return jsonb_build_object('ok', false, 'reason', 'too_many'); end if;
  if v_ip is not null and not v_server then
    select count(*) into v_recent from public.rate_limits where key = 'qi:' || v_ip and at > now() - interval '1 hour';
    if v_recent >= 60 then return jsonb_build_object('ok', false, 'reason', 'too_many'); end if;
  end if;
  -- one phone or laptop (a campus device too) can send up to 50 sign-ups a day
  if v_dev is not null then
    select count(*) into v_recent from public.rate_limits where key = 'dev:' || v_dev and at > now() - interval '1 day';
    if v_recent >= 50 then return jsonb_build_object('ok', false, 'reason', 'device_day'); end if;
  end if;
  select count(*) into v_recent from public.rate_limits where key like 'q:%' and at > now() - interval '1 hour';
  if v_recent >= 3000 then return jsonb_build_object('ok', false, 'reason', 'busy'); end if;

  if v_student then
    if v_parent is null or length(v_parent) < 10 then return jsonb_build_object('ok', false, 'reason', 'parent_phone'); end if;
    if private.phone10(v_parent) = private.phone10(v_phone) then return jsonb_build_object('ok', false, 'reason', 'same_phone'); end if;
  end if;

  select c.id, c.kind into v_campus, v_ckind from public.campuses c
   where c.active and (lower(c.name) = lower(trim(coalesce(p->>'campus','')))
      or lower(trim(coalesce(p->>'campus',''))) in (select lower(a) from unnest(c.aliases) a))
   order by (lower(c.name) = lower(trim(coalesce(p->>'campus','')))) desc limit 1;

  -- an existing student must pick a real campus
  if v_kind = 'existing' and v_campus is null then return jsonb_build_object('ok', false, 'reason', 'campus'); end if;

  if v_student and v_campus is not null and v_ckind in ('school', 'evening', 'online') then
    v_code := upper(regexp_replace(coalesce(p->>'join_code', ''), '[^A-Za-z0-9]', '', 'g'));
    select count(*) into v_recent from public.rate_limits
     where (key = 'jc:' || private.phone10(v_phone) or (v_ip is not null and key = 'jci:' || v_ip)) and at > now() - interval '1 hour';
    if v_recent >= 25 then return jsonb_build_object('ok', false, 'reason', 'too_many'); end if;
    if not exists (select 1 from public.campus_codes k where k.campus_id = v_campus and k.code = v_code) then
      insert into public.rate_limits (key) values ('jc:' || private.phone10(v_phone));
      if v_ip is not null then insert into public.rate_limits (key) values ('jci:' || v_ip); end if;
      return jsonb_build_object('ok', false, 'reason', case when v_code = '' then 'join_code_needed' else 'join_code' end);
    end if;
  end if;

  if v_student and private.gr_norm(v_gr) is null then
    return jsonb_build_object('ok', false, 'reason', 'gr_no');
  end if;

  -- a live selfie from every student and every new-student lead: a small JPEG only
  if (v_student or v_kind = 'lead') and length(coalesce(p->>'selfie', '')) between 1000 and 160000 and (p->>'selfie') like '/9j/%' then
    begin v_img := decode(p->>'selfie', 'base64'); exception when others then v_img := null; end;
    if v_img is not null and octet_length(v_img) > 120000 then v_img := null; end if;
  end if;
  if (v_student or v_kind = 'lead') and v_img is null then return jsonb_build_object('ok', false, 'reason', 'selfie'); end if;

  insert into public.rate_limits (key) values ('q:' || v_phone);
  if v_ip is not null and not v_server then insert into public.rate_limits (key) values ('qi:' || v_ip); end if;
  if v_dev is not null then insert into public.rate_limits (key) values ('dev:' || v_dev); end if;
  delete from public.rate_limits where at < now() - interval '1 day';

  if v_student then
    select jsonb_agg(jsonb_build_object('login_id', pr.login_id, 'name', pr.full_name, 'campus', c.name, 'how', 'student number'))
      into v_dup
      from public.students s join public.profiles pr on pr.id = s.id left join public.campuses c on c.id = s.campus_id
     where private.phone10(pr.phone) = private.phone10(v_phone);
    if v_campus is not null then
      v_dup := coalesce(v_dup, '[]'::jsonb) || (select coalesce(jsonb_agg(d || jsonb_build_object('how', (d->>'how') || case when lower(coalesce(p->>'gr_ack', '')) in ('true', '1', 'on', 'yes') then ' · the student says it is theirs' else '' end)), '[]'::jsonb)
                                                from jsonb_array_elements(private.gr_taken(v_campus, v_gr)) d);
      if v_dup = '[]'::jsonb then v_dup := null; end if;
    end if;
  end if;

  insert into public.queries (kind, name, phone, email, parent_phone, syllabus, exam_session, campus_id, campus_text, school, note,
                              verify_state, dup, ip_hash, has_selfie, gr_no, gr_kind, device_hash, claim_hash, parent_email)
  values (v_kind,
          left(trim(p->>'name'), 80), left(v_phone, 20), v_email,
          case when v_kind = 'lead' then null else left(v_parent, 20) end,
          nullif(left(p->>'syllabus', 40), ''), nullif(left(p->>'session', 40), ''), v_campus,
          case when v_campus is null then nullif(left(p->>'campus', 80), '') end,
          nullif(left(p->>'school', 120), ''), nullif(left(p->>'note', 1000), ''),
          case when v_student then 'pending' end, v_dup, v_ip, v_img is not null, case when v_student then v_gr end, case when v_student then v_grk end,
          v_dev, v_claim,
          case when v_student then lower(nullif(left(btrim(coalesce(p->>'parent_email','')), 120), '')) end)
  returning id into v_id;
  if v_img is not null then insert into public.query_selfies (query_id, img) values (v_id, v_img); end if;
  return jsonb_build_object('ok', true, 'id', v_id);
end $$;
revoke execute on function public.submit_query(jsonb) from public;
grant execute on function public.submit_query(jsonb) to anon, authenticated, service_role;

-- renewing from the Register page: student ID and the registered WhatsApp number, plus slip and selfie
create or replace function public.renewal_query(p jsonb) returns jsonb
language plpgsql security definer set search_path to '' as $$
declare v_phone text := regexp_replace(coalesce(p->>'phone',''), '[^0-9+]', '', 'g');
        v_10 text; v_id text := upper(btrim(coalesce(p->>'student_id', ''))); v_n int; v_recent int;
        v_dev text := nullif(left(regexp_replace(coalesce(p->>'device', ''), '[^A-Za-z0-9_-]', '', 'g'), 64), '');
        v_claim text := nullif(left(regexp_replace(coalesce(p->>'claim', ''), '[^a-f0-9]', '', 'g'), 64), '');
        v_img bytea; r record; v_q bigint;
begin
  if length(v_phone) < 10 then return jsonb_build_object('ok', false, 'reason', 'phone'); end if;
  v_10 := private.phone10(v_phone);
  select count(*) into v_recent from public.rate_limits where key = 'q:' || v_phone and at > now() - interval '1 hour';
  if v_recent >= 25 then return jsonb_build_object('ok', false, 'reason', 'too_many'); end if;
  if v_dev is not null then
    select count(*) into v_recent from public.rate_limits where key = 'dev:' || v_dev and at > now() - interval '1 day';
    if v_recent >= 50 then return jsonb_build_object('ok', false, 'reason', 'device_day'); end if;
  end if;
  if length(coalesce(p->>'selfie', '')) between 1000 and 160000 and (p->>'selfie') like '/9j/%' then
    begin v_img := decode(p->>'selfie', 'base64'); exception when others then v_img := null; end;
    if v_img is not null and octet_length(v_img) > 120000 then v_img := null; end if;
  end if;
  if v_img is null then return jsonb_build_object('ok', false, 'reason', 'selfie'); end if;
  insert into public.rate_limits (key) values ('q:' || v_phone);
  if v_dev is not null then insert into public.rate_limits (key) values ('dev:' || v_dev); end if;

  select count(*) into v_n from public.students st join public.profiles pr on pr.id = st.id and pr.role = 'student' and pr.status in ('active', 'fee_due')
  where (private.phone10(pr.phone) = v_10 or private.phone10(st.parent_phone) = v_10)
    and (v_id = '' or upper(pr.login_id) = regexp_replace(v_id, '^MFM-?', 'MFM-'));
  if v_n = 0 then return jsonb_build_object('ok', false, 'reason', case when v_id = '' then 'no_match' else 'no_match_id' end); end if;
  if v_n > 1 then return jsonb_build_object('ok', false, 'reason', 'pick'); end if;
  select st.id, st.campus_id, st.syllabus, st.exam_session, pr.full_name, pr.login_id, pr.email into r
  from public.students st join public.profiles pr on pr.id = st.id and pr.role = 'student' and pr.status in ('active', 'fee_due')
  where (private.phone10(pr.phone) = v_10 or private.phone10(st.parent_phone) = v_10)
    and (v_id = '' or upper(pr.login_id) = regexp_replace(v_id, '^MFM-?', 'MFM-'));

  -- an older renewal still waiting is replaced by this one
  update public.queries set status = 'closed', closed_at = now() where student_id = r.id and purpose = 'renew' and status in ('new', 'contacted');
  insert into public.queries (kind, purpose, name, phone, email, syllabus, exam_session, campus_id, student_id, renew_month, note,
                              has_selfie, device_hash, claim_hash, renew_device)
  values ('existing', 'renew', left(r.full_name, 80), left(v_phone, 20), r.email, left(r.syllabus, 40), left(r.exam_session, 40), r.campus_id, r.id,
          nullif(left(btrim(coalesce(p->>'month', '')), 40), ''),
          left(concat_ws(' · ', 'Renewal for ' || coalesce(nullif(btrim(p->>'month'), ''), 'this month') || ' · ' || r.login_id,
                         nullif(btrim(coalesce(p->>'note', '')), '')), 1000),
          true, v_dev, v_claim, nullif(left(p->>'renew_device', 80), ''))
  returning id into v_q;
  insert into public.query_selfies (query_id, img) values (v_q, v_img);
  return jsonb_build_object('ok', true, 'id', v_q, 'first', split_part(r.full_name, ' ', 1));
end $$;
revoke execute on function public.renewal_query(jsonb) from public, anon, authenticated;
grant execute on function public.renewal_query(jsonb) to service_role;

-- renewing from inside the portal: slip + selfie; the device it's sent from is the one that stays
create or replace function public.fee_slip_send(p jsonb) returns jsonb
language plpgsql security definer set search_path to '' as $$
declare v_id uuid := private.fee_target(nullif(p->>'student', '')::uuid);
        v_path text := btrim(coalesce(p->>'path', '')); v_month text := nullif(left(btrim(coalesce(p->>'month', '')), 40), '');
        v_kind text := left(coalesce(nullif(btrim(p->>'kind'), ''), 'Fee slip'), 40); v_ref text := nullif(left(btrim(coalesce(p->>'ref', '')), 80), '');
        v_role text := private.my_role(); v_me public.profiles; r record; v_q bigint; v_recent int; v_img bytea;
begin
  if v_id is null then return jsonb_build_object('ok', false, 'reason', 'not_allowed'); end if;
  if v_path not like 'renew/' || auth.uid()::text || '/%'
     or not exists (select 1 from storage.objects o where o.bucket_id = 'slips' and o.name = v_path) then
    return jsonb_build_object('ok', false, 'reason', 'no_file');
  end if;
  if length(coalesce(p->>'selfie', '')) between 1000 and 160000 and (p->>'selfie') like '/9j/%' then
    begin v_img := decode(p->>'selfie', 'base64'); exception when others then v_img := null; end;
    if v_img is not null and octet_length(v_img) > 120000 then v_img := null; end if;
  end if;
  if v_img is null and v_role = 'student' then return jsonb_build_object('ok', false, 'reason', 'selfie'); end if;
  select count(*) into v_recent from public.rate_limits where key = 'fee:' || auth.uid() and at > now() - interval '1 hour';
  if v_recent >= 6 then return jsonb_build_object('ok', false, 'reason', 'too_many'); end if;
  insert into public.rate_limits (key) values ('fee:' || auth.uid());

  select * into v_me from public.profiles where id = auth.uid();
  select st.campus_id, st.syllabus, st.exam_session, st.parent_phone, pr.full_name, pr.login_id, pr.phone, pr.email into r
  from public.students st join public.profiles pr on pr.id = st.id where st.id = v_id;
  if r.login_id is null then return jsonb_build_object('ok', false, 'reason', 'not_allowed'); end if;

  update public.queries set status = 'closed', closed_at = now()
  where student_id = v_id and purpose = 'renew' and status in ('new', 'contacted');

  insert into public.queries (kind, purpose, name, phone, email, syllabus, exam_session, campus_id, student_id, renew_month,
                              slip_path, slip_kind, slip_ref, slip_at, note, has_selfie, ai_state, renew_device)
  values ('existing', 'renew', left(r.full_name, 80),
          left(coalesce(nullif(case when v_role = 'parent' then v_me.phone end, ''), nullif(r.phone, ''), nullif(r.parent_phone, ''), nullif(v_me.phone, ''), 'not given'), 20),
          r.email, left(r.syllabus, 40), left(r.exam_session, 40), r.campus_id, v_id,
          coalesce(v_month, to_char(now() at time zone 'Asia/Karachi', 'FMMonth YYYY')),
          v_path, v_kind, v_ref, now(),
          left('Renewal for ' || coalesce(v_month, to_char(now() at time zone 'Asia/Karachi', 'FMMonth YYYY')) || ' · ' || r.login_id
               || ' · sent from the portal by ' || case when v_role = 'parent' then 'the parent (' || coalesce(v_me.login_id, '') || ')' else 'the student' end, 1000),
          v_img is not null, case when private.ai_setting('fee_ai_on', 'on') = 'on' then 'waiting' else 'off' end,
          case when v_role = 'student' then nullif(left(p->>'device', 80), '') end)
  returning id into v_q;
  if v_img is not null then insert into public.query_selfies (query_id, img) values (v_q, v_img); end if;
  return jsonb_build_object('ok', true, 'id', v_q);
end $$;

-- ---------------------------------------------------------------- 7. devices after a renewal
-- Approving a renewal signs out every other device: their sessions end, so they can't come back by
-- themselves. The renewing device signs in with its one-time claim; any other device needs the ID and password.
create or replace function private.devices_reset_for_renewal(p_student uuid, p_device text) returns void
language plpgsql security definer set search_path to '' as $$
begin
  delete from public.student_devices where student_id = p_student;
  delete from auth.sessions where user_id = p_student;
  update public.students set renew_device = p_device where id = p_student;
end $$;
revoke execute on function private.devices_reset_for_renewal(uuid, text) from public, anon, authenticated;

create or replace function public.register_device(p_device text, p_label text default null) returns jsonb
language plpgsql security definer set search_path to '' as $$
declare v_max int; v_n int; v_swap timestamptz; v_old text; v_label text := left(p_label, 80); v_only text;
begin
  if private.my_role() is distinct from 'student' then return jsonb_build_object('ok', true); end if;
  if p_device is null or length(p_device) not between 16 and 80 then return jsonb_build_object('ok', false, 'reason', 'device'); end if;
  -- a session that was ended (a renewal signed the old devices out) can't come back by itself
  if nullif(auth.jwt()->>'session_id', '') is not null
     and not exists (select 1 from auth.sessions s where s.id = (auth.jwt()->>'session_id')::uuid) then
    return jsonb_build_object('ok', false, 'reason', 'signed_out');
  end if;
  update public.student_devices set last_at = now(), label = coalesce(v_label, label)
   where student_id = auth.uid() and device_id = p_device;
  if found then return jsonb_build_object('ok', true); end if;
  select coalesce(s.max_devices, 2), s.device_swap_at, s.renew_device into v_max, v_swap, v_only from public.students s where s.id = auth.uid();
  select count(*) into v_n from public.student_devices where student_id = auth.uid();
  if v_n < v_max then
    insert into public.student_devices (student_id, device_id, label) values (auth.uid(), p_device, v_label);
    update public.students set renew_device = null where id = auth.uid() and renew_device is not null;
    insert into public.activity_log (actor_id, actor_role, action, entity, entity_id, detail)
    values (auth.uid(), 'student', 'device.added', 'student', auth.uid()::text, jsonb_build_object('label', v_label, 'count', v_n + 1));
    return jsonb_build_object('ok', true, 'new', true);
  end if;
  if v_label is not null and (v_swap is null or v_swap < now() - interval '7 days') then
    select d.device_id into v_old from public.student_devices d
     where d.student_id = auth.uid() and d.label = v_label order by d.last_at asc nulls first limit 1;
    if v_old is not null then
      update public.student_devices set device_id = p_device, last_at = now() where student_id = auth.uid() and device_id = v_old;
      update public.students set device_swap_at = now() where id = auth.uid();
      insert into public.activity_log (actor_id, actor_role, action, entity, entity_id, detail)
      values (auth.uid(), 'student', 'device.replaced', 'student', auth.uid()::text, jsonb_build_object('label', v_label));
      return jsonb_build_object('ok', true, 'replaced', true);
    end if;
  end if;
  return jsonb_build_object('ok', false, 'reason', 'device_limit', 'max', v_max);
end $$;

-- ---------------------------------------------------------------- 8. paid access, grace, bulk extension
-- approving a renewal (by a TA, or by the AI) also sets how long the month runs
create or replace function public.approve_renewal(p_query bigint) returns jsonb
language plpgsql security definer set search_path to '' as $$
declare q public.queries; v_first text; v_system boolean := coalesce(auth.jwt()->>'role', '') = 'service_role';
        v_from date; v_days int := private.ai_setting('fee_days', '30')::int;
begin
  select * into q from public.queries where id = p_query;
  if q.id is null or q.purpose is distinct from 'renew' then return jsonb_build_object('ok', false, 'reason', 'not_found'); end if;
  if not (v_system or private.is_admin() or (private.is_assistant() and (q.assigned_to = auth.uid() or q.campus_id in (select private.my_campus_ids())))) then
    return jsonb_build_object('ok', false, 'reason', 'not_allowed');
  end if;
  update public.queries set status = 'enrolled', handled_by = auth.uid(), handled_at = now(),
         enrolled_at = coalesce(enrolled_at, now()), slip_checked_at = coalesce(slip_checked_at, now())
  where id = p_query;
  if q.student_id is not null then
    v_from := coalesce(nullif(q.ai->>'paid_on', '')::date, (now() at time zone 'Asia/Karachi')::date);
    update public.students set last_renewal = coalesce(q.renew_month, to_char(now() at time zone 'Asia/Karachi', 'FMMonth YYYY')), last_renewal_at = now(),
           paid_until = greatest(coalesce(paid_until, v_from), v_from + v_days),
           selfie_retake = case when q.ai->>'selfie' = 'bad' then true else selfie_retake end
    where id = q.student_id;
    update public.profiles set status = 'active' where id = q.student_id and status = 'fee_due';
    -- only the renewing device stays signed in
    perform private.devices_reset_for_renewal(q.student_id, coalesce(q.renew_device, q.device_hash));
    perform public.notify(q.student_id, 'fee', 'Your month is renewed',
      'Thank you. Your fee' || coalesce(' for ' || q.renew_month, '') || ' is confirmed. Your lectures and AI checker are open.', '/portal');
    select split_part(full_name, ' ', 1) into v_first from public.profiles where id = q.student_id;
    insert into public.notifications (recipient_id, kind, title, body, link)
    select l.parent_id, 'fee', 'Fee confirmed for ' || v_first, 'The fee' || coalesce(' for ' || q.renew_month, '') || ' is confirmed.', '/parent'
    from public.parent_links l where l.student_id = q.student_id;
  end if;
  insert into public.activity_log (actor_id, actor_role, action, entity, entity_id, detail)
  values (auth.uid(), case when v_system then 'system' else (select role from public.profiles where id = auth.uid()) end, 'query.renewal_approved', 'query', p_query::text,
          jsonb_build_object('month', q.renew_month, 'student', q.student_id, 'by_ai', v_system));
  return jsonb_build_object('ok', true);
end $$;
revoke execute on function public.approve_renewal(bigint) from public, anon;
grant execute on function public.approve_renewal(bigint) to authenticated, service_role;

-- Sir (any campus) or a TA (own campuses): give a whole group more days, e.g. before a paper
create or replace function public.access_extend(p jsonb) returns jsonb
language plpgsql security definer set search_path to '' as $$
declare v_days int := least(greatest(coalesce((p->>'days')::int, 0), 1), 120);
        v_campus uuid := nullif(p->>'campus', '')::uuid; v_session text := nullif(btrim(coalesce(p->>'session', '')), '');
        v_reason text := nullif(left(btrim(coalesce(p->>'reason', '')), 120), '');
        v_today date := (now() at time zone 'Asia/Karachi')::date; v_n int := 0; s record;
begin
  if not (private.is_admin() or private.is_assistant()) then return jsonb_build_object('ok', false, 'reason', 'not_allowed'); end if;
  if v_campus is null and not private.is_admin() then return jsonb_build_object('ok', false, 'reason', 'campus_needed'); end if;
  if v_campus is not null and not (private.is_admin() or v_campus in (select private.my_campus_ids())) then
    return jsonb_build_object('ok', false, 'reason', 'not_allowed');
  end if;
  if coalesce((p->>'preview')::boolean, false) then
    return jsonb_build_object('ok', true, 'count', (select count(*) from public.students st join public.profiles pr on pr.id = st.id
      where pr.role = 'student' and pr.status in ('active', 'fee_due') and (v_campus is null or st.campus_id = v_campus)
        and (v_session is null or st.exam_session = v_session)
        and (private.is_admin() or st.campus_id in (select private.my_campus_ids()))));
  end if;
  for s in select st.id, pr.status, st.paid_until from public.students st join public.profiles pr on pr.id = st.id
           where pr.role = 'student' and pr.status in ('active', 'fee_due') and (v_campus is null or st.campus_id = v_campus)
             and (v_session is null or st.exam_session = v_session)
             and (private.is_admin() or st.campus_id in (select private.my_campus_ids())) loop
    update public.students set paid_until = greatest(coalesce(paid_until, v_today), v_today) + v_days where id = s.id;
    if s.status = 'fee_due' then update public.profiles set status = 'active' where id = s.id; end if;
    perform public.notify(s.id, 'fee', 'More time on your portal',
      'Your portal access is extended by ' || v_days || ' days' || coalesce(' (' || v_reason || ')', '') || '.', '/portal');
    v_n := v_n + 1;
  end loop;
  insert into public.activity_log (actor_id, actor_role, action, entity, detail)
  values (auth.uid(), (select role from public.profiles where id = auth.uid()), 'access.extended', 'student',
          jsonb_build_object('days', v_days, 'campus', v_campus, 'session', v_session, 'reason', v_reason, 'count', v_n));
  return jsonb_build_object('ok', true, 'count', v_n);
end $$;
revoke execute on function public.access_extend(jsonb) from public, anon;
grant execute on function public.access_extend(jsonb) to authenticated;

-- every morning: a notice 3 days before access ends, and a lock after the grace period
create or replace function private.fee_sweep() returns void
language plpgsql security definer set search_path to '' as $$
declare v_today date := (now() at time zone 'Asia/Karachi')::date; v_grace int := private.ai_setting('fee_grace_days', '10')::int; s record;
begin
  for s in select st.id, pr.full_name, st.paid_until from public.students st join public.profiles pr on pr.id = st.id
           where pr.role = 'student' and pr.status = 'active' and st.paid_until is not null and st.paid_until + v_grace = v_today + 3 loop
    perform public.notify(s.id, 'fee', 'Your access ends in 3 days',
      'Renew your month from the portal: upload this month''s fee slip and a selfie.', '/portal#fee');
  end loop;
  for s in select st.id, pr.full_name from public.students st join public.profiles pr on pr.id = st.id
           where pr.role = 'student' and pr.status = 'active' and st.paid_until is not null and st.paid_until + v_grace < v_today loop
    update public.profiles set status = 'fee_due' where id = s.id;
    perform public.notify(s.id, 'fee', 'Fee due',
      'Your lectures and AI checker are locked until your fee is confirmed. Upload your fee slip in the portal.', '/portal#fee');
    insert into public.notifications (recipient_id, kind, title, body, link)
    select l.parent_id, 'fee', 'Fee due', split_part(s.full_name, ' ', 1) || '''s portal is locked until the fee is confirmed.', '/parent'
    from public.parent_links l where l.student_id = s.id;
  end loop;
end $$;
revoke execute on function private.fee_sweep() from public, anon, authenticated;

-- ---------------------------------------------------------------- 9. AI fee-slip controls and the record
create or replace function public.fee_ai_admin() returns jsonb
language plpgsql stable security definer set search_path to '' as $$
declare k timestamp := now() at time zone 'Asia/Karachi'; m0 timestamptz := date_trunc('month', k) at time zone 'Asia/Karachi';
        d0 timestamptz := date_trunc('day', k) at time zone 'Asia/Karachi'; w0 timestamptz := now() - interval '7 days';
begin
  if not private.is_admin() then return jsonb_build_object('ok', false, 'reason', 'not_allowed'); end if;
  return jsonb_build_object('ok', true, 'sir', private.is_sir(),
    'on', private.ai_setting('fee_ai_on', 'on') = 'on',
    'grace', private.ai_setting('fee_grace_days', '10')::int,
    'min_rs', private.ai_setting('fee_min_rs', '3500')::int,
    'cap', private.ai_setting('mail_day_cap', '90')::int,
    'month', jsonb_build_object(
      'checked', (select count(*) from public.ai_usage where kind = 'fee_slip' and at >= m0),
      'cost_rs', case when private.is_sir() then (select round(coalesce(sum(cost_rs), 0), 2) from public.ai_usage where kind in ('fee_slip', 'fee_gate') and at >= m0) end,
      'gate', (select count(*) from public.ai_usage where kind = 'fee_gate' and at >= m0),
      'auto', (select count(*) from public.queries where auto_approved and ai_at >= m0),
      'to_ta', (select count(*) from public.queries where ai_state in ('doubtful','not_slip','unpaid','dup','campus','old') and ai_at >= m0),
      'wrong', (select count(*) from public.queries where coalesce((ai->>'wrong')::boolean, false) and ai_at >= m0)),
    'mail', jsonb_build_object(
      'today', (select count(*) from public.mail_out where state = 'sent' and sent_at >= d0),
      'week', (select count(*) from public.mail_out where state = 'sent' and sent_at >= w0),
      'month', (select count(*) from public.mail_out where state = 'sent' and sent_at >= m0),
      'queued', (select count(*) from public.mail_out where state = 'queued'),
      'failed', (select count(*) from public.mail_out where state = 'failed' and at >= m0)));
end $$;
revoke execute on function public.fee_ai_admin() from public, anon;
grant execute on function public.fee_ai_admin() to authenticated;

create or replace function public.fee_ai_set(p_on boolean, p_grace int default null) returns jsonb
language plpgsql security definer set search_path to '' as $$
begin
  if not private.is_sir() then return jsonb_build_object('ok', false, 'reason', 'not_allowed'); end if;
  if p_on is not null then
    insert into private.settings (key, value) values ('fee_ai_on', case when p_on then 'on' else 'off' end)
    on conflict (key) do update set value = excluded.value;
  end if;
  if p_grace is not null then
    insert into private.settings (key, value) values ('fee_grace_days', least(greatest(p_grace, 0), 60)::text)
    on conflict (key) do update set value = excluded.value;
  end if;
  insert into public.activity_log (actor_id, actor_role, action, entity, detail)
  values (auth.uid(), 'admin', 'fee_ai.set', 'settings', jsonb_build_object('on', p_on, 'grace', p_grace));
  return jsonb_build_object('ok', true);
end $$;
revoke execute on function public.fee_ai_set(boolean, int) from public, anon;
grant execute on function public.fee_ai_set(boolean, int) to authenticated;

-- the TA's part: send a slip back, or mark an AI decision as wrong (it shows in Sir's AI record)
create or replace function public.query_ai_action(p_id bigint, p_action text, p_note text default null) returns jsonb
language plpgsql security definer set search_path to '' as $$
declare q public.queries;
begin
  select * into q from public.queries where id = p_id;
  if q.id is null then return jsonb_build_object('ok', false, 'reason', 'gone'); end if;
  if not (private.is_admin() or (private.is_assistant() and (q.assigned_to = auth.uid() or q.campus_id in (select private.my_campus_ids())))) then
    return jsonb_build_object('ok', false, 'reason', 'not_allowed');
  end if;
  perform set_config('xa.system', '1', true);
  if p_action = 'send_back' then
    update public.queries set status = 'closed', closed_at = now(), handled_by = auth.uid(), handled_at = now(),
           verify_note = left(coalesce(nullif(btrim(p_note), ''), 'Slip sent back: upload this month''s payment'), 300),
           slip_checked_at = coalesce(slip_checked_at, now())
     where id = p_id;
  elsif p_action = 'wrong' then
    update public.queries set ai = coalesce(ai, '{}'::jsonb) || jsonb_build_object('wrong', true, 'wrong_note', left(coalesce(p_note, ''), 200), 'wrong_by', auth.uid())
     where id = p_id;
  elsif p_action = 'retry_mail' then
    update public.mail_out set state = 'queued', error = null where query_id = p_id and state = 'failed';
    update public.queries set mail_state = 'queued', mail_note = null where id = p_id;
  else return jsonb_build_object('ok', false, 'reason', 'action'); end if;
  insert into public.activity_log (actor_id, actor_role, action, entity, entity_id, detail)
  values (auth.uid(), (select role from public.profiles where id = auth.uid()), 'query.ai_' || p_action, 'query', p_id::text, jsonb_build_object('note', p_note));
  return jsonb_build_object('ok', true);
end $$;
revoke execute on function public.query_ai_action(bigint, text, text) from public, anon;
grant execute on function public.query_ai_action(bigint, text, text) to authenticated;

-- ---------------------------------------------------------------- 10. schedules
-- every 15 minutes: send waiting slips as a batch, collect finished checks, send emails
create or replace function private.slip_tick() returns void
language plpgsql security definer set search_path to '' as $$
begin
  if to_regnamespace('net') is null then return; end if;
  if not exists (select 1 from public.queries where ai_state in ('waiting', 'sent'))
     and not exists (select 1 from public.mail_out where state = 'queued') then return; end if;
  execute 'select net.http_post(url := $1, body := $2, headers := $3, timeout_milliseconds := 5000)'
    using 'https://xgrqzlfmnkdosbaahkvn.supabase.co/functions/v1/slip-check',
          jsonb_build_object('tick', true),
          jsonb_build_object('Content-Type', 'application/json', 'x-ai-secret', private.ai_setting('ai_hook_secret', ''));
end $$;
revoke execute on function private.slip_tick() from public, anon, authenticated;
do $$ begin
  if exists (select 1 from pg_namespace where nspname = 'cron') then
    if not exists (select 1 from cron.job where jobname = 'slip-tick') then
      perform cron.schedule('slip-tick', '*/15 * * * *', 'select private.slip_tick()');
    end if;
    if not exists (select 1 from cron.job where jobname = 'fee-sweep') then
      perform cron.schedule('fee-sweep', '5 0 * * *', 'select private.fee_sweep()');   -- 5:05 am Karachi
    end if;
  end if;
end $$;

-- ---------------------------------------------------------------- 12. small helpers for the server functions
create or replace function public.fee_mail_cap() returns int
language sql stable security definer set search_path to '' as $$ select private.ai_setting('mail_day_cap', '90')::int $$;
revoke execute on function public.fee_mail_cap() from public, anon, authenticated;
grant execute on function public.fee_mail_cap() to service_role;

create or replace function public.notify_service(p_to uuid, p_kind text, p_title text, p_body text, p_link text default null) returns void
language sql security definer set search_path to '' as $$ select public.notify(p_to, p_kind, p_title, p_body, p_link) $$;
revoke execute on function public.notify_service(uuid, text, text, text, text) from public, anon, authenticated;
grant execute on function public.notify_service(uuid, text, text, text, text) to service_role;

-- everything the slip checker needs about the fee rules, in one call
create or replace function public.fee_rules() returns jsonb
language sql stable security definer set search_path to '' as $$
  select jsonb_build_object('on', private.ai_setting('fee_ai_on', 'on') = 'on',
    'grace', private.ai_setting('fee_grace_days', '10')::int, 'days', private.ai_setting('fee_days', '30')::int,
    'min_rs', private.ai_setting('fee_min_rs', '3500')::int, 'rate', greatest(1, private.ai_setting('usd_rate', '300')::numeric))
$$;
revoke execute on function public.fee_rules() from public, anon, authenticated;
grant execute on function public.fee_rules() to service_role;

-- the selfie sent with a form, for the AI check only (server side)
create or replace function public.query_selfie_b64(p_id bigint) returns text
language sql stable security definer set search_path to '' as $$
  select encode(img, 'base64') from public.query_selfies where query_id = p_id
$$;
revoke execute on function public.query_selfie_b64(bigint) from public, anon, authenticated;
grant execute on function public.query_selfie_b64(bigint) to service_role;

-- the portal: a student asked to retake their selfie sends a new one; it reaches their campus TA
create or replace function public.selfie_retake(p_selfie text) returns jsonb
language plpgsql security definer set search_path to '' as $$
declare v_img bytea; r record; v_q bigint;
begin
  if private.my_role() is distinct from 'student' then return jsonb_build_object('ok', false, 'reason', 'not_allowed'); end if;
  if length(coalesce(p_selfie, '')) between 1000 and 160000 and p_selfie like '/9j/%' then
    begin v_img := decode(p_selfie, 'base64'); exception when others then v_img := null; end;
  end if;
  if v_img is null or octet_length(v_img) > 120000 then return jsonb_build_object('ok', false, 'reason', 'selfie'); end if;
  select st.campus_id, pr.full_name, pr.phone, pr.login_id into r from public.students st join public.profiles pr on pr.id = st.id where st.id = auth.uid();
  insert into public.queries (kind, name, phone, campus_id, student_id, note, has_selfie, status)
  values ('other', left(r.full_name, 80), left(coalesce(nullif(r.phone, ''), 'not given'), 20), r.campus_id, auth.uid(),
          'New selfie from the portal · ' || r.login_id || ' (the AI asked for a clearer one)', true, 'new')
  returning id into v_q;
  insert into public.query_selfies (query_id, img) values (v_q, v_img);
  update public.students set selfie_retake = false where id = auth.uid();
  return jsonb_build_object('ok', true);
end $$;
revoke execute on function public.selfie_retake(text) from public, anon;
grant execute on function public.selfie_retake(text) to authenticated;

-- the TA asks an enrolled student for a clearer selfie (it shows in their portal)
create or replace function public.selfie_ask(p_query bigint) returns jsonb
language plpgsql security definer set search_path to '' as $$
declare q public.queries;
begin
  select * into q from public.queries where id = p_query;
  if q.id is null or q.student_id is null then return jsonb_build_object('ok', false, 'reason', 'no_student'); end if;
  if not (private.is_admin() or (private.is_assistant() and (q.assigned_to = auth.uid() or q.campus_id in (select private.my_campus_ids())))) then
    return jsonb_build_object('ok', false, 'reason', 'not_allowed');
  end if;
  update public.students set selfie_retake = true where id = q.student_id;
  perform public.notify(q.student_id, 'account', 'Please take a clearer selfie', 'Open your portal profile and take a new selfie.', '/portal');
  return jsonb_build_object('ok', true);
end $$;
revoke execute on function public.selfie_ask(bigint) from public, anon;
grant execute on function public.selfie_ask(bigint) to authenticated;
