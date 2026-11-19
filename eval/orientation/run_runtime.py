"""Replay the matched orientation matrix against pinned AGP agent code."""

import argparse
import asyncio
import gzip
import json
import os
from pathlib import Path
import shutil
import sys
import subprocess
import tempfile

from prepare import ARMS, ROOT, canonical, packet, scenarios

PIN = "3e3b363fff3d68dbe97fa95c0e21a7c7f92847d5"
CONFIGURATION = (
    f"AGP {PIN}; Genkit core synthetic locality; deterministic offline "
    "fixture-vocabulary policy, no decoding or embeddings; bounded passages, "
    "no agent writes; isolated in-memory SQLite archive and chat per scenario "
    "and arm; native metadata notebook briefs filtered at transport; frozen "
    "base and follow-up wording plus shared native runtime protocol; "
    "12 calls / 12000 peak / 48000 total UTF-8 bytes / 90 tool calls per turn"
)


def build_worker(scratch, dart):
    git = ["git", "--no-optional-locks", "-C", str(ROOT.parents[1])]
    # Archive the immutable package source. The integration checkout can
    # advance while this evaluator runs. Never copy its generated files.
    with tempfile.TemporaryFile(dir=scratch) as archive:
        subprocess.run([*git, "archive", PIN, "packages"], stdout=archive, check=True)
        archive.seek(0)
        subprocess.run(["tar", "-xf", "-", "-C", str(scratch)], stdin=archive, check=True)

    agent = scratch / "packages/agp_agent"
    shutil.copytree(ROOT / "runtime", agent / "orientation_runtime")
    pubspec = agent / "pubspec.yaml"
    # Same system SQLite hook used by the production packages for offline tests.
    chat_pubspec = (agent.parent / "agp_chat/pubspec.yaml").read_text()
    with pubspec.open("a") as file:
        file.write("\nhooks:\n" + chat_pubspec.split("\nhooks:\n", 1)[1])

    env = os.environ | {"DART_SUPPRESS_ANALYTICS": "true", "TMPDIR": str(scratch)}
    offline = ["unshare", "--user", "--map-root-user", "--net", str(dart)]
    for args in [
        ["pub", "get", "--offline", "--enforce-lockfile"],
        ["analyze", "--fatal-infos", "orientation_runtime"],
        ["build", "cli", "-t", "orientation_runtime/worker.dart", "-o", str(scratch / "worker")],
    ]:
        subprocess.run([*offline, *args], cwd=agent, env=env, check=True, timeout=120)
    return scratch / "worker/bundle"


async def replay(bundle, scratch):
    # Minimal filesystem and a separate network namespace. The worker sees
    # the compiled program and system libraries, never fixtures or rubrics.
    launcher = [
        "bwrap", "--unshare-net", "--unshare-pid", "--die-with-parent",
        "--clearenv", "--ro-bind", "/usr", "/usr", "--symlink", "usr/lib", "/lib",
        "--symlink", "usr/lib64", "/lib64", "--dev", "/dev", "--proc", "/proc",
        "--ro-bind", str(bundle), "/runtime", "--", "/runtime/bin/worker",
    ]
    cells = []
    for case, (_, turns) in scenarios().items():
        for arm in ARMS:
            with tempfile.TemporaryFile(dir=scratch) as stderr:
                worker = await asyncio.create_subprocess_exec(
                    *launcher, stdin=asyncio.subprocess.PIPE,
                    stdout=asyncio.subprocess.PIPE, stderr=stderr, limit=1024 * 1024,
                )
                index = 0
                try:
                    for index in range(1, len(turns) + 1):
                        current = packet(case, index, arm)
                        del current["reference_briefings"]
                        current["retain_checkpoint"] = (
                            index < len(turns) and turns[index]["mode"] == "continued"
                        )
                        worker.stdin.write((canonical(current) + "\n").encode())
                        await asyncio.wait_for(worker.stdin.drain(), timeout=30)
                        line = await asyncio.wait_for(worker.stdout.readline(), timeout=30)
                        if not line:
                            raise ValueError("Worker ended before writing a cell")
                        cell = json.loads(line)
                        for key in ("case", "arm", "turn", "mode", "snapshot"):
                            if cell[key] != current[key]:
                                raise ValueError(f"Worker returned mismatched {key}")
                        cells.append(cell)
                    worker.stdin.close()
                    extra = await asyncio.wait_for(worker.stdout.read(1), timeout=30)
                    if extra or await asyncio.wait_for(worker.wait(), timeout=30):
                        raise ValueError("Unexpected worker output or exit status")
                except Exception as error:
                    raise RuntimeError(f"{case}/{arm}/{index}: {error}") from error
                finally:
                    if worker.returncode is None:
                        try:
                            worker.kill()
                        except ProcessLookupError:
                            pass
                        await worker.wait()
                    stderr.seek(0)
                    if diagnostic := stderr.read().decode(errors="replace"):
                        print(diagnostic, file=sys.stderr, end="")
    return {
        "version": 1,
        "kind": "offline-observation",
        "briefing_mode": "adapter",
        "configuration": CONFIGURATION,
        "cells": cells,
    }


def dart_sdk_path():
    found = shutil.which("dart")
    if found:
        dart = Path(found).resolve()
        flutter_sdk = dart.parent / "cache/dart-sdk/bin/dart"
        return flutter_sdk if flutter_sdk.exists() else dart
    return None


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("output", type=Path, help="Frozen trace (.json or .json.gz)")
    parser.add_argument("--dart", type=Path, default=dart_sdk_path(), help="Dart SDK binary")
    args = parser.parse_args()
    if args.dart is None:
        parser.error("Dart SDK binary required")
    with tempfile.TemporaryDirectory(prefix="agp-orientation-", dir="/tmp") as temp:
        scratch = Path(temp)
        bundle = build_worker(scratch, args.dart.resolve())
        trace = asyncio.run(replay(bundle, scratch))
    raw = (canonical(trace) + "\n").encode()
    if args.output.suffix == ".gz":
        # Fixed header allows byte-identical comparisons across reruns.
        raw = gzip.compress(raw, mtime=0)
    args.output.write_bytes(raw)
    print(f"Wrote {len(trace['cells'])} cells to {args.output}")


if __name__ == "__main__":
    main()
