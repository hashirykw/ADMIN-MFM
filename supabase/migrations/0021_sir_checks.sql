-- =====================================================================================
-- 0021 · Sir checks a student's paper himself, and the Rs 6-a-check allowance
--
--   A student gets Rs 6 for every check they have: the usual 10 checks = Rs 60 a month.
--   The ONLY way past Rs 60 is Sir granting that student more checks (+5 checks = Rs 90).
--
--   public.sir_check(p)   Sir sends one student's paper to the AI himself (standard or careful).
--                         Booked as ai_usage.kind = 'recheck' (Sir's own total, never the student's);
--                         submissions.by_sir tells his own checks apart from his rechecks.
--                         The result waits in Papers for Sir to approve and send.
-- =====================================================================================
alter table public.submissions add column if not exists by_sir boolean not null default false;
alter table public.submissions add column if not exists sir_want text;
do $$ begin
  if not exists (select 1 from pg_constraint where conname = 'submissions_sir_want_check') then
    alter table public.submissions add constraint submissions_sir_want_check check (sir_want is null or sir_want in ('standard', 'careful'));
  end if;
  -- Sir uploads the pages into the student's folder
  if not exists (select 1 from pg_policies where schemaname = 'storage' and tablename = 'objects' and policyname = 'papers_admin_upload') then
    create policy papers_admin_upload on storage.objects for insert to authenticated
      with check (bucket_id = 'papers' and private.is_admin());
  end if;
end $$;

-- Rs 6 for each check the student has (10 → Rs 60; more only if Sir grants more checks)
create or replace function private.ai_student_budget(p_student uuid)
returns numeric language sql stable security definer set search_path = '' as $$
  select private.ai_limit_for(p_student) * least(6, greatest(0, private.ai_setting('ai_student_rs', '60')::numeric / 10))
$$;

