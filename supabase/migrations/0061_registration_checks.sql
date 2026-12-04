-- =====================================================================================
-- 0061 · registrations that land under the right campus (Part 3) with two different numbers (Part 4)
--   · every campus (school, evening, online academy) has a join code the TA gives out in class;
--     without the right code the website can't register a student under that campus
--   · a registration waits as "pending verification" until that campus's TA confirms the student
--     is on their roster (or moves it to the right campus, or rejects it); only then can a login be made
--   · "Online, directly with Sir Fazil" needs no code; it goes to the TA(s) Sir puts on that campus
--     (Waniya for now) and to Sir, never to a random TA
--   · a live selfie can come with the form, for the TA to recognise the student; deleted 60 days after
--     the decision
--   · student and parent numbers are both required and must be different, checked here as well as
--     in the form; the same number already on another student is flagged for the TA
-- =====================================================================================

-- ---------------------------------------------------------------- join codes (never readable by the public)
create table if not exists public.campus_codes (
  campus_id uuid primary key references public.campuses(id) on delete cascade,
  code text not null unique check (code ~ '^[A-Z0-9]{6}$'),
  set_at timestamptz not null default now(),
  set_by uuid references public.profiles(id) on delete set null
);
alter table public.campus_codes enable row level security;
create policy staff_2step on public.campus_codes as restrictive for all to authenticated
  using ((select private.staff_ok())) with check ((select private.staff_ok()));
-- no other rules: only the functions below read or change codes

create or replace function private.new_join_code() returns text
language plpgsql volatile set search_path = '' as $$
declare a text := 'ABCDEFGHJKMNPQRSTUVWXYZ23456789'; b bytea; c text; i int;
begin
  loop
    b := extensions.gen_random_bytes(6); c := '';
    for i in 0..5 loop c := c || substr(a, 1 + (get_byte(b, i) % length(a)), 1); end loop;
    exit when not exists (select 1 from public.campus_codes where code = c);
  end loop;
  return c;
end $$;

insert into public.campus_codes (campus_id, code)
select c.id, private.new_join_code() from public.campuses c
where c.kind in ('school', 'evening', 'online') and not exists (select 1 from public.campus_codes k where k.campus_id = c.id);

-- a campus Sir adds later gets its code straight away
create or replace function private.campus_code_auto() returns trigger
language plpgsql security definer set search_path = '' as $$
begin
  if new.kind in ('school', 'evening', 'online') then
    insert into public.campus_codes (campus_id, code) values (new.id, private.new_join_code()) on conflict (campus_id) do nothing;
  end if;
  return null;
end $$;
drop trigger if exists campuses_code on public.campuses;
create trigger campuses_code after insert or update of kind on public.campuses for each row execute function private.campus_code_auto();

-- the codes a TA can see: their own campuses (Sir: all)
create or replace function public.campus_codes_list() returns jsonb
language sql stable security definer set search_path = '' as $$
  select case when not (private.is_admin() or private.is_assistant()) then '[]'::jsonb else
    coalesce((select jsonb_agg(jsonb_build_object('campus_id', c.id, 'name', c.name, 'code', k.code, 'set_at', k.set_at) order by c.sort, c.name)
      from public.campuses c join public.campus_codes k on k.campus_id = c.id
      where c.active and (private.is_admin() or c.id in (select private.my_campus_ids()))), '[]'::jsonb) end
$$;
grant execute on function public.campus_codes_list() to authenticated;

-- a new code (the old one stops working at once), e.g. each term or when a code was shared
create or replace function public.campus_code_new(p_campus uuid) returns jsonb
language plpgsql security definer set search_path = '' as $$
declare v_code text;
begin
  if not (private.is_admin() or (private.is_assistant() and p_campus in (select private.my_campus_ids()))) then
    return jsonb_build_object('ok', false, 'reason', 'not_allowed');
  end if;
  if not exists (select 1 from public.campus_codes where campus_id = p_campus) then return jsonb_build_object('ok', false, 'reason', 'no_code'); end if;
  v_code := private.new_join_code();
  update public.campus_codes set code = v_code, set_at = now(), set_by = auth.uid() where campus_id = p_campus;
  insert into public.activity_log (actor_id, actor_role, action, entity, entity_id)
  values (auth.uid(), case when private.is_admin() then 'admin' else 'assistant' end, 'campus.code_new', 'campus', p_campus::text);
  return jsonb_build_object('ok', true, 'code', v_code);
