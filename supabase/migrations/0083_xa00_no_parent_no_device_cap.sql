-- =====================================================================================
-- 0083 · MFM-00 (students.demo, Sir's own account): no parent number needed, no device cap.
-- The first tap on "Portal" made the login but its student row was refused by these two rules,
-- so the portal had nothing to show. Both rules now skip the demo account.
-- =====================================================================================
create or replace function private.student_phones_guard()
returns trigger language plpgsql security definer set search_path = '' as $$
declare v_own text;
begin
  if new.demo then return new; end if;
  select pr.phone into v_own from public.profiles pr where pr.id = new.id;
  if tg_op = 'INSERT' and (new.parent_phone is null or length(private.phone10(new.parent_phone)) < 10) then
    raise exception 'parent_phone_needed' using errcode = 'P0001', hint = 'Add the parent''s number.';
  end if;
  if new.parent_phone is not null and v_own is not null and private.phone10(new.parent_phone) = private.phone10(v_own) then
    raise exception 'same_phone' using errcode = 'P0001', hint = 'The parent''s number must be different from the student''s.';
  end if;
  return new;
end $$;

alter table public.students drop constraint if exists students_max_devices_check;
alter table public.students add constraint students_max_devices_check check ((max_devices between 1 and 10) or demo);

insert into public.students (id, syllabus, campus_id, demo, max_devices, note)
select p.id, '2058', (select id from public.campuses where kind = 'direct' and active limit 1), true, 1000, 'Sir Fazil''s own portal account (opened from the panel)'
  from public.profiles p where p.login_id = 'MFM-00' and not exists (select 1 from public.students s where s.id = p.id);
