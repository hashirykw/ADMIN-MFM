-- 0044 · Sir's budget alert: practice batches now run every 3 hours, not at 9 pm
select private.patch_fn('private.ai_cap_watch()'::regprocedure,
  'From now on practice answers also wait for the 9 pm batch, at half price.',
  'From now on practice answers also go in the half-price batch every 3 hours.');
