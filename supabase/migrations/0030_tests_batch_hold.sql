-- =====================================================================================
-- 0030 · every test is AI-checked before Sir sees it · half-price batches · hold and release marks
--
--   * A test is never sent to Sir unchecked. Past the month's tests, or when the month's AI bill is
--     full, the student is told and nothing is sent.
--   * Batch mode (ai_test_batch, on by default): tests wait (batch_state 'queued') and go to Claude's
--     Message Batches API at half price: every evening at 9 pm, or when Sir presses "Check waiting
--     tests now". Results land in Papers for Sir as before. A batch that fails is tried again (3 times).
--   * Hold (ai_hold, off by default): tests Sir approves are held (held = true) until he releases
--     them, so a whole class gets its marks at once. Held marks are hidden from students and parents.
--   * Sir's own check can use the best model: want_best (the old sir_want check allows only
--     standard / careful).
-- =====================================================================================
alter table public.submissions add column if not exists batch_state text check (batch_state is null or batch_state in ('queued', 'sent'));
alter table public.submissions add column if not exists batch_id text;
alter table public.submissions add column if not exists batch_meta jsonb;
alter table public.submissions add column if not exists batch_tries int not null default 0;
alter table public.submissions add column if not exists held boolean not null default false;
alter table public.submissions add column if not exists want_best boolean not null default false;
create index if not exists submissions_batch on public.submissions (batch_state) where batch_state is not null;
create index if not exists submissions_held on public.submissions (held) where held;

create table if not exists public.ai_batches (
  id text primary key, created_at timestamptz not null default now(), state text not null default 'sent' check (state in ('sent', 'done', 'failed')),
  n int not null default 0, ended_at timestamptz, note text);
alter table public.ai_batches enable row level security;
create policy aib_admin_read on public.ai_batches for select to authenticated using (private.is_admin());
revoke insert, update, delete on public.ai_batches from anon, authenticated;

insert into private.settings values ('ai_test_batch', 'on') on conflict (key) do nothing;
insert into private.settings values ('ai_hold', 'off') on conflict (key) do nothing;

-- ------------------------------------------------------------------ the guard: tests always go through the AI first
create or replace function public.submission_guard()
 returns trigger language plpgsql security definer set search_path to ''
