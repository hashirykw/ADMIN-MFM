"""Sir Fazil's four notes booklets -> the paper checker's reference (public.note_chunks, migration 0095).

One entry per topic (the past-paper question in all its versions, then Sir's full answer: ANS (A) paragraph by
paragraph and ANS (B)), tagged model_answer, plus his rules for writing answers and the levels of response from the
booklets, tagged marking_scheme. Long topics are cut at paragraph breaks into parts of at most ~1,300 words.
Writes notes.sql (several files if large) to load with the Supabase SQL tool. Run from this folder after parse.py.
"""
import json, re
from missing import inject

BOOKS = [('4ccfb21f-DOC-20261207-WA0027', 'nt-1-12', ['1.1', '1.2']), ('71ba6cb9-DOC-20261207-WA0028', 'nt-1-34', ['1.3', '1.4']),
         ('d8c012ca-DOC-20261207-WA0029', 'nt-2-12', ['2.1', '2.2']), ('7e5b4ae3-DOC-20261207-WA0030', 'nt-2-34', ['2.3', '2.4'])]
NOISE = re.compile(r'^(@islamiyatwithmfm|@mohammadfazilmaniya|0333 2488819|mohammadfazilmaniya\.com|PAG E|STUDY NOTES|SIR MOHAMMAD FAZIL MANIYA|'
                   r'O Level Islamiyat 2058 · IGCSE 0493|Section \d\.\d|\d{1,3}|MARKS|I N S TA G R A M|YOUTUBE|W H AT S A P P|WEBSITE|'
                   r'S I R M O H A M M A D.*|N OT E S .*|Contents|CONTENTS.*|Continued from the previous page\.)$')
WORDS = 1300


def tidy(t):
    t = t.replace('\u200f', '').replace('\ufb01', 'fi').replace('\ufb02', 'fl').replace('‐\n', '').replace('\u00ad', '')
    t = re.sub(r'§[ES]\d+§', '', t)
    out, prev = [], None
    for l in t.split('\n'):
        l = re.sub(r'[ \t]+', ' ', l).strip()
        if not l or NOISE.match(l): continue
        l = l.replace('PA R A ', 'Para ').replace('PA S T PA P E R S', 'Past papers').replace('PA R T ( A )', 'Part (a)').replace('PA R T ( B )', 'Part (b)')
        if l == prev and re.fullmatch(r'Q\d+\s*\(a\)|Q\d+\(a\)', l): continue      # the repeated "Q6(a)" labels
        out.append(l); prev = l
    s = '\n'.join(out)
    s = re.sub(r'(\n(Q\d+\s*\(a\)))(\n\2)+', r'\1', s)
    return s.strip()


def parts(body):
    """cut at paragraph starts (Para n, ANS, Part (b), blank-ish breaks) into pieces of at most WORDS words"""
    paras = re.split(r'\n(?=Para \d|Para\s*\d\s*:|ANS|Part \(b\)|HADITH NO|PASSAGE #|Q\d+\s*\(a\))', body)
    res, cur = [], ''
    for p in paras:
        if cur and len((cur + '\n' + p).split()) > WORDS: res.append(cur); cur = p
        else: cur = (cur + '\n' + p) if cur else p
    if cur: res.append(cur)
    out = []
    for r in res:                                    # a single paragraph still too long: cut by lines
        if len(r) <= 19000: out.append(r); continue
        buf = ''
        for l in r.split('\n'):
            if len(buf) + len(l) > 9000: out.append(buf); buf = l
            else: buf = (buf + '\n' + l) if buf else l
        if buf: out.append(buf)
    return out


notes = json.load(open('notes.json'))
rows = []
for b, book, secs in BOOKS:
    raw = inject(open(b + '.raw.txt').read(), b)
    # Sir's rules for writing answers in each section (the block that opens it), and the levels of response
    for m in re.finditer(r'§S\d+§', raw):
        blk = raw[m.end():m.end() + 5000].split('PA S T PA P E R S')[0]
        if book != 'nt-2-12' and ('instructions for writing answers' in blk or 'HANDOUT' in blk):   # 2.1's opening block is added below
            sec = next((s for s in secs if ('Section ' + s) in raw[m.start():m.start() + 4000] or s in blk[:300]), secs[0])
            rows.append((book, sec, 'marking_scheme', f'Section {sec}: Sir Fazil\'s rules for writing answers', tidy(blk)))
    if book == 'nt-2-12':
        i = raw.find('Assessment objectives'); j = raw.find('Syllabus Content for Paper 2', i)
        rows.append((book, None, 'marking_scheme', 'Levels of response: AO1 knowledge, part (a), and AO2 understanding, part (b)', tidy(raw[i:j])))
        i = raw.find('SECTION 2.1: HADITHS'); j = raw.find('§E1§', i)
        rows.append((book, '2.1', 'marking_scheme', 'Section 2.1: guidelines for a Hadith part (a) and part (b)', tidy(raw[i:j])))
    # topics: the text between one anchor and the next, in contents order
    idx = [m.start() for m in re.finditer(r'§E\d+§', raw)]
    topics = [(s, t) for s in secs for t in notes[s]['topics']]
    for k, (sec, t) in enumerate(topics):
        if k >= len(idx): break
        body = tidy(raw[idx[k]:idx[k + 1] if k + 1 < len(idx) else len(raw)])
        if len(body.split()) < 25: continue
        name = t['t']
        q = (t.get('q') or '').strip()
        title = f"Section {sec} · {name}" + (f" · {q}" if q and q.lower() not in name.lower() else '')
        kind = 'marking_scheme' if name.startswith('Handout') else 'model_answer'
        ps = parts(body)
        for n, p in enumerate(ps):
            rows.append((book, sec, kind, title[:300] + (f' (part {n + 1} of {len(ps)})' if len(ps) > 1 else ''), p, f"p. {t.get('page')}" if t.get('page') else None))

rows = [r if len(r) == 6 else r + (None,) for r in rows]
lit = lambda s: 'NULL' if s is None else "'" + s.replace("'", "''") + "'"
files, cur, size = [], [], 0
for r in rows:
    v = f"({lit(r[0])},{lit(r[1])},'both',{lit(r[2])},{lit(r[3])},{lit(r[5])},{lit(r[4])})"
    if size + len(v) > 600_000 and cur: files.append(cur); cur, size = [], 0
    cur.append(v); size += len(v)
if cur: files.append(cur)
for i, f in enumerate(files):
    head = ("-- Sir Fazil's notes booklets for the paper checker (tools/notes/chunks.py)\n" +
            ("delete from public.note_chunks where book in ('nt-1-12','nt-1-34','nt-2-12','nt-2-34');\n" if i == 0 else ''))
    open(f'notes-{i + 1}.sql', 'w').write(head + 'insert into public.note_chunks (book, section, syllabus, kind, title, pages, body) values\n' + ',\n'.join(f) + ';\n')
from collections import Counter
print(len(rows), 'rows', Counter(r[2] for r in rows), 'files', len(files), [sum(len(x) for x in f) for f in files])
print('words', sum(len(r[4].split()) for r in rows), 'max chars', max(len(r[4]) for r in rows))
