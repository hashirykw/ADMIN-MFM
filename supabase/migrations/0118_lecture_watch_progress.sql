-- 0118 · how much of each lecture a student has really watched. seen = 100 marks, one per 1% of the video.
alter table public.lecture_views
  add column if not exists seen bit(100) not null default repeat('0', 100)::bit(100),
  add column if not exists pct smallint not null default 0,
  add column if not exists pos integer not null default 0;

create or replace function public.lecture_progress(p_lecture uuid, p_seen text default '', p_pos integer default null) returns jsonb
language plpgsql security definer set search_path = '' as $$
declare v public.lecture_views; v_new bit(100);
begin
  if private.my_role() is distinct from 'student' then return jsonb_build_object('ok', false, 'reason', 'no_student'); end if;
  -- only a lecture this student has opened through get_lecture (which checks the device, course and section)
  select * into v from public.lecture_views where student_id = auth.uid() and lecture_id = p_lecture for update;
  if v.lecture_id is null then return jsonb_build_object('ok', false, 'reason', 'not_opened'); end if;
  if p_seen ~ '^[01]{100}$' then
    v_new := v.seen | p_seen::bit(100);
    update public.lecture_views set seen = v_new, pct = length(replace(v_new::text, '0', '')),
           pos = case when p_pos between 0 and 86400 then p_pos else pos end, last_at = now()
     where student_id = auth.uid() and lecture_id = p_lecture returning * into v;
  end if;
  return jsonb_build_object('ok', true, 'seen', v.seen::text, 'pct', v.pct, 'pos', v.pos);
end $$;
revoke all on function public.lecture_progress(uuid, text, integer) from public, anon;
grant execute on function public.lecture_progress(uuid, text, integer) to authenticated;

do $mig$
declare d text; a text := '''at'', l.created_at,';
begin
  d := pg_get_functiondef('public.my_lessons'::regproc);
  if position('v.pct' in d) = 0 then
    if position(a in d) = 0 then raise exception 'my_lessons changed'; end if;
    execute replace(d, a, a || ' ''pct'', coalesce((select v.pct from public.lecture_views v where v.lecture_id = l.id and v.student_id = auth.uid()), 0),');
  end if;
end $mig$;
