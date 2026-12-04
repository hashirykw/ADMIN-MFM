-- =====================================================================================
-- 0027 · the AI checker learns from Sir's own corrections
--
--   1. Whenever the AI writes marks (a check or a recheck), its exact version is kept in
--      submissions.ai_original, so later edits by Sir can be compared with what the AI said.
--   2. When a paper the AI marked is approved by a person, one row goes into marking_corrections:
--      the AI's marks and review against the approved ones (changed or not, so the monthly
--      "marks changed per paper" figure is honest). Only reviewers listed in the setting
--      ai_learn_from (login IDs, default Sir's ADMIN) count towards learning.
--   3. A changed paper is sent to ai-mark ({learn: id}); a small, cheap step sorts each change
--      into a fixed kind (tag) and writes one general sentence about it.
--   4. A kind of change becomes a RULE only when Sir made it in 4 or more tests, from 3 or more
--      different students, in the last 90 days, and almost never the other way (at most 1 in 5).
--      Rules switch on by themselves; Sir can turn any of them off (or on) and reword it.
--      Active rules are added to the checker's instructions for that kind of task.
-- =====================================================================================

alter table public.submissions add column if not exists ai_original jsonb;
alter table public.submissions add column if not exists sir_why text;

alter table public.ai_usage drop constraint if exists ai_usage_kind_check;
alter table public.ai_usage add constraint ai_usage_kind_check check (kind in ('check', 'recheck', 'learn', 'calibrate'));

create table if not exists public.marking_corrections (
  id bigint generated always as identity primary key,
  submission_id uuid references public.submissions(id) on delete set null,
  student_id uuid references public.students(id) on delete set null,
  reviewer_id uuid,
  task text, task_group text not null, syllabus text, mode text,
  ai_model text, ai_marks numeric, ai_max numeric, sir_marks numeric, max_marks numeric, mark_diff numeric,
  ai_review jsonb, sir_review jsonb, sir_why text,
  changed boolean not null default false,
  counts boolean not null default true,
  tags jsonb,
  learn_state text not null default 'none' check (learn_state in ('none', 'waiting', 'done', 'failed')),
  at timestamptz not null default now()
);
create index if not exists marking_corrections_group on public.marking_corrections (task_group, at desc);

create table if not exists public.marking_rules (
  id bigint generated always as identity primary key,
  task_group text not null, tag text not null,
  rule_text text not null, edited boolean not null default false,
  evidence int not null default 0, students int not null default 0, against int not null default 0,
  mode text not null default 'auto' check (mode in ('auto', 'on', 'off')),
  active boolean not null default false,
  activated_at timestamptz, last_evidence_at timestamptz,
  created_at timestamptz not null default now(),
  unique (task_group, tag)
);

alter table public.marking_corrections enable row level security;
alter table public.marking_rules enable row level security;
create policy mc_admin_read on public.marking_corrections for select to authenticated using (private.is_admin());
create policy mr_admin_read on public.marking_rules for select to authenticated using (private.is_admin());
revoke insert, update, delete on public.marking_corrections, public.marking_rules from anon, authenticated;

-- the same grouping the checker uses (ai-mark TASK_OF)
create or replace function private.task_group(p_task text, p_paper text) returns text
language sql immutable set search_path = '' as $$
  select case
    when p_task in ('narrative', 'descriptive', 'argumentative') then 'composition'
    when p_task in ('directed', 'esl', 'extended') then 'directed'
    when p_task = 'summary' then 'summary'
    when p_task = 'short' then 'short'
    when p_task in ('effects', 'other') then 'writing'
    when lower(coalesce(p_paper, '')) ~ 'short|response|question|comprehension' then 'short'
    when lower(coalesce(p_paper, '')) ~ 'summary' then 'summary'
    when lower(coalesce(p_paper, '')) ~ 'directed|letter|speech|article|report' then 'directed'
    when lower(coalesce(p_paper, '')) ~ 'composition|narrative|descriptive|argumentative|essay|story' then 'composition'
    else 'writing' end
$$;

-- what a review says, without the bits that don't matter for comparing
create or replace function private.review_core(p_fb jsonb, p_model_answer text) returns jsonb
language sql immutable set search_path = '' as $$
  select jsonb_build_object(
    'summary', btrim(coalesce(p_fb->>'summary', '')),
    'points', coalesce((select jsonb_agg(jsonb_build_object('kind', x->>'kind', 'title', btrim(coalesce(x->>'title', '')), 'comment', btrim(coalesce(x->>'comment', ''))))
                        from jsonb_array_elements(case when jsonb_typeof(p_fb->'points') = 'array' then p_fb->'points' else '[]'::jsonb end) x), '[]'::jsonb),
    'next_steps', coalesce(p_fb->'next_steps', '[]'::jsonb),
    'model_answer', btrim(coalesce(p_model_answer, '')))
$$;

-- 1. keep the AI's own version every time the AI (not a person) writes the marks
create or replace function public.submission_snapshot() returns trigger
language plpgsql security definer set search_path = '' as $$
begin
  if tg_op = 'INSERT' then new.ai_original := null; new.sir_why := null; return new; end if;
  if auth.uid() is not null and coalesce(current_setting('xa.system', true), '') <> '1' then
    new.ai_original := old.ai_original;                       -- people can't change the AI's record
    new.sir_why := nullif(btrim(left(new.sir_why, 400)), '');
  elsif new.ai_feedback is not null and (new.ai_feedback is distinct from old.ai_feedback or new.ai_marks is distinct from old.ai_marks)
        and not coalesce((new.ai_feedback->>'edited_by_teacher')::boolean, false) then
    new.ai_original := jsonb_build_object('marks', new.ai_marks, 'max', new.ai_max, 'model', new.ai_model,
      'feedback', new.ai_feedback, 'model_answer', new.ai_model_answer, 'at', now());
  end if;
  return new;
end $$;
drop trigger if exists submissions_snap on public.submissions;
create trigger submissions_snap before insert or update on public.submissions for each row execute function public.submission_snapshot();

-- 2. one row per paper a person approves after the AI marked it
create or replace function public.submission_learn() returns trigger
language plpgsql security definer set search_path = '' as $$
declare v_id bigint; v_login text; v_counts boolean; v_ai numeric; v_aimax numeric; v_max numeric; v_diff numeric; v_changed boolean;
begin
  if not (new.status = 'approved' and old.status in ('ai_done', 'pending_review') and auth.uid() is not null and new.ai_original is not null) then return null; end if;
  select login_id into v_login from public.profiles where id = auth.uid();
  v_counts := upper(coalesce(v_login, '')) = any (string_to_array(upper(replace(private.ai_setting('ai_learn_from', 'ADMIN'), ' ', '')), ','));
  v_ai := (new.ai_original->>'marks')::numeric; v_aimax := nullif((new.ai_original->>'max')::numeric, 0);
  v_max := coalesce(new.max_marks, new.ai_max, v_aimax);
  v_diff := case when new.final_marks is null or v_ai is null then null
                 else round((new.final_marks - v_ai * coalesce(v_max / v_aimax, 1)) * 2) / 2 end;
  v_changed := coalesce(v_diff, 0) <> 0 or new.sir_why is not null
    or private.review_core(new.ai_original->'feedback', new.ai_original->>'model_answer') is distinct from private.review_core(new.ai_feedback, new.ai_model_answer);
  insert into public.marking_corrections (submission_id, student_id, reviewer_id, task, task_group, syllabus, mode, ai_model,
    ai_marks, ai_max, sir_marks, max_marks, mark_diff, ai_review, sir_review, sir_why, changed, counts, learn_state)
  values (new.id, new.student_id, auth.uid(), new.task, private.task_group(new.task, new.paper), new.syllabus, new.mode, new.ai_original->>'model',
    v_ai, v_aimax, new.final_marks, v_max, v_diff,
    private.review_core(new.ai_original->'feedback', new.ai_original->>'model_answer') || jsonb_build_object('band', new.ai_original->'feedback'->'band',
      'content_marks', new.ai_original->'feedback'->'content_marks', 'language_marks', new.ai_original->'feedback'->'language_marks'),
    private.review_core(new.ai_feedback, new.ai_model_answer) || jsonb_build_object('teacher_comment', new.teacher_comment),
    new.sir_why, v_changed, v_counts, case when v_changed and v_counts then 'waiting' else 'none' end)
  returning id into v_id;
  if v_changed and v_counts and to_regnamespace('net') is not null then
    execute 'select net.http_post(url := $1, body := $2, headers := $3, timeout_milliseconds := 5000)'
      using 'https://xgrqzlfmnkdosbaahkvn.supabase.co/functions/v1/ai-mark',
            jsonb_build_object('learn', v_id),
            jsonb_build_object('Content-Type', 'application/json', 'x-ai-secret', private.ai_setting('ai_hook_secret', ''));
  end if;
  return null;
end $$;
drop trigger if exists submissions_learn on public.submissions;
create trigger submissions_learn after update of status on public.submissions for each row execute function public.submission_learn();

-- 4. rules: counted again whenever a new correction is sorted or Sir changes a rule
create or replace function private.tag_opposite(p_tag text) returns text
language sql immutable set search_path = '' as $$
  select case p_tag
    when 'marks_too_high' then 'marks_too_low' when 'marks_too_low' then 'marks_too_high'
    when 'content_too_high' then 'content_too_low' when 'content_too_low' then 'content_too_high'
    when 'language_too_high' then 'language_too_low' when 'language_too_low' then 'language_too_high'
    when 'missed_errors' then 'invented_errors' when 'invented_errors' then 'missed_errors'
    when 'feedback_too_harsh' then 'feedback_too_soft' when 'feedback_too_soft' then 'feedback_too_harsh'
    else null end
$$;

create or replace function private.marking_rules_refresh(p_group text) returns void
language plpgsql security definer set search_path = '' as $$
begin
  -- the counts for every kind of change in this group, over the last 90 days
  create temporary table if not exists _g (tag text primary key, ev int, st int, last_at timestamptz, hint text) on commit drop;
  delete from pg_temp._g;
  insert into pg_temp._g
  select x->>'tag', count(distinct c.submission_id), count(distinct c.student_id), max(c.at),
         (array_agg(nullif(btrim(x->>'rule'), '') order by c.at desc) filter (where nullif(btrim(x->>'rule'), '') is not null))[1]
  from public.marking_corrections c, jsonb_array_elements(coalesce(c.tags, '[]'::jsonb)) x
  where c.counts and c.task_group = p_group and c.at > now() - interval '90 days' and coalesce(x->>'tag', 'other') <> 'other'
  group by x->>'tag';

  -- a new rule only once the threshold is met
  insert into public.marking_rules (task_group, tag, rule_text, evidence, students, against, last_evidence_at)
  select p_group, g.tag, g.hint, g.ev, g.st, coalesce(o.ev, 0), g.last_at
  from pg_temp._g g left join pg_temp._g o on o.tag = private.tag_opposite(g.tag)
  where g.ev >= 4 and g.st >= 3 and coalesce(o.ev, 0) * 5 <= g.ev and g.hint is not null
  on conflict (task_group, tag) do nothing;

  -- fresh counts for every rule in the group (old ones fade as their evidence ages out)
  update public.marking_rules r
     set evidence = coalesce((select g.ev from pg_temp._g g where g.tag = r.tag), 0),
         students = coalesce((select g.st from pg_temp._g g where g.tag = r.tag), 0),
         against = coalesce((select g.ev from pg_temp._g g where g.tag = private.tag_opposite(r.tag)), 0),
         last_evidence_at = coalesce((select g.last_at from pg_temp._g g where g.tag = r.tag), r.last_evidence_at)
   where r.task_group = p_group;

  update public.marking_rules
     set active = mode = 'on' or (mode = 'auto' and evidence >= 4 and students >= 3 and against * 5 <= evidence),
         activated_at = case when not active and (mode = 'on' or (mode = 'auto' and evidence >= 4 and students >= 3 and against * 5 <= evidence)) then now() else activated_at end
   where task_group = p_group;
end $$;

-- called by ai-mark after it sorts a correction: saves the kinds and returns the rules whose wording
-- should be refreshed from all their examples (never ones Sir reworded)
create or replace function public.marking_learn_apply(p_id bigint, p_tags jsonb, p_ok boolean) returns jsonb
language plpgsql security definer set search_path = '' as $$
declare v_group text; v_out jsonb;
begin
  update public.marking_corrections set tags = case when p_ok then coalesce(p_tags, '[]'::jsonb) else tags end,
         learn_state = case when p_ok then 'done' else 'failed' end
   where id = p_id returning task_group into v_group;
  if v_group is null or not p_ok then return jsonb_build_object('ok', v_group is not null, 'merge', '[]'::jsonb); end if;
  perform private.marking_rules_refresh(v_group);
  select coalesce(jsonb_agg(jsonb_build_object('id', r.id, 'task_group', r.task_group, 'tag', r.tag, 'hints', h.hints)), '[]'::jsonb) into v_out
  from public.marking_rules r
  join lateral (select jsonb_agg(distinct btrim(x->>'rule')) hints
                from public.marking_corrections c, jsonb_array_elements(coalesce(c.tags, '[]'::jsonb)) x
                where c.counts and c.task_group = r.task_group and x->>'tag' = r.tag and c.at > now() - interval '90 days'
                  and nullif(btrim(x->>'rule'), '') is not null) h on true
  where r.task_group = v_group and not r.edited and r.tag in (select x->>'tag' from jsonb_array_elements(coalesce(p_tags, '[]'::jsonb)) x);
  return jsonb_build_object('ok', true, 'merge', v_out);
end $$;
create or replace function public.marking_rule_text_auto(p_id bigint, p_text text) returns void
language sql security definer set search_path = '' as $$
  update public.marking_rules set rule_text = left(btrim(p_text), 300) where id = p_id and not edited and nullif(btrim(p_text), '') is not null
$$;
-- the rules the checker follows for one kind of task
create or replace function public.marking_rules_for(p_group text) returns setof text
language sql stable security definer set search_path = '' as $$
  select rule_text from public.marking_rules where task_group = p_group and active order by evidence desc, id limit 8
$$;
revoke execute on function public.marking_learn_apply(bigint, jsonb, boolean), public.marking_rule_text_auto(bigint, text),
  public.marking_rules_for(text), public.submission_snapshot(), public.submission_learn() from public, anon, authenticated;
revoke execute on function private.marking_rules_refresh(text), private.task_group(text, text), private.review_core(jsonb, text), private.tag_opposite(text) from public, anon, authenticated;

-- Sir: turn a rule on or off, or reword it
create or replace function public.marking_rule_set(p_id bigint, p_mode text default null, p_text text default null) returns jsonb
language plpgsql security definer set search_path = '' as $$
declare v_group text;
begin
  if not private.is_admin() then return jsonb_build_object('ok', false, 'reason', 'not_allowed'); end if;
  if p_mode is not null and p_mode not in ('auto', 'on', 'off') then return jsonb_build_object('ok', false, 'reason', 'mode'); end if;
  if p_text is not null and length(btrim(p_text)) < 8 then return jsonb_build_object('ok', false, 'reason', 'text'); end if;
  update public.marking_rules set mode = coalesce(p_mode, mode),
         rule_text = coalesce(left(btrim(p_text), 300), rule_text), edited = edited or p_text is not null
   where id = p_id returning task_group into v_group;
  if v_group is null then return jsonb_build_object('ok', false, 'reason', 'missing'); end if;
  perform private.marking_rules_refresh(v_group);
  return jsonb_build_object('ok', true);
end $$;

-- Sir's "what the checker has learned" card
create or replace function public.marking_learning() returns jsonb
language plpgsql stable security definer set search_path = '' as $$
begin
  if not private.is_admin() then return jsonb_build_object('ok', false); end if;
  return jsonb_build_object('ok', true,
    'learn_from', private.ai_setting('ai_learn_from', 'ADMIN'),
    'months', coalesce((select jsonb_agg(m order by m->>'month') from (
        select jsonb_build_object('month', to_char(date_trunc('month', at at time zone 'Asia/Karachi'), 'YYYY-MM'),
          'papers', count(*), 'changed', count(*) filter (where changed),
          'avg_diff', round(avg(abs(coalesce(mark_diff, 0))), 2),
          'within_1', count(*) filter (where abs(coalesce(mark_diff, 0)) <= 1),
          'higher', count(*) filter (where mark_diff < 0), 'lower', count(*) filter (where mark_diff > 0)) m
        from public.marking_corrections where counts and at > now() - interval '6 months'
        group by date_trunc('month', at at time zone 'Asia/Karachi')) z), '[]'::jsonb),
    'rules', coalesce((select jsonb_agg(jsonb_build_object('id', r.id, 'task_group', r.task_group, 'tag', r.tag, 'text', r.rule_text, 'edited', r.edited,
        'evidence', r.evidence, 'students', r.students, 'against', r.against, 'mode', r.mode, 'active', r.active,
        'activated_at', r.activated_at, 'last_at', r.last_evidence_at,
        'since_on', case when r.activated_at is null then 0 else (select count(*) from public.marking_corrections c, jsonb_array_elements(coalesce(c.tags, '[]'::jsonb)) x
                          where c.counts and c.task_group = r.task_group and x->>'tag' = r.tag and c.at > r.activated_at) end)
        order by r.active desc, r.evidence desc) from public.marking_rules r), '[]'::jsonb),
    'building', coalesce((select jsonb_agg(jsonb_build_object('task_group', task_group, 'tag', tag, 'n', n, 'students', st) order by n desc)
        from (select c.task_group, x->>'tag' tag, count(distinct c.submission_id) n, count(distinct c.student_id) st
              from public.marking_corrections c, jsonb_array_elements(coalesce(c.tags, '[]'::jsonb)) x
              where c.counts and c.at > now() - interval '90 days' and x->>'tag' <> 'other'
                and not exists (select 1 from public.marking_rules r where r.task_group = c.task_group and r.tag = x->>'tag')
              group by 1, 2) b), '[]'::jsonb),
    'waiting', (select count(*) from public.marking_corrections where learn_state = 'waiting'));
end $$;
revoke execute on function public.marking_rule_set(bigint, text, text), public.marking_learning() from public, anon;
grant execute on function public.marking_rule_set(bigint, text, text), public.marking_learning() to authenticated;
