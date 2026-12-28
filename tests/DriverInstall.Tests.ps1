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
# The package is named after one of its devices; what counts is what each device is.
$new = Device '0006' 'New controller' 'Missing' '' 'Chipset'; $card = Device '0007' 'Graphics card' 'Vendor' '1.0' 'Graphics'
foreach ($label in 'Storage', 'Chipset', 'ME', 'SerialIO', 'LAN', 'USB', 'Audio', 'Software', 'Other') {
    Is "a package called $label with a working storage controller" (Match (Package 'Mixed' '0001', '0006' '2.0' $label) @($nvme, $new)) '[ ] Mixed: Also changes Working NVMe (now 1.0)! New controller (+1 more) - no driver'
    Is "... that Windows runs with its own driver" (Match (Package 'Mixed' '0004', '0006' '2.0' $label) @($plain, $new)) '[ ] Mixed: Also changes Disk controller (now 10.0)! New controller - no driver'
}
Is 'a working graphics card' (Match (Package 'Mixed' '0007', '0006' '2.0' 'Chipset') @($card, $new)) '[ ] Mixed: Also changes Graphics card (now 1.0)! New controller (+1 more) - no driver'
Is 'a storage package for a part that is none' (Match (Package 'RAID' '0008' '2.0' 'Storage') (Device '0008' 'Bridge' 'Vendor' '1.0' 'Chipset')) '[ ] RAID: Bridge - update 1.0 -> 2.0'
# Only an installer in it, so nobody can say what it does to the controller that works.
$rst = New-DriverItem -Title 'Intel RST' -Version '20.2' -Url 'https://x/rst.exe' -Source 'asus.com' -Category 'Storage'
Is 'an installer for storage' (Match $rst $raid) '[x] Intel RST: New RAID - no driver'
Is '... next to a controller that works' (Match $rst @($raid, $nvme)) '[ ] Intel RST: Also changes Working NVMe (now 1.0)! New RAID - no driver'
# Not offered, because it isn't newer to the app - but Windows goes by the date first and would take it.
function Dated { param($Dev, $Date) $Dev.DriverDate = [datetime]$Date; return $Dev }
function DatedPackage { param($Devs, $Version, $Date, $Category = 'LAN') $i = Package 'LAN' $Devs $Version $Category; $i.Date = [datetime]$Date; return $i }
$other = Device '0005' 'New card' 'Missing' '' 'LAN'
Is 'a lower version with a later date' (Match (DatedPackage @('0003', '0005') '0.9' '2026-06-01') @((Dated (Device '0003' 'Network card' 'Vendor' '1.0' 'LAN') '2026-01-01'), $other)) '[ ] LAN: Also changes Network card (now 1.0)! New card - no driver'
Is '... with an earlier one' (Match (DatedPackage @('0003', '0005') '0.9' '2025-06-01') @((Dated (Device '0003' 'Network card' 'Vendor' '1.0' 'LAN') '2026-01-01'), $other)) '[x] LAN: New card - no driver'
$rtl = Dated (Device '0003' 'Realtek 2.5GbE' 'Vendor' '1125.31.20.603' 'LAN') '2026-06-03'; $rtl.PnpId = 'PCI\VEN_10EC&DEV_8125\1'
Is 'Realtek''s build without power saving stays' (Match (DatedPackage @('0003', '0005') '1125.33.50.909' '2026-09-09') @($rtl, $other)) '[ ] LAN: Also changes Realtek 2.5GbE (now 1125.31.20.603)! New card - no driver'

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
function Rescan { param([string[]]$Covers) $script:Covers = $Covers; $script:Installed = @(); $script:Rounds = 0; $script:All = @($lan); $script:DeviceNotes = @{}; Install-NewDeviceDrivers -Hw ([pscustomobject]@{ OsBuild = '26300.1'; CpuVendor = 'Other'; HasNvidia = $false; HasAmdGpu = $false; Devices = @($lan) }) -Known @($lan.PnpId) -Monitors ([pscustomobject]@{ ListUrl = 'x' }) 6>$null; return "looked up $($script:LookedUp); installed $($script:Installed -join ', '); $($script:DeviceNotes[$new.PnpId])" }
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

# ---------------- another package can have done it already
$script:Now = @{}; $script:Trouble = @{}; function Get-DeviceDriverVersion { param($PnpId) return [string]$script:Now[$PnpId] }; function Get-DeviceProblem { param($PnpId) return $script:Trouble[$PnpId] }
function Needed { param($Now, $Trouble = 0) $script:Now = @{ A = $Now }; $script:Trouble = @{ A = $Trouble }; return (Test-DriverStillNeeded -Item ([pscustomobject]@{ Version = '3.0'; Category = 'Other'; Targets = @([pscustomobject]@{ PnpId = 'A'; Version = '1.0'; Wanted = '2.0' }) })) }
Is 'still the old one, none at all, one in between' "$(Needed '1.0') $(Needed '') $(Needed '1.5')" 'True True True'
Is 'the version this package has for it, a newer one' "$(Needed '2.0') $(Needed '2.5')" 'False False'
Is '... but the device reports an error, or only needs a restart' "$(Needed '2.0' 43) $(Needed '2.0' 14)" 'True False'

