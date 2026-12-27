# The nine faults an independent review found in 1.4.0 on 2026-12-27, with its own script: each of them has to stay fixed. (Only its
# header has changed. The other tests look at the same places in more detail.)
param([string]$AppDir)
$ErrorActionPreference = 'Stop'
if (-not $AppDir) { $AppDir = Join-Path (Split-Path $PSScriptRoot -Parent) 'PostInstall' }
if ($PSVersionTable.PSVersion.Major -ne 5) { throw 'Use Windows PowerShell 5.1 to match the app launcher.' }
$AppDir = (Resolve-Path -LiteralPath $AppDir).Path
$settings = Get-Content -LiteralPath (Join-Path $AppDir 'config\settings.json') -Encoding UTF8 -Raw | ConvertFrom-Json
foreach ($lib in 'Common','Hardware','Drivers','Tasks') { . (Join-Path $AppDir "lib\$lib.ps1") }
$script:passedCount = 0
$script:failedCount = 0
function Check-ReviewCase {
    param([string]$Name, [bool]$Pass, [string]$Observed)
    if ($Pass) { $script:passedCount++ }
    else { $script:failedCount++; Write-Output "FAIL $Name  [$Observed]" }
}

# No real installers, startup changes, registry writes, downloads or archive operations.
function Write-Log {}
function Start-Process { throw 'Unexpected process launch' }
function Start-Sleep {}
function Get-InstalledProgramVersion { return '' }
function Read-HwIdCache { return @{} }
function Invoke-Program { return $script:fakeExit }
function Get-WebJson { throw 'Unexpected web request' }
function Save-WebFile { throw 'Unexpected download' }
function Expand-DriverArchive { return (Join-Path $AppDir 'config') }
function Expand-SelfExtractingExe { throw 'Unexpected archive operation' }
function Get-WingetPath { return $null }
function Add-AppxPackage { $script:registrations++ }
function Disable-ScheduledTask { param($TaskName) $script:disabledTasks += $TaskName }
function New-ItemProperty { throw 'Unexpected registry write' }
function Get-AutostartTitle { param($Entry) return $Entry.Name }

# This directory contains JSON, with no setup program or INF.
$plan = Get-DriverInstallPlan -File 'fixture.zip' -Category 'Other'
Check-ReviewCase 'No installer in the folder must produce no launch plan' ($plan.Kind -eq 'None') "$($plan.Kind) $([IO.Path]::GetFileName($plan.Path))"

$script:registrations = 0
$script:IsDryRun = $true
[void](Initialize-Winget)
Check-ReviewCase 'Dry run must leave an unregistered App Installer alone' ($script:registrations -eq 0) "$script:registrations registration call(s)"
$script:IsDryRun = $false

$id = 'HID\VID_046D&PID_1234'
$cat = Get-DeviceDriverCategory -Name 'Wireless Mouse' -Ids @($id,'HID_DEVICE_SYSTEM_MOUSE')
$offer = Get-DriverOffer @{Device=@{PnpId=$id; Category=$cat; State='Vendor'; DriverVersion='1.0'}; Item=@{Category=$cat; Source='catalog'}; Ver='2.0'; Exact=$true}
Check-ReviewCase 'Wireless HID mouse stays out of Wi-Fi updates' ($cat -ne 'WLAN' -and -not $offer.Tick) "$cat, checked=$($offer.Tick)"

$working = [pscustomobject]@{PnpId='PCI\VEN_8086&DEV_0001\A'; Ids=@('PCI\VEN_8086&DEV_0001'); Name='Working NVMe'; Category='Storage'; State='Vendor'; DriverVersion='1.0'; DriverProvider='Example'}
$missing = [pscustomobject]@{PnpId='PCI\VEN_8086&DEV_0002\B'; Ids=@('PCI\VEN_8086&DEV_0002'); Name='Missing RAID'; Category='Storage'; State='Missing'; DriverVersion=''; DriverProvider=''}
foreach ($both in $false,$true) {
    $item = New-DriverItem -Title 'Synthetic controller' -Category 'Storage' -Version '2.0' -Source 'catalog' -Url 'https://example.invalid/driver.cab'
    $item.HardwareIds = @($working.Ids[0], $missing.Ids[0])
    $hw = [pscustomobject]@{CpuVendor='Unknown'; Devices=@($working; if ($both) { $missing })}
    $chosen = @(Select-MatchingDrivers -Items @($item) -Hw $hw)
    $auto = @($chosen | Where-Object { $_.Recommended -and $_.Targets.PnpId -contains $working.PnpId })
    Check-ReviewCase "Working storage controller stays opt-in, second missing controller=$both" ($auto.Count -eq 0) "preselected packages touching working storage=$($auto.Count)"
}

