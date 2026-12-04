-- Lectures: Sir ticks every course a lecture belongs to (one lecture can go to 2058 and 0493 at once),
-- notes whether it is public or unlisted on YouTube, and the video id never travels to a student in plain text.

alter table public.lectures
  add column if not exists courses text[] not null default array['2058','0493'],
  add column if not exists yt_kind text not null default 'unlisted';

alter table public.lectures drop constraint if exists lectures_courses_check;
alter table public.lectures add constraint lectures_courses_check
  check (cardinality(courses) between 1 and 2 and courses <@ array['2058','0493']);
alter table public.lectures drop constraint if exists lectures_yt_kind_check;
alter table public.lectures add constraint lectures_yt_kind_check check (yt_kind in ('public','unlisted'));

-- old rows: the single syllabus becomes the course list
update public.lectures set courses = case when syllabus = 'all' then array['2058','0493'] else array[syllabus] end;

-- the old single "syllabus" column follows the ticks, so anything still reading it stays right
create or replace function private.lecture_sync()
returns trigger language plpgsql set search_path to '' as $$
begin
  new.courses := array(select distinct c from unnest(new.courses) c order by 1);
  new.syllabus := case when cardinality(new.courses) = 4 then 'all' else new.courses[1] end;
  return new;
end $$;
drop trigger if exists lectures_sync on public.lectures;
create trigger lectures_sync before insert or update on public.lectures for each row execute function private.lecture_sync();

-- the id goes out scrambled with a fresh random key every time: the network tab shows noise, not a YouTube link
create or replace function private.veil(p text)
returns text language plpgsql volatile set search_path to '' as $$
declare k bytea := extensions.gen_random_bytes(12); b bytea := convert_to(p, 'UTF8'); i int;
begin
  for i in 0 .. length(b) - 1 loop
    b := set_byte(b, i, get_byte(b, i) # get_byte(k, i % 12));
  end loop;
  return translate(encode(k || b, 'base64'), E'+/=\n', '-_');
end $$;

create or replace function public.get_lecture(p_lecture uuid, p_device text)
 returns jsonb language plpgsql security definer set search_path to '' as $function$
declare v_l public.lectures; v_p public.profiles; v_syl text; v_recent int;
begin
  select * into v_p from public.profiles where id = auth.uid();
  if v_p.id is null then return jsonb_build_object('ok', false, 'reason', 'no_student'); end if;
  if v_p.status <> 'active' then return jsonb_build_object('ok', false, 'reason', 'paused'); end if;
  select * into v_l from public.lectures where id = p_lecture;
  if v_l.id is null or (not v_l.published and v_p.role <> 'admin') then return jsonb_build_object('ok', false, 'reason', 'no_lecture'); end if;
  if v_p.role = 'student' then
    if not exists (select 1 from public.student_devices d where d.student_id = v_p.id and d.device_id = p_device) then
      return jsonb_build_object('ok', false, 'reason', 'device');
    end if;
    select s.syllabus into v_syl from public.students s where s.id = v_p.id;
    if v_syl is null or not (v_syl = any (v_l.courses)) then return jsonb_build_object('ok', false, 'reason', 'wrong_syllabus'); end if;
    select count(*) into v_recent from public.rate_limits where key = 'lec:' || v_p.id and at > now() - interval '1 hour';
    if v_recent >= 40 then return jsonb_build_object('ok', false, 'reason', 'too_many'); end if;
    insert into public.rate_limits (key) values ('lec:' || v_p.id);
    insert into public.lecture_views (student_id, lecture_id) values (v_p.id, v_l.id)
      on conflict (student_id, lecture_id) do update set opens = public.lecture_views.opens + 1, last_at = now();
    update public.student_devices set last_at = now() where student_id = v_p.id and device_id = p_device;
  elsif v_p.role <> 'admin' then
    return jsonb_build_object('ok', false, 'reason', 'no_student');
  end if;
  return jsonb_build_object('ok', true, 'id', v_l.id, 'topic', v_l.topic, 'title', v_l.title,
    'minutes', v_l.minutes, 'v', private.veil(v_l.youtube_id), 'student_id', v_p.login_id, 'name', v_p.full_name);
end $function$;

-- the old one-argument version handed out the plain id without the device check: gone
drop function if exists public.get_lecture(uuid);

create or replace function public.my_lectures()
 returns table(id uuid, syllabus text, topic text, title text, minutes integer, sort integer, watched boolean)
 language sql stable security definer set search_path to '' as $function$
  select l.id, l.syllabus, l.topic, l.title, l.minutes, l.sort,
         exists (select 1 from public.lecture_views v where v.lecture_id = l.id and v.student_id = auth.uid())
  from public.lectures l
  where l.published
    and private.my_role() = 'student'
    and (select s.syllabus from public.students s where s.id = auth.uid()) = any (l.courses)
  order by l.topic, l.sort, l.title
$function$;

create or replace function public.lecture_new()
 returns trigger language plpgsql security definer set search_path to '' as $function$
declare r record;
begin
  if new.published and (tg_op = 'INSERT' or not old.published) then
    for r in select st.id from public.students st join public.profiles p on p.id = st.id and p.status = 'active'
             where st.syllabus = any (new.courses) loop
      perform public.notify(r.id, 'lecture', 'New lecture: ' || new.title, new.topic, '/portal#lectures');
    end loop;
  end if;
  return null;
end $function$;

revoke all on function private.veil(text) from public;
grant execute on function public.get_lecture(uuid, text) to authenticated;
grant execute on function public.my_lectures() to authenticated;
