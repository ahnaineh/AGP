#!/usr/bin/env bash
set -euo pipefail

usage() {
  printf 'Usage: %s [--out DIR]\n' "${0##*/}"
}

die() {
  printf '%s\n' "$*" >&2
  exit 1
}

case ${1-} in
  '')
    [[ $# -eq 0 ]] || { usage >&2; exit 2; }
    ;;
  --out)
    [[ $# -eq 2 && -n $2 ]] || { usage >&2; exit 2; }
    ;;
  -h|--help) usage; exit 0 ;;
  *) usage >&2; exit 2 ;;
esac

repo=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd -P)

outside_checkout() {
  python3 -I - "$repo" "$1" "$2" <<'PY'
import sys
from pathlib import Path

repo = Path(sys.argv[1])
label, path = sys.argv[2], Path(sys.argv[3]).resolve()
if path == repo or repo in path.parents:
    sys.exit(f"{label} must be outside the repository work tree ({path}).")
print(path)
PY
}

TMPDIR=$(outside_checkout TMPDIR "${TMPDIR:-/tmp}")
export TMPDIR
if [[ ${1-} == --out ]]; then
  out=$(outside_checkout --out "$2")
  mkdir -p -- "$out"
  contents=$(find "$out" -mindepth 1 -maxdepth 1 -print -quit)
  [[ -z $contents ]] || die "Output directory must be empty ($out)."
else
  out=$(mktemp -d "${TMPDIR%/}/agp-reproduce.XXXXXXXX")
fi

results="$repo/eval/results"
verifier="$repo/eval/verify_reproduction.py"
harness=1189d75ce6c9d2d5a4dd1dfe5baf4396f5abef9f
original_labels=b55ff385478af73eb12d84085b9313acc250a8f6
ami_revision=f3ad242dfde0d61206e98ea85138e17f55190c63
# Source revision immediately before the compaction recordings were committed.
compaction_revision=02e487c79945cb20eac6978c33ed8dca6a5fa66b
passed=0
skipped=0

start_check() {
  check=$1
  started=$SECONDS
}

pass() {
  printf 'PASS (%ss) %s. %s\n' "$((SECONDS - started))" "$check" "$1"
  passed=$((passed + 1))
}

finish() {
  local status=$1 failed=0
  if ((status != 0)); then
    printf 'FAIL (%ss) %s\n' "$((SECONDS - started))" "$check" >&2
    failed=1
  fi
  printf '\nSummary: %s passed, %s failed, %s skipped (%ss total).\n' "$passed" "$failed" "$skipped" "$SECONDS"
  printf 'Reports and logs: %s\n' "$out"
  cat <<'EOF'
Tolerance: offline replays must match exactly.
Live Larkspur reruns should fall within the published run spread.
  All 110 questions: agent 0.882–0.923, single retrieval 0.536–0.577.
  Held-out 73 questions: agent 0.877–0.925, single retrieval 0.527–0.568.
EOF
}

ensure_commit() {
  local revision=$1
  if git -C "$repo" cat-file -e "$revision^{commit}" 2>/dev/null; then
    return
  fi
  local fetch_options=(--no-tags --refmap= --no-write-fetch-head)
  if [[ $(git -C "$repo" rev-parse --is-shallow-repository) == true ]]; then
    fetch_options+=(--depth=1)
  fi
  printf 'Fetching missing pinned commit %s from origin\n' "$revision"
  if ! git -C "$repo" fetch "${fetch_options[@]}" origin "$revision" ||
    ! git -C "$repo" cat-file -e "$revision^{commit}"; then
    die "Pinned commit $revision is unavailable. Connect to origin or use a clone that already contains it for offline replay."
  fi
}

archive() {
  local dest=$1
  shift
  ensure_commit "$1"
  mkdir -- "$dest"
  git -C "$repo" -c core.autocrlf=false -c core.eol=lf archive "$@" | tar -xf - -C "$dest"
}

run_dart() {
  dart --suppress-analytics "$@"
}

run_to_file() {
  local file=$1 status
  shift
  "$@" >"$file" 2>"$file.stderr" || {
    status=$?
    printf 'Exit %s (see %s and %s.stderr)\n' "$status" "$file" "$file" >&2
    cat "$file.stderr" >&2
    tail -n 15 "$file" >&2
    return "$status"
  }
}

prepare_package() (
  cd -- "$1"
  # These revisions predate the root package's system SQLite setting. Configure
  # the extracted copy so Dart's build hook won't download a native binary.
  cat >>pubspec.yaml <<'EOF'

hooks:
  user_defines:
    sqlite3:
      source: system
EOF
  run_to_file pub-get.log run_dart pub get --enforce-lockfile
)