function Get-DeviceDriverVersion { param($PnpId) if ($PnpId -eq 'A') { return '1.0' } return '' }
$targets = @(@{Name='A'; PnpId='A'; Version='2.0'; State='Vendor'}, @{Name='B'; PnpId='B'; Version=''; State='Missing'})
$check = Get-DriverInstallCheck -Item @{Version='3.0'; Targets=$targets}
Check-ReviewCase 'One downgrade and one missing device cannot be a success' ($check.Status -ne 'OK') "$($check.Status) $($check.Detail)"

function Get-NvidiaDriverVersion { return $script:fakeVersion }
foreach ($script:fakeVersion in '580.00','570.00','591.00') {
    $script:Results.Clear()
    Add-NvidiaDriverResult -Task 'NVIDIA' -Before '580.00' -Wanted '591.00' -Closed
    $status = $script:Results[0].Status
    Check-ReviewCase "NVIDIA 580.00 to 591.00, observed $script:fakeVersion" (($status -eq 'OK') -eq ($script:fakeVersion -eq '591.00')) $status
}

# A device ID in an unused string is not a supported model.
$reviewRoot = Join-Path ([IO.Path]::GetTempPath()) ('FoxOS-Review-' + [guid]::NewGuid().ToString('N'))
[void][IO.Directory]::CreateDirectory($reviewRoot)
$infPath = Join-Path $reviewRoot 'fixture.inf'
$promptPath = Join-Path $reviewRoot 'prompt.bat'
try {
    $model = 'PCI\VEN_1657&DEV_0014'
    $unused = 'PCI\VEN_1657&DEV_0099'
    $lines = @('[Version]', 'Signature="$Windows NT$"', 'Class=System', '[Manufacturer]',
        '%Maker%=Models,NTamd64', '[Models.NTamd64]', ('%Card%=Install,' + $model))
    $lines += @('[Install]', '[Strings]', 'Maker="Example"', 'Card="Example card"', ('Unused="' + $unused + '"'))
    [IO.File]::WriteAllLines($infPath, [string[]]$lines, [Text.Encoding]::ASCII)
    $devices = @([pscustomobject]@{Name='Model'; Ids=@($model)}, [pscustomobject]@{Name='Unused'; Ids=@($unused)})
    $rejected = @(Get-UnlistedTargets -Folders @($reviewRoot) -Targets $devices | ForEach-Object Name)
    $scanned = Get-InfHardwareIds -Text ([IO.File]::ReadAllText($infPath))
    Check-ReviewCase 'Actual model is matched in both scans' ($scanned -contains $model -and $rejected -notcontains 'Model') "IDs=$($scanned -join ', ')"
    Check-ReviewCase 'Unused string is ignored by both scans' ($scanned -notcontains $unused -and $rejected -contains 'Unused') "IDs=$($scanned -join ', '), rejected=$($rejected -join ', ')"

    # Invoke-Program is mocked above. No batch file is launched.
    [IO.File]::WriteAllText($promptPath, '@exit /b 3', [Text.Encoding]::ASCII)
    $script:fakeExit = 3
    $answered = Invoke-DesktopScript -Path $promptPath -Answer 'N'
    Check-ReviewCase 'A nonzero exit from a prompted script needs verification' ($answered -ne $true) "exit 3 returned $answered"
} finally {
    [IO.File]::Delete($infPath)
    [IO.File]::Delete($promptPath)
    [IO.Directory]::Delete($reviewRoot, $false)
}

function Get-AutostartEntries {
    foreach ($name in 'Steam','NightlyBackupAgent') {
        [pscustomobject]@{Name=$name; Command="C:\Example\$name.exe"; Id="task|\$name"; Value="\$name"; Switch='task'; Off=$false}
    }
}
$script:disabledTasks = @()
Disable-NewAutostarts -Before @('task|\Existing') -Keep $settings.AutostartKeep
Check-ReviewCase 'Without evidence of ownership, leave unrelated startup tasks enabled' ($script:disabledTasks -notcontains 'NightlyBackupAgent') "would disable $($script:disabledTasks -join ', ')"
Write-Output "$script:passedCount ok, $script:failedCount failed"
exit [int]($script:failedCount -gt 0)
