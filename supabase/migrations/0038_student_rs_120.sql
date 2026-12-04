-- Every student gets all 5 practice checks and their 1 test on the careful AI.
-- At Rs 60 a student (Rs 10 a check), a careful check (about Rs 11, booked at its worst case of about Rs 16)
-- didn't fit for the 5th practice check, so it fell back to the standard AI. Rs 120 (Rs 20 a check) leaves room
-- for all six; it's only a safety ceiling, reached only by very long photo answers. A typical month is about Rs 51.
update private.settings set value = '120' where key = 'ai_student_rs';