as $function$
declare v_budget numeric; v_human boolean;
begin
  if tg_op = 'INSERT' then
    select s.campus_id, s.syllabus into new.campus_id, new.syllabus from public.students s where s.id = new.student_id;
    new.final_marks := null; new.reviewed_by := null; new.reviewed_at := null; new.created_at := now();
    new.paper := left(new.paper, 160);
    new.ai_marks := null; new.ai_max := null; new.ai_feedback := null; new.ai_model_answer := null;
    new.ai_model := null; new.ai_cost_rs := null; new.ai_counted := false; new.teacher_comment := null;
    new.returned_reason := null; new.ai_first := null; new.recheck_state := null; new.recheck_at := null; new.recheck_cost_rs := null; new.ai_direct := false;
    new.batch_state := null; new.batch_id := null; new.batch_meta := null; new.batch_tries := 0; new.held := false;
    if coalesce(current_setting('xa.sir', true), '') <> '1' then new.by_sir := false; new.sir_want := null; new.want_best := false; end if;
    new.question := nullif(btrim(left(new.question, 6000)), '');
    new.question_no := nullif(btrim(left(new.question_no, 40)), '');
    new.question_in_pages := coalesce(new.question_in_pages, false) and coalesce(array_length(new.image_paths, 1), 0) > 0;
    if new.question is null and not new.question_in_pages then
      raise exception 'question_missing' using errcode = 'P0001', hint = 'Add the question, or tick that it is in your pages.';
    end if;
    if coalesce(array_length(new.image_paths, 1), 0) > 10 then
      raise exception 'too_many_pages' using errcode = 'P0001';
    end if;
    new.status := 'pending_review';
    if coalesce(current_setting('xa.sir', true), '') = '1' then
      new.by_sir := true; new.status := 'marking';
      if coalesce(current_setting('xa.batch', true), '') = '1' then new.batch_state := 'queued'; end if;
    elsif private.ai_setting('ai_marking', 'off') = 'on' then
      perform private.ai_sweep();
      v_budget := private.ai_setting('ai_budget_rs', '0')::numeric;
      if new.mode = 'test' then
        -- a test always gets its AI check before it reaches Sir, so it is refused rather than sent unchecked
        if private.ai_tests_used(new.student_id) >= private.ai_test_limit() then
          raise exception 'test_limit' using errcode = 'P0001',
            hint = 'You have sent this month''s ' || case when private.ai_test_limit() = 1 then 'test' else private.ai_test_limit() || ' tests' end || '. The next one opens on the 1st.';
        elsif v_budget > 0 and private.ai_month_cost() >= v_budget then
          raise exception 'ai_full' using errcode = 'P0001',
            hint = 'AI checking is full for this month. Sir Fazil has been told; please try again in a day or two.';
        end if;
        new.status := 'marking'; new.ai_counted := true;
        if private.ai_setting('ai_test_batch', 'on') = 'on' then new.batch_state := 'queued'; end if;
      elsif private.ai_used(new.student_id) >= private.ai_limit_for(new.student_id) then
        raise exception 'ai_limit' using errcode = 'P0001',
          hint = 'You have used all ' || private.ai_limit_for(new.student_id) || ' practice checks this month.';
      elsif (v_budget > 0 and private.ai_month_cost() >= v_budget)
         or private.ai_student_spent(new.student_id) >= private.ai_student_budget(new.student_id) - 1 then
        null;
      else
        new.status := 'marking'; new.ai_counted := true;
      end if;
    elsif new.mode = 'test' then
      raise exception 'ai_off' using errcode = 'P0001', hint = 'The AI checker is paused. Please send your test when it is back.';
    end if;
  else
    v_human := auth.uid() is not null and coalesce(current_setting('xa.system', true), '') <> '1';
    new.student_id := old.student_id; new.campus_id := old.campus_id; new.created_at := old.created_at;
    new.question := old.question; new.question_in_pages := old.question_in_pages; new.task := old.task;
    if v_human then
      new.ai_counted := old.ai_counted; new.ai_cost_rs := old.ai_cost_rs; new.ai_model := old.ai_model;
      new.ai_first := old.ai_first; new.recheck_cost_rs := old.recheck_cost_rs;
      new.recheck_state := old.recheck_state; new.recheck_at := old.recheck_at; new.ai_direct := old.ai_direct; new.by_sir := old.by_sir; new.sir_want := old.sir_want;
      new.batch_state := old.batch_state; new.batch_id := old.batch_id; new.batch_meta := old.batch_meta; new.batch_tries := old.batch_tries; new.want_best := old.want_best;
      if new.status = 'incomplete' and old.status <> 'incomplete' then new.status := old.status; end if;
      -- hold: a test Sir approves waits until he releases the class's marks together
      if new.status = 'approved' and old.status in ('ai_done', 'pending_review') and new.mode = 'test' and private.ai_setting('ai_hold', 'off') = 'on' then
        new.held := true;
      else
        new.held := old.held;
      end if;
    end if;
    if new.status in ('approved','returned') and old.status not in ('approved','returned') then
      new.reviewed_by := auth.uid(); new.reviewed_at := now();
    end if;
  end if;
  return new;
end $function$;

-- ------------------------------------------------------------------ stuck checks: a test is tried again, never sent to Sir unchecked
create or replace function private.ai_sweep()
 returns void language plpgsql security definer set search_path to ''
as $function$
begin
  perform set_config('xa.system', '1', true);
  update public.ai_usage u set pending = false, ok = false, note = 'timed out'
  where u.pending and u.at < now() - interval '12 minutes'
    and not exists (select 1 from public.submissions s where s.id = u.submission_id and s.batch_state = 'sent');
  update public.submissions s set batch_state = 'queued', batch_tries = s.batch_tries + 1
  where s.status = 'marking' and s.batch_state is null and s.mode = 'test' and not s.by_sir
    and s.created_at < now() - interval '12 minutes' and s.batch_tries < 3;
  update public.submissions s set status = 'pending_review', ai_counted = false
  where s.status = 'marking' and s.batch_state is null and s.created_at < now() - interval '12 minutes';
  update public.submissions s set recheck_state = 'failed'
  where s.recheck_state = 'running' and s.recheck_at < now() - interval '12 minutes';
  perform set_config('xa.system', '', true);
