-- 0110 · Registration: one WhatsApp number = one student account, and the GR / roll number only where it exists.
--
-- 1. A sign-up (submit_query, kind 'existing') creates the student account straight away, so the same number could
--    make a second and third account (it happened 4 times in Dec 2026, e.g. MFM-22 and MFM-25). From now on a
--    student sign-up is refused with reason 'phone_taken' when any student account already has that WhatsApp
--    number. Parent numbers are not limited (one parent, several children). Accounts made in the admin panel
--    are not limited either. The accounts already sharing a number are left as they are (merge them in the panel).
-- 2. Only TP Core (Jauhar), TP Core (Gulshan) and TP Core x TCR (North Nazimabad) give students a GR number
--    (Sharjeel, 20 Dec 2026). New column campuses.gr_required; the GR is required only there, sent to the
--    website in signup_campuses() as "gr", and stored only when given.

alter table public.campuses add column if not exists gr_required boolean not null default false;
update public.campuses set gr_required = (name in ('TP Core (Jauhar)', 'TP Core (Gulshan)', 'TP Core × TCR (North Nazimabad)'));

create or replace function public.signup_campuses()
 returns jsonb
 language sql
 stable security definer
 set search_path to ''
as $function$
  select coalesce(jsonb_agg(jsonb_build_object('name', c.name, 'kind', c.kind, 'area', c.area,
           'code', c.kind in ('school', 'evening', 'online'), 'gr', c.gr_required, 'aliases', coalesce(to_jsonb(c.aliases), '[]'::jsonb))
         order by c.sort nulls last, c.name), '[]'::jsonb)
  from public.campuses c where c.active and c.signup and c.kind <> 'crash'
$function$;

do $mig$
declare d text := pg_get_functiondef('public.submit_query(jsonb)'::regprocedure);
        a text := E'  if v_student and private.gr_norm(v_gr) is null then\n    return jsonb_build_object(''ok'', false, ''reason'', ''gr_no'');\n  end if;';
        b text := E'  -- one WhatsApp number, one student account (0110)\n'
               || E'  if v_student and exists (select 1 from public.students s join public.profiles pr on pr.id = s.id\n'
               || E'                            where private.phone10(pr.phone) = private.phone10(v_phone)) then\n'
               || E'    return jsonb_build_object(''ok'', false, ''reason'', ''phone_taken'');\n  end if;\n\n'
               || E'  -- the GR / roll number only at the campuses that give one (0110)\n'
               || E'  if v_student and private.gr_norm(v_gr) is null\n'
               || E'     and exists (select 1 from public.campuses c where c.id = v_campus and c.gr_required) then\n'
               || E'    return jsonb_build_object(''ok'', false, ''reason'', ''gr_no'');\n  end if;';
begin
  if position(a in d) = 0 then raise exception '0110: submit_query anchor not found'; end if;
  execute replace(d, a, b);
end $mig$;
