-- lectures go in the order of the number at the start of their title ("33. Speech 1…" sits between 32 and 34),
-- whenever a lecture is added, pasted in or renamed; ones without a number keep the place they were given.
create or replace function private.lecture_sort_from_title() returns trigger
language plpgsql set search_path = '' as $$
declare n text := substring(coalesce(new.title, '') from '^\s*(?:(?:lecture|lec|class|lesson)\s*)?#?\s*(\d{1,4})\s*[.):\-–]');
begin
  if n is not null and (tg_op = 'INSERT' or new.title is distinct from old.title) then new.sort := n::int; end if;
  return new;
end $$;
drop trigger if exists lectures_sort_from_title on public.lectures;
create trigger lectures_sort_from_title before insert or update of title on public.lectures
  for each row execute function private.lecture_sort_from_title();

update public.lectures l set sort = substring(l.title from '^\s*(?:(?:lecture|lec|class|lesson)\s*)?#?\s*(\d{1,4})\s*[.):\-–]')::int
 where substring(l.title from '^\s*(?:(?:lecture|lec|class|lesson)\s*)?#?\s*(\d{1,4})\s*[.):\-–]') is not null;