end $function$;

create or replace function public.submission_ai_wake()
 returns trigger language plpgsql security definer set search_path to ''
as $function$
begin
  if new.status <> 'marking' or new.batch_state is not null or to_regnamespace('net') is null then return null; end if;
  execute 'select net.http_post(url := $1, body := $2, headers := $3, timeout_milliseconds := 5000)'
    using 'https://xgrqzlfmnkdosbaahkvn.supabase.co/functions/v1/ai-mark',
          jsonb_build_object('id', new.id),
          jsonb_build_object('Content-Type', 'application/json', 'x-ai-secret', private.ai_setting('ai_hook_secret', ''));
  return null;
end $function$;

-- ------------------------------------------------------------------ notifications: none while held, all at once on release
create or replace function public.submission_route()
 returns trigger language plpgsql security definer set search_path to ''
as $function$
declare v_name text; r record; v_max numeric := coalesce(new.max_marks, new.ai_max, 50);
        v_released boolean := new.status = 'approved' and old.held and not new.held;
begin
  if new.status in ('ai_done','pending_review') and old.status = 'marking' and not new.by_sir then
    perform private.announce_paper(new);
  elsif new.status = 'incomplete' and old.status <> 'incomplete' then
    perform public.notify(new.student_id, 'paper', 'Your answer needs one more thing',
      left(new.paper || ': ' || coalesce(new.returned_reason, 'Add the question and send it again.'), 300), '/ai-checker#mine');
  elsif (new.status in ('approved','returned') and old.status not in ('approved','returned') and not new.held) or v_released then
    select p.full_name into v_name from public.profiles p where p.id = new.student_id;
    perform public.notify(new.student_id, 'paper',
      case when new.status = 'returned' then 'Your paper came back with comments'
           when new.mode = 'practice' and new.reviewed_by is null then 'Your practice answer is checked'
           else 'Your marks are ready' end,
      new.paper || coalesce(': ' || new.final_marks || '/' || v_max, ''), '/ai-checker#mine');
    if new.status = 'approved' and new.mode = 'test' then
      for r in select l.parent_id from public.parent_links l join public.profiles p on p.id = l.parent_id and p.status = 'active'
               where l.student_id = new.student_id loop
        perform public.notify(r.parent_id, 'marks', split_part(v_name, ' ', 1) || '''s marks are in',
          new.paper || coalesce(': ' || new.final_marks || '/' || v_max, ''), '/parent');
      end loop;
    end if;
    if not v_released then
      insert into public.activity_log (actor_id, actor_role, action, entity, entity_id, detail)
      values (auth.uid(), coalesce((select role from public.profiles where id = auth.uid()), 'ai'), 'paper.' || new.status, 'submission', new.id::text,
              jsonb_build_object('marks', new.final_marks, 'student', v_name, 'mode', new.mode));
    end if;
  end if;
  return null;
end $function$;
create trigger submissions_release after update of held on public.submissions
  for each row when (old.held and not new.held) execute function public.submission_route();

-- ------------------------------------------------------------------ what students and parents can see: nothing held
create or replace function public.my_checks()
 returns jsonb language sql stable security definer set search_path to ''
as $function$
  select coalesce(jsonb_agg(x order by x->>'at' desc), '[]') from (
    select jsonb_build_object('id', s.id, 'paper', s.paper, 'mode', s.mode,
      'status', case when s.held then 'ai_done' when s.batch_state is not null then 'queued' else s.status end, 'at', s.created_at,
      'question_no', s.question_no, 'task', s.task, 'pages', coalesce(array_length(s.image_paths, 1), 0),
      'marks', case when s.status in ('approved', 'returned') and not s.held then s.final_marks end,
      'max', case when s.status in ('approved', 'returned') and not s.held then coalesce(s.max_marks, s.ai_max) end,
      'feedback', case when s.status in ('approved', 'returned') and not s.held then s.ai_feedback end,
      'model_answer', case when s.status in ('approved', 'returned') and not s.held then s.ai_model_answer end,
      'reason', case when s.status = 'incomplete' then s.returned_reason end,
      'by_ai', s.status = 'approved' and s.reviewed_by is null and s.ai_marks is not null,
      'comment', case when s.held then null else s.teacher_comment end) x
    from public.submissions s
    where s.student_id = auth.uid() and private.my_role() = 'student'
    order by s.created_at desc limit 20) t
$function$;

alter policy sub_student_read on public.submissions using (
  ((student_id = (select auth.uid())) and (((mode = 'practice') and not held) or ((status in ('approved', 'returned')) and not held)))
  or private.can_review_campus(campus_id)
  or ((private.my_role() = 'parent') and status = 'approved' and mode = 'test' and not held
      and exists (select 1 from public.parent_links l where l.parent_id = (select auth.uid()) and l.student_id = submissions.student_id)));
-- private.student_avgs and public.student_progress: results and averages leave out held marks (applied in place:
-- "and not s.held" on approved results; held papers count as "waiting").

-- ------------------------------------------------------------------ batches
create or replace function private.ai_batch_kick(p_what text)
 returns void language plpgsql security definer set search_path to ''
as $function$
begin
  if to_regnamespace('net') is null then return; end if;
  execute 'select net.http_post(url := $1, body := $2, headers := $3, timeout_milliseconds := 5000)'
    using 'https://xgrqzlfmnkdosbaahkvn.supabase.co/functions/v1/ai-mark',
          jsonb_build_object('batch', p_what),
          jsonb_build_object('Content-Type', 'application/json', 'x-ai-secret', private.ai_setting('ai_hook_secret', ''));
end $function$;

-- every 10 minutes: collect finished batches; send the queue at 9 pm (or straight away when batches are off / a retry)
create or replace function private.ai_batch_tick(p_evening boolean default false)
 returns void language plpgsql security definer set search_path to ''
as $function$
begin
  if exists (select 1 from public.ai_batches where state = 'sent') then perform private.ai_batch_kick('poll'); end if;
  if exists (select 1 from public.submissions where batch_state = 'queued' and status = 'marking')
     and (p_evening or private.ai_setting('ai_test_batch', 'on') <> 'on'
          or exists (select 1 from public.submissions where batch_state = 'queued' and status = 'marking' and batch_tries > 0)) then
    perform private.ai_batch_kick('send');
  end if;
end $function$;

create or replace function public.ai_batch_more()
 returns void language sql security definer set search_path to ''
as $function$ select private.ai_batch_kick('send') $function$;

create or replace function public.ai_wake(p_ids uuid[])
 returns integer language plpgsql security definer set search_path to ''
as $function$
declare r record; n int := 0;
begin
  perform set_config('xa.system', '1', true);
  for r in update public.submissions set batch_state = null where id = any (p_ids) and batch_state = 'queued' and status = 'marking' returning id loop
    execute 'select net.http_post(url := $1, body := $2, headers := $3, timeout_milliseconds := 5000)'
      using 'https://xgrqzlfmnkdosbaahkvn.supabase.co/functions/v1/ai-mark', jsonb_build_object('id', r.id),
            jsonb_build_object('Content-Type', 'application/json', 'x-ai-secret', private.ai_setting('ai_hook_secret', ''));
    n := n + 1;
  end loop;
  perform set_config('xa.system', '', true);
  return n;
end $function$;
revoke execute on function public.ai_batch_more() from public, anon, authenticated;
revoke execute on function public.ai_wake(uuid[]) from public, anon, authenticated;

create or replace function public.ai_batch_status()
 returns jsonb language sql stable security definer set search_path to ''
as $function$
  select case when not private.is_admin() then jsonb_build_object('ok', false) else jsonb_build_object('ok', true,
    'batch', private.ai_setting('ai_test_batch', 'on') = 'on', 'hold', private.ai_setting('ai_hold', 'off') = 'on',
    'queued', (select count(*) from public.submissions where batch_state = 'queued' and status = 'marking'),
    'sent', (select count(*) from public.submissions where batch_state = 'sent'),
    'held', (select count(*) from public.submissions where held),
    'last', (select jsonb_build_object('at', created_at, 'n', n, 'state', state, 'ended', ended_at) from public.ai_batches order by created_at desc limit 1)) end
$function$;

create or replace function public.ai_batch_set(p_batch boolean default null, p_hold boolean default null)
 returns jsonb language plpgsql security definer set search_path to ''
as $function$
begin
  if not private.is_admin() then return jsonb_build_object('ok', false, 'reason', 'not_allowed'); end if;
  if p_batch is not null then insert into private.settings values ('ai_test_batch', case when p_batch then 'on' else 'off' end) on conflict (key) do update set value = excluded.value; end if;
  if p_hold is not null then insert into private.settings values ('ai_hold', case when p_hold then 'on' else 'off' end) on conflict (key) do update set value = excluded.value; end if;
  insert into public.activity_log (actor_id, actor_role, action, entity, detail)
  values (auth.uid(), 'admin', 'ai.batch', 'settings', jsonb_strip_nulls(jsonb_build_object('batch', p_batch, 'hold', p_hold)));
  if p_batch is false then perform private.ai_batch_kick('send'); end if;
  return jsonb_build_object('ok', true);
end $function$;

create or replace function public.ai_batch_now()
 returns jsonb language plpgsql security definer set search_path to ''
as $function$
declare n int;
begin
  if not private.is_admin() then return jsonb_build_object('ok', false, 'reason', 'not_allowed'); end if;
  select count(*) into n from public.submissions where batch_state = 'queued' and status = 'marking';
  if n = 0 then return jsonb_build_object('ok', false, 'reason', 'none'); end if;
  perform private.ai_batch_kick('send');
  insert into public.activity_log (actor_id, actor_role, action, entity, detail) values (auth.uid(), 'admin', 'ai.batch_now', 'settings', jsonb_build_object('n', n));
  return jsonb_build_object('ok', true, 'n', n);
end $function$;

create or replace function public.ai_release_held()
 returns jsonb language plpgsql security definer set search_path to ''
as $function$
declare n int;
begin
  if not private.is_admin() then return jsonb_build_object('ok', false, 'reason', 'not_allowed'); end if;
  perform set_config('xa.system', '1', true);
  update public.submissions set held = false where held;
  get diagnostics n = row_count;
  perform set_config('xa.system', '', true);
  insert into public.activity_log (actor_id, actor_role, action, entity, detail) values (auth.uid(), 'admin', 'paper.release', 'submission', jsonb_build_object('n', n));
  return jsonb_build_object('ok', true, 'n', n);
end $function$;

-- ai_config now also returns 'test_batch' (private.ai_setting('ai_test_batch', 'on') = 'on').
-- sir_check: want 'best' sets want_best (sir_want 'careful'); p.batch = true queues it for the half-price batch
-- (estimate halved); at most 200 of Sir's own checks a day.

select cron.schedule('ai-batch-evening', '0 16 * * *', 'select private.ai_batch_tick(true)');   -- 9 pm Pakistan time
select cron.schedule('ai-batch-tick', '*/10 * * * *', 'select private.ai_batch_tick(false)');

-- ------------------------------------------------------------------ top 3 mistakes (ai-mark v18 sorts every basic error into a kind: feedback.error_kinds)
create or replace function public.student_mistakes(p_student uuid default null)
 returns jsonb language plpgsql stable security definer set search_path to ''
as $function$
declare sid uuid := coalesce(p_student, auth.uid()); v jsonb;
begin
  if sid is null or not private.can_see_student(sid) then return jsonb_build_object('ok', false); end if;
  with recent as (
    select s.id, s.reviewed_at, s.ai_feedback -> 'error_kinds' ek from public.submissions s
    where s.student_id = sid and s.status in ('approved', 'returned') and not s.held
      and jsonb_typeof(s.ai_feedback -> 'error_kinds') = 'array'
    order by coalesce(s.reviewed_at, s.created_at) desc limit 10),
  k as (
    select e ->> 'kind' kind, sum(least(60, greatest(0, (e ->> 'count')::int))) n, count(distinct r.id) answers
    from recent r, jsonb_array_elements(r.ek) e
    where (e ->> 'count') ~ '^\d+$' group by 1)
  select jsonb_build_object('ok', true, 'checks', (select count(*) from recent),
    'kinds', coalesce((select jsonb_agg(jsonb_build_object('kind', kind, 'n', n, 'answers', answers) order by n desc, answers desc) from k where n > 0), '[]'))
    into v;
  return v;
end $function$;
revoke execute on function public.student_mistakes(uuid) from public, anon;
grant execute on function public.student_mistakes(uuid) to authenticated;
