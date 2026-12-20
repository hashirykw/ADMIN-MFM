-- 0111: a student's settings follow their account, not the device.
-- Theme, sound, the leaderboard switch, reading position in each book, the syllabus tracker and
-- past-paper scores used to live only in one browser, so a reload on another device (or a cleared
-- browser) put them back to the defaults. They are now kept on the student's row as one small JSON.
alter table public.students add column if not exists prefs jsonb not null default '{}'::jsonb;

create or replace function public.my_prefs() returns jsonb
language sql stable security definer set search_path = public as $$
  select coalesce((select s.prefs from public.students s where s.id = auth.uid()), '{}'::jsonb);
$$;

create or replace function public.set_my_prefs(p jsonb) returns jsonb
language plpgsql security definer set search_path = public as $$
declare
  clean jsonb := '{}'::jsonb; k text; v jsonb; merged jsonb;
begin
  if auth.uid() is null or p is null or jsonb_typeof(p) <> 'object' then return null; end if;
  for k, v in select * from jsonb_each(p) loop
    -- only the known settings; anything else is ignored
    if k ~ '^(ra-theme|ra-sound|xa-lb-hide|ilm-done|ilm-pp|ilm-exam-log|xa-bk-[a-z0-9-]{1,20}|xa-nt-[a-z0-9-]{1,40})$'
       and length(v::text) <= 20000 then
      clean := clean || jsonb_build_object(k, v);
    end if;
  end loop;
  if clean = '{}'::jsonb then return null; end if;
  update public.students s set prefs = s.prefs || clean
   where s.id = auth.uid() and length((s.prefs || clean)::text) <= 60000
   returning s.prefs into merged;
  -- the leaderboard switch also drives the board itself
  if clean ? 'xa-lb-hide' then
    update public.students set board_hidden = (clean->>'xa-lb-hide') in ('1', 'true') where id = auth.uid();
  end if;
  return merged;
end $$;

revoke all on function public.my_prefs(), public.set_my_prefs(jsonb) from public, anon;
grant execute on function public.my_prefs(), public.set_my_prefs(jsonb) to authenticated;
