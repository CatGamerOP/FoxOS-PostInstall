# The files as they are: no syntax errors, only ASCII in scripts, settings and app list complete, and what an update relies on.
. "$PSScriptRoot\lib\TestHelpers.ps1" -Name 'config'

foreach ($f in Get-ChildItem -LiteralPath $script:AppDir -Recurse -Filter *.ps1) {
    $e = $null
    [void][Management.Automation.Language.Parser]::ParseFile($f.FullName, [ref]$null, [ref]$e)
    Is "no syntax error in $($f.Name)" (@($e | ForEach-Object { "line $($_.Extent.StartLineNumber): $($_.Message)" }) -join '; ') ''
    Ok "only ASCII in $($f.Name)" (-not ([IO.File]::ReadAllText($f.FullName) -match '[^\x00-\x7F]'))
}

# ---------------- the app list
$apps = @(Read-JsonFile "$script:AppDir\config\apps.json")
$settings = Read-JsonFile "$script:AppDir\config\settings.json"
Ok 'there are apps' ($apps.Count -gt 50)
Is 'every name only once' (@($apps | Group-Object Name | Where-Object Count -gt 1 | ForEach-Object Name) -join ', ') ''
$known = 'Category', 'Name', 'Id', 'Source', 'Scope', 'Location', 'Portable', 'Clicks', 'GitHub', 'Asset', 'Download', 'InstallArgs', 'Signer', 'AsUser', 'Url', 'Match', 'MinVersion', 'Appx', 'Detect', 'Default', 'TickIf', 'NotWith', 'Note', 'After', 'AfterUrl'
foreach ($a in $apps) {
    $n = $a.Name
    Is "$n has only known fields" (@($a.PSObject.Properties.Name | Where-Object { $known -notcontains $_ }) -join ', ') ''
    Ok "$n has a category and exactly one source" ($a.Category -and @(@($a.Id, $a.GitHub, $a.Download) | Where-Object { $_ }).Count -le 1)
    Ok "$n has a website for when it fails" ([string]$a.Url -match '^https://')
    foreach ($rx in $a.Match, $a.Appx, $a.Signer, $a.Asset) { if ($rx) { Ok "$n - pattern $rx works" $(try { [void][regex]::new($rx); $true } catch { $false }) } }
    if ($a.Download) { Ok "$n - its installer has to be signed" ([bool]$a.Signer -and [bool]$a.InstallArgs) }
    if ($a.NotWith) { Ok "$n - the app in NotWith exists" ($apps.Name -contains $a.NotWith) }
}

# ---------------- settings
Ok 'the address updates come from' ($settings.Update.Repo -eq 'CatGamerOP/FoxOS-PostInstall' -and $settings.Update.Asset -eq 'FoxOS-PostInstall.zip' -and $settings.Update.Enabled -eq $true)
Ok 'work folder' ($settings.WorkFolder -eq '%ProgramData%\FoxOS-PostInstall')
Ok 'link for help' ($settings.SupportUrl -match '^https://discord\.gg/\w+$')
foreach ($b in $settings.Browsers) { Ok "$($b.Name) has a winget package, a website for when it fails, and paths to find it by" ($b.WingetId -and [string]$b.Url -match '^https://' -and @($b.DetectPaths).Count) }
Ok 'autostart pattern works' $(try { [void][regex]::new($settings.AutostartKeep); $true } catch { $false })
foreach ($g in $settings.Guide) {
    foreach ($n in @($g.Apps)) { if ($n) { Ok "guide step '$($g.Title)' names a known app ($n)" ($apps.Name -contains $n) } }
    if ($g.Browser) { Ok "guide step '$($g.Title)' names a known browser" (@($settings.Browsers.Key) -contains $g.Browser) }
}

# ---------------- what older copies rely on when they update themselves (see "For a new release" in PostInstall\README.md)
$bat = [IO.File]::ReadAllText("$script:AppDir\Start Post-Install.bat") -replace "`r`n", "`n" -replace "`n", "`r`n"
Ok "Start Post-Install.bat is shorter than 220 bytes ($($bat.Length))" ($bat.Length -lt 220)
Ok 'its last line ends with & exit /b' ($bat.TrimEnd() -match '& exit /b$')
Ok 'version.txt holds a version' ((Get-Content -LiteralPath "$script:AppDir\version.txt" -Raw).Trim() -match '^\d+\.\d+\.\d+$')
foreach ($f in 'PostInstall.ps1', 'lib\Common.ps1', 'config\settings.json') { Ok "$f is where older copies look for it" (Test-Path -LiteralPath "$script:AppDir\$f") }
$main = [IO.File]::ReadAllText("$script:AppDir\PostInstall.ps1")
Ok 'the running time is not measured with the clock, which jumps when the time zone is set' ($main -notmatch 'Get-Date\) -' -and $main -match 'Stopwatch')
$start = $main.Substring(0, $main.IndexOf("Write-Log 'Detecting hardware...'"))
$old = 'Get-AppVersion', 'Initialize-Environment', 'Join-Path', 'Read-JsonFile', 'Resolve-DesktopRoot', 'Start-Process', 'Start-Sleep', 'Test-Internet', 'Test-IsAdmin', 'Test-UpdatableInstall', 'Update-PostInstallApp', 'Write-Host', 'Write-Log'
$calls = @([Management.Automation.Language.Parser]::ParseInput($start, [ref]$null, [ref]$null).FindAll({ $args[0] -is [Management.Automation.Language.CommandAst] }, $true) | ForEach-Object { $_.GetCommandName() } | Where-Object { $_ -match '^\w+-\w+$' } | Select-Object -Unique)
Is 'up to the update, PostInstall.ps1 only calls what every version since 1.2.0 has' (@($calls | Where-Object { $old -notcontains $_ }) -join ', ') ''

Complete-Tests
