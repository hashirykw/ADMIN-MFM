-- =====================================================================================
-- 0056 · The checker knows whether tests are batched; a scheduled class release can't land in the past
-- Written back on 26 Nov 2026 from the live database, where this was applied without being saved in the
-- repo (found with supabase/checks/live_vs_repo.sql). Copied exactly from live; already applied there,
-- and running it again changes nothing.
--   ai_config      tells the ai-mark function whether the half-price test batch is on (test_batch), which
--                  it already reads to decide what to send straight away
--   class_release  "release now" on a class that had a later time set releases it now, not at that later time
-- =====================================================================================

CREATE OR REPLACE FUNCTION public.ai_config()
 RETURNS jsonb
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
  select jsonb_build_object('secret', private.ai_setting('ai_hook_secret', ''),
    'precise', private.ai_setting('ai_model_test', 'careful') = 'careful',
    'direct', private.ai_setting('ai_direct', 'off') = 'on',
    'model_practice', private.ai_setting('ai_model_practice', 'careful'),
    'model_test', private.ai_setting('ai_model_test', 'careful'),
    'test_batch', private.ai_setting('ai_test_batch', 'on') = 'on',
    'guides', coalesce((select jsonb_object_agg(substr(key, 7), value) from private.settings where key like 'guide\_%' and nullif(btrim(value), '') is not null), '{}'::jsonb))
$function$;

CREATE OR REPLACE FUNCTION public.class_release(p_group uuid, p_at timestamp with time zone DEFAULT NULL::timestamp with time zone, p_cancel boolean DEFAULT false)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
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
  update public.class_groups set released_at = coalesce(released_at, now()), release_at = least(coalesce(release_at, now()), now()) where id = p_group;
  insert into public.activity_log (actor_id, actor_role, action, entity, entity_id, detail)
  values (auth.uid(), case when private.is_admin() then 'admin' else 'assistant' end, 'class.release', 'class_group', p_group::text, jsonb_build_object('n', n));
  return jsonb_build_object('ok', true, 'n', n, 'waiting', v_wait);
end $function$;
