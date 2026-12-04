-- Fee due: a soft lock that keeps the student signed in.
-- A student marked 'fee_due' still opens the portal (and their parent still sees them), but lectures and the
-- AI checker are locked. The student or the parent uploads a fee card / transfer slip (photo or PDF) from the
-- portal; it lands in Queries as a renewal, and approving the renewal unlocks everything again.
-- 'paused' and 'banned' stay the hard blocks that sign people out.

alter table public.profiles drop constraint if exists profiles_status_check;
alter table public.profiles add constraint profiles_status_check check (status in ('active', 'paused', 'banned', 'fee_due'));

-- students and parents upload renewal slips to slips/renew/<their own uid>/...
drop policy if exists slips_portal_renew on storage.objects;
create policy slips_portal_renew on storage.objects for insert to authenticated
  with check (bucket_id = 'slips' and private.my_role() in ('student', 'parent')
              and (storage.foldername(name))[1] = 'renew'
              and (storage.foldername(name))[2] = (select auth.uid())::text);

-- which student the caller may act for: themselves (student) or a linked child (parent)
create or replace function private.fee_target(p_student uuid)
returns uuid language plpgsql stable security definer set search_path = '' as $$
declare v_role text := private.my_role();
begin
  if v_role = 'student' and (p_student is null or p_student = auth.uid()) then return auth.uid(); end if;
  if v_role = 'parent' and p_student is not null
     and exists (select 1 from public.parent_links l where l.parent_id = auth.uid() and l.student_id = p_student) then
    return p_student;
  end if;
  return null;
end $$;

-- the fee state the portal shows: locked or not, and whether a slip is already waiting for approval
create or replace function public.fee_state(p_student uuid default null)
returns jsonb language plpgsql stable security definer set search_path = '' as $$
declare v_id uuid := private.fee_target(p_student); v_status text; v_last text; v_q record;
begin
  if v_id is null then return jsonb_build_object('ok', false); end if;
  select p.status, s.last_renewal into v_status, v_last
  from public.profiles p left join public.students s on s.id = p.id where p.id = v_id;
  select q.created_at, q.renew_month into v_q from public.queries q
  where q.student_id = v_id and q.purpose = 'renew' and q.status in ('new', 'contacted') and q.slip_path is not null
  order by q.created_at desc limit 1;
  return jsonb_build_object('ok', true, 'status', v_status, 'due', v_status = 'fee_due', 'last', v_last,
    'month', to_char(now() at time zone 'Asia/Karachi', 'FMMonth YYYY'),
    'sent', case when v_q.created_at is null then null else jsonb_build_object('at', v_q.created_at, 'month', v_q.renew_month) end);
end $$;

