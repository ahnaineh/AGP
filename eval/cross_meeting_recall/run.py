#!/usr/bin/env python3
"""Replay the frozen passage benchmark plus independent meetings on installed E5."""
import argparse
import gzip
import importlib.util
import io
import json
import os
import shutil
from pathlib import Path
import subprocess
import tarfile
import tempfile

HERE = Path(__file__).resolve().parent
PASSAGE = HERE.parent / "passage_selection"
spec = importlib.util.spec_from_file_location("hybrid_run", HERE.parent / "long_memory_hybrid/run.py")
paired = importlib.util.module_from_spec(spec)
spec.loader.exec_module(paired)
ROOT = paired.holdout.ROOT
digest = paired.digest


def verify(directory, manifest):
    pins = {}
    for line in Path(manifest).read_text().splitlines():
        sha, name = line.split("  ", 1)
        if digest((directory / name).read_bytes()) != sha:
            raise ValueError(f"Checksum mismatch: {directory / name}")
        pins[name] = sha
    return pins


def splice(text, at, replacement):
    if text.count(at) != 1:
        raise ValueError(f"Expected one instrumentation point: {at}")
    return text.replace(at, replacement)


def replay_harness():
    source = (paired.HERE / "replay_test.dart").read_text()
    source = splice(source, "      final records = [", """
      final passageControls = holdout.decode(
        File('${stage.path}/passage_controls.json').readAsStringSync(),
      );
      final records = [""")
    return splice(source, "          ],\n        ],\n        createHttpClient:", """
            if (hybrid)
              for (final wording in ['paraphrase', 'literal'])
                await _run(
                  stage,
                  holdout.objects(passageControls['meetings']).toList(),
                  holdout.objects(passageControls['cases']).toList(),
                  wording,
                  cache,
                  install,
                ),
          ],
        ],
        createHttpClient:""")


def stage_package_suites(stage):
    root = paired.holdout.ROOT
    directories = [
        "packages/agp_memory/bin",
        "packages/agp_memory/drift_schemas",
        "packages/agp_memory/example",
        "packages/agp_memory/test",
        "packages/agp_agent/example",
        "packages/agp_agent/test",
        "eval/fixtures",
    ]
    for relative in directories:
        shutil.copytree(root / relative, stage / relative, dirs_exist_ok=True)
    for name in ("run-5309f6d-evidence.json.gz", "run-52038e1-evidence.json.gz"):
        relative = Path("eval/chronology") / name
        (stage / relative).parent.mkdir(parents=True, exist_ok=True)
        shutil.copyfile(root / relative, stage / relative)
    for name in ("agp_memory", "agp_agent"):
        pubspec = stage / "packages" / name / "pubspec.yaml"
        if "\nhooks:" not in pubspec.read_text():
            with pubspec.open("a") as out:
                out.write("\nhooks:\n  user_defines:\n    sqlite3:\n      source: system\n")


def pins(install):
    return {
        "bundle": verify(install / "69ee2ac3d13ccd761dde7a793098c6e7c3ea6b0a4ce0ce0369e2efad8bfc19d4",
                                   HERE / "e5.sha256"),
        "frozen_passage": verify(PASSAGE, PASSAGE / "controls.sha256"),
        "independent": verify(HERE, HERE / "independent.sha256"),
        "fixtures": paired.frozen(),
        "controls": paired.controls(),
    }


def capture(base, arm, feature_snapshot=None):
    """Read merged tree plus only the requested retrieval files from disk."""
    head = paired.holdout.git("rev-parse", base).decode().strip()
    allowed = (
        "packages/agp_memory/lib/src/embedding_index.dart",
        "packages/agp_memory/lib/src/memory_run.dart",
        "packages/agp_memory/lib/src/passage_search.dart",
        "packages/agp_agent/lib/src/runtime.dart",
    )
    archive = paired.holdout.git("archive", base, "apps/agp", "packages", "eval/fixtures",
                                 "eval/chronology/run-5309f6d-evidence.json.gz",
                                 "eval/chronology/run-52038e1-evidence.json.gz")
    with tarfile.open(fileobj=io.BytesIO(archive)) as tar:
        files = {m.name: tar.extractfile(m).read() for m in tar if m.isfile()}
    if arm == "feature":
        scoped = (
            *allowed,
            "packages/agp_agent/lib/src/archive_scope.dart",
            "packages/agp_agent/lib/src/assistant.dart",
            "packages/agp_agent/lib/src/meeting_overview.dart",
            "packages/agp_memory/lib/src/meeting_overview.dart",
        )
        with tarfile.open(feature_snapshot) as snapshot:
            for name in scoped:
                files[name] = snapshot.extractfile(name).read()
    elif arm != "baseline":
        current = paired.holdout.runtime_files()
        if current != paired.holdout.runtime_files():
            raise ValueError("Workspace changed during capture. Retry.")
        files.update(current)
    return head, files


