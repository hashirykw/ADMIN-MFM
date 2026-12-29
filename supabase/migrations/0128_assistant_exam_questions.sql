-- 0128: the assistant understands exam wording.
-- "Define tawhid" now finds the saved "What is Tawhid?", and past paper questions
-- ("Giving examples, show how Muslims can practise forgiveness") look up the right notes.

-- the question without its exam wrapping: part letters, marks, command words
create or replace function public.bot_core(p_q text) returns text
language plpgsql immutable set search_path = public, extensions as $$
declare t text := ' ' || lower(translate(coalesce(p_q, ''), '’‘`´', '''''''''')) || ' '; o text; i int := 0;
begin
  t := regexp_replace(t, '\(\s*(s|r|ra|as|saw|pbuh)\s*\)|ﷺ', ' ', 'g');
  t := regexp_replace(t, '\[\s*\d+\s*\]|\mq\s*\d+\M|\(\s*[ab]\s*\)|\m\d+ marks?\M', ' ', 'g');
  t := trim(regexp_replace(t, '\s+', ' ', 'g'));
  loop
    o := t; i := i + 1;
    t := regexp_replace(t, '^(please|plz|pls|sir|can you|could you|giving examples?,?|using examples?,?|in your opinion,?|and|to|me)\s+', '');
    t := regexp_replace(t, '^(define|describe|explain|outline|discuss|state|list|name|tell me|write|give|trace)\s+', '');
    t := regexp_replace(t, '^(an?|the)?\s*(short|brief|full|detailed)?\s*(account|definition|meaning|description|note|summary)\s+(of|on|about)\s+', '');
    t := regexp_replace(t, '^(about|what is meant by|what is the meaning of|what does|the (main )?events (relating to|related to|surrounding|of)|show how)\s+', '');
    exit when t = o or i > 6;
  end loop;
  t := trim(regexp_replace(t, '\s+(mean|means|kya hai|kya hota hai|ka matlab|ka matlab kya hai|definition|meaning)\s*\??$', ''));
  return case when length(t) < 3 then trim(coalesce(p_q, '')) else t end;
end $$;

-- the words worth searching the notes for (everyday exam words left out, unless nothing else is left)
create or replace function public.bot_key(p_q text) returns text
language sql stable security definer set search_path = public, extensions as $$
  with f as (select public.bot_fix(public.bot_core(p_q)) t),
  k as (select string_agg(w, ' ' order by n) t from f, regexp_split_to_table(f.t, '\s+') with ordinality x(w, n)
    where w !~ '^(muslims?|islam|islamic|holy|prophet|prophets|lives|life|daily|everyday|today|now|examples?|show|important|importance|significant|significance|ways?|people|practi[cs]e[ds]?|think|opinion|reasons?|answer|lessons?|learn|learned|can|might|may|how|why|what|when|who|did|does|was|were|are|the|their|they|this|these|that|from|with|and|for|his|her|its|you|your|about|way|events?|relating|efforts?|spread|help|use|used|make)$')
  select coalesce(nullif(trim(k.t), ''), f.t) from f, k;
$$;

create or replace function public.bot_find(p_q text) returns table (id bigint, q text, answer text, topic text, sim real)
language sql stable security definer set search_path = public, extensions as $$
  with n as (select public.bot_norm(public.bot_fix(p_q)) v, public.bot_norm(public.bot_fix(public.bot_core(p_q))) c)
  select b.id, b.q, b.answer, b.topic,
    greatest(similarity(b.q_norm, n.v), word_similarity(n.v, b.q_norm) * 0.92,
      similarity(b.q_norm, n.c) * case when similarity(b.q_norm, n.c) >= 0.8 then 1 else 0.7 end)::real
  from public.bot_qa b, n
  where not b.hidden and (b.q_norm % n.v or n.v <% b.q_norm or b.q_norm % n.c)
  order by 5 desc, similarity(b.q_norm, n.v) desc limit 3;
$$;

create or replace function public.bot_notes(p_q text, p_n int default 4) returns table (id bigint, section text, title text, body text, score real)
language sql stable security definer set search_path = public, extensions as $$
  with q as (select public.bot_key(p_q) t),
  tq as (select websearch_to_tsquery('english', (select t from q)) a,
    to_tsquery('english', array_to_string(array(select quote_literal(lexeme) from unnest(to_tsvector('english', (select t from q)))), ' | ')) o)
  select c.id, c.section, c.title, c.body,
    (ts_rank_cd(c.tsv, tq.o) * 2 + ts_rank_cd(c.tsv, tq.a) * 4 + similarity(lower(coalesce(c.title, '')), (select t from q)) * 3)::real
  from public.note_chunks c, tq
  where c.tsv @@ tq.o or similarity(lower(coalesce(c.title, '')), (select t from q)) > 0.2
  order by 5 desc limit greatest(1, least(p_n, 6));
$$;

revoke all on function public.bot_core(text), public.bot_key(text), public.bot_find(text), public.bot_notes(text, int) from public, anon, authenticated;
grant execute on function public.bot_core(text), public.bot_key(text), public.bot_find(text), public.bot_notes(text, int) to service_role;
