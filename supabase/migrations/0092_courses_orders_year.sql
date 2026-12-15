-- =====================================================================================
-- 0092 · Recorded-lecture courses, notes orders, check allowances, sign-up changes, Start new year (Dec 2026)
--
--  1. Prices live here (public.shop_items), so the website, the slip checker and the admin panel agree:
--     one section Rs 3,000 · Paper 1 or Paper 2 (4 sections) Rs 11,000 · all 8 sections Rs 20,000.
--     Notes: full Study Pack Rs 8,000, each paper pack Rs 2,000.
--  2. Buying sections (kind 'course'): name, WhatsApp, parent's WhatsApp, email, exam session. The student pays
--     the exact amount to Sir's account and uploads the slip; the slip checker (every 15 minutes) reads it and,
--     when it is right, makes the student and parent logins and emails the student's login. The portal then shows
--     only the sections bought, until the end of the exam session picked.
--     A student who already bought sections buys more with the same WhatsApp + email and pays only the
--     difference: 1 section then Paper 1 = Rs 8,000 more; 1 section then everything = Rs 17,000 more.
--  3. Notes orders (kind 'book'): pay online (bank transfer + slip, checked the same way) and then courier or
--     campus pick-up, or cash on delivery / pay at the campus (the assistants handle those by hand).
--     Delivery charges depend on the city and are agreed on WhatsApp.
--  4. Checks: campus students 20 a month (refills on the 1st); section buyers 10 per section, 100 for all 8,
--     until their exam. Sir changes these from the admin panel.
--  5. Campus sign-up: parent's name optional, parent's WhatsApp required (different from the student's), no GR.
--     New-student leads give two WhatsApp numbers.
--  6. Campus fees differ, so a campus slip's amount isn't checked (fee_min_rs 0). Course and notes slips must
--     show the exact amount paid to Sir's account.
--  7. Start new year (Sir only, after the CIE exams): a fresh code from his authenticator app plus typing
--     START NEW YEAR. Deletes every student and parent login and everything they made this year.
--     Lectures, notes, mock papers, campuses, staff and settings stay.
-- =====================================================================================

-- ---------------------------------------------------------------- 1. settings
insert into private.settings (key, value) values
  ('fee_min_rs', '0'), ('ai_limit_default', '20'), ('fee_ai_on', 'on'),
  ('course_checks_section', '10'), ('course_checks_all', '100'),
  ('order_slip_days', '10'), ('fee_model', 'careful'),
  ('pay_title', 'MOHAMMAD FAZIL MANIYA'), ('pay_iban', 'PK88FAYS3001301000005148'), ('pay_bank', 'Faysal Bank, IBB Sharfabad, Karachi')
on conflict (key) do update set value = excluded.value
  where private.settings.key in ('fee_min_rs', 'ai_limit_default', 'fee_ai_on', 'pay_title', 'pay_iban', 'pay_bank');

-- ---------------------------------------------------------------- 2. prices
create table if not exists public.shop_items (
  id text primary key,
  kind text not null check (kind in ('lecture', 'notes')),
  title text not null,
  price integer not null check (price >= 0),
  sections text[] not null default '{}',
  active boolean not null default true,
  sort integer not null default 0
);
alter table public.shop_items enable row level security;
drop policy if exists shop_items_read on public.shop_items;
create policy shop_items_read on public.shop_items for select to anon, authenticated using (true);
drop policy if exists shop_items_sir on public.shop_items;
create policy shop_items_sir on public.shop_items for all to authenticated using (private.is_admin()) with check (private.is_admin());
grant select on public.shop_items to anon, authenticated;
grant insert, update, delete on public.shop_items to authenticated;

insert into public.shop_items (id, kind, title, price, sections, sort) values
  ('lec-1.1', 'lecture', 'Section 1.1 · Major themes of the Qur’an', 3000, '{1.1}', 11),
  ('lec-1.2', 'lecture', 'Section 1.2 · History and importance of the Qur’an', 3000, '{1.2}', 12),
  ('lec-1.3', 'lecture', 'Section 1.3 · Life of the Prophet ﷺ', 3000, '{1.3}', 13),
  ('lec-1.4', 'lecture', 'Section 1.4 · The first Islamic community', 3000, '{1.4}', 14),
  ('lec-2.1', 'lecture', 'Section 2.1 · Major teachings in the Hadiths', 3000, '{2.1}', 21),
  ('lec-2.2', 'lecture', 'Section 2.2 · History and importance of the Hadiths', 3000, '{2.2}', 22),
  ('lec-2.3', 'lecture', 'Section 2.3 · The period of the rightly guided caliphs', 3000, '{2.3}', 23),
  ('lec-2.4', 'lecture', 'Section 2.4 · Articles of faith and pillars of Islam', 3000, '{2.4}', 24),
  ('lec-p1', 'lecture', 'Paper 1 · all 4 sections', 11000, '{1.1,1.2,1.3,1.4}', 31),
  ('lec-p2', 'lecture', 'Paper 2 · all 4 sections', 11000, '{2.1,2.2,2.3,2.4}', 32),
  ('lec-all', 'lecture', 'The full course · all 8 sections', 20000, '{1.1,1.2,1.3,1.4,2.1,2.2,2.3,2.4}', 33),
  ('pack-all', 'notes', 'The full MFM Study Pack', 8000, '{}', 41),
  ('p1-nt', 'notes', 'Paper 1 Notes', 2000, '{}', 42),
  ('p2-nt', 'notes', 'Paper 2 Notes', 2000, '{}', 43),
  ('p1-wb', 'notes', 'Paper 1 Workbooks', 2000, '{}', 44),
  ('p2-wb', 'notes', 'Paper 2 Workbooks', 2000, '{}', 45)
on conflict (id) do nothing;

-- the cheapest way to buy a set of sections: whole papers and the full course count as bundles
create or replace function private.course_price(p_sections text[])
returns integer language plpgsql stable security definer set search_path = '' as $$
declare v_one int; v_paper1 int; v_paper2 int; v_all int; v_n1 int; v_n2 int; v_p int;
begin
  select price into v_one from public.shop_items where id = 'lec-1.1';
  select price into v_paper1 from public.shop_items where id = 'lec-p1';
  select price into v_paper2 from public.shop_items where id = 'lec-p2';
  select price into v_all from public.shop_items where id = 'lec-all';
  select count(distinct s) filter (where s like '1.%'), count(distinct s) filter (where s like '2.%')
    into v_n1, v_n2 from unnest(coalesce(p_sections, '{}')) s where s in ('1.1','1.2','1.3','1.4','2.1','2.2','2.3','2.4');
  v_p := least(v_n1 * v_one, case when v_n1 = 4 then v_paper1 else v_n1 * v_one end)
       + least(v_n2 * v_one, case when v_n2 = 4 then v_paper2 else v_n2 * v_one end);
  if v_n1 + v_n2 = 8 then v_p := least(v_p, v_all); end if;
  return v_p;
end $$;

create or replace function private.course_checks_for(p_sections text[])
returns integer language sql stable security definer set search_path = '' as $$
  select case when (select count(distinct s) from unnest(coalesce(p_sections, '{}')) s) >= 8
              then private.ai_setting('course_checks_all', '100')::int
              else (select count(distinct s) from unnest(coalesce(p_sections, '{}')) s)::int * private.ai_setting('course_checks_section', '10')::int end
$$;

-- the last day of an exam session: "May/June 2027" → 2027-06-30, "Oct/Nov 2027" → 2027-11-30
create or replace function private.session_end(p text)
returns date language sql immutable set search_path = '' as $$
  select case when p ~* 'oct|nov' then make_date(substring(p from '(\d{4})')::int, 11, 30)
              when p ~ '\d{4}' then make_date(substring(p from '(\d{4})')::int, 6, 30) end
$$;

-- ---------------------------------------------------------------- 3. students and lectures
alter table public.students
  add column if not exists course_sections text[] not null default '{}',
  add column if not exists course_until date,
  add column if not exists course_from timestamptz,
  add column if not exists course_paid integer not null default 0,
  add column if not exists course_checks integer not null default 0;
alter table public.lectures add column if not exists section text;
alter table public.lectures drop constraint if exists lectures_section_check;
alter table public.lectures add constraint lectures_section_check check (section is null or section in ('1.1','1.2','1.3','1.4','2.1','2.2','2.3','2.4'));

-- a section buyer: no campus, only the sections they paid for
create or replace function private.course_only(p_student uuid)
returns boolean language sql stable security definer set search_path = '' as $$
  select coalesce((select s.campus_id is null and cardinality(s.course_sections) > 0 from public.students s where s.id = p_student), false)
$$;

-- can the signed-in student open a lecture of this section? Campus students: everything. Section buyers: their sections, until their exam.
create or replace function private.lecture_open(p_section text)
returns boolean language sql stable security definer set search_path = '' as $$
  select case when private.my_role() <> 'student' then true
              when not private.course_only(auth.uid()) then true
              else coalesce((select p_section = any (s.course_sections) and (s.course_until is null or s.course_until >= (now() at time zone 'Asia/Karachi')::date)
                               from public.students s where s.id = auth.uid()), false) end
$$;

-- checks: a section buyer's allowance runs from the first purchase until the exam, not month by month
create or replace function private.ai_used(p_student uuid)
returns integer language sql stable security definer set search_path = '' as $$
  select count(*)::int from public.submissions
  where student_id = p_student and ai_counted and mode = 'practice'
    and created_at >= case when private.course_only(p_student)
                           then coalesce((select course_from from public.students where id = p_student), private.ai_month_start())
                           else private.ai_month_start() end
$$;
create or replace function private.ai_limit_for(p_student uuid)
returns integer language sql stable security definer set search_path = '' as $$
  select case when private.course_only(p_student)
              then (select course_checks from public.students where id = p_student)
              else coalesce((select ai_limit from public.students where id = p_student), private.ai_setting('ai_limit_default', '20')::int) end
         + private.ai_extra(p_student)
$$;

create or replace function public.my_ai_quota()
returns jsonb language sql stable security definer set search_path = '' as $$
  select case when private.my_role() = 'student' then jsonb_build_object('ok', true,
    'on', private.ai_setting('ai_marking', 'off') = 'on',
    'used', private.ai_used(auth.uid()), 'limit', private.ai_limit_for(auth.uid()),
    'period', case when private.course_only(auth.uid()) then 'course' else 'month' end,
    'until', (select course_until from public.students where id = auth.uid()),
    'sections', (select to_jsonb(course_sections) from public.students where id = auth.uid()),
    'tests_used', private.ai_tests_used(auth.uid()), 'test_limit', private.ai_test_limit_for(auth.uid()),
    'unchecked_left', greatest(0, private.ai_setting('ai_unchecked_tests', '1')::int - (select count(*) from public.submissions s where s.student_id = auth.uid() and s.unchecked_why is not null and s.created_at >= private.ai_month_start())),
    'practice_batch', private.practice_batch_now(),
    'room', private.ai_student_spent(auth.uid()) < private.ai_student_budget(auth.uid()) - 1.5)
  else jsonb_build_object('ok', false) end
$$;

-- the portal's lecture lists and the lecture page: a section buyer sees only their sections
do $mig$
declare d text;
begin
  d := pg_get_functiondef('public.my_lectures'::regproc);
  if position('lecture_open' in d) = 0 then
    if position('= any (l.courses)' in d) = 0 then raise exception 'my_lectures changed'; end if;
    execute replace(d, '= any (l.courses)', '= any (l.courses) and private.lecture_open(l.section)');
  end if;
  d := pg_get_functiondef('public.my_lessons'::regproc);
  if position('lecture_open' in d) = 0 then
    if position('= any (l.courses)' in d) = 0 then raise exception 'my_lessons changed'; end if;
    execute replace(d, '= any (l.courses)', '= any (l.courses) and private.lecture_open(l.section)');
  end if;
  d := pg_get_functiondef('public.lecture_extras'::regproc);
  if position('lecture_open' in d) = 0 then
    if position('''reason'', ''wrong_syllabus''); end if;' in d) = 0 then raise exception 'lecture_extras changed'; end if;
    execute replace(d, '''reason'', ''wrong_syllabus''); end if;',
      '''reason'', ''wrong_syllabus''); end if;' || E'\n    if not private.lecture_open(v_l.section) then return jsonb_build_object(''ok'', false, ''reason'', ''not_bought''); end if;');
  end if;
end $mig$;

-- ---------------------------------------------------------------- 4. orders on the queries list
alter table public.queries drop constraint if exists queries_kind_check;
alter table public.queries add constraint queries_kind_check check (kind = any (array['register','crash','existing','book','other','lead','course']));
alter table public.queries
  add column if not exists items jsonb,
  add column if not exists sections text[],
  add column if not exists amount_rs integer,
  add column if not exists pay_method text,
  add column if not exists delivery text,
  add column if not exists address text,
  add column if not exists city text,
  add column if not exists parent_name text,
  add column if not exists order_state text;
alter table public.queries drop constraint if exists queries_pay_method_check;
alter table public.queries add constraint queries_pay_method_check check (pay_method is null or pay_method in ('bank', 'cod', 'campus'));
alter table public.queries drop constraint if exists queries_delivery_check;
alter table public.queries add constraint queries_delivery_check check (delivery is null or delivery in ('courier', 'campus', 'none'));
alter table public.queries drop constraint if exists queries_order_state_check;
alter table public.queries add constraint queries_order_state_check check (order_state is null or order_state in ('new', 'waiting_slip', 'paid', 'dispatched', 'collected', 'done', 'cancelled'));
alter table public.mail_out drop constraint if exists mail_out_kind_check;
alter table public.mail_out add constraint mail_out_kind_check check (kind in ('welcome', 'reset', 'order', 'course'));

-- what an order costs (the website shows it before the student pays; the server works it out again on submit)
create or replace function private.order_calc(p jsonb)
returns jsonb language plpgsql stable security definer set search_path = '' as $$
declare v_kind text := case when p->>'kind' = 'course' then 'course' else 'book' end;
        v_ph text := private.phone10(p->>'phone'); v_em text := lower(btrim(coalesce(p->>'email', '')));
        v_want text[] := '{}'; v_owned text[] := '{}'; v_paid int := 0; v_stu uuid; v_amount int := 0; v_items jsonb := '[]'; r record; v_q int;
begin
  if v_kind = 'course' then
    select coalesce(array_agg(distinct s), '{}') into v_want
      from public.shop_items i, unnest(i.sections) s
     where i.kind = 'lecture' and i.active and i.id in (select jsonb_array_elements_text(coalesce(p->'items', '[]')));
    if cardinality(v_want) = 0 then return jsonb_build_object('ok', false, 'reason', 'items'); end if;
    -- a section buyer coming back: same WhatsApp and email
    if length(v_ph) >= 10 and v_em ~ '@' then
      select s.id, s.course_sections, s.course_paid into v_stu, v_owned, v_paid
        from public.students s join public.profiles pr on pr.id = s.id
       where pr.role = 'student' and private.phone10(pr.phone) = v_ph and lower(coalesce(pr.email, '')) = v_em
         and cardinality(s.course_sections) > 0 and s.campus_id is null
       order by pr.created_at desc limit 1;
    end if;
    v_want := (select coalesce(array_agg(distinct s order by s), '{}') from unnest(v_want || coalesce(v_owned, '{}')) s);
    v_amount := greatest(0, private.course_price(v_want) - coalesce(v_paid, 0));
    if v_stu is not null and v_want <@ coalesce(v_owned, '{}') then return jsonb_build_object('ok', false, 'reason', 'owned', 'owned', to_jsonb(v_owned)); end if;
    return jsonb_build_object('ok', true, 'kind', 'course', 'amount', v_amount, 'sections', to_jsonb(v_want), 'owned', to_jsonb(coalesce(v_owned, '{}')),
      'paid_before', coalesce(v_paid, 0), 'student', v_stu, 'full', private.course_price(v_want), 'checks', private.course_checks_for(v_want));
  end if;
  for r in select x->>'id' id, greatest(1, least(20, coalesce((x->>'q')::int, 1))) q from jsonb_array_elements(coalesce(p->'items', '[]')) x loop
    select price into v_q from public.shop_items where id = r.id and kind = 'notes' and active;
    if v_q is null then continue; end if;
    v_amount := v_amount + v_q * r.q;
    v_items := v_items || jsonb_build_object('id', r.id, 'q', r.q, 'price', v_q, 'title', (select title from public.shop_items where id = r.id));
  end loop;
  if jsonb_array_length(v_items) = 0 then return jsonb_build_object('ok', false, 'reason', 'items'); end if;
  return jsonb_build_object('ok', true, 'kind', 'book', 'amount', v_amount, 'items', v_items);
end $$;

create or replace function public.order_quote(p jsonb)
returns jsonb language sql stable security definer set search_path = '' as $$
  select private.order_calc(p) - 'student' || jsonb_build_object('pay', jsonb_build_object(
    'title', private.ai_setting('pay_title', ''), 'iban', private.ai_setting('pay_iban', ''), 'bank', private.ai_setting('pay_bank', '')))
$$;

-- an order: bank-transfer orders come through the fee-slip function (with the slip); cash on delivery and
-- pay-at-campus notes orders come straight from the website
create or replace function public.submit_order(p jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare v_server boolean := coalesce(auth.jwt()->>'role', '') = 'service_role';
        v_kind text := case when p->>'kind' = 'course' then 'course' else 'book' end;
        v_pay text := case when p->>'pay' in ('bank', 'cod', 'campus') then p->>'pay' else 'bank' end;
        v_del text := case when p->>'delivery' in ('courier', 'campus') then p->>'delivery' else 'none' end;
        v_name text := btrim(left(coalesce(p->>'name', ''), 80));
        v_ph text := regexp_replace(coalesce(p->>'phone', ''), '[^0-9+]', '', 'g');
        v_p2 text := nullif(regexp_replace(coalesce(p->>'parent_phone', ''), '[^0-9+]', '', 'g'), '');
        v_em text := lower(nullif(btrim(left(coalesce(p->>'email', ''), 120)), ''));
        v_ip text := case when v_server then nullif(left(p->>'ip_hash', 64), '') else private.client_ip_hash() end;
        v_dev text := nullif(left(regexp_replace(coalesce(p->>'device', ''), '[^A-Za-z0-9_-]', '', 'g'), 64), '');
        v_claim text := nullif(left(regexp_replace(coalesce(p->>'claim', ''), '[^a-f0-9]', '', 'g'), 64), '');
        v_calc jsonb; v_campus uuid; v_id bigint; v_recent int;
begin
  if v_pay = 'bank' and not v_server then return jsonb_build_object('ok', false, 'reason', 'slip_needed'); end if;
  if v_kind = 'course' and v_pay <> 'bank' then return jsonb_build_object('ok', false, 'reason', 'bank_only'); end if;
  if length(v_name) < 2 then return jsonb_build_object('ok', false, 'reason', 'name'); end if;
  if length(private.phone10(v_ph)) < 10 then return jsonb_build_object('ok', false, 'reason', 'phone'); end if;
  if (v_kind = 'course' or v_pay = 'bank') and (v_em is null or v_em !~ '^[^\s@]+@[^\s@]+\.[^\s@]{2,}$') then return jsonb_build_object('ok', false, 'reason', 'email'); end if;
  if v_kind = 'course' then
    if v_p2 is null or length(private.phone10(v_p2)) < 10 then return jsonb_build_object('ok', false, 'reason', 'parent_phone'); end if;
    if private.phone10(v_p2) = private.phone10(v_ph) then return jsonb_build_object('ok', false, 'reason', 'same_phone'); end if;
    if private.session_end(p->>'session') is null then return jsonb_build_object('ok', false, 'reason', 'session'); end if;
  end if;
  if v_kind = 'book' and v_del = 'courier' and length(btrim(coalesce(p->>'address', ''))) < 8 then return jsonb_build_object('ok', false, 'reason', 'address'); end if;
  if v_kind = 'book' and (v_del = 'campus' or v_pay = 'campus') then
    select c.id into v_campus from public.campuses c where c.active and (c.id::text = coalesce(p->>'campus_id', '') or lower(c.name) = lower(btrim(coalesce(p->>'campus', '')))) limit 1;
    if v_campus is null then return jsonb_build_object('ok', false, 'reason', 'campus'); end if;
  end if;

  select count(*) into v_recent from public.rate_limits where key = 'o:' || private.phone10(v_ph) and at > now() - interval '1 hour';
  if v_recent >= 10 then return jsonb_build_object('ok', false, 'reason', 'too_many'); end if;
  if v_ip is not null and not v_server then
    select count(*) into v_recent from public.rate_limits where key = 'oi:' || v_ip and at > now() - interval '1 hour';
    if v_recent >= 30 then return jsonb_build_object('ok', false, 'reason', 'too_many'); end if;
  end if;

  v_calc := private.order_calc(p);
  if not (v_calc->>'ok')::boolean then return v_calc - 'student'; end if;
  if (v_calc->>'amount')::int <= 0 then return jsonb_build_object('ok', false, 'reason', 'owned'); end if;

  insert into public.rate_limits (key) values ('o:' || private.phone10(v_ph));
  if v_ip is not null and not v_server then insert into public.rate_limits (key) values ('oi:' || v_ip); end if;

  insert into public.queries (kind, name, phone, email, parent_phone, parent_name, syllabus, exam_session, campus_id, campus_text, note,
                              items, sections, amount_rs, pay_method, delivery, address, city, order_state, student_id, ip_hash, device_hash, claim_hash, purpose)
  values (v_kind, v_name, left(v_ph, 20), v_em, left(v_p2, 20), nullif(btrim(left(coalesce(p->>'parent_name', ''), 80)), ''),
          case when p->>'syllabus' in ('2058', '0493') then p->>'syllabus' else '2058' end,
          nullif(left(p->>'session', 40), ''), v_campus, null, nullif(left(p->>'note', 600), ''),
          case when v_kind = 'book' then v_calc->'items' else null end,
          case when v_kind = 'course' then array(select jsonb_array_elements_text(v_calc->'sections')) end,
          (v_calc->>'amount')::int, v_pay, case when v_kind = 'course' then 'none' else v_del end,
          nullif(left(btrim(coalesce(p->>'address', '')), 240), ''), nullif(left(btrim(coalesce(p->>'city', '')), 60), ''),
          case when v_pay = 'bank' then 'waiting_slip' else 'new' end,
          nullif(v_calc->>'student', '')::uuid, v_ip, v_dev, v_claim, 'order')
  returning id into v_id;
  return jsonb_build_object('ok', true, 'id', v_id, 'amount', (v_calc->>'amount')::int);
end $$;

-- the slip was right: open the sections (the login itself is made by the slip checker before this, for a new buyer)
create or replace function public.course_grant(p_query bigint, p_student uuid)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare q public.queries; v_until date; v_all text[];
begin
  if coalesce(auth.jwt()->>'role', '') <> 'service_role' and not private.is_admin() then raise exception 'not allowed' using errcode = '42501'; end if;
  select * into q from public.queries where id = p_query and kind = 'course';
  if q.id is null then return jsonb_build_object('ok', false, 'reason', 'no_order'); end if;
  if q.order_state = 'paid' then return jsonb_build_object('ok', true, 'already', true); end if;
  v_until := private.session_end(q.exam_session);
  perform set_config('xa.system', '1', true);
  update public.students s set
    course_sections = (select coalesce(array_agg(distinct x order by x), '{}') from unnest(s.course_sections || coalesce(q.sections, '{}')) x),
    course_paid = s.course_paid + coalesce(q.amount_rs, 0),
    course_from = coalesce(s.course_from, now()),
    course_until = greatest(coalesce(s.course_until, v_until), v_until),
    exam_session = coalesce(q.exam_session, s.exam_session),
    paid_until = case when s.campus_id is null then greatest(coalesce(s.course_until, v_until), v_until) else s.paid_until end
  where s.id = p_student
  returning course_sections into v_all;
  update public.students set course_checks = private.course_checks_for(v_all) where id = p_student;
  update public.profiles set status = 'active' where id = p_student and status in ('fee_due', 'paused');
  update public.queries set order_state = 'paid', status = 'enrolled', student_id = p_student, enrolled_at = coalesce(enrolled_at, now()), closed_at = now() where id = p_query;
  insert into public.activity_log (actor_id, actor_role, action, entity, entity_id, detail)
  values (auth.uid(), 'system', 'course.granted', 'student', p_student::text, jsonb_build_object('query', p_query, 'sections', to_jsonb(v_all), 'amount', q.amount_rs));
  return jsonb_build_object('ok', true, 'sections', to_jsonb(v_all));
end $$;

-- assistants: move a notes order along (dispatched, collected, done, cancelled)
create or replace function public.order_set_state(p_query bigint, p_state text, p_note text default null)
returns jsonb language plpgsql security definer set search_path = '' as $$
begin
  if not (private.is_admin() or private.is_assistant()) then raise exception 'not allowed' using errcode = '42501'; end if;
  if p_state not in ('new', 'paid', 'dispatched', 'collected', 'done', 'cancelled') then raise exception 'bad_state' using errcode = 'P0001'; end if;
  update public.queries set order_state = p_state, handled_by = auth.uid(), handled_at = now(),
         closed_at = case when p_state in ('done', 'collected', 'cancelled') then now() else closed_at end,
         mail_note = coalesce(nullif(left(p_note, 200), ''), mail_note)
   where id = p_query and kind in ('book', 'course');
  return jsonb_build_object('ok', found);
end $$;


-- orders show as orders in Sir's and the assistants' alerts
do $mig$
declare d text := pg_get_functiondef('public.announce_query'::regproc);
        a text := '''New '' || case new.kind when ''crash'' then ''crash course '' else '''' end || ''query: ''';
begin
  if position('course order' in d) > 0 then return; end if;
  if position(a in d) = 0 then raise exception 'announce_query changed'; end if;
  execute replace(d, a, 'case new.kind when ''course'' then ''Lecture order: '' when ''book'' then ''Notes order: '' else ''New '' || case new.kind when ''crash'' then ''crash course '' else '''' end || ''query: '' end'
    || ' || case when new.amount_rs is not null then ''Rs '' || to_char(new.amount_rs, ''FM999,999'') || '' · '' else '''' end');
end $mig$;

-- ---------------------------------------------------------------- 5. campus sign-up: no GR, parent's name kept, two numbers for leads
do $mig$
declare d text := pg_get_functiondef('public.submit_query'::regproc);
begin
  if position('xa: 0092' in d) > 0 then return; end if;
  -- GR / roll number is no longer asked
  if position('if v_student and private.gr_norm(v_gr) is null then' in d) = 0 then raise exception 'submit_query changed (gr)'; end if;
  d := replace(d, 'if v_student and private.gr_norm(v_gr) is null then', 'if false and private.gr_norm(v_gr) is null then -- xa: 0092 GR not asked');
  -- a new-student lead gives a second WhatsApp number (a parent's), different from their own
  if position('  if v_student then' || E'\n' || '    if v_parent is null' in d) = 0 then raise exception 'submit_query changed (parent)'; end if;
  d := replace(d, '  if v_student then' || E'\n' || '    if v_parent is null',
    '  if v_kind = ''lead'' then' || E'\n'
    || '    if v_parent is null or length(v_parent) < 10 then return jsonb_build_object(''ok'', false, ''reason'', ''parent_phone''); end if;' || E'\n'
    || '    if private.phone10(v_parent) = private.phone10(v_phone) then return jsonb_build_object(''ok'', false, ''reason'', ''same_phone''); end if;' || E'\n'
    || '  end if;' || E'\n'
    || '  if v_student then' || E'\n' || '    if v_parent is null');
  if position('case when v_kind = ''lead'' then null else left(v_parent, 20) end' in d) = 0 then raise exception 'submit_query changed (lead parent)'; end if;
  d := replace(d, 'case when v_kind = ''lead'' then null else left(v_parent, 20) end', 'left(v_parent, 20)');
  -- the parent's name (optional) is kept for the parent login
  d := replace(d, 'verify_state, dup, ip_hash, has_selfie, gr_no, gr_kind, device_hash, claim_hash, parent_email)',
                  'verify_state, dup, ip_hash, has_selfie, gr_no, gr_kind, device_hash, claim_hash, parent_email, parent_name)');
  if position('parent_email, parent_name)' in d) = 0 then raise exception 'submit_query changed (columns)'; end if;
  d := replace(d, 'case when v_student then lower(nullif(left(btrim(coalesce(p->>''parent_email'','''')), 120), '''')) end)',
                  'case when v_student then lower(nullif(left(btrim(coalesce(p->>''parent_email'','''')), 120), '''')) end,' || E'\n'
               || '          nullif(left(btrim(coalesce(p->>''parent_name'', '''')), 80), ''''))');
  if position('p->>''parent_name''' in d) = 0 then raise exception 'submit_query changed (values)'; end if;
  execute d;
end $mig$;

-- ---------------------------------------------------------------- 6. what the slip checker needs
create or replace function public.fee_rules()
returns jsonb language sql stable security definer set search_path = '' as $$
  select jsonb_build_object('on', private.ai_setting('fee_ai_on', 'on') = 'on',
    'grace', private.ai_setting('fee_grace_days', '10')::int, 'days', private.ai_setting('fee_days', '30')::int,
    'min_rs', private.ai_setting('fee_min_rs', '0')::int, 'rate', greatest(1, private.ai_setting('usd_rate', '300')::numeric),
    'model', private.ai_setting('fee_model', 'careful'), 'order_days', private.ai_setting('order_slip_days', '10')::int,
    'pay_title', private.ai_setting('pay_title', ''), 'pay_iban', private.ai_setting('pay_iban', ''), 'pay_bank', private.ai_setting('pay_bank', ''))
$$;

-- Sir's switches for all of this (admin panel)
create or replace function public.shop_settings()
returns jsonb language plpgsql stable security definer set search_path = '' as $$
begin
  if not (private.is_admin() or private.is_assistant()) then raise exception 'not allowed' using errcode = '42501'; end if;
  return jsonb_build_object('fee_ai_on', private.ai_setting('fee_ai_on', 'on'), 'fee_model', private.ai_setting('fee_model', 'careful'),
    'month_checks', private.ai_setting('ai_limit_default', '20')::int,
    'section_checks', private.ai_setting('course_checks_section', '10')::int, 'all_checks', private.ai_setting('course_checks_all', '100')::int,
    'free_checks', private.free_limit(),
    'pay_title', private.ai_setting('pay_title', ''), 'pay_iban', private.ai_setting('pay_iban', ''), 'pay_bank', private.ai_setting('pay_bank', ''),
    'items', (select jsonb_agg(to_jsonb(i) order by i.sort) from public.shop_items i));
end $$;

create or replace function public.shop_settings_set(p jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare k text; v_ok text[] := array['fee_ai_on', 'fee_model', 'month_checks', 'section_checks', 'all_checks', 'free_checks'];
        v_key text;
begin
  if not private.is_admin() then raise exception 'only Sir can change this' using errcode = '42501'; end if;
  for k in select jsonb_object_keys(p) loop
    if not (k = any (v_ok)) then continue; end if;
    if k = 'fee_ai_on' and p->>k not in ('on', 'off') then continue; end if;
    if k = 'fee_model' and p->>k not in ('standard', 'careful') then continue; end if;
    if k in ('month_checks', 'section_checks', 'all_checks', 'free_checks') and not ((p->>k) ~ '^\d{1,3}$' and (p->>k)::int <= 300) then
      raise exception 'bad_number' using errcode = 'P0001', hint = k;
    end if;
    v_key := case k when 'month_checks' then 'ai_limit_default' when 'section_checks' then 'course_checks_section'
                    when 'all_checks' then 'course_checks_all' else k end;
    insert into private.settings (key, value) values (v_key, p->>k) on conflict (key) do update set value = excluded.value;
  end loop;
  -- section buyers' allowances follow the new numbers
  if p ? 'section_checks' or p ? 'all_checks' then
    perform set_config('xa.system', '1', true);
    update public.students set course_checks = private.course_checks_for(course_sections) where cardinality(course_sections) > 0;
  end if;
  insert into public.activity_log (actor_id, actor_role, action, entity, entity_id, detail) values (auth.uid(), 'admin', 'shop.settings', 'setting', 'shop', p);
  return public.shop_settings();
end $$;

-- ---------------------------------------------------------------- 7. Start new year
create or replace function public.year_preview()
returns jsonb language sql stable security definer set search_path = '' as $$
  select case when private.is_admin() then jsonb_build_object(
    'students', (select count(*) from public.students s where not s.demo),
    'parents', (select count(*) from public.profiles where role = 'parent'),
    'papers', (select count(*) from public.submissions),
    'queries', (select count(*) from public.queries),
    'free_checks', (select count(*) from public.free_checks),
    'two_step', private.has_2fa(auth.uid())) else null end
$$;

create or replace function public.start_new_year(p_confirm text)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare v_amr jsonb := coalesce(auth.jwt()->'amr', '[]'::jsonb); v_fresh boolean; v_s int; v_p int; v_free uuid := private.free_student();
begin
  if not private.is_sir() then raise exception 'Only Sir, signed in with his authenticator code, can start a new year.' using errcode = '42501'; end if;
  -- a code typed in the last 10 minutes, not just an old two-step session
  select exists (select 1 from jsonb_array_elements(v_amr) a where a->>'method' = 'totp' and (a->>'timestamp')::bigint > extract(epoch from now()) - 600) into v_fresh;
  if not v_fresh then return jsonb_build_object('ok', false, 'reason', 'code_needed'); end if;
  if coalesce(btrim(p_confirm), '') <> 'START NEW YEAR' then return jsonb_build_object('ok', false, 'reason', 'confirm'); end if;

  select count(*) into v_s from public.students where not demo;
  select count(*) into v_p from public.profiles where role = 'parent';

  -- papers first (their marks, costs and comments), then every student and parent login with everything that hangs off it
  delete from public.submissions where student_id in (select id from public.students where not demo) or student_id = v_free;
  delete from public.free_checks;
  delete from public.query_selfies;
  delete from public.mail_out;
  delete from public.queries;
  delete from auth.users where id in (select id from public.students where not demo);
  delete from auth.users where id in (select pr.id from public.profiles pr where pr.role = 'parent'
                                        and not exists (select 1 from public.parent_links l join public.students s on s.id = l.student_id where l.parent_id = pr.id and s.demo));
  delete from public.class_groups;
  delete from public.announcements;
  delete from public.rate_limits;
  -- demo accounts (Sir's preview logins) stay but start clean
  perform set_config('xa.system', '1', true);
  update public.students set course_sections = '{}', course_until = null, course_from = null, course_paid = 0, course_checks = 0, ai_extra = null, ai_extra_tests = null where demo;

  insert into public.activity_log (actor_id, actor_role, action, entity, entity_id, detail)
  values (auth.uid(), 'admin', 'year.started', 'setting', 'year', jsonb_build_object('students', v_s, 'parents', v_p, 'at', now()));
  return jsonb_build_object('ok', true, 'students', v_s, 'parents', v_p);
end $$;

-- ---------------------------------------------------------------- grants
revoke execute on function private.course_price(text[]), private.course_checks_for(text[]), private.course_only(uuid), private.lecture_open(text),
  private.order_calc(jsonb) from public, anon, authenticated;
grant execute on function private.lecture_open(text), private.course_only(uuid) to authenticated;
revoke execute on function public.order_quote(jsonb), public.submit_order(jsonb), public.course_grant(bigint, uuid), public.order_set_state(bigint, text, text),
  public.shop_settings(), public.shop_settings_set(jsonb), public.year_preview(), public.start_new_year(text) from public;
grant execute on function public.order_quote(jsonb), public.submit_order(jsonb) to anon, authenticated;
grant execute on function public.order_set_state(bigint, text, text), public.shop_settings(), public.shop_settings_set(jsonb),
  public.year_preview(), public.start_new_year(text) to authenticated;
grant execute on function public.course_grant(bigint, uuid) to authenticated, service_role;

-- ---------------------------------------------------------------- 8. registered students choose too: Instant (through our trained AI) or Experienced team
-- (0089 made every registered practice answer "reviewed"; students now pick, and Instant is the default on the page)
do $mig$
declare d text := pg_get_functiondef('public.submission_guard'::regproc);
        a text := '    new.speed := case when new.mode = ''practice'' and new.lecture_id is null and new.mock_id is null then ''reviewed'' end;';
begin
  if position(a in d) = 0 then
    if position('then (case when new.speed = ''quick''' in d) > 0 then return; end if;
    raise exception 'submission_guard changed: speed line not found';
  end if;
  execute replace(d, a, '    new.speed := case when new.mode = ''practice'' and new.lecture_id is null and new.mock_id is null then (case when new.speed = ''quick'' then ''quick'' else ''reviewed'' end) end;');
end $mig$;
