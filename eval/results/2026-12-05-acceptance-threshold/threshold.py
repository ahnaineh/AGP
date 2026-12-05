"""Apply Duo's accept-or-review rule to recorded answer reports.

Offline: reads committed reports only, makes no model calls.
Run from the repository root:  python eval/results/2026-12-05-acceptance-threshold/threshold.py
"""
import json
import pathlib
from collections import Counter

ROOT = pathlib.Path(__file__).resolve().parents[3]
SETS = {
    # Development split: the rule was fixed by looking at these answers only.
    "Larkspur dev (development)": (sorted((ROOT / "eval/results/2026-12-02-baselines/final").glob("agent-*.json")), "dev"),
    # Held-out split, never used to tune the agent.
    "Larkspur test (held out)": (sorted((ROOT / "eval/results/2026-12-02-baselines/final").glob("agent-*.json")), "test"),
    # Real recorded meetings, written independently of Larkspur.
    "AMI ES2008 test (fresh)": ([ROOT / "eval/results/2026-12-02-ami/agent-1.json"], "test"),
}


def accept(q):
    """What the user sees: a full answer, every claim cited, no limitation notice."""
    return q["answer_status"] == "answered" and q["citations"] and not q["limitations"]


def verdict(q):
    j = q.get("judgement") or {}
    if q.get("status") != "answered" or not j.get("verdict"):
        return "failed or judge error"
    return j["verdict"]


def row(qs):
    c = Counter(verdict(q) for q in qs)
    n = len(qs)
    pct = lambda k: f"{c[k]} ({100 * c[k] / n:.1f}%)" if n else "0"
    return n, pct("correct"), pct("partial"), pct("incorrect"), c["failed or judge error"]


print("| Set | Group | Answers | Correct | Partial | Incorrect | Failed / judge error |")
print("|---|---|---:|---:|---:|---:|---:|")
for name, (paths, split) in SETS.items():
    qs = [q for p in paths for q in json.loads(p.read_text(encoding="utf-8"))["questions"] if q["split"] == split]
    for group, members in (("Accept", [q for q in qs if accept(q)]), ("Review", [q for q in qs if not accept(q)])):
        n, cor, par, inc, err = row(members)
        print(f"| {name} | {group} | {n} | {cor} | {par} | {inc} | {err} |")