end $$;
grant execute on function public.campus_code_new(uuid) to authenticated;

-- ---------------------------------------------------------------- Waniya on "Online, directly with Sir"
-- the direct campus's tests go to its TA too (Part 2), and its registrations to her and Sir (below)
update public.campuses set papers_to_assistants = true where kind = 'direct';
-- put the one active assistant called Waniya (or Vanya) on it; if none matches, Sir ticks it under Assistants
insert into public.assistant_campuses (assistant_id, campus_id)
select p.id, c.id from public.profiles p, public.campuses c
where c.kind = 'direct' and p.role = 'assistant' and p.status = 'active'
  and (p.full_name ~* '\m(waniya|wania|vanya|vania)\M')
  and (select count(*) from public.profiles p2 where p2.role = 'assistant' and p2.status = 'active' and p2.full_name ~* '\m(waniya|wania|vanya|vania)\M') = 1
on conflict do nothing;

-- ---------------------------------------------------------------- queries: verification, duplicates, selfie
alter table public.queries
  add column if not exists verify_state text check (verify_state is null or verify_state in ('pending', 'confirmed', 'rejected')),
  add column if not exists verified_by uuid references public.profiles(id) on delete set null,
  add column if not exists verified_at timestamptz,
  add column if not exists verify_note text check (verify_note is null or length(verify_note) <= 300),
  add column if not exists dup jsonb,
  add column if not exists ip_hash text,
  add column if not exists has_selfie boolean not null default false,
  add column if not exists gr_no text check (gr_no is null or length(gr_no) <= 30),
  add column if not exists gr_kind text check (gr_kind is null or gr_kind in ('gr', 'roll', 'admission', 'student_id'));
-- the student's GR (general register) number at their school or academy, or the number their school uses instead
alter table public.students
  add column if not exists gr_no text check (gr_no is null or length(gr_no) <= 30),
  add column if not exists gr_kind text check (gr_kind is null or gr_kind in ('gr', 'roll', 'admission', 'student_id'));

-- the same number written differently matches: "GR No. 0045", "gr-45" and "45" are all 45
create or replace function private.gr_norm(t text) returns text
language plpgsql immutable set search_path = '' as $$
declare v text := upper(coalesce(t, ''));
begin
  v := regexp_replace(v, '[^A-Z0-9]+', ' ', 'g');
  v := regexp_replace(v, '\mG R\M', ' ', 'g');
  v := regexp_replace(v, '\m(GR|NO|NUMBER|NUM|NBR|ROLL|ADM|ADMISSION|ID|STUDENT|REG|REGISTRATION|SR)\M', ' ', 'g');
  v := regexp_replace(v, '[^A-Z0-9]', '', 'g');
  if v ~ '^0+$' then return '0'; end if;
  return nullif(ltrim(v, '0'), '');
end $$;
create index if not exists students_gr on public.students (campus_id, private.gr_norm(gr_no)) where gr_no is not null;
create index if not exists queries_gr on public.queries (campus_id, private.gr_norm(gr_no)) where gr_no is not null;

-- is this number already used at this campus? (the form warns the student; it never says by whom)
create or replace function private.gr_taken(p_campus uuid, p_gr text, p_skip bigint default null) returns jsonb
language sql stable security definer set search_path = '' as $$
  with g as (select private.gr_norm(p_gr) n)
  select coalesce((select jsonb_agg(x) from (
      select jsonb_build_object('login_id', pr.login_id, 'name', pr.full_name, 'campus', c.name, 'how', 'GR number') x
        from g, public.students s join public.profiles pr on pr.id = s.id left join public.campuses c on c.id = s.campus_id
       where g.n is not null and s.campus_id = p_campus and private.gr_norm(s.gr_no) = g.n
      union all
      select jsonb_build_object('login_id', null, 'name', q.name, 'campus', c.name, 'how', 'GR number, another registration')
        from g, public.queries q left join public.campuses c on c.id = q.campus_id
       where g.n is not null and q.campus_id = p_campus and private.gr_norm(q.gr_no) = g.n and q.id is distinct from p_skip
         and coalesce(q.verify_state, '') <> 'rejected' and q.student_id is null and q.created_at > now() - interval '1 year') t), '[]'::jsonb)
