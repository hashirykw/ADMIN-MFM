-- 0067 · three things Sir asked for
--  1. "Return tests without approval" (off by default). Sir picks one of:
--       off        tests wait for the TA (as before): Pending -> Approved -> AI Checked -> Released
--       confident  every test goes straight into the next batch; the ones the AI is sure about go to the
--                  student by themselves; only the doubtful ones wait for the TA
--       all        every test the AI marks goes to the student, sure or not
--     Turning it on also sends the papers already waiting: those waiting for approval go into the next
--     batch, the checked ones go to the students, and any the TA approved but hadn't released are released.
--  2. Sir sets the hours the tests batch runs (Karachi time); Sir and every TA can see them.
--  3. Lectures can carry notes (PDFs or photos) and classwork, and a lesson can be notes only (no video).
--     Students open the notes in the portal and send their classwork to the AI checker from there.

-- ---------------------------------------------------------------- 1 + 2: settings
insert into private.settings values ('ai_test_return', 'off') on conflict (key) do nothing;
insert into private.settings values ('test_batch_hours', '0,2,4,6,8,10,12,14,16,18,20,22') on conflict (key) do nothing;

create or replace function private.test_hours() returns int[]
language sql stable security definer set search_path to ''
as $$
  select coalesce((select array_agg(h order by h) from (
      select distinct nullif(btrim(x), '')::int h
      from unnest(string_to_array(private.ai_setting('test_batch_hours', '0,2,4,6,8,10,12,14,16,18,20,22'), ',')) x
      where btrim(x) ~ '^[0-9]{1,2}$') s where h between 0 and 23),
    array[0, 2, 4, 6, 8, 10, 12, 14, 16, 18, 20, 22])
$$;

-- the next time the tests batch runs: the next listed hour, Karachi time
create or replace function private.test_batch_next(p_from timestamptz default now()) returns timestamptz
language sql stable security definer set search_path to ''
as $$
  with k as (select (p_from at time zone 'Asia/Karachi')::date d0)
  select min(((d0 + dd) + make_interval(hours => h)) at time zone 'Asia/Karachi')
  from k, unnest(private.test_hours()) h, generate_series(0, 1) dd
  where (((d0 + dd) + make_interval(hours => h)) at time zone 'Asia/Karachi') > p_from
$$;
revoke execute on function private.test_hours(), private.test_batch_next(timestamptz) from public, anon, authenticated;

create or replace function public.ai_batch_times()
 returns jsonb language sql stable security definer set search_path to ''
as $function$
  with k as (select (now() at time zone 'Asia/Karachi') t)
  select jsonb_build_object(
    'practice', (select (date_trunc('hour', t) + interval '1 hour') at time zone 'Asia/Karachi' from k),
    'test', private.test_batch_next())
$function$;

-- the tests batch now runs every hour Sir ticked, instead of every 2 hours
create or replace function private.ai_batch_tests_hourly() returns void
language plpgsql security definer set search_path to ''
as $$
begin
  if extract(hour from (now() at time zone 'Asia/Karachi'))::int = any (private.test_hours()) then
    perform private.ai_batch_tick(true);
  end if;
end $$;
revoke execute on function private.ai_batch_tests_hourly() from public, anon, authenticated;
select cron.schedule('ai-batch-tests', '0 * * * *', 'select private.ai_batch_tests_hourly()');

create or replace function public.test_batch_hours_set(p_hours int[]) returns jsonb
language plpgsql security definer set search_path to ''
as $$
declare v text;
begin
  if not private.is_admin() then return jsonb_build_object('ok', false, 'reason', 'not_allowed'); end if;
  select string_agg(h::text, ',' order by h) into v from (select distinct h from unnest(coalesce(p_hours, '{}')) h where h between 0 and 23) s;
  if v is null then return jsonb_build_object('ok', false, 'reason', 'none'); end if;
  insert into private.settings values ('test_batch_hours', v) on conflict (key) do update set value = excluded.value;
  insert into public.activity_log (actor_id, actor_role, action, entity, detail)
  values (auth.uid(), 'admin', 'ai.batch_hours', 'setting', jsonb_build_object('hours', v));
  return jsonb_build_object('ok', true, 'hours', to_jsonb(private.test_hours()), 'next', private.test_batch_next());
end $$;

