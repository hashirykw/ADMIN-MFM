-- Every attendance mark reaches the parents, not only a streak of 3 absences.
-- Present, late or absent: one notification per child per class (bell in the parent portal, and a
-- lock-screen alert on any phone that turned alerts on). Changing a mark sends an "Update".
-- Clearing a mark, re-saving the same mark, or editing a class older than 7 days stays silent.
-- The 3-absences-in-a-row alert (check_absences) still goes out on top of this.
create or replace function public.attendance_tell_parents() returns trigger
language plpgsql security definer set search_path = '' as $$
declare
  v_name text; v_day text; v_title text; v_body text; v_kind text; r record;
  v_today date := (now() at time zone 'Asia/Karachi')::date;
begin
  if tg_op = 'UPDATE' and old.status is not distinct from new.status then return null; end if;
  if new.status not in ('present', 'absent', 'late') then return null; end if;
  if new.class_date < v_today - 7 or new.class_date > v_today then return null; end if;

  select split_part(trim(p.full_name), ' ', 1) into v_name from public.profiles p where p.id = new.student_id;
  v_name := initcap(coalesce(nullif(v_name, ''), 'Your child'));
  v_day := case when new.class_date = v_today then 'today'
                when new.class_date = v_today - 1 then 'yesterday'
                else 'on ' || to_char(new.class_date, 'FMDy DD Mon') end;

  if new.status = 'present' then
    v_kind := 'attendance'; v_title := v_name || ' was in class ' || v_day;
    v_body := 'Marked present by Sir Fazil''s team.';
  elsif new.status = 'late' then
    v_kind := 'late'; v_title := v_name || ' came late to class ' || v_day;
    v_body := 'Marked late by Sir Fazil''s team.';
  else
    v_kind := 'absence'; v_title := v_name || ' was absent ' || v_day;
    v_body := 'If this isn''t right, message Sir Fazil''s team on WhatsApp.';
  end if;
  if tg_op = 'UPDATE' and old.status is not null then
    v_title := 'Update: ' || v_title;
  end if;

  for r in select l.parent_id from public.parent_links l join public.profiles p on p.id = l.parent_id and p.status = 'active'
           where l.student_id = new.student_id loop
    perform public.notify(r.parent_id, v_kind, v_title, v_body, '/parent#attendance');
  end loop;
  return null;
end $$;
revoke execute on function public.attendance_tell_parents() from public, anon, authenticated;

drop trigger if exists attendance_tell_parents on public.attendance;
create trigger attendance_tell_parents after insert or update of status on public.attendance
  for each row execute function public.attendance_tell_parents();
