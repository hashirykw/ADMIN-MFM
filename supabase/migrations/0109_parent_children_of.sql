-- 0109 · Find a parent login by its ID in the admin panel (19 Dec 2026)
-- The top search takes "P-12": it opens the parent login with its children and a New password button
-- (admin-users reset_password already allows parents). This lists the children for staff who may see them;
-- test portals (demo) are listed too, so P-0 → MFM-00 shows.
create or replace function public.parent_children_of(p_parent uuid) returns table (login_id text, full_name text)
language sql stable security definer set search_path to '' as $$
  select c.login_id, c.full_name
    from public.parent_links l join public.profiles c on c.id = l.student_id
   where l.parent_id = p_parent
     and (private.is_admin() or (private.is_assistant() and exists (
           select 1 from public.students s where s.id = l.student_id
              and (s.campus_id in (select private.my_campus_ids()) or s.extra_campus_ids && array(select private.my_campus_ids())))))
   order by c.login_id
$$;
revoke execute on function public.parent_children_of(uuid) from public, anon;
grant execute on function public.parent_children_of(uuid) to authenticated, service_role;
