-- 0093 · Sir Fazil's notes, free to read on the website for every student (Dec 2026)
--
--   A visitor gives their name, WhatsApp and email once; the website then opens the notes booklets in the
--   secure reader (pages drawn one at a time, never a file, watermarked with their number). Nothing downloads.
--   The website keeps a random reading pass on that phone; only its fingerprint is stored here. /api/book asks
--   reader_ok() before it sends a page of a free book. Sir sees who reads in the admin panel (readers list).

create table if not exists public.readers (
  id bigint generated always as identity primary key,
  created_at timestamptz not null default now(),
  name text not null check (length(name) between 2 and 60),
  phone text not null check (length(phone) <= 20),
  email text not null check (length(email) <= 120),
  token_hash text not null unique,
  ip_hash text,
  opens integer not null default 0,
  last_at timestamptz,
  blocked boolean not null default false
);
create index if not exists readers_phone on public.readers (private.phone10(phone));
create index if not exists readers_email on public.readers (lower(email));
alter table public.readers enable row level security;
drop policy if exists readers_staff_read on public.readers;
create policy readers_staff_read on public.readers for select to authenticated using (private.is_admin() or private.is_assistant());
drop policy if exists readers_sir_block on public.readers;
create policy readers_sir_block on public.readers for update to authenticated using (private.is_admin()) with check (private.is_admin());
revoke insert, delete on public.readers from anon, authenticated;
grant select, update on public.readers to authenticated;

create or replace function public.reader_join(p jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare v_name text := btrim(left(coalesce(p->>'name', ''), 60));
        v_ph text := regexp_replace(coalesce(p->>'phone', ''), '[^0-9+]', '', 'g');
        v_em text := lower(btrim(left(coalesce(p->>'email', ''), 120)));
        v_tok text := lower(coalesce(p->>'token', ''));
        v_ip text := private.client_ip_hash(); v_n int;
begin
  if length(v_name) < 2 or v_name !~ '[[:alpha:]].*[[:alpha:]]' then return jsonb_build_object('ok', false, 'reason', 'name'); end if;
  if length(private.phone10(v_ph)) < 10 then return jsonb_build_object('ok', false, 'reason', 'phone'); end if;
  if v_em !~ '^[^@\s]+@[^@\s]+\.[a-z]{2,}$' then return jsonb_build_object('ok', false, 'reason', 'email'); end if;
  if v_tok !~ '^[0-9a-f]{48}$' then return jsonb_build_object('ok', false, 'reason', 'token'); end if;
  if v_ip is not null then
    select count(*) into v_n from public.rate_limits where key = 'rd:' || v_ip and at > now() - interval '1 hour';
    if v_n >= 20 then return jsonb_build_object('ok', false, 'reason', 'too_many'); end if;
    insert into public.rate_limits (key) values ('rd:' || v_ip);
  end if;
  insert into public.readers (name, phone, email, token_hash, ip_hash)
  values (v_name, left(v_ph, 20), v_em, encode(extensions.digest(v_tok, 'sha256'), 'hex'), v_ip)
  on conflict (token_hash) do nothing;
  return jsonb_build_object('ok', true);
end $$;

-- /api/book: is this reading pass real? (the page server calls it; the answer carries the number for the watermark)
create or replace function public.reader_ok(p_token text)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare r public.readers;
begin
  if lower(coalesce(p_token, '')) !~ '^[0-9a-f]{48}$' then return jsonb_build_object('ok', false); end if;
  select * into r from public.readers where token_hash = encode(extensions.digest(lower(p_token), 'sha256'), 'hex');
  if r.id is null or r.blocked then return jsonb_build_object('ok', false); end if;
  if r.last_at is null or r.last_at < now() - interval '10 minutes' then
    update public.readers set last_at = now(), opens = opens + 1 where id = r.id;
  end if;
  return jsonb_build_object('ok', true, 'id', r.id, 'mark', right(private.phone10(r.phone), 4));
end $$;

revoke execute on function public.reader_join(jsonb), public.reader_ok(text) from public;
grant execute on function public.reader_join(jsonb), public.reader_ok(text) to anon, authenticated;
