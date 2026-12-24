-- 0119 · the registration form checks the campus code on the Campus step, not after the slip and selfie.
-- Answers only right or wrong, never the code. Shares submit_query's limit: 25 wrong tries an hour per connection.
create or replace function public.campus_code_check(p_campus text, p_code text) returns jsonb
language plpgsql volatile security definer set search_path = '' as $$
declare v_id uuid; v_code text := upper(regexp_replace(left(coalesce(p_code, ''), 40), '[^A-Za-z0-9]', '', 'g')); v_ip text := private.client_ip_hash(); v_n int;
begin
  if v_ip is null then return jsonb_build_object('ok', true, 'skipped', true); end if;
  select count(*) into v_n from public.rate_limits where key = 'jci:' || v_ip and at > now() - interval '1 hour';
  if v_n >= 25 then return jsonb_build_object('ok', false, 'reason', 'too_many'); end if;
  select c.id into v_id from public.campuses c
   where c.active and (lower(c.name) = lower(btrim(coalesce(p_campus, ''))) or lower(btrim(coalesce(p_campus, ''))) in (select lower(a) from unnest(c.aliases) a))
   order by (lower(c.name) = lower(btrim(coalesce(p_campus, '')))) desc limit 1;
  if v_id is null or not exists (select 1 from public.campus_codes k where k.campus_id = v_id) then return jsonb_build_object('ok', true, 'skipped', true); end if;
  if exists (select 1 from public.campus_codes k where k.campus_id = v_id and k.code = v_code) then return jsonb_build_object('ok', true); end if;
  insert into public.rate_limits (key) values ('jci:' || v_ip);
  return jsonb_build_object('ok', false, 'reason', 'join_code');
end $$;
revoke all on function public.campus_code_check(text, text) from public;
grant execute on function public.campus_code_check(text, text) to anon, authenticated;
