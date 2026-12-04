#!/usr/bin/env python3
"""Tests for 0079 (Dec 2026): new-student leads, required student email, 50 sign-ups a day per device,
Sir's campus list and TA jobs, routing with no registrations TA, renewals with a selfie, devices after a
renewal, paid access + grace + bulk extension, students' login copies, the fee-slip AI controls.
Run: python3 tests/signup_test.py  (local Postgres on /tmp:5433, see tests/db.py)"""
import json
from db import build, sql, check, user, done

print("setup: fresh database")
build()
ADMIN = user("admin", "ADMIN", "Sir Fazil Maniya")
TA_PAN = user("assistant", "TA-01", "Panwala TA", ["Panwala Institute"])
TA_CHK = user("assistant", "TA-02", "Checking TA", ["The Professionals Core (Bahadurabad)"])
S1 = user("student", "MFM-1001", "Ayesha", "Panwala Institute", phone="03001110001", parent_phone="03211110001")
S2 = user("student", "MFM-1002", "Bilal", "The Professionals Core (Bahadurabad)", phone="03001110002", parent_phone="03211110002")
j = lambda q, **k: json.loads(sql(q, **k)[0] or "null")
SELFIE = "/9j/" + "C" * 1200
code = lambda n: sql(f"select k.code from campus_codes k join campuses c on c.id=k.campus_id where c.name='{n}'")[0]
def form(**p):
    p.setdefault("selfie", SELFIE)
    return j("select submit_query('" + json.dumps(p).replace("'", "''") + "')", role="anon")

print("1 · new-student leads")
r = form(kind="lead", name="New Girl", phone="03330000001", email="new@gmail.com")
check("a lead needs only name, WhatsApp, email and a selfie", r["ok"])
check("a lead is kept as kind 'lead', with no parent number or roster check",
      sql("select kind || '|' || coalesce(parent_phone,'-') || '|' || coalesce(verify_state,'-') from queries where name='New Girl'")[0] == "lead|-|-")
check("a lead without an email is refused", form(kind="lead", name="No Mail", phone="03330000002")["reason"] == "email")
check("a lead without a selfie is refused", form(kind="lead", name="No Face", phone="03330000003", email="a@b.co", selfie="")["reason"] == "selfie")
check("a lead reaches a TA (never nobody)", sql("select assigned_to is not null from queries where name='New Girl'")[0] == "t")

print("2 · already a student")
base = dict(kind="existing", name="Old Boy", phone="03330000010", parent_phone="03450000010", campus="Panwala Institute",
            join_code=code("Panwala Institute"), gr_no="GR 77", syllabus="2058")
check("the student's own email is required", form(**base)["reason"] == "email")
check("with an email it goes through", form(**base, email="old@gmail.com")["ok"])
check("the campus is required", form(**{**base, "campus": "", "phone": "03330000011", "parent_phone": "03450000011"}, email="x@y.co")["reason"] == "campus")
sql("delete from rate_limits")
dev = "devCAMPUSphone12345"
for i in range(50):
    form(kind="lead", name=f"Class {i}", phone=f"0333{i:07d}", email=f"c{i}@gmail.com", device=dev)
check("50 sign-ups a day from one device are allowed", int(sql(f"select count(*) from queries where device_hash='{dev}'")[0]) == 50)
check("the 51st from that device is refused", form(kind="lead", name="Class 51", phone="03339999951", email="c51@gmail.com", device=dev)["reason"] == "device_day")

print("3 · Sir's campus list and TA jobs")
r = j("select campus_save('{\"name\":\"Test Academy Online\",\"kind\":\"online\"}')", as_user=ADMIN)
check("Sir adds a campus", r["ok"])
check("a new campus gets its join code by itself", sql("select count(*) from campus_codes k join campuses c on c.id=k.campus_id where c.name='Test Academy Online'")[0] == "1")
check("it shows on the sign-up list", "Test Academy Online" in sql("select signup_campuses()::text", role="anon")[0])
cid = sql("select id from campuses where name='Test Academy Online'")[0]
check("Sir renames it, and the old name still finds it",
      j(f"select campus_save('{{\"id\":\"{cid}\",\"name\":\"Test Academy (Online)\"}}')", as_user=ADMIN)["ok"]
      and sql("select 'Test Academy Online' = any(aliases) from campuses where name='Test Academy (Online)'")[0] == "t")
