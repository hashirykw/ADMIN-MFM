-- 0088 · students never see the word "AI": their error messages and notifications say "paper checker" / "checking"
do $mig$
declare f text; d text;
begin
  foreach f in array array['public.submission_guard','public.fee_mark','public.fee_sweep','public.approve_renewal','public.mock_save','private.fee_mark','private.fee_sweep'] loop
    begin d := pg_get_functiondef(f::regproc); exception when others then continue; end;
    d := replace(d, 'AI checking is full for this month.', 'Checking is full for this month.');
    d := replace(d, 'The AI checker is paused.', 'The paper checker is paused.');
    d := replace(d, 'lectures and AI checker', 'lectures and paper checker');
    d := replace(d, 'in the AI checker', 'in the paper checker');
    execute d;
  end loop;
end $mig$;
