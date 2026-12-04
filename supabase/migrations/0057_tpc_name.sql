-- The Professionals Core's short name is TPC, not TP.
-- Rename the North Nazimabad branch (shared with The Classroom) and keep every old name as an alias,
-- so forms, links and queries sent with the old name still find the same campus.
update public.campuses
set name = 'The Classroom (TCR) / TPC North Nazimabad',
    aliases = (select array_agg(distinct a) from unnest(aliases || array[
      'The Classroom (TCR) / TP North Nazimabad', 'TPC North Nazimabad', 'TPC North', 'TPC × TCR', 'TP × TCR']) a)
where name = 'The Classroom (TCR) / TP North Nazimabad';
