-- =====================================================================================
-- 0019 · every answer is checked by the low-cost model; Sir can recheck a paper with the
-- stronger model, paid from HIS recheck total, never from the student's allowance.
--
--   ai_usage.kind        'check' (the student's, counts toward their Rs budget) | 'recheck' (Sir's)
--   submissions.ai_first the first (low-cost) result, kept when Sir rechecks, so he can compare
--   submissions.recheck_state  running | done | failed     (status itself doesn't change)
--   public.ai_recheck(id)      Sir only: starts a recheck (refused if the monthly budget is used up)
-- =====================================================================================
alter table public.ai_usage add column if not exists kind text not null default 'check';
alter table public.ai_usage drop constraint if exists ai_usage_kind_check;
alter table public.ai_usage add constraint ai_usage_kind_check check (kind in ('check', 'recheck'));

alter table public.submissions add column if not exists ai_first jsonb;
alter table public.submissions add column if not exists recheck_state text;
alter table public.submissions add column if not exists recheck_at timestamptz;
alter table public.submissions add column if not exists recheck_cost_rs numeric;
alter table public.submissions drop constraint if exists submissions_recheck_state_check;
alter table public.submissions add constraint submissions_recheck_state_check check (recheck_state is null or recheck_state in ('running', 'done', 'failed'));

-- a student's Rs allowance counts only their own checks, never Sir's rechecks
create or replace function private.ai_student_spent(p_student uuid)
returns numeric language sql stable security definer set search_path = '' as $$
  select coalesce(sum(cost_rs), 0) from public.ai_usage
  where student_id = p_student and kind = 'check' and at >= private.ai_month_start()
$$;
create or replace function private.ai_recheck_cost()
returns numeric language sql stable security definer set search_path = '' as $$
  select coalesce(sum(cost_rs), 0) from public.ai_usage where kind = 'recheck' and at >= private.ai_month_start()
$$;

-- Sir's AI card: rechecks shown on their own line
do $$
declare d text := pg_get_functiondef('public.ai_admin'::regproc);
begin
  if position('''recheck_rs''' in d) = 0 then
    d := replace(d, '''checks'', (select count(*) from public.ai_usage where at >= m0 and ok and not pending),',
      '''checks'', (select count(*) from public.ai_usage where at >= m0 and ok and not pending and kind = ''check''),
    ''rechecks'', (select count(*) from public.ai_usage where at >= m0 and ok and not pending and kind = ''recheck''),
    ''recheck_rs'', private.ai_recheck_cost(),');
    execute d;
  end if;
end $$;

-- the panel can't fake a recheck (only ai_recheck and the marking function set these)
create or replace function public.submission_guard()
returns trigger language plpgsql security definer set search_path = '' as $$
declare v_budget numeric;
begin
  if tg_op = 'INSERT' then
    select s.campus_id, s.syllabus into new.campus_id, new.syllabus from public.students s where s.id = new.student_id;
    new.final_marks := null; new.reviewed_by := null; new.reviewed_at := null; new.created_at := now();
    new.paper := left(new.paper, 160);
    new.ai_marks := null; new.ai_max := null; new.ai_feedback := null; new.ai_model_answer := null;
    new.ai_model := null; new.ai_cost_rs := null; new.ai_counted := false; new.teacher_comment := null;
    new.returned_reason := null; new.ai_first := null; new.recheck_state := null; new.recheck_at := null; new.recheck_cost_rs := null;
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
    if private.ai_setting('ai_marking', 'off') = 'on' then
      perform private.ai_sweep();
      v_budget := private.ai_setting('ai_budget_rs', '0')::numeric;
      if private.ai_used(new.student_id) >= private.ai_limit_for(new.student_id) then
        raise exception 'ai_limit' using errcode = 'P0001',
          hint = 'You have used all ' || private.ai_limit_for(new.student_id) || ' AI checks this month.';
      elsif (v_budget > 0 and private.ai_month_cost() >= v_budget)
         or private.ai_student_spent(new.student_id) >= private.ai_student_budget(new.student_id) - 1 then
        null;
      else
        new.status := 'marking'; new.ai_counted := true;
      end if;
    end if;
  else
    new.student_id := old.student_id; new.campus_id := old.campus_id; new.created_at := old.created_at;
    new.question := old.question; new.question_in_pages := old.question_in_pages; new.task := old.task;
    -- people (the panel) can't change what the AI system owns; the database's own jobs can ('xa.system')
    if auth.uid() is not null and coalesce(current_setting('xa.system', true), '') <> '1' then
      new.ai_counted := old.ai_counted; new.ai_cost_rs := old.ai_cost_rs; new.ai_model := old.ai_model;
      new.ai_first := old.ai_first; new.recheck_cost_rs := old.recheck_cost_rs;
      new.recheck_state := old.recheck_state; new.recheck_at := old.recheck_at;
      if new.status = 'incomplete' and old.status <> 'incomplete' then new.status := old.status; end if;
    end if;
    if new.status in ('approved','returned') and old.status not in ('approved','returned') then
      new.reviewed_by := auth.uid(); new.reviewed_at := now();
    end if;
  end if;
  return new;
end $$;

-- Sir: recheck one paper with the stronger model
create or replace function public.ai_recheck(p_sub uuid)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare s public.submissions; v_cap numeric := private.ai_setting('ai_budget_rs', '0')::numeric;
begin
  if not private.is_admin() then return jsonb_build_object('ok', false, 'reason', 'not_allowed'); end if;
  select * into s from public.submissions where id = p_sub for update;
  if s.id is null or s.status not in ('ai_done', 'pending_review') then return jsonb_build_object('ok', false, 'reason', 'not_open'); end if;
  if s.recheck_state = 'running' and s.recheck_at > now() - interval '12 minutes' then return jsonb_build_object('ok', false, 'reason', 'running'); end if;
  if v_cap > 0 and private.ai_month_cost() + 15 > v_cap then return jsonb_build_object('ok', false, 'reason', 'budget'); end if;
  if to_regnamespace('net') is null then return jsonb_build_object('ok', false, 'reason', 'no_net'); end if;
  perform set_config('xa.system', '1', true);
  update public.submissions set recheck_state = 'running', recheck_at = now() where id = p_sub;
  perform set_config('xa.system', '', true);
  execute 'select net.http_post(url := $1, body := $2, headers := $3, timeout_milliseconds := 5000)'
    using 'https://xgrqzlfmnkdosbaahkvn.supabase.co/functions/v1/ai-mark',
          jsonb_build_object('id', p_sub, 'recheck', true),
          jsonb_build_object('Content-Type', 'application/json', 'x-ai-secret', private.ai_setting('ai_hook_secret', ''));
  insert into public.activity_log (actor_id, actor_role, action, entity, entity_id, detail)
  values (auth.uid(), 'admin', 'paper.recheck', 'submission', p_sub::text, jsonb_build_object('mode', s.mode));
  return jsonb_build_object('ok', true);
end $$;
revoke execute on function public.ai_recheck(uuid) from public, anon;
grant execute on function public.ai_recheck(uuid) to authenticated;

-- stuck answers AND stuck rechecks
create or replace function private.ai_sweep()
returns void language plpgsql security definer set search_path = '' as $$
begin
  perform set_config('xa.system', '1', true);   -- so a refund made during a student's own insert isn't undone
  update public.ai_usage u set pending = false, ok = false, note = 'timed out'
  where u.pending and u.at < now() - interval '12 minutes';
  update public.submissions s set status = 'pending_review', ai_counted = false
  where s.status = 'marking' and s.created_at < now() - interval '12 minutes';
  update public.submissions s set recheck_state = 'failed'
  where s.recheck_state = 'running' and s.recheck_at < now() - interval '12 minutes';
  perform set_config('xa.system', '', true);
end $$;
revoke execute on function private.ai_sweep() from public, anon, authenticated;
