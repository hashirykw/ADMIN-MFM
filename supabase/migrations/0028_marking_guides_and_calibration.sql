-- =====================================================================================
-- 0028 · tunable marking guidance + calibration tools
--
--   private.settings keys guide_composition, guide_directed and guide_general reach ai-mark through
--   ai_config(), so the marking guidance can be tuned (and calibrated) without redeploying it.
--   private.cal_scripts / cal_prompts / cal_runs and private.cal_send() run sample answers with known
--   marks through the real checker ({calibrate: ...}); nothing is saved to any student's record.
-- =====================================================================================
create or replace function public.ai_config()
 returns jsonb language sql stable security definer set search_path to ''
as $function$
  select jsonb_build_object('secret', private.ai_setting('ai_hook_secret', ''),
    'precise', private.ai_setting('ai_precise', 'off') = 'on',
    'direct', private.ai_setting('ai_direct', 'off') = 'on',
    'guides', coalesce((select jsonb_object_agg(substr(key, 7), value) from private.settings where key like 'guide\_%' and nullif(btrim(value), '') is not null), '{}'::jsonb))
$function$;
revoke execute on function public.ai_config() from public, anon, authenticated;

create table if not exists private.cal_scripts (label text primary key, task text, question text, answer text, t_content numeric, t_style numeric);
create table if not exists private.cal_prompts (name text primary key, body text);
create table if not exists private.cal_runs (id bigint generated always as identity primary key, label text not null, variant text not null, req_id bigint not null, at timestamptz not null default now());
revoke all on private.cal_scripts, private.cal_prompts, private.cal_runs from public, anon, authenticated;

create or replace function private.cal_send(p_label text, p_variant text, p_payload jsonb) returns bigint
language plpgsql security definer set search_path = '' as $$
declare r bigint;
begin
  select net.http_post(url := 'https://xgrqzlfmnkdosbaahkvn.supabase.co/functions/v1/ai-mark', body := jsonb_build_object('calibrate', p_payload),
    headers := jsonb_build_object('Content-Type', 'application/json', 'x-ai-secret', private.ai_setting('ai_hook_secret', '')), timeout_milliseconds := 140000) into r;
  insert into private.cal_runs (label, variant, req_id) values (p_label, p_variant, r);
  return r;
end $$;
revoke execute on function private.cal_send(text, text, jsonb) from public, anon, authenticated;

-- the calibrated guidance in use (12 Nov 2026, after 6 rounds against 8 marked sample answers)
insert into private.settings (key, value) values ('guide_general', $g$Calibration notes (checked against marked Cambridge samples). Apply them before you settle a mark:
- Mark what is on the page, not the effort or the idea behind it. Having a clear problem, a beginning-middle-end and the required sentence is what every adequate answer does: it is not a strength that lifts the level.
- Content and Structure, narrative: a simple story told mainly by "telling" (then... then...), with flat characters, little description or dialogue, and an ending that just states a lesson ("I learnt that...", "I will never forget it") is Level 2 (3-4). It reaches Level 3 (5-6) only when some features genuinely work (a scene shown in detail, a character's feelings developed, some built tension), and Level 4 needs a range of them.
- Content and Structure, descriptive: a piece that lists what was there, or tells what the writer did, bought or ate, or ends "In conclusion...", is Level 2 (3-4) even when both times or places are covered. Level 3 needs some real description (senses, precise detail) for both parts.
- Style and Accuracy: before choosing the mark, go through the answer and count every basic error (wrong verb form or tense, subject-verb agreement, missing or wrong article, wrong preposition, there / their, comma splice or run-on, a missing full stop, misspelt common word, wrongly punctuated speech). Work out the rate per 100 words and use it as the ceiling:
    about 4 or more per 100 words: 4-5 (Level 2), or 3 if errors are in nearly every sentence;
    about 3 per 100 words: 5-6;
    about 2 per 100 words: 7-8 (Level 3);
    about 1 per 100 words: 8-10;
    almost none: Level 4 or 5, decided by range of sentences and vocabulary (10-12 for a range with some complex sentences, 13-15 only for a wide range, precise vocabulary and near-perfect accuracy).
  Then adjust by at most 1 for sentence range and vocabulary. Simple, repetitive sentences are never Level 4.
- Level 4 or 5 Style needs varied sentence openings and lengths, some complex sentences used correctly, and vocabulary chosen for effect; a few slips are fine.
- Only in a genuinely borderline case (the answer fits two levels about equally), give the top mark of the lower level. Don't use this to pull down an answer that clearly fits the higher level.$g$)
on conflict (key) do update set value = excluded.value;
