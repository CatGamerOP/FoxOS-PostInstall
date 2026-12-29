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
$known = 'Category', 'Name', 'Id', 'Source', 'Scope', 'Location', 'Portable', 'Clicks', 'GitHub', 'Asset', 'Download', 'InstallArgs', 'Signer', 'AsUser', 'Url', 'Match', 'MinVersion', 'Appx', 'Detect', 'Default', 'TickIf', 'NotWith', 'Note', 'After', 'AfterUrl', 'Autostart'
foreach ($a in $apps) {
    $n = $a.Name
    Is "$n has only known fields" (@($a.PSObject.Properties.Name | Where-Object { $known -notcontains $_ }) -join ', ') ''
    Ok "$n has a category and exactly one source" ($a.Category -and @(@($a.Id, $a.GitHub, $a.Download) | Where-Object { $_ }).Count -le 1)
    Ok "$n has a website for when it fails" ([string]$a.Url -match '^https://')
    foreach ($rx in $a.Match, $a.Appx, $a.Signer, $a.Asset, $a.Autostart) { if ($rx) { Ok "$n - pattern $rx works" $(try { [void][regex]::new($rx); $true } catch { $false }) } }
    if ($a.Download) { Ok "$n - its installer has to be signed" ([bool]$a.Signer -and [bool]$a.InstallArgs) }
    if ($a.GitHub) { Ok "$n - its installer has to be signed" ([bool]$a.Signer) }
    if ($a.NotWith) { Ok "$n - the app in NotWith exists" ($apps.Name -contains $a.NotWith) }
}

# ---------------- settings
Ok 'the address updates come from' ($settings.Update.Repo -eq 'CatGamerOP/FoxOS-PostInstall' -and $settings.Update.Asset -eq 'FoxOS-PostInstall.zip' -and $settings.Update.Enabled -eq $true)
Ok 'work folder' ($settings.WorkFolder -eq '%ProgramData%\FoxOS-PostInstall')
Ok 'link for help' ($settings.SupportUrl -match '^https://discord\.gg/\w+$')
foreach ($b in $settings.Browsers) { Ok "$($b.Name) has a winget package, a website for when it fails, and paths to find it by" ($b.WingetId -and [string]$b.Url -match '^https://' -and @($b.DetectPaths).Count) }
foreach ($b in $settings.Browsers | Where-Object LocalFilter) { Ok "$($b.Name) - the installer from the Desktop has to be signed" ([string]$b.Signer -match '^\^\w.*\$$') }
Ok 'NVCleanstall has to be signed' ([string]$settings.Nvidia.NVCleanstallSigner -match '^\^\w')
Ok 'the list of FoxOS drivers is read from the project the updates come from' ($settings.Nvidia.KnownDriversUrl -eq "https://raw.githubusercontent.com/$($settings.Update.Repo)/main/PostInstall/config/nvidia-drivers.json")
$drivers = @(Read-JsonFile "$script:AppDir\config\nvidia-drivers.json" | ForEach-Object { $_ })
Ok 'FoxOS drivers: each with a name, a version in it, and a SHA-256' ($drivers.Count -and -not @($drivers | Where-Object { $_.Name -notmatch '(?<!\d)\d{3}\.\d{2}(?!\d).*\.exe$' -or $_.Sha256 -notmatch '^[0-9a-f]{64}$' -or $_.Size -lt 100MB }).Count)
Is 'FoxOS drivers: every name only once' (@($drivers | Group-Object Name | Where-Object Count -gt 1 | ForEach-Object Name) -join ', ') ''
$files = Read-JsonFile "$script:AppDir\config\desktop-files.json"
$runs = @($settings.Browsers | ForEach-Object { $_.TweakScripts }) + @($settings.AppTweaks.DiscordDebloat, $settings.AppTweaks.SpotifyDebloat, $settings.Nvidia.ProfileInspector) + @($settings.Nvidia.ProfileInspectorFiles | ForEach-Object { Join-Path (Split-Path $settings.Nvidia.ProfileInspector -Parent) $_ }) | Where-Object { $_ }
Is 'every script and tool of the Desktop folders is known (tools\Update-KnownFiles.ps1)' (@($runs | Where-Object { @($files.$_ | Where-Object { $_ -match '^[0-9a-f]{64}$' }).Count -eq 0 }) -join ', ') ''
# ---------------- the lists of monitor packages (tools\Update-MonitorList.ps1): only from the makers' own servers, and nothing half
$servers = @{ AUS = 'dlcdnets.asus.com'; ACI = 'dlcdnets.asus.com'; GSM = 'gscs-b2c.lge.com'; SAM = 'downloadcenter.samsung.com'; AOC = 'www.aoc.com'; PHL = 'gz-dlsw.tpv-tech.com'; MSI = 'download.msi.com'; LEN = 'download.lenovo.com'; BNQ = 'esupportdownload.benq.com'
    ACR = '*.acer.com'; AOP = '*.acer.com'; GBT = '*.gigabyte.com'; DEL = '*.dell.com'; HPN = '*.hp.com'; HWP = '*.hp.com'; IVM = '*iiyama.com'; ENC = '*eizo*.com'; VSC = '*viewsonic*.com' }   # by hand: any server of the maker
