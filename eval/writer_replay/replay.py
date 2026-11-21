#!/usr/bin/env python3
"""Send frozen synthetic writer requests to a local llama.cpp server."""
import argparse
import http.client
import json
from pathlib import Path
import time


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("experiment", choices=("writer32", "decisions-before", "decisions-after"))
    parser.add_argument("output", type=Path, help="New JSONL file for local drafts")
    parser.add_argument("--port", type=int, default=8080)
    parser.add_argument("--case", action="append", help="Case ID to replay. Repeat to select multiple cases.")
    args = parser.parse_args()

    fixtures = json.loads(Path(__file__).with_name("requests.json").read_text())
    cases = fixtures["experiments"][args.experiment]
    selected = args.case or cases
    if unknown := set(selected) - cases.keys():
        parser.error(f"Unknown case IDs: {', '.join(sorted(unknown))}")

    with args.output.open("x", encoding="utf-8") as output:
        for case_id in selected:
            payload = fixtures["options"] | {
                "messages": [fixtures["messages"][n] for n in cases[case_id]]
            }
            start = time.monotonic()
            conn = http.client.HTTPConnection("127.0.0.1", args.port, timeout=180)
            row = {"id": case_id}
            try:
                conn.request("POST", "/v1/chat/completions", json.dumps(payload).encode(),
                             {"Content-Type": "application/json"})
                response = conn.getresponse()
                if response.status != 200:
                    raise ValueError(f"HTTP {response.status}")
                result = json.loads(response.read())
                row["draft"] = json.loads(result["choices"][0]["message"]["content"])
                row["usage"] = result.get("usage")
            except (OSError, http.client.HTTPException, KeyError, IndexError, ValueError) as error:
                row["error"] = str(error)
            finally:
                conn.close()
            row["wall_ms"] = round((time.monotonic() - start) * 1000)
            output.write(json.dumps(row, ensure_ascii=False) + "\n")
            output.flush()


if __name__ == "__main__":
    main()
