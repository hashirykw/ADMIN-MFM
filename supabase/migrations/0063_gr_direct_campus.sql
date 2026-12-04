-- 0063 · The same GR number at two campuses is fine (each school numbers its own students), and the check was
-- already per campus. "Online, directly with Sir Fazil" is one campus but its students come from many different
-- schools, so two of them can share a GR number: no repeat warning there.
create or replace function private.gr_taken(p_campus uuid, p_gr text, p_skip bigint default null) returns jsonb
language sql stable security definer set search_path = '' as $$
  with g as (select private.gr_norm(p_gr) n
             where not exists (select 1 from public.campuses c where c.id = p_campus and c.kind = 'direct'))
  select coalesce((select jsonb_agg(x) from (
      select jsonb_build_object('login_id', pr.login_id, 'name', pr.full_name, 'campus', c.name, 'how', 'GR number') x
        from g, public.students s join public.profiles pr on pr.id = s.id left join public.campuses c on c.id = s.campus_id
       where g.n is not null and s.campus_id = p_campus and private.gr_norm(s.gr_no) = g.n
      union all
      select jsonb_build_object('login_id', null, 'name', q.name, 'campus', c.name, 'how', 'GR number, another registration')
        from g, public.queries q left join public.campuses c on c.id = q.campus_id
       where g.n is not null and q.campus_id = p_campus and private.gr_norm(q.gr_no) = g.n and q.id is distinct from p_skip
         and coalesce(q.verify_state, '') <> 'rejected' and q.student_id is null and q.created_at > now() - interval '1 year') t), '[]'::jsonb)
$$;
revoke execute on function private.gr_taken(uuid, text, bigint) from public, anon, authenticated;
