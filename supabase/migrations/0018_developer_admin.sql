-- =====================================================================================
-- 0018 · a second full admin for the developer (Muhammad Hashir, Nexlyr)
--
-- The login is created by hand in Supabase → Authentication → Add user (email + a password
-- he chooses, "Auto Confirm User" on), so no password ever passes through code or chat.
-- The moment that auth user exists, this hook gives it an admin profile.
-- Same powers as Sir: every tab, every campus, AI settings, logins. Raising AI limits or the
-- budget still needs his own 2-step sign-in, exactly like Sir.
-- =====================================================================================
create table if not exists private.pending_admins (
  email text primary key, login_id text not null unique, full_name text not null
);
revoke all on private.pending_admins from public, anon, authenticated;
insert into private.pending_admins (email, login_id, full_name)
values ('muhammadhashir1062009@gmail.com', 'HASHIR', 'Muhammad Hashir')
on conflict (email) do nothing;

create or replace function private.promote_pending_admin()
returns trigger language plpgsql security definer set search_path = '' as $$
declare a private.pending_admins;
begin
  select * into a from private.pending_admins where email = lower(new.email);
  if found then
    insert into public.profiles (id, role, login_id, full_name, email, status)
    values (new.id, 'admin', a.login_id, a.full_name, a.email, 'active')
    on conflict (id) do update set role = 'admin', status = 'active';
    delete from private.pending_admins where email = a.email;
  end if;
  return new;
exception when others then
  raise warning 'promote_pending_admin: %', sqlerrm;   -- never block a login from being created
  return new;
end $$;
revoke execute on function private.promote_pending_admin() from public, anon, authenticated;

drop trigger if exists on_auth_user_pending_admin on auth.users;
create trigger on_auth_user_pending_admin after insert on auth.users
  for each row execute function private.promote_pending_admin();

-- if the login already exists, promote it now
do $$
declare u record;
begin
  for u in select id, email from auth.users where lower(email) in (select email from private.pending_admins) loop
    insert into public.profiles (id, role, login_id, full_name, email, status)
    select u.id, 'admin', a.login_id, a.full_name, a.email, 'active' from private.pending_admins a where a.email = lower(u.email)
    on conflict (id) do update set role = 'admin', status = 'active';
    delete from private.pending_admins where email = lower(u.email);
  end loop;
end $$;