check("Sir hides it from sign-up", j(f"select campus_save('{{\"id\":\"{cid}\",\"signup\":false}}')", as_user=ADMIN)["ok"]
      and "Test Academy (Online)" not in sql("select signup_campuses()::text", role="anon")[0])
check("a TA can't change the campus list", j("select campus_save('{\"name\":\"Rogue\"}')", as_user=TA_PAN)["reason"] == "not_allowed")
check("no TP Core (Online) campus on Sir Fazil's list", sql("select count(*) from campuses where name='The Professionals Core (Online)'")[0] == "0")
check("Sir sets a TA's job on a campus", j(f"select ta_campus_set('{TA_CHK}', (select id from campuses where name='The Professionals Core (Bahadurabad)'), 'checking')", as_user=ADMIN)["ok"])
cov = {c["name"]: c for c in j("select campus_cover()", as_user=ADMIN)}
b = cov["The Professionals Core (Bahadurabad)"]
check("the campus card shows checking covered but registrations not (amber)", b["chk"] and not b["reg"])
check("a campus with nobody shows red", not cov["Success Institute"]["reg"] and not cov["Success Institute"]["chk"])
sql("delete from rate_limits")
r = form(kind="existing", name="Bahad Kid", phone="03330000020", parent_phone="03450000020", campus="The Professionals Core (Bahadurabad)",
         join_code=code("The Professionals Core (Bahadurabad)"), gr_no="GR 9", syllabus="2058", email="bk@gmail.com")
check("a checking-only TA doesn't get registrations; someone else does", r["ok"] and sql("select assigned_to from queries where name='Bahad Kid'")[0] not in ("", TA_CHK))
check("Sir is told there's no registrations TA", int(sql("select count(*) from notifications where title like 'No TA for The Professionals Core (Bahadurabad)%'")[0]) >= 1)
check("a TA can't give out campuses", j(f"select ta_campus_set('{TA_CHK}', (select id from campuses where name='Panwala Institute'), 'both')", as_user=TA_PAN)["reason"] == "not_allowed")

print("4 · renewals: selfie, paid access, devices")
check("renewing from the Register page needs a selfie",
      j("select renewal_query('{\"phone\":\"03001110001\",\"student_id\":\"MFM-1001\"}')", role="service_role")["reason"] == "selfie")
r = j("select renewal_query('" + json.dumps({"phone": "03001110001", "student_id": "MFM-1001", "selfie": SELFIE, "renew_device": "NEWPHONE-0000000001", "claim": "ab" * 32}) + "')", role="service_role")
check("with a selfie it's accepted", r["ok"])
QID = r["id"]
sql(f"insert into student_devices (student_id, device_id) values ('{S1}', 'OLDPHONE-000000000001'), ('{S1}', 'OLDLAPTOP-00000000001')")
sql(f"insert into auth.sessions (user_id) values ('{S1}')")
sql(f"update queries set ai = '{{\"paid_on\": \"2026-12-01\"}}' where id={QID}")
r = j(f"select approve_renewal({QID})", as_user=TA_PAN)
check("the TA approves the renewal", r["ok"])
check("access runs 30 days from the slip date", sql(f"select paid_until from students where id='{S1}'")[0] == "2026-12-31")
check("the old devices are signed out", sql(f"select count(*) from student_devices where student_id='{S1}'")[0] == "0"
      and sql(f"select count(*) from auth.sessions where user_id='{S1}'")[0] == "0")
OLD_SES = "00000000-0000-0000-0000-00000000dead"
check("an old device's session was ended, so it can't come back by itself",
      j(f"set request.jwt.claim.session_id = '{OLD_SES}'; select register_device('OLDPHONE-000000000001')", as_user=S1)["reason"] == "signed_out")
NEW_SES = sql(f"insert into auth.sessions (user_id) values ('{S1}') returning id")[0]
check("the renewing device (a fresh session) can", j(f"set request.jwt.claim.session_id = '{NEW_SES}'; select register_device('NEWPHONE-0000000001')", as_user=S1)["ok"])
check("then the student may add one more device", j("select register_device('OLDLAPTOP-00000000001')", as_user=S1)["ok"])

