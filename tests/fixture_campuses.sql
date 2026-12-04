-- Test-only campuses: the access tests were written on Sir Xahid's campus list (an academy with branches,
-- a few evening institutes). Added right after 0002 in the test database only, never on the live one,
-- so the same ~200 checks run unchanged against Sir Fazil's schema.
insert into public.campuses (name, kind, area, sort) values
  ('The Professionals Core', 'evening', 'Bahadurabad · Johar · Gulshan', 50),
  ('The Classroom (TCR)', 'evening', 'North Nazimabad', 51),
  ('Success Institute', 'evening', null, 52),
  ('The Caspian Institute', 'evening', null, 53),
  ('Panwala Institute', 'evening', null, 54),
  ('EVO Institute', 'evening', null, 55),
  ('Kashan''s Academy', 'evening', null, 56),
  ('SWK Solution', 'evening', null, 57),
  ('SKH Solutions', 'evening', null, 58),
  ('Askari Bahadurabad', 'evening', 'Bahadurabad', 59),
  ('MAB Academy', 'evening', null, 60),
  ('The Classmate', 'online', null, 61),
  ('Class-Inn', 'online', null, 62)
on conflict (name) do nothing;
