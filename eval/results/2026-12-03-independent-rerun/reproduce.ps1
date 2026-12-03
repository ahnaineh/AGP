# Rebuild the six published Larkspur reports from their saved exchanges.
param(
  [string]$Repo = (Join-Path $PSScriptRoot '../../..'),
  [string]$OutputDir = (Join-Path ([IO.Path]::GetTempPath()) ('agp-repro-' + [guid]::NewGuid().ToString('N'))),
  [switch]$OfflinePackages
)

$ErrorActionPreference = 'Stop'
$utf8 = New-Object System.Text.UTF8Encoding($false)
$repoPath = (Resolve-Path -LiteralPath $Repo).Path
$output = $ExecutionContext.SessionState.Path.GetUnresolvedProviderPathFromPSPath($OutputDir)
if (Test-Path -LiteralPath $output) { throw "Choose a new output directory. Already exists: $output" }
$source = Join-Path $output 'source'
$labels = Join-Path $output 'labels'
$reports = Join-Path $output 'out'
New-Item -ItemType Directory -Path $source, $labels, $reports | Out-Null
$summary = Join-Path $output 'summary.txt'

function Invoke-Checked($program) {
  & $program @args
  if ($LASTEXITCODE -ne 0) { throw "$program $($args -join ' ') exited $LASTEXITCODE" }
}

function Write-Result([string]$line) {
  [IO.File]::AppendAllText($summary, $line + [Environment]::NewLine, $utf8)
  Write-Host $line
}

function Assert-Same($label, $expected, $actual) {
  $left = ConvertTo-Json -InputObject $expected -Compress -Depth 25
  $right = ConvertTo-Json -InputObject $actual -Compress -Depth 25
  if ($left -cne $right) { throw "$label differs from the published report" }
}

function Read-Report($path) {
  Get-Content -Encoding UTF8 -LiteralPath $path -Raw | ConvertFrom-Json
}

function Get-Grades($report) {
  $report.questions | Sort-Object id | Select-Object id, split, status, score, judgement, judge_error, grading,
    @{Name = 'regraded_label_hash'; Expression = { $_.rejudged.benchmark_hash }}
}