$$;
revoke execute on function private.gr_taken(uuid, text, bigint) from public, anon, authenticated;

create or replace function public.gr_check(p_campus text, p_gr text) returns jsonb
language plpgsql security definer set search_path = '' as $$
declare v_ip text := private.client_ip_hash(); v_campus uuid; n int;
begin
  if private.gr_norm(p_gr) is null then return jsonb_build_object('ok', true, 'taken', false); end if;
  if v_ip is not null then
    select count(*) into n from public.rate_limits where key = 'grc:' || v_ip and at > now() - interval '1 hour';
    if n >= 40 then return jsonb_build_object('ok', false, 'reason', 'too_many'); end if;
    insert into public.rate_limits (key) values ('grc:' || v_ip);
  end if;
  select c.id into v_campus from public.campuses c
   where c.active and (lower(c.name) = lower(trim(coalesce(p_campus, ''))) or lower(trim(coalesce(p_campus, ''))) in (select lower(a) from unnest(c.aliases) a))
   order by (lower(c.name) = lower(trim(coalesce(p_campus, '')))) desc limit 1;
  if v_campus is null then return jsonb_build_object('ok', true, 'taken', false); end if;
  return jsonb_build_object('ok', true, 'taken', jsonb_array_length(private.gr_taken(v_campus, p_gr)) > 0);
end $$;
revoke execute on function public.gr_check(text, text) from public;
grant execute on function public.gr_check(text, text) to anon, authenticated;
create index if not exists queries_verify on public.queries (verify_state) where verify_state = 'pending';

create table if not exists public.query_selfies (
  query_id bigint primary key references public.queries(id) on delete cascade,
  img bytea not null check (octet_length(img) <= 120000),
  at timestamptz not null default now()
);
alter table public.query_selfies enable row level security;
create policy staff_2step on public.query_selfies as restrictive for all to authenticated
  using ((select private.staff_ok())) with check ((select private.staff_ok()));
-- no other rules: only query_selfie() below hands one out

-- staff can't tick their own verification by editing the row; only query_verify() changes it
create or replace function private.query_verify_guard() returns trigger
language plpgsql set search_path = '' as $$
begin
  if auth.uid() is not null and coalesce(current_setting('xa.system', true), '') <> '1' then
    new.verify_state := old.verify_state; new.verified_by := old.verified_by; new.verified_at := old.verified_at;
    new.verify_note := old.verify_note; new.dup := old.dup; new.ip_hash := old.ip_hash; new.has_selfie := old.has_selfie;
    -- a registration still waiting for its campus TA can't be marked enrolled by hand (Sir can)
    if old.verify_state = 'pending' and new.status = 'enrolled' and old.status <> 'enrolled' and not private.is_admin() then
      new.status := old.status;
    end if;
    -- moving a registration to another campus goes through query_verify() so the right TA gets it
    if old.verify_state is not null and new.campus_id is distinct from old.campus_id and not private.is_admin() then
      new.campus_id := old.campus_id;
    end if;
  end if;
  return new;
end $$;
drop trigger if exists queries_verify_guard on public.queries;
create trigger queries_verify_guard before update on public.queries for each row execute function private.query_verify_guard();