-- what Sir and every TA see: when the batches run and how tests come back
create or replace function public.batch_schedule() returns jsonb
language sql stable security definer set search_path to ''
as $$
  select case when not (private.is_admin() or private.is_assistant()) then jsonb_build_object('ok', false) else jsonb_build_object('ok', true,
    'hours', to_jsonb(private.test_hours()), 'next_test', private.test_batch_next(), 'next_ta', private.ta_batch_next(),
    'batch_on', private.ai_batch_on(), 'test_return', private.ai_setting('ai_test_return', 'off'),
    'waiting', (select count(*) from public.submissions s where s.ta_gate and s.status = 'awaiting_ta' and private.can_review_campus(s.campus_id)),
    'in_batch', (select count(*) from public.submissions s where s.mode = 'test' and s.status = 'marking' and s.batch_state = 'later' and private.can_review_campus(s.campus_id))) end
$$;

-- ---------------------------------------------------------------- 1: tests without approval
-- a new test skips the TA's approval when Sir has turned it on (it still counts as one of the student's tests)
select private.patch_fn('public.submission_guard()'::regprocedure,
  E'new.status := \'awaiting_ta\'; new.ai_counted := true; new.ta_gate := true;',
  E'new.ai_counted := true; new.ta_gate := true;\n'
  || E'        if private.ai_setting(\'ai_test_return\', \'off\') in (\'confident\', \'all\') then\n'
  || E'          new.status := \'marking\'; if private.ai_batch_on() then new.batch_state := \'later\'; end if;\n'
  || E'        else new.status := \'awaiting_ta\'; end if;');

-- and when the AI has marked it, it goes to the student by itself: the sure ones always, the doubtful ones
-- too when Sir chose "all". A paper the AI couldn't mark at all (no marks) still goes to the TA.
select private.patch_fn('public.submission_guard()'::regprocedure,
  E'new.task := old.task;\n    if v_human then',
  E'new.task := old.task;\n'
  || E'    if not v_human and old.status = \'marking\' and new.status in (\'ai_done\', \'pending_review\') and new.mode = \'test\'\n'
  || E'       and not coalesce(new.by_sir, false) and new.mock_id is null and new.class_group is null and new.ai_marks is not null\n'
  || E'       and (private.ai_setting(\'ai_test_return\', \'off\') = \'all\' or (private.ai_setting(\'ai_test_return\', \'off\') = \'confident\' and new.status = \'ai_done\')) then\n'
  || E'      new.status := \'approved\'; new.final_marks := new.ai_marks; new.ai_direct := true; new.held := false;\n'
  || E'    end if;\n'
  || E'    if v_human then');

create or replace function public.ai_test_return_set(p_mode text) returns jsonb
language plpgsql security definer set search_path to ''
as $$
declare n_wait int := 0; n_sent int := 0; n_rel int := 0;
begin
  if not private.is_admin() then return jsonb_build_object('ok', false, 'reason', 'not_allowed'); end if;
  if p_mode is null or p_mode not in ('off', 'confident', 'all') then return jsonb_build_object('ok', false, 'reason', 'mode'); end if;
  insert into private.settings values ('ai_test_return', p_mode) on conflict (key) do update set value = excluded.value;
  if p_mode <> 'off' then
    perform set_config('xa.system', '1', true);
    -- waiting for the TA's approval: into the next batch
    update public.submissions set status = 'marking', batch_state = case when private.ai_batch_on() then 'later' else 'queued' end, batch_tries = 0
     where status = 'awaiting_ta' and mode = 'test';
    get diagnostics n_wait = row_count;
    -- checked and waiting for the TA: to the students
    update public.submissions set status = 'approved', final_marks = ai_marks, ai_direct = true, held = false
     where mode = 'test' and not by_sir and mock_id is null and class_group is null and ai_marks is not null
       and recheck_state is distinct from 'running'
       and (status = 'ai_done' or (p_mode = 'all' and status = 'pending_review'));
    get diagnostics n_sent = row_count;
    -- approved by the TA but not released yet: released
    update public.submissions set held = false where held and status = 'approved' and mode = 'test' and ta_gate;
    get diagnostics n_rel = row_count;
    perform set_config('xa.system', '', true);
  end if;
  insert into public.activity_log (actor_id, actor_role, action, entity, detail)
  values (auth.uid(), 'admin', 'ai.test_return', 'setting', jsonb_build_object('mode', p_mode, 'to_batch', n_wait, 'sent', n_sent, 'released', n_rel));
  return jsonb_build_object('ok', true, 'mode', p_mode, 'to_batch', n_wait, 'sent', n_sent, 'released', n_rel, 'next', private.test_batch_next());
end $$;

