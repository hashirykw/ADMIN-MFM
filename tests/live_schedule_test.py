#!/usr/bin/env python3
"""Planned live classes (0107): who can plan, who can see, what a parent gets.
Run with LENIENT=1 (some older migrations patch functions that were only ever changed on the live database)."""
from db import build, sql, check, user, done
print("setup: fresh database"); build()
ADMIN = user("admin", "ADMIN", "Sir Fazil Maniya")
TA = user("assistant", "TA-01", "Panwala TA", ["Panwala Institute"])
S1 = user("student", "MFM-1001", "Ayesha", "Panwala Institute")
S2 = user("student", "MFM-1002", "Hamza", "Success Institute", "0493")
PA = user("parent", "P-1001", "Ayesha Mother"); sql(f"insert into parent_links values ('{PA}','{S1}')")
plan = lambda who, extra='"syllabi":["2058"]', at="now() + interval '2 days'": sql(f"""select live_plan(('{{"title":"Hadith practice","minutes":"75","note":"Bring notes",{extra}}}')::jsonb || jsonb_build_object('starts_at', {at}))""", as_user=who)[0]
check("Sir can plan a class", '"ok": true' in plan(ADMIN))
check("an assistant can't", "not_allowed" in plan(TA))
check("a student can't", "not_allowed" in plan(S1))
check("a past time is refused", '"time"' in plan(ADMIN, at="now() - interval '1 hour'"))
check("no audience is refused", '"audience"' in plan(ADMIN, extra='"syllabi":[]'))
cnt = lambda who: sql("select count(*) from live_schedule", as_user=who)[0]
check("the 2058 student sees it", cnt(S1) == "1")
check("the 0493 student doesn't", cnt(S2) == "0")
check("assistants see it", cnt(TA) == "1")
check("a parent can't read the table", cnt(PA) == "0")
check("visitors can't read it", sql("select count(*) from live_schedule", role="anon", ok=False)[1] != 0)
check("a student can't write to it", sql("insert into live_schedule (title,starts_at,all_students) values ('x class',now(),true)", as_user=S1, ok=False)[1] != 0)
fc = lambda who, s: sql(f"select live_for_child('{s}')", as_user=who)[0]
check("the parent sees the plan for their child", "Hadith practice" in fc(PA, S1))
check("but nothing for another child", fc(PA, S2) == '{"ok": false}')
check("planning sends no notification", sql("select count(*) from notifications where kind='live'")[0] == "0")
pid = sql("select id from live_schedule")[0]
sql("""select live_start('{"title":"Hadith practice","url":"https://youtu.be/abcdefghijk","syllabi":["2058"]}')""", as_user=ADMIN)
lid = sql("select id from live_classes")[0]
check("a started plan is linked", '"ok": true' in sql(f"select live_plan_started('{pid}','{lid}')", as_user=ADMIN)[0])
r = fc(PA, S1); check("the parent sees it live, not coming up", '"next": []' in r and '"now": {' in r); check("no video id reaches the parent", "abcdefghijk" not in r)
sql(f"select live_end('{lid}')", as_user=ADMIN); check("then under past, saved", '"saved": true' in fc(PA, S1))
check("a linked plan can't be deleted", '"ok": false' in sql(f"select live_unplan('{pid}')", as_user=ADMIN)[0])
plan(ADMIN); p2 = sql("select id from live_schedule where live_id is null")[0]
check("a student can't cancel", "not_allowed" in sql(f"select live_unplan('{p2}')", as_user=S1)[0])
check("Sir can cancel a plan", '"ok": true' in sql(f"select live_unplan('{p2}')", as_user=ADMIN)[0])
done()
