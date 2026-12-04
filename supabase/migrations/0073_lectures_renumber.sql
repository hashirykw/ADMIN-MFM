-- close gaps in lecture numbers: the numbered lectures, in their current order, become 1, 2, 3… (title and order both).
-- Run from the panel's "Renumber" button, and after a numbered lecture is deleted.
create or replace function public.lectures_renumber() returns jsonb
language plpgsql security definer set search_path = '' as $$
declare v_n int := 0;
begin
  if not private.is_admin() then return jsonb_build_object('ok', false, 'reason', 'not_allowed'); end if;
  with num as (
    select l.id, l.title,
           substring(l.title from '^\s*(?:(?:lecture|lec|class|lesson)\s*)?#?\s*(\d{1,4})\s*[.):\-–]') n,
           row_number() over (order by l.sort, l.created_at, l.id) rn
      from public.lectures l
     where substring(l.title from '^\s*(?:(?:lecture|lec|class|lesson)\s*)?#?\s*(\d{1,4})\s*[.):\-–]') is not null
  ), ch as (
    update public.lectures l
       set title = regexp_replace(num.title, '^(\s*(?:(?:lecture|lec|class|lesson)\s*)?#?\s*)\d{1,4}', '\1' || num.rn, 'i')
      from num where l.id = num.id and num.n::int <> num.rn
    returning 1)
  select count(*) into v_n from ch;
  return jsonb_build_object('ok', true, 'changed', v_n);
end $$;
revoke execute on function public.lectures_renumber() from public, anon;
grant execute on function public.lectures_renumber() to authenticated;
