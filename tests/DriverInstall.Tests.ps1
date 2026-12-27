# What a driver package may change, which installer of it is started, and an honest result for every device. With made-up devices and
# packages; nothing is installed.
. "$PSScriptRoot\lib\TestHelpers.ps1" -Name 'driverinstall'
$W = $script:Tmp
function Device { param($Id, $Name, $State = 'Vendor', $Version = '1.0', $Category = 'Storage', $Extra = @()) return [pscustomobject]@{ PnpId = "PCI\VEN_8086&DEV_$Id\1"; Ids = @("PCI\VEN_8086&DEV_$Id") + $Extra; Name = $Name; Category = $Category; Vendor = 'Intel'; State = $State; DriverVersion = $(if ($State -eq 'Missing') { '' } else { $Version }); DriverProvider = 'Intel'; DriverDate = $null; ErrorCode = 0; InfName = 'oem1.inf' } }
function Package { param($Title, [string[]]$Devs, $Version = '2.0', $Category = 'Storage') $i = New-DriverItem -Title $Title -Version $Version -Url "https://x/$Title.cab" -Source 'catalog' -Category $Category; $i.HardwareIds = @($Devs | ForEach-Object { "PCI\VEN_8086&DEV_$_" }); return $i }
function Match { param($Items, $Devs, [string[]]$Only) $s = [pscustomobject]@{ Uncovered = @(); UpToDate = @(); Unchecked = @(); NotNeeded = @{} }; $script:St = $s; $o = @{}; if ($Only) { $o.Only = $Only }; $r = @(Select-MatchingDrivers -Items @($Items) -Hw ([pscustomobject]@{ CpuVendor = 'Other'; HasNvidia = $false; HasAmdGpu = $false; Devices = @($Devs) }) -Status $s @o 6>$null); return (@($r | ForEach-Object { "$(if ($_.Recommended) { '[x]' } else { '[ ]' }) $($_.Title): $($_.Reason)" }) -join ' | ') }

# ---------------- a package is only ticked when it changes nothing nobody asked about
$nvme = Device '0001' 'Working NVMe'; $raid = Device '0002' 'New RAID' 'Missing'; $lan = Device '0003' 'Network card' 'Vendor' '1.0' 'LAN'; $plain = Device '0004' 'Disk controller' 'Generic' '10.0'
Is 'a working storage controller alone' (Match (Package 'RAID' '0001', '0002') $nvme) '[ ] RAID: Working NVMe - update 1.0 -> 2.0'
Is 'a missing one alone' (Match (Package 'RAID' '0001', '0002') $raid) '[x] RAID: New RAID - no driver'
Is 'both in one package: not ticked, and it says why' (Match (Package 'RAID' '0001', '0002') @($nvme, $raid)) '[ ] RAID: Also changes Working NVMe (now 1.0)! New RAID (+1 more) - no driver'
Is 'one that Windows runs with its own driver: the same' (Match (Package 'RAID' '0002', '0004') @($raid, $plain)) '[ ] RAID: Also changes Disk controller (now 10.0)! New RAID - no driver'
Is 'the working one has this version already' (Match (Package 'RAID' '0001', '0002') @((Device '0001' 'Working NVMe' 'Vendor' '2.0'), $raid)) '[x] RAID: New RAID - no driver'
Is 'its driver comes from a newer package: still not ticked' (Match @((Package 'RAID' '0001', '0002'), (Package 'NVMe' '0001' '3.0')) @($nvme, $raid)) '[ ] RAID: Also changes Working NVMe (now 1.0)! New RAID - no driver | [ ] NVMe: Working NVMe - update 1.0 -> 3.0'
Ok 'two network cards: both are updated without asking anyway' ((Match (Package 'LAN' '0003', '0005' '2.0' 'LAN') @($lan, (Device '0005' 'Other card' 'Vendor' '1.5' 'LAN'))) -match '^\[x\] LAN: (Network|Other) card \(\+1 more\) - update 1\.[05] -> 2\.0$')
$s1 = Device '0011' 'Sound A' 'Generic' '10.0' 'Audio'; $s2 = Device '0012' 'Sound B' 'Generic' '10.0' 'Audio'; $r = Match (Package 'Sound' '0011', '0012' '2.0' 'Audio') @($s1, $s2)
Ok 'two sound devices the same driver is offered for: neither is "also changed"' ($r -like '`[ `] Sound: Sound * (+1 more) - *' -and $r -notlike '*Also changes*')
Is '... next to a missing one it is' (Match (Package 'Sound' '0011', '0013' '2.0' 'Audio') @($s1, (Device '0013' 'New sound' 'Missing' '' 'Audio'))) "[ ] Sound: Also changes Sound A (now 10.0)! New sound (+1 more) - no driver"
[void](Match (Package 'LAN' '0003' '1.0' 'LAN') $lan); Is 'a package this PC does not need any more is remembered' $script:St.NotNeeded['https://x/LAN.cab'] 'Network card already has version 1.0'

