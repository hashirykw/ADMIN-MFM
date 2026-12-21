-- 0113: Sir Fazil's Assistant answers from his notes.
-- bot_qa: a bank of questions and short answers written from the notes (seeded from every note_chunk through the
-- ask-mfm function), plus every new question answered live. Questions are matched with trigram similarity after
-- spelling is corrected against the notes' own vocabulary, so "wen was badar" finds "When was the Battle of Badr?".
create extension if not exists pg_trgm with schema extensions;

create table if not exists public.bot_qa (
  id bigserial primary key,
  created_at timestamptz not null default now(),
  q text not null,
  q_norm text not null,
  answer text not null,
  topic text,
  section text,
  chunk_id bigint,
  source text not null default 'seed',      -- seed | live
  hits int not null default 0,
  hidden boolean not null default false
);
create unique index if not exists bot_qa_norm_u on public.bot_qa (q_norm);
create index if not exists bot_qa_trgm on public.bot_qa using gin (q_norm extensions.gin_trgm_ops);
alter table public.bot_qa enable row level security;

create table if not exists public.bot_calls (
  id bigserial primary key, at timestamptz not null default now(), ip text, q text, how text   -- bank | live | limit | fail
);
create index if not exists bot_calls_at on public.bot_calls (at);
alter table public.bot_calls enable row level security;

-- the notes' own words, for spelling correction
create table if not exists public.bot_vocab (w text primary key, n int not null);
create index if not exists bot_vocab_trgm on public.bot_vocab using gin (w extensions.gin_trgm_ops);
alter table public.bot_vocab enable row level security;
insert into public.bot_vocab (w, n)
select w, count(*) from (select lower(m[1]) w from public.note_chunks, regexp_matches(body || ' ' || coalesce(title, ''), '([A-Za-z]{3,24})', 'g') m) x
group by w having count(*) >= 2
on conflict (w) do update set n = excluded.n;

