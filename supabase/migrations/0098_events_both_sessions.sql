-- 0098 crash courses and workshops: physical AND online, a date per place, "announcing soon" (Dec 2026)
--   * mode can now be 'both' (campuses and online together), as well as 'campus' or 'online'.
--   * sessions jsonb: one entry per place, each with its own dates and time, because a campus can start on a
--     different day from another. [{place, starts, ends, when, time, venue, area, map}] where place is a
--     campus name or 'Online'. Sir fills these in the admin panel.
--   * soon: "Announcing soon": shown on the website, but sign-ups wait until Sir switches it off.
--   * campus_fee_rs: the fee paid at the campus. fee_rs is now only the online fee (paid to Sir's account,
--     slip checked). Old campus rows are moved over.
--   * fee-slip is unchanged: a paid sign-up that comes through it with no place is the online seat.

alter table public.crash_courses
  add column if not exists sessions jsonb not null default '[]'::jsonb,
  add column if not exists soon boolean not null default false,
  add column if not exists campus_fee_rs int;
alter table public.crash_courses drop constraint if exists crash_courses_mode_check;
alter table public.crash_courses add constraint crash_courses_mode_check check (mode in ('campus', 'online', 'both'));
do $$ begin
  alter table public.crash_courses add constraint crash_courses_sessions_check check (
    jsonb_typeof(sessions) = 'array' and jsonb_array_length(sessions) <= 40 and length(sessions::text) <= 20000
    and (campus_fee_rs is null or campus_fee_rs between 0 and 200000));
exception when duplicate_object then null; end $$;

update public.crash_courses set campus_fee_rs = fee_rs, fee_rs = null where mode = 'campus' and campus_fee_rs is null and fee_rs is not null;

-- a session's date, safely ('' or rubbish is null)
create or replace function private.ev_date(t text)
returns date language sql immutable set search_path = '' as $$
  select case when t ~ '^\d{4}-\d{2}-\d{2}$' then t::date end
$$;

-- the last day anything in this event runs (null when no dates are set yet)
create or replace function private.ev_last(e public.crash_courses)
returns date language sql stable set search_path = '' as $$
  select greatest(e.ends, e.starts, (select max(coalesce(private.ev_date(s->>'ends'), private.ev_date(s->>'starts'))) from jsonb_array_elements(e.sessions) s))
$$;

-- ---------------------------------------------------------------- what the website shows
create or replace function public.events_public()
returns jsonb language sql stable security definer set search_path = '' as $$
  select coalesce(jsonb_agg(jsonb_build_object(
      'id', e.id, 'kind', e.kind, 'mode', e.mode, 'title', e.title, 'note', e.note,
      'starts', e.starts, 'ends', e.ends, 'when', e.when_text, 'weeks', e.weeks, 'time', e.time_text,
      'venue', e.venue, 'area', e.area, 'map', e.map_url, 'campuses', e.campuses,
      'fee', e.fee_rs, 'campus_fee', e.campus_fee_rs, 'soon', e.soon, 'codes', e.codes,
      'sessions', (select coalesce(jsonb_agg(jsonb_strip_nulls(jsonb_build_object(
                      'place', left(s->>'place', 80), 'starts', private.ev_date(s->>'starts'), 'ends', private.ev_date(s->>'ends'),
                      'when', nullif(left(s->>'when', 60), ''), 'time', nullif(left(s->>'time', 80), ''), 'venue', nullif(left(s->>'venue', 160), ''),
                      'area', nullif(left(s->>'area', 60), ''), 'map', case when s->>'map' ~* '^https://' then left(s->>'map', 400) end))), '[]'::jsonb)
                   from jsonb_array_elements(e.sessions) s where coalesce(s->>'place', '') <> ''),
      'open', e.reg_open and not e.soon and (e.seats is null or coalesce(n.taken, 0) < e.seats),
      'full', e.seats is not null and coalesce(n.taken, 0) >= e.seats,
      'left', case when e.seats is null then null else greatest(e.seats - coalesce(n.taken, 0), 0) end)
    order by e.sort nulls last, e.starts nulls last, e.created_at), '[]'::jsonb)
  from public.crash_courses e
  left join lateral (select count(*) taken from public.queries q
                      where q.event_id = e.id and (q.pay_method is distinct from 'bank' or q.order_state in ('paid', 'pass_sent'))) n on true
  where e.published and coalesce(private.ev_last(e), (now() at time zone 'Asia/Karachi')::date) >= (now() at time zone 'Asia/Karachi')::date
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
        v_online boolean; v_paid boolean; v_campus uuid; v_id bigint; v_recent int; v_taken int; v_s jsonb; v_when text; v_fee int;
