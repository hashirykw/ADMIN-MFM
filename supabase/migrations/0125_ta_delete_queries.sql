-- 28 Dec 2026: assistants can delete queries of their own campuses (or assigned to them), with the slip photo. The audit trigger keeps a full copy in activity_log.
create policy q_ta_del on public.queries for delete to authenticated using (
  private.is_assistant() and (assigned_to = (select auth.uid()) or campus_id in (select private.my_campus_ids())));
create policy slips_ta_delete on storage.objects for delete to authenticated using (
  bucket_id = 'slips' and private.is_assistant() and private.staff_ok() and exists (
    select 1 from public.queries q where q.slip_path = objects.name and (q.assigned_to = auth.uid() or q.campus_id in (select private.my_campus_ids()))));