# ---------------- devices that turn up during the run: compared with all the others
$new = Device '0009' 'New component' 'Missing' '' 'LAN'
Is 'only for the new one' (Match (Package 'Part' '0009' '2.0' 'LAN') @($lan, $new) @($new.PnpId)) '[x] Part: New component - no driver'
Is 'would update one that was there before (perhaps left out on purpose)' (Match (Package 'Part' '0009', '0003' '2.0' 'LAN') @($lan, $new) @($new.PnpId)) '[ ] Part: Also changes Network card (now 1.0)! New component - no driver'
Is 'nothing is offered for the old ones themselves' (Match (Package 'LAN' '0003' '2.0' 'LAN') @($lan, $new) @($new.PnpId)) ''
$script:All = @($lan); $script:Rounds = 0
function Invoke-DeviceScan { $script:Rounds++; if ($script:Rounds -eq 1) { $script:All = @($lan, $new) } }
function Get-DeviceInventory { return $script:All }
function Test-CatalogDevice { param($Device) return $true }
function Get-CatalogDriverItems { param($Devices, $Build) $script:LookedUp = @($Devices | ForEach-Object Name) -join ', '; return [pscustomobject]@{ Items = @(Package 'Part' $script:Covers '2.0' 'LAN'); Unchecked = @(); Why = '' } }
$realInstall = ${function:Install-DriverItem}
function Install-DriverItem { param($Item, [switch]$Silent) $script:Installed += $Item.Title }
function Rescan { param([string[]]$Covers) $script:Covers = $Covers; $script:Installed = @(); $script:Rounds = 0; $script:All = @($lan); $script:DeviceNotes = @{}; Install-NewDeviceDrivers -Hw ([pscustomobject]@{ OsBuild = '26300.1'; CpuVendor = 'Other'; HasNvidia = $false; HasAmdGpu = $false; Devices = @($lan) }) -Known @($lan.PnpId) 6>$null; return "looked up $($script:LookedUp); installed $($script:Installed -join ', '); $($script:DeviceNotes[$new.PnpId])" }
Is 'scan: a driver just for the new device is installed' (Rescan '0009') 'looked up New component; installed Part; '
Is 'scan: one that would change another device too is left to the customer' (Rescan '0009', '0003') 'looked up New component; installed ; a driver was found, but it would also change Network card (now 1.0): start FoxOS Post-Install again and tick it on the Drivers tab if you want that'
Set-Item function:Install-DriverItem $realInstall

