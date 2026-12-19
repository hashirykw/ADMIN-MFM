-- 0105 · Class chat is private by default (19 Dec 2026)
-- A student sees only their own messages and the team's replies; the team sees everything.
-- Sir (admin) can switch "Show the chat to students" on for a class (live_chat_public), then everyone sees all messages.
alter table public.live_classes add column if not exists chat_public boolean not null default false;

drop policy if exists live_chat_read on public.live_chat;
create policy live_chat_read on public.live_chat for select to authenticated using (
  private.live_staff()
  or (private.live_can_watch(live_id)
      and (user_id = auth.uid() or staff or exists (select 1 from public.live_classes l where l.id = live_id and l.chat_public))));

create or replace function public.live_chat_public(p_id uuid, p_public boolean) returns jsonb
language plpgsql security definer set search_path to '' as $$
begin
  if not private.is_admin() then return jsonb_build_object('ok', false, 'reason', 'not_allowed'); end if;
  update public.live_classes set chat_public = p_public where id = p_id;
  if not found then return jsonb_build_object('ok', false, 'reason', 'none'); end if;
  return jsonb_build_object('ok', true, 'public', p_public);
end $$;
revoke execute on function public.live_chat_public(uuid, boolean) from public, anon;
grant execute on function public.live_chat_public(uuid, boolean) to authenticated, service_role;
