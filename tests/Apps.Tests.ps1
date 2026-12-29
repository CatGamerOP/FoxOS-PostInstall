# Installing apps and browsers: honest results, time limit, order, plain error texts, and only files whose maker is certain. winget is a
# small script here, nothing is installed. (The scripts from the Desktop folders are in Scripts.Tests.ps1.)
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
$script:AppServiceState = [pscustomobject]@{ Problem = ''; Off = @() }   # whatever is switched off on the PC this runs on (see SwitchedOff.Tests.ps1)
$script:Off = @(); function Get-OffServices { param($Names) return @($Names | Where-Object { $script:Off -contains $_ }) }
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
$script:Off = @('InstallService'); Clear-Results; [void](Install-WingetPackage -Id '9xit-2147023838' -Name 'Panel' -Source 'msstore' 6>$null)
Ok 'a Store app fails because the Store is switched off: the services are named, not a number' ((Get-ResultText) -like "Failed Panel: winget can't install it: the Windows service *InstallService* is switched off")
$script:Off = @(); Clear-Results; [void](Install-WingetPackage -Id '9xit-1978335224' -Name 'Panel' -Source 'msstore' 6>$null); Is '... it is on: what winget says' (Get-ResultText) "Failed Panel: the download didn't work - check the internet connection and try again (winget 0x8A150008)"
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

Clear-Results; Install-SelectedApps -Apps @((App 'Discord' 'exit0'), (App 'Steam' 'exit0')) -Then @{ Discord = { throw 'surprise' } } 6>$null
Is 'an error in what comes after an app does not stop the other apps' (Get-ResultText -Last 9) 'OK Discord:  | Failed Discord debloat: surprise | OK Steam: '
Is '... and is about the tab where its box is' "$($script:Results[1].Tab)|$($script:Results[2].Tab)" 'System & Tweaks|'

# ---------------- browsers: winget's OK is checked, and what counts is the last try
$exe = Join-Path $script:Tmp 'browser.exe'
$fox = [pscustomobject]@{ Name = 'Firefox'; WingetId = 'exit1603'; LocalFilter = 'Firefox*.exe'; PreferWinget = $true; Url = 'https://x/firefox'; DetectPaths = @($exe) }
function Confirm-AppInstalled { param($App, $Tries) return (Test-AnyPath $App.Detect) }
function Find-DesktopFile { return $script:Local }
function Start-Sleep { }
$signed = ${function:Assert-FileSignedBy}; $account = ${function:Test-AlwaysAdmin}
function Test-AlwaysAdmin { return $true }   # as on FoxOS (a normal account: Traps.Tests.ps1)
function Assert-FileSignedBy { param($Path, $Signer, [switch]$Keep) if (-not $Keep) { throw 'a file of the customer would be deleted' }; if ($script:NotSigned) { throw "$(Split-Path $Path -Leaf) was not started: it has no digital signature" } }
function Invoke-Program { param($FilePath, $Arguments, $TimeoutMinutes, [switch]$Hidden) if ($script:Installs) { Set-Content -LiteralPath $exe -Value 'x' }; return $script:Code }
function Browser { param($Id, $Local, [bool]$Installs, $Code = 0) Clear-Results; Remove-Item -LiteralPath $exe -ErrorAction SilentlyContinue; $fox.WingetId = $Id; $script:Local = $Local; $script:Installs = $Installs; $script:Code = $Code; $r = Install-Browser -Browser $fox -Hw ([pscustomobject]@{ CpuHasAvx2 = $true }) 6>$null; return "$r $(Get-ResultText -Last 9) [$(@($script:Manual | ForEach-Object Title) -join ', ')]" }
Is 'winget fails, the installer from the Desktop works: only that counts' (Browser 'exit1603' 'C:\Firefox Installer.exe' $true) 'True OK Firefox: installer finished []'
Is 'winget says OK without a browser, then the same' (Browser 'exit0' 'C:\Firefox Installer.exe' $true) 'True OK Firefox: installer finished []'
Is 'its installer was closed' (Browser 'exit1603' 'C:\Firefox Installer.exe' $false) 'False Failed Firefox: its installer was closed before it was done []'
Is 'winget says OK, but there is no browser: one step' (Browser 'exit0' $null $false) "False Manual Firefox: winget is done, but Firefox isn't among the installed apps - look for an installer window that is still open [Finish installing Firefox]"
$script:NotSigned = $true; Is 'an installer on the Desktop that nobody has signed is not started, winget comes instead' (Browser 'exit1603' 'C:\Firefox Installer.exe' $true) 'False Failed Firefox: Text from winget itself (winget 0x00000643) []'; $script:NotSigned = $false
Is 'winget fails' (Browser 'exit1603' $null $false) 'False Failed Firefox: Text from winget itself (winget 0x00000643) []'
Is '... its website is there for the checklist' $script:Results[0].Url 'https://x/firefox'
Remove-Item function:Start-Sleep; Set-Item function:Assert-FileSignedBy $signed; Set-Item function:Test-AlwaysAdmin $account