def harness():
    source = replay_harness()
    source = splice(source, "          ]) ...[\n            for (final wording in", """          ]) ...[
            if (env['CROSS_SCOPE'] != 'independent') ...[
            for (final wording in""")
    source = splice(
        source, "            if (hybrid)\n              for",
        "            if (hybrid || env['CROSS_MATCHED'] == '1')\n              for",
    )
    source = splice(source, "      final records = [", """
      final independent = holdout.decode(
        File('${stage.path}/independent.json').readAsStringSync(),
      );
      final records = [""")
    source = splice(source, "          ],\n        ],\n        createHttpClient:", """
            ],
            if (hybrid || env['CROSS_MATCHED'] == '1')
              await _run(
                stage,
                holdout.objects(independent['meetings']).toList(),
                holdout.objects(independent['cases']).toList(),
                'question',
                cache,
                hybrid ? install : null,
                restartBefore: env['CROSS_MATCHED'] == '1' ? 1 : null,
              ),
          ],
        ],
        createHttpClient:""")
    source = splice(
        source, "                  cache,\n                  install,",
        "                  hybrid ? cache : null,\n                  hybrid ? install : null,",
    )
    source = splice(
        source, "  String? install,\n) async {",
        "  String? install, {\n  int? restartBefore,\n}) async {",
    )
    source = splice(source, "      final question = entry[wording] as String;", """
      final restarting = turns.length == restartBefore;
      if (restarting) {
        await c.close();
        c = await DesktopController.open(profile);
        expect(c.turns.last.answer, turns.last['answer']);
        expect(await _citations(c, c.turns.last.answer), turns.last['citations']);
        c.configure(
          SessionProvider(LiveProvider.openai, 'offline-fixture', 'fixture-key'),
        );
        if (hybrid) {
          await c.embeddings.waitForMaintenance();
          expect(c.embeddings.serving, true, reason: c.embeddings.message);
        }
      }
      final question = entry[wording] as String;""")
    source = splice(source, "        'id': entry['id'],",
                              "        'id': entry['id'],\n        'restarted_before': restarting,")
    start = source.index("    if (install != null) {")
    end = source.index("    final setupMs = setup.elapsedMilliseconds;", start)
    source = source[:start] + """    final setup = Stopwatch()..start();
    if (hybrid) {
      final installed = Directory(install!);
      await LinuxX64E5Bundle.verifyInstalled(installed);
      await c.enableEmbeddings(installedModels: installed);
      expect(c.embeddings.enabled, true, reason: c.embeddings.message);
    }
""" + source[end:]
    source = splice(source, "await c.buildEmbeddings();",
                              "await c.embeddings.waitForMaintenance();")
    source = splice(source, "if (!c.embeddings.serving) await c.activateEmbeddings();",
                              "expect(c.embeddings.serving, true, reason: c.embeddings.message);")
    # Capture host work between each scripted reply and the next request.
    source = splice(source, "  final events = <Json>[];",
                              "  final events = <Json>[];\n  final clock = Stopwatch()..start();")
    return splice(source, "events.add({'role': role, 'request': body, 'output': reply});",
        "events.add({'role': role, 'request': body, 'output': reply, 'at_us': clock.elapsedMicroseconds});")