# ---------------- before it is started, its signature is looked at; a dry run doesn't even unpack
$script:Run = @()
function Save-WebFile { param($Url, $Destination, $Headers) $script:Run += 'download'; return $Destination }
function Assert-FileSignedBy { param($Path, $Signer, [switch]$Keep) $script:Run += "signer $Signer$(if ($Keep) { ' (kept)' })"; if ($script:NotSigned) { throw "$(Split-Path $Path -Leaf) was not started: it has no digital signature" } }
function Invoke-Program { param($FilePath, $Arguments, $TimeoutMinutes, [switch]$Hidden) $script:Run += "START $(Split-Path $FilePath -Leaf) $Arguments".Trim(); if ($script:After) { $script:Now = $script:After }; return $script:Code }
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
Ok '... and so is what adds to the driver of that one' ($r -notlike '*ext.inf*')
Ok '... components and files for devices that are not there stay in' ($r -like '*part.inf*' -and $r -like '*other.inf*')
Ok '... and the sound effects that belong to a sound driver, whatever offers a newer version of them' ($r -like '*sound.inf*')
Ok '... and the result is about the device' ($r -like '*| OK Driver: RAID 2.0: New RAID: no driver -> 2.0 `[`]')
$script:All = @($raid); Is 'nothing to leave out: the folder in one go' (Install $item) "download, START pnputil.exe /add-driver ""$script:Folder\*.inf"" /install | OK Driver: RAID 2.0: New RAID: no driver -> 2.0 []"
$item.Targets[0].Ids = @('PCI\VEN_8086&DEV_1234'); Is 'the package is not for the device after all' (Install $item) "download | Failed Driver: RAID 2.0: the package's .inf files don't list New RAID (PCI\VEN_8086&DEV_1234) - not installed []"

