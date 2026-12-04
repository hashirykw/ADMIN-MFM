-- =====================================================================================
-- 0011 · a parent adds another child themselves
-- The parent types the child's student ID (MFM-1234). It is linked only if Sir's team registered
-- that student with THIS parent's phone number (last 10 digits match), so nobody can attach a
-- stranger's child by guessing IDs. 10 tries an hour per parent.
-- =====================================================================================
create or replace function public.add_my_child(p_login_id text) returns jsonb
language plpgsql volatile security definer set search_path = '' as $$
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

  if norm !~ '^MFM-?\d{3,}$' then return jsonb_build_object('ok', false, 'reason', 'format'); end if;
  norm := regexp_replace(norm, '^MFM-?', 'MFM-');
  select p.id, p.full_name, s.parent_phone into kid
    from public.profiles p join public.students s on s.id = p.id
    where p.role = 'student' and upper(p.login_id) = norm;
  -- not found and "registered with another number" give the same answer, so IDs can't be probed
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
end $$;
revoke all on function public.add_my_child(text) from public, anon;
grant execute on function public.add_my_child(text) to authenticated;