def main():
    p = argparse.ArgumentParser(description=__doc__)
    p.add_argument("output", type=Path)
    p.add_argument("--install", required=True, type=Path)
    p.add_argument("--base", default="0cafad901a8f748666bbb40301f178d38fc30037")
    p.add_argument("--arm", choices=["baseline", "chunks", "diversified", "combined", "workspace", "feature"], required=True)
    p.add_argument("--suite", action="store_true")
    p.add_argument("--feature-snapshot", type=Path,
                   help="Overlay the retrieval/overview files from a captured runtime on the base.")
    p.add_argument("--matched", action="store_true",
                   help="Run all questions in both lexical and E5 arms, including a restart.")
    p.add_argument("--independent-only", action="store_true",
                   help="Replay only the six independent queries in both arms.")
    args = p.parse_args()
    if (args.arm == "feature") != (args.feature_snapshot is not None):
        p.error("--feature-snapshot is required with --arm feature and otherwise unused")
    if args.independent_only:
        args.matched = True
    output = args.output.resolve()
    output.mkdir()
    install = args.install.resolve()
    before = pins(install)
    head, files = capture(args.base, args.arm, args.feature_snapshot)
    if args.arm in {"chunks", "diversified"}:
        key = "packages/agp_memory/lib/src/embedding_index.dart"
        if args.arm == "chunks":
            point = "_diversifyRankedPassages(hits, openings)"
            replacement = "hits"
        else:
            point = "_selectRankedPassage(text, chunks, terms, limited)"
            replacement = "_selectRankedPassage(text, chunks.take(1), terms, limited)"
        files[key] = splice(files[key].decode(), point, replacement).encode()
    hashes = {name: digest(blob) for name, blob in files.items()
              if name.startswith(("packages/agp_", "apps/agp/lib/"))}
    offline = ["unshare", "--user", "--map-root-user", "--net", "sh", "-c",
               'ip link set lo up && exec "$@"', "agp-cross-meeting"]
    with tempfile.TemporaryDirectory(prefix="stage-", dir=output) as tmp:
        stage = Path(tmp)
        env = {k: os.environ[k] for k in ("PATH", "HOME", "PUB_CACHE", "LANG", "LC_ALL") if k in os.environ}
        env.update(CI="true", DART_SUPPRESS_ANALYTICS="true", FLUTTER_SUPPRESS_ANALYTICS="true",
                   AGP_E5_TEST_INSTALL=str(install), LONG_MEMORY_STAGE=tmp, TMPDIR=tmp,
                   CROSS_MATCHED="1" if args.matched else "0",
                   CROSS_SCOPE="independent" if args.independent_only else "full")
        for name, blob in files.items():
            target = stage / name
            target.parent.mkdir(parents=True, exist_ok=True)
            target.write_bytes(blob)
        for name, sha in before["fixtures"].items():
            if name.startswith("inputs/"):
                copy_frozen(paired.HOLDOUT / name, stage / name, sha)
        for name, path, key in (
            ("controls.json", paired.HERE / "controls.json", "controls"),
            ("passage_controls.json", PASSAGE / "controls.json", "frozen_passage"),
            ("independent.json", HERE / "independent.json", "independent"),
        ):
            copy_frozen(path, stage / name, before[key][path.name])
        app = stage / "apps/agp"
        tests = app / "test"
        tests.mkdir(exist_ok=True)
        probe = (paired.HOLDOUT / "probe.dart").read_bytes()
        script = harness().encode()
        (tests / "probe.dart").write_bytes(probe)
        (tests / "cross_meeting_replay_test.dart").write_bytes(script)
        version = json.loads(subprocess.check_output([*offline, "flutter", "--version", "--machine"],
                                                     cwd=app, env=env))
        commands = [
            (app, ["flutter", "pub", "get", "--offline", "--enforce-lockfile"]),
            (app, ["dart", "analyze", "--fatal-infos", "test/cross_meeting_replay_test.dart"]),
            (app, ["flutter", "test", "--no-pub", "--reporter", "expanded", "test/cross_meeting_replay_test.dart"]),
        ]
        if args.suite:
            stage_package_suites(stage)
            for name in ("agp_memory", "agp_agent"):
                directory = stage / "packages" / name
                commands += [
                    (directory, ["dart", "pub", "get", "--offline", "--enforce-lockfile"]),
                    (directory, ["dart", "analyze", "--fatal-infos"]),
                    (directory, ["dart", "test", "--reporter", "expanded"]),
                ]
        with (output / "run.log").open("w", buffering=1) as log:
            for directory, command in commands:
                print(f"{directory.relative_to(stage)}: {' '.join(command)}", file=log)
                subprocess.run([*offline, *command], cwd=directory, env=env, stdout=log,
                               stderr=subprocess.STDOUT, check=True, timeout=1800)
        trace = {
            "base": head, "arm": args.arm, "runtime": hashes, "pins": before, "sdk": version,
            "harness": {"probe": digest(probe), "script": digest(script),
                        "runner": digest(Path(__file__).read_bytes())},
            "external_requests": 0, "arms": ["lexical", "hybrid"], "matched": args.matched,
            "independent_only": args.independent_only,
            "runs": json.loads((stage / "raw.json").read_text()),
        }
    if pins(install) != before:
        raise ValueError("Frozen inputs changed during replay")
    (output / "trace.json.gz").write_bytes(gzip.compress(
        (json.dumps(trace, ensure_ascii=False) + "\n").encode(), mtime=0))


def copy_frozen(source, target, checksum):
    blob = source.read_bytes()
    if digest(blob) != checksum:
        raise ValueError(f"Frozen fixture changed while staging: {source}")
    target.parent.mkdir(parents=True, exist_ok=True)
    target.write_bytes(blob)


if __name__ == "__main__":
    main()
