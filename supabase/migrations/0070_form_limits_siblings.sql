-- The website form: much higher hourly limits, and siblings can share one parent number.
--  * per student number: 3 -> 25 forms an hour (renewals too)
--  * per network (a campus's wifi, a family's phone): 6 -> 60 an hour
--  * whole site: 600 -> 3000 an hour
--  * wrong join codes: 8 -> 25 an hour; the GR-number check while typing: 40 -> 300 an hour
--  * "Same as" now flags only a student number that is already a student's own number.
--    A parent number shared with another student (a brother or sister), or a student using the
--    number that is a sibling's parent number, is normal and no longer needs checking.
select private.patch_fn('public.submit_query(jsonb)'::regprocedure, 'if v_recent >= 3 then', 'if v_recent >= 25 then');
select private.patch_fn('public.submit_query(jsonb)'::regprocedure, 'if v_recent >= 6 then', 'if v_recent >= 60 then');
select private.patch_fn('public.submit_query(jsonb)'::regprocedure, 'if v_recent >= 600 then', 'if v_recent >= 3000 then');
select private.patch_fn('public.submit_query(jsonb)'::regprocedure, 'if v_recent >= 8 then', 'if v_recent >= 25 then');
select private.patch_fn('public.submit_query(jsonb)'::regprocedure,
  $x$'how', case when private.phone10(pr.phone) in (private.phone10(v_phone), private.phone10(v_parent)) then 'student number' else 'parent number' end))$x$,
  $x$'how', 'student number'))$x$);
select private.patch_fn('public.submit_query(jsonb)'::regprocedure,
  $x$where private.phone10(pr.phone) in (private.phone10(v_phone), private.phone10(v_parent))
        or (s.parent_phone is not null and private.phone10(s.parent_phone) = private.phone10(v_phone));$x$,
  $x$where private.phone10(pr.phone) = private.phone10(v_phone);$x$);
select private.patch_fn('public.renewal_query(jsonb)'::regprocedure, 'if v_recent >= 3 then', 'if v_recent >= 25 then');
select private.patch_fn('public.gr_check(text,text)'::regprocedure, 'if n >= 40 then', 'if n >= 300 then');
