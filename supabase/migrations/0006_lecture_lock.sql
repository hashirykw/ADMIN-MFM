-- Lecture lock (same approach as the SMK site).
-- The YouTube id of an unlisted lecture is never readable from the lectures table by
-- anyone except Sir. Students get a list WITHOUT ids (my_lectures), and one id at a time
-- from get_lecture, only when they are signed in, active, and on that syllabus.
-- Every open is counted so Sir can see who watched what, and heavy scraping is refused.

alter policy lec_read on public.lectures using (private.is_admin());   -- table rows are now Sir-only

create table public.lecture_views (
  student_id  uuid not null references public.students(id) on delete cascade,
  lecture_id  uuid not null references public.lectures(id) on delete cascade,
  opens       int  not null default 1,
  first_at    timestamptz not null default now(),
  last_at     timestamptz not null default now(),
  primary key (student_id, lecture_id)
);
create index on public.lecture_views (lecture_id);
alter table public.lecture_views enable row level security;
create policy lv_admin on public.lecture_views for select to authenticated using (private.is_admin());
revoke insert, update, delete on public.lecture_views from anon, authenticated;

-- the student's lecture list: titles only, no video ids
create or replace function public.my_lectures() returns table (
  id uuid, syllabus text, topic text, title text, minutes int, sort int, watched boolean)
language sql stable security definer set search_path = '' as $$
  select l.id, l.syllabus, l.topic, l.title, l.minutes, l.sort,
         exists (select 1 from public.lecture_views v where v.lecture_id = l.id and v.student_id = auth.uid())
  from public.lectures l
  where l.published
    and private.my_role() = 'student'
    and (l.syllabus = 'all' or l.syllabus = (select s.syllabus from public.students s where s.id = auth.uid()))
  order by l.topic, l.sort, l.title
$$;

-- one lecture, with its video id and the watermark text, for one allowed student
create or replace function public.get_lecture(p_lecture uuid) returns jsonb
language plpgsql security definer set search_path = '' as $$
declare v_l public.lectures; v_p public.profiles; v_syl text; v_recent int;
begin
  select * into v_p from public.profiles where id = auth.uid();
  if v_p.id is null then return jsonb_build_object('ok', false, 'reason', 'no_student'); end if;
  if v_p.status <> 'active' then return jsonb_build_object('ok', false, 'reason', 'paused'); end if;

  select * into v_l from public.lectures where id = p_lecture;
  if v_l.id is null or (not v_l.published and v_p.role <> 'admin') then
    return jsonb_build_object('ok', false, 'reason', 'no_lecture');
  end if;

  if v_p.role = 'student' then
    select s.syllabus into v_syl from public.students s where s.id = v_p.id;
    if v_l.syllabus <> 'all' and v_l.syllabus is distinct from v_syl then
      return jsonb_build_object('ok', false, 'reason', 'wrong_syllabus');
    end if;
    -- a real student opens a handful of lectures an hour; a script trying to harvest ids opens dozens
    select count(*) into v_recent from public.rate_limits where key = 'lec:' || v_p.id and at > now() - interval '1 hour';
    if v_recent >= 40 then return jsonb_build_object('ok', false, 'reason', 'too_many'); end if;
    insert into public.rate_limits (key) values ('lec:' || v_p.id);
    insert into public.lecture_views (student_id, lecture_id) values (v_p.id, v_l.id)
      on conflict (student_id, lecture_id) do update set opens = public.lecture_views.opens + 1, last_at = now();
  elsif v_p.role <> 'admin' then
    return jsonb_build_object('ok', false, 'reason', 'no_student');   -- assistants and parents don't get videos
  end if;

  return jsonb_build_object('ok', true, 'id', v_l.id, 'syllabus', v_l.syllabus, 'topic', v_l.topic,
    'title', v_l.title, 'minutes', v_l.minutes, 'video', v_l.youtube_id,
    'student_id', v_p.login_id, 'name', v_p.full_name);
end $$;

revoke execute on function public.my_lectures()     from public, anon;
revoke execute on function public.get_lecture(uuid) from public, anon;
grant  execute on function public.my_lectures()     to authenticated;
grant  execute on function public.get_lecture(uuid) to authenticated;
