# Installing apps: honest results, time limit, order, plain error texts, scripts that must not wait. winget is a small script here,
# nothing is installed.
. "$PSScriptRoot\lib\TestHelpers.ps1" -Name 'apps'

# ---------------- a winget that does what the app id says: exit0, exit<code>, sleep<seconds>
$fake = Join-Path $script:Tmp 'winget.cmd'
Set-Content -LiteralPath $fake -Encoding ASCII -Value @'
@echo off
if "%1"=="list" exit /b 1
if "%1"=="error" (echo %2 : SOME_NAME& echo Text from winget itself.& exit /b 0)
echo %*>>"%~dp0calls.txt"
set id=%3
if "%id:~0,5%"=="sleep" (ping -n %id:~5% 127.0.0.1 >nul& exit /b 0)
exit /b %id:~4%
'@
function Get-WingetPath { return $fake }
$script:Have = @()   # apps that "are installed" after winget ran
function Get-InstalledApps { param($Apps) return @($Apps | ForEach-Object Name | Where-Object { $script:Have -contains $_ }) }
$script:RealConfirm = ${function:Confirm-AppInstalled}
function Confirm-AppInstalled { param($App, $Tries) return $script:Have -contains $App.Name }
function App { param($Name, $Id, [hashtable]$More = @{}) $h = [ordered]@{ Name = $Name; Id = $Id; Url = "https://example.com/$Name" }; foreach ($k in $More.Keys) { $h[$k] = $More[$k] }; return [pscustomobject]$h }
function Install { param($App, [double]$Minutes = 1) Clear-Results; [void](Install-WingetPackage -Id $App.Id -Name $App.Name -App $App -Location ([string]$App.Location) -TimeoutMinutes $Minutes 6>$null); return "$(Get-ResultText) [$($script:Manual.Count) step]" }

$script:Have = @('Good')
Is 'installed' (Install (App 'Good' 'exit0')) 'OK Good:  [0 step]'
Is 'winget says OK, but only an installer window is open (Razer)' (Install (App 'Razer' 'exit0' @{ Clicks = $true })) 'Manual Razer: its installer is open now and needs your clicks [1 step]'
Is 'winget says OK, but the app is not there' (Install (App 'Lost' 'exit0')) "Manual Lost: winget is done, but Lost isn't among the installed apps - look for an installer window that is still open [1 step]"
Is 'known error' (Install (App 'Bnet' 'exit-1978335137')) 'Failed Bnet: winget has to be told an install folder for it (winget 0x8A15005F) [0 step]'
Is 'error explained by winget' (Install (App 'Odd' 'exit-1978335200')) 'Failed Odd: Text from winget itself (winget 0x8A150020) [0 step]'
Is 'a failure keeps the website for the checklist' $script:Results[0].Url 'https://example.com/Odd'
Is 'already there' (Install (App 'Old' 'exit-1978335135')) 'Skipped Old: already installed [0 step]'
Is 'needs a restart' (Install (App 'Boot' 'exit3010')) 'OK Boot: reboot required [0 step]'
$sw = [Diagnostics.Stopwatch]::StartNew()
$hang = Install (App 'Hang' 'sleep40') 0.05
Is 'an installer that never ends is stopped' $hang 'Failed Hang: stopped after 0.05 minutes: its installer was waiting for something, or the download was too slow [0 step]'
Ok "... in time ($([int]$sw.Elapsed.TotalSeconds) s) and with everything it had started" ($sw.Elapsed.TotalSeconds -lt 15 -and -not @(Get-CimInstance Win32_Process -Filter "Name='PING.EXE'" | Where-Object CommandLine -match '-n 40 127'))
Remove-Item -LiteralPath (Join-Path $script:Tmp 'calls.txt'); [void](Install (App 'Folder' 'exit0' @{ Location = '%ProgramFiles(x86)%\Battle.net' }))
Ok 'install folder with spaces reaches winget' ((Get-Content -LiteralPath (Join-Path $script:Tmp 'calls.txt') -Raw).Contains("--location ""${env:ProgramFiles(x86)}\Battle.net"""))

