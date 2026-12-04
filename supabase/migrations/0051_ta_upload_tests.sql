-- Assistants can upload tests for students of their own campuses ("Check a paper yourself" and
-- "Check a whole class"). The AI marks them from Sir's total, the paper is assigned to the TA who
-- uploaded it, and approved tests wait until that TA sends them to the students together.

create or replace function public.sir_check(p jsonb)
 returns jsonb language plpgsql security definer set search_path to '' as $function$
declare v_st uuid; v_campus uuid; v_cap numeric := private.ai_setting('ai_budget_rs', '0')::numeric; v_id uuid;
        v_paths text[]; v_want text; v_path text; v_est numeric; v_admin boolean := private.is_admin();
begin
  v_want := case when p ->> 'want' in ('careful', 'best') then p ->> 'want' else 'standard' end;
  if not (v_admin or private.is_assistant()) then return jsonb_build_object('ok', false, 'reason', 'not_allowed'); end if;
  select st.id, st.campus_id into v_st, v_campus from public.students st join public.profiles pr on pr.id = st.id
  where st.id::text = p ->> 'student' or upper(pr.login_id) = upper(coalesce(p ->> 'student', '')) limit 1;
  if v_st is null then return jsonb_build_object('ok', false, 'reason', 'no_student'); end if;
  -- an assistant only for students of a campus they review papers for
  if not v_admin and not private.can_review_campus(v_campus) then return jsonb_build_object('ok', false, 'reason', 'not_allowed'); end if;
  if (select count(*) from public.submissions where by_sir and created_at > now() - interval '24 hours') >= 200 then
    return jsonb_build_object('ok', false, 'reason', 'slow_down');
  end if;
  if not v_admin and (select count(*) from public.activity_log where actor_id = auth.uid() and action = 'paper.ta_upload'
                      and at > now() - interval '24 hours') >= 100 then
    return jsonb_build_object('ok', false, 'reason', 'slow_down');
  end if;
  v_est := (array[2, 15, 30])[array_position(array['standard', 'careful', 'best'], v_want)];
  if coalesce((p ->> 'batch')::boolean, false) then v_est := v_est / 2; end if;
  if v_cap > 0 and private.ai_month_cost() + v_est > v_cap then
    return jsonb_build_object('ok', false, 'reason', 'budget');
  end if;
  select coalesce(array_agg(x), '{}') into v_paths from jsonb_array_elements_text(coalesce(p -> 'pages', '[]')) x;
  foreach v_path in array v_paths loop
    if split_part(v_path, '/', 1) <> v_st::text then return jsonb_build_object('ok', false, 'reason', 'pages'); end if;
  end loop;
  if coalesce(btrim(p ->> 'answer'), '') = '' and cardinality(v_paths) = 0 then return jsonb_build_object('ok', false, 'reason', 'no_answer'); end if;
  perform set_config('xa.sir', '1', true);
  perform set_config('xa.batch', case when coalesce((p ->> 'batch')::boolean, false) then '1' else '' end, true);
  insert into public.submissions (student_id, mode, paper, answer_text, image_paths, question, question_in_pages, question_no, task, max_marks, sir_want, want_best)
  values (v_st, case when p ->> 'mode' = 'practice' then 'practice' else 'test' end, left(coalesce(nullif(btrim(p ->> 'paper'), ''), 'Checked by Sir'), 160),
          nullif(btrim(left(p ->> 'answer', 20000)), ''), v_paths, p ->> 'question', coalesce((p ->> 'question_in_pages')::boolean, false),
          p ->> 'question_no', nullif(p ->> 'task', ''), nullif(p ->> 'max', '')::numeric,
          case when v_want = 'standard' then 'standard' else 'careful' end, v_want = 'best')
  returning id into v_id;
  perform set_config('xa.sir', '', true); perform set_config('xa.batch', '', true);
  if not v_admin then
    -- the paper comes back to the TA who uploaded it; approved tests wait until they send them together
    perform set_config('xa.system', '1', true);
    update public.submissions set assigned_to = auth.uid(), assigned_at = now() where id = v_id;
    perform set_config('xa.system', '', true);
  end if;
  insert into public.activity_log (actor_id, actor_role, action, entity, entity_id, detail)
  values (auth.uid(), case when v_admin then 'admin' else 'assistant' end, case when v_admin then 'paper.sir_check' else 'paper.ta_upload' end,
          'submission', v_id::text, jsonb_build_object('want', v_want, 'student', v_st, 'batch', coalesce((p ->> 'batch')::boolean, false)));
  return jsonb_build_object('ok', true, 'id', v_id);
end $function$;

-- an assistant may put answer pages only in the folder of a student they review papers for
drop policy if exists papers_ta_upload on storage.objects;
create policy papers_ta_upload on storage.objects for insert to authenticated
  with check (bucket_id = 'papers' and private.is_assistant() and exists (
    select 1 from public.students st where st.id::text = (storage.foldername(name))[1] and private.can_review_campus(st.campus_id)));

-- so the panel knows whether to show the upload buttons to an assistant
create or replace function public.can_upload_tests()
 returns boolean language sql stable security definer set search_path to '' as $$
  select private.is_admin() or (private.is_assistant() and exists (select 1 from public.profiles p where p.id = auth.uid() and p.can_review_papers))
$$;
grant execute on function public.can_upload_tests() to authenticated;
grant execute on function public.sir_check(jsonb) to authenticated;
