# NVIDIA: which driver supports which card, and an honest result after the installer. Without the internet, nothing is installed.
. "$PSScriptRoot\lib\TestHelpers.ps1" -Name 'nvidia'
$card = { param($Dev) "PCI\VEN_10DE&DEV_$Dev&SUBSYS_85AA1043&REV_A1\4&1&0&0008" }
$ended = [pscustomobject]@{ Version = '582.78'; Name = 'GeForce Security Update Driver'; Url = 'https://us.download.nvidia.com/x.exe'; Ended = $true }
$current = [pscustomobject]@{ Version = '621.47'; Name = 'GeForce Game Ready Driver'; Url = 'https://us.download.nvidia.com/y.exe'; Ended = $false }

# ---------------- does the driver support the card?
foreach ($c in @('GTX 1080', '1B80', $ended, '621.35', $false), @('GTX 1060', '1C03', $ended, '596.36', $false), @('GTX 1080, a FoxOS 582 driver', '1B80', $ended, '582.78', $true), @('GTX 1080 without NVIDIA''s answer', '1B80', $null, '596.36', $false),
    @('GTX 1080 without NVIDIA''s answer, 582', '1B80', $null, '582.66', $true), @('GTX 780 (475.x)', '1004', ([pscustomobject]@{ Version = '475.14'; Ended = $true }), '582.78', $false), @('GTX 1650', '1F82', $current, '621.35', $true),
    @('RTX 4070', '2786', $current, '621.35', $true), @('RTX 4070, newer than what NVIDIA lists', '2786', $current, '625.10', $true), @('RTX 4070 without NVIDIA''s answer', '2786', $null, '621.35', $true), @('file without a version', '1B80', $ended, '', $true),
    @('a later end of support (RTX 2060, made up)', '1F08', ([pscustomobject]@{ Version = '690.10'; Ended = $true }), '701.20', $false)) {
    Is $c[0] (Test-NvidiaVersionFits -Version $c[3] -PnpId (& $card $c[1]) -CardDriver $c[2]) $c[4]
}

# ---------------- NVIDIA's answer
$script:Answer = $null
function Get-WebJson { param($Url, $Headers, $TimeoutSec) $script:Asked = [uri]::UnescapeDataString($Url); if ($script:Answer -is [string]) { throw $script:Answer }; return $script:Answer }
$script:Answer = [pscustomobject]@{ DriverAttributes = [pscustomobject]@{ Version = '582.78'; Name = 'GeForce Security Update Driver'; DownloadURLAdmin = 'https://us.download.nvidia.com/Windows/582.78/582.78-desktop.exe' } }
$r = Get-NvidiaCardDriver -PnpId (& $card '1B80') -Build 26300
Is 'version, end of support' "$($r.Version) $($r.Ended)" '582.78 True'
Ok 'asks for exactly this card' ($script:Asked.Contains('"dIDa":["1B80_10DE_85AA_1043"]') -and $script:Asked.Contains('"osB":"26300"'))
$script:Answer.DriverAttributes.DownloadURLAdmin = 'https://nvidia.com.evil.test/x.exe'; Is 'only files from nvidia.com' (Get-NvidiaCardDriver -PnpId (& $card '1B80')) ''
$script:Answer = '(404) Not Found'; Is 'no answer' (Get-NvidiaCardDriver -PnpId (& $card '1B80') 6>$null) ''
Is 'another maker''s card' (Get-NvidiaCardDriver -PnpId 'PCI\VEN_1002&DEV_744C&SUBSYS_0E3B1002') ''

