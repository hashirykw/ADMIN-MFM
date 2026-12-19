-- 0103 · A ceiling on free answer checks for the whole site (19 Dec 2026)
-- free_check_submit already limits each visitor (15 an hour per network, 5 free checks per phone/email/device).
-- Someone with many networks and made-up numbers could still send checks until the month's checking budget is
-- spent, which would stop real students' checks. Now, past 120 free checks in an hour across the whole site,
-- new ones get the usual "too many, try later" answer. Real use is far below this.
do $$
declare
  src text := pg_get_functiondef('public.free_check_submit'::regproc);
  anchor text := E'  select count(*) into v_used from public.free_checks f\n';
  addon text := E'  if (select count(*) from public.free_checks where created_at > now() - interval ''1 hour'') >= 120 then\n'
             || E'    return jsonb_build_object(''ok'', false, ''reason'', ''too_many'');\n'
             || E'  end if;\n';
begin
  if position(anchor in src) = 0 then raise exception '0103: anchor not found in free_check_submit'; end if;
  if position('>= 120 then' in src) > 0 then return; end if;   -- already applied
  execute replace(src, anchor, addon || anchor);
end $$;
