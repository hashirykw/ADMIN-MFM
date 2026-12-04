-- =====================================================================================
-- 0045 · Two devices that keep working
--   A student's 2 devices are counted by an ID each browser keeps. If that browser's data is cleared
--   (or a phone's home-screen app keeps its own copy), the same phone or laptop comes back with a new ID
--   and would be refused as a 3rd device. Now, when the limit is reached and one of the student's devices
--   is the same kind (same label, e.g. "Android · Chrome"), the new ID takes its place instead.
--   At most once a week per student, so an ID still can't be passed around between friends.
-- =====================================================================================
alter table public.students add column if not exists device_swap_at timestamptz;

create or replace function public.register_device(p_device text, p_label text default null) returns jsonb
language plpgsql security definer set search_path to ''
as $$
declare v_max int; v_n int; v_swap timestamptz; v_old text; v_label text := left(p_label, 80);
begin
  if private.my_role() is distinct from 'student' then return jsonb_build_object('ok', true); end if;
  if p_device is null or length(p_device) not between 16 and 80 then return jsonb_build_object('ok', false, 'reason', 'device'); end if;
  update public.student_devices set last_at = now(), label = coalesce(v_label, label)
   where student_id = auth.uid() and device_id = p_device;
  if found then return jsonb_build_object('ok', true); end if;
  select coalesce(s.max_devices, 2), s.device_swap_at into v_max, v_swap from public.students s where s.id = auth.uid();
  select count(*) into v_n from public.student_devices where student_id = auth.uid();
  if v_n < v_max then
    insert into public.student_devices (student_id, device_id, label) values (auth.uid(), p_device, v_label);
    insert into public.activity_log (actor_id, actor_role, action, entity, entity_id, detail)
    values (auth.uid(), 'student', 'device.added', 'student', auth.uid()::text, jsonb_build_object('label', v_label, 'count', v_n + 1));
    return jsonb_build_object('ok', true, 'new', true);
  end if;
  -- full: the same phone or laptop coming back with a new ID takes its old place (once a week)
  if v_label is not null and (v_swap is null or v_swap < now() - interval '7 days') then
    select d.device_id into v_old from public.student_devices d
     where d.student_id = auth.uid() and d.label = v_label order by d.last_at asc nulls first limit 1;
    if v_old is not null then
      update public.student_devices set device_id = p_device, last_at = now() where student_id = auth.uid() and device_id = v_old;
      update public.students set device_swap_at = now() where id = auth.uid();
      insert into public.activity_log (actor_id, actor_role, action, entity, entity_id, detail)
      values (auth.uid(), 'student', 'device.replaced', 'student', auth.uid()::text, jsonb_build_object('label', v_label));
      return jsonb_build_object('ok', true, 'replaced', true);
    end if;
  end if;
  return jsonb_build_object('ok', false, 'reason', 'device_limit', 'max', v_max);
end $$;
