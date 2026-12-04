-- 0054: a student whose academy now has branches (The Professionals Core) picks their own branch in the portal
-- and sends a fresh photo of their fee card / transfer slip. They move to that branch straight away; the slip
-- reaches that branch's assistant as a query ("picked their branch") to check the fee.

-- a new kind of query: the student picked their branch
do $$ declare n text; begin
  select conname into n from pg_constraint where conrelid = 'public.queries'::regclass and contype = 'c' and pg_get_constraintdef(oid) like '%purpose%';
  if n is not null then execute format('alter table public.queries drop constraint %I', n); end if;
end $$;
alter table public.queries add constraint queries_purpose_check check (purpose is null or purpose in ('renew', 'reregister', 'branch'));

-- the student uploads the slip to their own folder: slips/branch/<their id>/...
drop policy if exists slips_student_branch on storage.objects;
create policy slips_student_branch on storage.objects for insert to authenticated
with check (bucket_id = 'slips' and private.my_role() = 'student'
            and (storage.foldername(name))[1] = 'branch' and (storage.foldername(name))[2] = (select auth.uid())::text);

-- does this student need to pick a branch, and which ones can they pick?
create or replace function public.branch_options()
returns jsonb language sql stable security definer set search_path = '' as $$
  select coalesce((
    select jsonb_build_object('ok', true, 'need', true, 'brand', c.brand, 'from', c.name,
      'branches', coalesce((select jsonb_agg(jsonb_build_object('id', b.id, 'name', b.name, 'area', b.area,
                    'label', case when b.name like b.brand || ' (%' then btrim(replace(replace(b.name, b.brand, ''), '(', ''), ' )') else b.name end) order by b.sort)
                  from public.campuses b where b.brand = c.brand and b.active and b.id <> c.id and b.name not like '%(branch not set)'), '[]'))
    from public.students st join public.campuses c on c.id = st.campus_id
    where st.id = auth.uid() and private.my_role() = 'student' and c.name like '%(branch not set)' and c.brand is not null),
    jsonb_build_object('ok', true, 'need', false))
$$;
grant execute on function public.branch_options() to authenticated;

create or replace function public.branch_pick(p jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare v_me uuid := auth.uid(); v_from record; v_to record; v_slip text := p ->> 'slip'; v_kind text; v_q bigint; v_pr record; v_st record;
begin
  if v_me is null or private.my_role() <> 'student' then return jsonb_build_object('ok', false, 'reason', 'not_allowed'); end if;
  select c.* into v_from from public.students st join public.campuses c on c.id = st.campus_id where st.id = v_me;
  if v_from.id is null or v_from.name not like '%(branch not set)' then return jsonb_build_object('ok', false, 'reason', 'not_needed'); end if;
  select * into v_to from public.campuses where id = nullif(p ->> 'campus', '')::uuid and active and brand = v_from.brand and id <> v_from.id;
  if v_to.id is null then return jsonb_build_object('ok', false, 'reason', 'campus'); end if;
  if v_slip is null or v_slip not like 'branch/' || v_me::text || '/%'
     or not exists (select 1 from storage.objects o where o.bucket_id = 'slips' and o.name = v_slip) then
    return jsonb_build_object('ok', false, 'reason', 'no_file');
  end if;
  v_kind := case when p ->> 'kind' = 'Online transfer slip' then 'Online transfer slip' else 'Fee card' end;
  select full_name, phone, email, login_id into v_pr from public.profiles where id = v_me;
  select syllabus, exam_session, parent_phone into v_st from public.students where id = v_me;
  update public.students set campus_id = v_to.id where id = v_me;
  insert into public.queries (kind, purpose, name, phone, email, parent_phone, syllabus, exam_session, campus_id, student_id, note, slip_path, slip_kind, slip_ref, slip_at)
  values ('existing', 'branch', v_pr.full_name, coalesce(nullif(btrim(v_pr.phone), ''), v_st.parent_phone, 'not given'), v_pr.email, v_st.parent_phone, v_st.syllabus, v_st.exam_session, v_to.id, v_me,
          left(v_pr.login_id || ' picked their branch in the portal: ' || v_to.name || '. Check the fee slip.', 1000),
          v_slip, v_kind, nullif(left(btrim(coalesce(p ->> 'ref', '')), 80), ''), now())
  returning id into v_q;
  insert into public.activity_log (actor_id, actor_role, action, entity, entity_id, detail)
  values (v_me, 'student', 'student.branch_pick', 'students', v_me::text, jsonb_build_object('from', v_from.name, 'to', v_to.name, 'query', v_q));
  return jsonb_build_object('ok', true, 'campus', v_to.name, 'query', v_q);
end $$;
grant execute on function public.branch_pick(jsonb) to authenticated;
