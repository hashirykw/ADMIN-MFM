-- =====================================================================================
-- 0084 · Sir Fazil Maniya (MFM): the same system as Sir Xahid's, set up for Islamiyat.
--
-- 1. Checker tasks are the ones on mohammadfazilmaniya.com/ai-checker:
--      p1q1 / p2q1  Question 1 (two Qur'anic passages / two Hadiths), 8 marks
--      p1a  / p2a   Questions 2–5 part (a), knowledge, 10 marks
--      p1b  / p2b   Questions 2–5 part (b), understanding, 4 marks
--      p1full / p2full  a whole 14-mark question
--      other
--    Learning groups: passage, part_a, part_b, full, other.
-- 2. The English marking guides and calibration notes are removed; ai-mark carries the Islamiyat
--    levels of response itself (Sir can still add guide_general / guide_part_a / guide_part_b /
--    guide_passage in private.settings to tune it without a redeploy).
-- 3. Everything that costs money starts OFF: AI marking and the fee-slip AI. Sir turns them on in
--    the AI tab once the Claude key is in the function secrets.
-- =====================================================================================

-- ---------------------------------------------------------------- 1. tasks
update public.submissions set task = 'other'
 where task is not null and task not in ('p1q1','p1a','p1b','p1full','p2q1','p2a','p2b','p2full','other');
alter table public.submissions drop constraint if exists submissions_task_check;
alter table public.submissions add constraint submissions_task_check check (task is null or task in
  ('p1q1','p1a','p1b','p1full','p2q1','p2a','p2b','p2full','other'));

create or replace function private.task_group(p_task text, p_paper text) returns text
language sql immutable set search_path = '' as $$
  select case
    when p_task in ('p1q1', 'p2q1') then 'passage'
    when p_task in ('p1a', 'p2a') then 'part_a'
    when p_task in ('p1b', 'p2b') then 'part_b'
    when p_task in ('p1full', 'p2full') then 'full'
    when p_task = 'other' then 'other'
    when lower(coalesce(p_paper, '')) ~ 'passage|question 1\M|q1\M' then 'passage'
    when lower(coalesce(p_paper, '')) ~ 'part \(?b|\(b\)|importan|significan|evaluat' then 'part_b'
    when lower(coalesce(p_paper, '')) ~ 'part \(?a|\(a\)|describe|account' then 'part_a'
    else 'other' end
$$;

-- the parent / progress reports group answers the same way (short keys kept in the stored reports)
create or replace function private.task_group_of(t text) returns text language sql immutable set search_path to ''
as $$ select case when t in ('p1q1', 'p2q1') then 'q1' when t in ('p1a', 'p2a') then 'a' when t in ('p1b', 'p2b') then 'b'
                  when t in ('p1full', 'p2full') then 'full' else 'other' end $$;

-- mocks keep their own task list
do $$ declare n text; begin
  for n in select conname from pg_constraint where conrelid = 'public.mocks'::regclass and contype = 'c' and pg_get_constraintdef(oid) like '%task%' loop
    execute format('alter table public.mocks drop constraint %I', n);
  end loop;
end $$;
update public.mocks set task = 'p1full' where task not in ('p1q1','p1a','p1b','p1full','p2q1','p2a','p2b','p2full','other');
alter table public.mocks add constraint mocks_task_check check (task in ('p1q1','p1a','p1b','p1full','p2q1','p2a','p2b','p2full','other'));
alter table public.mocks alter column task set default 'p1full';

-- ---------------------------------------------------------------- 2. guides
delete from private.settings
 where key in ('guide_composition', 'guide_directed', 'guide_summary', 'guide_general', 'guide_general_careful', 'guide_general_best');
delete from private.cal_scripts;
delete from private.cal_prompts;

-- ---------------------------------------------------------------- 3. money switches start off
insert into private.settings (key, value) values ('ai_marking', 'off') on conflict (key) do update set value = 'off';
insert into private.settings (key, value) values ('fee_ai_on', 'off') on conflict (key) do update set value = 'off';

-- ---------------------------------------------------------------- 4. IDs from 1
-- Sir Fazil's students are numbered from 1 in sign-up order: MFM-1, MFM-2 … (parents P-1, P-2 …)
alter sequence public.student_no restart with 1;