# ---------------- one file for the picked device and for another one: Windows would change both
function One { param([hashtable]$Files, $Targets, $Devices, [string[]]$Also = @(), [string[]]$Settled = @(), [string]$Name = 'Mixed', [hashtable]$Version = @{}, [hashtable]$After)
    $script:Folder = New-Folder 'readme.txt'; foreach ($f in $Files.Keys) { Write-Inf $f 'System' $Files[$f]; if ($Version[$f]) { $p = "$script:Folder\$f"; [IO.File]::WriteAllText($p, ([IO.File]::ReadAllText($p) -replace '01/01/2026,2\.0', $Version[$f])) } }
    $i = Package $Name '0002' '2.0' 'Chipset'; $i.AlsoIds = $Also; $i.Settled = $Settled
    $i.Targets = @($Targets | ForEach-Object { [pscustomobject]@{ PnpId = $_.PnpId; Name = $_.Name; Category = $_.Category; Ids = $_.Ids; Version = $_.DriverVersion; State = $_.State; Wanted = '2.0' } })
    # What the devices have now, and what they have once pnputil was called.
    $script:All = $Devices; $script:Now = @{}; $done = @{}; foreach ($t in $Targets) { $script:Now[$t.PnpId] = $t.DriverVersion; $done[$t.PnpId] = '2.0' }; $script:After = $(if ($After) { $After } else { $done })
    $r = (Install $i) -replace [regex]::Escape($script:Folder), 'DIR'; $script:After = $null; return $r
}
$ids = { param([string[]]$Devs) @($Devs | ForEach-Object { "PCI\VEN_8086&DEV_$_" }) }
$both = @{ 'one.inf' = (& $ids '0001', '0002') }
Is 'a working storage controller its page did not name: nothing is installed' (One $both $raid @($raid, $nvme)) 'download | Manual Driver: Mixed 2.0: not installed, because it would also change Working NVMe (now 1.0) [Install Mixed only for New RAID]'
Ok '... with the way to install it for the one device' ($script:Manual[0].Details -like "*double-click New RAID*Browse my computer for drivers*$($script:Folder)*" -and $script:Manual[0].Url -eq 'devmgmt.msc')
Is '... and the device without a driver says why' $script:DeviceNotes[$raid.PnpId] 'a driver was found, but its file would also change Working NVMe (now 1.0)'
Ok '... it does not count as installed' ((Get-InstalledPackages) -notcontains 'https://x/Mixed.cab')
Is 'the next start knows it, names the controller and leaves it to the customer' (Match (Package 'Mixed' '0002' '2.0' 'Chipset') @($raid, $nvme)) '[ ] Mixed: Also changes Working NVMe (now 1.0)! New RAID (+1 more) - no driver'
$again = @(Select-MatchingDrivers -Items @(Package 'Mixed' '0002' '2.0' 'Chipset') -Hw ([pscustomobject]@{ CpuVendor = 'Other'; Devices = @($raid, $nvme) }) 6>$null)[0]
Is '... by its ID as well' ($again.AlsoIds -join ', ') $nvme.PnpId
Is 'after that question: installed' (One $both $raid @($raid, $nvme) $again.AlsoIds) 'download, START pnputil.exe /add-driver "DIR\*.inf" /install | OK Driver: Mixed 2.0: New RAID: no driver -> 2.0 []'
Is 'the other one has this version already' (One $both $raid @($raid, (Device '0001' 'Working NVMe' 'Vendor' '2.0'))) 'download, START pnputil.exe /add-driver "DIR\*.inf" /install | OK Driver: Mixed 2.0: New RAID: no driver -> 2.0 []'
Is 'the other one is updated without asking anyway' (One $both $raid @($raid, (Device '0001' 'Bridge' 'Vendor' '1.0' 'Chipset'))) 'download, START pnputil.exe /add-driver "DIR\*.inf" /install | OK Driver: Mixed 2.0: New RAID: no driver -> 2.0 []'
Is '... unless its driver was unticked' (One $both $raid @($raid, (Device '0001' 'Bridge' 'Vendor' '1.0' 'Chipset')) -Settled 'PCI\VEN_8086&DEV_0001\1') 'download | Manual Driver: Mixed 2.0: not installed, because it would also change Bridge (now 1.0) [Install Mixed only for New RAID]'
Is 'a disk controller on Windows'' own driver' (One $both $raid @($raid, (Device '0001' 'AHCI' 'Generic' '10.0'))) 'download | Manual Driver: Mixed 2.0: not installed, because it would also change AHCI (now 10.0) [Install Mixed only for New RAID]'
$r = One @{ 'one.inf' = (& $ids '0001', '0002'); 'lan.inf' = (& $ids '0003') } @($raid, $lan) @($raid, $lan, $nvme) -After @{ $lan.PnpId = '2.0' }
Ok 'two picked devices, and only one of them shares its file: the other one gets its driver' ($r -like 'download, START pnputil.exe /add-driver "DIR\lan.inf" /install | Manual Driver: Mixed 2.0: only 1 of 2 devices have it: Network card: 1.0 -> 2.0; New RAID was left out `[Install Mixed only for New RAID`]')
Ok '... and the step says why' ($script:Manual[0].Details -like 'New RAID was left out: its file would also change Working NVMe (now 1.0).*')
# The newest file for a device is left out, an older one of the package is only for this device.
$two = @{ 'new.inf' = (& $ids '0001', '0006'); 'old.inf' = (& $ids '0006') }; $has = Device '0006' 'Serial controller' 'Vendor' '1.0' 'Chipset'; $ctl = Device '0006' 'Serial controller' 'Missing' '' 'Chipset'
Is 'it has a driver: nothing older is put in its place' (One $two $has @($has, $nvme) -Name 'Two files' -Version @{ 'old.inf' = '01/01/2025,1.5' }) 'download | Manual Driver: Two files 2.0: not installed, because it would also change Working NVMe (now 1.0) [Install Two files only for Serial controller]'
Ok '... it does not count as installed' ((Get-InstalledPackages) -notcontains 'https://x/Two files.cab')
Is '... and the next start names the other device' (Match (Package 'Two files' '0006' '2.0' 'Chipset') @($has, $nvme)) '[ ] Two files: Also changes Working NVMe (now 1.0)! Serial controller (+1 more) - update 1.0 -> 2.0'
$r = One $two $ctl @($ctl, $nvme) -Name 'Two more' -Version @{ 'old.inf' = '01/01/2025,1.5' } -After @{ $ctl.PnpId = '1.5' }
Is 'it has none: the older one is better than nothing, and the result says so' $r 'download, START pnputil.exe /add-driver "DIR\old.inf" /install | Manual Driver: Two more 2.0: Serial controller has 1.5 now, its newer one was left out - its file would also change Working NVMe (now 1.0) [Install Two more only for Serial controller]'
Is 'another file has the same version just for this device: that one' (One $two $ctl @($ctl, $nvme) -Name 'Same') 'download, START pnputil.exe /add-driver "DIR\old.inf" /install | OK Driver: Same 2.0: Serial controller: no driver -> 2.0 []'
# An old file for exactly this card next to a new one for the chip: Windows would take the old one, so it stays out.
$c3 = Device '0006' 'Card' 'Vendor' '3.0' 'LAN'; $c3.Ids = @('PCI\VEN_8086&DEV_0006&SUBSYS_1', 'PCI\VEN_8086&DEV_0006'); $c3.DriverDate = [datetime]'2025-06-01'; $realMatching = ${function:Get-DeviceMatchingId}; function Get-DeviceMatchingId { param($PnpId) return 'PCI\VEN_8086&DEV_0006' }
Is 'an old file for exactly this card stays out' (One @{ 'chip.inf' = 'PCI\VEN_8086&DEV_0006'; 'card.inf' = 'PCI\VEN_8086&DEV_0006&SUBSYS_1' } $c3 $c3 -Name 'Old and new' -Version @{ 'chip.inf' = '01/01/2026,4.0'; 'card.inf' = '01/01/2024,1.0' } -After @{ $c3.PnpId = '4.0' }) 'download, START pnputil.exe /add-driver "DIR\chip.inf" /install | OK Driver: Old and new 2.0: Card: 3.0 -> 4.0 []'
Is 'only an old one: nothing is started, nothing goes back' (One @{ 'card.inf' = 'PCI\VEN_8086&DEV_0006&SUBSYS_1' } $c3 $c3 -Name 'Only old' -Version @{ 'card.inf' = '01/01/2026,1.0' }) 'download | Skipped Driver: Only old 2.0: nothing newer in the package - Card keeps 3.0 []'
Is '... also when it would go back because of a file another device needs' (One @{ 'both.inf' = @('PCI\VEN_8086&DEV_0006', 'PCI\VEN_8086&DEV_0002') } @($raid, $c3) @($raid, $c3) -Name 'Back' -Version @{ 'both.inf' = '01/01/2026,2.5' }) 'download | Manual Driver: Back 2.0: not installed, because it would also change Card (now 3.0) [Install Back only for New RAID]'
Set-Item function:Get-DeviceMatchingId $realMatching
# A device that only an extension lists isn't left out, the package has nothing for it. The other one gets its driver.
$script:Folder = New-Folder 'x.txt'; Write-Inf 'a.inf' 'System' (& $ids '0006'); Write-Inf 'ext.inf' 'Extension' (& $ids '0001', '0002'); $i = Package 'Ext' @('0002', '0006') '2.0' 'Chipset'; $i.Targets = @(foreach ($d in $ctl, $raid) { [pscustomobject]@{ PnpId = $d.PnpId; Name = $d.Name; Category = $d.Category; Ids = $d.Ids; Version = ''; State = 'Missing'; Wanted = '2.0' } }); $script:All = @($ctl, $raid, $nvme); $script:Now = @{ $ctl.PnpId = '2.0' }
Ok 'a device that only an extension lists' ((Install $i) -like '*START pnputil.exe /add-driver "*\a.inf" /install | Manual Driver: Ext 2.0: only 1 of 2 devices have it: Serial controller: no driver -> 2.0; New RAID still has no driver `[Look for a driver for New RAID`]')
$script:Folder = New-Folder 'x.txt'; Write-Inf 'raid.inf' 'SCSIAdapter' 'PCI\VEN_8086&DEV_0002'; Write-Inf 'both-ext.inf' 'Extension' (& $ids '0001', '0002'); $item.Targets[0].Ids = $raid.Ids; $item.Targets[0].Wanted = '2.0'; $script:All = @($raid, $nvme); $script:Now = @{ $raid.PnpId = '2.0' }
$r = Install $item; Ok 'an extension for both is left out, the driver is not' ($r -like '*raid.inf*' -and $r -notlike '*both-ext.inf*' -and $r -like '*| OK Driver: RAID 2.0: New RAID: no driver -> 2.0 `[`]')

