-- 0052: branches as their own campuses, class uploads (scan a class), scheduled release of marks
--
-- 1. The Professionals Core becomes 4 branch campuses (Bahadurabad, Johar, Gulshan, North Nazimabad).
--    Each branch gets its own assistants, queries, attendance and papers. The old single row stays as
--    "The Professionals Core (branch not set)" so its students keep working until Sir picks their branch.
-- 2. A class upload (camera scan or files named by ID) is one class_group: same question, task and marks.
--    The uploader sends every paper to the AI together, approves them, then sends the whole class its
--    marks at once, or schedules a date and time for them to go out.
-- 3. Daily limits raised so a TA can upload a 100+ student class in one go (the AI budget still caps cost).

-- ---------------------------------------------------------------- 1. branches
alter table public.campuses add column if not exists brand text;

do $$
declare v_old uuid; v_sort int;
begin
  select id, sort into v_old, v_sort from public.campuses where name = 'The Professionals Core';
  if v_old is null then return; end if;
  update public.campuses set sort = sort + 5 where sort > v_sort;
  update public.campuses set name = 'The Professionals Core (branch not set)', brand = 'The Professionals Core', area = null where id = v_old;
  insert into public.campuses (name, kind, area, sort, active, papers_to_assistants, brand) values
    ('The Professionals Core (Bahadurabad)', 'evening', 'Bahadurabad', v_sort + 1, true, true, 'The Professionals Core'),
    ('The Professionals Core (Johar)', 'evening', 'Gulistan-e-Jauhar', v_sort + 2, true, true, 'The Professionals Core'),
    ('The Professionals Core (Gulshan)', 'evening', 'Gulshan-e-Iqbal', v_sort + 3, true, true, 'The Professionals Core'),
    ('The Professionals Core (North Nazimabad)', 'evening', 'North Nazimabad', v_sort + 4, true, true, 'The Professionals Core')
  on conflict (name) do nothing;
  -- the TP assistant keeps every branch until Sir narrows it down in Assistants -> Campuses
  insert into public.assistant_campuses (assistant_id, campus_id)
  select ac.assistant_id, c.id from public.assistant_campuses ac
  join public.campuses c on c.brand = 'The Professionals Core' and c.id <> v_old
  where ac.campus_id = v_old
    and not exists (select 1 from public.assistant_campuses x where x.assistant_id = ac.assistant_id and x.campus_id = c.id);
end $$;

-- students still on a campus whose branch isn't set (admin only)
create or replace function public.branch_unset()
returns jsonb language sql stable security definer set search_path = '' as $$
  select case when not private.is_admin() then '[]'::jsonb else coalesce((
    select jsonb_agg(jsonb_build_object('id', st.id, 'name', p.full_name, 'login_id', p.login_id, 'campus_id', c.id, 'campus', c.name, 'brand', c.brand) order by p.full_name)
    from public.students st join public.profiles p on p.id = st.id and p.status = 'active'
    join public.campuses c on c.id = st.campus_id
    where c.name like '%(branch not set)'), '[]') end
$$;
grant execute on function public.branch_unset() to authenticated;

create or replace function public.branch_set(p_student uuid, p_campus uuid)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare v_old text; v_new text;
begin
  if not private.is_admin() then return jsonb_build_object('ok', false, 'reason', 'not_allowed'); end if;
  select c.name into v_new from public.campuses c where c.id = p_campus and c.active and c.name not like '%(branch not set)';
  if v_new is null then return jsonb_build_object('ok', false, 'reason', 'campus'); end if;
  select c.name into v_old from public.students st join public.campuses c on c.id = st.campus_id where st.id = p_student;
  update public.students set campus_id = p_campus where id = p_student;
  if not found then return jsonb_build_object('ok', false, 'reason', 'no_student'); end if;
  insert into public.activity_log (actor_id, actor_role, action, entity, entity_id, detail)
  values (auth.uid(), 'admin', 'student.branch', 'students', p_student::text, jsonb_build_object('from', v_old, 'to', v_new));
  return jsonb_build_object('ok', true);
