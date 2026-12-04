-- =====================================================================================
-- 0042 · Tests go to the campus TA, Sir only hears about them in bulk, TAs Sir picks can train
--        the checker, and new batch times (practice every 3 hours, tests at 12 am and 12 pm)
--
--   * A test the AI has checked goes to the TA of the student's campus (as before). Sir is no
--     longer notified about each one. When unchecked tests pile up to 100 (setting test_alert_at),
--     Sir gets one notification with the count. It updates as the count changes and disappears
--     once tests are checked and the count drops below 100.
--   * Every paper notification now points at its paper (notifications.ref), so the moment a paper
--     is approved or sent back, its "to approve" notifications vanish for everyone.
--   * profiles.can_train_ai: Sir turns it on for the TAs whose corrections should teach the checker.
--     Sir's own corrections always count (setting ai_learn_from, as before).
--   * Batches: practice is sent every 3 hours (12, 3, 6, 9 am and pm, Karachi time); tests, mocks and
--     Sir's whole-class checks go at 12 am and 12 pm, together with any practice waiting then.
-- =====================================================================================

-- ---------------------------------------------------------------- notifications that know their paper
alter table public.notifications add column if not exists ref uuid;
create index if not exists notifications_ref on public.notifications (ref) where ref is not null;

insert into private.settings (key, value) values ('test_alert_at', '100') on conflict (key) do nothing;

-- one notification for Sir while 100+ tests are waiting for approval; gone when the count drops
create or replace function private.test_alert_refresh() returns void language plpgsql security definer set search_path to ''
as $$
declare
  v_ref constant uuid := '00000000-0000-4000-8000-000000000100';
  v_at int := greatest(coalesce(nullif(regexp_replace(private.ai_setting('test_alert_at', '100'), '\D', '', 'g'), '')::int, 100), 1);
  n int; v_title text; v_body text;
begin
  select count(*) into n from public.submissions s
  where s.mode = 'test' and s.status in ('ai_done', 'pending_review') and not s.by_sir;
  if n >= v_at then
    v_title := n || ' tests waiting to be checked';
    v_body := 'The AI has checked them and they''re waiting for approval. Approve them under Papers, or send a set to a TA.';
    update public.notifications set title = v_title, body = v_body where ref = v_ref;
    if not found then
      insert into public.notifications (recipient_id, kind, title, body, link, ref)
      select p.id, 'paper', v_title, v_body, '/#papers', v_ref from public.profiles p where p.role = 'admin' and p.status = 'active';
    end if;
  else
    delete from public.notifications where ref = v_ref;
  end if;
end $$;
revoke execute on function private.test_alert_refresh() from public, anon, authenticated;

-- who hears about a paper the AI has checked
create or replace function private.announce_paper(p_sub public.submissions) returns void language plpgsql security definer set search_path to ''
as $$
declare v_name text; v_allow boolean; r record; v_t text;
begin
  select p.full_name into v_name from public.profiles p where p.id = p_sub.student_id;
  v_t := case when p_sub.mode = 'test' then 'Test to approve: ' else 'Paper to check: ' end || v_name;
  -- tests: no notification to Sir for each one (he hears once 100 are waiting); practice: as before
  if p_sub.mode <> 'test' then
    insert into public.notifications (recipient_id, kind, title, body, link, ref)
    select p.id, 'paper', v_t, p_sub.paper, '/#papers', p_sub.id from public.profiles p where p.role = 'admin' and p.status = 'active';
  end if;
  -- the TA of the student's campus
  select c.papers_to_assistants into v_allow from public.campuses c where c.id = p_sub.campus_id;
  if coalesce(v_allow, false) then
    for r in select ac.assistant_id from public.assistant_campuses ac
             join public.profiles p on p.id = ac.assistant_id and p.status = 'active' and p.role = 'assistant' and p.can_review_papers
             where ac.campus_id = p_sub.campus_id loop
      insert into public.notifications (recipient_id, kind, title, body, link, ref) values (r.assistant_id, 'paper', v_t, p_sub.paper, '/#papers', p_sub.id);
    end loop;
  end if;
  if p_sub.mode = 'test' then perform private.test_alert_refresh(); end if;
end $$;

-- a paper leaves "to approve": clear its notifications, and recount tests for Sir
create or replace function public.submission_clear_alerts() returns trigger language plpgsql security definer set search_path to ''
as $$
begin
  if old.status in ('ai_done', 'pending_review') and new.status not in ('ai_done', 'pending_review') then
    delete from public.notifications where ref = new.id;
    if new.mode = 'test' then perform private.test_alert_refresh(); end if;
  end if;
  return null;
