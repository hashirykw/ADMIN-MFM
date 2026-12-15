-- 0094 · Notifications for everyone (Dec 2026)
--
--   1. Website visitors who aren't students can allow notifications once; their phone or laptop is saved here
--      (no name needed) and gets crash course, workshop and news alerts.
--   2. Sir (and the manager) send a notification from the admin panel: to website visitors, students, parents or
--      everyone, now or at a set time. Students and parents also see it in their portal bell.
--   3. An event date (a crash course or a workshop) sends a reminder by itself the day before, at 6 pm.
--   4. Every published crash course reminds visitors and students the day before it starts, at 6 pm.
--   A tick every 5 minutes sends whatever is due; the push function delivers to visitors' phones.

create table if not exists public.visitor_push (
  id bigint generated always as identity primary key,
  created_at timestamptz not null default now(),
  endpoint text not null unique check (length(endpoint) <= 800),
  p256dh text not null check (length(p256dh) <= 200),
  auth text not null check (length(auth) <= 100),
  topics text[] not null default '{crash,workshop,news}',
  ua text,
  last_sent timestamptz
);
alter table public.visitor_push enable row level security;
drop policy if exists visitor_push_staff on public.visitor_push;
create policy visitor_push_staff on public.visitor_push for select to authenticated using (private.is_admin());
revoke insert, update, delete on public.visitor_push from anon, authenticated;
grant select on public.visitor_push to authenticated;

