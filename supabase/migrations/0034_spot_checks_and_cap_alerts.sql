-- =====================================================================================
-- 0034 · random spot checks of AI practice marks · warnings as the month's AI bill fills up
--
--   * Practice answers go straight to students. A random share of them (setting ai_spot_rate, 10% by
--     default) is also put in front of Sir as a "spot check". He agrees, or gives his own mark: the
--     student's mark changes and they're told. The results show how far the AI can be trusted.
--   * Every hour the month's AI bill is compared with Sir's budget; at 50%, 80% and 100% he gets one
--     notification each (once a month per level).
-- =====================================================================================
alter table public.submissions add column if not exists spot_state text check (spot_state is null or spot_state in ('pending', 'agreed', 'changed'));
alter table public.submissions add column if not exists spot_marks numeric;
alter table public.submissions add column if not exists spot_at timestamptz;
create index if not exists submissions_spot on public.submissions (spot_state) where spot_state = 'pending';
insert into private.settings values ('ai_spot_rate', '10') on conflict (key) do nothing;

create or replace function public.submission_spot() returns trigger language plpgsql security definer set search_path to ''
as $$
begin
  if new.status = 'approved' and old.status = 'marking' and new.mode = 'practice' and new.reviewed_by is null and not new.by_sir
     and new.spot_state is null and random() * 100 < greatest(0, least(100, private.ai_setting('ai_spot_rate', '10')::numeric)) then
    new.spot_state := 'pending';
  end if;
  if auth.uid() is not null and coalesce(current_setting('xa.spot', true), '') <> '1' and tg_op = 'UPDATE' then
    new.spot_state := old.spot_state; new.spot_marks := old.spot_marks; new.spot_at := old.spot_at;
  end if;
  return new;
end $$;
create trigger submissions_zspot before update on public.submissions for each row execute function public.submission_spot();

create or replace function public.spot_review(p_id uuid, p_marks numeric default null, p_note text default null) returns jsonb language plpgsql security definer set search_path to ''
as $$
declare s record; v_changed boolean; v_max numeric; v_note text := nullif(btrim(left(coalesce(p_note, ''), 1000)), '');
begin
  if not private.is_admin() then return jsonb_build_object('ok', false, 'reason', 'not_allowed'); end if;
  select * into s from public.submissions where id = p_id;
  if s is null or s.spot_state is distinct from 'pending' then return jsonb_build_object('ok', false, 'reason', 'done'); end if;
  v_max := coalesce(s.max_marks, s.ai_max);
  if p_marks is not null and (p_marks < 0 or p_marks > v_max) then return jsonb_build_object('ok', false, 'reason', 'marks'); end if;
  v_changed := p_marks is not null and p_marks <> s.final_marks;
  perform set_config('xa.spot', '1', true);
  update public.submissions set spot_state = case when v_changed then 'changed' else 'agreed' end, spot_marks = coalesce(p_marks, s.final_marks), spot_at = now(),
    final_marks = case when v_changed then p_marks else final_marks end, teacher_comment = coalesce(v_note, teacher_comment)
  where id = p_id;
  perform set_config('xa.spot', '', true);
  if v_changed or v_note is not null then
    perform public.notify(s.student_id, 'paper', 'Sir Fazil checked your practice answer',
      s.paper || ': ' || coalesce(p_marks, s.final_marks) || '/' || v_max || case when v_changed then ' (the AI gave ' || s.final_marks || ')' else '' end || coalesce('. ' || v_note, ''), '/ai-checker#mine');
  end if;
  insert into public.activity_log (actor_id, actor_role, action, entity, entity_id, detail)
  values (auth.uid(), 'admin', 'paper.spot', 'submission', p_id::text, jsonb_build_object('ai', s.final_marks, 'sir', coalesce(p_marks, s.final_marks)));
  return jsonb_build_object('ok', true, 'changed', v_changed);
end $$;

create or replace function public.spot_stats() returns jsonb language sql stable security definer set search_path to ''
as $$
  select case when not private.is_admin() then jsonb_build_object('ok', false) else jsonb_build_object('ok', true,
    'rate', private.ai_setting('ai_spot_rate', '10')::numeric,
    'pending', (select count(*) from public.submissions where spot_state = 'pending'),
    'done', count(*), 'agreed', count(*) filter (where spot_state = 'agreed'),
    'within1', count(*) filter (where abs(spot_marks - coalesce(ai_marks, spot_marks)) <= 1),
    'avg_diff', round(avg(abs(spot_marks - coalesce(ai_marks, spot_marks))), 2),
    'ai_higher', count(*) filter (where ai_marks > spot_marks), 'ai_lower', count(*) filter (where ai_marks < spot_marks)) end
  from public.submissions where spot_state in ('agreed', 'changed') and spot_at > now() - interval '90 days'
$$;

create or replace function public.spot_rate_set(p_rate int) returns jsonb language plpgsql security definer set search_path to ''
as $$
begin
  if not private.is_admin() then return jsonb_build_object('ok', false, 'reason', 'not_allowed'); end if;
  if p_rate not between 0 and 50 then return jsonb_build_object('ok', false, 'reason', 'rate'); end if;
  insert into private.settings values ('ai_spot_rate', p_rate::text) on conflict (key) do update set value = excluded.value;
  return public.spot_stats();
end $$;

revoke execute on function public.spot_review(uuid, numeric, text), public.spot_stats(), public.spot_rate_set(int) from public, anon;
grant execute on function public.spot_review(uuid, numeric, text), public.spot_stats(), public.spot_rate_set(int) to authenticated;

-- ------------------------------------------------------------------ the month's AI bill: 50% / 80% / 100% warnings
create or replace function private.ai_cap_watch() returns void language plpgsql security definer set search_path to ''
as $$
declare b numeric := private.ai_setting('ai_budget_rs', '0')::numeric; c numeric; pct numeric; lvl int; m text := to_char(private.ai_month_key(), 'YYYY-MM');
        was text := private.ai_setting('ai_cap_warned', ''); was_lvl int := 0;
begin
  if b <= 0 then return; end if;
  c := private.ai_month_cost(); pct := c / b * 100;
  lvl := case when pct >= 100 then 100 when pct >= 80 then 80 when pct >= 50 then 50 else 0 end;
  if split_part(was, ':', 1) = m then was_lvl := coalesce(nullif(split_part(was, ':', 2), '')::int, 0); end if;
  if lvl = 0 or lvl <= was_lvl then return; end if;
  insert into private.settings values ('ai_cap_warned', m || ':' || lvl) on conflict (key) do update set value = excluded.value;
  perform public.notify_admins('ai', case when lvl = 100 then 'AI budget used up' else 'AI budget ' || lvl || '% used' end,
    'Rs ' || round(c) || ' of Rs ' || round(b) || ' this month' || case when lvl = 100
      then '. New tests are refused and practice answers come to you to mark until the 1st, or until you raise the budget.'
      else ' (' || to_char(now() at time zone 'Asia/Karachi', 'DD Mon') || '). You can raise or lower it under Analytics, AI checking.' end, '/#insights');
end $$;
select cron.schedule('ai-cap-watch', '17 * * * *', 'select private.ai_cap_watch()');
revoke execute on function public.submission_spot() from public, anon, authenticated;
