-- 0099 the exam workshop is held at ONE venue in Karachi for students from every campus (Dec 2026)
--   * Its in-person seat is the session place 'Venue in Karachi'. The venue's name, area and Google Maps link
--     live on the event itself (venue, area, map_url); Sir fills them in the admin panel ("In person at:
--     One venue in Karachi") once the venue is fixed. Until then the website says the venue is being finalised.
--   * Sign-ups for the in-person seat arrive with campus_text 'Venue in Karachi'.
--   * No function changes: event_register already accepts any place listed in sessions.
update public.crash_courses e set
  campuses = '{}',
  sessions = jsonb_build_array(jsonb_build_object('place', 'Venue in Karachi', 'when', e.when_text),
                               jsonb_build_object('place', 'Online', 'when', e.when_text)),
  note = 'A workshop with Sir Fazil just before the exam, at one venue in Karachi for students from every campus, and live online: how to plan, write and time every question for full marks.'
 where e.kind = 'workshop' and e.title = 'Exam workshop';