# ---------------- an installer that goes on in the background (iCUE), and one that waits for clicks (Razer)
$script:NotThereYet.Clear(); $script:Have = @()
Clear-Results; foreach ($a in (App 'iCUE' 'exit0' @{ After = 'iCUE: log in' }), (App 'Razer' 'exit0' @{ Clicks = $true })) { [void](Install-WingetPackage -Id $a.Id -Name $a.Name -App $a 6>$null) }
Is 'not there right away' "$(@($script:Results | ForEach-Object Status) -join ' ') [$(@($script:Manual | ForEach-Object Title) -join ', ')]" 'Manual Manual [Finish installing iCUE, Finish installing Razer]'
$script:Have = @('iCUE'); Update-LateApps 6>$null
Is 'there when looked at again: the result is corrected, its step makes room for the login' "$(@($script:Results | ForEach-Object { "$($_.Task) $($_.Status)" }) -join ', ') [$(@($script:Manual | ForEach-Object Title) -join ', ')]" 'Razer Manual, iCUE OK [Finish installing Razer, iCUE: log in]'
Update-LateApps 6>$null; Is 'only once' $script:Results.Count 2
$script:Have = @('iCUE', 'Razer'); Update-LateApps 6>$null; Is 'clicked through in the meantime' (Get-ResultText) 'OK Razer: took a little longer'
$sure = ${function:Confirm-AppInstalled}; Set-Item function:Confirm-AppInstalled $script:RealConfirm
function Test-WingetInstalled { param($Id) return $Id -eq 'Known.ToWinget' }; $script:Have = @()
Ok 'another name than expected: winget still knows it' ((Confirm-AppInstalled -App (App 'Renamed' 'Known.ToWinget') -Tries 1) -and -not (Confirm-AppInstalled -App (App 'Gone' 'x') -Tries 1))
Set-Item function:Confirm-AppInstalled $sure

# ---------------- order, and what comes right after an app
Clear-Results; Remove-Item -LiteralPath (Join-Path $script:Tmp 'calls.txt'); $script:Have = @('Discord', 'Steam'); $script:Then = 0
Install-SelectedApps -Apps @((App 'Razer' 'exit0' @{ Clicks = $true }), (App 'Discord' 'exit0' @{ After = 'Discord: log in' }), (App 'Steam' 'exit0'), (App 'Bad' 'exit1603')) -Then @{ Discord = { $script:Then++; $script:ThenAfter = $script:Results.Count }; Bad = { $script:Then = 99 } } 6>$null
Is 'apps that need clicks come last' (@($script:Results | ForEach-Object Task) -join ',') 'Discord,Steam,Bad,Razer'
Is 'the script for an app runs right after it, and not after a failure' "$script:Then $script:ThenAfter" '1 1'
Is 'login step only for what is there' (@($script:Manual | ForEach-Object Title) -join ' | ') 'Discord: log in | Finish installing Razer'

# ---------------- scripts from the Desktop folders that ask something or wait for a key
$bat = Join-Path $script:Tmp 'ask me (twice).bat'
Set-Content -LiteralPath $bat -Encoding ASCII -Value "@echo off`r`nCHOICE /C YN >nul 2>&1`r`nIF %ERRORLEVEL% EQU 1 (echo yes>""%~dp0answer.txt"") ELSE (echo no>""%~dp0answer.txt"")`r`npause`r`necho end>>""%~dp0answer.txt"""
foreach ($a in @('N', 'no end'), @('Y', 'yes end'), @('', 'no end')) {
    $sw.Restart(); $r = Invoke-DesktopScript -Path $bat -Answer $a[0] -TimeoutMinutes 0.3 6>$null
    Is "answer '$($a[0])'" "$r $((Get-Content -LiteralPath (Join-Path $script:Tmp 'answer.txt')) -join ' ')" "True $($a[1])"
    Ok "... without waiting ($([math]::Round($sw.Elapsed.TotalSeconds, 1)) s)" ($sw.Elapsed.TotalSeconds -lt 8)
}
Set-Content -LiteralPath $bat -Encoding ASCII -Value '@exit /b 3'; Is 'a script that reports an error' (Invoke-DesktopScript -Path $bat 6>$null) $false
foreach ($r in @($true, 'OK X: fine'), @($false, 'Failed X: the script reported an error'), @($null, 'Manual X: it is still running - look for its window')) { Clear-Results; Add-ScriptResult -Task 'X' -Done $r[0] -Detail 'fine' 6>$null; Is "result of a script ($($r[0]))" (Get-ResultText) $r[1] }
Clear-Results; Add-ScriptResult -Task 'X' -Done $null -Hidden 6>$null; Ok 'a script without a window: nobody is told to look for one' ((Get-ResultText) -eq "Manual X: it didn't finish - restart the PC, then tick it again in FoxOS Post-Install")
Clear-Results; Install-SelectedApps -Apps @((App 'Discord' 'exit0'), (App 'Steam' 'exit0')) -Then @{ Discord = { throw 'surprise' } } 6>$null
Is 'an error in what comes after an app does not stop the other apps' (Get-ResultText -Last 9) 'OK Discord:  | Failed Discord debloat: surprise | OK Steam: '
Is '... and is about the tab where its box is' "$($script:Results[1].Tab)|$($script:Results[2].Tab)" 'System & Tweaks|'

