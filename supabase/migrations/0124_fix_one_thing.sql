-- 28 Dec 2026: "Ask to fix". The team asks a student to send ONE thing again (slip, selfie, a number…) by email or WhatsApp.
-- The link (/fix#t=…) opens only those boxes; the full form is never filled in again. Works from a query and from any student.
create table if not exists public.fix_requests (
  id bigint generated always as identity primary key,
  at timestamptz not null default now(),
  query_id bigint references public.queries(id) on delete cascade,
  student_id uuid references public.profiles(id) on delete cascade,
  items text[] not null check (cardinality(items) between 1 and 9
    and items <@ array['slip','selfie','name','phone','email','parent_phone','parent_email','gr_no','session']),
  note text check (note is null or length(note) <= 300),
  token_hash text not null unique,
  to_email text check (to_email is null or length(to_email) <= 120),
  state text not null default 'open' check (state in ('open', 'done', 'replaced')),
  asked_by uuid references public.profiles(id) on delete set null,
  mailed_at timestamptz, mail_ok boolean, mail_error text, done_at timestamptz,
  expires_at timestamptz not null default now() + interval '14 days',
  check (query_id is not null or student_id is not null)
);
create index if not exists fix_requests_query on public.fix_requests (query_id);
create index if not exists fix_requests_student on public.fix_requests (student_id);
alter table public.fix_requests enable row level security;
revoke all on public.fix_requests from anon, authenticated;
grant select (id, at, query_id, student_id, items, note, to_email, state, mailed_at, mail_ok, done_at, expires_at) on public.fix_requests to authenticated;
grant all on public.fix_requests to service_role;
create policy fix_staff_read on public.fix_requests for select to authenticated using (
  private.is_admin() or (private.is_assistant() and (
    exists (select 1 from public.queries q where q.id = query_id and (q.assigned_to = auth.uid() or q.campus_id in (select private.my_campus_ids())))
    or (student_id is not null and private.can_see_student(student_id)))));
create policy fix_staff_2step on public.fix_requests as restrictive for all to authenticated using ((select private.staff_ok()));

alter table public.mail_out drop constraint if exists mail_out_kind_check;
alter table public.mail_out add constraint mail_out_kind_check check (kind = any (array['welcome','reset','order','course','event','fix']));

-- the team asks. Returns the one-time link's token (only its hash is kept).
create or replace function public.fix_ask(p_items text[], p_query bigint default null, p_student uuid default null, p_note text default null)
returns jsonb language plpgsql security definer set search_path to '' as $$
declare q public.queries; pr public.profiles; v_student uuid := p_student; v_token text; v_email text; v_name text; v_phone text; v_id bigint; v_items text[];
begin
  if auth.uid() is null or not private.staff_ok() or not (private.is_admin() or private.is_assistant()) then return jsonb_build_object('ok', false, 'reason', 'not_allowed'); end if;
  select array_agg(distinct x) into v_items from unnest(p_items) x;
  if v_items is null or not v_items <@ array['slip','selfie','name','phone','email','parent_phone','parent_email','gr_no','session'] then return jsonb_build_object('ok', false, 'reason', 'items'); end if;
  if p_query is not null then
    select * into q from public.queries where id = p_query;
    if q.id is null then return jsonb_build_object('ok', false, 'reason', 'query_gone'); end if;
    if not (private.is_admin() or q.assigned_to = auth.uid() or q.campus_id in (select private.my_campus_ids())) then return jsonb_build_object('ok', false, 'reason', 'not_allowed'); end if;
    if q.verify_state = 'rejected' then return jsonb_build_object('ok', false, 'reason', 'rejected'); end if;
    v_student := q.student_id;
  elsif v_student is not null then
    if not private.can_see_student(v_student) then return jsonb_build_object('ok', false, 'reason', 'not_allowed'); end if;
    select * into q from public.queries where student_id = v_student and kind = 'existing' order by id desc limit 1;
  else return jsonb_build_object('ok', false, 'reason', 'who'); end if;
  if v_student is not null then
    select * into pr from public.profiles where id = v_student and role = 'student';
    if pr.id is null and p_query is null then return jsonb_build_object('ok', false, 'reason', 'who'); end if;
  end if;
  v_email := coalesce(nullif(pr.email, ''), q.email); v_name := coalesce(pr.full_name, q.name); v_phone := coalesce(nullif(pr.phone, ''), q.phone);
  update public.fix_requests set state = 'replaced' where state = 'open' and (query_id = q.id or student_id = v_student);
  v_token := replace(gen_random_uuid()::text || gen_random_uuid()::text, '-', '');
  insert into public.fix_requests (query_id, student_id, items, note, token_hash, to_email, asked_by)
  values (q.id, v_student, v_items, nullif(left(btrim(coalesce(p_note, '')), 300), ''), encode(sha256(convert_to(v_token, 'UTF8')), 'hex'), v_email, auth.uid())
  returning id into v_id;
  insert into public.activity_log (actor_id, actor_role, action, entity, entity_id, detail)
  values (auth.uid(), (select role from public.profiles where id = auth.uid()), 'fix.asked', case when q.id is null then 'student' else 'query' end, coalesce(q.id::text, v_student::text), jsonb_build_object('items', v_items));
  return jsonb_build_object('ok', true, 'id', v_id, 'token', v_token, 'email', v_email, 'name', v_name, 'phone', v_phone);
end $$;

-- what the link shows (the fix-item function only): first name and the boxes to fill, never the student's details
create or replace function public.fix_open(p_hash text) returns jsonb language sql stable security definer set search_path to '' as $$
  select jsonb_build_object('ok', true, 'id', f.id, 'state', case when f.state = 'open' and f.expires_at < now() then 'expired' else f.state end,
    'items', to_jsonb(f.items), 'note', f.note, 'to_email', f.to_email, 'mailed_at', f.mailed_at,
    'first', split_part(coalesce(p.full_name, q.name, ''), ' ', 1),
    'campus', (select c.name from public.campuses c where c.id = coalesce(s.campus_id, q.campus_id)),
    'gr_kind', coalesce(s.gr_kind, q.gr_kind, 'gr'))
  from public.fix_requests f left join public.queries q on q.id = f.query_id left join public.profiles p on p.id = f.student_id left join public.students s on s.id = f.student_id
  where f.token_hash = p_hash
$$;

-- the student sends the missing things. All or nothing; the slip then goes to the checker by itself.
create or replace function public.fix_save(p_hash text, p jsonb) returns jsonb language plpgsql security definer set search_path to '' as $$
declare f public.fix_requests; q public.queries; v_qid bigint; v_img bytea; r record; v_old_slip text; v_who uuid; v_label text;
        v_name text := nullif(left(btrim(regexp_replace(coalesce(p->>'name', ''), '\s+', ' ', 'g')), 80), '');
        v_phone text := nullif(left(regexp_replace(coalesce(p->>'phone', ''), '[^0-9+]', '', 'g'), 20), '');
        v_pphone text := nullif(left(regexp_replace(coalesce(p->>'parent_phone', ''), '[^0-9+]', '', 'g'), 20), '');
        v_email text := lower(nullif(left(btrim(coalesce(p->>'email', '')), 120), ''));
        v_pemail text := lower(nullif(left(btrim(coalesce(p->>'parent_email', '')), 120), ''));
        v_gr text := nullif(left(upper(btrim(regexp_replace(coalesce(p->>'gr_no', ''), '\s+', ' ', 'g'))), 30), '');
        v_session text := nullif(left(btrim(coalesce(p->>'session', '')), 40), '');
        v_slip text := nullif(p->>'slip_path', ''); v_dup jsonb; v_s_phone text; v_s_parent text; v_campus uuid;
        c_mail constant text := '^[^\s@]+@[^\s@]+\.[^\s@]{2,}$';
begin
  select * into f from public.fix_requests where token_hash = p_hash for update;
  if f.id is null then return jsonb_build_object('ok', false, 'reason', 'unknown'); end if;
  if f.state <> 'open' then return jsonb_build_object('ok', false, 'reason', f.state); end if;
  if f.expires_at < now() then return jsonb_build_object('ok', false, 'reason', 'expired'); end if;
  if f.query_id is not null then select * into q from public.queries where id = f.query_id for update; end if;
  -- the login may have been made since the team asked
  f.student_id := coalesce(f.student_id, q.student_id);
  if f.student_id is not null then
    select pr.phone, pr.full_name, st.parent_phone, st.campus_id into r from public.profiles pr join public.students st on st.id = pr.id where pr.id = f.student_id;
    v_s_phone := r.phone; v_s_parent := r.parent_phone; v_campus := r.campus_id;
  else v_s_phone := q.phone; v_s_parent := q.parent_phone; v_campus := q.campus_id; end if;

  if 'slip' = any (f.items) and v_slip is null then return jsonb_build_object('ok', false, 'reason', 'slip'); end if;
  if 'name' = any (f.items) and (v_name is null or length(v_name) < 2) then return jsonb_build_object('ok', false, 'reason', 'name'); end if;
  if 'email' = any (f.items) and (v_email is null or v_email !~ c_mail) then return jsonb_build_object('ok', false, 'reason', 'email'); end if;
  if 'parent_email' = any (f.items) and (v_pemail is null or v_pemail !~ c_mail) then return jsonb_build_object('ok', false, 'reason', 'parent_email'); end if;
  if 'gr_no' = any (f.items) and private.gr_norm(v_gr) is null then return jsonb_build_object('ok', false, 'reason', 'gr_no'); end if;
  if 'session' = any (f.items) and v_session is null then return jsonb_build_object('ok', false, 'reason', 'session'); end if;
  if 'phone' = any (f.items) then
    if length(private.phone10(v_phone)) < 10 then return jsonb_build_object('ok', false, 'reason', 'phone'); end if;
    if exists (select 1 from public.students s join public.profiles pr on pr.id = s.id where private.phone10(pr.phone) = private.phone10(v_phone) and s.id is distinct from f.student_id)
      then return jsonb_build_object('ok', false, 'reason', 'phone_taken'); end if;
    v_s_phone := v_phone;
  end if;
  if 'parent_phone' = any (f.items) then
    if length(private.phone10(v_pphone)) < 10 then return jsonb_build_object('ok', false, 'reason', 'parent_phone'); end if;
    v_s_parent := v_pphone;
  end if;
  if f.items && array['phone', 'parent_phone'] and private.phone10(v_s_phone) = private.phone10(v_s_parent) then return jsonb_build_object('ok', false, 'reason', 'same_phone'); end if;
  if 'selfie' = any (f.items) then
    if length(coalesce(p->>'selfie', '')) between 1000 and 160000 and (p->>'selfie') like '/9j/%' then
      begin v_img := decode(p->>'selfie', 'base64'); exception when others then v_img := null; end;
    end if;
    if v_img is null or octet_length(v_img) > 120000 then return jsonb_build_object('ok', false, 'reason', 'selfie'); end if;
  end if;

  -- a student with no form on record: the slip or selfie needs a query to sit on
  v_qid := q.id;
  if v_qid is null and f.items && array['slip', 'selfie'] then
    insert into public.queries (kind, name, phone, campus_id, student_id, note, status)
    select 'other', left(pr.full_name, 80), left(coalesce(nullif(pr.phone, ''), 'not given'), 20), st.campus_id, pr.id, 'Sent again from the fix link · ' || pr.login_id, 'new'
      from public.profiles pr join public.students st on st.id = pr.id where pr.id = f.student_id returning id into v_qid;
  end if;

  if v_qid is not null then
    update public.queries set
      name = case when 'name' = any (f.items) then v_name else name end,
      phone = case when 'phone' = any (f.items) then v_phone else phone end,
      email = case when 'email' = any (f.items) then v_email else email end,
      parent_phone = case when 'parent_phone' = any (f.items) then v_pphone else parent_phone end,
      parent_email = case when 'parent_email' = any (f.items) then v_pemail else parent_email end,
      gr_no = case when 'gr_no' = any (f.items) then v_gr else gr_no end,
      exam_session = case when 'session' = any (f.items) then v_session else exam_session end,
      has_selfie = has_selfie or v_img is not null
     where id = v_qid;
    if v_img is not null then
      delete from public.query_selfies where query_id = v_qid;
      insert into public.query_selfies (query_id, img) values (v_qid, v_img);
    end if;
    if f.student_id is null and f.items && array['phone', 'gr_no'] then
      select * into q from public.queries where id = v_qid;
      v_dup := private.gr_taken(q.campus_id, q.gr_no, q.id);
      update public.queries set dup = nullif(v_dup, '[]'::jsonb) where id = v_qid;
    end if;
    if v_slip is not null and 'slip' = any (f.items) then
      select slip_path into v_old_slip from public.queries where id = v_qid;
      update public.queries set slip_path = v_slip, slip_kind = 'Fee slip', slip_hash = p->>'slip_hash', slip_ref = null, slip_at = now(), slip_checked_at = null, slip_deleted_at = null,
             ai = jsonb_build_object('resent', true), ai_batch = null, ai_at = null,
             ai_state = case when private.ai_setting('fee_ai_on', 'on') = 'on' then 'waiting' else 'off' end,
             status = case when f.student_id is null and status = 'closed' then 'new' else status end
       where id = v_qid;
    elsif f.student_id is null then
      -- something else was fixed on a form still waiting: read its slip again, so it can go through by itself
      update public.queries set ai_state = 'waiting', ai_batch = null, status = case when status = 'closed' then 'new' else status end
       where id = v_qid and slip_path is not null and ai_state is not null and private.ai_setting('fee_ai_on', 'on') = 'on';
    end if;
  end if;

  if f.student_id is not null then
    -- both numbers at once: clear the old parent number's clash first
    if 'phone' = any (f.items) and 'parent_phone' = any (f.items) and private.phone10(v_phone) = private.phone10(r.parent_phone) then
      update public.students set parent_phone = v_pphone where id = f.student_id and private.phone10(r.phone) <> private.phone10(v_pphone);
    end if;
    update public.profiles set full_name = case when 'name' = any (f.items) then v_name else full_name end,
           phone = case when 'phone' = any (f.items) then v_phone else phone end, email = case when 'email' = any (f.items) then v_email else email end
     where id = f.student_id and f.items && array['name', 'phone', 'email'];
    update public.students set parent_phone = case when 'parent_phone' = any (f.items) then v_pphone else parent_phone end,
           gr_no = case when 'gr_no' = any (f.items) then v_gr else gr_no end, exam_session = case when 'session' = any (f.items) then v_session else exam_session end,
           selfie_retake = case when v_img is not null then false else selfie_retake end
     where id = f.student_id and f.items && array['parent_phone', 'gr_no', 'session', 'selfie'];
    -- the login email had bounced: send it to the corrected address
    if 'email' = any (f.items) and v_qid is not null and exists (select 1 from public.queries where id = v_qid and mail_state in ('failed', 'none')) then
      delete from public.mail_out where user_id = f.student_id and kind = 'welcome' and state <> 'sent';
      insert into public.mail_out (user_id, query_id, to_email, kind) values (f.student_id, v_qid, v_email, 'welcome');
      update public.queries set mail_state = 'queued', mail_note = null, status = 'enrolled' where id = v_qid;
    end if;
  end if;

  update public.fix_requests set state = 'done', done_at = now(), student_id = f.student_id, query_id = v_qid where id = f.id;
  v_label := array_to_string(array(select replace(x, '_', ' ') from unnest(f.items) x), ', ');
  select assigned_to, name into v_who, v_name from public.queries where id = v_qid;
  v_who := coalesce(v_who, f.asked_by);
  if v_who is not null then perform public.notify(v_who, 'query', coalesce(v_name, (select pr.full_name from public.profiles pr where pr.id = f.student_id), 'A student') || ' sent it again', 'Received: ' || v_label, case when v_qid is null then '/#students' else '/#queries' end); end if;
  insert into public.activity_log (actor_id, actor_role, action, entity, entity_id, detail)
  values (null, 'website', 'fix.received', case when v_qid is null then 'student' else 'query' end, coalesce(v_qid::text, f.student_id::text), jsonb_build_object('items', f.items));
  return jsonb_build_object('ok', true, 'old_slip', v_old_slip);
exception when raise_exception then
  if sqlerrm = 'same_phone' then return jsonb_build_object('ok', false, 'reason', 'same_phone'); end if; raise;
end $$;

-- one email per request, inside the day's limit
create or replace function public.fix_mail_claim(p_hash text) returns jsonb language plpgsql security definer set search_path to '' as $$
declare f public.fix_requests;
begin
  if (private.mail_room()->>'left')::int < 1 then return jsonb_build_object('ok', false, 'reason', 'mail_full'); end if;
  update public.fix_requests set mailed_at = now() where token_hash = p_hash and state = 'open' and expires_at > now() and mailed_at is null and to_email is not null returning * into f;
  if f.id is null then return jsonb_build_object('ok', false, 'reason', 'no_mail'); end if;
  return public.fix_open(p_hash);
end $$;
create or replace function public.fix_mail_done(p_hash text, p_ok boolean, p_error text) returns void language plpgsql security definer set search_path to '' as $$
declare f public.fix_requests;
begin
  update public.fix_requests set mail_ok = p_ok, mail_error = left(p_error, 300) where token_hash = p_hash returning * into f;
  if f.id is not null then insert into public.mail_out (user_id, query_id, to_email, kind, state, sent_at, tries, error)
    values (f.student_id, f.query_id, f.to_email, 'fix', case when p_ok then 'sent' else 'failed' end, case when p_ok then now() end, 1, left(p_error, 300)); end if;
end $$;

revoke all on function public.fix_ask(text[], bigint, uuid, text), public.fix_open(text), public.fix_save(text, jsonb), public.fix_mail_claim(text), public.fix_mail_done(text, boolean, text) from public, anon, authenticated;
grant execute on function public.fix_ask(text[], bigint, uuid, text) to authenticated;
grant execute on function public.fix_open(text), public.fix_save(text, jsonb), public.fix_mail_claim(text), public.fix_mail_done(text, boolean, text) to service_role;
