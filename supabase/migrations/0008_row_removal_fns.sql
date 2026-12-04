-- 0008 · the four functions that remove rows (split from 0007 so each can be confirmed on its own)
-- forget all of a student's devices (new phone, lost phone); they register again on next sign-in
create or replace function public.reset_devices(p_student uuid, p_device text default null) returns jsonb
language plpgsql security definer set search_path = '' as $$
begin
  if not private.can_manage_student(p_student) then return jsonb_build_object('ok', false, 'reason', 'not_allowed'); end if;
  delete from public.student_devices where student_id = p_student and (p_device is null or device_id = p_device);
  insert into public.activity_log (actor_id, actor_role, action, entity, entity_id, detail)
  values (auth.uid(), private.my_role(), 'devices.reset', 'student', p_student::text, jsonb_build_object('one', p_device is not null));
  return jsonb_build_object('ok', true);
end $$;

-- ================================================================== E. phone push
-- a browser hands us its push address; one address belongs to one signed-in person at a time
create or replace function public.save_push(p_endpoint text, p_p256dh text, p_auth text) returns jsonb
language plpgsql security definer set search_path = '' as $$
begin
  if auth.uid() is null or private.my_role() is null then return jsonb_build_object('ok', false); end if;
  if p_endpoint !~ '^https://' or length(p_endpoint) > 1000 or length(p_p256dh) > 200 or length(p_auth) > 100 then return jsonb_build_object('ok', false); end if;
  delete from public.push_subscriptions where endpoint = p_endpoint;
  insert into public.push_subscriptions (profile_id, endpoint, p256dh, auth) values (auth.uid(), p_endpoint, p_p256dh, p_auth);
  delete from public.push_subscriptions where profile_id = auth.uid() and id not in
    (select id from public.push_subscriptions where profile_id = auth.uid() order by created_at desc limit 6);
  return jsonb_build_object('ok', true);
end $$;

create or replace function public.drop_push(p_endpoint text) returns void
language sql security definer set search_path = '' as $$
  delete from public.push_subscriptions where endpoint = p_endpoint and profile_id = auth.uid()
$$;

create or replace function public.push_gone(p_endpoint text) returns void
language sql security definer set search_path = '' as $$ delete from public.push_subscriptions where endpoint = p_endpoint $$;

revoke execute on function public.reset_devices(uuid, text), public.save_push(text, text, text), public.drop_push(text) from public, anon;
grant execute on function public.reset_devices(uuid, text), public.save_push(text, text, text), public.drop_push(text) to authenticated;
revoke execute on function public.push_gone(text) from public, anon, authenticated;
grant execute on function public.push_gone(text) to service_role;
