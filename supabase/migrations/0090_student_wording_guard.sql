-- 0090 · students and parents never see "AI": every notification to them is cleaned on the way in,
-- whichever part of the system sends it (and the ones already in their bell are cleaned once)
create or replace function private.student_wording(t text)
returns text language sql immutable set search_path = '' as $$
  select case when t is null then null else
    regexp_replace(regexp_replace(regexp_replace(regexp_replace(regexp_replace(regexp_replace(regexp_replace(t,
      '/ai-checker', '/paper-checker', 'g'),
      '\mAI[ -]?checker\M', 'paper checker', 'gi'),
      '\mChecked by (the )?AI\M', 'Checked by the MFM team', 'g'),
      '\mchecked by (the )?AI\M', 'checked by the MFM team', 'g'),
      '\mThe AI\M', 'The MFM team', 'g'),
      '\mthe AI\M', 'the MFM team', 'g'),
      '\mAI\M', 'MFM', 'g') end
$$;

create or replace function private.notifications_wording()
returns trigger language plpgsql security definer set search_path = '' as $$
begin
  if exists (select 1 from public.profiles p where p.id = new.recipient_id and p.role in ('student', 'parent')) then
    new.title := private.student_wording(new.title);
    new.body := private.student_wording(new.body);
    new.link := private.student_wording(new.link);
  end if;
  return new;
end $$;

drop trigger if exists notifications_wording on public.notifications;
create trigger notifications_wording before insert or update of title, body, link on public.notifications
  for each row execute function private.notifications_wording();

update public.notifications n set title = n.title
  where (n.title ~ '\mAI\M' or n.body ~ '\mAI\M' or n.link like '%/ai-checker%')
    and exists (select 1 from public.profiles p where p.id = n.recipient_id and p.role in ('student', 'parent'));