# ---------------- the result after the installer was closed
$script:Now = ''; $realVersion = ${function:Get-NvidiaDriverVersion}
function Get-NvidiaDriverVersion { return $script:Now }
function Test-NvidiaDriver { return [bool]$script:Now }   # not whether this PC has one
$realProblem = ${function:Get-DeviceProblem}; $script:Code = 0; function Get-DeviceProblem { param($PnpId) return $script:Code }; function Start-Sleep { }
function Closed { param($Before, $After, $Wanted, [switch]$StillOpen, $Code = 0) Clear-Results; $script:Now = $After; $script:Code = $Code; Add-NvidiaDriverResult -Task 'NVIDIA driver' -Before $Before -Wanted $Wanted -Url 'https://x' -PnpId (& $card '2786') -Closed:(-not $StillOpen) 6>$null; return "$(Get-ResultText) [$($script:Manual.Count) step]" }
Is 'installed on a new PC' (Closed '' '621.35' '621.35') 'OK NVIDIA driver: driver 621.35 is installed [0 step]'
Is 'cancelled on a new PC' (Closed '' '' '621.35') 'Failed NVIDIA driver: no NVIDIA driver is installed: the installer was closed too early, or it needs a restart [1 step]'
Is 'cancelled, older driver there' (Closed '596.36' '596.36' '621.35') 'Manual NVIDIA driver: the card still uses 596.36 - 621.35 was not installed [1 step]'
Is 'same version installed again' (Closed '621.35' '621.35' '621.35') 'OK NVIDIA driver: driver 621.35 is installed [0 step]'
Is 'NVCleanstall closed without doing anything' (Closed '596.36' '596.36' '') 'Skipped NVIDIA driver: closed - the card still uses driver 596.36 [0 step]'
Is 'NVCleanstall installed a newer one' (Closed '596.36' '621.47' '') 'OK NVIDIA driver: driver 621.47 is installed [0 step]'
Is 'NVCleanstall installed an older one' (Closed '596.36' '582.66' '') 'OK NVIDIA driver: driver 582.66 is installed, older than 596.36 before [0 step]'
Is 'another version than the one that was picked, older than before' (Closed '580.00' '570.00' '591.00') 'Manual NVIDIA driver: the card uses 570.00 now, not the 591.00 that was picked (before: 580.00) [1 step]'
Is 'another version on a card that had none' (Closed '' '582.66' '621.35') 'Manual NVIDIA driver: the card uses 582.66 now, not the 621.35 that was picked [1 step]'
Is 'installed, but the card reports an error' (Closed '596.36' '621.35' '621.35' -Code 43) "Failed NVIDIA driver: driver 621.35 is installed, but the card doesn't work with it (code 43) [1 step]"
Is 'NVCleanstall, and the card reports an error' (Closed '' '621.47' '' -Code 43) "Failed NVIDIA driver: driver 621.47 is installed, but the card doesn't work with it (code 43) [1 step]"
Is 'another version, and an error on top' (Closed '580.00' '570.00' '591.00' -Code 43) "Manual NVIDIA driver: the card uses 570.00 now, not the 591.00 that was picked (before: 580.00); the card doesn't work with it (code 43) [1 step]"
$script:RebootNeeded = $false; Is 'it needs a restart' (Closed '596.36' '621.35' '621.35' -Code 14) 'OK NVIDIA driver: driver 621.35 is installed; restart the PC to finish [0 step]'; Ok '... and the end of the run says so' $script:RebootNeeded
$script:Asks = 0; function Get-DeviceProblem { param($PnpId) $script:Asks++; if ($script:Asks -le 2) { return 31 }; return 0 }
Is 'a card that takes a moment to start' (Closed '' '621.35' '621.35') 'OK NVIDIA driver: driver 621.35 is installed [0 step]'; Set-Item function:Get-DeviceProblem $realProblem; Remove-Item function:Start-Sleep
Is 'installer still open' (Closed '' '' '621.35' -StillOpen) 'Manual NVIDIA driver: its installer is still open - finish it [0 step]'