# Two folders: the step has to name the one with the file for the device.
$script:Folder = New-Folder 'Chipset\readme.txt', 'RAID\readme.txt'; Write-Inf 'Chipset\a.inf' 'System' (& $ids '0006'); Write-Inf 'RAID\b.inf' 'System' (& $ids '0001', '0002'); $ctl = Device '0006' 'New controller' 'Missing' '' 'Chipset'; $script:All = @($raid, $nvme, $ctl); $script:Now = @{ $ctl.PnpId = '2.0' }
$i = Package 'Board' @('0002', '0006') '2.0' 'Chipset'; $i.Targets = @(foreach ($d in $raid, $ctl) { [pscustomobject]@{ PnpId = $d.PnpId; Name = $d.Name; Category = $d.Category; Ids = $d.Ids; Version = ''; State = 'Missing'; Wanted = '2.0' } })
Ok 'a package with several folders: the other device gets its driver' ((Install $i) -like "*START pnputil.exe /add-driver ""*Chipset\*.inf"" /install | Manual Driver: Board 2.0: only 1 of 2 devices have it: New controller: no driver -> 2.0; New RAID was left out *")
Ok '... and the step names the folder with the file that was left out' ($script:Manual[0].Details -like "*Paste this folder and click Next: $($script:Folder)\RAID`n*")
# The other device has this version already, so nothing is installed for it: that is no failure of the installer.
$i.Targets[1].Version = '2.0'; $i.Targets[1].State = 'Vendor'; $script:All = @($raid, $nvme, (Device '0006' 'New controller' 'Vendor' '2.0' 'Chipset')); Is 'one left out, the other one had it already: nothing to install' (Install $i) 'download | Manual Driver: Board 2.0: not installed, because it would also change Working NVMe (now 1.0) [Install Board only for New RAID]'
Is '... the list of devices without a driver has the reason' $script:DeviceNotes[$raid.PnpId] 'a driver was found, but its file would also change Working NVMe (now 1.0)'

