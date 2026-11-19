#!/usr/bin/env bash
# Replay pinned production exports. The scorer runs outside Flutter.
set -euo pipefail
umask 077
export CI=true FLUTTER_SUPPRESS_ANALYTICS=true DART_SUPPRESS_ANALYTICS=true

if (( $# < 2 || $# > 3 )); then
  echo "Usage: bash $0 TRANSCRIPT ANSWER_KEY [PRIVATE_RUN_PARENT]" >&2
  exit 2
fi
root=$(cd -- "$(dirname -- "$0")/.." && pwd)
transcript=$(realpath -- "$1")
key=$(realpath -- "$2")
parent=${3:-"$root/eval/runs"}
mkdir -p -- "$parent"
run=$(mktemp -d "$(realpath -- "$parent")/desktop-breadth.XXXXXXXX")
exports=$(mktemp -d "${TMPDIR:-/tmp}/agp-breadth.XXXXXXXX")
trap 'rm -rf -- "$exports"' EXIT
printf '%s\n' "$run"

baseline=55fb2235f1bc3d1196c1ac91b9c3547dbd0b2be5
current=74101d89216b3b2bde894c727ca6cbbb0f2cdbcf
sha256sum -- "$transcript" "$key" > "$run/inputs.sha256"
if [[ $(cut -d ' ' -f 1 < "$run/inputs.sha256") != $'3809a55dcba986238fd335edd2bc094f5dd9182d59bca8ee8b539f8bf2f40efc\ndf5483745fae0d285f1f0bd85c9b48b268955d8ef5070cd870575f5c2602c564' ]]; then
  echo "The transcript or key differs from the frozen HarborPulse fixture." >&2
  exit 1
fi
python3 -B "$root/eval/harborpulse_desktop.py" prepare \
  --transcript "$transcript" --key "$key" --output "$run/packet.json"
printf '%s\n' "$baseline" "$current" > "$run/revisions.txt"

stage() {
  local rev=$1 arm=$2
  local dest="$exports/$arm/eval/desktop_passage"
  mkdir -p -- "$dest"
  git -C "$root" archive "$rev" apps/agp packages | tar -x -C "$exports/$arm"
  cp -R "$root/eval/desktop_passage/"{analysis_options.yaml,pubspec.yaml,pubspec.lock,test} "$dest"
  # The candidate adds four local packages. Save each resolved lock with its run.
  (cd "$dest" && flutter pub get --offline) > "$run/$arm-pub.log" 2>&1
  cp "$dest/pubspec.lock" "$run/$arm.lock"
}

replay() {
  local arm=$1 target=$2 disable_priming=$3
  (
    cd "$exports/$target/eval/desktop_passage"
    HARBORPULSE_PACKET="$run/packet.json" HARBORPULSE_TRACE="$run/$arm-trace.json" \
      HARBORPULSE_DISABLE_PRIMING="$disable_priming" flutter test --no-pub --reporter expanded
  ) > "$run/$arm-test.log" 2>&1
  python3 -B "$root/eval/harborpulse_desktop.py" score \
    --transcript "$transcript" --key "$key" --trace "$run/$arm-trace.json" \
    --output "$run/$arm-report.json"
}

stage "$baseline" baseline
stage "$current" current
replay baseline baseline 0
replay current current 0
replay unprimed current 1
python3 -B "$root/eval/harborpulse_breadth.py" \
  "$run/"{baseline,current,unprimed}-report.json "$run/cases.csv"
