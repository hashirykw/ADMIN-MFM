-- 0086 · rechecks with either model, assistants' recheck permission, and references after more than 3 papers
--
-- 1. A recheck can use the standard AI (Claude Haiku, cheap) or the premium AI (Claude Sonnet).
--    paper_recheck_batch(p_sub, p_model) books it in the hourly half-price batch; ai-mark already marks a
--    by_sir paper with the model in sir_want, so the checker itself doesn't change.
-- 2. Sir Fazil decides what his assistants may use: no rechecks, the standard AI only, or both.
--    Sir himself can always use both. Setting key: ta_recheck = none | standard | both (default both).
-- 3. A correction Sir (or an assistant) makes the same way on MORE THAN 3 papers (4+) becomes a reference:
--    an active marking rule that every later check gets, the standard AI included.

insert into private.settings values ('ta_recheck', 'both') on conflict (key) do nothing;

-- what assistants may recheck with (Sir and his assistants can read it; only Sir can change it)
create or replace function public.ta_recheck_get()
returns jsonb language sql stable security definer set search_path = '' as $$
  select case when private.is_admin() or private.is_assistant()
    then jsonb_build_object('ok', true, 'mode', private.ai_setting('ta_recheck', 'both'), 'admin', private.is_admin())
    else jsonb_build_object('ok', false, 'reason', 'not_allowed') end
$$;

create or replace function public.ta_recheck_set(p_mode text)
returns jsonb language plpgsql security definer set search_path = '' as $$
begin
  if not private.is_admin() then return jsonb_build_object('ok', false, 'reason', 'not_allowed'); end if;
  if p_mode not in ('none', 'standard', 'both') then return jsonb_build_object('ok', false, 'reason', 'bad_mode'); end if;
  insert into private.settings values ('ta_recheck', p_mode) on conflict (key) do update set value = excluded.value;
  insert into public.activity_log (actor_id, actor_role, action, entity, detail)
  values (auth.uid(), 'admin', 'ai.ta_recheck', 'settings', jsonb_build_object('mode', p_mode));
  return jsonb_build_object('ok', true, 'mode', p_mode);
end $$;

-- a recheck with the model asked for ('standard' = Haiku, 'careful' = Sonnet)
drop function if exists public.paper_recheck_batch(uuid);
create or replace function public.paper_recheck_batch(p_sub uuid, p_model text default 'careful')
returns jsonb language plpgsql security definer set search_path = '' as $$
declare s public.submissions; v_cap numeric := private.ai_setting('ai_budget_rs', '0')::numeric; v_next timestamptz := private.ta_batch_next();
        v_admin boolean := private.is_admin(); v_ta text := private.ai_setting('ta_recheck', 'both');
        v_model text := case when p_model = 'standard' then 'standard' else 'careful' end;
begin
  if not (v_admin or private.is_assistant()) then return jsonb_build_object('ok', false, 'reason', 'not_allowed'); end if;
  if not v_admin and (v_ta = 'none' or (v_ta = 'standard' and v_model <> 'standard')) then
    return jsonb_build_object('ok', false, 'reason', 'model_not_allowed', 'mode', v_ta);
  end if;
  select * into s from public.submissions where id = p_sub;
  if s.id is null then return jsonb_build_object('ok', false, 'reason', 'gone'); end if;
  if not (v_admin or private.can_review_campus(s.campus_id) or s.assigned_to = auth.uid()) then return jsonb_build_object('ok', false, 'reason', 'not_allowed'); end if;
  if s.status not in ('ai_done', 'pending_review') then return jsonb_build_object('ok', false, 'reason', 'not_open'); end if;
  if s.recheck_state = 'running' or s.batch_state is not null then return jsonb_build_object('ok', false, 'reason', 'running'); end if;
  if v_cap > 0 and private.ai_month_cost() + (case when v_model = 'standard' then 2 else 10 end) > v_cap then return jsonb_build_object('ok', false, 'reason', 'budget'); end if;
  perform set_config('xa.system', '1', true);
  update public.submissions set
    ai_first = coalesce(ai_first, jsonb_build_object('marks', ai_marks, 'max', ai_max, 'feedback', ai_feedback, 'model_answer', ai_model_answer, 'model', ai_model, 'cost_rs', ai_cost_rs)),
    recheck_was_sir = by_sir, by_sir = true, sir_want = v_model, want_best = false,
    status = 'marking', batch_state = 'ta', batch_tries = 0,
    recheck_by = auth.uid(), recheck_req_at = now(), recheck_done_at = null
  where id = p_sub;
  perform set_config('xa.system', '', true);
  insert into public.activity_log (actor_id, actor_role, action, entity, entity_id, detail)
  values (auth.uid(), case when v_admin then 'admin' else 'assistant' end, 'paper.recheck_batch', 'submission', p_sub::text,
          jsonb_build_object('next', v_next, 'model', v_model));
  return jsonb_build_object('ok', true, 'next', v_next, 'ready_by', v_next + interval '1 hour', 'model', v_model);
end $$;

-- references: the same correction on more than 3 papers (4+), and not contradicted by Sir elsewhere
create or replace function private.marking_rules_refresh(p_group text)
returns void language plpgsql security definer set search_path = '' as $$
begin
  insert into public.marking_rules (task_group, tag, rule_text, evidence, students, against, last_evidence_at)
  select p_group, g.tag, g.hint, g.ev, g.st, coalesce(o.ev, 0), g.last_at
  from private.marking_tag_counts(p_group) g left join private.marking_tag_counts(p_group) o on o.tag = private.tag_opposite(g.tag)
  where g.ev >= 3 and coalesce(o.ev, 0) * 5 <= g.ev and g.hint is not null
  on conflict (task_group, tag) do nothing;
  update public.marking_rules r
     set evidence = coalesce(g.ev, 0), students = coalesce(g.st, 0), against = coalesce(o.ev, 0),
         last_evidence_at = coalesce(g.last_at, r.last_evidence_at)
    from public.marking_rules r2
    left join private.marking_tag_counts(p_group) g on g.tag = r2.tag
    left join private.marking_tag_counts(p_group) o on o.tag = private.tag_opposite(r2.tag)
   where r.id = r2.id and r.task_group = p_group;
  update public.marking_rules
     set active = mode = 'on' or (mode = 'auto' and evidence >= 4 and against * 5 <= evidence),
         activated_at = case when not active and (mode = 'on' or (mode = 'auto' and evidence >= 4 and against * 5 <= evidence)) then now() else activated_at end
   where task_group = p_group;
end $$;

revoke execute on function public.ta_recheck_get(), public.ta_recheck_set(text), public.paper_recheck_batch(uuid, text) from public, anon;
grant execute on function public.ta_recheck_get(), public.ta_recheck_set(text), public.paper_recheck_batch(uuid, text) to authenticated;