# Held back once, named and asked about at the next start: also when only the file itself shows that Windows would change the other device (its date,
# or that it is made for exactly that card).
$exact = Device '0001' 'Working NVMe' 'Vendor' '5.0'; $exact.Ids = @('PCI\VEN_8086&DEV_0001&SUBSYS_12345678', 'PCI\VEN_8086&DEV_0001'); $realMatching = ${function:Get-DeviceMatchingId}; function Get-DeviceMatchingId { param($PnpId) if ($PnpId -eq $exact.PnpId) { return 'PCI\VEN_8086&DEV_0001' } }
$old = Dated (Device '0001' 'Working NVMe' 'Vendor' '5.0') '2024-01-01'
foreach ($c in @('a later date', $old, 'PCI\VEN_8086&DEV_0001'), @('made for exactly that card', $exact, 'PCI\VEN_8086&DEV_0001&SUBSYS_12345678')) {
    $page = "Page $($c[0])"; Is "$($c[0]), first start" (Match (Package $page '0002' '2.0' 'Chipset') @($raid, $c[1])) "[x] $page`: New RAID - no driver"
    Ok '... held back' ((One @{ 'one.inf' = @('PCI\VEN_8086&DEV_0002', $c[2]) } $raid @($raid, $c[1]) -Name $page) -like "*not installed, because it would also change Working NVMe (now 5.0)*")
    Is '... second start' (Match (Package $page '0002' '2.0' 'Chipset') @($raid, $c[1])) "[ ] $page`: Also changes Working NVMe (now 5.0)! New RAID - no driver"
    $newer = $c[1].PSObject.Copy(); $newer.DriverVersion = '2.0'; Is '... the other device has the package''s driver by now' (Match (Package $page '0002' '2.0' 'Chipset') @($raid, $newer)) "[x] $page`: New RAID - no driver"
    # A board's zip: its files are read before the window opens, so it is named at the first start already.
    $zip = New-DriverItem -Title "Board $($c[0])" -Version '2.0' -Url "https://x/$($c[0]).zip" -Source 'asus.com' -Category 'Storage'
    function Read-PackageHardwareIdsParallel { param($Items) $h = @{}; foreach ($i in $Items) { $h[$i.Url] = [pscustomobject]@{ Ok = $true; Entry = [pscustomobject]@{ Infs = @(Read-InfFolders -Folders $script:Folder | ForEach-Object { ConvertTo-InfEntry -Inf $_ -Name 'one.inf' }) } } }; return $h }
    Is "$($c[0]), in a board's zip" (Match $zip @($raid, $c[1])) "[ ] Board $($c[0]): Also changes Working NVMe (now 5.0)! New RAID - no driver"
}
Set-Item function:Get-DeviceMatchingId $realMatching
Is 'what is kept for the next start can be read in any region' (@((Read-HwIdCache)['https://x/a later date.zip'].Infs)[0].Date) '2026-01-01'