create or replace function public.visitor_push_save(p jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare v_ip text := private.client_ip_hash(); v_n int;
begin
  if coalesce(p->>'endpoint', '') !~ '^https://' or length(coalesce(p->>'p256dh', '')) < 20 or length(coalesce(p->>'auth', '')) < 8 then
    return jsonb_build_object('ok', false);
  end if;
  if v_ip is not null then
    select count(*) into v_n from public.rate_limits where key = 'vp:' || v_ip and at > now() - interval '1 hour';
    if v_n >= 30 then return jsonb_build_object('ok', false, 'reason', 'too_many'); end if;
    insert into public.rate_limits (key) values ('vp:' || v_ip);
  end if;
  insert into public.visitor_push (endpoint, p256dh, auth, ua)
  values (left(p->>'endpoint', 800), left(p->>'p256dh', 200), left(p->>'auth', 100), left(p->>'ua', 160))
  on conflict (endpoint) do update set p256dh = excluded.p256dh, auth = excluded.auth;
  return jsonb_build_object('ok', true);
end $$;

create or replace function public.visitor_push_drop(p_endpoint text)
returns jsonb language sql security definer set search_path = '' as $$
  delete from public.visitor_push where endpoint = p_endpoint returning jsonb_build_object('ok', true)
$$;

-- ---------------------------------------------------------------- what Sir sends
create table if not exists public.broadcasts (
  id bigint generated always as identity primary key,
  created_at timestamptz not null default now(),
  created_by uuid references public.profiles(id) on delete set null,
  kind text not null default 'news' check (kind in ('crash', 'workshop', 'news', 'reminder')),
  audience text not null default 'everyone' check (audience in ('visitors', 'students', 'parents', 'everyone')),
  title text not null check (length(title) between 3 and 70),
  body text check (length(body) <= 220),
  link text check (link is null or link ~ '^/'),
  send_at timestamptz not null default now(),
  event_at timestamptz,
  crash_id uuid references public.crash_courses(id) on delete cascade,
  parent_id bigint references public.broadcasts(id) on delete cascade,
  sent_at timestamptz,
  sent_people integer not null default 0,
  sent_phones integer not null default 0,
  cancelled boolean not null default false
);
create index if not exists broadcasts_due on public.broadcasts (send_at) where sent_at is null and not cancelled;
create unique index if not exists broadcasts_crash_once on public.broadcasts (crash_id) where crash_id is not null;
alter table public.broadcasts enable row level security;
drop policy if exists broadcasts_staff on public.broadcasts;
create policy broadcasts_staff on public.broadcasts for select to authenticated using (private.is_admin());
revoke insert, update, delete on public.broadcasts from anon, authenticated;
grant select on public.broadcasts to authenticated;

alter table public.notifications drop constraint if exists notifications_kind_check;

create or replace function public.broadcast_create(p jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare v_id bigint; v_kind text := coalesce(nullif(p->>'kind', ''), 'news'); v_aud text := coalesce(nullif(p->>'audience', ''), 'everyone');
        v_at timestamptz := coalesce(nullif(p->>'send_at', '')::timestamptz, now()); v_ev timestamptz := nullif(p->>'event_at', '')::timestamptz;
        v_title text := btrim(coalesce(p->>'title', '')); v_body text := nullif(btrim(coalesce(p->>'body', '')), ''); v_link text := nullif(btrim(coalesce(p->>'link', '')), '');
begin
  if not private.is_admin() then raise exception 'not allowed' using errcode = '42501'; end if;
  if length(v_title) < 3 then raise exception 'Add a title' using errcode = 'P0001'; end if;
  if v_link is not null and v_link !~ '^/' then v_link := '/' || regexp_replace(v_link, '^https?://(www\.)?mohammadfazilmaniya\.com/?', ''); end if;
  insert into public.broadcasts (created_by, kind, audience, title, body, link, send_at, event_at)
  values (auth.uid(), v_kind, v_aud, left(v_title, 70), left(v_body, 220), left(v_link, 200), greatest(v_at, now() - interval '1 minute'), v_ev)
  returning id into v_id;
  -- an event: remind everyone the day before, at 6 pm Karachi time
  if v_ev is not null and (date_trunc('day', v_ev at time zone 'Asia/Karachi') - interval '6 hours') at time zone 'Asia/Karachi' > now() then
    insert into public.broadcasts (created_by, kind, audience, title, body, link, send_at, event_at, parent_id)
    values (auth.uid(), 'reminder', v_aud, left('Tomorrow: ' || v_title, 70),
            left(coalesce(v_body, 'Starts tomorrow, ' || to_char(v_ev at time zone 'Asia/Karachi', 'FMDay DD Mon, FMHH12:MI am') || '.'), 220), left(v_link, 200),
            (date_trunc('day', v_ev at time zone 'Asia/Karachi') - interval '6 hours') at time zone 'Asia/Karachi', v_ev, v_id);
  end if;
  insert into public.activity_log (actor_id, actor_role, action, entity, entity_id, detail)
  values (auth.uid(), 'admin', 'broadcast.created', 'broadcast', v_id::text, jsonb_build_object('title', v_title, 'audience', v_aud, 'at', v_at));
  perform private.broadcast_tick();
  return jsonb_build_object('ok', true, 'id', v_id);
end $$;

create or replace function public.broadcast_cancel(p_id bigint)
returns jsonb language plpgsql security definer set search_path = '' as $$
begin
  if not private.is_admin() then raise exception 'not allowed' using errcode = '42501'; end if;
  update public.broadcasts set cancelled = true where (id = p_id or parent_id = p_id) and sent_at is null;
  return jsonb_build_object('ok', found);
end $$;

create or replace function public.broadcast_admin()
returns jsonb language sql stable security definer set search_path = '' as $$
  select case when private.is_admin() then jsonb_build_object(
    'visitors', (select count(*) from public.visitor_push),
    'students', (select count(distinct s.profile_id) from public.push_subscriptions s join public.profiles pr on pr.id = s.profile_id where pr.role = 'student'),
    'parents', (select count(distinct s.profile_id) from public.push_subscriptions s join public.profiles pr on pr.id = s.profile_id where pr.role = 'parent'),
    'rows', coalesce((select jsonb_agg(to_jsonb(b) order by b.send_at desc) from (select * from public.broadcasts order by send_at desc limit 60) b), '[]'::jsonb)) end
$$;

-- ---------------------------------------------------------------- the tick: crash courses tomorrow, then everything due
create or replace function private.broadcast_tick()
returns void language plpgsql security definer set search_path = '' as $$
declare b public.broadcasts; v_n int; v_secret text := (select value from private.settings where key = 'push_hook_secret');
begin
  -- every published crash course: a reminder the day before it starts, at 6 pm
  insert into public.broadcasts (kind, audience, title, body, link, send_at, event_at, crash_id)
  select 'crash', 'everyone', left('Crash course starts tomorrow: ' || c.title, 70),
         left(coalesce(nullif(c.note, ''), 'Sir Fazil''s crash course starts tomorrow. Passages, Hadiths, the Seerah and full mocks before the exam.'), 220),
         '/crash-course', (c.starts::timestamp - interval '6 hours') at time zone 'Asia/Karachi', c.starts::timestamp at time zone 'Asia/Karachi', c.id
    from public.crash_courses c
   where c.published and c.starts > (now() at time zone 'Asia/Karachi')::date
     and not exists (select 1 from public.broadcasts x where x.crash_id = c.id);

  for b in select * from public.broadcasts where sent_at is null and not cancelled and send_at <= now() order by send_at limit 20 for update skip locked loop
    update public.broadcasts set sent_at = now() where id = b.id;
    -- students and parents: into their portal bell (their phones get it through the usual alert)
    if b.audience in ('students', 'parents', 'everyone') then
      insert into public.notifications (recipient_id, kind, title, body, link)
      select pr.id, case when b.kind in ('crash', 'workshop') then 'announcement' else 'announcement' end, b.title, b.body,
             coalesce(b.link, case when pr.role = 'parent' then '/parent' else '/portal' end)
        from public.profiles pr left join public.students s on s.id = pr.id
       where pr.status = 'active'
         and ((b.audience in ('students', 'everyone') and pr.role = 'student' and not coalesce(s.demo, false))
           or (b.audience in ('parents', 'everyone') and pr.role = 'parent'));
      get diagnostics v_n = row_count;
      update public.broadcasts set sent_people = v_n where id = b.id;
    end if;
    -- website visitors: the push function sends to every saved phone that wants this kind
    if b.audience in ('visitors', 'everyone') and to_regnamespace('net') is not null and v_secret is not null then
      execute 'select net.http_post(url := $1, body := $2, headers := $3)'
        using 'https://xgrqzlfmnkdosbaahkvn.supabase.co/functions/v1/push', jsonb_build_object('broadcast', b.id),
              jsonb_build_object('Content-Type', 'application/json', 'x-push-secret', v_secret);
    end if;
  end loop;
end $$;

-- what the push function needs for one broadcast
create or replace function public.broadcast_targets(p_id bigint)
returns jsonb language sql stable security definer set search_path = '' as $$
  select jsonb_build_object('title', b.title, 'body', b.body, 'link', b.link, 'kind', b.kind,
    'subs', coalesce((select jsonb_agg(jsonb_build_object('endpoint', v.endpoint, 'p256dh', v.p256dh, 'auth', v.auth))
                        from public.visitor_push v where (case when b.kind = 'reminder' then 'news' else b.kind end) = any (v.topics) or b.kind = 'reminder'), '[]'::jsonb))
  from public.broadcasts b where b.id = p_id
$$;
create or replace function public.broadcast_sent(p_id bigint, p_n integer)
returns void language sql security definer set search_path = '' as $$
  update public.broadcasts set sent_phones = p_n where id = p_id
$$;

do $cron$
begin
  if exists (select 1 from cron.job where jobname = 'broadcast-tick') then perform cron.unschedule('broadcast-tick'); end if;
  perform cron.schedule('broadcast-tick', '*/5 * * * *', 'select private.broadcast_tick()');
end $cron$;

revoke execute on function public.visitor_push_save(jsonb), public.visitor_push_drop(text), public.broadcast_create(jsonb), public.broadcast_cancel(bigint),
  public.broadcast_admin(), public.broadcast_targets(bigint), public.broadcast_sent(bigint, integer), private.broadcast_tick() from public;
grant execute on function public.visitor_push_save(jsonb), public.visitor_push_drop(text) to anon, authenticated, service_role;
grant execute on function public.broadcast_create(jsonb), public.broadcast_cancel(bigint), public.broadcast_admin() to authenticated;
grant execute on function public.broadcast_targets(bigint), public.broadcast_sent(bigint, integer) to service_role;
