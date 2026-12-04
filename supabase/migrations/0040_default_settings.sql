-- Sir Fazil's approved default settings (13 Nov 2026). The big change: practice answers also go to the
-- half-price 9 pm batch, always, so a student's month costs about Rs 30 instead of about Rs 51-60.
-- The defaults are stored, and ai_defaults_restore() puts every AI setting back to them in one go.
insert into private.settings values ('ai_practice_batch', 'always') on conflict (key) do update set value = excluded.value;
insert into private.settings values ('ai_defaults', '{
  "ai_marking": "on", "ai_budget_rs": "2500", "ai_limit_default": "5", "ai_test_limit": "1",
  "ai_model_practice": "careful", "ai_model_test": "careful", "ai_test_batch": "on", "ai_practice_batch": "always",
  "ai_hold": "off", "ai_direct": "off", "ai_precise": "off", "ai_spot_rate": "5", "ai_student_rs": "75",
  "ai_unchecked_tests": "1", "report_on": "on", "report_weeks": "4"}')
on conflict (key) do update set value = excluded.value;
select private.patch_fn('private.practice_batch_now()'::regprocedure,
  $$case private.ai_setting('ai_practice_batch', 'half')$$, $$case private.ai_setting('ai_practice_batch', 'always')$$);

create or replace function public.ai_defaults_restore()
returns jsonb language plpgsql security definer set search_path = '' as $$
declare d jsonb; k text; v text;
begin
  if not private.is_admin() then return jsonb_build_object('ok', false, 'reason', 'not_allowed'); end if;
  d := private.ai_setting('ai_defaults', '{}')::jsonb;
  for k, v in select key, value from jsonb_each_text(d) loop
    insert into private.settings values (k, v) on conflict (key) do update set value = excluded.value;
  end loop;
  insert into public.activity_log (actor_id, actor_role, action, entity, detail) values (auth.uid(), 'admin', 'ai.defaults_restore', 'settings', d);
  return jsonb_build_object('ok', true, 'defaults', d);
end $$;
revoke all on function public.ai_defaults_restore() from public, anon;
grant execute on function public.ai_defaults_restore() to authenticated;

create or replace function public.ai_defaults_get()
returns jsonb language plpgsql stable security definer set search_path = '' as $$
declare d jsonb; diff int := 0; k text; v text;
begin
  if not private.is_admin() then return jsonb_build_object('ok', false, 'reason', 'not_allowed'); end if;
  d := private.ai_setting('ai_defaults', '{}')::jsonb;
  for k, v in select key, value from jsonb_each_text(d) loop
    if private.ai_setting(k, '') is distinct from v then diff := diff + 1; end if;
  end loop;
  return jsonb_build_object('ok', true, 'defaults', d, 'changed', diff);
end $$;
revoke all on function public.ai_defaults_get() from public, anon;
grant execute on function public.ai_defaults_get() to authenticated;
