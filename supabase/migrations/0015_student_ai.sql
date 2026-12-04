-- 0015 · one student's AI checks this month, for Sir's student profile (Sir only)
create or replace function public.student_ai(p_student uuid) returns jsonb
language sql stable security definer set search_path = '' as $$
  select case when private.is_admin() then jsonb_build_object('ok', true,
    'used', private.ai_used(p_student), 'limit', private.ai_limit_for(p_student),
    'custom', (select ai_limit is not null from public.students where id = p_student),
    'default', private.ai_setting('ai_limit_default', '10')::int)
  else jsonb_build_object('ok', false) end
$$;
revoke execute on function public.student_ai(uuid) from public, anon;
grant execute on function public.student_ai(uuid) to authenticated;