# ---------------- what the GPU tab offers and preselects
$fox = @([pscustomobject]@{ Version = '621.35'; Studio = $false }, [pscustomobject]@{ Version = '617.42'; Studio = $true })
function Choice { param($Drivers, $Unfit, $Official, $Installed, [switch]$Failed) $c = Get-NvidiaChoice -Drivers $Drivers -Unfit $Unfit -ListFailed:$Failed -Official $Official -Installed $Installed -DriverOk ([bool]$Installed); $script:Note = $c.Note; return "$($c.Pick), offered: $(@($(if ($c.Drive) { 'FoxOS' }), $(if ($c.Official) { 'NVIDIA' })) -ne $null)" }
Is 'RTX, no driver' (Choice $fox 0 $current '') 'Drive, offered: FoxOS'
Is 'RTX, older driver' (Choice $fox 0 $current '610.10') 'Drive, offered: FoxOS'
Is 'RTX, the newest FoxOS driver is installed' (Choice $fox 0 $current '621.35') 'Skip, offered: FoxOS'
Ok "... and it doesn't claim that NVIDIA has nothing newer" ($script:Note -like '*the FoxOS drivers have nothing newer*')
Is 'GTX 10, no driver' (Choice @() 4 $ended '') 'Official, offered: NVIDIA'
Is 'GTX 10, its newest driver is installed' (Choice @() 4 $ended '582.78') 'Skip, offered: NVIDIA'
Is 'GTX 10, older driver' (Choice @() 4 $ended '566.36') 'Official, offered: NVIDIA'
Is 'GTX 10, NVIDIA does not answer' (Choice @() 4 $null '') 'NVCleanstall, offered: '
Is 'GTX 10 with a FoxOS driver made for it' (Choice @([pscustomobject]@{ Version = '582.78' }) 4 $ended '') 'Drive, offered: FoxOS'
Is 'RTX, the folder could not be read: not the full package' (Choice @() 0 $current '' -Failed) 'Drive, offered: FoxOS'
Is 'RTX, folder not read, driver there' (Choice @() 0 $current '610.10' -Failed) 'Skip, offered: FoxOS'
Ok '... and no claim about newer ones' ($script:Note -eq 'Installed now: 610.10.')
Is 'GTX 10, the folder could not be read' (Choice @() 0 $ended '' -Failed) 'Official, offered: FoxOS NVIDIA'
Is 'nothing could be asked' (Choice @() 0 $null '' -Failed) 'Drive, offered: FoxOS'

# ---------------- FoxOS drivers: only those whose SHA-256 is known
$sha = 'ab' * 32
$all = @([pscustomobject]@{ Name = 'NVIDIA 621.35 (stripped).exe'; Id = 'd1'; Sha256 = $sha }, [pscustomobject]@{ Name = 'NVIDIA 617.42 Studio.exe'; Id = ''; Sha256 = 'cd' * 32 }, [pscustomobject]@{ Name = 'broken line.exe'; Id = 'd9'; Sha256 = 'oops' })
$script:Answer = $all; $known = @(Get-KnownNvidiaDrivers -Url 'https://x/list.json')
Is 'the list on GitHub, without a line that is not right' (@($known | ForEach-Object Name) -join ', ') 'NVIDIA 621.35 (stripped).exe, NVIDIA 617.42 Studio.exe'
$script:Answer = 'no connection'; Is 'GitHub does not answer: the list of this version' (@(Get-KnownNvidiaDrivers -Url 'https://x/list.json' 6>$null | ForEach-Object Name) -join ', ') (@(Read-JsonFile "$script:AppDir\config\nvidia-drivers.json" | ForEach-Object { $_ } | ForEach-Object Name) -join ', ')
function Get-GoogleDriveFolderFiles { param($FolderId) return @([pscustomobject]@{ Id = 'd1'; Name = 'renamed 621.35.exe'; Modified = '' }, [pscustomobject]@{ Id = 'new'; Name = 'NVIDIA 617.42 Studio.exe'; Modified = '' }, [pscustomobject]@{ Id = 'd3'; Name = 'NVIDIA 625.10.exe'; Modified = '' }) }
Is 'in the folder: known by its ID, by its name, and an unknown one' (@(Get-NvidiaDriveDrivers -FolderId 'abc' -Known $known | ForEach-Object { "$($_.Version) $(if ($_.Sha256) { 'known' } else { 'unknown' })" }) -join ', ') '625.10 unknown, 621.35 known, 617.42 known'

