#!/usr/bin/env bash
set -euo pipefail

if [[ $# != 1 ]]; then
  echo "Usage: bash run.sh NEW_REPORT_JSON" >&2
  exit 2
fi

here=$(cd -- "$(dirname -- "$0")" && pwd)
output=$(realpath -m -- "$1")
[[ ! -e "$output" ]] || { echo "Output exists: $output" >&2; exit 2; }
scratch=$(mktemp -d "${TMPDIR:-/tmp}/agp-decision-retrieval.XXXXXXXX")
trap 'rm -rf -- "$scratch"' EXIT
export DART_SUPPRESS_ANALYTICS=true
export PYTHONDONTWRITEBYTECODE=1
export AGP_INPUT="$scratch/inputs.json"
export AGP_RAW="$scratch/raw.json"

(cd "$here" && sha256sum --check --quiet fixtures.sha256)
python3 "$here/evaluate.py" prepare "$AGP_INPUT"
cd "$scratch"
tar -C "$here/../../../packages/agp_memory" -cf - lib pubspec.yaml pubspec.lock | tar -xf -
mkdir test
cp "$here/retrieve_test.dart" test/retrieve_test.dart
cat >> pubspec.yaml <<'YAML'

hooks:
  user_defines:
    sqlite3:
      source: system
YAML

dart pub get --offline --enforce-lockfile
dart test test/retrieve_test.dart
python3 "$here/evaluate.py" score "$AGP_RAW" "$output"