-- ---------------------------------------------------------------- 3: notes and classwork with lectures
alter table public.lectures alter column youtube_id drop not null;
alter table public.lectures add column if not exists kind text not null default 'video';
alter table public.lectures add column if not exists notes jsonb not null default '[]'::jsonb;
alter table public.lectures add column if not exists classwork text;
alter table public.lectures add column if not exists cw_task text;
alter table public.lectures add column if not exists cw_max numeric;
do $$ begin
  if not exists (select 1 from pg_constraint where conname = 'lectures_kind_ok') then
    alter table public.lectures add constraint lectures_kind_ok check (kind in ('video', 'notes') and (kind = 'notes' or youtube_id is not null)
      and jsonb_typeof(notes) = 'array' and jsonb_array_length(notes) <= 30 and (classwork is null or length(classwork) <= 6000)
      and (cw_max is null or (cw_max >= 1 and cw_max <= 100)));
  end if;
end $$;

insert into storage.buckets (id, name, public, file_size_limit, allowed_mime_types)
values ('notes', 'notes', false, 26214400, array['application/pdf', 'image/jpeg', 'image/png', 'image/webp'])
on conflict (id) do nothing;
do $$ begin
  if not exists (select 1 from pg_policies where schemaname = 'storage' and tablename = 'objects' and policyname = 'notes_admin_upload') then
    create policy notes_admin_upload on storage.objects for insert to authenticated with check (bucket_id = 'notes' and private.is_admin());
  end if;
  if not exists (select 1 from pg_policies where schemaname = 'storage' and tablename = 'objects' and policyname = 'notes_admin_delete') then
    create policy notes_admin_delete on storage.objects for delete to authenticated using (bucket_id = 'notes' and private.is_admin());
  end if;
  if not exists (select 1 from pg_policies where schemaname = 'storage' and tablename = 'objects' and policyname = 'notes_read') then
    create policy notes_read on storage.objects for select to authenticated using (bucket_id = 'notes' and (
      private.is_admin() or private.is_assistant() or exists (
        select 1 from public.lectures l join public.students s on s.id = auth.uid() join public.profiles p on p.id = s.id
        where l.id::text = (storage.foldername(objects.name))[1] and l.published and p.status = 'active' and s.syllabus = any (l.courses))));
  end if;
end $$;

-- the student's list, with what each lesson has (the old my_lectures stays for older pages)
create or replace function public.my_lessons() returns jsonb
language sql stable security definer set search_path to ''
as $$
  select coalesce(jsonb_agg(jsonb_build_object('id', l.id, 'topic', l.topic, 'title', l.title, 'minutes', l.minutes, 'sort', l.sort,
      'kind', l.kind, 'notes', jsonb_array_length(l.notes), 'classwork', l.classwork is not null,
      'watched', exists (select 1 from public.lecture_views v where v.lecture_id = l.id and v.student_id = auth.uid()), 'at', l.created_at)
    order by l.topic, l.sort, l.title), '[]'::jsonb)
  from public.lectures l
  where l.published and private.my_role() = 'student'
    and (select s.syllabus from public.students s where s.id = auth.uid()) = any (l.courses)
$$;

-- one lesson's notes and classwork, for its student (or staff). Opening a notes-only lesson counts as seen.
create or replace function public.lecture_extras(p_lecture uuid) returns jsonb
language plpgsql security definer set search_path to ''
as $$
declare v_l public.lectures; v_p public.profiles; v_syl text;
begin
  select * into v_p from public.profiles where id = auth.uid();
  if v_p.id is null then return jsonb_build_object('ok', false, 'reason', 'no_student'); end if;
  if v_p.status <> 'active' then return jsonb_build_object('ok', false, 'reason', 'paused'); end if;
  select * into v_l from public.lectures where id = p_lecture;
  if v_l.id is null or (not v_l.published and not private.is_admin()) then return jsonb_build_object('ok', false, 'reason', 'no_lecture'); end if;
  if v_p.role = 'student' then
    select s.syllabus into v_syl from public.students s where s.id = v_p.id;
    if v_syl is null or not (v_syl = any (v_l.courses)) then return jsonb_build_object('ok', false, 'reason', 'wrong_syllabus'); end if;
    if v_l.kind = 'notes' then
      insert into public.lecture_views (student_id, lecture_id) values (v_p.id, v_l.id)
        on conflict (student_id, lecture_id) do update set opens = public.lecture_views.opens + 1, last_at = now();
    end if;
  elsif not (private.is_admin() or private.is_assistant()) then
    return jsonb_build_object('ok', false, 'reason', 'no_student');
  end if;
  return jsonb_build_object('ok', true, 'id', v_l.id, 'kind', v_l.kind, 'topic', v_l.topic, 'title', v_l.title,
    'notes', v_l.notes, 'classwork', v_l.classwork, 'task', v_l.cw_task, 'max', v_l.cw_max);
end $$;
grant execute on function public.my_lessons(), public.lecture_extras(uuid), public.batch_schedule(), public.test_batch_hours_set(int[]),
  public.ai_test_return_set(text) to authenticated;
