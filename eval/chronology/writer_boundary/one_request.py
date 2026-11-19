#!/usr/bin/env python3
"""Seal the exact request and demonstrate one admission with sockets disabled."""

import argparse
import json
import os
from pathlib import Path
import subprocess
import tempfile

from run import EVIDENCE, HERE, ROOT, TRACE, require, verified

GUARD_SHA = "ee467cb53087fd3aff06bacdb8923b7dbc19575db6aff2d6fc0f16a4e57674ff"


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("captured_request", type=Path)
    parser.add_argument("historical_guard", type=Path)
    args = parser.parse_args()
    evidence = json.loads(verified(TRACE / "evidence.json", EVIDENCE))
    dispatch = evidence["dispatches"][5]
    body = verified(args.captured_request, dispatch["request_sha256"])
    require(len(body) == 13411, "Unexpected wire size")
    guard = verified(args.historical_guard, GUARD_SHA)
    with tempfile.TemporaryDirectory(prefix="agp-one-writer-") as scratch:
        stage = Path(scratch)
        for name, contents in (
            ("writer.json", body),
            ("historical_guard.dart", guard),
            ("main.dart", (HERE / "guarded_request.dart.in").read_bytes()),
        ):
            (stage / name).write_bytes(contents)
        env = {k: os.environ[k] for k in ("PATH", "HOME", "PUB_CACHE", "FLUTTER_ROOT", "LANG", "LC_ALL")
               if k in os.environ}
        env["DART_SUPPRESS_ANALYTICS"] = "true"
        config = ROOT / "apps/agp/.dart_tool/package_config.json"
        subprocess.run(["dart", f"--packages={config}", str(stage / "main.dart"), scratch],
                       cwd=stage, env=env, check=True, timeout=30)


if __name__ == "__main__":
    main()