# ---------------- which installer of a package is started
function New-Folder { param([string[]]$Files) $d = "$W\pkg"; if (Test-Path -LiteralPath $d) { Remove-Item -LiteralPath $d -Recurse -Force }; foreach ($f in $Files) { [void][IO.Directory]::CreateDirectory((Split-Path "$d\$f")); Set-Content -LiteralPath "$d\$f" -Value 'x' }; [void][IO.Directory]::CreateDirectory($d); return $d }
function Expand-DriverArchive { param($Zip) return $script:Folder }
function Plan { param([string[]]$Files, $Category = 'Other') $script:Folder = New-Folder $Files; $p = Get-DriverInstallPlan -File 'C:\x\package.zip' -Category $Category -Silent; return "$($p.Kind) $(if ($p.Path) { $p.Path.Substring($script:Folder.Length + 1) }) [$(if ($p.Kind -eq 'None') { 'why' } else { $p.Args })]" }
Is 'nothing but settings and pictures' (Plan 'apps.json', 'setup.ico', 'readme\install.txt', 'Setup.exe.config') 'None  [why]'
Is 'a setup program' (Plan 'readme.txt', 'Driver\Setup.exe', 'Driver\data\helper.exe') 'Interactive Driver\Setup.exe []'
Is 'an .msi' (Plan 'driver.msi', 'readme.txt') 'Msi driver.msi [/norestart]'
Is 'the one that lies highest up' (Plan 'Setup.exe', 'redist\Install_vcredist.exe', 'redist\x.msi') 'Interactive Setup.exe []'
Is 'Setup.exe before what it uses' (Plan 'Setup.exe', 'driver.msi') 'Interactive Setup.exe []'
Is 'two that could be meant: the customer chooses' (Plan 'SetupWin10.exe', 'SetupWin11.exe') 'Choose  [SetupWin10.exe, SetupWin11.exe]'
Is 'one that is known: silently, and its maker is named' "$(Plan 'a\SetupChipset.exe', 'Setup.exe' 'Chipset') $((Get-DriverInstallPlan -File 'C:\x\package.zip' -Category 'Chipset' -Silent).Signer)" 'Exe a\SetupChipset.exe [-s -norestart] ^Intel'
foreach ($k in $script:KnownInstallers) { Ok "$($k.Pattern) names its maker" ([string]$k.Signer -match '^\^\w') }

# ---------------- before it is started, its signature is looked at; a dry run doesn't even unpack
$script:Run = @()
function Save-WebFile { param($Url, $Destination, $Headers) $script:Run += 'download'; return $Destination }
function Assert-FileSignedBy { param($Path, $Signer, [switch]$Keep) $script:Run += "signer $Signer$(if ($Keep) { ' (kept)' })"; if ($script:NotSigned) { throw "$(Split-Path $Path -Leaf) was not started: it has no digital signature" } }
function Invoke-Program { param($FilePath, $Arguments, $TimeoutMinutes, [switch]$Hidden) $script:Run += "START $(Split-Path $FilePath -Leaf) $Arguments".Trim(); return $script:Code }
function Test-DriverStillNeeded { param($Item) return $true }
function Test-Internet { return $true }
$script:Code = 0
function Install { param($Item, $Files) $script:Run = @(); Clear-Results; $script:DeviceNotes = @{}; if ($Files) { $script:Folder = New-Folder $Files }; Install-DriverItem -Item $Item -Silent 6>$null; return "$($script:Run -join ', ') | $(Get-ResultText) [$(@($script:Manual | ForEach-Object Title) -join ', ')]" }
$zip = New-DriverItem -Title 'Board tool' -Version '1.0' -Url 'https://x/tool.zip' -Source 'asus.com' -Category 'Other'
Is 'signed: started' (Install $zip 'Setup.exe') 'download, signer  (kept), START Setup.exe | OK Driver: Board tool 1.0: installer finished []'
$script:NotSigned = $true; Is 'not signed: not started, and the result says so' (Install $zip 'Setup.exe') 'download, signer  (kept) | Failed Driver: Board tool 1.0: Setup.exe was not started: it has no digital signature []'; $script:NotSigned = $false
Is 'several installers: a step with the folder' (Install $zip 'SetupA.exe', 'SetupB.exe') 'download | Manual Driver: Board tool 1.0: the package has several installers: SetupA.exe, SetupB.exe [Start the right installer for Board tool]'
Ok '... that opens it' ($script:Manual[0].Url -eq $script:Folder)
$amd = New-DriverItem -Title 'AMD Chipset Software 8.11' -Version '8.11' -Url 'https://x/amd_chipset_software_8.11.exe' -Source 'amd.com' -Category 'Chipset'
Is 'AMD''s chipset software only from AMD' (Install $amd) 'download, signer ^Advanced Micro Devices, START amd_chipset_software_8.11.exe /S | OK Driver: AMD Chipset Software 8.11:  []'
Ok 'installed packages are remembered for saved choices' ((Get-InstalledPackages) -contains 'https://x/tool.zip' -and (Get-InstalledPackages) -contains 'https://x/amd_chipset_software_8.11.exe')
$cab = Package 'Cached' '0003' '2.0' 'LAN'; $there = "$script:WorkRoot\Downloads\Drivers\Cached.cab"; [void][IO.Directory]::CreateDirectory((Split-Path $there)); Set-Content -LiteralPath $there -Value 'downloaded before'
$script:Folder = New-Folder 'x.inf'; $script:IsDryRun = $true
function Expand-DriverArchive { param($Zip) $script:Run += 'UNPACK'; return $script:Folder }
Is 'dry run with a package that was downloaded before' (Install $cab) 'download | OK Driver: Cached 2.0: dry run []'; $script:IsDryRun = $false
function Expand-DriverArchive { param($Zip) return $script:Folder }