# ---------------- which version is the right one says the package itself
$part = Device '0006' 'Part' 'Vendor' '1.0' 'ME'
function Versions { param([hashtable]$Infs, $Now, $Wanted = '3.0', $File = 'https://x/V.cab', $Name = 'V')
    $script:Folder = New-Folder 'readme.txt'; foreach ($f in $Infs.Keys) { Write-Inf $f 'System' 'PCI\VEN_8086&DEV_0006'; $p = "$script:Folder\$f"; [IO.File]::WriteAllText($p, ([IO.File]::ReadAllText($p) -replace '01/01/2026,2\.0', $Infs[$f])) }
    if ($File -like '*.zip') { Set-Content -LiteralPath "$script:Folder\SetupME.exe" -Value 'x' }
    $i = Package $Name '0006' '3.0' 'ME'; $i.Url = $File; $i.Targets = @([pscustomobject]@{ PnpId = $part.PnpId; Name = 'Part'; Category = 'ME'; Ids = $part.Ids; Version = '1.0'; State = 'Vendor'; Wanted = $Wanted })
    $script:All = @($part); $script:Now = @{ $part.PnpId = $Now }; $r = Install $i; return ($r -split ' \| ', 2)[1]
}
Is 'its page says 3.0, its file 2.5' (Versions @{ 'a.inf' = '01/01/2026,2.5' } '2.5') 'OK Driver: V 3.0: Part: 1.0 -> 2.5 []'
Is 'two files for the device: either of them' (Versions @{ 'a.inf' = '01/01/2026,3.0'; 'b.inf' = '01/01/2025,2.8' } '2.8') 'OK Driver: V 3.0: Part: 1.0 -> 2.8 []'
Ok '... but nothing else' ((Versions @{ 'a.inf' = '01/01/2026,3.0'; 'b.inf' = '01/01/2025,2.8' } '2.6') -like 'Manual Driver: V 3.0: the installer finished, but Part has 2.6 now, not the 3.0 of the package - *')
Is 'it keeps the older of two, although Windows should take the newer' (Versions @{ 'a.inf' = '01/01/2026,3.0'; 'b.inf' = '01/01/2025,1.0' } '1.0') 'Failed Driver: V 3.0: the installer finished, but Part still has 1.0 - Windows prefers the installed one [Pick the driver by hand: V]'
Is 'it goes back to an older one in the package' (Versions @{ 'a.inf' = '01/01/2026,3.0'; 'b.inf' = '01/01/2025,0.9' } '0.9') "Failed Driver: V 3.0: the installer finished, but Part went back from 1.0 to 0.9 - the package has that older one for it, and Windows took it [Bring back the newer driver of Part]"
Is 'the only one it has for the device is older' (Versions @{ 'b.inf' = '06/01/2026,0.9' } '0.9') "Failed Driver: V 3.0: Part went back from 1.0 to 0.9 - the package has that older one for it, and Windows took it [Bring back the newer driver of Part]"
Ok '... with the way back' ($script:Manual[0].Details -like '*To bring back the newer driver of Part: open Device Manager, double-click Part and choose Driver tab > Roll Back Driver.*')
Ok '... none of these counts as installed' ((Get-InstalledPackages) -contains 'https://x/V.cab')   # (from the good ones above)
Is 'an installer with the files next to it: the same' (Versions @{ 'a.inf' = '01/01/2026,2.5' } '2.5' '' 'https://x/ME.zip' 'ME') 'OK Driver: ME 3.0: Part: 1.0 -> 2.5 []'
Ok '... with another version than any of them' ((Versions @{ 'a.inf' = '01/01/2026,2.5' } '2.2' '' 'https://x/ME.zip' 'ME') -like 'Manual Driver: ME 3.0: *Part has 2.2 now, not the 2.5 of the package*')
Is 'no file says it: the number of a package proves nothing' (Versions @{ } '2.2' '' 'https://x/ME.zip' 'ME') 'OK Driver: ME 3.0: Part: 1.0 -> 2.2 []'
Is '... also when nothing changes' (Versions @{ } '1.0' '' 'https://x/ME.zip' 'ME') 'Skipped Driver: ME 3.0: the installer is done, Part keeps 1.0 (3.0 is the number of the package, its driver can have another) []'
# Files for another Windows next to an installer say nothing about this one.
$script:Folder = New-Folder 'SetupME.exe', 'WIN11\readme.txt', 'WIN10\readme.txt', 'WIN11\WinPE\readme.txt'; foreach ($f in 'WIN11\a.inf', 'WIN10\a.inf', 'WIN11\WinPE\a.inf') { Write-Inf $f 'System' $part.Ids }
foreach ($f in 'WIN10\a.inf', 'WIN11\WinPE\a.inf') { $p = "$script:Folder\$f"; [IO.File]::WriteAllText($p, ([IO.File]::ReadAllText($p) -replace '01/01/2026,2\.0', '06/01/2026,4.0')) }
$i = Package 'ME' '0006' '9.9' 'ME'; $i.Url = 'https://x/ME.zip'; $i.Targets = @([pscustomobject]@{ PnpId = $part.PnpId; Name = 'Part'; Category = 'ME'; Ids = $part.Ids; Version = '1.0'; State = 'Vendor'; Wanted = '' }); $script:Now = @{ $part.PnpId = '2.0' }
Ok 'files for another Windows next to an installer do not count' ((Install $i) -like '*| OK Driver: ME 9.9: Part: 1.0 -> 2.0 `[`]')
# The page named two devices, the files are for one of them.
$i = Package 'Page' @('0006', '0003') '2.0' 'LAN'; $script:Folder = New-Folder 'x.txt'; Write-Inf 'a.inf' 'Net' $part.Ids; $i.Targets = @(foreach ($d in $part, $lan) { [pscustomobject]@{ PnpId = $d.PnpId; Name = $d.Name; Category = $d.Category; Ids = $d.Ids; Version = '1.0'; State = 'Vendor'; Wanted = '2.0' } }); $script:All = @($part, $lan); $script:Now = @{ $part.PnpId = '2.0'; $lan.PnpId = '1.0' }
Ok 'its page named a device the files are not for' ((Install $i) -like '*| Manual Driver: Page 2.0: only 1 of 2 devices have it: Part: 1.0 -> 2.0; Network card still has 1.0 `[Look for a driver for Network card`]')
Ok '... and nobody is sent to pick an entry that is not there' ($script:Manual[0].Details -like "Network card still has 1.0: the package isn't made for it after all.*" -and $script:Manual[0].Details -notlike '*Let me pick*')

