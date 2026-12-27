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
$script:Now = ''
function Get-NvidiaDriverVersion { return $script:Now }
function Test-NvidiaDriver { return [bool]$script:Now }   # not whether this PC has one
function Closed { param($Before, $After, $Wanted, [switch]$StillOpen) Clear-Results; $script:Now = $After; Add-NvidiaDriverResult -Task 'NVIDIA driver' -Before $Before -Wanted $Wanted -Url 'https://x' -Closed:(-not $StillOpen) 6>$null; return "$(Get-ResultText) [$($script:Manual.Count) step]" }
Is 'installed on a new PC' (Closed '' '621.35' '621.35') 'OK NVIDIA driver: driver 621.35 is installed [0 step]'
Is 'cancelled on a new PC' (Closed '' '' '621.35') 'Failed NVIDIA driver: no NVIDIA driver is installed: the installer was closed too early, or it needs a restart [1 step]'
Is 'cancelled, older driver there' (Closed '596.36' '596.36' '621.35') 'Manual NVIDIA driver: the card still uses 596.36 - 621.35 was not installed [1 step]'
Is 'same version installed again' (Closed '621.35' '621.35' '621.35') 'OK NVIDIA driver: driver 621.35 is installed [0 step]'
Is 'NVCleanstall closed without doing anything' (Closed '596.36' '596.36' '') 'Skipped NVIDIA driver: closed - the card still uses driver 596.36 [0 step]'
Is 'NVCleanstall installed a newer one' (Closed '596.36' '621.47' '') 'OK NVIDIA driver: driver 621.47 is installed [0 step]'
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

# ---------------- Google Drive refuses the download, and the customer clicks "Later"
$hw = [pscustomobject]@{ Gpus = @([pscustomobject]@{ Vendor = 'NVIDIA'; PnpId = (& $card '2786') }) }
$settings = [pscustomobject]@{ Nvidia = [pscustomobject]@{ DriveFolderId = 'abc'; DriverPageUrl = 'https://www.nvidia.com/' } }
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
Ok 'the folder was opened' ($script:Opened -eq 'https://drive.google.com/drive/folders/abc')
Ok 'the window names the file that was picked for this card' ($script:Asked[0] -like '*1. Download "621.35 Game Ready.exe" there*')
$opt.ControlPanel = $true; $opt.Profile = $true
Is '"later" is not followed by the next question' "$(Refused '' '' $false) $($script:Asked.Count) window" "Skipped NVIDIA Control Panel / profile: no NVIDIA driver installed - open FoxOS Post-Install again once there is one [Install the NVIDIA driver from the FoxOS Google Drive folder] 1 window"
$script:Online = $false
Is 'no internet: no window, no folder' "$(Refused '' '' $false) $($script:Asked.Count) window $($script:Opened)" 'Skipped NVIDIA Control Panel / profile: no NVIDIA driver installed - open FoxOS Post-Install again once there is one [Install the NVIDIA driver] 0 window '
Is '... and says so' "$($script:Results[0].Status): $($script:Results[0].Detail)" 'Manual: there is no internet connection'

# ---------------- version numbers
foreach ($c in @('32.0.15.8278', '582.78'), @('32.0.16.2135', '621.35'), @('31.0.15.5222', '552.22'), @('1.2', '')) { Is "Windows' $($c[0])" (ConvertTo-NvidiaVersion $c[0]) $c[1] }

Complete-Tests
