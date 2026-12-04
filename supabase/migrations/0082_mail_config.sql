-- 0082 · where login emails go out from: Sir's Gmail (his Apps Script web app) when gmail_hook_url and
-- gmail_hook_secret are set in private.settings. Only the server functions can read them. The values are
-- set by hand in the SQL editor, never in this repo.
create or replace function public.mail_config() returns jsonb
language sql stable security definer set search_path to '' as $$
  select jsonb_build_object('gmail_url', nullif(private.ai_setting('gmail_hook_url', ''), ''),
                            'gmail_secret', nullif(private.ai_setting('gmail_hook_secret', ''), ''))
$$;
revoke execute on function public.mail_config() from public, anon, authenticated;
grant execute on function public.mail_config() to service_role;