-- the student or parent sends a renewal slip from the portal; it goes to the campus team as a renewal query
create or replace function public.fee_slip_send(p jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare v_id uuid := private.fee_target(nullif(p->>'student', '')::uuid);
        v_path text := btrim(coalesce(p->>'path', '')); v_month text := nullif(left(btrim(coalesce(p->>'month', '')), 40), '');
        v_kind text := left(coalesce(nullif(btrim(p->>'kind'), ''), 'Fee slip'), 40); v_ref text := nullif(left(btrim(coalesce(p->>'ref', '')), 80), '');
        v_role text := private.my_role(); v_me public.profiles; r record; v_q bigint; v_recent int;
begin
  if v_id is null then return jsonb_build_object('ok', false, 'reason', 'not_allowed'); end if;
  if v_path not like 'renew/' || auth.uid()::text || '/%'
     or not exists (select 1 from storage.objects o where o.bucket_id = 'slips' and o.name = v_path) then
    return jsonb_build_object('ok', false, 'reason', 'no_file');
  end if;
  select count(*) into v_recent from public.rate_limits where key = 'fee:' || auth.uid() and at > now() - interval '1 hour';
  if v_recent >= 6 then return jsonb_build_object('ok', false, 'reason', 'too_many'); end if;
  insert into public.rate_limits (key) values ('fee:' || auth.uid());

  select * into v_me from public.profiles where id = auth.uid();
  select st.campus_id, st.syllabus, st.exam_session, st.parent_phone, pr.full_name, pr.login_id, pr.phone into r
  from public.students st join public.profiles pr on pr.id = st.id where st.id = v_id;
  if r.login_id is null then return jsonb_build_object('ok', false, 'reason', 'not_allowed'); end if;

  -- a newer slip replaces one still waiting, so the team only sees the latest
  update public.queries set status = 'closed', closed_at = now()
  where student_id = v_id and purpose = 'renew' and status in ('new', 'contacted');

  insert into public.queries (kind, purpose, name, phone, syllabus, exam_session, campus_id, student_id, renew_month,
                              slip_path, slip_kind, slip_ref, slip_at, note)
  values ('existing', 'renew', left(r.full_name, 80),
          left(coalesce(nullif(case when v_role = 'parent' then v_me.phone end, ''), nullif(r.phone, ''), nullif(r.parent_phone, ''), nullif(v_me.phone, ''), 'not given'), 20),
          left(r.syllabus, 40), left(r.exam_session, 40), r.campus_id, v_id,
          coalesce(v_month, to_char(now() at time zone 'Asia/Karachi', 'FMMonth YYYY')),
          v_path, v_kind, v_ref, now(),
          left('Renewal for ' || coalesce(v_month, to_char(now() at time zone 'Asia/Karachi', 'FMMonth YYYY')) || ' · ' || r.login_id
               || ' · sent from the portal by ' || case when v_role = 'parent' then 'the parent (' || coalesce(v_me.login_id, '') || ')' else 'the student' end, 1000))
  returning id into v_q;
  return jsonb_build_object('ok', true, 'id', v_q);
end $$;

-- staff mark students fee due (or clear it without a slip). Admins anywhere; assistants for their own campuses.
create or replace function public.fee_mark(p_students uuid[], p_due boolean, p_month text default null)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare v_month text := coalesce(nullif(left(btrim(coalesce(p_month, '')), 40), ''), to_char(now() at time zone 'Asia/Karachi', 'FMMonth YYYY'));
        v_n int := 0; s record;
begin
  if not (private.is_admin() or private.is_assistant()) then return jsonb_build_object('ok', false, 'reason', 'not_allowed'); end if;
  for s in select p.id, p.full_name, p.status, st.campus_id from public.profiles p join public.students st on st.id = p.id
           where p.id = any (p_students) and p.role = 'student' loop
    if not (private.is_admin() or s.campus_id in (select private.my_campus_ids())) then continue; end if;
    if p_due and s.status = 'active' then
      update public.profiles set status = 'fee_due' where id = s.id; v_n := v_n + 1;
      perform public.notify(s.id, 'fee', 'Fee due for ' || v_month,
        'Your lectures and AI checker are locked until your fee is confirmed. Upload your fee slip in the portal.', '/portal#fee');
      insert into public.notifications (recipient_id, kind, title, body, link)
      select l.parent_id, 'fee', 'Fee due for ' || v_month, split_part(s.full_name, ' ', 1) || '''s portal is locked until the fee is confirmed. You can upload the slip from your parent portal.', '/parent'
      from public.parent_links l where l.student_id = s.id;
    elsif not p_due and s.status = 'fee_due' then
      update public.profiles set status = 'active' where id = s.id; v_n := v_n + 1;
      update public.students set last_renewal = v_month, last_renewal_at = now() where id = s.id;
      perform public.notify(s.id, 'fee', 'Your portal is unlocked', 'Thank you. Sir Fazil''s team has confirmed your fee for ' || v_month || '.', '/portal');
    end if;
  end loop;
  insert into public.activity_log (actor_id, actor_role, action, entity, detail)
  values (auth.uid(), (select role from public.profiles where id = auth.uid()), case when p_due then 'fee.due' else 'fee.cleared' end, 'student',
          jsonb_build_object('count', v_n, 'month', v_month));
  return jsonb_build_object('ok', true, 'count', v_n);
end $$;

-- approving a renewal now also unlocks a fee-due student and tells their parents
create or replace function public.approve_renewal(p_query bigint)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare q public.queries; v_first text;
begin
  select * into q from public.queries where id = p_query;
  if q.id is null or q.purpose is distinct from 'renew' then return jsonb_build_object('ok', false, 'reason', 'not_found'); end if;
  if not (private.is_admin() or (private.is_assistant() and (q.assigned_to = auth.uid() or q.campus_id in (select private.my_campus_ids())))) then
    return jsonb_build_object('ok', false, 'reason', 'not_allowed');
  end if;
  update public.queries set status = 'enrolled', handled_by = auth.uid(), handled_at = now(),
         enrolled_at = coalesce(enrolled_at, now()), slip_checked_at = coalesce(slip_checked_at, now())
  where id = p_query;
  if q.student_id is not null then
    update public.students set last_renewal = coalesce(q.renew_month, to_char(now() at time zone 'Asia/Karachi', 'FMMonth YYYY')), last_renewal_at = now()
    where id = q.student_id;
    update public.profiles set status = 'active' where id = q.student_id and status = 'fee_due';
    perform public.notify(q.student_id, 'fee', 'Your month is renewed',
      'Thank you. Sir Fazil''s team has confirmed your fee' || coalesce(' for ' || q.renew_month, '') || '. Your lectures and AI checker are open.', '/portal');
    select split_part(full_name, ' ', 1) into v_first from public.profiles where id = q.student_id;
    insert into public.notifications (recipient_id, kind, title, body, link)
    select l.parent_id, 'fee', 'Fee confirmed for ' || v_first, 'Sir Fazil''s team has confirmed the fee' || coalesce(' for ' || q.renew_month, '') || '.', '/parent'
    from public.parent_links l where l.student_id = q.student_id;
  end if;
  insert into public.activity_log (actor_id, actor_role, action, entity, entity_id, detail)
  values (auth.uid(), (select role from public.profiles where id = auth.uid()), 'query.renewal_approved', 'query', p_query::text,
          jsonb_build_object('month', q.renew_month, 'student', q.student_id));
  return jsonb_build_object('ok', true);
end $$;

-- lectures: say why they're locked
do $$ begin
  execute replace(pg_get_functiondef('public.get_lecture(uuid,text)'::regprocedure),
    $r$if v_p.status <> 'active' then return jsonb_build_object('ok', false, 'reason', 'paused'); end if;$r$,
    $r$if v_p.status <> 'active' then return jsonb_build_object('ok', false, 'reason', case when v_p.status = 'fee_due' then 'fee_due' else 'paused' end); end if;$r$);
end $$;

-- the AI checker: a fee-due student can't send new answers (staff uploads for them still work)
alter policy sub_student_ins on public.submissions with check (
  student_id = (select auth.uid()) and private.my_role() = 'student' and reviewed_by is null and final_marks is null
  and exists (select 1 from public.profiles pr where pr.id = (select auth.uid()) and pr.status = 'active'));

revoke all on function public.fee_state(uuid), public.fee_slip_send(jsonb), public.fee_mark(uuid[], boolean, text) from public, anon;
grant execute on function public.fee_state(uuid), public.fee_slip_send(jsonb), public.fee_mark(uuid[], boolean, text) to authenticated;
