-- Student IDs count from 1 now (MFM-1, MFM-2, MFM-3 …; parents P-1, P-2 …), so an ID can be a single digit.
-- A parent adding a child by ID accepts any number of digits (it used to want 3 or more).
create or replace function public.add_my_child(p_login_id text)
 returns jsonb
 language plpgsql
 security definer
 set search_path to ''
as $function$
declare
  me  public.profiles%rowtype;
  kid record;
  tries int;
  norm text := upper(regexp_replace(coalesce(p_login_id, ''), '\s', '', 'g'));
begin
  select * into me from public.profiles where id = auth.uid();
  if me.id is null or me.role <> 'parent' or me.status <> 'active' then return jsonb_build_object('ok', false, 'reason', 'not_parent'); end if;
  select count(*) into tries from public.activity_log where actor_id = me.id and action = 'parent.add_child' and at > now() - interval '1 hour';
  if tries >= 10 then return jsonb_build_object('ok', false, 'reason', 'slow_down'); end if;
  insert into public.activity_log (actor_id, actor_role, action, entity, entity_id, detail)
  values (me.id, 'parent', 'parent.add_child', 'student', left(norm, 20), null);

  if norm !~ '^MFM-?\d+$' then return jsonb_build_object('ok', false, 'reason', 'format'); end if;
  norm := regexp_replace(norm, '^MFM-?', 'MFM-');
  select p.id, p.full_name, s.parent_phone into kid
    from public.profiles p join public.students s on s.id = p.id
    where p.role = 'student' and upper(p.login_id) = norm;
  if kid.id is null or me.phone is null or kid.parent_phone is null
     or right(regexp_replace(kid.parent_phone, '\D', '', 'g'), 10) <> right(regexp_replace(me.phone, '\D', '', 'g'), 10) then
    return jsonb_build_object('ok', false, 'reason', 'no_match');
  end if;
  if exists (select 1 from public.parent_links where parent_id = me.id and student_id = kid.id) then
    return jsonb_build_object('ok', false, 'reason', 'already', 'name', kid.full_name);
  end if;
  insert into public.parent_links (parent_id, student_id) values (me.id, kid.id);
  update public.activity_log set detail = jsonb_build_object('linked', true, 'student', kid.full_name)
    where id = (select max(id) from public.activity_log where actor_id = me.id and action = 'parent.add_child');
  return jsonb_build_object('ok', true, 'student_id', kid.id, 'login_id', norm, 'name', kid.full_name);
end $function$;

-- One-off on the live project (12 Nov 2026): Mysha MFM-1003 → MFM-1 (parent P-1003 → P-1),
-- Sharjeel MFM-1004 → MFM-2 (P-1004 → P-2), and the counter set so the next student is MFM-3.
-- Each login's hidden sign-in email (<id>@login.mohammadfazilmaniya.com) moved with it.
do $$
declare r record;
begin
  for r in select * from (values ('MFM-1003','MFM-1'), ('P-1003','P-1'), ('MFM-1004','MFM-2'), ('P-1004','P-2')) v(old_id, new_id) loop
    update public.profiles set login_id = r.new_id where login_id = r.old_id;
    update auth.users set email = lower(r.new_id) || '@login.mohammadfazilmaniya.com',
           raw_user_meta_data = coalesce(raw_user_meta_data, '{}'::jsonb) || jsonb_build_object('login_id', r.new_id)
     where email = lower(r.old_id) || '@login.mohammadfazilmaniya.com';
    update auth.identities set identity_data = identity_data || jsonb_build_object('email', lower(r.new_id) || '@login.mohammadfazilmaniya.com')
     where provider = 'email' and identity_data->>'email' = lower(r.old_id) || '@login.mohammadfazilmaniya.com';
  end loop;
  if exists (select 1 from public.profiles where login_id = 'MFM-2') and not exists (select 1 from public.profiles where login_id ~ '^MFM-[0-9]+$' and substring(login_id from 4)::bigint > 2 and substring(login_id from 4)::bigint < 1000) then
    perform setval('public.student_no', 2, true);
  end if;
end $$;
