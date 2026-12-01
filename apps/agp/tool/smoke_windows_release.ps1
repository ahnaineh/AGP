# Launch the packaged app in the CI runner's interactive Windows session.
$ErrorActionPreference = 'Stop'
Add-Type -AssemblyName UIAutomationClient, UIAutomationTypes, System.Drawing
$release = (Resolve-Path 'build/windows/x64/runner/Release').Path
$app = Start-Process "$release/agp.exe" -WorkingDirectory $release -PassThru
try {
    $deadline = [DateTime]::UtcNow.AddSeconds(60)
    do {
        Start-Sleep -Milliseconds 250
        $app.Refresh()
        if ($app.HasExited) { throw "AGP exited during startup ($($app.ExitCode))." }
    } until ($app.MainWindowHandle -ne 0 -or [DateTime]::UtcNow -ge $deadline)
    if ($app.MainWindowHandle -eq 0) { throw 'AGP did not show its first frame.' }

    $window = [Windows.Automation.AutomationElement]::FromHandle($app.MainWindowHandle)
    $scope = [Windows.Automation.TreeScope]::Descendants
    $name = [Windows.Automation.AutomationElement]::NameProperty
    $meetings = [Windows.Automation.PropertyCondition]::new($name, 'Meetings library')
    $shell = New-Object -ComObject WScript.Shell
    if (!$shell.AppActivate($app.Id)) { throw 'Could not focus the AGP window.' }
    do {
        $shell.SendKeys('^2')
        Start-Sleep -Milliseconds 350
        $heading = $window.FindFirst($scope, $meetings)
    } until ($heading -or [DateTime]::UtcNow -ge $deadline)
    if (!$heading) { throw 'Could not open the Meetings library in the packaged app.' }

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
} finally {
    if (!$app.HasExited) { Stop-Process -Id $app.Id }
}
