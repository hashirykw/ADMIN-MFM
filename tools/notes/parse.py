import re, json, sys
from missing import MISSING, inject, locate
BOOKS=[('4ccfb21f-DOC-20261207-WA0027',['1.1','1.2']),('71ba6cb9-DOC-20261207-WA0028',['1.3','1.4']),('d8c012ca-DOC-20261207-WA0029',['2.1','2.2']),('7e5b4ae3-DOC-20261207-WA0030',['2.3','2.4'])]
def clean(s): return re.sub(r'\s+',' ',s.replace('\u200f','').replace('\ufb01','fi').replace('\ufb02','fl')).strip()
out={}
for b,secs in BOOKS:
    txt0=open(b+'.txt').read(); txt=inject(txt0,b)
    pages=txt.split('\f')
    # contents entries
    entries=[]; cur=None; heads={}
    for p in pages[5:11]:
        if 'C O N T E N T S' not in p and 'CONTENTS' not in p.replace(' ',''): continue
        L=p.split('\n'); pend=None
        for j,l in enumerate(L):
            if pend is not None:
                m2=re.match(r'^\s+(\S.+?)\s+(\d{1,3})\s*$',l)
                if m2 and cur:
                    t=m2.group(1); nx=L[j+1].strip() if j+1<len(L) else ''
                    if nx and not re.match(r'^\d\d(\s|$)',nx): t+=' '+nx
                    entries.append((cur,pend,clean(t),int(m2.group(2)))); pend=None; continue
            mp=re.match(r'^\s*(\d\d)\s*$',l)
            if mp: pend=int(mp.group(1)); continue
            m=re.match(r'^\s*S\s*E\s*C\s*T\s*I\s*O\s*N\s+(\d)\s*\.\s*(\d)\s*·\s*(.+?)\s+(\d+)\s+topics',l)
            if m:
                cur=m.group(1)+'.'+m.group(2); heads[cur]=(clean(m.group(3)), int(m.group(4))); continue
            m=re.match(r'^\s*(\d\d)\s+(.+?)\s+(\d{1,3})\s*$',l)
            if m and cur: entries.append((cur,int(m.group(1)),clean(m.group(2)),int(m.group(3))))
    # topics the contents pages leave out: slot each in before the first entry of its section with a higher question number
    for bb,sec,n,title in MISSING:
        if bb!=b: continue
        _,pg=locate(txt0,sec,n)
        qn=lambda e: int(re.match(r'Q(\d+)',e[2]).group(1)) if re.match(r'Q\d+',e[2]) else 0
        at=next((k for k,e in enumerate(entries) if e[0]==sec and qn(e)>n), max(k for k,e in enumerate(entries) if e[0]==sec)+1)
        entries.insert(at,(sec,0,'Q%d · %s'%(n,title),pg))
    # anchors
    idx=[(m.start(),k) for k,m in enumerate(re.finditer(r'§E(\d+)§',txt))]   # numbered by position, so the injected anchors fall in place
    blocks={}
    for i,(pos,n) in enumerate(idx):
        start=idx[i-1][0] if i else 0
        end=idx[i+1][0] if i+1<len(idx) else len(txt)
        pre=txt[max(start,pos-6000):pos]; body=txt[pos:end]
        pp=[]
        # past papers just before this anchor (after previous anchor's answers): take PAST PAPERS lines in the tail of pre after the last "ANS (B)" / "MARKING"
        tail=pre.split('ANS (B)')[-1]
        for l in tail.split('\n'):
            if 'PA S T PA P E R S' in l or 'PAST PAPERS' in l: pp+=re.findall(r'[JNSW]\d{4}/P\d+/Q\d+',l)
        lines=body.split('\n')
        for l in lines[:12]: pp+=re.findall(r'[JNSW]\d{4}/P\d+/Q\d+',l)
        # group heading: last non-noise line in tail before PAST PAPERS
        grp=None
        tl=[clean(x) for x in tail.split('\n') if clean(x)]
        noise=re.compile(r'SIR MOHAMMAD|O Level Islamiyat|S T U D Y|@islamiyat|^Section \d|PAGE \d|PA S T|^[JNSW]\d{4}/|MARKS|^\d+$|^§|Past Papers Questions|Concise|For an excellent')
        cand=[x for x in tl if not noise.search(x) and len(x)<80]
        # question (a)
        q=None
        m=re.search(r'Q\d+\s*\(a\)\s*(?:[JNSW]\d{4}/P\d+/Q\d+\s*)*([\s\S]{20,600}?)(?:\[\s*10\s*\]|\n\s*10\s*\n|\s10\s*\n|MARKS)',body)
        if m: q=clean(re.sub(r'[JNSW]\d{4}/P\d+/Q\d+','',m.group(1)))
        paras=[]
        for l in lines:
            mm=re.search(r'(?:Para\s*1\s*:|PA R A\s*\d+)\s+(.+)$',l)
            if mm:
                h=clean(mm.group(1))
                if h and len(h)<90 and h not in paras: paras.append(h)
        blocks[n]={'pp':list(dict.fromkeys(pp)),'q':q,'paras':paras,'grp_cand':cand[-3:]}
    # map entries to anchors in order
    an=sorted(blocks)
    for k,(sec,num,title,page) in enumerate(entries):
        bl=blocks.get(an[k]) if k<len(an) else {}
        out.setdefault(sec,{'title':heads[sec][0],'count':heads[sec][1],'topics':[]})['topics'].append({'num':num,'t':title,'page':page,**bl})