compare() {
  run_to_file "$1" run_dart run tool/compare_runs.dart --split "$2" \
    --run "agent=$3" --run "single-retrieval=$4" --baseline single-retrieval
}

strict_replay() {
  local report=$1 questions=$2
  shift 2
  run_to_file "$report.log" run_dart run tool/eval_answers.dart "$@" --output "$report"
  python3 -I - "$report" "$questions" <<'PY'
import json
import sys
from pathlib import Path

path = Path(sys.argv[1])
replay = json.loads(path.read_text(encoding="utf-8"))["replay"]
expected = {"mode": "strict", "exact_reproduction": True, "questions": int(sys.argv[2]), "diverged": 0}
for field, value in expected.items():
    if replay.get(field) != value:
        sys.exit(f"{path}: replay.{field} expected {value!r}, got {replay.get(field)!r}")
PY
}

start_check 'Setup'
trap 'finish "$?"' EXIT
unset OPENROUTER_API_KEY
dart_version=$(run_dart --version)
printf '%s\n' "$dart_version"
[[ $dart_version == 'Dart SDK version: 3.13.5 '* ]] ||
  printf 'WARNING: This replay was recorded with Dart 3.13.5.\n' >&2
printf 'Preparing pinned sources and locked dependencies in %s\n' "$out"
archive "$out/larkspur" "$harness" packages eval/benchmarks/larkspur
archive "$out/labels" "$original_labels" eval/benchmarks/larkspur
archive "$out/ami" "$ami_revision" packages eval/benchmarks/ami-es2008
archive "$out/compaction" "$compaction_revision" packages eval/benchmarks/larkspur
prepare_package "$out/larkspur/packages/agp_agent"
prepare_package "$out/ami/packages/agp_agent"
prepare_package "$out/ami/packages/agp_memory"
prepare_package "$out/compaction/packages/agp_agent"

start_check 'Larkspur comparison'
cd -- "$out/larkspur/packages/agp_agent"
# compare_runs uses a comma-separated path list. Use relative paths so commas
# in the output directory or checkout path stay out of that list.
ln -s -- "$results/2026-12-02-baselines" recorded
mkdir reports
labels="$out/labels/eval/benchmarks/larkspur"
runs=(agent-1 agent-2 agent-3 single-text-1 single-text-2 single-text-3)
for run in "${runs[@]}"; do
  case $run in agent-*) system=agent ;; *) system=single-retrieval ;; esac
  reparsed="reports/$run.reparsed.json"
  run_to_file "$reparsed.log" run_dart run tool/eval_answers.dart --benchmark "$labels" \
    --split all --system "$system" --replay "recorded/$run.json.cassette.jsonl.gz" \
    --reparse --output "$reparsed"
  run_to_file "reports/$run.rejudge.log" run_dart run tool/rejudge.dart \
    --benchmark ../../eval/benchmarks/larkspur --report "$reparsed" \
    --only t003,t007,t045,t063 --replay "recorded/final/$run.json.cassette.jsonl.gz" \
    --output "reports/$run.json"
done
for run in "${runs[@]}"; do
  python3 -I "$verifier" compare "reports/$run.json" "recorded/final/$run.json"
done
for dir in reports recorded/final; do
  name=${dir##*/}
  compare "$out/larkspur-$name.txt" all \
    "$dir/agent-1.json,$dir/agent-2.json,$dir/agent-3.json" \
    "$dir/single-text-1.json,$dir/single-text-2.json,$dir/single-text-3.json"
done
diff -u "$out/larkspur-final.txt" "$out/larkspur-reports.txt"
scores=$(awk -F ' *[|] *' '
  /^\| agent \| 3 \| 110 \|/ { split($5, score, " "); agent = score[1] }
  /^\| single-retrieval \| 3 \| 110 \|/ { split($5, score, " "); single = score[1] }
  /^\| agent \| 110 \|/ { paired = $4 }
  END { printf "%s / %s / +%s", agent, single, paired }
' "$out/larkspur-reports.txt")
expected='0.908 / 0.562 / +0.345 (0.271 to 0.423)'
[[ $scores == "$expected" ]] || die "Larkspur expected $expected, got $scores."
pass "All 660 question rows and the comparison table matched. Agent / single retrieval / paired difference (95% CI) $scores."

start_check 'Larkspur strict replay'
strict_replay reports/agent-1.strict.json 110 --benchmark "$labels" --split all \
  --system agent --replay reports/agent-1.reparsed.json.cassette.jsonl.gz
strict_replay reports/single-text-1.strict.json 110 --benchmark "$labels" --split all \
  --system single-retrieval --replay reports/single-text-1.reparsed.json.cassette.jsonl.gz
pass 'agent-1 and single-text-1 each matched all 110 questions exactly.'

start_check 'AMI ES2008 strict replay'
cd -- "$out/ami/packages/agp_agent"
ln -s -- "$results/2026-12-02-ami" recorded
compare "$out/ami-recorded.txt" test recorded/agent-1.json recorded/single-1.json
for system in agent single-retrieval; do
  case $system in agent) run=agent-1 ;; *) run=single-1 ;; esac
  strict_replay "$run.replayed.json" 22 --benchmark ../../eval/benchmarks/ami-es2008 \
    --split test --system "$system" --now 2026-12-01T09:00:00Z \
    --replay "recorded/$run.json.cassette.jsonl.gz"
  python3 -I "$verifier" compare "$run.replayed.json" "recorded/$run.json"
