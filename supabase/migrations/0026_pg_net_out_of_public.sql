-- pg_net lives in the extensions schema, not public (Supabase advisor 0014). Its functions stay in
-- schema "net", which every caller here already uses (net.http_post), so nothing else changes.
drop extension if exists pg_net;
create extension pg_net with schema extensions;