end $$;
revoke execute on function public.submission_clear_alerts() from public, anon, authenticated;
drop trigger if exists submissions_clear_alerts on public.submissions;
create trigger submissions_clear_alerts after update of status on public.submissions
  for each row when (old.status is distinct from new.status) execute function public.submission_clear_alerts();

-- old "Test to approve" notifications Sir already has: clear the ones whose test is done
delete from public.notifications n using public.profiles p
where n.recipient_id = p.id and p.role = 'admin' and n.kind = 'paper' and n.title like 'Test to approve: %';
select private.test_alert_refresh();

-- ---------------------------------------------------------------- TAs Sir lets train the checker
alter table public.profiles add column if not exists can_train_ai boolean not null default false;

select private.patch_fn('public.submission_learn()'::regprocedure,
  $f$v_counts := upper(coalesce(v_login, '')) = any (string_to_array(upper(replace(private.ai_setting('ai_learn_from', 'ADMIN'), ' ', '')), ','));$f$,
  $f$v_counts := upper(coalesce(v_login, '')) = any (string_to_array(upper(replace(private.ai_setting('ai_learn_from', 'ADMIN'), ' ', '')), ','))
    or exists (select 1 from public.profiles pr where pr.id = auth.uid() and pr.role = 'assistant' and pr.status = 'active' and pr.can_train_ai);$f$);

drop function if exists public.assistant_overview();
create function public.assistant_overview() returns table (
  assistant_id uuid, login_id text, full_name text, status text, can_review_papers boolean, can_train_ai boolean, campuses text[],
  open_queries bigint, handled_7d bigint, avg_response_hours numeric, attendance_marked_7d bigint, papers_reviewed_7d bigint,
  actions_7d bigint, last_seen_at timestamptz, tests_waiting bigint, corrections_30d bigint)
language sql stable security definer set search_path to ''
as $$
  select p.id, p.login_id, p.full_name, p.status, p.can_review_papers, p.can_train_ai,
    array(select c.name from public.assistant_campuses ac join public.campuses c on c.id = ac.campus_id where ac.assistant_id = p.id order by c.name),
    (select count(*) from public.queries q where q.assigned_to = p.id and q.status in ('new','contacted')),
    (select count(*) from public.queries q where q.handled_by = p.id and q.handled_at > now() - interval '7 days'),
    (select round(avg(extract(epoch from (q.handled_at - q.created_at)) / 3600)::numeric, 1) from public.queries q where q.handled_by = p.id and q.handled_at is not null),
    (select count(*) from public.attendance a where a.marked_by = p.id and a.marked_at > now() - interval '7 days'),
    (select count(*) from public.submissions s where s.reviewed_by = p.id and s.reviewed_at > now() - interval '7 days'),
    (select count(*) from public.activity_log l where l.actor_id = p.id and l.at > now() - interval '7 days'),
    p.last_seen_at,
    (select count(*) from public.submissions s join public.assistant_campuses ac on ac.campus_id = s.campus_id and ac.assistant_id = p.id
      where s.mode = 'test' and s.status in ('ai_done', 'pending_review') and not s.by_sir),
    (select count(*) from public.marking_corrections m where m.reviewer_id = p.id and m.changed and m.at > now() - interval '30 days')
  from public.profiles p
  where p.role = 'assistant' and private.is_admin()
  order by p.full_name
$$;
revoke execute on function public.assistant_overview() from public, anon;
grant execute on function public.assistant_overview() to authenticated;

-- Sir's switch, with a line in the activity log
create or replace function public.ta_set_train(p_ta uuid, p_on boolean) returns jsonb language plpgsql security definer set search_path to ''
as $$
declare v_name text;
begin
  if not private.is_admin() then return jsonb_build_object('ok', false, 'reason', 'not_allowed'); end if;
  update public.profiles set can_train_ai = coalesce(p_on, false) where id = p_ta and role = 'assistant' returning full_name into v_name;
  if v_name is null then return jsonb_build_object('ok', false, 'reason', 'ta'); end if;
  insert into public.activity_log (actor_id, actor_role, action, entity, entity_id, detail)
  values (auth.uid(), 'admin', case when p_on then 'ta.train_on' else 'ta.train_off' end, 'profile', p_ta::text, jsonb_build_object('ta', v_name));
  return jsonb_build_object('ok', true, 'on', coalesce(p_on, false));
