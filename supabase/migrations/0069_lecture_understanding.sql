-- 0069 · after a lecture (or a notes-only class) the student marks how well they understood it, 1 to 5,
-- with an optional remark. Sir (and the manager) see every lecture's average and the remarks in the panel.
create table if not exists public.lecture_feedback (
  student_id uuid not null references public.students(id) on delete cascade,
  lecture_id uuid not null references public.lectures(id) on delete cascade,
  stars smallint not null check (stars between 1 and 5),
  remark text check (remark is null or length(remark) <= 600),
  at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  primary key (student_id, lecture_id)
);
alter table public.lecture_feedback enable row level security;
do $$ begin
  if not exists (select 1 from pg_policies where tablename = 'lecture_feedback' and policyname = 'lf_admin_read') then
    create policy lf_admin_read on public.lecture_feedback for select to authenticated using (private.is_admin());
  end if;
  if not exists (select 1 from pg_policies where tablename = 'lecture_feedback' and policyname = 'lf_own_read') then
    create policy lf_own_read on public.lecture_feedback for select to authenticated using (student_id = auth.uid());
  end if;
end $$;
create index if not exists lecture_feedback_lecture on public.lecture_feedback (lecture_id, updated_at desc);

create or replace function public.lecture_rate(p_lecture uuid, p_stars int, p_remark text default null) returns jsonb
language plpgsql security definer set search_path to ''
as $$
declare v_p public.profiles; v_l public.lectures; v_syl text; v_r text := nullif(btrim(left(coalesce(p_remark, ''), 600)), '');
begin
  select * into v_p from public.profiles where id = auth.uid();
  if v_p.id is null or v_p.role <> 'student' then return jsonb_build_object('ok', false, 'reason', 'no_student'); end if;
  if v_p.status <> 'active' then return jsonb_build_object('ok', false, 'reason', 'paused'); end if;
  if p_stars is null or p_stars not between 1 and 5 then return jsonb_build_object('ok', false, 'reason', 'stars'); end if;
  select * into v_l from public.lectures where id = p_lecture and published;
  if v_l.id is null then return jsonb_build_object('ok', false, 'reason', 'no_lecture'); end if;
  select s.syllabus into v_syl from public.students s where s.id = v_p.id;
  if v_syl is null or not (v_syl = any (v_l.courses)) then return jsonb_build_object('ok', false, 'reason', 'wrong_syllabus'); end if;
  if (select count(*) from public.rate_limits where key = 'lrate:' || v_p.id and at > now() - interval '1 hour') >= 60 then
    return jsonb_build_object('ok', false, 'reason', 'too_many');
  end if;
  insert into public.rate_limits (key) values ('lrate:' || v_p.id);
  insert into public.lecture_feedback (student_id, lecture_id, stars, remark) values (v_p.id, v_l.id, p_stars, v_r)
  on conflict (student_id, lecture_id) do update set stars = excluded.stars, remark = excluded.remark, updated_at = now();
  return jsonb_build_object('ok', true, 'stars', p_stars, 'remark', v_r);
end $$;

-- the student's list now carries their own mark and remark
create or replace function public.my_lessons() returns jsonb
language sql stable security definer set search_path to ''
as $$
  select coalesce(jsonb_agg(jsonb_build_object('id', l.id, 'topic', l.topic, 'title', l.title, 'minutes', l.minutes, 'sort', l.sort,
      'kind', l.kind, 'notes', jsonb_array_length(l.notes), 'classwork', l.classwork is not null,
      'watched', exists (select 1 from public.lecture_views v where v.lecture_id = l.id and v.student_id = auth.uid()), 'at', l.created_at,
      'stars', f.stars, 'remark', f.remark)
    order by l.topic, l.sort, l.title), '[]'::jsonb)
  from public.lectures l
  left join public.lecture_feedback f on f.lecture_id = l.id and f.student_id = auth.uid()
  where l.published and private.my_role() = 'student'
    and (select s.syllabus from public.students s where s.id = auth.uid()) = any (l.courses)
$$;

-- Sir's view: every lecture with its average, how many marked it, the spread, and the latest remarks
create or replace function public.lecture_feedback_summary() returns jsonb
language sql stable security definer set search_path to ''
as $$
  select case when not private.is_admin() then jsonb_build_object('ok', false) else jsonb_build_object('ok', true,
    'total', (select count(*) from public.lecture_feedback),
    'avg', (select round(avg(stars), 2) from public.lecture_feedback),
    'lectures', coalesce((select jsonb_agg(x order by x.sort, x.at) from (
      select l.id, l.title, l.topic, l.kind, l.sort, l.created_at at,
             count(f.*) n, round(avg(f.stars), 2) avg,
             jsonb_build_array(count(*) filter (where f.stars = 1), count(*) filter (where f.stars = 2), count(*) filter (where f.stars = 3),
                               count(*) filter (where f.stars = 4), count(*) filter (where f.stars = 5)) spread,
             count(f.remark) remarks, (select count(*) from public.lecture_views v where v.lecture_id = l.id) seen,
             max(f.updated_at) last
      from public.lectures l left join public.lecture_feedback f on f.lecture_id = l.id
      group by l.id) x), '[]'::jsonb),
    'recent', coalesce((select jsonb_agg(r) from (
      select f.lecture_id, l.title, f.stars, f.remark, f.updated_at at, p.full_name name, p.login_id, c.name campus
      from public.lecture_feedback f join public.lectures l on l.id = f.lecture_id
      join public.profiles p on p.id = f.student_id join public.students s on s.id = f.student_id left join public.campuses c on c.id = s.campus_id
      where f.remark is not null order by f.updated_at desc limit 60) r), '[]'::jsonb)) end
$$;

create or replace function public.lecture_feedback_of(p_lecture uuid) returns jsonb
language sql stable security definer set search_path to ''
as $$
  select case when not private.is_admin() then jsonb_build_object('ok', false) else jsonb_build_object('ok', true,
    'rows', coalesce((select jsonb_agg(r order by r.at desc) from (
      select f.stars, f.remark, f.updated_at at, p.full_name name, p.login_id, c.name campus
      from public.lecture_feedback f join public.profiles p on p.id = f.student_id join public.students s on s.id = f.student_id
      left join public.campuses c on c.id = s.campus_id where f.lecture_id = p_lecture) r), '[]'::jsonb)) end
$$;
grant execute on function public.lecture_rate(uuid, int, text), public.lecture_feedback_summary(), public.lecture_feedback_of(uuid) to authenticated;
