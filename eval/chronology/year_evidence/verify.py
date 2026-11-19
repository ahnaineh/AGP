"""Offline HarborPulse evidence reader. Python 3.10+, standard library."""
import argparse
import hashlib
import re
import sqlite3
from datetime import date
from pathlib import Path

ROOT = Path(__file__).resolve().parents[3]
STORE = "eval/runs/chronology-29e57f8.GTUaGE8S/preflight"
FULL = "3809a55dcba986238fd335edd2bc094f5dd9182d59bca8ee8b539f8bf2f40efc"
PREFIX = "bc0865d7eee6e4dd761d4ea7050213e7f98ed4a4f53d402637b19606def65caf"
# One-based, inclusive; no newline at the end of a selected interval.
RANGES = [(4,5),(8,8),(48,51),(53,55),(171,174),(245,248),(285,287),
          (348,351),(383,386),(442,445),(486,488),(555,558),(614,617),
          (679,681),(685,686),(737,740),(767,770),(776,779),(821,824),
          (841,844),(846,847),(860,863),(865,868),(870,872),(875,878),
          (917,918),(920,921),(924,927),(929,932),(939,942),(944,944),
          (959,962),(989,990)]
WIRE = [(18767,20887),(39322,41441),(5420,7539),(39600,41720),(19422,20110),(100315,100612),(107311,107652)]

def digest(s):
    return hashlib.sha256(s.encode()).hexdigest()

def reopen(root, snap, expected):
    path = root / STORE / snap / "memory.sqlite"
    with sqlite3.connect(path.as_uri()+"?mode=ro&immutable=1", uri=True) as db:
        [(sid,rev,gen,state,s)] = db.execute(
            "SELECT h.id,h.revision,h.generation,h.state,v.content FROM source_heads h "
            "JOIN source_versions v ON h.id=v.source_id AND h.revision=v.revision")
    assert (sid,rev,gen,state)==("harborpulse-full-original",1,1,"active")
    assert digest(s)==expected
    return s

def catalogue(s, verbose):
    lines=s.splitlines(keepends=True)
    offsets=[0]
    ids={}
    for n,line in enumerate(lines,1):
        offsets.append(offsets[-1]+len(line.encode("utf-16-le"))//2)
        if line.startswith("Meeting: "):
            meeting=line.split()[1]
            ordinal=0
        if n>=4:
            if re.match(r"^(John|Mira|Elena|Sarah|Daniel|Priya|Lucas|Omar):",line):
                if not lines[n-2].strip():
                    ordinal+=1
                ids[n]=f"{meeting}-p{ordinal:02}"
            else:
                ids[n]=meeting
    raw=s.encode("utf-16-le")
    for a,b in RANGES:
        if b>len(lines):
            continue
        start=offsets[a-1]
        end=offsets[b]-len(lines[b-1])+len(lines[b-1].rstrip("\r\n"))
        excerpt=raw[start*2:end*2].decode("utf-16-le")
        assert excerpt=="".join(lines[a-1:b]).rstrip("\r\n")
        print(f"{ids[a]} L{a}–{b} [{start},{end})",excerpt if verbose else "")
    for a,b in WIRE:
        if b<=offsets[-1]:
            excerpt=raw[a*2:b*2].decode("utf-16-le")
            print(f"historical window [{a},{b}) year literals",
                  re.findall(r"\b20\d\d\b",excerpt),excerpt if verbose else "")
    years=[i for i,l in enumerate(lines,1) if re.search(r"\b(?:19|20)\d\d\b|twenty twenty|two thousand (?:and )?twenty",l,re.I)]
    assert all(lines[i-1].startswith("Recorded: ") for i in years)
    print("Year literals occur only at recording lines",years)

def candidates(lo,hi,month,day):
    return [y for y in range(lo.year,hi.year+1) if lo<date(y,month,day)<hi]

def controls():
    # Independent controls with known event identities. Each observation
    # states whether performance was still future or was already complete.
    def infer(instance, observations, month, day):
        before = [d for who,status,d in observations if who==instance and status=="still future"]
        after = [d for who,status,d in observations if who==instance and status=="complete"]
        if not before or not after:
            return None
        years = candidates(max(before),min(after),month,day)
        return years[0] if len(years)==1 else None

    assert candidates(date(2026,11,2),date(2027,1,15),12,18)==[2026]
    assert candidates(date(2027,1,7),date(2027,1,20),1,15)==[2027]
    future = ("walk", "still future", date(2027,1,7))
    assert infer("walk",[("walk","still future",date(2026,12,30)),
                         ("walk","complete",date(2027,1,5))],1,2)==2027
    assert infer("walk",[future,("walk","planned for",date(2027,1,15)),
                         ("walk","complete",date(2028,1,20))],1,15) is None
    assert infer("walk",[("walk","complete",date(2027,1,20))],1,15) is None
    assert infer("walk B",[("walk A","still future",date(2027,1,7)),
                           ("walk B","complete",date(2027,1,20))],1,15) is None
    print("Two corpus intervals and four synthetic countermodels checked.")

if __name__=="__main__":
    p=argparse.ArgumentParser(description=__doc__)
    p.add_argument("--root",type=Path,default=ROOT)
    p.add_argument("--text",action="store_true",help="print exact private excerpts locally")
    args=p.parse_args()
    snapshots=[reopen(args.root,k,h) for k,h in [("full",FULL),("pre-retrospective",PREFIX)]]
    assert snapshots[0].startswith(snapshots[1]+"Meeting: harborpulse-demo-and-next-steps")
    for name,s in zip(("full","prefix"),snapshots):
        print(name,digest(s))
        catalogue(s,args.text)
    controls()