# ---------------- Discord's modules
$env:LOCALAPPDATA = Join-Path $script:Tmp 'local'
foreach ($m in 1..7) { [void][IO.Directory]::CreateDirectory("$env:LOCALAPPDATA\Discord\app-1.0.9\modules\discord_m$m-1") }
Is 'counts the modules, not their folder' @(Get-DiscordModules).Count 7
# Discord's updater log, as it was on 2026-12-27: 6 modules first, then Discord starts and asks for the others.
$env:APPDATA = Join-Path $script:Tmp 'roaming'; $log = "$env:APPDATA\discord\logs\Discord_updater_rCURRENT.log"; [void][IO.Directory]::CreateDirectory((Split-Path $log))
$update = '[2026-12-27 21:19:16.96 +04:00] INFO [updater_client]: Updater received command 0: UpdateToLatest { options: Some(UpdateOptions { skip_host_delta: false }) }'
$ask = { param($M) "[2026-12-27 21:19:20.49 +04:00] INFO [updater_client]: Updater received command 8: InstallModule { name: ""discord_$M"", options: Some(UpdateOptions { skip_host_delta: false }) }" }
$got = { param($M) "[2026-12-27 21:19:20.69 +04:00] INFO [updater_client::install]: Install of module discord_$M finished successfully." }
function Get-Process { return 'it is running' }
function Start-Process { throw 'nothing may be started in a test' }
function Wait-For { param([string[]]$Lines, [int]$Seconds = 5) if ($Lines) { Set-Content -LiteralPath $log -Value $Lines -Encoding UTF8 } else { Remove-Item -LiteralPath $log -ErrorAction SilentlyContinue }; $sw.Restart(); $r = Wait-DiscordModules -Seconds $Seconds -Calm 2 -CalmBlind 3 6>$null; return "$r after $([int][math]::Floor($sw.Elapsed.TotalSeconds)) s" }
Is 'everything it asked for is there' (Wait-For @($update, (& $ask 'zstd'), (& $ask 'media'), (& $got 'zstd'), (& $got 'media'))) 'True after 2 s'
Is 'between the two steps: only the updater is done' (Wait-For @($update)) 'False after 5 s'
Is 'one part is still missing' (Wait-For @($update, (& $ask 'zstd'), (& $ask 'media'), (& $got 'zstd'))) 'False after 5 s'
Is 'what an earlier start had asked for does not count' (Wait-For @($update, (& $ask 'zstd'), (& $got 'zstd'), $update)) 'False after 5 s'
Is 'no log: nothing new for longer' (Wait-For @()) 'True after 3 s'
Is 'another kind of log: the same' (Wait-For @('Discord updater 9.0 says hello')) 'True after 3 s'
Remove-Item -LiteralPath "$env:LOCALAPPDATA\Discord\app-1.0.9\modules\discord_m1-1", "$env:LOCALAPPDATA\Discord\app-1.0.9\modules\discord_m2-1", "$env:LOCALAPPDATA\Discord\app-1.0.9\modules\discord_m3-1"
Is 'hardly any part there' (Wait-For @($update, (& $ask 'zstd'), (& $got 'zstd'))) 'False after 5 s'
Remove-Item function:Get-Process, function:Start-Process