# ---------------- only the .inf files the package was picked for
function Write-Inf { param($Name, $Class, [string[]]$Ids) [IO.File]::WriteAllText("$script:Folder\$Name", (@('[Version]', 'Signature = "$Windows NT$"', "Class = $Class", 'Provider = Intel', 'DriverVer = 01/01/2026,2.0', '[Manufacturer]', 'M = Std,NTamd64,NTarm64') + @(foreach ($a in 'amd64', 'arm64') { "[Std.NT$a]"; $Ids | ForEach-Object { "d = I, $_" } }) -join "`r`n")) }
$script:Folder = New-Folder 'readme.txt'
Write-Inf 'raid.inf' 'SCSIAdapter' 'PCI\VEN_8086&DEV_0002'; Write-Inf 'nvme.inf' 'SCSIAdapter' 'PCI\VEN_8086&DEV_0001'; Write-Inf 'other.inf' 'SCSIAdapter' 'PCI\VEN_8086&DEV_7777'; Write-Inf 'ext.inf' 'Extension' 'PCI\VEN_8086&DEV_0001'; Write-Inf 'part.inf' 'SoftwareComponent' 'SWC\VEN_8086&PART'; Write-Inf 'sound.inf' 'AudioProcessingObject' 'SWC\VEN_8086&EFFECT'
$script:All = @($nvme, $raid, [pscustomobject]@{ PnpId = 'SWD\1'; Ids = @('SWC\VEN_8086&PART'); Name = 'Part'; State = 'Vendor' }, [pscustomobject]@{ PnpId = 'SWD\2'; Ids = @('SWC\VEN_8086&EFFECT'); Name = 'Sound effects'; State = 'Vendor' })
$item = Package 'RAID' '0001', '0002'; $item.Targets = @([pscustomobject]@{ PnpId = $raid.PnpId; Name = $raid.Name; Ids = $raid.Ids; Version = ''; State = 'Missing'; Wanted = '2.0' })
$script:Now = @{ $raid.PnpId = '2.0' }; function Get-DeviceDriverVersion { param($PnpId) return [string]$script:Now[$PnpId] }
function Get-DeviceProblem { param($PnpId) return $script:Trouble[$PnpId] }; $script:Trouble = @{}
function Start-Sleep { }
$r = Install $item
Ok 'the one that is only for the working controller is left out' ($r -notlike '*nvme.inf*' -and $r -like '*raid.inf*')
Ok '... extensions, components and files for devices that are not there stay in' ($r -like '*ext.inf*' -and $r -like '*part.inf*' -and $r -like '*other.inf*')
Ok '... and the sound effects that belong to a sound driver, whatever offers a newer version of them' ($r -like '*sound.inf*')
Ok '... and the result is about the device' ($r -like '*| OK Driver: RAID 2.0: New RAID: no driver -> 2.0 `[`]')
$script:All = @($raid); Is 'nothing to leave out: the folder in one go' (Install $item) "download, START pnputil.exe /add-driver ""$script:Folder\*.inf"" /install | OK Driver: RAID 2.0: New RAID: no driver -> 2.0 []"
$item.Targets[0].Ids = @('PCI\VEN_8086&DEV_1234'); Is 'the package is not for the device after all' (Install $item) "download | Failed Driver: RAID 2.0: the package's .inf files don't list New RAID (PCI\VEN_8086&DEV_1234) - not installed []"

