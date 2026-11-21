#!/usr/bin/env python3
"""Run the frozen holdout in an offline disposable Flutter workspace."""
import argparse
import gzip
import hashlib
import io
import json
import os
from pathlib import Path
import shutil
import subprocess
import tarfile
import tempfile

HERE = Path(__file__).resolve().parent
ROOT = HERE.parents[1]


def digest(blob):
    return hashlib.sha256(blob).hexdigest()


def frozen():
    manifest = {}
    for line in (HERE / "fixtures.sha256").read_text().splitlines():
        checksum, name = line.split("  ", 1)
        data = (HERE / name).read_bytes()
        if digest(data) != checksum:
            raise ValueError(f"Frozen fixture changed: {name}")
        manifest[name] = checksum
    return manifest


def git(*args):
    return subprocess.check_output(["git", "--no-optional-locks", *args], cwd=ROOT)


def runtime_files():
    names = git("ls-files", "--cached", "--others", "--exclude-standard", "-z",
                "--", "apps/agp", "packages").decode().split("\0")
    selected = {"lib", "hook", "assets", "pubspec.yaml", "pubspec.lock",
                "analysis_options.yaml"}
    return {
        name: (ROOT / name).read_bytes()
        for name in sorted(set(names))
        if len(Path(name).parts) >= 3
        and Path(name).parts[2] in selected
        and (ROOT / name).is_file()
    }


def capture():
    head = git("rev-parse", "HEAD").decode().strip()
    blobs = runtime_files()
    if blobs != runtime_files() or head != git("rev-parse", "HEAD").decode().strip():
        raise ValueError("Runtime changed during snapshot capture. Retry.")
    files = {"runtime.json": json.dumps({"head": head}).encode(), **blobs}
    memory = io.BytesIO()
    with tarfile.open(fileobj=memory, mode="w") as archive:
        for name, blob in files.items():
            entry = tarfile.TarInfo(name)
            entry.size = len(blob)
            archive.addfile(entry, io.BytesIO(blob))
    return gzip.compress(memory.getvalue(), mtime=0)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("output", type=Path, help="New output directory")
    parser.add_argument("--runtime", type=Path, help="Existing runtime.tar.gz to replay")
    args = parser.parse_args()
    manifest = frozen()
    snapshot = args.runtime.read_bytes() if args.runtime else capture()
    args.output.mkdir()
    (args.output / "runtime.tar.gz").write_bytes(snapshot)

    # Flutter test needs a loopback socket. This namespace has no other routes.
    offline = ["unshare", "--user", "--map-root-user", "--net", "sh", "-c",
               'ip link set lo up && exec "$@"', "long-memory-holdout"]
    flutter = shutil.which("flutter")
    dart = shutil.which("dart")
    if not flutter or not dart:
        parser.error("Flutter and Dart are required")
    env = {key: os.environ[key] for key in ("PATH", "HOME", "PUB_CACHE", "LANG", "LC_ALL")
           if key in os.environ}
    env.update(CI="true", DART_SUPPRESS_ANALYTICS="true", FLUTTER_SUPPRESS_ANALYTICS="true")
    with tempfile.TemporaryDirectory(prefix="agp-long-memory-") as temporary:
        scratch = Path(temporary)
        env["LONG_MEMORY_STAGE"] = temporary
        runtime_files_hashes = {}
        with tarfile.open(fileobj=io.BytesIO(snapshot), mode="r:gz") as archive:
            for member in archive:
                path = Path(member.name)
                if (path.is_absolute() or ".." in path.parts or not member.isfile()
                    or (path.parts[:2] != ("apps", "agp") and path.parts[0] != "packages"
                        and path != Path("runtime.json"))):
                    raise ValueError(f"Unexpected runtime archive member: {path}")
                blob = archive.extractfile(member).read()
                output = scratch / path
                output.parent.mkdir(parents=True, exist_ok=True)
                output.write_bytes(blob)
                runtime_files_hashes[member.name] = digest(blob)
        for name, checksum in manifest.items():
            if not name.startswith("inputs/"):
                continue
            blob = (HERE / name).read_bytes()
            if digest(blob) != checksum:
                raise ValueError(f"Frozen input changed while staging: {name}")
            output = scratch / name
            output.parent.mkdir(parents=True, exist_ok=True)
            output.write_bytes(blob)

        tests = scratch / "apps/agp/test"
        tests.mkdir()
        harness = {}
        for name in ("replay_test.dart", "probe.dart"):
            blob = (HERE / name).read_bytes()
            harness[name] = digest(blob)
            (tests / name).write_bytes(blob)
        version = json.loads(subprocess.check_output(
            [*offline, flutter, "--version", "--machine"], cwd=tests.parent, env=env))
        for command in (
            [flutter, "pub", "get", "--offline", "--enforce-lockfile"],
            [dart, "analyze", "--fatal-infos", "test"],
            [flutter, "test", "--no-pub", "--reporter", "expanded", "test/replay_test.dart"],
        ):
            subprocess.run([*offline, *command], cwd=tests.parent, env=env,
                           check=True, timeout=240)
        trace = {
            "runtime": json.loads((scratch / "runtime.json").read_text()),
            "runtime_archive_sha256": digest(snapshot),
            "runtime_files": runtime_files_hashes,
            "sdk": version,
            "fixtures": manifest,
            "harness": harness,
            "external_requests": 0,
            "runs": json.loads((scratch / "raw.json").read_text()),
        }
    (args.output / "trace.json.gz").write_bytes(gzip.compress(
        (json.dumps(trace, ensure_ascii=False) + "\n").encode(), mtime=0))


if __name__ == "__main__":
    main()