-- who gets a campus's registration: its TAs (least busy first). A registration is never handed to a
-- TA of another campus; with no TA it waits for Sir.
create or replace function private.route_pick(p_campus uuid, p_kind text) returns uuid
language sql stable security definer set search_path = '' as $$
  select coalesce(
    (select ac.assistant_id
       from public.assistant_campuses ac join public.profiles p on p.id = ac.assistant_id and p.status = 'active' and p.role = 'assistant'
       join public.campuses c on c.id = ac.campus_id
      where ac.campus_id = p_campus and c.kind <> 'crash'
      order by (select count(*) from public.queries q where q.assigned_to = ac.assistant_id and q.status in ('new','contacted')),
               (select max(q.assigned_at) from public.queries q where q.assigned_to = ac.assistant_id) nulls first, random()
      limit 1),
    case when p_kind in ('register', 'existing') and p_campus is distinct from (select c.id from public.campuses c where c.kind = 'crash' limit 1)
         then null
    else (select p.id from public.profiles p where p.role = 'assistant' and p.status = 'active'
          order by (select count(*) from public.queries q where q.assigned_to = p.id and q.status in ('new','contacted')),
                   (select max(q.assigned_at) from public.queries q where q.assigned_to = p.id) nulls first, random()
          limit 1) end)
$$;

create or replace function public.route_query() returns trigger
language plpgsql security definer set search_path = '' as $$
begin
  if new.assigned_to is null then
    new.assigned_to := private.route_pick(new.campus_id, new.kind);
    new.assigned_at := case when new.assigned_to is null then null else now() end;
  end if;
  return new;
end $$;

-- ---------------------------------------------------------------- the website form
create or replace function public.submit_query(p jsonb) returns jsonb
language plpgsql security definer set search_path = '' as $$
declare v_phone text := regexp_replace(coalesce(p->>'phone',''), '[^0-9+]', '', 'g');
        v_parent text := nullif(regexp_replace(coalesce(p->>'parent_phone',''), '[^0-9+]', '', 'g'), '');
        v_kind text := case when p->>'kind' in ('register','crash','existing','book','other') then p->>'kind' else 'register' end;
        v_server boolean := coalesce(auth.jwt()->>'role', '') = 'service_role';
        v_ip text := case when coalesce(auth.jwt()->>'role', '') = 'service_role' then nullif(left(p->>'ip_hash', 64), '') else private.client_ip_hash() end;
        v_campus uuid; v_ckind text; v_id bigint; v_recent int; v_student boolean; v_code text; v_dup jsonb; v_img bytea;
        v_gr text := nullif(left(upper(btrim(regexp_replace(coalesce(p->>'gr_no', ''), '\s+', ' ', 'g'))), 30), '');
        v_grk text := case when p->>'gr_kind' in ('gr', 'roll', 'admission', 'student_id') then p->>'gr_kind' else 'gr' end;
