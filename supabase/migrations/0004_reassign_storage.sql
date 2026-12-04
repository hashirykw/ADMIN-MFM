-- Sir moves a query to another assistant (assistants can't: they have no update right on assigned_to)
create or replace function public.reassign_query(p_id bigint, p_to uuid) returns void
language plpgsql security definer set search_path = '' as $$
declare v_name text;
begin
  if not public.is_admin() then raise exception 'not allowed'; end if;
  if not exists (select 1 from public.profiles where id = p_to and role = 'assistant' and status = 'active') then raise exception 'not an active assistant'; end if;
  update public.queries set assigned_to = p_to, assigned_at = now() where id = p_id returning name into v_name;
  perform public.notify(p_to, 'query', 'Query passed to you: ' || coalesce(v_name, ''), 'From Sir Fazil', '/#queries');
  insert into public.activity_log (actor_id, actor_role, action, entity, entity_id, detail)
  values (auth.uid(), 'admin', 'query.reassigned', 'queries', p_id::text, jsonb_build_object('to', p_to, 'name', v_name));
end $$;
revoke execute on function public.reassign_query(bigint, uuid) from public, anon;
grant  execute on function public.reassign_query(bigint, uuid) to authenticated;

-- Photographed answers: private bucket. A student uploads into a folder named after their own id;
-- reviewers read through short-lived signed links. Nobody can list or read anyone else's pages.
do $$ begin
  if exists (select 1 from pg_namespace where nspname = 'storage') then
    insert into storage.buckets (id, name, public, file_size_limit, allowed_mime_types)
    values ('papers', 'papers', false, 10485760, array['image/jpeg','image/png','image/webp','image/heic','application/pdf'])
    on conflict (id) do nothing;
    execute $p$create policy papers_student_upload on storage.objects for insert to authenticated
      with check (bucket_id = 'papers' and (storage.foldername(name))[1] = auth.uid()::text and public.my_role() = 'student')$p$;
    execute $p$create policy papers_read on storage.objects for select to authenticated
      using (bucket_id = 'papers' and (
        (storage.foldername(name))[1] = auth.uid()::text
        or exists (select 1 from public.submissions s where name = any(s.image_paths) and public.can_review_campus(s.campus_id))))$p$;
  end if;
end $$;
