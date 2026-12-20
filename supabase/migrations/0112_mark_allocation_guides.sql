-- 0112 (applied 20 Dec 2026 with execute_sql): the free answer check marked a single Question 1 passage
-- (Surah Zalzalah) out of 14 with "the allocation isn't shown". The marker's settings now carry the official
-- allocation, so it no longer guesses: Question 1 = 4 marks per passage or Hadith ((a) 2 + (b) 2), one passage = 4.
-- The same wording is in supabase/functions/ai-mark/index.ts for the next deploy (the live v3 gets it from here).
update private.settings set value = value || E'\n\nOFFICIAL MARK ALLOCATION (2058 / 0493). Use it whenever the student has not given the marks: Question 1 (themes or teachings of Qur''anic passages or Hadiths, and their importance today) is 4 marks for EACH passage or Hadith, (a) 2 + (b) 2, so 8 for the usual two. If only ONE passage or Hadith is answered, mark it out of 4 and set max_marks to 4. Questions 2-5: part (a) 10, part (b) 4, a whole question 14. Never mark a passage or Hadith answer out of 10 or 14, and never tell the student the allocation "isn''t shown" when the type of question tells you the marks.'
 where key = 'guide_general' and value not like '%OFFICIAL MARK ALLOCATION%';
update private.settings set value = value || E'\nIf the student answered only ONE passage or Hadith, it is out of 4: part (a) out of 2 and part (b) out of 2; set max_marks to 4.'
 where key = 'guide_passage' and value not like '%only ONE passage%';
