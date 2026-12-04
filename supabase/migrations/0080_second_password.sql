-- =====================================================================================
-- 0080 · A second password that also works
-- On 4 Dec 2026, 34 students who had never signed in got a new password by email, while some
-- TAs had already sent them the old one on WhatsApp. Sir wants both to work.
-- Supabase keeps one password per login, so the other one is kept here (bcrypt, never readable).
-- When a sign-in fails, the website calls login_alt(); if the typed password matches the kept one,
-- the two simply swap places and the website signs in again. Both keep working, forever.
-- =====================================================================================

create table if not exists private.alt_passwords (
  user_id uuid primary key references auth.users(id) on delete cascade,
  hash text not null,
  note text,
  at timestamptz not null default now()
);

create or replace function public.login_alt(p_login text, p_pw text)
returns boolean language plpgsql security definer set search_path = '' as $$
declare v_uid uuid; v_alt text; v_main text; v_key text;
begin
  if p_login is null or p_pw is null or length(p_pw) not between 6 and 60 then return false; end if;
  v_key := 'alt:' || upper(left(btrim(p_login), 20));
  if (select count(*) from public.rate_limits where key = v_key and at > now() - interval '1 hour') >= 10 then return false; end if;
  insert into public.rate_limits (key) values (v_key);
  select p.id into v_uid from public.profiles p where upper(p.login_id) = upper(btrim(p_login)) and p.role in ('student', 'parent');
  if v_uid is null then return false; end if;
  select hash into v_alt from private.alt_passwords where user_id = v_uid;
  if v_alt is null or extensions.crypt(p_pw, v_alt) <> v_alt then return false; end if;
  select encrypted_password into v_main from auth.users where id = v_uid;
  update auth.users set encrypted_password = v_alt, updated_at = now() where id = v_uid;
  update private.alt_passwords set hash = v_main, at = now() where user_id = v_uid;
  return true;
end $$;
revoke all on function public.login_alt(text, text) from public;
grant execute on function public.login_alt(text, text) to anon, authenticated;

-- the TA's "New password" button makes a fresh single password: the kept one goes
create or replace function private.alt_password_forget() returns trigger language plpgsql security definer set search_path = '' as $$
begin
  delete from private.alt_passwords where user_id = new.user_id;
  return new;
end $$;
drop trigger if exists login_copies_alt_forget on private.login_copies;
create trigger login_copies_alt_forget after update of enc on private.login_copies
  for each row when (old.enc is distinct from new.enc) execute function private.alt_password_forget();
