-- 0120 · the selfie is optional (Hashir, 24 Dec 2026). Some phones and apps can't open the camera, and those students
-- were stuck on the last step. A selfie that is sent is kept and checked as before; without one, has_selfie is false,
-- the team sees "no selfie", and can ask for one later (Ask new selfie).
do $mig$
declare d text; a text;
begin
  -- registration and new-student leads
  d := pg_get_functiondef('public.submit_query'::regproc);
  a := 'if (v_student or v_kind = ''lead'') and v_img is null then return jsonb_build_object(''ok'', false, ''reason'', ''selfie''); end if;';
  if position(a in d) > 0 then execute replace(d, a, '-- no selfie is fine (0120)');
  elsif position('(0120)' in d) = 0 then raise exception 'submit_query changed'; end if;

  -- renewing from the website
  d := pg_get_functiondef('public.renewal_query'::regproc);
  a := 'if v_img is null then return jsonb_build_object(''ok'', false, ''reason'', ''selfie''); end if;';
  if position(a in d) > 0 then
    d := replace(d, a, '-- no selfie is fine (0120)');
    if position('true, v_dev, v_claim' in d) = 0 or position('insert into public.query_selfies (query_id, img) values (v_q, v_img);' in d) = 0 then raise exception 'renewal_query changed'; end if;
    d := replace(d, 'true, v_dev, v_claim', 'v_img is not null, v_dev, v_claim');
    d := replace(d, 'insert into public.query_selfies (query_id, img) values (v_q, v_img);', 'if v_img is not null then insert into public.query_selfies (query_id, img) values (v_q, v_img); end if;');
    execute d;
  elsif position('(0120)' in d) = 0 then raise exception 'renewal_query changed'; end if;

  -- renewing from inside the portal
  d := pg_get_functiondef('public.fee_slip_send'::regproc);
  a := 'if v_img is null and v_role = ''student'' then return jsonb_build_object(''ok'', false, ''reason'', ''selfie''); end if;';
  if position(a in d) > 0 then execute replace(d, a, '-- no selfie is fine (0120)');
  elsif position('(0120)' in d) = 0 then raise exception 'fee_slip_send changed'; end if;
end $mig$;
