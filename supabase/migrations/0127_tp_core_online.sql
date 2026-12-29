-- 29 Dec 2026: TP Core (Online), a branch of its own. The trigger gives it a join code; the same TAs as the other online branches handle it.
insert into public.campuses (name, kind, sort, aliases, active, signup, gr_required, papers_to_assistants)
select 'TP Core (Online)', 'online', 205, array['TP Core Online', 'The Professionals Core Online', 'The Professionals Core (Online)'], true, true, false, true
 where not exists (select 1 from public.campuses where name = 'TP Core (Online)');
insert into public.assistant_campuses (assistant_id, campus_id, jobs)
select ac.assistant_id, n.id, ac.jobs from public.assistant_campuses ac join public.campuses f on f.id = ac.campus_id and f.name = 'Forte Institute'
  cross join (select id from public.campuses where name = 'TP Core (Online)') n
 where not exists (select 1 from public.assistant_campuses x where x.assistant_id = ac.assistant_id and x.campus_id = n.id);
