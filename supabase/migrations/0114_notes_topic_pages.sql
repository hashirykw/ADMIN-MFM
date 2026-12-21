-- 0114 · public topic pages for Sir's notes (/notes/<topic> on the website).
-- The website's api/topic.js calls notes_topic(section, key) to get the past-paper question(s) and the
-- questions and answers written from that topic's sections of the notes (bot_qa, seeded by ask-mfm).
-- Read-only, no student data. key is 'Q5', 'P1' (passage) or 'H1' (hadith), as in the books' contents.

create or replace function public.notes_key(title text) returns text
language sql immutable as $$
  select upper(left(m[1], 1)) || m[2]
  from regexp_match(split_part(title, ' · ', 2), '^(Q|Passage|Hadith)\s*(?:#|No\.?)?\s*(\d+)', 'i') m
$$;

create or replace function public.notes_topic(p_sec text, p_key text) returns jsonb
language sql stable security definer set search_path = public as $$
  with c as (
    select id, title from note_chunks where section = p_sec and notes_key(title) = upper(p_key)
  ), qa as (
    -- proper English questions only: the bank also holds typo and Roman Urdu variants for the assistant
    select distinct on (b.q_norm) b.q, b.answer, b.hits, b.id, b.chunk_id
    from bot_qa b join c on c.id = b.chunk_id
    where not b.hidden and length(b.answer) > 40 and b.q ~ '^[A-Z]' and b.q like '%?'
      and b.q !~* '\m(ne|ka|ki|ke|kya|kyun|kyu|kaise|kaisay|hai|hain|kab|aur|bhai|yaar|yar|se|ko|mein|nahi|nahin|tha|thi|jab|sab|log|karo|batao|bata|wala|wali|kis|kon|kaun|kahan|matlab|samjhao)\M'
    order by b.q_norm, b.hits desc, b.id
  ), pick as (
    -- an even share from each part of the topic, shown in the notes' own order
    select *, row_number() over (partition by chunk_id order by hits desc, id) rn from qa
  )
  select jsonb_build_object(
    'pq', coalesce((select jsonb_agg(distinct regexp_replace(array_to_string((string_to_array(title, ' · '))[4:], ' · '), '\s*\(part \d+ of \d+\)\s*$', ''))
                    from c where array_length(string_to_array(title, ' · '), 1) >= 4), '[]'::jsonb),
    'qa', coalesce((select jsonb_agg(jsonb_build_array(q, answer) order by chunk_id, rn) from (select * from pick order by rn, chunk_id limit 18) x), '[]'::jsonb))
$$;

revoke all on function public.notes_topic(text, text) from public;
grant execute on function public.notes_topic(text, text) to anon, authenticated;
grant execute on function public.notes_key(text) to anon, authenticated;
