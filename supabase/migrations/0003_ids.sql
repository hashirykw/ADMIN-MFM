-- IDs for new accounts. Only the admin-users edge function (service role) may call this.
create or replace function public.next_login_ids(p_role text) returns jsonb
language plpgsql security definer set search_path = '' as $$
declare n bigint;
begin
  if p_role = 'student' then
    loop
      n := nextval('public.student_no');
      exit when not exists (select 1 from public.profiles where login_id in ('MFM-' || n, 'P-' || n));
    end loop;
    return jsonb_build_object('student', 'MFM-' || n, 'parent', 'P-' || n);
  elsif p_role = 'assistant' then
    loop
      n := nextval('public.assistant_no');
      exit when not exists (select 1 from public.profiles where login_id = 'TA-' || lpad(n::text, 2, '0'));
    end loop;
    return jsonb_build_object('assistant', 'TA-' || lpad(n::text, 2, '0'));
  end if;
  raise exception 'unknown role %', p_role;
end $$;
revoke execute on function public.next_login_ids(text) from public, anon, authenticated;
grant  execute on function public.next_login_ids(text) to service_role;
grant usage on sequence public.student_no, public.assistant_no to service_role;
