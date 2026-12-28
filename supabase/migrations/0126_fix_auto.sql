-- 28 Dec 2026: when the slip check says a slip is clearly wrong (not a payment, unpaid voucher, old month), the student is emailed the "send it again" link by itself.
-- Once per form; "doubtful", "sent before" and "other campus" stay with the team. The last emails of the day are kept for logins.
-- Switch off: update private.settings set value = 'off' where key = 'fix_auto';
insert into private.settings (key, value) values ('fix_auto', 'on'), ('fix_auto_from', now()::text) on conflict (key) do nothing;

create or replace function private.fix_auto() returns int language plpgsql security definer set search_path to '' as $$
declare q record; v_token text; v_n int := 0; v_room int;
begin
  if private.ai_setting('fix_auto', 'off') <> 'on' or to_regnamespace('net') is null then return 0; end if;
  v_room := (private.mail_room()->>'left')::int - private.ai_setting('mail_manual_min', '15')::int;
  if v_room < 1 then return 0; end if;
  for q in select x.id, x.student_id, x.email, x.ai_state from public.queries x
            where x.kind = 'existing' and x.status in ('new', 'contacted') and (x.student_id is null or x.purpose = 'renew')
              and x.ai_state in ('not_slip', 'unpaid', 'old') and x.ai ? 'type' and x.verify_state is distinct from 'rejected'
              and x.ai_at > private.ai_setting('fix_auto_from', now()::text)::timestamptz
              and x.email ~ '^[^\s@]+@[^\s@]+\.[^\s@]{2,}$'
              and not exists (select 1 from public.fix_requests f where f.query_id = x.id)
            order by x.ai_at limit least(v_room, 10) for update of x skip locked
  loop
    v_token := replace(gen_random_uuid()::text || gen_random_uuid()::text, '-', '');
    insert into public.fix_requests (query_id, student_id, items, note, token_hash, to_email)
    values (q.id, q.student_id, array['slip'],
            case q.ai_state when 'unpaid' then 'What you sent shows the fee still due. Send the paid receipt, the stamped copy or the transfer screenshot.'
                            when 'old' then 'What you sent is from an earlier month. Send this month''s payment.'
                            else 'We couldn''t see a payment in what you sent. Send a clear photo of this month''s receipt, transfer or fee card page, not the card''s cover.' end,
            encode(sha256(convert_to(v_token, 'UTF8')), 'hex'), q.email);
    execute 'select net.http_post(url := $1, body := $2, headers := $3, timeout_milliseconds := 40000)'
      using 'https://xgrqzlfmnkdosbaahkvn.supabase.co/functions/v1/fix-item', jsonb_build_object('a', 'mail', 't', v_token), jsonb_build_object('Content-Type', 'application/json');
    insert into public.activity_log (actor_id, actor_role, action, entity, entity_id, detail) values (null, 'system', 'fix.asked', 'query', q.id::text, jsonb_build_object('items', array['slip'], 'auto', true));
    v_n := v_n + 1;
  end loop;
  return v_n;
end $$;
revoke all on function private.fix_auto() from public, anon, authenticated;
select cron.schedule('fix-auto', '4-59/5 * * * *', 'select private.fix_auto()');