# ---------------- the result: every device counts
$script:DriverSupportUrl = 'https://board.example/support'
function T { param($Name, $Version, $State = 'Vendor', $Wanted = '3.0') return [pscustomobject]@{ Name = $Name; PnpId = $Name; Ids = @(); Version = $Version; State = $State; Wanted = $Wanted } }
function Check { param($Targets, [hashtable]$Now, [hashtable]$Trouble = @{}, [switch]$Reboot) $script:Now = $Now; $script:Trouble = $Trouble; $script:C = Get-DriverInstallCheck -Item ([pscustomobject]@{ Version = '3.0'; Targets = @($Targets) }) -RebootPending:$Reboot; return "$($script:C.Status): $($script:C.Detail)" }
Is 'all of them' (Check @((T 'A' '2.0'), (T 'B' '' 'Missing')) @{ A = '3.0'; B = '3.0' }) 'OK: A: 2.0 -> 3.0 (+1 more)'
Is 'one goes back, one still has none: both are named' (Check @((T 'A' '2.0'), (T 'B' '' 'Missing')) @{ A = '1.0' }) "Failed: the installer finished, but A went back from 2.0 to 1.0 (that isn't the 3.0 of the package), B still has no driver (Windows didn't install it)"
Ok '... with both in the steps' ($script:C.Manual -like '*A went back from 2.0 to 1.0*B still has no driver*Roll Back Driver*Let me pick*')
Is 'only one of two' (Check @((T 'A' '2.0'), (T 'B' '' 'Missing')) @{ A = '3.0' }) 'Manual: only 1 of 2 devices have it: A: 2.0 -> 3.0; B still has no driver'
Is '... the other one is noted for the checklist' (@($script:C.Left | ForEach-Object Name) -join ', ') 'B'
Is 'the installer asks for a restart: the other one is not settled by that' (Check @((T 'A' '2.0'), (T 'B' '' 'Missing')) @{ A = '3.0' } -Reboot) 'Manual: restart the PC first - so far B still has no driver; already done: A'
Is '... it stays on the list' (@($script:C.Left | ForEach-Object Name) -join ', ') 'B'
Ok '... and the step begins with the restart' ($script:C.Title -eq 'Restart the PC, then check B' -and $script:C.Manual -like '*Restart the PC first*start FoxOS Post-Install again*')
Is 'an installer asks for a restart, the device still shows the old version' (Check @(T 'A' '2.0') @{ A = '2.0' } -Reboot) 'Manual: restart the PC first - so far A still has 2.0'
Ok '... nobody claims to know why before the restart' ($script:C.Manual -notlike '*prefers*' -and $script:C.Manual -notlike '*doesn''t use it*' -and $script:C.Manual -like '*If A still has the old one after the restart:*Let me pick*')
Is 'one device needs a restart, the other one has none' (Check @((T 'A' '2.0'), (T 'B' '' 'Missing')) @{ A = '3.0' } @{ A = 14; B = 28 }) 'Manual: restart the PC first - so far B still has no driver; already done: A'
$script:RebootNeeded = $false; Is 'Windows says itself that it needs a restart' (Check @(T 'B' '' 'Missing') @{ } @{ B = 14 }) 'Manual: restart the PC first - so far B still has no driver'
Ok '... and the end of the run says so too' $script:RebootNeeded
Is 'every device has it, one works after a restart' (Check @((T 'A' '2.0'), (T 'B' '' 'Missing')) @{ A = '3.0'; B = '3.0' } @{ B = 14 }) 'OK: A: 2.0 -> 3.0 (+1 more); restart the PC to finish'
foreach ($nr in 43, 12, 31, 38, 52) { Is "one of two reports error $nr" (Check @((T 'A' '2.0'), (T 'B' '2.0')) @{ A = '3.0'; B = '3.0' } @{ B = $nr }) "Manual: only 1 of 2 devices have it: A: 2.0 -> 3.0; B has 3.0 now but doesn't work (code $nr)" }
Ok '... with the way back' ($script:C.Title -eq "Look after B: it reports an error with its driver" -and $script:C.Manual -like '*Roll Back Driver*')
Is 'one of two gets another version' (Check @((T 'A' '2.0'), (T 'B' '2.0')) @{ A = '3.0'; B = '2.5' }) 'Manual: only 1 of 2 devices have it: A: 2.0 -> 3.0; B has 2.5 now, not the 3.0 of the package'
Is '... and it is that one that is left' (@($script:C.Left | ForEach-Object Name) -join ', ') 'B'
Is 'installed, but the device does not start' (Check @(T 'A' '2.0') @{ A = '3.0' } @{ A = 10 }) "Failed: the installer finished, but A has 3.0 now but doesn't work (code 10) - the driver may be the wrong one for it"
Ok '... look after the device' ($script:C.Title -eq 'Look after A: it reports an error with its driver')
Is 'it had this version before, and reports an error' (Check @((T 'A' '2.0'), (T 'B' '3.0')) @{ A = '3.0'; B = '3.0' } @{ B = 43 }) 'Manual: only 1 of 2 devices have it: A: 2.0 -> 3.0; B still has 3.0'
Ok '... then there is nothing to roll back' ($script:C.Manual -like '*B still has 3.0: it doesn''t work with it (code 43).*' -and $script:C.Manual -notlike '*Roll Back*')
Is 'it did not work before, and Windows keeps that driver' (Check @(T 'A' '2.0' 'Missing') @{ A = '2.0' } @{ A = 10 }) "Failed: the installer finished, but A still has 2.0 - it doesn't work with it (code 10)"
Ok '... pick the new one by hand' ($script:C.Title -like 'Pick the driver by hand*' -and $script:C.Manual -notlike '*Roll Back*')
Is 'nothing newer in it' (Check @(T 'A' '3.0') @{ A = '3.0' }) 'Skipped: nothing newer in the package - A keeps 3.0'
Is 'nothing newer for one of two' (Check @((T 'A' '3.0'), (T 'B' '1.0')) @{ A = '3.0'; B = '3.0' }) 'OK: B: 1.0 -> 3.0; unchanged: A'
Is 'Windows keeps the old one' (Check @(T 'A' '2.0') @{ A = '2.0' }) 'Failed: the installer finished, but A still has 2.0 - Windows prefers the installed one'
Is 'Windows keeps its own' (Check @(T 'A' '10.0' 'Generic') @{ A = '10.0' }) 'Failed: the installer finished, but A still has 10.0 - Windows kept its driver'
Is 'another version than the package has' (Check @(T 'A' '2.0') @{ A = '2.5' }) 'Manual: the installer finished, but A has 2.5 now, not the 3.0 of the package - Windows took another driver for it'
Is 'only the version of the package is known, not the one it has for the device' (Check @(T 'A' '2.0' 'Vendor' '') @{ A = '2.5' }) 'OK: A: 2.0 -> 2.5'
Is 'Windows had a newer one than the package' (Check @(T 'A' '2.0') @{ A = '3.1' }) 'OK: A: 2.0 -> 3.1 (newer than the 3.0 of the package)'
$rt = T 'A' '1125.21.903.2024' 'Vendor' '1125.31.20.603'; $rt.PnpId = 'PCI\VEN_10EC&DEV_8125\1'; $rt | Add-Member Category 'LAN'
Is 'Realtek''s build with power saving is no newer one' (Check @($rt) @{ 'PCI\VEN_10EC&DEV_8125\1' = '1125.31.50.603' }) 'Manual: the installer finished, but A has 1125.31.50.603 now, not the 1125.31.20.603 of the package - Windows took another driver for it'
$real = ${function:Get-DeviceProblem}; $script:Asks = 0; function Get-DeviceProblem { param($PnpId) $script:Asks++; if ($script:Asks -le 2) { return 10 }; return 0 }
Is 'a device that takes a moment to start' (Check @(T 'A' '2.0') @{ A = '3.0' }) 'OK: A: 2.0 -> 3.0'; Set-Item function:Get-DeviceProblem $real
Is 'Windows writes versions without leading zeros' (Check @(T 'A' '1125.21.903.2024' 'Vendor' '1126.031.20.0603') @{ A = '1126.31.20.603' }) 'OK: A: 1125.21.903.2024 -> 1126.31.20.603'
Is 'a device can get another version of the same package' (Check @(T 'A' '1.0' 'Vendor' '2.5') @{ A = '2.5' }) 'OK: A: 1.0 -> 2.5'
Is 'the other line of Realtek is not a step back' (Check @(T 'A' '1125.21' 'Vendor' '10.80') @{ A = '10.80' }) 'OK: A: 1125.21 -> 10.80'
[void](Check @(T 'A' '2.0') @{ A = '2.0' })
Ok 'the steps keep to drivers made for the device, and name the support page' ($script:C.Manual -match "Leave 'Show compatible hardware' ticked" -and $script:C.Manual -notmatch 'untick' -and $script:C.Manual -like '*https://board.example/support')

Complete-Tests
