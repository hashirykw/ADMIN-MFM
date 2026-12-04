-- the public crash-course list is read-only for visitors and signed-in users (defence in depth;
-- the table underneath already refuses their writes)
revoke insert, update, delete, truncate, references, trigger on public.crash_public from anon, authenticated;
