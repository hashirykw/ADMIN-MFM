import re
# topics the contents pages of the notes PDFs leave out, though the notes answer them (found 17 Dec 2026)
MISSING=[('4ccfb21f-DOC-20261207-WA0027','1.2',7,'Circumstances of Revelation (Duha & Nas)'),
 ('71ba6cb9-DOC-20261207-WA0028','1.3',5,'Open preaching and the Makkans’ reaction'),
 ('71ba6cb9-DOC-20261207-WA0028','1.4',8,'Hazrat Bilal bin Rabah (R) and Hazrat Abu Sufyan ibn Harb (R)'),
 ('71ba6cb9-DOC-20261207-WA0028','1.4',11,'Hazrat Salman al-Farsi (R) and Hazrat Ja’far ibn Abi Talib (R)'),
 ('71ba6cb9-DOC-20261207-WA0028','1.4',16,'The four daughters of the Holy Prophet ﷺ'),
 ('71ba6cb9-DOC-20261207-WA0028','1.4',18,'Hazrat Fatimah (R)'),
 ('7e5b4ae3-DOC-20261207-WA0030','2.4',8,'Revealed Books and Prophets'),
 ('7e5b4ae3-DOC-20261207-WA0030','2.4',30,'Itikaf and Layla tul Qadr')]
def locate(txt, sec, n):
    """offset of the line that starts question n in section sec, and its page number"""
    off=0
    for p in txt.split('\f'):
        if re.search(r'Section\s+'+re.escape(sec)+r'\b', p) and 'C O N T E N T S' not in p and 'CONTENTS' not in p.replace(' ',''):
            m=re.search(r'(?m)^[ \t]*Q\.?\s?'+str(n)+r'\)?(?=[ \t]*(\(a\)|\n|$| \(a\)))', p)
            if m:
                pg=re.search(r'PAG\s?E\s+(\d+)', p)
                return off+m.start(), int(pg.group(1)) if pg else None
        off+=len(p)+1
    return None, None
def inject(txt, book):
    """put a §E§ anchor before each missing question so it gets its own block"""
    marks=[]
    for b,sec,n,title in MISSING:
        if b!=book: continue
        pos,pg=locate(txt,sec,n); assert pos is not None, (sec,n)
        marks.append(pos)
    for pos in sorted(marks, reverse=True): txt=txt[:pos]+'§E0§\n'+txt[pos:]
    return txt
