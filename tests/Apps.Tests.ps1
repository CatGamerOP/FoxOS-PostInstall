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

# ---------------- Discord's modules
$env:LOCALAPPDATA = Join-Path $script:Tmp 'local'
foreach ($m in 1..7) { [void][IO.Directory]::CreateDirectory("$env:LOCALAPPDATA\Discord\app-1.0.9\modules\discord_m$m-1") }
Is 'counts the modules, not their folder' @(Get-DiscordModules).Count 7
$sw.Restart(); Is 'ready as soon as no new one comes' (Wait-DiscordModules -Seconds 30 6>$null) $true; Ok "... after a few seconds ($([int]$sw.Elapsed.TotalSeconds) s)" ($sw.Elapsed.TotalSeconds -lt 8)

# ---------------- exit codes in words
Is 'Windows Installer 1603' (Get-InstallerErrorText -Code 1603) 'its installer reported an error - restart the PC and try again (installer exit code 1603)'
Is 'any other installer' (Get-InstallerErrorText -Code 2) 'installer exit code 2'

Complete-Tests