# ---------------- an app that has to have a certain version (the guide needs Afterburner 4.6.7)
function Test-WingetInstalled { param($Id) return $true }   # winget knows an older one
function Confirm-AppInstalled { param($App, $Tries) return $script:Have -contains $App.Name }
$ab = @{ MinVersion = '4.6.7' }
$script:Have = @(); Is 'winget has nothing newer than the old one: not a success' (Install (App 'Afterburner' 'exit-1978335189' $ab)) 'Failed Afterburner: an older version is installed and winget has nothing newer: version 4.6.7 or later is needed [0 step]'
$script:Have = @('Afterburner'); Is 'new enough: left alone' (Install (App 'Afterburner' 'exit1' $ab)) 'Skipped Afterburner: already installed [0 step]'
$script:Asked = 0; function Get-InstalledApps { param($Apps) $script:Asked++; if ($script:Asked -gt 1) { return @('Afterburner') } }
Is 'an older version is there: it is updated' (Install (App 'Afterburner' 'exit0' $ab)) 'OK Afterburner:  [0 step]'
function Get-InstalledApps { param($Apps) return @() }
Set-Item function:Confirm-AppInstalled $script:RealConfirm; Ok 'that winget knows an older one is no proof' (-not (Confirm-AppInstalled -App (App 'Afterburner' 'x' $ab) -Tries 1) -and (Confirm-AppInstalled -App (App 'Other' 'x') -Tries 1))

# ---------------- RustDesk from GitHub: only the file GitHub gives the SHA-256 of, with its maker's signature
$good = 'sha256:' + ('ab' * 32)
function Get-GitHubRelease { param($Repo) return [pscustomobject]@{ tag_name = '1.5.5'; assets = @([pscustomobject]@{ name = 'rustdesk-1.5.5-x86_64.msi'; digest = $script:Digest; browser_download_url = 'https://x/r.msi' }) } }
function Save-WebFile { param($Url, $Destination) $script:Steps += 'download'; return $Destination }
function Assert-FileHash { param($Path, $Sha256, $From) $script:Steps += "hash $($Sha256.Substring(0, 4))"; if ($script:Wrong -eq 'hash') { throw 'not the file GitHub names' } }
function Assert-FileSignedBy { param($Path, $Signer, [switch]$Keep) $script:Steps += "signer $Signer"; if ($script:Wrong -eq 'signer') { throw 'not signed by its maker' } }
function Invoke-Program { param($FilePath, $Arguments, $TimeoutMinutes) $script:Steps += 'START'; return 0 }
$rust = App 'RustDesk' '' @{ GitHub = 'rustdesk/rustdesk'; Asset = '^rustdesk-[\d.]+-x86_64\.msi$'; Signer = '^Purslane' }
function Rust { param([string]$Digest = $good, [string]$Wrong) Clear-Results; $script:Steps = @(); $script:Digest = $Digest; $script:Wrong = $Wrong; [void](Install-GitHubReleaseApp -App $rust 6>$null); return "$($script:Steps -join ', '): $(Get-ResultText)" }
Is 'everything right: started after both checks' (Rust) 'download, hash abab, signer ^Purslane, START: OK RustDesk:'
Is 'another file than GitHub names' (Rust -Wrong 'hash') 'download, hash abab: Failed RustDesk: not the file GitHub names'
Is 'signed by somebody else' (Rust -Wrong 'signer') 'download, hash abab, signer ^Purslane: Failed RustDesk: not signed by its maker'
foreach ($d in '', 'sha256:123', ('md5:' + 'ab' * 32)) { Is "GitHub gives '$d': not even downloaded" (Rust -Digest $d) ": Failed RustDesk: GitHub gives no SHA-256 for rustdesk-1.5.5-x86_64.msi, so the download can't be checked" }