# ---------------- the result: every device counts
$script:DriverSupportUrl = 'https://board.example/support'
function T { param($Name, $Version, $State = 'Vendor', $Wanted = '3.0') return [pscustomobject]@{ Name = $Name; PnpId = $Name; Ids = @(); Version = $Version; State = $State; Wanted = $Wanted } }
function Check { param($Targets, [hashtable]$Now, [hashtable]$Trouble = @{}, [switch]$Reboot) $script:Now = $Now; $script:Trouble = $Trouble; $script:C = Get-DriverInstallCheck -Item ([pscustomobject]@{ Version = '3.0'; Targets = @($Targets) }) -RebootPending:$Reboot; return "$($script:C.Status): $($script:C.Detail)" }
Is 'all of them' (Check @((T 'A' '2.0'), (T 'B' '' 'Missing')) @{ A = '3.0'; B = '3.0' }) 'OK: A: 2.0 -> 3.0 (+1 more)'
Is 'one goes back, one still has none' (Check @((T 'A' '2.0'), (T 'B' '' 'Missing')) @{ A = '1.0' }) "Failed: the installer finished, but A went back from 2.0 to 1.0 (+1 more) - that isn't the 3.0 of the package"
Ok '... with both in the steps' ($script:C.Manual -like '*A went back from 2.0 to 1.0*B still has no driver*')
Is 'only one of two' (Check @((T 'A' '2.0'), (T 'B' '' 'Missing')) @{ A = '3.0' }) 'Manual: only 1 of 2 devices have it: A: 2.0 -> 3.0; B still has no driver'
Is '... the other one is noted for the checklist' (@($script:C.Left | ForEach-Object Name) -join ', ') 'B'
Is 'the other one after a restart' (Check @((T 'A' '2.0'), (T 'B' '' 'Missing')) @{ A = '3.0' } -Reboot) 'OK: reboot required - until then B still has no driver; already done: A'
$script:RebootNeeded = $false; Is 'Windows says itself that it needs a restart' (Check @(T 'B' '' 'Missing') @{ } @{ B = 14 }) 'OK: reboot required - until then B still has no driver'
Ok '... and the end of the run says so too' $script:RebootNeeded
Is 'installed, but the device does not start' (Check @(T 'A' '2.0') @{ A = '3.0' } @{ A = 10 }) "Failed: the installer finished, but A has 3.0 now but doesn't work (code 10) - the driver may be the wrong one for it"
Is 'nothing newer in it' (Check @(T 'A' '3.0') @{ A = '3.0' }) 'Skipped: nothing newer in the package - A keeps 3.0'
Is 'nothing newer for one of two' (Check @((T 'A' '3.0'), (T 'B' '1.0')) @{ A = '3.0'; B = '3.0' }) 'OK: B: 1.0 -> 3.0; unchanged: A'
Is 'Windows keeps the old one' (Check @(T 'A' '2.0') @{ A = '2.0' }) 'Failed: the installer finished, but A still has 2.0 - Windows prefers the installed one'
Is 'Windows keeps its own' (Check @(T 'A' '10.0' 'Generic') @{ A = '10.0' }) 'Failed: the installer finished, but A still has 10.0 - Windows kept its driver'
Is 'another version than the package has: said' (Check @(T 'A' '2.0') @{ A = '2.5' }) 'OK: A: 2.0 -> 2.5 (not the 3.0 of the package)'
Is 'Windows writes versions without leading zeros' (Check @(T 'A' '1125.21.903.2024' 'Vendor' '1126.031.20.0603') @{ A = '1126.31.20.603' }) 'OK: A: 1125.21.903.2024 -> 1126.31.20.603'
Is 'a device can get another version of the same package' (Check @(T 'A' '1.0' 'Vendor' '2.5') @{ A = '2.5' }) 'OK: A: 1.0 -> 2.5'
Is 'the other line of Realtek is not a step back' (Check @(T 'A' '1125.21' 'Vendor' '10.80') @{ A = '10.80' }) 'OK: A: 1125.21 -> 10.80'
[void](Check @(T 'A' '2.0') @{ A = '2.0' })
Ok 'the steps keep to drivers made for the device, and name the support page' ($script:C.Manual -match "Leave 'Show compatible hardware' ticked" -and $script:C.Manual -notmatch 'untick' -and $script:C.Manual -like '*https://board.example/support')

Complete-Tests