-- lower case, plain apostrophes, no honorifics or punctuation, common spellings made one
create or replace function public.bot_norm(t text) returns text
language sql immutable set search_path = public, extensions as $$
  select trim(regexp_replace(regexp_replace(regexp_replace(regexp_replace(regexp_replace(
    ' ' || lower(translate(coalesce(t, ''), '’‘`´', '''''''''')) || ' ',
    '\((r|ra|rta|as|saw|pbuh|sws)\)|ﷺ', ' ', 'g'),
    '[^a-z0-9'' ]', ' ', 'g'),
    ' (hazrat|hz|hzt|hazarat|hadhrat|the|a|an|of|in|on|is|was|were|are|did|do|does|what|who|when|why|how|please|plz|pls|sir|tell|me|about|explain|describe|give) ', ' ', 'g'),
    ' (hazrat|hz|hzt|hazarat|hadhrat|the|a|an|of|in|on|is|was|were|are|did|do|does|what|who|when|why|how|please|plz|pls|sir|tell|me|about|explain|describe|give) ', ' ', 'g'),
    '\s+', ' ', 'g'));
$$;

-- each word not in the notes is swapped for the closest word that is (badar -> badr, hudaibiya -> hudaibiya)
create or replace function public.bot_fix(p_q text) returns text
language plpgsql stable security definer set search_path = public, extensions as $$
declare w text; out text := ''; best text;
begin
  for w in select x from regexp_split_to_table(lower(coalesce(p_q, '')), '[^a-z0-9'']+') x where x <> '' loop
    if length(w) < 4 or w ~ '^[0-9]+$' or exists (select 1 from bot_vocab v where v.w = w) then out := out || ' ' || w; continue; end if;
    select v.w into best from bot_vocab v where v.w % w order by similarity(v.w, w) desc, v.n desc limit 1;
    out := out || ' ' || coalesce(best, w);
  end loop;
  return trim(out);
end $$;

-- the closest banked questions
create or replace function public.bot_find(p_q text) returns table (id bigint, q text, answer text, topic text, sim real)
language sql stable security definer set search_path = public, extensions as $$
  with n as (select public.bot_norm(public.bot_fix(p_q)) v)
  select b.id, b.q, b.answer, b.topic, greatest(similarity(b.q_norm, n.v), word_similarity(n.v, b.q_norm) * 0.92)::real
  from public.bot_qa b, n
  where not b.hidden and (b.q_norm % n.v or n.v <% b.q_norm)
  order by 5 desc limit 3;
$$;

-- the notes most likely to hold the answer
create or replace function public.bot_notes(p_q text, p_n int default 4) returns table (id bigint, section text, title text, body text, score real)
language sql stable security definer set search_path = public, extensions as $$
  with q as (select public.bot_fix(p_q) t), tq as (select websearch_to_tsquery('english', (select t from q)) a, to_tsquery('english', array_to_string(array(select lexeme from unnest(to_tsvector('english', (select t from q)))), ' | ')) o)
  select c.id, c.section, c.title, c.body,
    (ts_rank_cd(c.tsv, tq.o) * 2 + ts_rank_cd(c.tsv, tq.a) * 4 + similarity(lower(coalesce(c.title, '')), (select t from q)) * 3)::real
  from public.note_chunks c, tq
  where c.tsv @@ tq.o or similarity(lower(coalesce(c.title, '')), (select t from q)) > 0.2
  order by 5 desc limit greatest(1, least(p_n, 6));
$$;

revoke all on function public.bot_fix(text), public.bot_find(text), public.bot_notes(text, int) from public, anon, authenticated;
grant execute on function public.bot_norm(text) to anon, authenticated;

-- ---- applied the same day, after testing ----
-- bot_fix v2: an alias list for common Urdu-English spellings first (badar -> badr, namaz -> prayer, hadees -> hadith),
-- then the closest notes word by edit distance (fuzzystrmatch), so "badar" no longer becomes "bad".
create extension if not exists fuzzystrmatch with schema extensions;
create table if not exists public.bot_alias (a text primary key, b text not null);
alter table public.bot_alias enable row level security;
-- (the ~150 alias rows were inserted with execute_sql; see the live table)
create or replace function public.bot_fix(p_q text) returns text
language plpgsql stable security definer set search_path = public, extensions as $$
declare tok text; out text := ''; best text;
begin
  for tok in select x from regexp_split_to_table(lower(translate(coalesce(p_q, ''), '’‘`', '''''''')), '[^a-z0-9'']+') x where x <> '' loop
    select a.b into best from bot_alias a where a.a = tok;
    if best is not null then out := out || ' ' || best; best := null; continue; end if;
    if length(tok) < 4 or tok ~ '^[0-9]+$' or exists (select 1 from bot_vocab v where v.w = tok) then out := out || ' ' || tok; continue; end if;
    select v.w into best from bot_vocab v
     where (v.w % tok or (left(v.w, 1) = left(tok, 1) and abs(length(v.w) - length(tok)) <= 2 and levenshtein(v.w, tok) <= 2))
     order by levenshtein(v.w, tok) + abs(length(v.w) - length(tok)) * 0.5 - similarity(v.w, tok), v.n desc limit 1;
    if best is not null and levenshtein(best, tok) > greatest(2, length(tok) / 3) then best := null; end if;
    out := out || ' ' || coalesce(best, tok); best := null;
  end loop;
  return trim(out);
end $$;
revoke all on function public.bot_fix(text) from public, anon, authenticated;

-- seeding and the bank
create table if not exists public.bot_batches (id text primary key, created_at timestamptz not null default now(), n int, state text not null default 'sent', added int, failed int);
alter table public.bot_batches enable row level security;
create or replace function public.bot_add(p jsonb) returns int
language plpgsql security definer set search_path = public, extensions as $$
declare n int;
begin
  insert into public.bot_qa (q, q_norm, answer, topic, section, chunk_id, source)
  select left(x.q, 300), public.bot_norm(public.bot_fix(x.q)), left(x.a, 2000), left(x.topic, 200), x.section, x.chunk_id, coalesce(x.source, 'seed')
  from jsonb_to_recordset(p) as x(q text, a text, topic text, section text, chunk_id bigint, source text)
  where length(trim(coalesce(x.q, ''))) > 3 and length(trim(coalesce(x.a, ''))) > 10 and length(public.bot_norm(public.bot_fix(x.q))) > 2
  on conflict (q_norm) do nothing;
  get diagnostics n = row_count; return n;
end $$;
create or replace function public.bot_hit(p_id bigint) returns void
language sql security definer set search_path = public as $$ update public.bot_qa set hits = hits + 1 where id = p_id; $$;
insert into private.settings (key, value) values ('bot_seed_token', encode(gen_random_bytes(24), 'hex')) on conflict (key) do nothing;
create or replace function public.bot_admin_ok(p_token text) returns boolean
language sql stable security definer set search_path = public as $$
  select coalesce(length(p_token) >= 32 and p_token = (select value from private.settings where key = 'bot_seed_token'), false);
$$;
revoke all on function public.bot_add(jsonb), public.bot_hit(bigint), public.bot_admin_ok(text) from public, anon, authenticated;
-- seed: POST /functions/v1/ask-mfm {"mode":"seed","token":<bot_seed_token>} once; then {"mode":"collect",...} until the batch is in.
