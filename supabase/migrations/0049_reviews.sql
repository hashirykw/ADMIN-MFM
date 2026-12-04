-- 0049: student and parent reviews.
-- Anyone can write one on the website; it waits in Sir Fazil's admin panel; only Sir (admin, with the
-- 2-step code) can approve it. Approved reviews show on mohammadfazilmaniya.com/reviews straight away.
-- The writer's WhatsApp number (optional) is never shown on the site.

create table if not exists public.reviews (
  id uuid primary key default gen_random_uuid(),
  created_at timestamptz not null default now(),
  name text not null check (char_length(name) between 2 and 60),
  role text not null default 'student' check (role in ('student', 'parent', 'other')),
  detail text check (char_length(detail) <= 80),            -- e.g. "O Level 2058 · May/June 2026"
  grade text check (grade in ('A*', 'A', 'B', 'C', 'D', 'E')),
  head text check (char_length(head) <= 100),               -- one line that sums it up
  body text not null check (char_length(body) between 30 and 1500),
  contact text check (char_length(contact) <= 20),          -- private: only Sir's team sees it
  student_id uuid references public.students(id) on delete set null,
  status text not null default 'pending' check (status in ('pending', 'approved', 'hidden')),
  reviewed_at timestamptz,
  reviewed_by uuid references public.profiles(id) on delete set null,
  approved_at timestamptz
);
create index if not exists reviews_status_idx on public.reviews (status, created_at desc);
alter table public.reviews enable row level security;   -- no policies: only the functions below touch it

