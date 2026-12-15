#!/usr/bin/env python3
"""Load Sir Fazil's notes into the checker's reference (public.note_chunks, migration 0095).

Two ways in:
  1. From the website's free notes reader (the four notes booklets), with a reading pass:
       python3 tools/notes-ingest.py --site https://mohammadfazilmaniya.com --pass <48 hex> --books nt-1-12,nt-1-34,nt-2-12,nt-2-34
  2. From Sir's original PDFs (notes or workbooks, text or scanned):
       python3 tools/notes-ingest.py --pdf "wb-1-3=Workbook 1.3.pdf" --pdf "nt-1-12=Notes 1.pdf"

Pages are read as text (pdftotext) or, for page pictures, with tesseract OCR. Each book is cut at its chapters
(from assets/campus/books-data.js in the website repo); long chapters are cut into ~1,200-word parts. A part that is
a model answer or a marking scheme is tagged so, and the checker ranks those first. Writes notes.sql to run in Supabase.
"""
import argparse, json, os, re, subprocess, sys, tempfile, time, urllib.request

SECTION = {"wb-1-1": "1.1", "wb-1-2": "1.2", "wb-1-3": "1.3", "wb-1-4": "1.4", "wb-2-1": "2.1", "wb-2-2": "2.2", "wb-2-3": "2.3", "wb-2-4": "2.4",
           "nt-1-12": "1.1", "nt-1-34": "1.3", "nt-2-12": "2.1", "nt-2-34": "2.3"}


def books_data(site_repo):
    js = open(os.path.join(site_repo, "assets/campus/books-data.js"), encoding="utf-8").read()
    js = js[js.index("["): js.rindex("]") + 1]
    return {b["id"]: b for b in json.loads(js)}


def ocr_png(png):
    out = subprocess.run(["tesseract", png, "-", "--psm", "4", "-l", "eng"], capture_output=True, text=True)
    return out.stdout


def page_from_site(site, book, n, token, tmp):
    req = urllib.request.Request(f"{site}/api/book?b={book}&p={n}", headers={"X-Reader": token})
    data = urllib.request.urlopen(req, timeout=60).read()
    src = os.path.join(tmp, f"{book}-{n}.avif"); png = src[:-5] + ".png"
    open(src, "wb").write(data)
    subprocess.run(["ffmpeg", "-loglevel", "error", "-y", "-i", src, png], check=True)
    return ocr_png(png)


def pages_from_pdf(path, tmp):
    n = int(re.search(r"Pages:\s+(\d+)", subprocess.run(["pdfinfo", path], capture_output=True, text=True).stdout).group(1))
    for i in range(1, n + 1):
        t = subprocess.run(["pdftotext", "-layout", "-f", str(i), "-l", str(i), path, "-"], capture_output=True, text=True).stdout
        if len(t.strip()) < 40:                                     # a scanned page: read the picture
            base = os.path.join(tmp, f"p{i}")
            subprocess.run(["pdftoppm", "-r", "200", "-f", str(i), "-l", str(i), "-png", "-singlefile", path, base], check=True)
            t = ocr_png(base + ".png")
        yield i, t


def clean(t):
    t = re.sub(r"[ \t]+", " ", t)
    t = re.sub(r"\n{3,}", "\n\n", t)
    return t.strip()


def chunks(book, meta, pages):
    """pages: {n: text}. Cut at the chapter starts, then into ~1,200-word parts."""
    chs = meta.get("chapters") or [[meta.get("title", book), 1]]
    starts = [(c[0], int(c[1])) for c in chs]
    last = max(pages) if pages else 0
    for i, (title, a) in enumerate(starts):
        b = (starts[i + 1][1] - 1) if i + 1 < len(starts) else last
        text = clean("\n".join(pages.get(p, "") for p in range(a, b + 1)))
        if len(text) < 80:
            continue
        # a model answer or a marking scheme inside the chapter becomes its own part
        bits = re.split(r"(?im)^(?=\s*(?:model answer|sample answer|marking scheme|mark scheme|examiner'?s? (?:report|comments?))\b)", text)
        for bit in bits:
            kind = "notes"
            head = bit[:80].lower()
            if re.match(r"\s*(model|sample) answer", head): kind = "model_answer"
            elif re.match(r"\s*mark(ing)? scheme", head): kind = "marking_scheme"
            elif re.match(r"\s*examiner", head): kind = "examiner"
            words = bit.split()
            for k in range(0, len(words), 1200):
                body = " ".join(words[k:k + 1300])
                if len(body) > 80:
                    yield {"book": book, "section": SECTION.get(book), "kind": kind, "title": f"{meta.get('title', book)} · {title}",
                           "pages": f"pp. {a}-{b}", "body": body[:19000]}


def sql(rows, books):
    q = lambda v: "null" if v is None else "'" + str(v).replace("'", "''") + "'"
    out = ["begin;", f"delete from public.note_chunks where book in ({', '.join(q(b) for b in books)});"]
    for r in rows:
        out.append(f"insert into public.note_chunks (book, section, kind, title, pages, body) values ({q(r['book'])}, {q(r['section'])}, {q(r['kind'])}, {q(r['title'])}, {q(r['pages'])}, {q(r['body'])});")
    out.append("commit;")
    return "\n".join(out)


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--site"); ap.add_argument("--pass", dest="token"); ap.add_argument("--books", default="nt-1-12,nt-1-34,nt-2-12,nt-2-34")
    ap.add_argument("--pdf", action="append", default=[], help="book-id=path.pdf")
    ap.add_argument("--site-repo", default="/home/claude/mfm")
    ap.add_argument("--out", default="notes.sql")
    a = ap.parse_args()
    meta = books_data(a.site_repo)
    rows, done = [], []
    with tempfile.TemporaryDirectory() as tmp:
        if a.site:
            for b in a.books.split(","):
                pages = {}
                for n in range(1, meta[b]["pages"] + 1):
                    time.sleep(1.7)   # the page server allows 400 pages per 10 minutes for one reading pass
                    try: pages[n] = page_from_site(a.site, b, n, a.token, tmp)
                    except Exception as e: print(b, n, e, file=sys.stderr)
                    if n % 20 == 0: print(b, n, "pages read", file=sys.stderr)
                rows += list(chunks(b, meta[b], pages)); done.append(b)
        for spec in a.pdf:
            b, path = spec.split("=", 1)
            pages = dict(pages_from_pdf(path, tmp))
            rows += list(chunks(b, meta.get(b, {"title": b, "chapters": [[b, 1]]}), pages)); done.append(b)
    open(a.out, "w", encoding="utf-8").write(sql(rows, done))
    print(f"{len(rows)} parts from {len(done)} books -> {a.out}")


if __name__ == "__main__":
    main()
