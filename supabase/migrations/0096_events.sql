-- 0096 · crash courses and workshops on one page
--   * crash_courses now holds both: kind crash|workshop, campus or online, a date or "when" text
--     ("Starts January 2027"), venue, area, map link, time, fee, seats and whether sign-ups are open.
--   * events_public(): what the website shows (published, not over yet).
--   * event_register(p): the sign-up form. Campus crash courses: the student picks the campus near them,
--     the fee is paid at the campus. Paid online workshops: the sign-up comes through the fee-slip function
--     with the payment slip, and the slip checker confirms the seat and emails the student.
--   * Sir's day-before reminder now says "workshop" for workshops.

alter table public.crash_courses alter column starts drop not null;
alter table public.crash_courses
  add column if not exists kind text not null default 'crash',
  add column if not exists mode text not null default 'campus',
  add column if not exists ends date,
  add column if not exists when_text text,
  add column if not exists weeks int,
  add column if not exists time_text text,
  add column if not exists venue text,
  add column if not exists area text,
  add column if not exists map_url text,
  add column if not exists join_url text,
  add column if not exists fee_rs int,
  add column if not exists seats int,
  add column if not exists reg_open boolean not null default true,
  add column if not exists sort int;
do $$ begin
  alter table public.crash_courses add constraint crash_courses_kind_check check (kind in ('crash', 'workshop'));
exception when duplicate_object then null; end $$;
do $$ begin
  alter table public.crash_courses add constraint crash_courses_mode_check check (mode in ('campus', 'online'));
exception when duplicate_object then null; end $$;
do $$ begin
  alter table public.crash_courses add constraint crash_courses_lens check (
    coalesce(length(when_text), 0) <= 60 and coalesce(length(time_text), 0) <= 80 and coalesce(length(venue), 0) <= 160
    and coalesce(length(area), 0) <= 60 and coalesce(length(map_url), 0) <= 400 and coalesce(length(join_url), 0) <= 400
    and (map_url is null or map_url ~* '^https://') and (fee_rs is null or fee_rs between 0 and 200000)
    and (seats is null or seats between 1 and 5000) and (weeks is null or weeks between 1 and 60));
exception when duplicate_object then null; end $$;

-- sign-ups
alter table public.queries drop constraint if exists queries_kind_check;
alter table public.queries add constraint queries_kind_check check (kind = any (array['register','crash','existing','book','other','lead','course','workshop']));
alter table public.queries add column if not exists event_id uuid references public.crash_courses(id) on delete set null;
create index if not exists queries_event on public.queries (event_id) where event_id is not null;

alter table public.mail_out drop constraint if exists mail_out_kind_check;
alter table public.mail_out add constraint mail_out_kind_check check (kind in ('welcome', 'reset', 'order', 'course', 'event'));

-- ---------------------------------------------------------------- what the website shows
create or replace function public.events_public()
returns jsonb language sql stable security definer set search_path = '' as $$
  select coalesce(jsonb_agg(jsonb_build_object(
      'id', e.id, 'kind', e.kind, 'mode', e.mode, 'title', e.title, 'note', e.note,
      'starts', e.starts, 'ends', e.ends, 'when', e.when_text, 'weeks', e.weeks, 'time', e.time_text,
      'venue', e.venue, 'area', e.area, 'map', e.map_url, 'campuses', e.campuses, 'fee', e.fee_rs,
      'open', e.reg_open and (e.seats is null or coalesce(n.taken, 0) < e.seats),
      'full', e.seats is not null and coalesce(n.taken, 0) >= e.seats,
      'left', case when e.seats is null then null else greatest(e.seats - coalesce(n.taken, 0), 0) end)
    order by e.sort nulls last, e.starts nulls last, e.created_at), '[]'::jsonb)
  from public.crash_courses e
  left join lateral (select count(*) taken from public.queries q
                      where q.event_id = e.id and (e.fee_rs is null or e.fee_rs = 0 or e.mode = 'campus' or q.order_state = 'paid')) n on true
  where e.published and coalesce(e.ends, e.starts, (now() at time zone 'Asia/Karachi')::date) >= (now() at time zone 'Asia/Karachi')::date
$$;
grant execute on function public.events_public() to anon, authenticated;