begin
  begin select * into e from public.crash_courses where id = (p->>'event')::uuid and published; exception when others then e := null; end;
  if e.id is null then return jsonb_build_object('ok', false, 'reason', 'event'); end if;
  if e.soon then return jsonb_build_object('ok', false, 'reason', 'soon'); end if;
  if not e.reg_open then return jsonb_build_object('ok', false, 'reason', 'closed'); end if;
  -- which seat: online, or a campus. A 'both' sign-up with no place (the payment route) is the online seat.
  v_online := e.mode = 'online' or (e.mode = 'both' and (v_place is null or lower(v_place) = 'online'));
  v_paid := v_online and coalesce(e.fee_rs, 0) > 0;
  if v_paid and not v_server then return jsonb_build_object('ok', false, 'reason', 'slip_needed'); end if;
  if length(v_name) < 2 then return jsonb_build_object('ok', false, 'reason', 'name'); end if;
  if length(private.phone10(v_ph)) < 10 then return jsonb_build_object('ok', false, 'reason', 'phone'); end if;
  if v_p2 is not null and length(private.phone10(v_p2)) < 10 then return jsonb_build_object('ok', false, 'reason', 'parent_phone'); end if;
  if v_p2 is not null and private.phone10(v_p2) = private.phone10(v_ph) then return jsonb_build_object('ok', false, 'reason', 'same_phone'); end if;
  if v_em is null or v_em !~ '^[^\s@]+@[^\s@]+\.[^\s@]{2,}$' then return jsonb_build_object('ok', false, 'reason', 'email'); end if;
  if v_online then
    v_place := 'Online';
  else
    if v_place is null then return jsonb_build_object('ok', false, 'reason', 'campus'); end if;
    if jsonb_array_length(e.sessions) > 0 then
      if not exists (select 1 from jsonb_array_elements(e.sessions) s where lower(s->>'place') = lower(v_place)) then return jsonb_build_object('ok', false, 'reason', 'campus'); end if;
    elsif cardinality(e.campuses) > 0 and not (v_place = any (e.campuses)) then return jsonb_build_object('ok', false, 'reason', 'campus');
    end if;
    select c.id into v_campus from public.campuses c where c.active and lower(c.name) = lower(v_place) limit 1;
  end if;
  select s into v_s from jsonb_array_elements(e.sessions) s where lower(s->>'place') = lower(v_place) limit 1;
  v_when := coalesce(to_char(private.ev_date(v_s->>'starts'), 'DD Mon YYYY'), nullif(v_s->>'when', ''), to_char(e.starts, 'DD Mon YYYY'), e.when_text);
  v_fee := case when v_online then e.fee_rs else e.campus_fee_rs end;
  if e.seats is not null then
    select count(*) into v_taken from public.queries q where q.event_id = e.id and (q.pay_method is distinct from 'bank' or q.order_state in ('paid', 'pass_sent'));
    if v_taken >= e.seats then return jsonb_build_object('ok', false, 'reason', 'full'); end if;
  end if;
  if exists (select 1 from public.queries q where q.event_id = e.id and private.phone10(q.phone) = private.phone10(v_ph)
              and (q.pay_method is distinct from 'bank' or q.order_state in ('paid', 'pass_sent'))) then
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
          nullif(left(p->>'session', 40), ''), v_campus, v_place,
          left(concat_ws(E'\n', upper(e.kind) || ': ' || e.title, v_when,
                         case when v_online then 'Online' else 'Campus: ' || v_place end,
                         nullif(v_s->>'time', ''),
                         nullif('School: ' || btrim(coalesce(p->>'school', '')), 'School: '),
                         nullif(btrim(left(coalesce(p->>'note', ''), 400)), '')), 1000),
          case when v_paid then e.fee_rs end, case when v_paid then 'bank' when coalesce(v_fee, 0) > 0 then 'campus' end,
          case when v_paid then 'waiting_slip' else 'new' end, e.id, v_ip, v_dev, v_claim, 'event')
  returning id into v_id;
  return jsonb_build_object('ok', true, 'id', v_id, 'amount', case when v_paid then e.fee_rs end, 'paid', v_paid, 'place', v_place);
end $$;
grant execute on function public.event_register(jsonb) to anon, authenticated;

-- ---------------------------------------------------------------- this season: both events run at campuses and online
update public.crash_courses e set mode = 'both',
  sessions = (select coalesce(jsonb_agg(jsonb_build_object('place', c, 'when', e.when_text)), '[]'::jsonb) from unnest(e.campuses) c)
             || jsonb_build_array(jsonb_build_object('place', 'Online', 'when', e.when_text))
 where e.kind = 'crash' and e.title = '16-week crash course' and e.mode = 'campus' and jsonb_array_length(e.sessions) = 0;
update public.crash_courses e set mode = 'both',
  campuses = array(select c.name from public.campuses c where c.active and c.kind = 'evening' order by c.sort nulls last, c.name),
  sessions = jsonb_build_array(jsonb_build_object('place', 'Online', 'when', e.when_text))
             || (select coalesce(jsonb_agg(jsonb_build_object('place', c.name) order by c.sort nulls last, c.name), '[]'::jsonb)
                   from public.campuses c where c.active and c.kind = 'evening')
 where e.kind = 'workshop' and e.title = 'Exam workshop' and e.mode = 'online' and jsonb_array_length(e.sessions) = 0;
update public.crash_courses set note = 'A workshop with Sir Fazil just before the exam, at the campuses and live online: how to plan, write and time every question for full marks.'
 where kind = 'workshop' and title = 'Exam workshop' and note like 'A live online workshop%';