$hw = [pscustomobject]@{ Gpus = @([pscustomobject]@{ Vendor = 'NVIDIA'; PnpId = (& $card '2786') }) }
$settings = [pscustomobject]@{ Nvidia = [pscustomobject]@{ DriveFolderId = 'abc'; DriverPageUrl = 'https://www.nvidia.com/' } }
$opt = [pscustomobject]@{ DriverMethod = 'Drive'; DriveFileId = 'd1'; DriveFileName = 'NVIDIA 621.35 (stripped).exe'; OfficialVersion = ''; OfficialUrl = ''; App = $false; ControlPanel = $false; Profile = $false }
$realKnown = ${function:Get-KnownNvidiaDrivers}
function Get-KnownNvidiaDrivers { param($Url) return $known }
function Save-GoogleDriveFile { param($Id, $Destination, $Sha256) $script:Steps += "download $Id"; [void][IO.Directory]::CreateDirectory((Split-Path $Destination)); Set-Content -LiteralPath $Destination -Value $script:Content; return $Destination }
function Save-WebFile { param($Url, $Destination) $script:Steps += "download $Url"; return $Destination }
function Install-NvidiaPackage { param($Path, $Task, $Wanted, $Url, $PnpId) $script:Steps += "START $Wanted on $($PnpId.Substring(0, 21))"; $script:Started = $Path }
$script:Content = 'the real driver'; Set-Content -LiteralPath "$script:Tmp\x" -Value $script:Content; $known[0].Sha256 = (Get-FileHash -LiteralPath "$script:Tmp\x").Hash
function Setup { param([hashtable]$Change = @{}, $Official) Clear-Results; $script:Steps = @(); $o = $opt | ConvertTo-Json | ConvertFrom-Json; foreach ($k in $Change.Keys) { $o.$k = $Change[$k] }; Invoke-NvidiaSetup -Options $o -Settings $settings -Hw $hw -Official $Official 6>$null; return "$($script:Steps -join ', ') | $(Get-ResultText) | $(@($script:Manual | ForEach-Object { "$($_.Title) -> $($_.Url)" }) -join ', ')" }
Is 'a known driver: checked, then started for the card' (Setup) 'download d1, START 621.35 on PCI\VEN_10DE&DEV_2786 |  | '
$script:Content = 'something else'; $r = Setup
Ok 'the file has changed: not started, deleted, and nobody is sent to that file' ($r -like 'download d1 | Failed NVIDIA driver (NVIDIA 621.35 (stripped)): NVIDIA_621.35_(stripped).exe was not started: it isn''t the file the FoxOS list names* | Install the NVIDIA driver from nvidia.com -> https://www.nvidia.com/' -and -not (Test-Path -LiteralPath "$script:WorkRoot\Downloads\NVIDIA\NVIDIA_621.35_(stripped).exe"))
$script:Content = 'the real driver'
Is 'saved choices with a file nobody knows: not even downloaded' (Setup @{ DriveFileId = 'evil'; DriveFileName = 'NVIDIA 999.99.exe' }) " | Failed NVIDIA driver (NVIDIA 999.99): it was not downloaded: it isn't one of the FoxOS drivers this app knows | Install the NVIDIA driver -> "
$script:Content = 'evil'; Ok 'saved choices with a known name and another file: not started' ((Setup @{ DriveFileId = 'evil' }) -like 'download evil | Failed *was not started*'); $script:Content = 'the real driver'
Is 'nothing picked: the newest known one, although there is a newer unknown one' (Setup @{ DriveFileId = ''; DriveFileName = '' }) 'download d1, START 621.35 on PCI\VEN_10DE&DEV_2786 |  | '

# Nothing in the folder that is known: the customer is told why the folder opens, and it isn't Google's fault.
$opens = ${function:Open-Url}; $waits = ${function:Show-WaitWindow}
function Open-Url { param($Url) $script:Steps += 'folder' }
function Show-WaitWindow { param($Title, $Text, $Ok, $Skip, $Minutes) $script:Text = $Text; return $false }
$keep = $known; $known = @(); $r = Setup @{ DriveFileId = ''; DriveFileName = '' }; $known = $keep
Ok 'only unknown drivers in the folder' ($r -like "folder | Manual NVIDIA driver (Google Drive): left for later: The FoxOS driver for your card (625.10) isn't on the list of checked ones yet | *" -and $script:Text -notmatch 'download limit' -and $script:Text -match 'Download the newest driver that supports your card there\.')

Set-Item function:Open-Url $opens; Set-Item function:Show-WaitWindow $waits

