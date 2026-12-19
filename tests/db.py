"""Shared test setup: builds the whole schema from supabase/migrations into a fresh local database,
on top of tests/mock_supabase.sql. Needs only a local Postgres (no root, no extensions to install):
`create extension pg_net / pg_cron` lines are skipped because the mock provides those schemas."""
import os, re, subprocess, sys, uuid
HERE = os.path.dirname(os.path.abspath(__file__))
HOST, PORT, NAME = os.environ.get("PGHOST", "/tmp"), os.environ.get("PGPORT", "5433"), os.environ.get("PGDB", "mfm_test")
BASE = ["psql", "-h", HOST, "-p", PORT, "-U", os.environ.get("PGUSER", "postgres"), "-q"]
DB = BASE + ["-d", NAME, "-v", "ON_ERROR_STOP=1", "-tA"]
STAFF = set()

def build():
    subprocess.run(BASE + ["-c", f"drop database if exists {NAME}"], check=True, capture_output=True)
    subprocess.run(BASE + ["-c", f"create database {NAME}"], check=True, capture_output=True)
    subprocess.run(DB + ["-f", os.path.join(HERE, "mock_supabase.sql")], check=True, capture_output=True)
    mig = os.path.join(HERE, "..", "supabase", "migrations")
    for f in sorted(os.listdir(mig)):
        src = open(os.path.join(mig, f)).read()
        src = "\n".join(l if "pg_available_extensions" in l else
                        re.sub(r"(create|alter|drop) extension (if (not )?exists )?(pg_net|pg_cron)[^;]*;", "-- (mock provides this extension)", l, flags=re.I)
                        for l in src.split("\n"))
        r = subprocess.run(DB, input=src, capture_output=True, text=True)
        if r.returncode and os.environ.get("LENIENT"): print("  (skipped " + f + ": " + r.stderr.strip().splitlines()[0][:110] + ")"); continue
        if r.returncode: sys.exit("migration " + f + " failed: " + r.stderr[-1500:])
        if f.startswith("0002_"):   # test-only campuses (see tests/fixture_campuses.sql)
            subprocess.run(DB + ["-f", os.path.join(HERE, "fixture_campuses.sql")], check=True, capture_output=True)

def sql(q, as_user=None, role=None, ok=True, aal=None):
    pre = ""
    if role == "anon": pre = "set role anon; "
    elif role == "service_role": pre = "set role service_role; set request.jwt.claim.role = 'service_role'; "
    elif as_user:
        aal = aal or ("aal2" if as_user in STAFF else "aal1")
        pre = f"set role authenticated; set request.jwt.claim.sub = '{as_user}'; set request.jwt.claim.aal = '{aal}'; "
    r = subprocess.run(DB + ["-c", pre + q], capture_output=True, text=True)
    if ok and r.returncode != 0 and not os.environ.get("LENIENT"): raise RuntimeError(r.stderr.strip())
    if ok and r.returncode != 0: print("     ! " + r.stderr.strip().splitlines()[0][:160])
    return (r.stdout.strip(), r.returncode, r.stderr.strip())

fails = 0
def check(name, cond):
    global fails
    print(("  PASS " if cond else "  FAIL ") + name); fails += (not cond)
def done():
    print(f"\n{'ALL PASSED' if not fails else str(fails) + ' FAILED'}"); sys.exit(1 if fails else 0)

def user(role, login, name, campus=None, syllabus="2058", phone=None, parent_phone=None, two_step=True):
    uid = str(uuid.uuid4())
    ph = f"'{phone}'" if phone else "null"
    sql(f"insert into auth.users (id,email) values ('{uid}','{login.lower()}@login.mohammadfazilmaniya.com');"
        f"insert into profiles (id,role,login_id,full_name,phone) values ('{uid}','{role}','{login}','{name}',{ph});")
    if role == "student":
        pp = parent_phone or "0300" + str(abs(hash(uid)) % 10**7).zfill(7)
        sql(f"insert into students (id,syllabus,campus_id,parent_phone) values ('{uid}','{syllabus}',(select id from campuses where name='{campus}'),'{pp}');")
    if role in ("admin", "assistant", "manager"):
        STAFF.add(uid)
        if two_step: sql(f"insert into auth.mfa_factors (user_id, status) values ('{uid}', 'verified')")
    if role == "assistant" and campus:
        for c in campus:
            sql(f"insert into assistant_campuses values ('{uid}',(select id from campuses where name='{c}'));")
    return uid