done
compare "$out/ami-replayed.txt" test agent-1.replayed.json single-1.replayed.json
diff -u "$out/ami-recorded.txt" "$out/ami-replayed.txt"
scores=$(awk -F ' *[|] *' '/^\| (agent|single-retrieval) \| 1 \| 22 \|/ { split($5, score, " "); print score[1] }' \
  "$out/ami-replayed.txt")
[[ $scores == $'0.932\n0.636' ]] || die "AMI expected 0.932 / 0.636, got $(echo "$scores" | paste -sd / -)."
cd -- "$out/ami/packages/agp_memory"
run_to_file "$out/ami-retrieval.log" run_dart run agp_memory eval-retrieval \
  --benchmark ../../eval/benchmarks/ami-es2008 --split test --k 10 --output "$out/ami-retrieval.json"
python3 -I - "$out/ami-retrieval.json" <<'PY'
import json
import sys
from pathlib import Path

summary = json.loads(Path(sys.argv[1]).read_text(encoding="utf-8"))["summary"]
if (summary["questions"], summary["recall@10"]) != (20, 0.55):
    sys.exit(f"AMI retrieval expected 11/20 complete evidence groups at k=10, got {summary}")
PY
pass 'All 44 question rows matched. Agent 0.932, single retrieval 0.636. BM25 retrieval found 11/20 complete evidence groups at k=10.'

start_check 'Larkspur d017 failure and compaction'
cd -- "$out/larkspur/packages/agp_agent"
run_to_file "$out/d017-trace.md" run_dart run tool/show_trace.dart \
  --traces recorded/final/agent-1.json.traces.jsonl.gz --id d017
python3 -I - "$out/d017-trace.md" <<'PY'
import sys
from pathlib import Path

trace = Path(sys.argv[1]).read_text(encoding="utf-8")
sections = dict(section.split("\n", 1) for section in trace.split("\n## ")[1:])
searches = sum(line.startswith("  - calls `agp_search` ") for line in sections["Conversation and tool calls"].splitlines())
release = sections["Released answer"].splitlines()
released = any(line.startswith("- Answer: ") and line != "- Answer: (none)" for line in release)
citations = sum(line.startswith("- Citation ") for line in release)
verdict = next(line for line in sections["Judge"].splitlines() if line.startswith("- Verdict: ")).split("**")[1]
if (searches, released, citations, verdict) != (40, True, 0, "incorrect"):
    sys.exit(f"d017 expected 40 searches, a released answer, 0 citations and an incorrect verdict. "
             f"Got {searches} searches, released={released}, {citations} citations and {verdict!r}.")
PY
cd -- "$out/compaction/packages/agp_agent"
ln -s -- "$results/2026-12-02-compaction" recorded
mkdir reports
for run in dev-1 dev-2 dev-3; do
  run_to_file "reports/$run.log" run_dart run tool/eval_answers.dart \
    --benchmark ../../eval/benchmarks/larkspur --split dev \
    --replay "recorded/$run.json.cassette.jsonl.gz" --output "reports/$run.json"
done
scores=$(python3 -I "$verifier" compaction recorded reports)
pass "40 agp_search calls, 0 released citations, incorrect verdict. All 111 compaction question rows matched, with d017 scores $scores."

start_check 'Acceptance-threshold table'
threshold="$results/2026-12-05-acceptance-threshold"
if [[ -f $threshold/README.md || -f $threshold/threshold.py ]]; then
  [[ -f $threshold/threshold.py ]] || die "Missing $threshold/threshold.py for the published acceptance table."
  run_to_file "$out/threshold-actual.md" python3 -I "$threshold/threshold.py"
  awk '/^\| Set \| Group \| Answers \|/ { table = 1 } table && !/^\|/ { exit } table { print }' \
    "$threshold/README.md" >"$out/threshold-expected.md"
  [[ -s $out/threshold-expected.md ]] || die "No acceptance table found in $threshold/README.md."
  diff -u "$out/threshold-expected.md" "$out/threshold-actual.md"
  pass 'Computed table matches the README.'
else
  printf 'SKIP (%ss) %s. No published acceptance table.\n' "$((SECONDS - started))" "$check"
  skipped=1
fi
