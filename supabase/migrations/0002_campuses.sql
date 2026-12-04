-- The schools, academies and online batches Sir Fazil teaches at (same list and order as the website's config.js)
insert into public.campuses (name, kind, area, sort) values
  ('Online, directly with Sir Fazil', 'direct', null, 0),
  ('Crash course', 'crash', null, 1),
  ('Head Start School System', 'school', null, 10),
  ('Froebel''s Education Centre', 'school', null, 11),
  ('Credo School', 'school', null, 12),
  ('The Academy', 'school', null, 13),
  ('TP Core (Jauhar)', 'evening', 'Jauhar', 20),
  ('TP Core (Gulshan)', 'evening', 'Gulshan', 21),
  ('TP Core × TCR (North Nazimabad)', 'evening', 'North Nazimabad', 22),
  ('TP Core × Burraq (Defence)', 'evening', 'Defence', 23),
  ('Maniya''s (Bahadurabad)', 'evening', 'Bahadurabad', 24),
  ('Forte Institute', 'online', null, 30),
  ('Gives', 'online', null, 31),
  ('Max Academy', 'online', null, 32)
on conflict (name) do nothing;
