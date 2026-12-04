-- =====================================================================================
-- 0022 · "Already at a campus": renew my month (match by phone, send the slip) or re-register;
--        and every fee slip is deleted from storage 24 hours after it has been checked
--
--   queries.purpose        'renew' | 'reregister' (null for older forms)
--   queries.renew_month    the month being paid for, e.g. "December 2026"
--   queries.slip_checked_at  set the moment Sir or the TA moves the query on from "new"
--   queries.slip_deleted_at  when the slip file was removed (the record stays)
--   students.last_renewal    the last month approved for that student (shown in the panel)
--
--   public.renewal_query(p)  called only by the fee-slip function (server key): finds the ONE
--                            active student with this WhatsApp / parent number (or student ID)
--   public.approve_renewal(id)  Sir / the TA: approves it, records the month, marks the slip checked
--   fee-slip {cleanup:true}  run hourly by pg_cron: removes slips checked over 24 hours ago
-- =====================================================================================
alter table public.queries add column if not exists purpose text;
alter table public.queries add column if not exists renew_month text;
alter table public.queries add column if not exists slip_checked_at timestamptz;
alter table public.queries add column if not exists slip_deleted_at timestamptz;
alter table public.students add column if not exists last_renewal text;
alter table public.students add column if not exists last_renewal_at timestamptz;
do $$ begin
  if not exists (select 1 from pg_constraint where conname = 'queries_purpose_check') then
    alter table public.queries add constraint queries_purpose_check check (purpose is null or purpose in ('renew', 'reregister'));
  end if;
  if not exists (select 1 from pg_constraint where conname = 'queries_renew_month_check') then
    alter table public.queries add constraint queries_renew_month_check check (renew_month is null or length(renew_month) <= 40);
  end if;
end $$;

-- the last 10 digits of a Pakistani number, however it was typed (0300…, +92300…, 92300…)
create or replace function private.phone10(p text)
returns text language sql immutable set search_path = '' as $$
  select right(regexp_replace(coalesce(p, ''), '\D', '', 'g'), 10)
$$;

create or replace function public.renewal_query(p jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare v_phone text := regexp_replace(coalesce(p->>'phone',''), '[^0-9+]', '', 'g');
        v_10 text; v_id text := upper(btrim(coalesce(p->>'student_id', ''))); v_n int; v_recent int;
        r record; v_q bigint;
begin
  if length(v_phone) < 10 then return jsonb_build_object('ok', false, 'reason', 'phone'); end if;
  v_10 := private.phone10(v_phone);
  select count(*) into v_recent from public.rate_limits where key = 'q:' || v_phone and at > now() - interval '1 hour';
  if v_recent >= 3 then return jsonb_build_object('ok', false, 'reason', 'too_many'); end if;
  insert into public.rate_limits (key) values ('q:' || v_phone);

  -- the student this number belongs to (their own number or a parent's); a student ID narrows it down
  select count(*) into v_n from public.students st join public.profiles pr on pr.id = st.id and pr.role = 'student' and pr.status = 'active'
  where (private.phone10(pr.phone) = v_10 or private.phone10(st.parent_phone) = v_10)
    and (v_id = '' or upper(pr.login_id) = regexp_replace(v_id, '^MFM-?', 'MFM-'));
  if v_n = 0 then return jsonb_build_object('ok', false, 'reason', case when v_id = '' then 'no_match' else 'no_match_id' end); end if;
  if v_n > 1 then return jsonb_build_object('ok', false, 'reason', 'pick'); end if;
  select st.id, st.campus_id, st.syllabus, st.exam_session, pr.full_name, pr.login_id into r
  from public.students st join public.profiles pr on pr.id = st.id and pr.role = 'student' and pr.status = 'active'
  where (private.phone10(pr.phone) = v_10 or private.phone10(st.parent_phone) = v_10)
    and (v_id = '' or upper(pr.login_id) = regexp_replace(v_id, '^MFM-?', 'MFM-'));

  insert into public.queries (kind, purpose, name, phone, syllabus, exam_session, campus_id, student_id, renew_month, note)
  values ('existing', 'renew', left(r.full_name, 80), left(v_phone, 20), left(r.syllabus, 40), left(r.exam_session, 40), r.campus_id, r.id,
          nullif(left(btrim(coalesce(p->>'month', '')), 40), ''),
          left(concat_ws(' · ', 'Renewal for ' || coalesce(nullif(btrim(p->>'month'), ''), 'this month') || ' · ' || r.login_id,
                         nullif(btrim(coalesce(p->>'note', '')), '')), 1000))
  returning id into v_q;
  return jsonb_build_object('ok', true, 'id', v_q, 'first', split_part(r.full_name, ' ', 1));
end $$;
revoke execute on function public.renewal_query(jsonb) from public, anon, authenticated;

-- Sir / the TA approves a renewal: the month goes on the student's record, the slip counts as checked
create or replace function public.approve_renewal(p_query bigint)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare q public.queries;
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
    perform public.notify(q.student_id, 'fee', 'Your month is renewed',
      'Thank you. Sir Fazil''s team has confirmed your fee' || coalesce(' for ' || q.renew_month, '') || '.', '/portal');
  end if;
  insert into public.activity_log (actor_id, actor_role, action, entity, entity_id, detail)
  values (auth.uid(), (select role from public.profiles where id = auth.uid()), 'query.renewal_approved', 'query', p_query::text,
          jsonb_build_object('month', q.renew_month, 'student', q.student_id));
  return jsonb_build_object('ok', true);
end $$;
revoke execute on function public.approve_renewal(bigint) from public, anon;
grant execute on function public.approve_renewal(bigint) to authenticated;

-- a slip counts as checked once the query moves on from "new" (contacted, enrolled or closed)
create or replace function private.slip_checked()
returns trigger language plpgsql security definer set search_path = '' as $$
begin
  if new.slip_path is not null and new.slip_checked_at is null and new.status <> 'new' then
    new.slip_checked_at := now();
  end if;
  return new;
end $$;
do $$ begin
  if not exists (select 1 from pg_trigger where tgname = 'queries_slip_checked') then
    create trigger queries_slip_checked before update on public.queries for each row execute function private.slip_checked();
  end if;
end $$;

-- every hour: ask fee-slip to remove slips checked more than 24 hours ago
create or replace function private.slip_sweep()
returns void language plpgsql security definer set search_path = '' as $$
begin
  if to_regnamespace('net') is null then return; end if;
  if not exists (select 1 from public.queries where slip_path is not null and slip_deleted_at is null and slip_checked_at < now() - interval '24 hours') then return; end if;
  execute 'select net.http_post(url := $1, body := $2, headers := $3, timeout_milliseconds := 5000)'
    using 'https://xgrqzlfmnkdosbaahkvn.supabase.co/functions/v1/fee-slip',
          jsonb_build_object('cleanup', true),
          jsonb_build_object('Content-Type', 'application/json', 'x-ai-secret', private.ai_setting('ai_hook_secret', ''));
end $$;
revoke execute on function private.slip_sweep() from public, anon, authenticated;
do $$ begin
  if not exists (select 1 from cron.job where jobname = 'slip-sweep') then
    perform cron.schedule('slip-sweep', '17 * * * *', 'select private.slip_sweep()');
  end if;
end $$;