for s,v in out.items(): print(s, v['title'], v['count'], len(v['topics']))
json.dump(out,open('notes.json','w'),ensure_ascii=False,indent=1)

# --- questions from the raw text, and group headings
for b,secs in BOOKS:
    raw=inject(open(b+'.raw.txt').read(),b)
    idx=[(m.start(),k) for k,m in enumerate(re.finditer(r'§E(\d+)§',raw))]
    qs={}; gs={}
    for i,(pos,n) in enumerate(idx):
        end=idx[i+1][0] if i+1<len(idx) else len(raw)
        body=raw[pos:end]
        m=re.search(r'Q\d+\s*\(a\)',body)
        q=None
        if m:
            buf=[]
            for l in body[m.end():].split('\n'):
                l=clean(l)
                if not l: 
                    if buf: pass
                    continue
                if re.fullmatch(r'([JNSW]\d{4}/P\d+/Q\d+\s*)+',l): continue
                if re.fullmatch(r'\d+',l) or l=='MARKS' or l.startswith('ANS') or re.match(r'Q\d+\s*\(a\)',l): break
                l2=re.sub(r'\[\s*\d+\s*\]\s*$','',l); buf.append(l2)
                if re.search(r'\[\s*\d+\s*\]\s*$',l) or len(' '.join(buf))>400: break
            q=clean(' '.join(buf)) or None
        qs[n]=q
        pre=raw[max(0,pos-3000):pos].split('\n')
        cand=[clean(x) for x in pre if clean(x)]
        noise=re.compile(r'SIR MOHAMMAD|O Level Islamiyat|S T U D Y|@islamiyat|^Section \d|PAGE \d|PA S T|^[JNSW]\d{4}/|MARKS|^\d+$|^§|Past Papers|Concise|For an excellent|BENEFIT|EXAMPLE|REASON|\.$|\)$|^\d\)|marks')
        cand=[x for x in cand if not noise.search(x) and 3<len(x)<70]
        gs[n]=cand[-1] if cand else None
    # attach
    for sec in secs:
        pass
    an=sorted(qs)
    k=0
    for sec in secs:
        for t in out[sec]['topics']:
            if k<len(an): t['q']=qs[an[k]]; t['grp']=gs[an[k]]
            k+=1
json.dump(out,open('notes.json','w'),ensure_ascii=False,indent=1)
