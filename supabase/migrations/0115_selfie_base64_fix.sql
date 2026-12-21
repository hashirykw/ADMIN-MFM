-- 0115 · the slip checker sent every slip that came with a selfie back to Claude as "invalid base64 data":
-- Postgres encode(…, 'base64') breaks the text into 76-character lines, and the API refuses the newlines.
-- So since selfies were added, those slips were never judged (batch errored → back to waiting → resent every 15 minutes)
-- and the student never got the login email. One base64 string with no line breaks fixes it.
create or replace function public.query_selfie_b64(p_id bigint) returns text
language sql stable security definer set search_path = '' as $$
  select translate(encode(img, 'base64'), E'\n\r', '') from public.query_selfies where query_id = p_id
$$;

-- the stuck registrations go round again now; query 28 was already enrolled by hand, so it leaves the queue
update public.queries set ai_state = null, ai_batch = null where id = 28 and status = 'enrolled' and ai_state = 'sent';
update public.queries set ai_state = 'waiting', ai_batch = null where ai_state = 'sent' and status = 'new' and slip_path is not null;
