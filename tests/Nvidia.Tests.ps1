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
function Closed { param($Before, $After, $Wanted, [switch]$StillOpen) Clear-Results; $script:Now = $After; Add-NvidiaDriverResult -Task 'NVIDIA driver' -Before $Before -Wanted $Wanted -Url 'https://x' -Closed:(-not $StillOpen) 6>$null; return "$(Get-ResultText) [$($script:Manual.Count) step]" }
Is 'installed on a new PC' (Closed '' '621.35' '621.35') 'OK NVIDIA driver: driver 621.35 is installed [0 step]'
Is 'cancelled on a new PC' (Closed '' '' '621.35') 'Failed NVIDIA driver: no NVIDIA driver is installed: the installer was closed too early, or it needs a restart [1 step]'
Is 'cancelled, older driver there' (Closed '596.36' '596.36' '621.35') 'Manual NVIDIA driver: the card still uses 596.36 - 621.35 was not installed [1 step]'
Is 'same version installed again' (Closed '621.35' '621.35' '621.35') 'OK NVIDIA driver: driver 621.35 is installed [0 step]'
Is 'NVCleanstall closed without doing anything' (Closed '596.36' '596.36' '') 'Skipped NVIDIA driver: closed - the card still uses driver 596.36 [0 step]'
Is 'NVCleanstall installed a newer one' (Closed '596.36' '621.47' '') 'OK NVIDIA driver: driver 621.47 is installed [0 step]'
Is 'installer still open' (Closed '' '' '621.35' -StillOpen) 'Manual NVIDIA driver: its installer is still open - finish it [0 step]'

# ---------------- version numbers
foreach ($c in @('32.0.15.8278', '582.78'), @('32.0.16.2135', '621.35'), @('31.0.15.5222', '552.22'), @('1.2', '')) { Is "Windows' $($c[0])" (ConvertTo-NvidiaVersion $c[0]) $c[1] }

Complete-Tests