begin
  if length(v_phone) < 10 then return jsonb_build_object('ok', false, 'reason', 'phone'); end if;
  if length(trim(coalesce(p->>'name',''))) < 2 then return jsonb_build_object('ok', false, 'reason', 'name'); end if;
  v_student := v_kind in ('register', 'existing');

  -- at most 3 forms per phone and 6 per network an hour; 600 an hour site-wide
  select count(*) into v_recent from public.rate_limits where key = 'q:' || v_phone and at > now() - interval '1 hour';
  if v_recent >= 3 then return jsonb_build_object('ok', false, 'reason', 'too_many'); end if;
  if v_ip is not null and not v_server then
    select count(*) into v_recent from public.rate_limits where key = 'qi:' || v_ip and at > now() - interval '1 hour';
    if v_recent >= 6 then return jsonb_build_object('ok', false, 'reason', 'too_many'); end if;
  end if;
  select count(*) into v_recent from public.rate_limits where key like 'q:%' and at > now() - interval '1 hour';
  if v_recent >= 600 then return jsonb_build_object('ok', false, 'reason', 'busy'); end if;

  -- Part 4: a student gives two different numbers, theirs and a parent's
  if v_student then
    if v_parent is null or length(v_parent) < 10 then return jsonb_build_object('ok', false, 'reason', 'parent_phone'); end if;
    if private.phone10(v_parent) = private.phone10(v_phone) then return jsonb_build_object('ok', false, 'reason', 'same_phone'); end if;
  end if;

  select c.id, c.kind into v_campus, v_ckind from public.campuses c
   where c.active and (lower(c.name) = lower(trim(coalesce(p->>'campus','')))
      or lower(trim(coalesce(p->>'campus',''))) in (select lower(a) from unnest(c.aliases) a))
   order by (lower(c.name) = lower(trim(coalesce(p->>'campus','')))) desc limit 1;

  -- Part 3: a campus needs its join code; wrong codes are limited so they can't be guessed
  if v_student and v_campus is not null and v_ckind in ('school', 'evening', 'online') then
    v_code := upper(regexp_replace(coalesce(p->>'join_code', ''), '[^A-Za-z0-9]', '', 'g'));
    select count(*) into v_recent from public.rate_limits
     where (key = 'jc:' || private.phone10(v_phone) or (v_ip is not null and key = 'jci:' || v_ip)) and at > now() - interval '1 hour';
    if v_recent >= 8 then return jsonb_build_object('ok', false, 'reason', 'too_many'); end if;
    if not exists (select 1 from public.campus_codes k where k.campus_id = v_campus and k.code = v_code) then
      insert into public.rate_limits (key) values ('jc:' || private.phone10(v_phone));
      if v_ip is not null then insert into public.rate_limits (key) values ('jci:' || v_ip); end if;
      return jsonb_build_object('ok', false, 'reason', case when v_code = '' then 'join_code_needed' else 'join_code' end);
    end if;
  end if;

  -- the GR number (or the number the school uses instead) is required from every student
  if v_student and private.gr_norm(v_gr) is null then
    return jsonb_build_object('ok', false, 'reason', 'gr_no');
  end if;

  -- a live selfie is required from every student: a small JPEG only
  if v_student and length(coalesce(p->>'selfie', '')) between 1000 and 160000 and (p->>'selfie') like '/9j/%' then
    begin v_img := decode(p->>'selfie', 'base64'); exception when others then v_img := null; end;
    if v_img is not null and octet_length(v_img) > 120000 then v_img := null; end if;
  end if;
  if v_student and v_img is null then return jsonb_build_object('ok', false, 'reason', 'selfie'); end if;

  insert into public.rate_limits (key) values ('q:' || v_phone);
  if v_ip is not null and not v_server then insert into public.rate_limits (key) values ('qi:' || v_ip); end if;
  delete from public.rate_limits where at < now() - interval '1 day';

  -- the same number already belongs to a student: the TA sees who, and where
  if v_student then
    select jsonb_agg(jsonb_build_object('login_id', pr.login_id, 'name', pr.full_name, 'campus', c.name,
             'how', case when private.phone10(pr.phone) in (private.phone10(v_phone), private.phone10(v_parent)) then 'student number' else 'parent number' end))
      into v_dup
      from public.students s join public.profiles pr on pr.id = s.id left join public.campuses c on c.id = s.campus_id
     where private.phone10(pr.phone) in (private.phone10(v_phone), private.phone10(v_parent))
        or (s.parent_phone is not null and private.phone10(s.parent_phone) = private.phone10(v_phone));
    -- the same GR number (however it's written) already used at this campus: the student was warned and sent anyway
    if v_campus is not null then
      v_dup := coalesce(v_dup, '[]'::jsonb) || (select coalesce(jsonb_agg(d || jsonb_build_object('how', (d->>'how') || case when lower(coalesce(p->>'gr_ack', '')) in ('true', '1', 'on', 'yes') then ' · the student says it is theirs' else '' end)), '[]'::jsonb)
                                                from jsonb_array_elements(private.gr_taken(v_campus, v_gr)) d);
      if v_dup = '[]'::jsonb then v_dup := null; end if;
    end if;
  end if;

  insert into public.queries (kind, name, phone, email, parent_phone, syllabus, exam_session, campus_id, campus_text, school, note,
                              verify_state, dup, ip_hash, has_selfie, gr_no, gr_kind)
  values (v_kind,
          left(trim(p->>'name'), 80), left(v_phone, 20), nullif(left(trim(coalesce(p->>'email','')), 120), ''),
          left(v_parent, 20),
          nullif(left(p->>'syllabus', 40), ''), nullif(left(p->>'session', 40), ''), v_campus,
          case when v_campus is null then nullif(left(p->>'campus', 80), '') end,
          nullif(left(p->>'school', 120), ''), nullif(left(p->>'note', 1000), ''),
          case when v_student then 'pending' end, v_dup, v_ip, v_img is not null, case when v_student then v_gr end, case when v_student then v_grk end)
  returning id into v_id;
  if v_img is not null then insert into public.query_selfies (query_id, img) values (v_id, v_img); end if;
  return jsonb_build_object('ok', true, 'id', v_id);
end $$;
revoke execute on function public.submit_query(jsonb) from public;
grant execute on function public.submit_query(jsonb) to anon, authenticated, service_role;

-- ---------------------------------------------------------------- the TA's decision
-- confirm: on my roster · reject: not my student · move: belongs to another campus (its TA gets it)
create or replace function public.query_verify(p_id bigint, p_action text, p_campus uuid default null, p_note text default null)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare q public.queries; v_ta uuid; v_name text; v_admin boolean := private.is_admin();
begin
  select * into q from public.queries where id = p_id;
  if q.id is null then return jsonb_build_object('ok', false, 'reason', 'gone'); end if;
  if not (v_admin or (private.is_assistant() and (q.assigned_to = auth.uid() or q.campus_id in (select private.my_campus_ids())))) then
    return jsonb_build_object('ok', false, 'reason', 'not_allowed');
  end if;
  if q.verify_state is null then return jsonb_build_object('ok', false, 'reason', 'not_needed'); end if;
  perform set_config('xa.system', '1', true);
  if p_action = 'confirm' then
    -- only someone who teaches that campus can say the student is on its roster
    if not v_admin and not (q.campus_id in (select private.my_campus_ids())) then
      perform set_config('xa.system', '', true);
      return jsonb_build_object('ok', false, 'reason', 'campus_not_yours');
    end if;
    update public.queries set verify_state = 'confirmed', verified_by = auth.uid(), verified_at = now(),
           verify_note = nullif(left(btrim(coalesce(p_note, '')), 300), '') where id = p_id;
  elsif p_action = 'reject' then
    update public.queries set verify_state = 'rejected', verified_by = auth.uid(), verified_at = now(),
           verify_note = nullif(left(btrim(coalesce(p_note, '')), 300), ''), status = 'closed', closed_at = now() where id = p_id;
  elsif p_action = 'move' then
    if p_campus is null or not exists (select 1 from public.campuses c where c.id = p_campus and c.active) then
      perform set_config('xa.system', '', true);
      return jsonb_build_object('ok', false, 'reason', 'campus');
    end if;
    v_ta := private.route_pick(p_campus, q.kind);
    update public.queries set campus_id = p_campus, campus_text = null, verify_state = 'pending', verified_by = null, verified_at = null,
           verify_note = nullif(left(btrim(coalesce(p_note, '')), 300), ''),
           assigned_to = v_ta, assigned_at = case when v_ta is null then null else now() end where id = p_id;
    select c.name into v_name from public.campuses c where c.id = p_campus;
    if v_ta is not null then
      perform public.notify(v_ta, 'query', 'Registration moved to ' || v_name, q.name || ' · check they are on your roster', '/#queries');
    else
      insert into public.notifications (recipient_id, kind, title, body, link)
      select a.id, 'query', 'Registration moved to ' || v_name, q.name || ' · ' || v_name || ' has no TA yet', '/#queries'
      from public.profiles a where a.role = 'admin' and a.status = 'active';
    end if;
  else
    perform set_config('xa.system', '', true);
    return jsonb_build_object('ok', false, 'reason', 'action');
  end if;
  perform set_config('xa.system', '', true);
  insert into public.activity_log (actor_id, actor_role, action, entity, entity_id, detail)
  values (auth.uid(), case when v_admin then 'admin' else 'assistant' end, 'query.' || p_action, 'query', p_id::text,
          jsonb_build_object('name', q.name, 'campus', coalesce(p_campus, q.campus_id), 'note', p_note));
  return jsonb_build_object('ok', true);
end $$;
grant execute on function public.query_verify(bigint, text, uuid, text) to authenticated;

-- the selfie, for whoever can see the registration
create or replace function public.query_selfie(p_id bigint) returns text
language sql stable security definer set search_path = '' as $$
  select encode(s.img, 'base64') from public.query_selfies s join public.queries q on q.id = s.query_id
  where s.query_id = p_id
    and (private.is_admin() or (private.is_assistant() and (q.assigned_to = auth.uid() or q.campus_id in (select private.my_campus_ids()))))
$$;
grant execute on function public.query_selfie(bigint) to authenticated;

-- selfies go 60 days after the decision (or 120 days after the form, decided or not)
create or replace function private.selfie_sweep() returns void
language sql security definer set search_path = '' as $$
  delete from public.query_selfies s using public.queries q
  where q.id = s.query_id and ((q.verified_at is not null and q.verified_at < now() - interval '60 days') or s.at < now() - interval '120 days');
$$;
revoke execute on function private.selfie_sweep() from public, anon, authenticated;
select cron.schedule('selfie-sweep', '41 3 * * *', 'select private.selfie_sweep()');

-- ---------------------------------------------------------------- Part 4 inside the database
-- a new student always has a parent number, and it isn't the student's own
create or replace function private.student_phones_guard() returns trigger
language plpgsql security definer set search_path = '' as $$
declare v_own text;
begin
  select pr.phone into v_own from public.profiles pr where pr.id = new.id;
  if tg_op = 'INSERT' and (new.parent_phone is null or length(private.phone10(new.parent_phone)) < 10) then
    raise exception 'parent_phone_needed' using errcode = 'P0001', hint = 'Add the parent''s number.';
  end if;
  if new.parent_phone is not null and v_own is not null and private.phone10(new.parent_phone) = private.phone10(v_own) then
    raise exception 'same_phone' using errcode = 'P0001', hint = 'The parent''s number must be different from the student''s.';
  end if;
  return new;
end $$;
drop trigger if exists students_phones on public.students;
create trigger students_phones before insert or update of parent_phone on public.students
  for each row execute function private.student_phones_guard();

create or replace function private.profile_phone_guard() returns trigger
language plpgsql security definer set search_path = '' as $$
begin
  if new.role = 'student' and new.phone is not null and exists (
       select 1 from public.students s where s.id = new.id and s.parent_phone is not null
         and private.phone10(s.parent_phone) = private.phone10(new.phone)) then
    raise exception 'same_phone' using errcode = 'P0001', hint = 'The student''s number must be different from the parent''s.';
  end if;
  return new;
end $$;
drop trigger if exists profiles_phone on public.profiles;
create trigger profiles_phone before update of phone on public.profiles
  for each row execute function private.profile_phone_guard();

-- ---------------------------------------------------------------- the panel's number tiles
create or replace function public.dashboard_stats() returns jsonb
language sql stable security definer set search_path = '' as $$
  select case when private.is_admin() then jsonb_build_object(
      'students', (select count(*) from public.students),
      'open_queries', (select count(*) from public.queries where status in ('new','contacted')),
      'to_verify', (select count(*) from public.queries where verify_state = 'pending' and status in ('new','contacted')),
      'papers_waiting', (select count(*) from public.submissions where status in ('pending_review', 'awaiting_ta')),
      'assistants', (select count(*) from public.profiles where role = 'assistant' and status = 'active'),
      'signed_in_7d', (select count(*) from public.profiles where role = 'student' and last_seen_at > now() - interval '7 days'),
      'absent_today', (select count(*) from public.attendance where class_date = current_date and status = 'absent'))
  when private.is_assistant() then jsonb_build_object(
      'students', (select count(*) from public.students where campus_id in (select private.my_campus_ids())),
      'open_queries', (select count(*) from public.queries where status in ('new','contacted') and (assigned_to = auth.uid() or campus_id in (select private.my_campus_ids()))),
      'to_verify', (select count(*) from public.queries where verify_state = 'pending' and status in ('new','contacted') and (assigned_to = auth.uid() or campus_id in (select private.my_campus_ids()))),
      'papers_waiting', (select count(*) from public.submissions s where s.status in ('pending_review', 'awaiting_ta') and private.can_review_campus(s.campus_id)),
      'absent_today', (select count(*) from public.attendance a where a.class_date = current_date and a.status = 'absent' and a.campus_id in (select private.my_campus_ids())))
  else '{}'::jsonb end
$$;