# ---------------- makers' own installers (ExitLag, Spotify, Medal): only with their signature; one that is still busy holds up a restart
function Resolve-DownloadUrl { param($Url) return $Url }
function Invoke-AsLoggedOnUser { param($CommandLine, $TimeoutMinutes, [switch]$NoWait) $script:Steps += 'START as the user'; return $script:Code }
function Get-InstalledApps { param($Apps) return @($Apps | ForEach-Object Name | Where-Object { $script:Have -contains $_ -and $script:Steps -like 'START*' }) }
$realOpen = ${function:Get-OpenInstallers}
function Own { param([hashtable]$More = @{}, [string]$Wrong, $Code = 0) Clear-Results; $script:NotThereYet.Clear(); $script:Steps = @(); $script:Wrong = $Wrong; $script:Code = $Code; $script:Have = @('Tool'); [void](Install-DownloadedApp -App (App 'Tool' '' (@{ Download = 'https://x/tool.exe'; InstallArgs = '/S'; Signer = '^Tool Maker$' } + $More)) 6>$null); return "$($script:Steps -join ', '): $(Get-ResultText)" }
Is 'its own installer: started after its signature was looked at' (Own) 'download, signer ^Tool Maker$, START: OK Tool:'
Is 'signed by somebody else: not started' (Own -Wrong 'signer') 'download, signer ^Tool Maker$: Failed Tool: not signed by its maker'
Is 'for the user''s own profile' (Own @{ AsUser = $true }) 'download, signer ^Tool Maker$, START as the user: OK Tool:'
Is 'still busy after its time' (Own @{ AsUser = $true } '' $null) 'download, signer ^Tool Maker$, START as the user: Manual Tool: its installer is still open - finish it'
Is '... so the PC is not restarted' (@(& $realOpen | Where-Object { $_ -ne 'Windows Installer' }) -join ', ') 'Tool'

# ---------------- winget itself from GitHub: every file checked before Windows gets it
$realWinget = ${function:Get-WingetPath}
function Get-WingetPath { return $script:Winget }
function Get-GitHubRelease { param($Repo) return [pscustomobject]@{ tag_name = 'v1.30'; assets = @([pscustomobject]@{ name = 'DesktopAppInstaller_Dependencies.zip'; digest = $script:Digest; browser_download_url = 'https://x/d.zip' }, [pscustomobject]@{ name = 'App.msixbundle'; digest = $script:Digest; browser_download_url = 'https://x/a' }) } }
function Expand-Archive { param($LiteralPath, $DestinationPath, [switch]$Force) foreach ($a in 'x64', 'x86') { [void][IO.Directory]::CreateDirectory("$DestinationPath\$a"); Set-Content -LiteralPath "$DestinationPath\$a\part-$a.appx", "$DestinationPath\$a\readme.txt" -Value 'x' } }
function Add-AppxPackage { param($Path, [switch]$RegisterByFamilyName, $MainPackage, $ErrorAction) if ($Path) { $script:Steps += "ADD $(Split-Path $Path -Leaf)"; if ($Path -like '*bundle') { $script:Winget = 'C:\winget.exe' } } }
function Bootstrap { param([string]$Digest = $good, [string]$Wrong) $script:Winget = $null; $script:Steps = @(); $script:Digest = $Digest; $script:Wrong = $Wrong; $r = Initialize-Winget 6>$null; return "$r $($script:Steps -join ', ')" }
Is 'winget: what it needs for this kind of PC, then itself' (Bootstrap) 'True download, hash abab, signer ^Microsoft , ADD part-x64.appx, download, hash abab, signer ^Microsoft Corporation$, ADD App.msixbundle'
Is 'another file than GitHub names: Windows gets none of it' (Bootstrap -Wrong 'hash') 'False download, hash abab'
Is 'not from Microsoft' (Bootstrap -Wrong 'signer') 'False download, hash abab, signer ^Microsoft , download, hash abab, signer ^Microsoft Corporation$'
Is 'GitHub names no SHA-256: not even downloaded' (Bootstrap -Digest '') 'False '
Remove-Item function:Add-AppxPackage, function:Expand-Archive; Set-Item function:Get-WingetPath $realWinget

# ---------------- programs that go on when their time is over are remembered: no restart while they run
. "$script:AppDir\lib\Common.ps1"; $script:StillRunning.Clear(); $script:NotThereYet.Clear(); $script:LogFile = $null
$code = Invoke-Program -FilePath "$env:windir\System32\ping.exe" -Arguments '-n 3 127.0.0.1' -TimeoutMinutes 0.005 -Hidden 6>$null
Is 'still running after its time' "$($null -eq $code) $(@(Get-OpenInstallers | Where-Object { $_ -ne 'Windows Installer' }) -join ', ')" 'True ping.exe'
[void]$script:StillRunning[0].Process.WaitForExit(15000); Is 'done in the meantime' (@(Get-OpenInstallers | Where-Object { $_ -ne 'Windows Installer' }).Count) 0

# ---------------- exit codes in words
Is 'Windows Installer 1603' (Get-InstallerErrorText -Code 1603) 'its installer reported an error - restart the PC and try again (installer exit code 1603)'
Is 'any other installer' (Get-InstallerErrorText -Code 2) 'installer exit code 2'

Complete-Tests