# ---------------- the tools next to the driver: NVCleanstall, the Control Panel's package, Profile Inspector
$before = @{}; foreach ($f in 'Find-NVCleanstall', 'Find-DesktopFile', 'Get-FileSigner', 'Test-NvidiaDriver', 'Install-WingetPackage', 'Test-AppxIdentity', 'Invoke-Program', 'Get-DesktopFileToRun', 'Open-Url', 'Show-WaitWindow') { $before[$f] = (Get-Item "function:$f").ScriptBlock }
$script:Signed = 'TechPowerUp LLC'; $account = ${function:Test-AlwaysAdmin}; function Test-AlwaysAdmin { return $true }   # as on FoxOS (a normal account: Traps.Tests.ps1)
function Find-DesktopFile { param($Folder, $Filter) return $script:OnDesktop }
function Get-FileSigner { param($Path) return [pscustomobject]@{ Valid = [bool]$script:Signed; By = $script:Signed; Status = '' } }
$script:OnDesktop = "$script:Tmp\x"; Is 'NVCleanstall on the Desktop, signed by its maker' (Find-NVCleanstall -Signer '^TechPowerUp') "$script:Tmp\x"
$script:Signed = 'Somebody'; $r = Find-NVCleanstall -Signer '^TechPowerUp' 6>$null; Ok '... by somebody else: not used' ($r -ne "$script:Tmp\x"); Set-Item function:Test-AlwaysAdmin $account
function Test-NvidiaDriver { return $true }
function Get-AppxPackage { param($Name, $ErrorAction) }
function Add-AppxPackage { param($Path, $ErrorAction) $script:Steps += 'ADD' }
function Install-WingetPackage { param($Id, $Source, $Name) $script:Steps += "store $Name"; return $true }
function Get-Service { param($Name, $ErrorAction) }
function Test-AppxIdentity { param($Path, $Name, $Publisher) $script:Steps += "is it $Name from $Publisher"; return $script:Real }
function Invoke-Program { param($FilePath, $Arguments, $TimeoutMinutes) $script:Steps += "START $(Split-Path $FilePath -Leaf)"; return 0 }
$settings.Nvidia | Add-Member NoteProperty ControlPanelPublisher 'CN=1'; $settings.Nvidia | Add-Member NoteProperty ControlPanelFolder 'x'; $settings.Nvidia | Add-Member NoteProperty ControlPanelFilter '*'; $settings.Nvidia | Add-Member NoteProperty ProfileInspector 'npi.exe'; $settings.Nvidia | Add-Member NoteProperty ProfileFile 'main.nip'; $settings.Nvidia | Add-Member NoteProperty ProfileInspectorFiles @('npi.exe.config')
$script:Real = $true; Is 'the Control Panel''s package from the Desktop' ((Setup @{ DriverMethod = 'Skip'; ControlPanel = $true }) -split ' \| ')[0] 'is it NVIDIACorp.NVIDIAControlPanel from CN=1, ADD'
$script:Real = $false; Is '... not the real one: from the Store instead' ((Setup @{ DriverMethod = 'Skip'; ControlPanel = $true }) -split ' \| ')[0] 'is it NVIDIACorp.NVIDIAControlPanel from CN=1, store NVIDIA Control Panel'
$winget = ${function:Install-WingetPackage}; $problem = ${function:Get-StoreProblem}; $storeApps = ${function:Get-StoreApps}
function Install-WingetPackage { param($Id, $Source, $Name) Add-Result -Task $Name -Status Failed -Detail 'x'; return $false }
function Get-StoreProblem { return '' }
[void](Setup @{ DriverMethod = 'Skip'; ControlPanel = $true }); Is '... that fails too: a step with the link' "$($script:Manual[0].Title) [$($script:Manual[0].Note)]" 'Install the NVIDIA Control Panel from the Microsoft Store []'
function Get-StoreProblem { return 'the Windows service X is switched off' }
[void](Setup @{ DriverMethod = 'Skip'; ControlPanel = $true }); Is '... because the Store is switched off: the step says so' $script:Manual[0].Note "it can't install anything yet: the Windows service X is switched off"
Set-Item function:Install-WingetPackage $winget; Set-Item function:Get-StoreProblem $problem
function Get-StoreApps { param($Name) if ($Name -eq 'NVIDIACorp.NVIDIAControlPanel') { $Name } }
Ok 'the Control Panel is there already' ((Setup @{ DriverMethod = 'Skip'; ControlPanel = $true }) -like '*Skipped NVIDIA Control Panel: already installed*'); Set-Item function:Get-StoreApps $storeApps
$script:DesktopDir = $script:Tmp; Set-Content -LiteralPath "$script:Tmp\npi.exe", "$script:Tmp\main.nip" -Value 'x'
function Get-DesktopFileToRun { param($Path, $With) if ($script:Strange) { throw 'nobody knows npi.exe' }; return "C:\checked\$(Split-Path $Path -Leaf)" }
Is 'Profile Inspector: the checked copy' (Setup @{ DriverMethod = 'Skip'; Profile = $true }) 'START npi.exe | OK NVIDIA profile import: main.nip | '
$script:Strange = $true; Is '... one nobody knows is not started' (Setup @{ DriverMethod = 'Skip'; Profile = $true }) " | Failed NVIDIA profile import: nobody knows npi.exe | Import main.nip with NVIDIA Profile Inspector yourself, if you know where it is from -> $script:Tmp"
# No driver, and nothing whose installer could still be open: nobody is asked to finish it.
function Test-NvidiaDriver { return $false }; function Find-NVCleanstall { param($Signer) }; function Install-WingetPackage { param($Id, $Source, $Name) return $false }; function Show-WaitWindow { param($Title, $Text, $Ok, $Skip, $Minutes) $script:Steps += 'ASKED'; return $false }
Ok 'NVCleanstall can''t be installed: no window that waits' ((Setup @{ DriverMethod = 'NVCleanstall'; Profile = $true }) -notlike '*ASKED*')
foreach ($f in $before.Keys) { Set-Item "function:$f" $before[$f] }
foreach ($f in 'Get-AppxPackage', 'Add-AppxPackage', 'Get-Service') { Remove-Item "function:$f" }

