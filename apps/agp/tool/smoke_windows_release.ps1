# Launch the packaged app in the CI runner's interactive Windows session.
$ErrorActionPreference = 'Stop'
Add-Type -AssemblyName UIAutomationClient, System.Drawing
$release = (Resolve-Path 'build/windows/x64/runner/Release').Path

# Open the default microphone and output loopback through the native capture
# code. A runner without audio hardware must fail cleanly with noDevice.
$probe = "$PWD/capture-probe.txt"
$check = Start-Process "$release/agp.exe" -ArgumentList "--probe-audio-capture `"$probe`"" -Wait -PassThru
if ($check.ExitCode -ne 0) { throw "Audio capture probe failed ($($check.ExitCode))." }
$codes = @{}
foreach ($line in Get-Content $probe) {
    $kind, $code = $line.Split('=', 2)
    $codes[$kind] = $code
}
Write-Host "Audio capture probe: microphone=$($codes.microphone) playbackStream=$($codes.playbackStream)"
foreach ($kind in 'microphone', 'playbackStream') {
    if ($codes[$kind] -notin 'ok', 'noDevice', 'deviceBusy', 'accessDenied') {
        throw "Audio capture probe for $kind returned '$($codes[$kind])'."
    }
}
$app = Start-Process "$release/agp.exe" -WorkingDirectory $release -PassThru
try {
    $deadline = [DateTime]::UtcNow.AddSeconds(60)
    do {
        Start-Sleep -Milliseconds 250
        $app.Refresh()
        if ($app.HasExited) { throw "AGP exited during startup ($($app.ExitCode))." }
        $ort = $app.Modules | Where-Object ModuleName -eq 'onnxruntime.dll'
    } until (($app.MainWindowHandle -ne 0 -and $ort) -or [DateTime]::UtcNow -ge $deadline)
    if ($app.MainWindowHandle -eq 0) { throw 'AGP did not show its first frame.' }
    $models = (Resolve-Path "$release/data/embedding-models").Path
    if (!$ort -or !$ort.FileName.StartsWith("$models\", [StringComparison]::OrdinalIgnoreCase)) {
        throw 'The release app did not load its bundled ONNX Runtime.'
    }

    $shell = New-Object -ComObject WScript.Shell
    if (!$shell.AppActivate($app.Id)) { throw 'Could not focus the AGP window.' }
    $shell.SendKeys('^2')
    Start-Sleep -Milliseconds 750
    $window = [Windows.Automation.AutomationElement]::FromHandle($app.MainWindowHandle)
    $bounds = $window.Current.BoundingRectangle
    $image = [Drawing.Bitmap]::new([int]$bounds.Width, [int]$bounds.Height)
    $graphics = [Drawing.Graphics]::FromImage($image)
    try {
        $graphics.CopyFromScreen([int]$bounds.Left, [int]$bounds.Top, 0, 0, $image.Size)
        $image.Save("$PWD/windows-meetings.png", [Drawing.Imaging.ImageFormat]::Png)
    } finally {
        $graphics.Dispose()
        $image.Dispose()
    }

    # A second launch asks the running window to restore itself, then exits.
    Add-Type -Namespace Win32 -Name User -MemberDefinition @'
[DllImport("user32.dll")] public static extern bool ShowWindow(IntPtr hWnd, int nCmdShow);
[DllImport("user32.dll")] public static extern bool IsIconic(IntPtr hWnd);
'@
    $hwnd = $app.MainWindowHandle
    $null = [Win32.User]::ShowWindow($hwnd, 6) # SW_MINIMIZE
    $second = Start-Process "$release/agp.exe" -WorkingDirectory $release -PassThru
    if (!$second.WaitForExit(15000)) {
        Stop-Process -Id $second.Id
        throw 'A second launch opened another AGP instead of exiting.'
    }
    if ($second.ExitCode -ne 0) { throw "The second launch failed ($($second.ExitCode))." }
    $app.Refresh()
    if ($app.HasExited) { throw 'The running AGP exited after a second launch.' }
    $deadline = [DateTime]::UtcNow.AddSeconds(5)
    while ([Win32.User]::IsIconic($hwnd) -and [DateTime]::UtcNow -lt $deadline) {
        Start-Sleep -Milliseconds 100
    }
    if ([Win32.User]::IsIconic($hwnd)) { throw 'A second launch did not restore the running window.' }
} finally {
    if (!$app.HasExited) {
        Stop-Process -Id $app.Id
        $app.WaitForExit()
    }
}

# A launch while another AGP holds the single-instance mutex opens its own
# window once that AGP is gone.
Add-Type -TypeDefinition (Get-Content -Raw "$PSScriptRoot/fake_agp_instance.cs")
function Assert-OpensWindow([string]$case) {
    $next = Start-Process "$release/agp.exe" -WorkingDirectory $release -PassThru
    try {
        $deadline = [DateTime]::UtcNow.AddSeconds(60)
        do {
            Start-Sleep -Milliseconds 250
            $next.Refresh()
        } until ($next.HasExited -or $next.MainWindowHandle -ne 0 -or [DateTime]::UtcNow -ge $deadline)
        if ($next.MainWindowHandle -eq 0) {
            $state = if ($next.HasExited) { "exit code $($next.ExitCode)" } else { 'no window' }
            throw "AGP did not open its window after $case ($state)."
        }
    } finally {
        if (!$next.HasExited) {
            Stop-Process -Id $next.Id
            $next.WaitForExit()
        }
    }
}
# The running AGP takes the request while closing and exits without a window.
[FakeAgp]::StartClosing()
Assert-OpensWindow 'a closing AGP took the request'
# An elevated AGP, whose mutex this user cannot open, exits after 3 s.
[FakeAgp]::StartDenied(3000)
Assert-OpensWindow 'an elevated AGP exited'
