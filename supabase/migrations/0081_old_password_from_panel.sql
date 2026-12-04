-- =====================================================================================
-- 0081 · "Old password" in the panel
-- The 34 students who got a new password by email on 4 Dec 2026: their earlier passwords were never
-- stored anywhere, so only the TA who sent one on WhatsApp has it. The TA pastes it on the student's
-- row ("Old password") and from then on both passwords work (see 0080, login_alt).
-- Sir and the manager: any student. A TA: students of their own campuses.
-- =====================================================================================
create or replace function public.alt_password_set(p_user uuid, p_pw text)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare v_role text; v_pw text := btrim(coalesce(p_pw, ''));
begin
  if not private.can_manage_student(p_user) then
    -- a parent login: allowed when the caller can manage one of that parent's children
    if not exists (select 1 from public.parent_links l where l.parent_id = p_user and private.can_manage_student(l.student_id)) then
      return jsonb_build_object('ok', false, 'reason', 'not_allowed');
    end if;
  end if;
  select role into v_role from public.profiles where id = p_user;
  if v_role not in ('student', 'parent') then return jsonb_build_object('ok', false, 'reason', 'not_allowed'); end if;
  if v_pw ~* '^mfm-2058-[a-z0-9]{4}-[a-z0-9]{4}$' then v_pw := upper(v_pw); end if;
  if length(v_pw) not between 6 and 60 then return jsonb_build_object('ok', false, 'reason', 'short'); end if;
  if exists (select 1 from auth.users u where u.id = p_user and extensions.crypt(v_pw, u.encrypted_password) = u.encrypted_password) then
    return jsonb_build_object('ok', true, 'same', true);
  end if;
  insert into private.alt_passwords (user_id, hash, note)
  values (p_user, extensions.crypt(v_pw, extensions.gen_salt('bf')), 'added in the panel')
  on conflict (user_id) do update set hash = excluded.hash, note = excluded.note, at = now();
  insert into public.activity_log (actor_id, actor_role, action, entity, entity_id, detail)
  values (auth.uid(), coalesce(private.my_role(), 'staff'), 'password.old_added', 'profile', p_user::text, '{}'::jsonb);
  return jsonb_build_object('ok', true);
end $$;
revoke all on function public.alt_password_set(uuid, text) from public;
grant execute on function public.alt_password_set(uuid, text) to authenticated;