# ---------------- NVIDIA's own driver from saved choices
function Assert-FileSignedBy { param($Path, $Signer) $script:Steps += "signer $Signer" }
$old = @{ DriverMethod = 'Official'; OfficialVersion = '580.01'; OfficialUrl = 'https://us.download.nvidia.com/old.exe' }
Is 'NVIDIA has a newer one by now: that one' (Setup $old $ended) 'download https://us.download.nvidia.com/x.exe, signer ^NVIDIA Corporation, START 582.78 on PCI\VEN_10DE&DEV_2786 |  | '
Is 'NVIDIA does not answer: the saved one, from NVIDIA and signed by it' (Setup $old) 'download https://us.download.nvidia.com/old.exe, signer ^NVIDIA Corporation, START 580.01 on PCI\VEN_10DE&DEV_2786 |  | '
$old.OfficialUrl = 'https://nvidia.com.evil.test/x.exe'; Is 'an address that is not NVIDIA''s' (Setup $old) " | Failed NVIDIA driver 580.01 (from nvidia.com): the address isn't one of NVIDIA's: https://nvidia.com.evil.test/x.exe | Install the NVIDIA driver 580.01 -> https://www.nvidia.com/"
Set-Item function:Get-KnownNvidiaDrivers $realKnown; Remove-Item function:Install-NvidiaPackage

