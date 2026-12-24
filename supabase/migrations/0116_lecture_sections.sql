-- 0116 · every lecture knows its section (1.1 to 2.4) from its topic.
-- lectures.section decides what a section buyer can open (private.lecture_open, 0092), but neither the lecture form
-- nor "Paste many" ever filled it in, so a section buyer would have seen none of the lectures they paid for.
create or replace function private.lecture_section_of(p_topic text)
returns text language sql immutable set search_path = '' as $$
  select case lower(translate(btrim(coalesce(p_topic, '')), '’‘`', ''''''''))
    when '15 passages of the holy qur''an' then '1.1'
    when 'qur''anic passages' then '1.1'
    when 'history & importance of the qur''an' then '1.2'
    when 'history and importance of the qur''an' then '1.2'
    when 'the life of the holy prophet ﷺ' then '1.3'
    when 'life of the prophet' then '1.3'
    when 'the first islamic community' then '1.4'
    when '20 hadiths of the holy prophet ﷺ' then '2.1'
    when 'the hadiths' then '2.1'
    when 'history & importance of hadith' then '2.2'
    when 'history and importance of the hadith' then '2.2'
    when 'the 4 rightly guided caliphs' then '2.3'
    when 'the rightly guided caliphs' then '2.3'
    when 'articles of faith, jihad & pillars of islam' then '2.4'
    when 'articles of faith and pillars of islam' then '2.4'
  end
$$;

create or replace function private.lecture_set_section() returns trigger
language plpgsql set search_path = '' as $$
begin
  if tg_op = 'INSERT' then new.section := coalesce(new.section, private.lecture_section_of(new.topic));
  elsif new.topic is distinct from old.topic and new.section is not distinct from old.section then
    new.section := private.lecture_section_of(new.topic);
  end if;
  return new;
end $$;
drop trigger if exists lectures_set_section on public.lectures;
create trigger lectures_set_section before insert or update of topic on public.lectures
  for each row execute function private.lecture_set_section();

update public.lectures set section = private.lecture_section_of(topic)
 where section is null and private.lecture_section_of(topic) is not null;
