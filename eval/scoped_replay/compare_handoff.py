"""Compare captured writer release with extraction from the same originals."""

import argparse
import json
from pathlib import Path
import re


def load(path):
    return json.loads(path.read_text())


def handoff(case):
    reserves = sorted(
        case.glob("call-*-reserve.json"),
        key=lambda path: int(path.name.split("-")[1]),
        reverse=True,
    )
    for reserve in reserves:
        for message in reversed(load(reserve)["request"]["messages"]):
            if message["role"] == "tool":
                result = json.loads(message["content"])
                if isinstance(result, dict) and "excerpts" in result:
                    return result["excerpts"]
    raise ValueError("No archive handoff in capture")


def terminal(case):
    outcome = load(case / "outcome.json")
    answer = "".join(
        json.loads(payload)["text"]
        for event, payload in outcome["events"]
        if event == "textAppended"
    )
    return outcome["state"][0], json.loads(answer)


def utf16(text):
    return len(text.encode("utf-16-le")) // 2


def named(line, names):
    return [
        name for name in names
        if re.search(r"(?<!\w)" + re.escape(name) + r"(?!\w)", line, re.IGNORECASE)
    ]


def extract(excerpts, names, predicate, originals):
    """Bind each assignment to one entity using its own or its preceding line."""
    found = {name: {} for name in names}
    for excerpt in excerpts:
        ref = excerpt["source"]
        original = originals[ref["id"]].encode("utf-16-le")
        span = original[2 * ref["start_utf16"]:2 * ref["end_utf16"]].decode("utf-16-le")
        parts = excerpt["parts"]
        assert "".join(part[1] if isinstance(part, list) else part for part in parts) == span
        previous = None
        cursor = 0
        for part in parts:
            if isinstance(part, str):
                if part.strip() or "\n" in part:
                    previous = None
                cursor += len(part)
                continue
            _, line = part
            if re.fullmatch(predicate, line, re.IGNORECASE):
                bindings, start = named(line, names), cursor
                if not bindings and previous is not None:
                    anchor, start = previous
                    bindings = named(anchor, names)
                if len(bindings) == 1:
                    found[bindings[0]][line] = {
                        "line": line,
                        "original": span[start:cursor + len(line)],
                        "ref": {
                            **ref,
                            "start_utf16": ref["start_utf16"] + utf16(span[:start]),
                            "end_utf16": ref["start_utf16"] + utf16(span[:cursor + len(line)]),
                        },
                    }
            previous = line, cursor
            cursor += len(line)
    return {
        name: next(iter(rows.values())) if len(rows) == 1 else None
        for name, rows in found.items()
    }


def main():
    args = argparse.ArgumentParser(description=__doc__)
    args.add_argument("case", type=Path)
    args.add_argument("corpus", type=Path)
    args.add_argument("--name", action="append", required=True)
    args.add_argument("--predicate", required=True, help="Complete assignment-line pattern")
    options = args.parse_args()
    originals = {
        f"minutes-{index}": meeting[1]
        for index, meeting in enumerate(load(options.corpus)["meetings"], start=1)
    }
    question, answer = terminal(options.case)
    print(json.dumps({
        "question": question,
        "existing": {"text": answer["text"], "refs": answer["evidence"]},
        "extractive": extract(
            handoff(options.case), options.name, options.predicate, originals,
        ),
    }, indent=2, ensure_ascii=False))


if __name__ == "__main__":
    main()