# ---------------- the Discord script: not on a Discord that is still downloading, and only the page its own installer has opened
$set = [pscustomobject]@{ AppTweaks = [pscustomobject]@{ DiscordDebloat = 'discord.bat' } }
Set-Content -LiteralPath (Join-Path $script:Tmp 'discord.bat') -Value '@exit /b 0'; $script:DesktopDir = $script:Tmp
$script:Closed = 0; $page = [pscustomobject]@{ MainWindowTitle = 'Discord | Login' }; $page | Add-Member ScriptMethod CloseMainWindow { $script:Closed++; return $true }
$wait = ${function:Wait-DiscordModules}
function Wait-DiscordModules { return $script:Loaded }
function Get-BrowserWindow { return $page }
function Get-Process { }   # a Discord that runs here has to stay open
function Debloat { param($Loaded, [bool]$BrowserWasOpen, [switch]$JustInstalled) Clear-Results; $script:Debloated = @{}; $script:Closed = 0; $script:Loaded = $Loaded; $script:BrowserWasOpen = $BrowserWasOpen; Invoke-DiscordDebloat -Settings $set -JustInstalled:$JustInstalled 6>$null; return "$(Get-ResultText) [$($script:Manual.Count) step, done: $($script:Debloated['Discord']), closed: $($script:Closed)]" }
Is 'right after the installation: runs, and closes the sign-in page' (Debloat $true $false -JustInstalled) 'OK Discord debloat: nothing left to remove [0 step, done: True, closed: 1]'
Is 'a browser that was open before stays open' (Debloat $true $true -JustInstalled) 'OK Discord debloat: nothing left to remove [0 step, done: True, closed: 0]'
Is 'at the end of the run no browser is closed' (Debloat $true $false) 'OK Discord debloat: nothing left to remove [0 step, done: True, closed: 0]'
Is 'still downloading: left for the end' (Debloat $false $false -JustInstalled) ' [0 step, done: False, closed: 0]'
Is 'still downloading at the end: a step, not OK' (Debloat $false $false) "Manual Discord debloat: Discord hasn't finished downloading its parts [1 step, done: True, closed: 0]"
Remove-Item function:Get-Process, function:Get-BrowserWindow; Set-Item function:Wait-DiscordModules $wait

# ---------------- browsers: winget's OK is checked, and what counts is the last try
$exe = Join-Path $script:Tmp 'browser.exe'
$fox = [pscustomobject]@{ Name = 'Firefox'; WingetId = 'exit1603'; LocalFilter = 'Firefox*.exe'; PreferWinget = $true; Url = 'https://x/firefox'; DetectPaths = @($exe) }
function Confirm-AppInstalled { param($App, $Tries) return (Test-AnyPath $App.Detect) }
function Find-DesktopFile { return $script:Local }
function Start-Sleep { }
function Invoke-Program { param($FilePath, $Arguments, $TimeoutMinutes, [switch]$Hidden) if ($script:Installs) { Set-Content -LiteralPath $exe -Value 'x' }; return $script:Code }
function Browser { param($Id, $Local, [bool]$Installs, $Code = 0) Clear-Results; Remove-Item -LiteralPath $exe -ErrorAction SilentlyContinue; $fox.WingetId = $Id; $script:Local = $Local; $script:Installs = $Installs; $script:Code = $Code; $r = Install-Browser -Browser $fox -Hw ([pscustomobject]@{ CpuHasAvx2 = $true }) 6>$null; return "$r $(Get-ResultText -Last 9) [$(@($script:Manual | ForEach-Object Title) -join ', ')]" }
Is 'winget fails, the installer from the Desktop works: only that counts' (Browser 'exit1603' 'C:\Firefox Installer.exe' $true) 'True OK Firefox: installer finished []'
Is 'winget says OK without a browser, then the same' (Browser 'exit0' 'C:\Firefox Installer.exe' $true) 'True OK Firefox: installer finished []'
Is 'its installer was closed' (Browser 'exit1603' 'C:\Firefox Installer.exe' $false) 'False Failed Firefox: its installer was closed before it was done []'
Is 'winget says OK, but there is no browser: one step' (Browser 'exit0' $null $false) "False Manual Firefox: winget is done, but Firefox isn't among the installed apps - look for an installer window that is still open [Finish installing Firefox]"
Is 'winget fails' (Browser 'exit1603' $null $false) 'False Failed Firefox: Text from winget itself (winget 0x00000643) []'
Is '... its website is there for the checklist' $script:Results[0].Url 'https://x/firefox'
Remove-Item function:Start-Sleep

# ---------------- exit codes in words
Is 'Windows Installer 1603' (Get-InstallerErrorText -Code 1603) 'its installer reported an error - restart the PC and try again (installer exit code 1603)'
Is 'any other installer' (Get-InstallerErrorText -Code 2) 'installer exit code 2'

Complete-Tests
