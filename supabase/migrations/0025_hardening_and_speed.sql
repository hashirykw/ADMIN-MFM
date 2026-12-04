-- Security hardening and database speed (12 Nov 2026), from Supabase's security and performance advisors.

-- 1. Signed-out visitors (anon) keep ONLY what the public website reads: the campus list and the
--    crash-course dates. Every other table permission is removed. Row level security already
--    blocked their reads, but TRUNCATE / TRIGGER / REFERENCES sit outside row level security.
do $$
declare t record;
begin
  for t in select c.relname from pg_class c join pg_namespace n on n.oid = c.relnamespace
           where n.nspname = 'public' and c.relkind in ('r', 'p', 'v', 'm') loop
    execute format('revoke all on public.%I from anon', t.relname);
    execute format('revoke truncate, trigger, references on public.%I from authenticated', t.relname);
  end loop;
end $$;
grant select on public.campuses, public.crash_courses, public.crash_public to anon;

-- tables made later start with the same lock-down
alter default privileges in schema public revoke all on tables from anon;
alter default privileges in schema public revoke truncate, trigger, references on tables from authenticated;

-- 2. Policies ask "who is signed in?" once per query instead of once per row (same rules, faster).
do $$
declare p record; q text; c text;
begin
  for p in select tablename, policyname, qual, with_check from pg_policies
           where schemaname = 'public' and (coalesce(qual, '') || coalesce(with_check, '')) ~ 'auth\.uid\(\)' loop
    q := replace(p.qual, 'auth.uid()', '(select auth.uid())');
    c := replace(p.with_check, 'auth.uid()', '(select auth.uid())');
    if q is not null and c is not null then
      execute format('alter policy %I on public.%I using (%s) with check (%s)', p.policyname, p.tablename, q, c);
    elsif q is not null then
      execute format('alter policy %I on public.%I using (%s)', p.policyname, p.tablename, q);
    else
      execute format('alter policy %I on public.%I with check (%s)', p.policyname, p.tablename, c);
    end if;
  end loop;
end $$;

-- 3. Indexes on the foreign keys Supabase flagged (faster joins and deletes).
create index if not exists ai_usage_student_id_idx         on public.ai_usage (student_id);
create index if not exists ai_usage_submission_id_idx      on public.ai_usage (submission_id);
create index if not exists announcements_campus_id_idx     on public.announcements (campus_id);
create index if not exists announcements_created_by_idx    on public.announcements (created_by);
create index if not exists attendance_campus_id_idx        on public.attendance (campus_id);
create index if not exists attendance_marked_by_idx        on public.attendance (marked_by);
create index if not exists crash_courses_created_by_idx    on public.crash_courses (created_by);
create index if not exists lectures_created_by_idx         on public.lectures (created_by);
create index if not exists profiles_created_by_idx         on public.profiles (created_by);
create index if not exists push_subscriptions_profile_idx  on public.push_subscriptions (profile_id);
create index if not exists queries_handled_by_idx          on public.queries (handled_by);
create index if not exists queries_student_id_idx          on public.queries (student_id);
create index if not exists submissions_reviewed_by_idx     on public.submissions (reviewed_by);

-- 4. rate_limits gets a primary key (it only ever had key + time).
alter table public.rate_limits add column if not exists id bigint generated always as identity;
do $$ begin
  if not exists (select 1 from pg_constraint where conrelid = 'public.rate_limits'::regclass and contype = 'p') then
    alter table public.rate_limits add primary key (id);
  end if;
end $$;
