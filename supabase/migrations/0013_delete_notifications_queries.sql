-- =====================================================================================
-- 0013 · tidying up
--   · everyone can remove their OWN notifications (one, or clear all)
--   · Sir can remove a website query (spam, tests); assistants still can't
-- =====================================================================================
grant delete on public.notifications to authenticated;
create policy n_del on public.notifications for delete to authenticated using (recipient_id = auth.uid());
grant delete on public.queries to authenticated;   -- row security keeps it to Sir (q_admin); assistants have no delete policy
