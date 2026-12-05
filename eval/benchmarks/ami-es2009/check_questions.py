"""Check questions.json against the transcripts before running dart lint.

Run from this folder:  python check_questions.py
Mirrors Benchmark.load: every evidence phrase must appear in a transcript
after lowercasing and keeping only letters and digits.
"""
import collections, json, pathlib, sys

HERE = pathlib.Path(__file__).resolve().parent
CATEGORIES = {"paraphrase_fact", "needle", "latest_state", "history", "multi_meeting", "attribution",
              "temporal", "aggregation", "undecided", "abstain_absent", "abstain_false_premise"}
FIELDS = {"id", "query", "split", "category", "evidence", "required_propositions", "forbidden_claims", "expect_abstain"}


def word_char(c):
    o = ord(c)
    return (48 <= o <= 57 or 65 <= o <= 90 or 97 <= o <= 122 or
            (o >= 0xC0 and o not in (0xD7, 0xF7) and not 0x2000 <= o <= 0x206F))


def norm(text):
    out, buf = [], []
    for c in text.lower():
        if word_char(c):
            buf.append(c)
        elif buf:
            out.append("".join(buf)); buf = []
    if buf:
        out.append("".join(buf))
    return " ".join(out)


transcripts = {p.stem: norm(p.read_text(encoding="utf-8").split("---\n", 1)[1]) for p in sorted((HERE / "meetings").glob("*.txt"))}
questions = json.loads((HERE / "questions.json").read_text(encoding="utf-8"))["questions"]
problems, seen = [], set()
for q in questions:
    qid = q.get("id", "?")
    if qid in seen: problems.append(f"{qid}: duplicate id")
    seen.add(qid)
    missing = FIELDS - set(q)
    if missing: problems.append(f"{qid}: missing {sorted(missing)}")
    if "meeting_ids" in q: problems.append(f"{qid}: remove meeting_ids (no hints)")
    if q.get("split") != "test": problems.append(f"{qid}: split must be test")
    if q.get("category") not in CATEGORIES: problems.append(f"{qid}: unknown category {q.get('category')}")
    abstain = q.get("category", "").startswith("abstain")
    if abstain != bool(q.get("expect_abstain")): problems.append(f"{qid}: expect_abstain should be {abstain}")
    if abstain and q.get("evidence"): problems.append(f"{qid}: abstain questions have no evidence")
    if not abstain and not q.get("evidence"): problems.append(f"{qid}: needs at least one evidence group")
    if not q.get("required_propositions"): problems.append(f"{qid}: needs required_propositions")
    for group in q.get("evidence", []):
        for phrase in group:
            n = norm(phrase)
            where = [m for m, t in transcripts.items() if n in t]
            if not where:
                problems.append(f'{qid}: phrase not in any transcript: "{phrase}"')
            elif len(n.split()) < 3:
                problems.append(f'{qid}: phrase "{phrase}" is very short; use 4+ words so it is specific')

counts = collections.Counter(q.get("category") for q in questions)
print(f"{len(questions)} questions:", dict(sorted(counts.items())))
if sum(v for k, v in counts.items() if k and k.startswith("abstain")) < 2:
    problems.append("add at least two abstain questions")
print("\n".join(problems) if problems else "All checks passed. Now run the dart lint.")
sys.exit(1 if problems else 0)
