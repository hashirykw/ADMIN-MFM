-- 28 Dec 2026: old queries keep an honest label (the original state and reason stay in ai.old_state / ai.old_reason). No status, login or email changes.
update public.queries set ai = ai || jsonb_build_object('old_state', ai_state, 'old_reason', ai->>'reason', 'reason', 'The automatic check was cut off before it finished (fixed 28 Dec). The team checked this one.'), ai_state = 'doubtful'
 where status = 'enrolled' and ai_state = 'not_slip' and not (ai ? 'is_payment') and ai->>'reason' like 'Not a payment: send%';
update public.queries set ai = ai || jsonb_build_object('old_state', ai_state, 'old_reason', ai->>'reason', 'reason', 'The slip is right. The team had already made the login.'), ai_state = 'ok'
 where status = 'enrolled' and ai_state = 'doubtful' and ai->>'reason' like '%(already_made)%';
update public.queries q set ai = q.ai || jsonb_build_object('old_reason', q.ai->>'reason', 'same_student', true, 'reason', 'This student sent the same form twice (first one: query ' || o.id || ').')
  from public.queries o
 where q.status = 'enrolled' and q.ai_state = 'dup' and q.ai ? 'same_photo' and o.id = (q.ai->>'same_photo')::bigint
   and right(regexp_replace(o.phone, '\D', '', 'g'), 10) = right(regexp_replace(q.phone, '\D', '', 'g'), 10);