end $$;
revoke execute on function public.ta_set_train(uuid, boolean) from public, anon;
grant execute on function public.ta_set_train(uuid, boolean) to authenticated;

-- ---------------------------------------------------------------- batch times
-- the edge function can send only part of the queue: 'practice' (practice answers, plus anything
-- being tried again) or 'retry' (only answers being tried again); none = everything waiting
drop function if exists private.ai_batch_kick(text);
create function private.ai_batch_kick(p_what text, p_only text default null) returns void language plpgsql security definer set search_path to ''
as $$
begin
  if to_regnamespace('net') is null then return; end if;
  execute 'select net.http_post(url := $1, body := $2, headers := $3, timeout_milliseconds := 5000)'
    using 'https://xgrqzlfmnkdosbaahkvn.supabase.co/functions/v1/ai-mark',
          jsonb_build_object('batch', p_what) || case when p_only is null then '{}'::jsonb else jsonb_build_object('only', p_only) end,
          jsonb_build_object('Content-Type', 'application/json', 'x-ai-secret', private.ai_setting('ai_hook_secret', ''));
end $$;
revoke execute on function private.ai_batch_kick(text, text) from public, anon, authenticated;

drop function if exists public.ai_batch_more();
create function public.ai_batch_more(p_only text default null) returns void language sql security definer set search_path to ''
as $$ select private.ai_batch_kick('send', case when p_only in ('practice', 'retry') then p_only end) $$;
revoke execute on function public.ai_batch_more(text) from public, anon, authenticated;
grant execute on function public.ai_batch_more(text) to service_role;

-- every 10 minutes: collect finished batches; send right away only answers being tried again,
-- or everything when Sir has switched batches off. At 12 am / 12 pm (p_main): send everything waiting.
create or replace function private.ai_batch_tick(p_evening boolean default false) returns void language plpgsql security definer set search_path to ''
as $$
begin
  if exists (select 1 from public.ai_batches where state = 'sent') then perform private.ai_batch_kick('poll'); end if;
  if not exists (select 1 from public.submissions where batch_state = 'queued' and status = 'marking') then return; end if;
  if p_evening or private.ai_setting('ai_test_batch', 'on') <> 'on' then
    perform private.ai_batch_kick('send');
  elsif exists (select 1 from public.submissions where batch_state = 'queued' and status = 'marking' and batch_tries > 0) then
    perform private.ai_batch_kick('send', 'retry');
  end if;
end $$;

-- every 3 hours between the test times: practice only
create or replace function private.ai_batch_practice() returns void language plpgsql security definer set search_path to ''
as $$
begin
  if exists (select 1 from public.submissions where batch_state = 'queued' and status = 'marking' and mode = 'practice') then
    perform private.ai_batch_kick('send', 'practice');
  end if;
end $$;
revoke execute on function private.ai_batch_practice() from public, anon, authenticated;

-- Karachi is UTC+5: 12 am = 19:00 UTC, 12 pm = 07:00 UTC; practice also at 3, 6, 9 am/pm
do $$
begin
  if exists (select 1 from cron.job where jobname = 'ai-batch-evening') then perform cron.unschedule('ai-batch-evening'); end if;
  if exists (select 1 from cron.job where jobname = 'ai-batch-tests') then perform cron.unschedule('ai-batch-tests'); end if;
  if exists (select 1 from cron.job where jobname = 'ai-batch-practice') then perform cron.unschedule('ai-batch-practice'); end if;
  perform cron.schedule('ai-batch-tests', '0 7,19 * * *', 'select private.ai_batch_tick(true)');
  perform cron.schedule('ai-batch-practice', '0 1,4,10,13,16,22 * * *', 'select private.ai_batch_practice()');
end $$;

-- when the next batches go, for the student and admin pages
create or replace function public.ai_batch_times() returns jsonb language sql stable security definer set search_path to ''
as $$
  with k as (select (now() at time zone 'Asia/Karachi') t)
  select jsonb_build_object(
    'practice', (select (date_trunc('hour', t) + make_interval(hours => 3 - extract(hour from t)::int % 3)) at time zone 'Asia/Karachi' from k),
    'test', (select (date_trunc('hour', t) + make_interval(hours => 12 - extract(hour from t)::int % 12)) at time zone 'Asia/Karachi' from k))
$$;
revoke execute on function public.ai_batch_times() from public, anon;
grant execute on function public.ai_batch_times() to authenticated;
