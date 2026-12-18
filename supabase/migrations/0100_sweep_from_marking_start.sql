-- The 12-minute safety sweep (private.ai_sweep) used to count from created_at, the time the paper was uploaded.
-- A paper that waited in the half-price queue (or was sent again later) and was then checked could be swept to
-- Sir while the checker was still working on it: the check was paid for but the result was thrown away
-- (finish() only saves while status = 'marking'). Now each paper records marking_at, the moment checking
-- actually started, and the sweep counts from that.

alter table public.submissions add column if not exists marking_at timestamptz;

-- set when a paper is added, when it goes (back) to 'marking', and when it leaves the queue to be checked now.
-- Nobody else can change it.
create or replace function public.submission_marking_at()
returns trigger language plpgsql security definer set search_path to '' as $$
begin
  if tg_op = 'INSERT' then
    new.marking_at := now();
  elsif new.status = 'marking' and (old.status is distinct from 'marking'
        or (old.batch_state is not null and new.batch_state is null)) then
    new.marking_at := now();
  else
    new.marking_at := old.marking_at;
  end if;
  return new;
end $$;
revoke execute on function public.submission_marking_at() from public, anon, authenticated;

drop trigger if exists submissions_zmark on public.submissions;
-- BEFORE triggers run in name order: after submissions_guard (which sets status / batch_state on insert)
create trigger submissions_zmark before insert or update on public.submissions
  for each row execute function public.submission_marking_at();

create or replace function private.ai_sweep()
returns void language plpgsql security definer set search_path to '' as $$
begin
  perform set_config('xa.system', '1', true);
  update public.ai_usage u set pending = false, ok = false, note = 'timed out'
  where u.pending and u.at < now() - interval '12 minutes'
    and not exists (select 1 from public.submissions s where s.id = u.submission_id and s.batch_state = 'sent');
  update public.submissions s set batch_state = 'queued', batch_tries = s.batch_tries + 1
  where s.status = 'marking' and s.batch_state is null and s.mode = 'test' and not s.by_sir
    and coalesce(s.marking_at, s.created_at) < now() - interval '12 minutes' and s.batch_tries < 3;
  update public.submissions s set status = 'pending_review', ai_counted = false
  where s.status = 'marking' and s.batch_state is null and not s.mock_wait
    and coalesce(s.marking_at, s.created_at) < now() - interval '12 minutes';
  update public.submissions s set recheck_state = 'failed'
  where s.recheck_state = 'running' and s.recheck_at < now() - interval '12 minutes';
  perform set_config('xa.system', '', true);
end $$;
revoke execute on function private.ai_sweep() from public, anon, authenticated;
