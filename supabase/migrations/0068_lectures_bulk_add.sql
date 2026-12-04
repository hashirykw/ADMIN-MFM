-- 0068 · "Paste many" adds a whole list of lectures in one go: one notification per student
-- ("12 new lectures"), not one per lecture. A notes-only lesson is announced as notes.
create or replace function public.lecture_new()
 returns trigger language plpgsql security definer set search_path to ''
as $function$
declare r record;
begin
  if coalesce(current_setting('xa.quiet', true), '') = '1' then return null; end if;
  if new.published and (tg_op = 'INSERT' or not old.published) then
    for r in select st.id from public.students st join public.profiles p on p.id = st.id and p.status = 'active'
             where st.syllabus = any (new.courses) loop
      perform public.notify(r.id, 'lecture', case when new.kind = 'notes' then 'New class notes: ' else 'New lecture: ' end || new.title, new.topic, '/portal#lectures');
    end loop;
  end if;
  return null;
end $function$;

create or replace function public.lectures_bulk_add(p_rows jsonb) returns jsonb
language plpgsql security definer set search_path to ''
as $$
declare r jsonb; n int := 0; v_sort int; v_yt text; v_courses text[]; st record; k int;
begin
  if not private.is_admin() then return jsonb_build_object('ok', false, 'reason', 'not_allowed'); end if;
  if jsonb_typeof(p_rows) <> 'array' or jsonb_array_length(p_rows) = 0 then return jsonb_build_object('ok', false, 'reason', 'empty'); end if;
  if jsonb_array_length(p_rows) > 500 then return jsonb_build_object('ok', false, 'reason', 'too_many'); end if;
  select coalesce(max(sort), 0) + 1 into v_sort from public.lectures;
  perform set_config('xa.quiet', '1', true);
  for r in select value from jsonb_array_elements(p_rows) loop
    v_yt := r ->> 'youtube_id';
    if v_yt is null or v_yt !~ '^[A-Za-z0-9_-]{6,20}$' or nullif(btrim(r ->> 'topic'), '') is null or nullif(btrim(r ->> 'title'), '') is null
       or exists (select 1 from public.lectures where youtube_id = v_yt) then continue; end if;
    select coalesce(array_agg(c), array['2058', '0493']) into v_courses
      from jsonb_array_elements_text(coalesce(r -> 'courses', '[]')) c where c in ('2058', '0493');
    if cardinality(v_courses) = 0 then v_courses := array['2058', '0493']; end if;
    insert into public.lectures (kind, topic, title, youtube_id, minutes, courses, yt_kind, sort, created_by)
    values ('video', left(btrim(r ->> 'topic'), 80), left(btrim(r ->> 'title'), 200), v_yt,
            case when (r ->> 'minutes') ~ '^[0-9]{1,3}$' then (r ->> 'minutes')::int end, v_courses,
            case when r ->> 'yt_kind' = 'public' then 'public' else 'unlisted' end, v_sort + n, auth.uid());
    n := n + 1;
  end loop;
  perform set_config('xa.quiet', '', true);
  if n > 0 then
    for st in select s.id, s.syllabus from public.students s join public.profiles p on p.id = s.id and p.status = 'active' loop
      select count(*) into k from public.lectures l where l.created_at >= now() - interval '1 minute' and l.created_by = auth.uid() and st.syllabus = any (l.courses) and l.published;
      if k > 0 then perform public.notify(st.id, 'lecture', k || case when k = 1 then ' new lecture' else ' new lectures' end || ' from Sir Fazil', 'Open the portal to watch them', '/portal#lectures'); end if;
    end loop;
    insert into public.activity_log (actor_id, actor_role, action, entity, detail) values (auth.uid(), 'admin', 'lecture.bulk_add', 'lecture', jsonb_build_object('n', n));
  end if;
  return jsonb_build_object('ok', true, 'n', n);
end $$;
grant execute on function public.lectures_bulk_add(jsonb) to authenticated;
