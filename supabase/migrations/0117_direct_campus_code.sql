-- 0117 · "Online, directly with Sir Fazil" gets a campus code and opens for registration (Hashir, 24 Dec 2026).
-- Its students register like any other existing student: Online → this campus → the code. Without the code nobody
-- can register under it.
create or replace function private.campus_code_auto() returns trigger
language plpgsql security definer set search_path to '' as $$
begin
  if new.kind in ('school', 'evening', 'online', 'direct') then
    insert into public.campus_codes (campus_id, code) values (new.id, private.new_join_code()) on conflict (campus_id) do nothing;
  end if;
  return null;
end $$;

insert into public.campus_codes (campus_id, code)
select c.id, private.new_join_code() from public.campuses c where c.kind = 'direct' on conflict (campus_id) do nothing;

do $mig$
declare d text; a text := 'v_ckind in (''school'', ''evening'', ''online'')'; b text := 'c.kind in (''school'', ''evening'', ''online'')';
begin
  d := pg_get_functiondef('public.submit_query'::regproc);
  if position('v_ckind in (''school'', ''evening'', ''online'', ''direct'')' in d) = 0 then
    if position(a in d) = 0 then raise exception 'submit_query changed'; end if;
    execute replace(d, a, 'v_ckind in (''school'', ''evening'', ''online'', ''direct'')');
  end if;
  d := pg_get_functiondef('public.signup_campuses'::regproc);
  if position('c.kind in (''school'', ''evening'', ''online'', ''direct'')' in d) = 0 then
    if position(b in d) = 0 then raise exception 'signup_campuses changed'; end if;
    execute replace(d, b, 'c.kind in (''school'', ''evening'', ''online'', ''direct'')');
  end if;
end $mig$;

update public.campuses set signup = true where kind = 'direct' and active;
