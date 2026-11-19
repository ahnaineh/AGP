#!/usr/bin/env bash
set -euo pipefail

if [[ $# != 3 ]]; then
  echo "Usage: bash run.sh REFERENCE_RUN_ROOT CANDIDATE_AUTHORIZED_REPLAY_ROOT NEW_OUTPUT_JSON" >&2
  exit 2
fi
here=$(cd -- "$(dirname -- "$0")" && pwd)
repo=$(git -C "$here" rev-parse --show-toplevel)
reference=$(realpath -- "$1")
candidate=$(realpath -- "$2")
output=$(realpath -m -- "$3")
[[ ! -e "$output" ]] || { echo "Output already exists: $output" >&2; exit 2; }

scratch=$(mktemp -d "${TMPDIR:-/tmp}/agp-chronology-diag.XXXXXXXX")
trap 'rm -rf -- "$scratch"' EXIT
export PYTHONDONTWRITEBYTECODE=1
export DART_SUPPRESS_ANALYTICS=true
export AGP_DIAGNOSTIC_INPUT="$scratch/inputs.json"

(cd "$reference" && sha256sum --check --quiet evidence.sha256)
(cd "$candidate" && sha256sum --check --quiet evidence.sha256)
python3 "$here/evaluate.py" prepare "$reference" "$AGP_DIAGNOSTIC_INPUT"
# Use the same preinstalled SQLite in both temporary builds. The default
# native hook can otherwise download a binary even after an offline pub get.
offline_pub() {
  cat >> pubspec.yaml <<'YAML'

hooks:
  user_defines:
    sqlite3:
      source: system
YAML
  dart pub get --offline --enforce-lockfile
}

for head in 29e57f8 a4eb570; do
  mkdir -- "$scratch/$head"
  git -C "$repo" archive "$head" | tar -x -C "$scratch/$head"
  cd "$scratch/$head/packages/agp_memory"
  cp -- "$here/retrieve_test.dart" test/chronology_diagnostic_test.dart
  offline_pub
  AGP_DIAGNOSTIC_RAW="$scratch/$head.json" dart test test/chronology_diagnostic_test.dart
  cd "$scratch/$head/packages/agp_agent"
  cp -- "$here/release_test.dart" test/src/chronology_release_diagnostic_test.dart
  offline_pub
  AGP_DIAGNOSTIC_RELEASE="$scratch/$head-release.json" dart test test/src/chronology_release_diagnostic_test.dart
done
python3 "$here/evaluate.py" score "$reference" "$candidate" "$scratch" "$output"