$lists = @(Get-ChildItem -LiteralPath "$script:Repo\monitors" -Filter *.json -ErrorAction SilentlyContinue)
Ok "monitors: there are lists ($($lists.Count))" ($lists.Count -ge 5)
foreach ($f in $lists) {
    $m = $f.BaseName; $bad = @(); $e = $null
    try { $e = @(Get-Content -LiteralPath $f.FullName -Raw -Encoding UTF8 | ConvertFrom-Json | ForEach-Object { $_ }) } catch { $bad += 'not JSON' }
    foreach ($x in $e) {
        $u = try { [uri]$x.Url } catch { $null }
        $n = "$(@($x.Models)[0]) $($x.Inf)"
        if (-not @($x.Models).Count -or -not $u -or $u.Scheme -ne 'https' -or -not $servers[$m] -or $u.Host -notlike $servers[$m]) { $bad += "$n`: $($x.Url)" }
        if (-not @($x.Ids).Count -or @($x.Ids | Where-Object { $_ -cnotmatch '^[A-Z]{3}[0-9A-F]{4}$' }).Count -or -not @($x.Ids | Where-Object { $_.StartsWith($m) }).Count) { $bad += "$n`: IDs $($x.Ids -join ' ')" }
        if ($x.Driver -isnot [bool] -or [bool]$x.Left -eq ($x.Driver -or [bool]$x.Profile) -or $x.Left -cnotin '', 'program', 'signature') { $bad += "$n`: driver $($x.Driver), color profile '$($x.Profile)', left out because of '$($x.Left)'" }
        if ($x.Inf -notmatch '^[^\\/:*?"<>|]+\.inf$' -or ($x.Profile -and ($x.Profile -match '[\\/:*?"<>|]' -or $x.ProfileSha256 -notmatch '^[0-9a-f]{64}$'))) { $bad += "$n`: color profile $($x.Profile) $($x.ProfileSha256)" }
        if (@($x.Colors).Count -notin 0, 12 -or @($x.Colors | Where-Object { $_ -lt -0.2 -or $_ -gt 1.2 }).Count) { $bad += "$n`: colors $($x.Colors -join ' ')" }
    }
    Is "monitors: $($f.Name) ($(@($e).Count) packages)" (@($bad | Select-Object -First 5) -join "`n") ''
}
foreach ($p in $settings.Monitors.Makers.PSObject.Properties) { Ok "monitors: the maker $($p.Name) has a name and a page" ($p.Name -cmatch '^[A-Z]{3}$' -and $p.Value.Name -and $p.Value.Url -match '^https://') }
Is 'monitors: every list is for a maker with a page' (@($lists.BaseName | Where-Object { -not $settings.Monitors.Makers.$_ }) -join ' ') ''
Ok 'autostart pattern works' $(try { [void][regex]::new($settings.AutostartKeep); $true } catch { $false })
foreach ($g in $settings.Guide) {
    foreach ($n in @($g.Apps)) { if ($n) { Ok "guide step '$($g.Title)' names a known app ($n)" ($apps.Name -contains $n) } }
    if ($g.Browser) { Ok "guide step '$($g.Title)' names a known browser" (@($settings.Browsers.Key) -contains $g.Browser) }
}

# ---------------- the app goes into images for everybody: no path of one account in it, not even as an example
Is 'no folder of an account by name' (@(Get-ChildItem -LiteralPath $script:AppDir -Recurse -File -Exclude *.ico | Select-String -Pattern '[A-Z]:\\Users\\(?!(Default|Public)\b)[^\\"''%$<>|\s]+' | ForEach-Object { "$($_.Filename):$($_.LineNumber) $($_.Matches[0].Value)" }) -join ', ') ''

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
# What is newer has to be in a try, so that the update is reached without it. Switching autostart on again (-RestoreAutostart) is a run of its own.
$guarded = { param($Ast) for ($p = $Ast.Parent; $p; $p = $p.Parent) { if ($p -is [Management.Automation.Language.TryStatementAst]) { return $true } }; return $false }
$calls = @([Management.Automation.Language.Parser]::ParseInput($start, [ref]$null, [ref]$null).FindAll({ $args[0] -is [Management.Automation.Language.CommandAst] }, $true) | Where-Object { -not (& $guarded $_) } | ForEach-Object { $_.GetCommandName() } | Where-Object { $_ -match '^\w+-\w+$' } | Select-Object -Unique)
Is 'up to the update, PostInstall.ps1 only calls what every version since 1.2.0 has' (@($calls | Where-Object { $old -notcontains $_ -and $_ -notin 'Get-Variable', 'Set-Variable', 'Restore-Autostarts', 'Where-Object' }) -join ', ') ''

Complete-Tests
