-- a fee-due student keeps their own portal (marks, results, notifications, books); lectures, notes and the AI
-- checker lock separately (get_lecture, lecture_extras and the submissions policy check status = 'active')
create or replace function private.my_role()
returns text language sql stable security definer set search_path = '' as $$
  select case when p.role in ('admin', 'assistant') and not private.aal2() then p.role || '_locked' else p.role end
  from public.profiles p where p.id = auth.uid() and (p.status = 'active' or (p.status = 'fee_due' and p.role = 'student'))
$$;

-- the website's "renew this month" form also works for a fee-due student
do $$ begin
  execute replace(pg_get_functiondef('public.renewal_query(jsonb)'::regprocedure),
    $r$pr.role = 'student' and pr.status = 'active'$r$, $r$pr.role = 'student' and pr.status in ('active', 'fee_due')$r$);
end $$;
