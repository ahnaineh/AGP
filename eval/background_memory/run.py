#!/usr/bin/env python3
"""Replay both arms against an isolated snapshot of the current runtime."""

import argparse
import gzip
import hashlib
import json
import os
from pathlib import Path
import shutil
import subprocess
import tempfile

HERE = Path(__file__).resolve().parent
ROOT = HERE.parents[1]


def digest(blob):
    return hashlib.sha256(blob).hexdigest()


def git(*args):
    return subprocess.check_output(["git", "--no-optional-locks", *args], cwd=ROOT)


def runtime_files():
    names = git("ls-files", "--cached", "--others", "--exclude-standard", "-z", "--",
                "apps/agp", "packages").decode().split("\0")
    for name in sorted(set(names) - {""}):
        path = Path(name)
        parts = path.parts
        root_len = 2
        if len(parts) < root_len + 1:
            continue
        if parts[root_len] in {"lib", "hook", "assets", "pubspec.yaml",
                               "pubspec.lock", "analysis_options.yaml"}:
            yield path


def snapshot(target):
    files = {}
    head = git("rev-parse", "HEAD").decode().strip()
    for path in runtime_files():
        source = ROOT / path
        if not source.is_file():
            continue
        if source.is_symlink():
            raise ValueError(f"Unexpected runtime symlink: {path}")
        blob = source.read_bytes()
        files[str(path)] = digest(blob)
        output = target / path
        output.parent.mkdir(parents=True, exist_ok=True)
        output.write_bytes(blob)
    current = {str(path): digest((ROOT / path).read_bytes())
               for path in runtime_files() if (ROOT / path).is_file()}
    if current != files or git("rev-parse", "HEAD").decode().strip() != head:
        raise ValueError("Runtime changed during snapshot. Run again once the edit is saved.")
    return {"head": head, "files": files}


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("trace", type=Path, help="New compressed raw trace path")
    args = parser.parse_args()
    if args.trace.exists():
        parser.error("Trace path must be new")
    flutter = shutil.which("flutter")
    dart = shutil.which("dart")
    if not flutter or not dart:
        parser.error("Flutter and Dart are required")
    # Flutter's test runner uses a loopback socket to its renderer. The
    # namespace gets only loopback, with no external interface or routes.
    offline = ["unshare", "--user", "--map-root-user", "--net", "sh", "-c",
               'ip link set lo up && exec "$@"', "agp-eval"]
    env = {k: os.environ[k] for k in
           ("PATH", "HOME", "PUB_CACHE", "FLUTTER_ROOT", "LANG", "LC_ALL") if k in os.environ}
    env.update(CI="true", DART_SUPPRESS_ANALYTICS="true", FLUTTER_SUPPRESS_ANALYTICS="true")
    fixtures = (HERE / "inputs/histories.json").read_bytes()
    frozen = dict(line.rstrip().split("  ", 1)[::-1] for line in
                  (HERE / "fixtures.sha256").read_text().splitlines())
    if digest(fixtures) != frozen["inputs/histories.json"]:
        raise ValueError("Replay input has changed since it was frozen")
    with tempfile.TemporaryDirectory(prefix="agp-background-eval-") as staging:
        scratch = Path(staging)
        env["AGP_MEETING_EVAL_STAGE"] = staging
        runtime = snapshot(scratch)
        (scratch / "input.json").write_bytes(fixtures)
        app = scratch / "apps/agp"
        tests = app / "test"
        tests.mkdir()
        helpers = {}
        for name in ("replay_test.dart", "probe.dart"):
            blob = (HERE / name).read_bytes()
            helpers[name] = digest(blob)
            (tests / name).write_bytes(blob)
        for command in (
            [flutter, "pub", "get", "--offline", "--enforce-lockfile"],
            [dart, "analyze", "--fatal-infos", "test"],
            [flutter, "test", "--no-pub", "--reporter", "expanded", "test/replay_test.dart"],
        ):
            subprocess.run([*offline, *command], cwd=app, env=env, check=True, timeout=240)
        raw = json.loads((scratch / "raw.json").read_bytes())
    trace = {"version": 1, "runtime": runtime, "replay_sources": helpers,
             "input_sha256": digest(fixtures), "external_dispatches": 0, "runs": raw}
    with args.trace.open("xb") as output:
        output.write(gzip.compress((json.dumps(trace, ensure_ascii=False) + "\n").encode(), mtime=0))
    print(f"Wrote {len(raw)} paired history arms to {args.trace}")


if __name__ == "__main__":
    main()