-- the insert guard: Sir's own checks skip the student's allowance; nobody else can set these
do $$
declare d text := pg_get_functiondef('public.submission_guard'::regproc);
begin
  if position('by_sir' in d) = 0 then
    d := replace(d, 'new.status := ''pending_review'';
    if private.ai_setting(''ai_marking'', ''off'') = ''on'' then',
      'new.status := ''pending_review'';
    if coalesce(current_setting(''xa.sir'', true), '''') = ''1'' then
      new.by_sir := true; new.status := ''marking'';
    elsif private.ai_setting(''ai_marking'', ''off'') = ''on'' then');
    d := replace(d, 'new.ai_direct := false;', 'new.ai_direct := false;
    if coalesce(current_setting(''xa.sir'', true), '''') <> ''1'' then new.by_sir := false; new.sir_want := null; end if;');
    d := replace(d, 'new.ai_direct := old.ai_direct;', 'new.ai_direct := old.ai_direct; new.by_sir := old.by_sir; new.sir_want := old.sir_want;');
    execute d;
  end if;
end $$;

-- Sir's own checks don't ping the team ("Test to approve: …"): he sent it himself
do $$
declare d text := pg_get_functiondef('public.submission_route'::regproc);
begin
  if position('by_sir' in d) = 0 then
    execute replace(d, 'if new.status in (''ai_done'',''pending_review'') and old.status = ''marking'' then',
                       'if new.status in (''ai_done'',''pending_review'') and old.status = ''marking'' and not new.by_sir then');
  end if;
end $$;

create or replace function public.sir_check(p jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare v_st uuid; v_cap numeric := private.ai_setting('ai_budget_rs', '0')::numeric; v_id uuid;
        v_paths text[]; v_want text; v_path text;
begin
  v_want := case when p ->> 'want' = 'careful' then 'careful' else 'standard' end;
  if not private.is_admin() then return jsonb_build_object('ok', false, 'reason', 'not_allowed'); end if;
  select st.id into v_st from public.students st join public.profiles pr on pr.id = st.id
  where st.id::text = p ->> 'student' or upper(pr.login_id) = upper(coalesce(p ->> 'student', '')) limit 1;
  if v_st is null then return jsonb_build_object('ok', false, 'reason', 'no_student'); end if;
  if (select count(*) from public.submissions where by_sir and created_at > now() - interval '24 hours') >= 60 then
    return jsonb_build_object('ok', false, 'reason', 'slow_down');
  end if;
  if v_cap > 0 and private.ai_month_cost() + (array[2, 15])[1 + (v_want = 'careful')::int] > v_cap then
    return jsonb_build_object('ok', false, 'reason', 'budget');
  end if;
  select coalesce(array_agg(x), '{}') into v_paths from jsonb_array_elements_text(coalesce(p -> 'pages', '[]')) x;
  foreach v_path in array v_paths loop
    if split_part(v_path, '/', 1) <> v_st::text then return jsonb_build_object('ok', false, 'reason', 'pages'); end if;
  end loop;
  if coalesce(btrim(p ->> 'answer'), '') = '' and cardinality(v_paths) = 0 then return jsonb_build_object('ok', false, 'reason', 'no_answer'); end if;
  perform set_config('xa.sir', '1', true);
  insert into public.submissions (student_id, mode, paper, answer_text, image_paths, question, question_in_pages, question_no, task, max_marks, sir_want)
  values (v_st, case when p ->> 'mode' = 'practice' then 'practice' else 'test' end, left(coalesce(nullif(btrim(p ->> 'paper'), ''), 'Checked by Sir'), 160),
          nullif(btrim(left(p ->> 'answer', 20000)), ''), v_paths, p ->> 'question', coalesce((p ->> 'question_in_pages')::boolean, false),
          p ->> 'question_no', nullif(p ->> 'task', ''), nullif(p ->> 'max', '')::numeric, v_want)
  returning id into v_id;
  perform set_config('xa.sir', '', true);
  insert into public.activity_log (actor_id, actor_role, action, entity, entity_id, detail)
  values (auth.uid(), 'admin', 'paper.sir_check', 'submission', v_id::text, jsonb_build_object('want', v_want, 'student', v_st));
  return jsonb_build_object('ok', true, 'id', v_id);
end $$;
revoke execute on function public.sir_check(jsonb) from public, anon;
grant execute on function public.sir_check(jsonb) to authenticated;

-- Sir's AI card: who paid for what, and the real average of each kind of check
do $$
declare d text := pg_get_functiondef('public.ai_admin'::regproc);
begin
  if position('''by_kind''' in d) = 0 then
    d := replace(d, '''recheck_rs'', private.ai_recheck_cost(),',
      '''recheck_rs'', private.ai_recheck_cost(),
    ''student_rs_month'', (select coalesce(sum(cost_rs), 0) from public.ai_usage where at >= m0 and kind = ''check''),
    ''sir_checks'', (select count(*) from public.ai_usage u join public.submissions s on s.id = u.submission_id where u.at >= m0 and u.ok and not u.pending and s.by_sir),
    ''rs_per_student_check'', private.ai_student_budget(null) / greatest(1, private.ai_limit_for(null)),
    ''by_kind'', coalesce((select jsonb_agg(jsonb_build_object(''kind'', k, ''careful'', c, ''mode'', m, ''n'', n, ''cost_rs'', t, ''avg_rs'', round(t / n, 2), ''max_rs'', mx) order by k, c, m)
      from (select case when s.by_sir then ''sir'' else u.kind end k, u.model like ''claude-sonnet%'' c, coalesce(s.mode, ''test'') m, count(*) n, sum(u.cost_rs) t, max(u.cost_rs) mx
            from public.ai_usage u left join public.submissions s on s.id = u.submission_id
            where u.at >= m0 and u.ok and not u.pending group by 1, 2, 3) t), ''[]''),');
    d := replace(d, '''rechecks'', (select count(*) from public.ai_usage where at >= m0 and ok and not pending and kind = ''recheck''),',
      '''rechecks'', (select count(*) from public.ai_usage u join public.submissions s on s.id = u.submission_id where u.at >= m0 and u.ok and not u.pending and u.kind = ''recheck'' and not s.by_sir),');
    execute d;
  end if;
end $$;
