-- =====================================================================================
-- 0012 · fee cards and transfer slips from the website
-- The website sends the slip to the fee-slip edge function, which checks it, saves the query
-- (same routing as every other form) and stores the photo in a PRIVATE bucket.
-- Sir and the assistant who can see that query open it through a link that expires in minutes.
-- Nobody else can list, read or change slips. Only Sir can delete one.
-- =====================================================================================
alter table public.queries add column slip_path text check (slip_path is null or length(slip_path) <= 200);
alter table public.queries add column slip_kind text check (slip_kind is null or length(slip_kind) <= 40);
alter table public.queries add column slip_ref  text check (slip_ref is null or length(slip_ref) <= 80);
alter table public.queries add column slip_at   timestamptz;
create index on public.queries (slip_path) where slip_path is not null;

-- assistants can't swap or attach slips; Sir may only clear one (after deleting it)
create or replace function public.query_slip_guard() returns trigger
language plpgsql set search_path = '' as $$
begin
  if current_user = 'authenticated' and (new.slip_path, new.slip_kind, new.slip_ref, new.slip_at)
       is distinct from (old.slip_path, old.slip_kind, old.slip_ref, old.slip_at) then
    if not (private.is_admin() and new.slip_path is null) then
      raise exception 'slips are attached by the website only' using errcode = '42501';
    end if;
  end if;
  return new;
end $$;
create trigger queries_slip_guard before update on public.queries for each row execute function public.query_slip_guard();
revoke execute on function public.query_slip_guard() from public, anon;
grant update (slip_path) on public.queries to authenticated;   -- the guard above lets only Sir clear it

do $$ begin
  if exists (select 1 from pg_namespace where nspname = 'storage') then
    insert into storage.buckets (id, name, public, file_size_limit, allowed_mime_types)
    values ('slips', 'slips', false, 6291456, array['image/jpeg','image/png','image/webp','image/heic','application/pdf'])
    on conflict (id) do nothing;
    -- read: only if you can see the query the slip belongs to (queries' own row security decides)
    execute $p$create policy slips_read on storage.objects for select to authenticated
      using (bucket_id = 'slips' and exists (select 1 from public.queries q where q.slip_path = storage.objects.name))$p$;
    execute $p$create policy slips_admin_delete on storage.objects for delete to authenticated
      using (bucket_id = 'slips' and private.is_admin())$p$;
    -- no insert/update policy: uploads only come through the edge function (server key)
  end if;
end $$;

-- how much slip storage is used (Sir's overview), from the bucket itself
create or replace function public.slip_storage() returns jsonb
language sql stable security definer set search_path = '' as $$
  select case when private.is_admin() then jsonb_build_object('ok', true,
    'files', (select count(*) from storage.objects where bucket_id = 'slips'),
    'bytes', (select coalesce(sum((metadata->>'size')::bigint), 0) from storage.objects where bucket_id = 'slips'))
  else jsonb_build_object('ok', false) end
$$;
revoke execute on function public.slip_storage() from public, anon;
grant execute on function public.slip_storage() to authenticated;