-- write a review (public; rate-limited like the website's query form)
create or replace function public.review_submit(p jsonb) returns jsonb
language plpgsql security definer set search_path to ''
as $$
declare v_phone text := nullif(regexp_replace(coalesce(p->>'contact', ''), '[^0-9+]', '', 'g'), '');
        v_name text := left(regexp_replace(trim(coalesce(p->>'name', '')), '\s+', ' ', 'g'), 60);
        v_body text := left(trim(coalesce(p->>'body', '')), 1500);
        v_key text; v_recent int; v_id uuid; v_sid uuid;
begin
  if coalesce(p->>'website', '') <> '' then return jsonb_build_object('ok', true); end if;        -- honeypot: a bot filled the hidden field
  if char_length(v_name) < 2 then return jsonb_build_object('ok', false, 'reason', 'name'); end if;
  if char_length(v_body) < 30 then return jsonb_build_object('ok', false, 'reason', 'short'); end if;
  if coalesce((p->>'consent')::boolean, false) is not true then return jsonb_build_object('ok', false, 'reason', 'consent'); end if;
  if v_phone is not null and char_length(v_phone) < 10 then return jsonb_build_object('ok', false, 'reason', 'phone'); end if;
  v_key := 'rv:' || coalesce(v_phone, lower(v_name));
  select count(*) into v_recent from public.rate_limits where key = v_key and at > now() - interval '1 day';
  if v_recent >= 2 then return jsonb_build_object('ok', false, 'reason', 'too_many'); end if;
  select count(*) into v_recent from public.rate_limits where key like 'rv:%' and at > now() - interval '1 hour';
  if v_recent >= 40 then return jsonb_build_object('ok', false, 'reason', 'busy'); end if;
  if exists (select 1 from public.reviews where lower(body) = lower(v_body)) then return jsonb_build_object('ok', true, 'dup', true); end if;
  insert into public.rate_limits (key) values (v_key);
  if auth.uid() is not null then select s.id into v_sid from public.students s where s.id = auth.uid(); end if;
  insert into public.reviews (name, role, detail, grade, head, body, contact, student_id)
  values (v_name,
          case when p->>'role' in ('student', 'parent', 'other') then p->>'role' else 'student' end,
          nullif(left(trim(coalesce(p->>'detail', '')), 80), ''),
          case when p->>'grade' in ('A*', 'A', 'B', 'C', 'D', 'E') then p->>'grade' end,
          nullif(left(trim(coalesce(p->>'head', '')), 100), ''),
          v_body, left(v_phone, 20), v_sid)
  returning id into v_id;
  perform public.notify_admins('review', 'New review from ' || v_name, left(v_body, 140), '#reviews');
  return jsonb_build_object('ok', true);
end $$;

-- approved reviews, for the website (no contact numbers)
create or replace function public.reviews_public() returns jsonb
language sql stable security definer set search_path to ''
as $$
  select coalesce(jsonb_agg(jsonb_build_object('id', id, 'name', name, 'role', role, 'detail', detail, 'grade', grade,
           'head', head, 'body', body, 'at', coalesce(approved_at, created_at)) order by coalesce(approved_at, created_at) desc), '[]')
  from (select * from public.reviews where status = 'approved' order by coalesce(approved_at, created_at) desc limit 200) r
$$;

-- Sir's list in the admin panel
create or replace function public.reviews_admin(p_status text default 'pending') returns jsonb
language plpgsql stable security definer set search_path to ''
as $$
begin
  if not private.is_admin() then return jsonb_build_object('ok', false); end if;
  return jsonb_build_object('ok', true,
    'counts', (select jsonb_build_object('pending', count(*) filter (where status = 'pending'), 'approved', count(*) filter (where status = 'approved'),
                 'hidden', count(*) filter (where status = 'hidden')) from public.reviews),
    'list', coalesce((select jsonb_agg(to_jsonb(r) - 'reviewed_by' || jsonb_build_object('student_login', (select pr.login_id from public.profiles pr where pr.id = r.student_id))
              order by r.created_at desc)
            from public.reviews r where r.status = coalesce(nullif(p_status, ''), 'pending')), '[]'));
end $$;

-- approve / hide / fix a typo (Sir only)
create or replace function public.review_set(p_id uuid, p_status text, p_edit jsonb default null) returns jsonb
language plpgsql security definer set search_path to ''
as $$
declare r public.reviews;
begin
  if not private.is_admin() then return jsonb_build_object('ok', false, 'reason', 'not_allowed'); end if;
  if p_status not in ('pending', 'approved', 'hidden') then return jsonb_build_object('ok', false, 'reason', 'status'); end if;
  select * into r from public.reviews where id = p_id;
  if r.id is null then return jsonb_build_object('ok', false, 'reason', 'gone'); end if;
  update public.reviews set
    status = p_status, reviewed_at = now(), reviewed_by = auth.uid(),
    approved_at = case when p_status = 'approved' then coalesce(r.approved_at, now()) else r.approved_at end,
    name = coalesce(nullif(left(trim(p_edit->>'name'), 60), ''), r.name),
    detail = case when p_edit ? 'detail' then nullif(left(trim(p_edit->>'detail'), 80), '') else r.detail end,
    head = case when p_edit ? 'head' then nullif(left(trim(p_edit->>'head'), 100), '') else r.head end,
    body = case when char_length(trim(coalesce(p_edit->>'body', ''))) >= 30 then left(trim(p_edit->>'body'), 1500) else r.body end,
    grade = case when p_edit ? 'grade' then (case when p_edit->>'grade' in ('A*', 'A', 'B', 'C', 'D', 'E') then p_edit->>'grade' end) else r.grade end
  where id = p_id;
  insert into public.activity_log (actor_id, actor_role, action, entity, entity_id, detail)
  values (auth.uid(), 'admin', 'review.' || p_status, 'review', p_id::text, jsonb_build_object('name', r.name));
  -- the review alert clears once Sir has dealt with it
  if p_status <> 'pending' and not exists (select 1 from public.reviews where status = 'pending') then
    update public.notifications set read_at = coalesce(read_at, now()) where kind = 'review' and read_at is null;
  end if;
  return jsonb_build_object('ok', true);
end $$;

create or replace function public.review_delete(p_id uuid) returns jsonb
language plpgsql security definer set search_path to ''
as $$
begin
  if not private.is_admin() then return jsonb_build_object('ok', false, 'reason', 'not_allowed'); end if;
  delete from public.reviews where id = p_id;
  insert into public.activity_log (actor_id, actor_role, action, entity, entity_id) values (auth.uid(), 'admin', 'review.delete', 'review', p_id::text);
  return jsonb_build_object('ok', true);
end $$;

revoke all on function public.review_submit(jsonb), public.reviews_public(), public.reviews_admin(text), public.review_set(uuid, text, jsonb), public.review_delete(uuid) from public;
grant execute on function public.review_submit(jsonb), public.reviews_public() to anon, authenticated;
grant execute on function public.reviews_admin(text), public.review_set(uuid, text, jsonb), public.review_delete(uuid) to authenticated;
