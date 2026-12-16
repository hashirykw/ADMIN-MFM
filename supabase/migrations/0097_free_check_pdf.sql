-- 0097 free checks take a PDF too (Dec 2026)
-- Answers are handwritten only: photos or a PDF of the pages. The website no longer sends typed answers.
-- A visitor may now upload papers/free/<device>/<uuid>.pdf as well as .jpg; ai-mark already reads PDFs (it sniffs the bytes).

drop policy if exists papers_free_upload on storage.objects;
create policy papers_free_upload on storage.objects for insert to anon, authenticated
  with check (bucket_id = 'papers' and name ~ '^free/[0-9a-f]{32}/[0-9a-f-]{36}\.(jpg|pdf)$');

do $mig$
declare d text := pg_get_functiondef('public.free_check_submit(jsonb)'::regprocedure);
        a text := '/[0-9a-f-]{36}\.jpg$'') then return';
begin
  if position('\.(jpg|pdf)$'') then return' in d) > 0 then return; end if;
  if position(a in d) = 0 then raise exception 'free_check_submit changed: anchor not found'; end if;
  d := replace(d, a, '/[0-9a-f-]{36}\.(jpg|pdf)$'') then return');
  execute d;
end $mig$;
