-- With practice and tests both in the 9 pm batch, Rs 60 a student is enough room for all six careful checks
-- (typed, or photos of about 5 pages an answer). Sir's saved defaults follow.
update private.settings set value = '60' where key = 'ai_student_rs';
update private.settings set value = jsonb_set(value::jsonb, '{ai_student_rs}', '"60"')::text where key = 'ai_defaults';
