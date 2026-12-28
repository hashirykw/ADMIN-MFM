-- 28 Dec 2026: the names campuses use on their bank accounts and receipts, so the slip checker stops calling them "other campus".
update public.campuses c set aliases = (select array_agg(distinct a) from unnest(c.aliases || v.names) a)
  from (values
    ('Gives', array['GIVE', 'Global Immersive Virtual Education']),
    ('TP Core × TCR (North Nazimabad)', array['The Classroom', 'TCR']),
    ('TP Core × Burraq (Defence)', array['Burraq Academy'])
  ) v(name, names)
 where c.name = v.name;

-- sign-ups from before the checker was connected: the team made their logins and the slips are gone, so there is nothing left to wait for
update public.queries set ai_state = null
 where ai_state = 'waiting' and slip_path is null and status = 'enrolled' and ai is null;
