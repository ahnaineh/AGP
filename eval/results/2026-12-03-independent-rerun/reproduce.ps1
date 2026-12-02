# C13 independent rerun: rebuild the Larkspur baseline reports offline
# (no API key, no network calls to models) and check they match final/.
# Follows "Reproduce" in eval/results/2026-12-02-baselines/README.md.
# Usage: powershell -ExecutionPolicy Bypass -File reproduce.ps1 [-Repo path\to\AGP clone]
param([string]$Repo = "$HOME\AGP")

$W = "$HOME\agp-1189d75"
$X = "$HOME\agp-repro"
$O = "$X\out"
New-Item -ItemType Directory -Force "$X\b55", $O | Out-Null
Start-Transcript -Path "$X\transcript.txt" -Force | Out-Null
$summary = "$X\summary.txt"
"Started $(Get-Date -Format o) on $env:COMPUTERNAME" | Out-File -Encoding utf8 $summary
dart --version 2>&1 | Out-File -Encoding utf8 -Append $summary
git --version | Out-File -Encoding utf8 -Append $summary

# 1. Checkout of commit 1189d75 next to the main clone.
Set-Location $Repo
git fetch origin
if (-not (Test-Path $W)) { git worktree add --detach $W 1189d75 }
Set-Location $W
"worktree HEAD: $(git rev-parse HEAD)" | Out-File -Encoding utf8 -Append $summary

# 2. The b55ff38 labels the runs were recorded with, forced to LF.
git -c core.autocrlf=false -c core.eol=lf archive -o "$X\b55.tar" b55ff38 eval/benchmarks/larkspur
tar -xf "$X\b55.tar" -C "$X\b55"

Set-Location "$W\packages\agp_agent"
dart pub get
Set-Location $W

# 3. Re-parse each recording, then replay its saved re-grade judge exchanges.
$R = "eval/results/2026-12-02-baselines"
foreach ($run in 'agent-1', 'agent-2', 'agent-3', 'single-text-1', 'single-text-2', 'single-text-3') {
  $system = if ($run -like 'agent-*') { 'agent' } else { 'single-retrieval' }
  dart run packages/agp_agent/tool/eval_answers.dart --benchmark "$X/b55/eval/benchmarks/larkspur" `
    --split all --system $system --replay "$R/$run.json.cassette.jsonl.gz" --reparse `
    --output "$O/$run.reparsed.json"
  "$run step1 (reparse) exit=$LASTEXITCODE" | Out-File -Encoding utf8 -Append $summary
  dart run packages/agp_agent/tool/rejudge.dart --benchmark eval/benchmarks/larkspur `
    --report "$O/$run.reparsed.json" --only t003,t007,t045,t063 `
    --replay "$R/final/$run.json.cassette.jsonl.gz" --output "$O/$run.json"
  "$run step2 (rejudge replay) exit=$LASTEXITCODE" | Out-File -Encoding utf8 -Append $summary
}

# 4. Strict replay of the regenerated current-format cassettes (no --reparse).
foreach ($run in 'agent-1', 'single-text-1') {
  $system = if ($run -like 'agent-*') { 'agent' } else { 'single-retrieval' }
  dart run packages/agp_agent/tool/eval_answers.dart --benchmark "$X/b55/eval/benchmarks/larkspur" `
    --split all --system $system --replay "$O/$run.reparsed.json.cassette.jsonl.gz" `
    --output "$O/$run.strict.json"
  "$run strict replay exit=$LASTEXITCODE" | Out-File -Encoding utf8 -Append $summary
}

# 5. Compare the rebuilt reports with the committed final/ reports.
function Compare-Runs($d) {
  dart run packages/agp_agent/tool/compare_runs.dart --split all `
    --run "agent=$d/agent-1.json,$d/agent-2.json,$d/agent-3.json" `
    --run "single-retrieval=$d/single-text-1.json,$d/single-text-2.json,$d/single-text-3.json" `
    --baseline single-retrieval
}
Compare-Runs $O | Out-File -Encoding utf8 "$X\compare-rebuilt.txt"
Compare-Runs "$R/final" | Out-File -Encoding utf8 "$X\compare-final.txt"
$d = Compare-Object (Get-Content "$X\compare-rebuilt.txt") (Get-Content "$X\compare-final.txt")
if ($d) { "RESULT: rebuilt tables DIFFER from final/" | Out-File -Encoding utf8 -Append $summary }
else { "RESULT: Rebuilt reports match final/." | Out-File -Encoding utf8 -Append $summary }

"Finished $(Get-Date -Format o)" | Out-File -Encoding utf8 -Append $summary
Stop-Transcript | Out-Null
Get-Content $summary
