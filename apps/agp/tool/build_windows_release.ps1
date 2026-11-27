param(
    [string]$FlutterPath = 'flutter',
    [string]$OutputDirectory,
    [switch]$SkipPubGet
)
$ErrorActionPreference = 'Stop'
$projectRoot = Split-Path -Parent $PSScriptRoot
Push-Location $projectRoot
try {
    if (-not $SkipPubGet) {
        $pubOutput = & $FlutterPath pub get --enforce-lockfile 2>&1
        $pubCode = $LASTEXITCODE
        $pubOutput | Write-Output
        # Junctions keep directory-plugin links local without requiring a global
        # Developer Mode change. Never accept an unrelated dependency error.
        if ($pubCode -ne 0 -and -not (
            ($pubOutput -join "`n") -match 'Got dependencies!' -and
            ($pubOutput -join "`n") -match 'requires symlink support')) {
            throw 'Pinned dependency resolution failed.'
        }
    }
    $metadata = Get-Content '.flutter-plugins-dependencies' -Raw | ConvertFrom-Json
    foreach ($platform in @('windows', 'linux')) {
        if (-not (Test-Path -LiteralPath $platform)) { continue }
        $linkRoot = Join-Path $projectRoot "$platform/flutter/ephemeral/.plugin_symlinks"
        New-Item -ItemType Directory -Path $linkRoot -Force | Out-Null
        foreach ($plugin in $metadata.plugins.$platform) {
            $linkPath = Join-Path $linkRoot $plugin.name
            if (-not (Test-Path -LiteralPath $linkPath)) {
                New-Item -ItemType Junction -Path $linkPath -Target $plugin.path | Out-Null
            }
        }
    }
    & $FlutterPath build windows --release --no-pub
    if ($LASTEXITCODE -ne 0) { throw 'Windows release build failed.' }
    $bundle = Join-Path $projectRoot 'build/windows/x64/runner/Release'
    if ($OutputDirectory) {
        $destination = [IO.Path]::GetFullPath($OutputDirectory)
        New-Item -ItemType Directory -Path $destination -Force | Out-Null
        Copy-Item -Path (Join-Path $bundle '*') -Destination $destination -Recurse -Force
        # Ship the release CRT beside the app, so a development toolchain is not
        # required on the computer that runs the extracted bundle.
        $vswhere = Join-Path ${env:ProgramFiles(x86)} 'Microsoft Visual Studio/Installer/vswhere.exe'
        $visualStudio = & $vswhere -latest -products '*' -requires Microsoft.VisualStudio.Component.VC.Tools.x86.x64 -property installationPath
        $crtRoot = Join-Path $visualStudio 'VC/Redist/MSVC'
        $crt = Get-ChildItem -LiteralPath $crtRoot -Directory |
            Sort-Object Name -Descending |
            ForEach-Object { Join-Path $_.FullName 'x64/Microsoft.VC143.CRT' } |
            Where-Object { Test-Path -LiteralPath $_ } | Select-Object -First 1
        if (-not $crt) { throw 'Could not locate the redistributable release CRT.' }
        Copy-Item -Path (Join-Path $crt '*.dll') -Destination $destination -Force
        Write-Output "Windows bundle: $destination"
    } else {
        Write-Output "Windows bundle: $bundle"
    }
} finally { Pop-Location }