-- ---------------------------------------------------------------- the sign-up
create or replace function public.event_register(p jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare v_server boolean := coalesce(auth.jwt()->>'role', '') = 'service_role';
        e public.crash_courses;
        v_name text := btrim(left(coalesce(p->>'name', ''), 80));
        v_ph text := regexp_replace(coalesce(p->>'phone', ''), '[^0-9+]', '', 'g');
        v_p2 text := nullif(regexp_replace(coalesce(p->>'parent_phone', ''), '[^0-9+]', '', 'g'), '');
        v_em text := lower(nullif(btrim(left(coalesce(p->>'email', ''), 120)), ''));
        v_ip text := case when v_server then nullif(left(p->>'ip_hash', 64), '') else private.client_ip_hash() end;
        v_dev text := nullif(left(regexp_replace(coalesce(p->>'device', ''), '[^A-Za-z0-9_-]', '', 'g'), 64), '');
        v_claim text := nullif(left(regexp_replace(coalesce(p->>'claim', ''), '[^a-f0-9]', '', 'g'), 64), '');
        v_place text := nullif(btrim(left(coalesce(p->>'campus', ''), 80)), '');
        v_paid boolean; v_campus uuid; v_id bigint; v_recent int; v_taken int;
begin
  begin select * into e from public.crash_courses where id = (p->>'event')::uuid and published; exception when others then e := null; end;
  if e.id is null then return jsonb_build_object('ok', false, 'reason', 'event'); end if;
  if not e.reg_open then return jsonb_build_object('ok', false, 'reason', 'closed'); end if;
  v_paid := e.mode = 'online' and coalesce(e.fee_rs, 0) > 0;
  if v_paid and not v_server then return jsonb_build_object('ok', false, 'reason', 'slip_needed'); end if;
  if length(v_name) < 2 then return jsonb_build_object('ok', false, 'reason', 'name'); end if;
  if length(private.phone10(v_ph)) < 10 then return jsonb_build_object('ok', false, 'reason', 'phone'); end if;
  if v_p2 is not null and length(private.phone10(v_p2)) < 10 then return jsonb_build_object('ok', false, 'reason', 'parent_phone'); end if;
  if v_p2 is not null and private.phone10(v_p2) = private.phone10(v_ph) then return jsonb_build_object('ok', false, 'reason', 'same_phone'); end if;
  if v_em is null or v_em !~ '^[^\s@]+@[^\s@]+\.[^\s@]{2,}$' then return jsonb_build_object('ok', false, 'reason', 'email'); end if;
  if e.mode = 'campus' then
    if v_place is null or (cardinality(e.campuses) > 0 and not (v_place = any (e.campuses))) then return jsonb_build_object('ok', false, 'reason', 'campus'); end if;
    select c.id into v_campus from public.campuses c where c.active and lower(c.name) = lower(v_place) limit 1;
  end if;
  if e.seats is not null then
    select count(*) into v_taken from public.queries q where q.event_id = e.id and (not v_paid or q.order_state = 'paid');
    if v_taken >= e.seats then return jsonb_build_object('ok', false, 'reason', 'full'); end if;
  end if;
  if exists (select 1 from public.queries q where q.event_id = e.id and private.phone10(q.phone) = private.phone10(v_ph)
              and (not v_paid or q.order_state = 'paid')) then
    return jsonb_build_object('ok', false, 'reason', 'already');
  end if;

  select count(*) into v_recent from public.rate_limits where key = 'e:' || private.phone10(v_ph) and at > now() - interval '1 hour';
  if v_recent >= 6 then return jsonb_build_object('ok', false, 'reason', 'too_many'); end if;
  if v_ip is not null and not v_server then
    select count(*) into v_recent from public.rate_limits where key = 'ei:' || v_ip and at > now() - interval '1 hour';
    if v_recent >= 20 then return jsonb_build_object('ok', false, 'reason', 'too_many'); end if;
  end if;
  insert into public.rate_limits (key) values ('e:' || private.phone10(v_ph));
  if v_ip is not null and not v_server then insert into public.rate_limits (key) values ('ei:' || v_ip); end if;

  insert into public.queries (kind, name, phone, email, parent_phone, parent_name, syllabus, exam_session, campus_id, campus_text, note,
                              amount_rs, pay_method, order_state, event_id, ip_hash, device_hash, claim_hash, purpose)
  values (e.kind, v_name, left(v_ph, 20), v_em, left(v_p2, 20), nullif(btrim(left(coalesce(p->>'parent_name', ''), 80)), ''),
          case when p->>'syllabus' in ('2058', '0493') then p->>'syllabus' else '2058' end,
          nullif(left(p->>'session', 40), ''), v_campus, case when e.mode = 'campus' then v_place else 'Online' end,
          left(concat_ws(E'\n', upper(e.kind) || ': ' || e.title, coalesce(to_char(e.starts, 'DD Mon YYYY'), e.when_text),
                         case when e.mode = 'campus' then 'Campus: ' || v_place else 'Online' end,
                         nullif('School: ' || btrim(coalesce(p->>'school', '')), 'School: '),
                         nullif(btrim(left(coalesce(p->>'note', ''), 400)), '')), 1000),
          case when v_paid then e.fee_rs end, case when v_paid then 'bank' when coalesce(e.fee_rs, 0) > 0 then 'campus' end,
          case when v_paid then 'waiting_slip' else 'new' end, e.id, v_ip, v_dev, v_claim, 'event')
  returning id into v_id;
  return jsonb_build_object('ok', true, 'id', v_id, 'amount', case when v_paid then e.fee_rs end, 'paid', v_paid);
end $$;
grant execute on function public.event_register(jsonb) to anon, authenticated;

-- ---------------------------------------------------------------- Sir's list (admin)
create or replace function public.events_admin()
returns jsonb language plpgsql stable security definer set search_path = '' as $$
begin
  if not private.is_admin() then raise exception 'not allowed' using errcode = '42501'; end if;
  return (select coalesce(jsonb_agg(to_jsonb(e) || jsonb_build_object(
            'signups', (select count(*) from public.queries q where q.event_id = e.id),
            'paid', (select count(*) from public.queries q where q.event_id = e.id and q.order_state = 'paid'))
          order by e.starts desc nulls first, e.created_at desc), '[]'::jsonb) from public.crash_courses e);
end $$;
grant execute on function public.events_admin() to authenticated;

-- ---------------------------------------------------------------- reminders say "workshop" for workshops
do $$
declare d text := pg_get_functiondef('private.broadcast_tick()'::regprocedure);
begin
  if position('select ''crash'', ''everyone'', left(''Crash course starts tomorrow: '' || c.title, 70),' in d) = 0 then raise exception 'broadcast_tick changed'; end if;
  d := replace(d, 'select ''crash'', ''everyone'', left(''Crash course starts tomorrow: '' || c.title, 70),',
    'select c.kind, ''everyone'', left(case when c.kind = ''workshop'' then ''Workshop tomorrow: '' else ''Crash course starts tomorrow: '' end || c.title, 70),');
  d := replace(d, 'left(coalesce(nullif(c.note, ''''), ''Sir Fazil''''s crash course starts tomorrow. Passages, Hadiths, the Seerah and full mocks before the exam.''), 220),',
    'left(coalesce(nullif(c.note, ''''), case when c.kind = ''workshop'' then ''Sir Fazil''''s online workshop is tomorrow'' || coalesce('' at '' || c.time_text, '''') || ''. Keep your joining link ready.'' else ''Sir Fazil''''s crash course starts tomorrow'' || coalesce('' at '' || c.venue, '''') || ''. Passages, Hadiths, the Seerah and full mocks before the exam.'' end), 220),');
  d := replace(d, '''/crash-course'', (c.starts::timestamp', '''/crash-course#'' || c.kind, (c.starts::timestamp');
  execute d;
end $$;

-- ---------------------------------------------------------------- this season (Sir edits these in the admin panel)
insert into public.crash_courses (title, kind, mode, starts, when_text, weeks, campuses, note, published, reg_open, sort)
select '16-week crash course', 'crash', 'campus', null, 'Starts January 2027', 16,
       array(select c.name from public.campuses c where c.active and c.kind = 'evening' order by c.sort nulls last, c.name),
       'Sixteen weeks before the May/June exam: every passage, every Hadith, the Seerah and the Caliphs, with timed past papers checked every week.',
       true, true, 1
where not exists (select 1 from public.crash_courses where kind = 'crash' and title = '16-week crash course');
insert into public.crash_courses (title, kind, mode, starts, when_text, campuses, note, published, reg_open, sort)
select 'Exam workshop', 'workshop', 'online', null, 'Third week of April 2027', '{}',
       'A live online workshop with Sir Fazil just before the exam: how to plan, write and time every question for full marks.',
       true, true, 2
where not exists (select 1 from public.crash_courses where kind = 'workshop' and title = 'Exam workshop');

-- ---------------------------------------------------------------- the account all payments go to
-- the website reads it live (bank card on every payment step), and the slip checker matches slips against it
create or replace function public.pay_details()
returns jsonb language sql stable security definer set search_path = '' as $$
  select jsonb_build_object('title', private.ai_setting('pay_title', ''), 'iban', private.ai_setting('pay_iban', ''),
                            'bank', private.ai_setting('pay_bank', ''), 'number', private.ai_setting('pay_number', ''))
$$;
grant execute on function public.pay_details() to anon, authenticated;

-- only Sir, with a fresh authenticator code, can change the account
create or replace function public.pay_details_set(p jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare v_amr jsonb := coalesce(auth.jwt()->'amr', '[]'::jsonb); v_fresh boolean;
        v_title text := upper(btrim(left(coalesce(p->>'title', ''), 80)));
        v_iban text := upper(regexp_replace(coalesce(p->>'iban', ''), '\s', '', 'g'));
        v_bank text := btrim(left(coalesce(p->>'bank', ''), 120));
        v_num text := regexp_replace(coalesce(p->>'number', ''), '[^0-9]', '', 'g');
begin
  if not private.is_sir() then raise exception 'Only Sir can change the payment account.' using errcode = '42501'; end if;
  select exists (select 1 from jsonb_array_elements(v_amr) a where a->>'method' = 'totp' and (a->>'timestamp')::bigint > extract(epoch from now()) - 600) into v_fresh;
  if not v_fresh then return jsonb_build_object('ok', false, 'reason', 'code_needed'); end if;
  if length(v_title) < 3 then return jsonb_build_object('ok', false, 'reason', 'title'); end if;
  if v_iban !~ '^PK\d{2}[A-Z]{4}[0-9A-Z]{16}$' then return jsonb_build_object('ok', false, 'reason', 'iban'); end if;
  if length(v_bank) < 3 then return jsonb_build_object('ok', false, 'reason', 'bank'); end if;
  if v_num <> '' and length(v_num) not between 8 and 20 then return jsonb_build_object('ok', false, 'reason', 'number'); end if;
  insert into private.settings (key, value) values ('pay_title', v_title), ('pay_iban', v_iban), ('pay_bank', v_bank), ('pay_number', v_num)
    on conflict (key) do update set value = excluded.value;
  insert into public.activity_log (actor_id, actor_role, action, entity, entity_id, detail)
    values (auth.uid(), 'admin', 'pay.account', 'setting', 'pay', jsonb_build_object('title', v_title, 'iban', v_iban, 'bank', v_bank, 'number', v_num));
  return jsonb_build_object('ok', true) || public.pay_details();
end $$;
grant execute on function public.pay_details_set(jsonb) to authenticated;

-- ---------------------------------------------------------------- passes: the slip checker confirms, the team sends the pass
alter table public.queries drop constraint if exists queries_order_state_check;
alter table public.queries add constraint queries_order_state_check check (order_state is null or order_state in
  ('new', 'waiting_slip', 'paid', 'pass_sent', 'dispatched', 'collected', 'done', 'cancelled'));
alter table public.queries add column if not exists pass_sent_at timestamptz;

create or replace function public.order_set_state(p_query bigint, p_state text, p_note text default null)
returns jsonb language plpgsql security definer set search_path = '' as $$
begin
  if not (private.is_admin() or private.is_assistant()) then raise exception 'not allowed' using errcode = '42501'; end if;
  if p_state not in ('new', 'paid', 'pass_sent', 'dispatched', 'collected', 'done', 'cancelled') then raise exception 'bad_state' using errcode = 'P0001'; end if;
  update public.queries set order_state = p_state, handled_by = auth.uid(), handled_at = now(),
         pass_sent_at = case when p_state = 'pass_sent' then now() else pass_sent_at end,
         closed_at = case when p_state in ('done', 'collected', 'cancelled', 'pass_sent') then now() else closed_at end,
         mail_note = coalesce(nullif(left(p_note, 200), ''), mail_note)
   where id = p_query and kind in ('book', 'course', 'crash', 'workshop');
  return jsonb_build_object('ok', found);
end $$;

-- the team's list of sign-ups for one event (or all)
create or replace function public.event_signups(p_event uuid default null)
returns jsonb language plpgsql stable security definer set search_path = '' as $$
begin
  if not (private.is_admin() or private.is_assistant()) then raise exception 'not allowed' using errcode = '42501'; end if;
  return (select coalesce(jsonb_agg(jsonb_build_object('id', q.id, 'kind', q.kind, 'name', q.name, 'phone', q.phone, 'parent_phone', q.parent_phone,
            'email', q.email, 'campus', q.campus_text, 'amount', q.amount_rs, 'state', q.order_state, 'ai_state', q.ai_state,
            'ai', q.ai->>'reason', 'slip', q.slip_path, 'at', q.created_at, 'pass_sent_at', q.pass_sent_at,
            'event', e.title, 'event_id', e.id, 'when', coalesce(to_char(e.starts, 'DD Mon'), e.when_text), 'join', e.join_url, 'time', e.time_text)
          order by q.created_at desc), '[]'::jsonb)
    from public.queries q join public.crash_courses e on e.id = q.event_id
   where (p_event is null or q.event_id = p_event) and q.created_at > now() - interval '400 days');
end $$;
grant execute on function public.event_signups(uuid) to authenticated;