function Save-Comparison($dir, $path) {
  $lines = @(Invoke-Checked dart run packages/agp_agent/tool/compare_runs.dart --split all `
    --run "agent=$dir/agent-1.json,$dir/agent-2.json,$dir/agent-3.json" `
    --run "single-retrieval=$dir/single-text-1.json,$dir/single-text-2.json,$dir/single-text-3.json" `
    --baseline single-retrieval)
  if (-not ($lines -like 'Split: all.*')) { throw "Missing comparison table for $dir" }
  [IO.File]::WriteAllLines($path, [string[]]$lines, $utf8)
}

$previousEncoding = [Console]::OutputEncoding
Push-Location -LiteralPath $repoPath
try {
  [Console]::OutputEncoding = $utf8
  $baseline = 'eval/results/2026-12-02-baselines'
  $harness = '1189d75ce6c9d2d5a4dd1dfe5baf4396f5abef9f'
  $originalLabels = 'b55ff385478af73eb12d84085b9313acc250a8f6'
  $archive = Join-Path $output 'source.tar'
  Invoke-Checked git -c core.autocrlf=false -c core.eol=lf archive -o $archive $harness packages eval/benchmarks/larkspur $baseline
  Invoke-Checked tar -xf $archive -C $source
  Invoke-Checked git -c core.autocrlf=false -c core.eol=lf archive -o $archive $originalLabels eval/benchmarks/larkspur
  Invoke-Checked tar -xf $archive -C $labels
  Remove-Item -LiteralPath $archive

  Set-Location -LiteralPath (Join-Path $source 'packages/agp_agent')
  $pubArgs = @('pub', 'get', '--enforce-lockfile')
  if ($OfflinePackages) { $pubArgs += '--offline' }
  Invoke-Checked dart @pubArgs
  Set-Location -LiteralPath $source
  Write-Result "Harness $harness. Original labels $originalLabels."
  Write-Result "$(Invoke-Checked dart --version). PowerShell $($PSVersionTable.PSVersion)."
  $benchmark = Join-Path $labels 'eval/benchmarks/larkspur'
  $total = 0
  foreach ($run in 'agent-1', 'agent-2', 'agent-3', 'single-text-1', 'single-text-2', 'single-text-3') {
    $system = if ($run -like 'agent-*') { 'agent' } else { 'single-retrieval' }
    $reparsed = "$reports/$run.reparsed.json"
    Invoke-Checked dart run packages/agp_agent/tool/eval_answers.dart --benchmark $benchmark --split all `
      --system $system --replay "$baseline/$run.json.cassette.jsonl.gz" --reparse --output $reparsed
    Invoke-Checked dart run packages/agp_agent/tool/rejudge.dart --benchmark eval/benchmarks/larkspur `
      --report $reparsed --only 't003,t007,t045,t063' --replay "$baseline/final/$run.json.cassette.jsonl.gz" `
      --output "$reports/$run.json"

    $actual = Read-Report "$reports/$run.json"
    $expected = Read-Report "$baseline/final/$run.json"
    foreach ($field in 'benchmark_hash', 'corpus_hash', 'system', 'judge_model', 'grading', 'splits', 'question_ids', 'summary') {
      Assert-Same "$run $field" $expected.$field $actual.$field
    }
    foreach ($field in 'system', 'model', 'judge_model', 'e5', 'max_model_calls', 'max_tool_calls', 'now') {
      Assert-Same "$run config.$field" $expected.config.$field $actual.config.$field
    }
    Assert-Same "$run spend cap" $expected.spend.cap_usd $actual.spend.cap_usd
    foreach ($field in 'original_benchmark_hash', 'benchmark_hash', 'questions') {
      Assert-Same "$run rejudged.$field" $expected.rejudged.$field $actual.rejudged.$field
    }
    Assert-Same "$run reparse divergences" 0 $actual.replay.diverged
    Assert-Same "$run reparse benchmark hash changed" $false $actual.replay.benchmark_hash_changed
    Assert-Same "$run row count" 110 $actual.questions.Count
    Assert-Same "$run per-question grades" @(Get-Grades $expected) @(Get-Grades $actual)
    $total += $actual.questions.Count
    Write-Result "$run matched $($actual.questions.Count) rows and the run summary. Reparse changed $($actual.replay.changed_questions) rows."

    if ($run -in 'agent-1', 'single-text-1') {
      Invoke-Checked dart run packages/agp_agent/tool/eval_answers.dart --benchmark $benchmark --split all `
        --system $system --replay "$reparsed.cassette.jsonl.gz" --output "$reports/$run.strict.json"
      $strict = (Read-Report "$reports/$run.strict.json").replay
      Assert-Same "$run strict exact reproduction" $true $strict.exact_reproduction
      Assert-Same "$run strict divergences" 0 $strict.diverged
      Assert-Same "$run strict questions" 110 $strict.questions
      Write-Result "$run strict replay matched $($strict.questions) questions."
    }
  }

  $rebuiltTable = Join-Path $output 'compare-rebuilt.txt'
  $finalTable = Join-Path $output 'compare-final.txt'
  Save-Comparison $reports $rebuiltTable
  Save-Comparison "$baseline/final" $finalTable
  $hash = (Get-FileHash -LiteralPath $finalTable -Algorithm SHA256).Hash
  Assert-Same 'comparison table SHA-256' $hash (Get-FileHash -LiteralPath $rebuiltTable -Algorithm SHA256).Hash
  Write-Result "Matched $total question rows, 6 summaries and both UTF-8 tables (SHA-256 $hash)."
  Write-Host "Reports and summary: $output"
} finally {
  [Console]::OutputEncoding = $previousEncoding
  Pop-Location
}
