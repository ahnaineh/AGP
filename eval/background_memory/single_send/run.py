#!/usr/bin/env python3
"""Replay the frozen histories through real desktop Send with only loopback."""

import argparse
import gzip
import hashlib
import runpy
import json
import os
from pathlib import Path
import shutil
import subprocess
import tempfile

HERE = Path(__file__).resolve().parent
BASE = HERE.parent
snapshot = runpy.run_path(str(BASE / "run.py"))["snapshot"]


def digest(blob):
    return hashlib.sha256(blob).hexdigest()


def verify_baseline():
    for line in (HERE / "baseline.sha256").read_text().splitlines():
        expected, name = line.split("  ", 1)
        if digest((BASE / name).read_bytes()) != expected:
            raise ValueError(f"Frozen baseline mismatch: {name}")
    return digest((HERE / "baseline.sha256").read_bytes())


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("trace", type=Path, help="New compressed raw trace path")
    args = parser.parse_args()
    if args.trace.exists():
        parser.error("Trace path must be new")
    flutter, dart = shutil.which("flutter"), shutil.which("dart")
    if not flutter or not dart:
        parser.error("Flutter and Dart are required")
    offline = ["unshare", "--user", "--map-root-user", "--net", "sh", "-c",
               'ip link set lo up && test "$(ip -o link show | cut -d: -f2 | tr -d " ")" = lo && exec "$@"', "agp-eval"]
    env = {k: os.environ[k] for k in
           ("PATH", "HOME", "PUB_CACHE", "FLUTTER_ROOT", "LANG", "LC_ALL") if k in os.environ}
    env.update(CI="true", DART_SUPPRESS_ANALYTICS="true", FLUTTER_SUPPRESS_ANALYTICS="true")
    frozen_manifest = verify_baseline()
    fixtures = (BASE / "inputs/histories.json").read_bytes()
    gold_sha = digest((BASE / "gold/rubric.json").read_bytes())
    prior = json.loads(gzip.decompress((BASE / "trace.json.gz").read_bytes()))
    legacy_requests = [
        entry for run in prior["runs"] for turn in run["turns"]
        for category in ("chat_dispatches", "synthesis_dispatches")
        for entry in turn[category]
    ]
    with tempfile.TemporaryDirectory(prefix="agp-single-send-") as staging:
        scratch = Path(staging)
        env["AGP_MEETING_EVAL_STAGE"] = staging
        runtime = snapshot(scratch)
        (scratch / "input.json").write_bytes(fixtures)
        (scratch / "legacy-requests.json").write_text(json.dumps(legacy_requests))
        app = scratch / "apps/agp"
        tests = app / "test"
        tests.mkdir()
        helpers = {}
        for path in (BASE / "probe.dart", HERE / "replay_test.dart", HERE / "protocol.dart"):
            blob = path.read_bytes()
            helpers[path.name] = digest(blob)
            (tests / path.name).write_bytes(blob)
        for command in (
            [flutter, "pub", "get", "--offline", "--enforce-lockfile"],
            [dart, "analyze", "--fatal-infos", "test"],
            [flutter, "test", "--no-pub", "--reporter", "expanded", "test/replay_test.dart"],
        ):
            subprocess.run([*offline, *command], cwd=app, env=env, check=True, timeout=240)
        raw = json.loads((scratch / "raw.json").read_bytes())
    if verify_baseline() != frozen_manifest:
        raise ValueError("Frozen manifest changed during replay")
    trace = {"version": 1, "runtime": runtime, "replay_sources": helpers,
             "baseline_manifest_sha256": frozen_manifest,
             "baseline_trace_sha256": digest((BASE / "trace.json.gz").read_bytes()),
             "input_sha256": digest(fixtures), "gold_sha256": gold_sha,
             "external_dispatches": 0, "network_interfaces": ["lo"], **raw}
    with args.trace.open("xb") as output:
        output.write(gzip.compress((json.dumps(trace, ensure_ascii=False) + "\n").encode(), mtime=0))
    print(f"Wrote {len(raw['runs'])} paired history arms and {len(raw['controls'])} controls")


if __name__ == "__main__":
    main()
