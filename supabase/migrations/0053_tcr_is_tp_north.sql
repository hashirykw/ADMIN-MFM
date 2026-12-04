-- 0053: The Classroom (TCR) and The Professionals Core North Nazimabad are ONE branch.
-- It shows as "The Classroom (TCR) / TP North Nazimabad" and sits with TP's other branches.
-- The duplicate "The Professionals Core (North Nazimabad)" campus from 0052 (nothing on it) goes.
-- Old names still work: a form or link that says "The Classroom (TCR)" or "TP North Nazimabad" lands here.

alter table public.campuses add column if not exists aliases text[] not null default '{}';

delete from public.campuses
where name = 'The Professionals Core (North Nazimabad)'
  and not exists (select 1 from public.students s where s.campus_id = campuses.id)
  and not exists (select 1 from public.submissions s where s.campus_id = campuses.id)
  and not exists (select 1 from public.queries q where q.campus_id = campuses.id)
  and not exists (select 1 from public.attendance a where a.campus_id = campuses.id);

update public.campuses
set name = 'The Classroom (TCR) / TP North Nazimabad', brand = 'The Professionals Core', area = 'North Nazimabad',
    aliases = array['The Classroom (TCR)', 'The Classroom', 'TCR', 'The Professionals Core (North Nazimabad)', 'TP North Nazimabad', 'TP North']
where name = 'The Classroom (TCR)';

-- sit right after TP's other branches
update public.campuses set sort = (select max(sort) + 1 from public.campuses where brand = 'The Professionals Core' and name like 'The Professionals Core (%')
where name = 'The Classroom (TCR) / TP North Nazimabad';

-- a form's campus is matched by its name, or by one of the campus's other names
do $$
declare d text := pg_get_functiondef('public.submit_query(jsonb)'::regprocedure); d2 text;
begin
  d2 := replace(d,
    'select c.id into v_campus from public.campuses c where lower(c.name) = lower(trim(coalesce(p->>''campus'','''')));',
    'select c.id into v_campus from public.campuses c where lower(c.name) = lower(trim(coalesce(p->>''campus'','''')))
     or lower(trim(coalesce(p->>''campus'',''''))) in (select lower(a) from unnest(c.aliases) a)
     order by (lower(c.name) = lower(trim(coalesce(p->>''campus'','''')))) desc limit 1;');
  if d2 = d then raise exception 'submit_query text changed: patch not applied'; end if;
  execute d2;
end $$;
