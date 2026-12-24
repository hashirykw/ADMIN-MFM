-- 0121 · Login emails: parents too, and what happens when the day's emails run low
-- Level 1 (plenty left): student and parent are both emailed.
-- Level 2 (mail_parent_min or fewer left): parents go on WhatsApp, students are still emailed.
-- Level 3 (mail_manual_min or fewer left): only logins the AI makes are emailed; the team sends its own on WhatsApp.
insert into private.settings (key, value) values ('mail_parent_min', '35'), ('mail_manual_min', '15') on conflict (key) do nothing;

alter table public.mail_out add column if not exists claimed_at timestamptz;
alter table public.queries add column if not exists parent_mail text;
alter table public.queries drop constraint if exists queries_parent_mail_check;
alter table public.queries add constraint queries_parent_mail_check check (parent_mail is null or parent_mail in ('queued', 'sent', 'whatsapp', 'done'));

create or replace function private.mail_room() returns jsonb
language sql stable security definer set search_path to '' as $$
  with n as (select greatest(0, private.ai_setting('mail_day_cap', '90')::int
      - (select count(*) from public.mail_out where state = 'sent'
          and sent_at >= date_trunc('day', now() at time zone 'Asia/Karachi') at time zone 'Asia/Karachi')
      - (select count(*) from public.mail_out where state = 'queued'))::int as l)
  select jsonb_build_object('left', l, 'level',
    case when l <= private.ai_setting('mail_manual_min', '15')::int then 3
         when l <= private.ai_setting('mail_parent_min', '35')::int then 2 else 1 end) from n
$$;
revoke execute on function private.mail_room() from public, anon, authenticated;

create or replace function public.mail_level() returns jsonb
language plpgsql stable security definer set search_path to '' as $$
begin
  if coalesce(auth.role(), '') <> 'service_role' and not (private.is_admin() or private.is_assistant()) then return null; end if;
  return private.mail_room();
end $$;
revoke execute on function public.mail_level() from public, anon;
grant execute on function public.mail_level() to authenticated, service_role;

-- one sender at a time per email, so the panel and the 15-minute job never send the same one twice
create or replace function public.mail_claim(p_id bigint) returns boolean
language plpgsql security definer set search_path to '' as $$
begin
  update public.mail_out set claimed_at = now()
   where id = p_id and state = 'queued' and (claimed_at is null or claimed_at < now() - interval '3 minutes');
  return found;
end $$;
revoke execute on function public.mail_claim(bigint) from public, anon, authenticated;
grant execute on function public.mail_claim(bigint) to service_role;

-- the team marks a parent's login as sent on WhatsApp
create or replace function public.parent_login_sent(p_query bigint) returns jsonb
language plpgsql security definer set search_path to '' as $$
declare q public.queries;
begin
  select * into q from public.queries where id = p_query;
  if q.id is null or not (private.is_admin() or (private.is_assistant() and (q.assigned_to = auth.uid() or q.campus_id in (select private.my_campus_ids())))) then
    return jsonb_build_object('ok', false);
  end if;
  perform set_config('xa.system', '1', true);
  update public.queries set parent_mail = 'done' where id = p_query and parent_mail = 'whatsapp';
  perform set_config('xa.system', '', true);
  return jsonb_build_object('ok', true);
end $$;
revoke execute on function public.parent_login_sent(bigint) from public, anon;
grant execute on function public.parent_login_sent(bigint) to authenticated;

-- only the server changes parent_mail
do $$
declare d text := pg_get_functiondef('private.query_verify_guard()'::regprocedure); a text := 'new.mail_note := old.mail_note;';
begin
  if position('parent_mail' in d) > 0 then return; end if;
  if position(a in d) = 0 then raise exception 'query_verify_guard: anchor not found'; end if;
  execute replace(d, a, a || ' new.parent_mail := old.parent_mail;');
end $$;

-- parents of students the AI enrolled were never sent anything: list them for the team (not the ones already signing in)
update public.queries q set parent_mail = 'whatsapp'
 where q.status = 'enrolled' and q.auto_approved and q.parent_mail is null and coalesce(q.purpose, '') <> 'renew' and q.student_id is not null
   and exists (select 1 from public.parent_links l join public.profiles p on p.id = l.parent_id where l.student_id = q.student_id and p.last_seen_at is null);
