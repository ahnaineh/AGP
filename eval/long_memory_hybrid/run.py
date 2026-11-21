#!/usr/bin/env python3
"""Replay matched desktop investigation arms in a loopback-only namespace."""
import argparse
import gzip
import io
import importlib.util
import json
import os
from pathlib import Path
import subprocess
import tarfile
import tempfile

HERE = Path(__file__).resolve().parent
HOLDOUT = HERE.parent / "long_memory_holdout"
spec = importlib.util.spec_from_file_location("holdout_run", HOLDOUT / "run.py")
holdout = importlib.util.module_from_spec(spec)
spec.loader.exec_module(holdout)
capture, digest, frozen = holdout.capture, holdout.digest, holdout.frozen


def controls():
    files = {}
    for line in (HERE / "controls.sha256").read_text().splitlines():
        sha, name = line.split("  ", 1)
        blob = (HERE / name).read_bytes()
        if digest(blob) != sha:
            raise ValueError(f"Control fixture changed: {name}")
        files[name] = sha
    return files


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("output", type=Path, help="New evidence directory")
    parser.add_argument("--runtime", type=Path, help="Previously captured runtime.tar.gz")
    native = parser.add_mutually_exclusive_group(required=True)
    native.add_argument("--cache", type=Path, help="Pinned E5 artifact cache")
    native.add_argument("--install", type=Path, help="Existing E5 model root")
    native.add_argument("--lexical-only", action="store_true", help="Record just the lexical reference")
    args = parser.parse_args()
    for path in (args.cache, args.install):
        if path is not None and not path.is_dir():
            parser.error(f"E5 directory does not exist: {path}")
    fixture_hashes, control_hashes = frozen(), controls()
    snapshot = args.runtime.read_bytes() if args.runtime else capture()
    args.output = args.output.resolve()
    args.output.mkdir()
    (args.output / "runtime.tar.gz").write_bytes(snapshot)
    env = {key: os.environ[key] for key in ("PATH", "HOME", "PUB_CACHE", "LANG", "LC_ALL")
           if key in os.environ}
    env.update(CI="true", DART_SUPPRESS_ANALYTICS="true", FLUTTER_SUPPRESS_ANALYTICS="true")
    if args.cache:
        env["AGP_E5_TEST_CACHE"] = str(args.cache.resolve())
    if args.install:
        env["AGP_E5_TEST_INSTALL"] = str(args.install.resolve())
    offline = ["unshare", "--user", "--map-root-user", "--net", "sh", "-c",
               'ip link set lo up && exec "$@"', "agp-hybrid"]
    with tempfile.TemporaryDirectory(prefix="stage-", dir=args.output) as tmp:
        stage = Path(tmp)
        env["LONG_MEMORY_STAGE"] = tmp
        with tarfile.open(fileobj=io.BytesIO(snapshot), mode="r:gz") as archive:
            archive.extractall(stage, filter="data")
        runtime = json.loads((stage / "runtime.json").read_text())
        for name, sha in fixture_hashes.items():
            if name.startswith("inputs/"):
                blob = (HOLDOUT / name).read_bytes()
                if digest(blob) != sha:
                    raise ValueError(f"Holdout fixture changed during staging: {name}")
                target = stage / name
                target.parent.mkdir(parents=True, exist_ok=True)
                target.write_bytes(blob)
        control_input = (HERE / "controls.json").read_bytes()
        if digest(control_input) != control_hashes["controls.json"]:
            raise ValueError("Control input changed during staging")
        (stage / "controls.json").write_bytes(control_input)
        app = stage / "apps/agp"
        tests = app / "test"
        tests.mkdir()
        harness = {}
        for file in (HOLDOUT / "probe.dart", HERE / "replay_test.dart"):
            blob = file.read_bytes()
            harness[file.name] = digest(blob)
            (tests / file.name).write_bytes(blob)
        version = json.loads(subprocess.check_output(
            [*offline, "flutter", "--version", "--machine"], cwd=app, env=env))
        with (args.output / "run.log").open("w", buffering=1) as log:
            for command in (
                ["flutter", "pub", "get", "--offline", "--enforce-lockfile"],
                ["dart", "analyze", "--fatal-infos", "test"],
                ["flutter", "test", "--no-pub", "--reporter", "expanded", "test/replay_test.dart"],
            ):
                subprocess.run([*offline, *command], cwd=app, env=env, stdout=log,
                               stderr=subprocess.STDOUT, check=True, timeout=2100)
        trace = {
            "runtime": runtime,
            "runtime_archive_sha256": digest(snapshot),
            "fixtures": fixture_hashes,
            "controls": control_hashes,
            "harness": harness,
            "sdk": version,
            "arms": ["lexical"] if args.lexical_only else ["lexical", "hybrid"],
            "external_requests": 0,
            "runs": json.loads((stage / "raw.json").read_text()),
        }
    (args.output / "trace.json.gz").write_bytes(gzip.compress(
        (json.dumps(trace, ensure_ascii=False) + "\n").encode(), mtime=0))


if __name__ == "__main__":
    main()