end $$;
grant execute on function public.branch_set(uuid, uuid) to authenticated;

-- ---------------------------------------------------------------- 2. class uploads
create table if not exists public.class_groups (
  id uuid primary key default gen_random_uuid(),
  name text not null,
  task text,
  max_marks numeric,
  mode text not null default 'test',
  hold boolean not null default true,
  created_by uuid references public.profiles(id) on delete set null,
  created_at timestamptz not null default now(),
  release_at timestamptz,
  released_at timestamptz,
  checked_note_at timestamptz
);
alter table public.class_groups enable row level security;  -- only through the functions below

alter table public.submissions add column if not exists class_group uuid references public.class_groups(id) on delete set null;
create index if not exists submissions_class_group_idx on public.submissions (class_group) where class_group is not null;

create or replace function private.can_run_group(p_group uuid)
returns boolean language sql stable security definer set search_path = '' as $$
  select private.is_admin()
      or (private.is_assistant() and exists (select 1 from public.class_groups g where g.id = p_group and g.created_by = auth.uid()))
$$;

create or replace function public.class_new(p jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare v_id uuid; v_admin boolean := private.is_admin();
begin
  if not (v_admin or public.can_upload_tests()) then return jsonb_build_object('ok', false, 'reason', 'not_allowed'); end if;
  if (select count(*) from public.class_groups where created_by = auth.uid() and created_at > now() - interval '24 hours') >= 40 then
    return jsonb_build_object('ok', false, 'reason', 'slow_down');
  end if;
  insert into public.class_groups (name, task, max_marks, mode, hold, created_by)
  values (left(coalesce(nullif(btrim(p ->> 'name'), ''), 'Class test'), 120), nullif(left(p ->> 'task', 60), ''),
          nullif(p ->> 'max', '')::numeric, case when p ->> 'mode' = 'practice' then 'practice' else 'test' end,
          -- a TA's class always waits for them to send it; Sir can choose to send each one as he approves it
          case when v_admin then coalesce((p ->> 'hold')::boolean, true) else true end, auth.uid())
  returning id into v_id;
  return jsonb_build_object('ok', true, 'id', v_id);
end $$;
grant execute on function public.class_new(jsonb) to authenticated;

-- sir_check: + class group, + "check them together now" (p.when = 'now'), higher daily limits
create or replace function public.sir_check(p jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $function$
declare v_st uuid; v_campus uuid; v_cap numeric := private.ai_setting('ai_budget_rs', '0')::numeric; v_id uuid;
        v_paths text[]; v_want text; v_path text; v_est numeric; v_admin boolean := private.is_admin(); v_group uuid; v_g record;
begin
  v_want := case when p ->> 'want' in ('careful', 'best') then p ->> 'want' else 'standard' end;
  if not (v_admin or private.is_assistant()) then return jsonb_build_object('ok', false, 'reason', 'not_allowed'); end if;
  select st.id, st.campus_id into v_st, v_campus from public.students st join public.profiles pr on pr.id = st.id
  where st.id::text = p ->> 'student' or upper(pr.login_id) = upper(coalesce(p ->> 'student', '')) limit 1;
  if v_st is null then return jsonb_build_object('ok', false, 'reason', 'no_student'); end if;
  if not v_admin and not private.can_review_campus(v_campus) then return jsonb_build_object('ok', false, 'reason', 'not_allowed'); end if;
  if nullif(p ->> 'group', '') is not null then
    v_group := (p ->> 'group')::uuid;
    if not private.can_run_group(v_group) then return jsonb_build_object('ok', false, 'reason', 'not_allowed'); end if;
    select * into v_g from public.class_groups where id = v_group;
    if v_g.released_at is not null then return jsonb_build_object('ok', false, 'reason', 'released'); end if;
    if exists (select 1 from public.submissions s where s.class_group = v_group and s.student_id = v_st) then
      return jsonb_build_object('ok', false, 'reason', 'duplicate');
    end if;
  end if;
  if (select count(*) from public.submissions where by_sir and created_at > now() - interval '24 hours') >= 1500 then
    return jsonb_build_object('ok', false, 'reason', 'slow_down');
  end if;
  if not v_admin and (select count(*) from public.activity_log where actor_id = auth.uid() and action = 'paper.ta_upload'
                      and at > now() - interval '24 hours') >= 600 then
    return jsonb_build_object('ok', false, 'reason', 'slow_down');
  end if;
  v_est := (array[2, 15, 30])[array_position(array['standard', 'careful', 'best'], v_want)];
  if coalesce((p ->> 'batch')::boolean, false) then v_est := v_est / 2; end if;
  if v_cap > 0 and private.ai_month_cost() + v_est > v_cap then
    return jsonb_build_object('ok', false, 'reason', 'budget');
  end if;
  select coalesce(array_agg(x), '{}') into v_paths from jsonb_array_elements_text(coalesce(p -> 'pages', '[]')) x;
  foreach v_path in array v_paths loop
    if split_part(v_path, '/', 1) <> v_st::text then return jsonb_build_object('ok', false, 'reason', 'pages'); end if;
  end loop;
  if coalesce(btrim(p ->> 'answer'), '') = '' and cardinality(v_paths) = 0 then return jsonb_build_object('ok', false, 'reason', 'no_answer'); end if;
  perform set_config('xa.sir', '1', true);
  perform set_config('xa.batch', case when coalesce((p ->> 'batch')::boolean, false) then '1' else '' end, true);
  insert into public.submissions (student_id, mode, paper, answer_text, image_paths, question, question_in_pages, question_no, task, max_marks, sir_want, want_best, class_group)
  values (v_st, case when p ->> 'mode' = 'practice' then 'practice' else 'test' end, left(coalesce(nullif(btrim(p ->> 'paper'), ''), 'Checked by Sir'), 160),
          nullif(btrim(left(p ->> 'answer', 20000)), ''), v_paths, p ->> 'question', coalesce((p ->> 'question_in_pages')::boolean, false),
          p ->> 'question_no', nullif(p ->> 'task', ''), nullif(p ->> 'max', '')::numeric,
          case when v_want = 'standard' then 'standard' else 'careful' end, v_want = 'best', v_group)
  returning id into v_id;
  perform set_config('xa.sir', '', true); perform set_config('xa.batch', '', true);
  perform set_config('xa.system', '1', true);
  if not v_admin then update public.submissions set assigned_to = auth.uid(), assigned_at = now() where id = v_id; end if;
  -- "check them together now": waits in the hourly batch instead of the 12 o'clock one (still half price)
  if coalesce((p ->> 'batch')::boolean, false) and p ->> 'when' = 'hour' then
    update public.submissions set batch_state = 'ta' where id = v_id and batch_state = 'later';
  end if;
  perform set_config('xa.system', '', true);
  insert into public.activity_log (actor_id, actor_role, action, entity, entity_id, detail)
  values (auth.uid(), case when v_admin then 'admin' else 'assistant' end, case when v_admin then 'paper.sir_check' else 'paper.ta_upload' end,
          'submission', v_id::text, jsonb_build_object('want', v_want, 'student', v_st, 'batch', coalesce((p ->> 'batch')::boolean, false), 'group', v_group));
  return jsonb_build_object('ok', true, 'id', v_id);
end $function$;

-- send a class's waiting papers to the AI straight away, as one half-price batch
create or replace function public.class_check_now(p_group uuid)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare n int;
begin
  if not private.can_run_group(p_group) then return jsonb_build_object('ok', false, 'reason', 'not_allowed'); end if;
  perform set_config('xa.system', '1', true);
  update public.submissions set batch_state = 'queued' where class_group = p_group and status = 'marking' and batch_state in ('later', 'ta');
  get diagnostics n = row_count;
  perform set_config('xa.system', '', true);
  if n = 0 then return jsonb_build_object('ok', false, 'reason', 'none'); end if;
  perform private.ai_batch_kick('send');
  insert into public.activity_log (actor_id, actor_role, action, entity, entity_id, detail)
  values (auth.uid(), case when private.is_admin() then 'admin' else 'assistant' end, 'class.check_now', 'class_group', p_group::text, jsonb_build_object('n', n));
  return jsonb_build_object('ok', true, 'n', n);
end $$;
grant execute on function public.class_check_now(uuid) to authenticated;

-- release held marks of one class (now), or set / clear the date and time they go out
create or replace function private.class_release_rows(p_group uuid)
returns int language plpgsql security definer set search_path = '' as $$
declare n int;
begin
  perform set_config('xa.system', '1', true);
  update public.submissions set held = false where class_group = p_group and held and status in ('approved', 'returned');
  get diagnostics n = row_count;
  perform set_config('xa.system', '', true);
  return n;
end $$;

create or replace function public.class_release(p_group uuid, p_at timestamptz default null, p_cancel boolean default false)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare n int := 0; v_wait int;
begin
  if not private.can_run_group(p_group) then return jsonb_build_object('ok', false, 'reason', 'not_allowed'); end if;
  if p_cancel then
    update public.class_groups set release_at = null where id = p_group and released_at is null;
    return jsonb_build_object('ok', true, 'cancelled', true);
  end if;
  if p_at is not null and p_at > now() + interval '1 minute' then
    if p_at > now() + interval '60 days' then return jsonb_build_object('ok', false, 'reason', 'too_far'); end if;
    update public.class_groups set release_at = p_at where id = p_group;
    insert into public.activity_log (actor_id, actor_role, action, entity, entity_id, detail)
    values (auth.uid(), case when private.is_admin() then 'admin' else 'assistant' end, 'class.schedule', 'class_group', p_group::text, jsonb_build_object('at', p_at));
    return jsonb_build_object('ok', true, 'at', p_at);
  end if;
  n := private.class_release_rows(p_group);
  select count(*) into v_wait from public.submissions where class_group = p_group and status in ('marking', 'ai_done', 'pending_review');
  -- once released, papers approved later go straight out too
  update public.class_groups set released_at = coalesce(released_at, now()), release_at = coalesce(release_at, now()) where id = p_group;
  insert into public.activity_log (actor_id, actor_role, action, entity, entity_id, detail)
  values (auth.uid(), case when private.is_admin() then 'admin' else 'assistant' end, 'class.release', 'class_group', p_group::text, jsonb_build_object('n', n));
  return jsonb_build_object('ok', true, 'n', n, 'waiting', v_wait);
end $$;
grant execute on function public.class_release(uuid, timestamptz, boolean) to authenticated;

create or replace function public.class_list(p_days int default 45)
returns jsonb language sql stable security definer set search_path = '' as $$
  select case when not (private.is_admin() or private.is_assistant()) then '[]'::jsonb else coalesce((
    select jsonb_agg(x order by x ->> 'at' desc) from (
      select jsonb_build_object('id', g.id, 'name', g.name, 'task', g.task, 'max', g.max_marks, 'mode', g.mode, 'hold', g.hold, 'at', g.created_at,
        'by', pr.full_name, 'mine', g.created_by = auth.uid(), 'release_at', g.release_at, 'released_at', g.released_at,
        'total', count(s.id),
        'waiting', count(s.id) filter (where s.status = 'marking' and s.batch_state in ('later', 'ta', 'queued')),
        'checking', count(s.id) filter (where s.status = 'marking' and coalesce(s.batch_state, 'x') not in ('later', 'ta', 'queued')),
        'to_approve', count(s.id) filter (where s.status in ('ai_done', 'pending_review')),
        'held', count(s.id) filter (where s.held),
        'sent', count(s.id) filter (where s.status in ('approved', 'returned') and not s.held),
        'returned', count(s.id) filter (where s.status = 'returned'),
        'avg', round(avg(s.final_marks / nullif(coalesce(s.max_marks, s.ai_max), 0) * 100) filter (where s.status = 'approved')),
        'campuses', (select coalesce(jsonb_agg(distinct c.name), '[]') from public.submissions s2 join public.campuses c on c.id = s2.campus_id where s2.class_group = g.id),
        'cost_rs', (select round(coalesce(sum(u.cost_rs), 0), 1) from public.ai_usage u join public.submissions s3 on s3.id = u.submission_id where s3.class_group = g.id)) x
      from public.class_groups g
      left join public.profiles pr on pr.id = g.created_by
      left join public.submissions s on s.class_group = g.id
      where g.created_at > now() - make_interval(days => least(greatest(coalesce(p_days, 45), 1), 365))
        and (private.is_admin() or g.created_by = auth.uid())
      group by g.id, pr.full_name) t), '[]') end
$$;
grant execute on function public.class_list(int) to authenticated;

-- every 5 minutes: send scheduled classes, and tell the uploader when the AI has finished a class
create or replace function private.class_tick()
returns void language plpgsql security definer set search_path = '' as $$
declare r record; n int;
begin
  for r in select g.* from public.class_groups g where g.release_at is not null and g.release_at <= now()
             and exists (select 1 from public.submissions s where s.class_group = g.id and s.held) loop
    n := private.class_release_rows(r.id);
    update public.class_groups set released_at = coalesce(released_at, now()) where id = r.id;
    if n > 0 and r.created_by is not null then
      perform public.notify(r.created_by, 'paper', r.name || ': marks sent',
        n || case when n = 1 then ' student got their marks' else ' students got their marks' end || ' at the time you set.', '/#papers');
    end if;
  end loop;
  for r in select g.* from public.class_groups g where g.checked_note_at is null and g.created_at > now() - interval '7 days'
             and exists (select 1 from public.submissions s where s.class_group = g.id)
             and not exists (select 1 from public.submissions s where s.class_group = g.id and s.status = 'marking') loop
    update public.class_groups set checked_note_at = now() where id = r.id;
    if r.created_by is not null then
      select count(*) into n from public.submissions s where s.class_group = r.id and s.status in ('ai_done', 'pending_review');
      if n > 0 then
        perform public.notify(r.created_by, 'paper', r.name || ': checked by the AI',
          n || case when n = 1 then ' paper is' else ' papers are' end || ' ready for you to approve.', '/#papers');
      end if;
    end if;
  end loop;
end $$;

do $$ begin
  if exists (select 1 from cron.job where jobname = 'class_tick') then perform cron.unschedule('class_tick'); end if;
  perform cron.schedule('class_tick', '*/5 * * * *', 'select private.class_tick()');
end $$;

-- submission_guard: a class with "hold" keeps each approved paper until the class is sent;
-- class_group can't be changed by hand. A paper approved after its class was released goes straight out.
do $$
declare d text := pg_get_functiondef('public.submission_guard()'::regprocedure); d2 text;
begin
  d2 := replace(d,
    'or (new.assigned_to is not null and new.assigned_to = auth.uid())) then',
    'or (new.assigned_to is not null and new.assigned_to = auth.uid())
           or exists (select 1 from public.class_groups g where g.id = new.class_group and g.hold))
         and not exists (select 1 from public.class_groups g where g.id = new.class_group and g.release_at is not null and g.release_at <= now()) then');
  d2 := replace(d2, 'new.to_sir := old.to_sir;', 'new.to_sir := old.to_sir; new.class_group := old.class_group;');
  if d2 = d or position('g.hold' in d2) = 0 or position('new.class_group := old.class_group' in d2) = 0 then
    raise exception 'submission_guard text changed: patch not applied';
  end if;
  execute d2;
end $$;