print("5 · grace, lock and bulk extension")
sql(f"update students set paid_until = (now() at time zone 'Asia/Karachi')::date - 11 where id='{S2}'")
sql("select private.fee_sweep()")
check("past 30 days + 10 grace the portal locks", sql(f"select status from profiles where id='{S2}'")[0] == "fee_due")
sql(f"update students set paid_until = (now() at time zone 'Asia/Karachi')::date - 7 where id='{S1}'")
sql("delete from notifications")
sql("select private.fee_sweep()")
check("3 days before the end the student is told", int(sql(f"select count(*) from notifications where recipient_id='{S1}' and title like 'Your access ends in 3 days'")[0]) == 1)
check("a TA can't extend another campus", j("select access_extend('{\"campus\":\"" + sql("select id from campuses where name='The Professionals Core (Bahadurabad)'")[0] + "\",\"days\":15}')", as_user=TA_PAN)["reason"] == "not_allowed")
r = j("select access_extend('{\"days\":15,\"reason\":\"Paper on 15 April\"}')", as_user=ADMIN)
check("Sir extends everyone by 15 days", r["ok"] and r["count"] >= 2)
check("a locked student is opened again", sql(f"select status from profiles where id='{S2}'")[0] == "active")
check("their access now runs 15 days from today", sql(f"select paid_until = (now() at time zone 'Asia/Karachi')::date + 15 from students where id='{S2}'")[0] == "t")

print("6 · login copies")
sql(f"select login_copy_set('{S1}', 'MFM-2058-ABCD-EFGH')")
r = j("select my_login()", as_user=S1)
check("a student copies their own login", r["login_id"] == "MFM-1001" and r["password"] == "MFM-2058-ABCD-EFGH")
check("another student doesn't get it", (j("select my_login()", as_user=S2) or {}).get("password") is None)
check("the copy isn't readable by signed-in users", sql(f"select login_copy_get('{S1}')", as_user=S1, ok=False)[1] != 0)
check("the copy is encrypted in the table", "MFM-2058" not in sql("select enc::text from private.login_copies")[0])

print("7 · fee-slip AI controls")
check("Sir sees the fee AI and email counters", j("select fee_ai_admin()", as_user=ADMIN)["ok"])
check("a TA doesn't", j("select fee_ai_admin()", as_user=TA_PAN)["reason"] == "not_allowed")
check("only Sir switches it off", j("select fee_ai_set(false, 12)", as_user=TA_PAN)["reason"] == "not_allowed"
      and j("select fee_ai_set(false, 12)", as_user=ADMIN)["ok"] and j("select fee_rules()", role="service_role")["grace"] == 12)
sql("update queries set ai_state='doubtful', ai='{\"reason\":\"blurry\"}' where name='Old Boy'")
qid = sql("select id from queries where name='Old Boy'")[0]
check("a TA can't write the AI's verdict directly", (sql(f"update queries set ai_state='ok' where id={qid}", as_user=TA_PAN, ok=False), sql(f"select ai_state from queries where id={qid}")[0])[1] == "doubtful")
check("the TA sends a slip back", j(f"select query_ai_action({qid}, 'send_back', 'Send this month''s page')", as_user=TA_PAN)["ok"]
      and sql(f"select status from queries where id={qid}")[0] == "closed")
check("the TA marks an AI decision wrong", j(f"select query_ai_action({qid}, 'wrong', 'it was fine')", as_user=TA_PAN)["ok"]
      and sql(f"select ai->>'wrong' from queries where id={qid}")[0] == "true")
print("8 · selfie retake")
sql(f"update queries set student_id='{S1}' where id={qid}")
check("a TA asks for a new selfie", j(f"select selfie_ask({qid})", as_user=TA_PAN)["ok"]
      and sql(f"select selfie_retake from students where id='{S1}'")[0] == "t")
check("another student can't send a selfie for them", j("select selfie_retake('x')", as_user=TA_PAN)["reason"] == "not_allowed")
check("a broken image is refused", j("select selfie_retake('/9j/abc')", as_user=S1)["reason"] == "selfie")
import base64
good = "/9j/" + base64.b64encode(b"\xff" * 3000).decode()[4:]
check("the student sends a new selfie from the portal", j(f"select selfie_retake('{good}')", as_user=S1)["ok"]
      and sql(f"select selfie_retake from students where id='{S1}'")[0] == "f"
      and int(sql(f"select count(*) from queries q join query_selfies s on s.query_id=q.id where q.student_id='{S1}' and q.kind='other'")[0]) == 1)
done()