# ---------------- Google Drive refuses the download, and the customer clicks "Later"
function Get-KnownNvidiaDrivers { param($Url) return @([pscustomobject]@{ Name = '621.35 Game Ready.exe'; Id = 'x'; Sha256 = $sha }) }
$opt = [pscustomobject]@{ DriverMethod = 'Drive'; DriveFileId = 'x'; DriveFileName = '621.35 Game Ready.exe'; App = $false; ControlPanel = $false; Profile = $false }
function Save-GoogleDriveFile { throw 'its download limit is used up' }
function Open-Url { param($Url) $script:Opened = $Url }
function Test-Internet { return $script:Online }
$script:Online = $true
function Show-WaitWindow { param($Title, $Text, $Ok, $Skip, $Minutes) $script:Asked += $Text; $script:Now = $script:AfterWait; return $script:Clicked }
function Refused { param($Before, $After, $Clicked) Clear-Results; $script:Asked = @(); $script:Opened = ''; $script:Now = $Before; $script:AfterWait = $After; $script:Clicked = $Clicked; Invoke-NvidiaSetup -Options $opt -Settings $settings -Hw $hw 6>$null; return "$(Get-ResultText) [$(@($script:Manual | ForEach-Object Title) -join ', ')]" }
Is 'later' (Refused '' '' $false) "Manual NVIDIA driver (Google Drive): left for later: Google Drive didn't hand it out automatically [Install the NVIDIA driver from the FoxOS Google Drive folder]"
Is 'later, older driver there' (Refused '610.10' '610.10' $false) "Manual NVIDIA driver (Google Drive): left for later: Google Drive didn't hand it out automatically [Install the NVIDIA driver from the FoxOS Google Drive folder]"
Is 'installed by hand' (Refused '' '621.35' $true) 'OK NVIDIA driver (Google Drive): driver 621.35 is installed []'
Is 'installed by hand, but "Later" clicked' (Refused '' '621.35' $false) 'OK NVIDIA driver (Google Drive): driver 621.35 is installed []'
Is 'installed by hand: another one than was picked' (Refused '580.00' '570.00' $true) 'Manual NVIDIA driver (Google Drive): the card uses 570.00 now, not the 621.35 that was picked (before: 580.00) [Install the NVIDIA driver 621.35]'
Is '... also when it is newer than before' (Refused '580.00' '617.42' $true) 'Manual NVIDIA driver (Google Drive): the card uses 617.42 now, not the 621.35 that was picked (before: 580.00) [Install the NVIDIA driver 621.35]'
Is '"It is installed" clicked, but nothing has changed' (Refused '580.00' '580.00' $true) 'Manual NVIDIA driver (Google Drive): the card still uses 580.00 - 621.35 was not installed [Install the NVIDIA driver 621.35]'
Is 'the picked one was there already' (Refused '621.35' '621.35' $true) 'OK NVIDIA driver (Google Drive): driver 621.35 is installed []'
Ok 'the folder was opened' ($script:Opened -eq 'https://drive.google.com/drive/folders/abc')
Ok 'the window names the file that was picked for this card' ($script:Asked[0] -like '*1. Download "621.35 Game Ready.exe" there*')
$opt.ControlPanel = $true; $opt.Profile = $true
Is '"later" is not followed by the next question' "$(Refused '' '' $false) $($script:Asked.Count) window" "Skipped NVIDIA Control Panel / profile: no NVIDIA driver installed - open FoxOS Post-Install again once there is one [Install the NVIDIA driver from the FoxOS Google Drive folder] 1 window"
$script:Online = $false
Is 'no internet: no window, no folder' "$(Refused '' '' $false) $($script:Asked.Count) window $($script:Opened)" 'Skipped NVIDIA Control Panel / profile: no NVIDIA driver installed - open FoxOS Post-Install again once there is one [Install the NVIDIA driver] 0 window '
Is '... and says so' "$($script:Results[0].Status): $($script:Results[0].Detail)" 'Manual: there is no internet connection'

# ---------------- two cards: the driver of the one that is meant
Set-Item function:Get-NvidiaDriverVersion $realVersion
function Get-CimInstance { param($ClassName, $Filter, $ErrorAction) return @('PCI\VEN_8086&DEV_A780\3', (& $card '1B80'), (& $card '2786')) | ForEach-Object { [pscustomobject]@{ PNPDeviceID = $_ } } }
function Get-DeviceDriver { param($PnpId) $v = switch -Regex ($PnpId) { 'DEV_1B80' { '32.0.15.8278' } 'DEV_2786' { '32.0.16.2135' } default { return $null } }; return [pscustomobject]@{ DriverProviderName = 'NVIDIA'; DriverVersion = $v } }
Is 'the newer card, the older card, any card' "$(Get-NvidiaDriverVersion -PnpId (& $card '2786')) $(Get-NvidiaDriverVersion -PnpId (& $card '1B80')) $(Get-NvidiaDriverVersion)" '621.35 582.78 582.78'
Is 'a card that is not there' (Get-NvidiaDriverVersion -PnpId (& $card '9999')) ''
Is 'the driver is meant for the newer card' (Get-NvidiaCardId -Hw ([pscustomobject]@{ Gpus = @([pscustomobject]@{ Vendor = 'NVIDIA'; PnpId = (& $card '1B80') }, [pscustomobject]@{ Vendor = 'NVIDIA'; PnpId = (& $card '2786') }) })) (& $card '2786')
Remove-Item function:Get-CimInstance

# ---------------- version numbers
foreach ($c in @('32.0.15.8278', '582.78'), @('32.0.16.2135', '621.35'), @('31.0.15.5222', '552.22'), @('1.2', '')) { Is "Windows' $($c[0])" (ConvertTo-NvidiaVersion $c[0]) $c[1] }

Complete-Tests
