-- 0081 · students couldn't open class-note files ("couldn't be opened").
-- The storage rule for the "notes" bucket looked up public.lectures, but students may not read that table
-- directly (they get lectures through lecture_extras), so the lookup always found nothing and every
-- signed link was refused. The check now runs in a trusted function with exactly the same rules as
-- lecture_extras: an active student whose course is on a published lecture, or staff.
create or replace function private.note_readable(p_name text) returns boolean
language sql stable security definer set search_path to '' as $$
  select private.is_admin() or private.is_assistant() or exists (
    select 1 from public.lectures l
      join public.students s on s.id = auth.uid()
      join public.profiles p on p.id = s.id
     where l.id::text = (storage.foldername(p_name))[1]
       and l.published and p.status = 'active' and s.syllabus = any (l.courses))
$$;
revoke execute on function private.note_readable(text) from public, anon;
grant execute on function private.note_readable(text) to authenticated;

drop policy if exists notes_read on storage.objects;
create policy notes_read on storage.objects for select to authenticated
  using (bucket_id = 'notes' and private.note_readable(name));
