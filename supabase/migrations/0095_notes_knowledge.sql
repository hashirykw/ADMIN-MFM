-- 0095 · Sir Fazil's notes as the checker's reference (Dec 2026)
--
--   Sir's notes booklets, workbooks (with their marking schemes and model answers) and examiner-report points,
--   split by book, section and chapter. For every paper the checker looks up the parts that match the question
--   (Postgres text search) and marks against them, and writes the model answer in Sir's words at his length
--   (about 500 words, 2.5 to 3 pages, for a 10-mark part (a)). Loaded by tools/notes-ingest.py; never shown to students.

create table if not exists public.note_chunks (
  id bigint generated always as identity primary key,
  created_at timestamptz not null default now(),
  book text not null,                       -- nt-1-12, wb-2-3 …
  section text,                             -- 1.1 … 2.4
  syllabus text not null default 'both' check (syllabus in ('2058', '0493', 'both')),
  kind text not null default 'notes' check (kind in ('notes', 'model_answer', 'marking_scheme', 'examiner')),
  title text not null,                      -- the chapter or question it belongs to
  pages text,                               -- "pp. 12-15"
  body text not null check (length(body) <= 20000),
  tsv tsvector generated always as (setweight(to_tsvector('english', coalesce(title, '')), 'A') || setweight(to_tsvector('english', body), 'B')) stored
);
create index if not exists note_chunks_tsv on public.note_chunks using gin (tsv);
create index if not exists note_chunks_book on public.note_chunks (book, section);
alter table public.note_chunks enable row level security;
drop policy if exists note_chunks_staff on public.note_chunks;
create policy note_chunks_staff on public.note_chunks for select to authenticated using (private.is_admin());
revoke insert, update, delete on public.note_chunks from anon, authenticated;
grant select on public.note_chunks to authenticated;

-- the best-matching parts for a question: the question's own words, weighted to titles; model answers and
-- marking schemes first when they match about as well
create or replace function public.notes_for(p_text text, p_syllabus text default '2058', p_limit integer default 6)
returns jsonb language sql stable security definer set search_path = '' as $$
  with q as (
    select to_tsquery('simple', string_agg(quote_literal(w), ' | ')) as tq
      from (select distinct lexeme as w from unnest(to_tsvector('english', left(coalesce(p_text, ''), 1500))) u
             where length(lexeme) > 2 and lexeme not in ('describ', 'explain', 'write', 'account', 'question', 'mark', 'give', 'reason', 'muslim', 'islam')) x
  )
  select coalesce(jsonb_agg(jsonb_build_object('kind', c.kind, 'title', c.title, 'body', c.body, 'book', c.book, 'pages', c.pages) order by c.r desc), '[]'::jsonb)
  from (select n.*, ts_rank_cd(n.tsv, q.tq, 32) * case n.kind when 'model_answer' then 1.35 when 'marking_scheme' then 1.25 else 1 end as r
          from public.note_chunks n, q
         where q.tq is not null and n.tsv @@ q.tq and n.syllabus in ('both', coalesce(p_syllabus, '2058'))
         order by r desc limit greatest(1, least(12, coalesce(p_limit, 6)))) c
$$;

revoke execute on function public.notes_for(text, text, integer) from public, anon, authenticated;
grant execute on function public.notes_for(text, text, integer) to service_role;
