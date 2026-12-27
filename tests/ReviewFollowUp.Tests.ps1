# What the second look at the review's findings found, with its own script: other forms of three of them (which devices a package may change,
# a result for every device, NVIDIA's version after an installation by hand). (Only its header has changed. The other tests look at
# the same places in more detail.)
param([string]$AppDir)
$ErrorActionPreference = 'Stop'
if (-not $AppDir) { $AppDir = Join-Path (Split-Path $PSScriptRoot -Parent) 'PostInstall' }
foreach ($lib in 'Common','Hardware','Drivers','Tasks') { . (Join-Path $AppDir "lib\$lib.ps1") }
function Write-Log {}
function Start-Process { throw 'Unexpected launch' }
function Invoke-Program { throw 'Unexpected launch' }
function Save-WebFile { throw 'Unexpected download' }
function Get-WebJson { throw 'Unexpected lookup' }
function Read-HwIdCache { return @{} }
function Start-Sleep {}
$script:fail = 0
$script:pass = 0
function Assert-Case {
    param($Name, $Success, $Actual)
    if ($Success) { $script:pass++; "PASS $Name | $Actual" }
    else { $script:fail++; "FAIL $Name | $Actual" }
}

# A3. Keep device IDs constant while changing the package label.
$work = [pscustomobject]@{Name='Working NVMe'; PnpId='PCI\VEN_8086&DEV_0001\A'; Ids=@('PCI\VEN_8086&DEV_0001'); State='Vendor'; DriverVersion='2.0'; DriverProvider='Intel'; Category='Storage'}
$need = [pscustomobject]@{Name='Missing controller'; PnpId='PCI\VEN_8086&DEV_0002\B'; Ids=@('PCI\VEN_8086&DEV_0002'); State='Missing'; DriverVersion=''; DriverProvider=''; Category='Chipset'}
$hw = [pscustomobject]@{Devices=@($need,$work); CpuVendor='Intel'}
foreach ($cat in 'Storage','Chipset') {
    $p = New-DriverItem -Title 'Combined' -Source 'catalog' -Url 'https://example.invalid/mock.cab' -Version '3.0' -Category $cat
    $p.HardwareIds = @($need.Ids[0],$work.Ids[0])
    $chosen = @(Select-MatchingDrivers -Items @($p) -Hw $hw)
    $auto = @($chosen | Where-Object { $_.Recommended -and $_.Targets.PnpId -contains $work.PnpId })
    Assert-Case "A3 package category $cat" ($auto.Count -eq 0) "checked=$($chosen.Recommended), affected=$($chosen.Targets.Name -join ', ')"
}

# A5. Give the device verifier a different result per device.
function Get-DeviceDriverVersion { param($PnpId) return $script:versions[$PnpId] }
function Get-DeviceProblem { param($PnpId) return $script:problems[$PnpId] }
$targets = @(foreach ($name in 'A','B') { [pscustomobject]@{Name=$name; PnpId=$name; Version='2.0'; Wanted='3.0'; State='Vendor'} })
function Test-Outcome {
    param($Name, $Versions, $Problems, $ExpectOK)
    $script:versions = $Versions
    $script:problems = $Problems
    $script:RebootNeeded = $false
    $r = Get-DriverInstallCheck -Item @{Version='3.0'; Targets=$targets}
    Assert-Case "A5 $Name" (($r.Status -eq 'OK') -eq $ExpectOK) "$($r.Status), $($r.Detail), unresolved=$(@($r.Left).Count)"
}
Test-Outcome 'both correct' @{A='3.0'; B='3.0'} @{A=0; B=0} $true
Test-Outcome 'B has the wrong version' @{A='3.0'; B='2.5'} @{A=0; B=0} $false
Test-Outcome 'B reports error 43' @{A='3.0'; B='3.0'} @{A=0; B=43} $false
Test-Outcome 'A needs restart, B missing' @{A='3.0'; B=''} @{A=14; B=28} $false

# A6. Simulate a failed automatic download, then a manual installation.
$script:WorkRoot = 'C:\Mock'
function Get-KnownNvidiaDrivers { return @([pscustomobject]@{Id='d1'; Name='591.00 Game Ready.exe'; Sha256=('ab' * 32)}) }
function Save-GoogleDriveFile { throw 'Simulated download limit' }
function Open-Url {}
function Test-Internet { return $true }
function Get-NvidiaDriverVersion { param($PnpId) return $script:current }
function Show-WaitWindow { $script:current=$script:after; return $true }
$opt = @{DriverMethod='Drive'; DriveFileId='d1'; DriveFileName='591.00 Game Ready.exe'}
$cfg = @{Nvidia=@{DriveFolderId='mock'}}
$pc = @{Gpus=@([pscustomobject]@{Vendor='NVIDIA'; PnpId='PCI\VEN_10DE&DEV_2786\1'})}
foreach ($script:after in '591.00','570.00') {
    $script:Results.Clear()
    $script:Manual.Clear()
    $script:current='580.00'
    Invoke-NvidiaSetup -Options $opt -Settings $cfg -Hw $pc
    $outcome = $script:Results[0]
    Assert-Case "A6 manual fallback to $script:after" (($outcome.Status -eq 'OK') -eq ($script:after -eq '591.00')) "$($outcome.Status), $($outcome.Detail)"
}
"$script:pass ok, $script:fail failed"
exit [int]($script:fail -gt 0)
