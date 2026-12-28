# Monitors: which maker's package is for which one, Samsung's archives, what is installed when Windows would refuse the driver, and that a color
# profile picked by hand stays. With made-up monitors, lists and packages: nothing is downloaded, and no color profile of this PC is touched.
. "$PSScriptRoot\lib\TestHelpers.ps1" -Name 'monitor'
. "$PSScriptRoot\lib\FakeDevices.ps1"
$W = $script:Tmp; $cfg = [pscustomobject]@{ ListUrl = 'https://lists/{0}.json' }
function Mon { param([string]$Id, [string]$Prov = 'Microsoft', $Ver = '10.0.26100.1', [string]$At = '1') Dev "Generic PnP Monitor $Id" "DISPLAY\$Id\$At" @("MONITOR\$Id") @('*PNP09FF') -Prov $Prov -Ver $Ver -Date '2006-06-21' -Inf 'monitor.inf' }

# ---------------- which monitor is it
Is 'its ID' (Get-MonitorId (Mon 'AUS27FD')) 'AUS27FD'
$none = Mon 'DEFAULT_MONITOR'
Ok 'without a graphics driver nobody knows what is connected: not looked up' ((Get-MonitorId $none) -eq '' -and -not (Test-CatalogDevice $none) -and (Test-CatalogDevice (Mon 'AUS27FD')))
function Edid { param([string]$Name, [int]$At = 72) $e = New-Object byte[] 256; if ($Name) { $e[$At + 3] = 0xFC; $t = [Text.Encoding]::ASCII.GetBytes($Name.PadRight(13).Substring(0, 13)); [Array]::Copy($t, 0, $e, $At + 5, 13) }; return , $e }
foreach ($c in @('PG27AQDM', "PG27AQDM`n"), @('LG ULTRAGEAR', "LG ULTRAGEAR`n"), @('Odyssey G80SD', 'Odyssey G80SD'), @('', '')) { foreach ($at in 54, 108) { Is "its name '$($c[0])' at $at" (Get-EdidName (Edid $c[1] $at)) $c[0] } }
Ok 'no EDID, or half of one' ((Get-EdidName $null) -eq '' -and (Get-EdidName ([byte[]](1, 2, 3))) -eq '')

# ---------------- the lists of the makers' packages
function Pack { param($Name, [string[]]$Ids, $Url, [bool]$Driver = $true, $Profile = "$Name.icm", $Date = '2024-01-01') return [pscustomobject]@{ Name = $Name; Url = $Url; Version = '1.0.0.0'; Date = $Date; Driver = $Driver; Profile = $Profile; ProfileSha256 = 'ab' * 32; Ids = $Ids; Says = @($Name) } }
$script:Lists = @{ AUS = @((Pack 'ASUS PG27AQDM' 'AUS27FD', 'AUS27FE' 'https://dlcdnets.asus.com/a.zip')); SAM = @((Pack 'Samsung LU28R55' 'SAM1017' 'https://downloadcenter.samsung.com/u.exe' $false))
    ACR = @((Pack 'Acer XV272U' 'ACR0001' 'https://global-download.acer.com/x.zip' $true 'x.icm' '2025-01-01'), (Pack 'Acer VG270' 'ACR0001' 'https://global-download.acer.com/v.zip'), (Pack 'Acer ED270' 'ACR0001' 'https://global-download.acer.com/e.zip' $false 'e.icm' '2026-01-01')) }
$script:Asked = @(); $script:Names = @{}; $script:HasProfile = @()
function Get-WebJson { param($Url, $TimeoutSec) $script:Asked += $Url; $m = [regex]::Match($Url, '/(\w+)\.json$').Groups[1].Value; if ($m -eq 'XXX') { throw 'made-up failure' }; if (-not $script:Lists[$m]) { throw 'The remote server returned an error: (404) Not Found.' }; return $script:Lists[$m] }
function Get-MonitorName { param($PnpId) return [string]$script:Names[$PnpId] }
function Get-MonitorColorProfile { param($PnpId) return (Select-ColorProfile -All $script:HasProfile) }
function Look { param($Devs) $script:MonitorLists = @{}; $script:Asked = @(); return (@(Get-MonitorDriverItems -Devices $Devs -Cfg $cfg 6>$null | ForEach-Object { "$($_.Title) [$($_.Source)] $($_.HardwareIds -join ' ')" }) -join ' | ') }
Is 'the package for a monitor' (Look (Mon 'AUS27FD')) 'ASUS PG27AQDM + color profile [ASUS] MONITOR\AUS27FD'
Is 'two monitors, one package' (Look @((Mon 'AUS27FD'), (Mon 'AUS27FE'))) 'ASUS PG27AQDM + color profile [ASUS] MONITOR\AUS27FD MONITOR\AUS27FE'
Is '... and the list was read once' ($script:Asked -join ' ') 'https://lists/AUS.json'
Is 'two makers' (Look @((Mon 'AUS27FD'), (Mon 'SAM1017'))) 'ASUS PG27AQDM + color profile [ASUS] MONITOR\AUS27FD | Samsung LU28R55 (color profile only) [Samsung] MONITOR\SAM1017'
$script:HasProfile = @('Samsung LU28R55.icm'); Is 'only its color profile can be used, and it is there: not offered again' (Look (Mon 'SAM1017')) ''; $script:HasProfile = @()
Is 'a monitor that has its driver' (Look (Mon 'AUS27FD' 'ASUS' '1.0.0.0')) ''
Is 'not in the list; a maker without a list; the list cannot be read' "$(Look (Mon 'AUS0000'))$(Look (Mon 'BOE0001'))$(Look (Mon 'XXX0001'))" ''
Is 'nothing is asked without a monitor' "$(Look @($none))$($script:Asked)" ''
$acer = Mon 'ACR0001'; $script:Names[$acer.PnpId] = 'VG270'; Is 'one ID for several models: the one with the name of this monitor' (Look $acer) 'Acer VG270 + color profile [Acer] MONITOR\ACR0001'
$script:Names[$acer.PnpId] = 'Predator'; Is '... it only gives a family name: the newest that Windows installs' (Look $acer) 'Acer XV272U + color profile [Acer] MONITOR\ACR0001'
$script:Names[$acer.PnpId] = 'CB242Y'; Is '... it is none of them: nothing, a wrong color profile is worse than none' (Look $acer) ''
foreach ($c in @('AUS2723', 'VG27A', 'ASUS VG27AQ', 205, $true), @('ACI22C3', 'ASUS VP228', 'ASUS VP228', 300, $true), @('AOC2401', '24B1W', 'AOC C24G1 AOC 24G1WG4', 2, $false), @('AOC2402', '24G2W1G9', 'AOC 24G2W1G4', 7, $false), @('AOC2402', '24G2WG3-', 'AOC 24G2W1G4', 5, $false), @('AOC2402', '24G2WG3-', 'AOC C24G2AE AOC 24G2WG3-', 300, $true),
    @('SAM105C', 'LC27G7xT', 'Samsung C27G75xT', 5, $true), @('SAM71AC', 'LS49AG95', 'Samsung S49AG95xN', 207, $true), @('SAM7181', 'G50A', 'Samsung G50A_S27AG50xN', 300, $true), @('PHLC156', 'PHL 273V7', 'Philips 273V7QSB', 205, $true), @('MSI3CA8', 'MAG274QRF', 'MSI MAG274QRF-QD', 209, $true), @('MSI3CA8', 'MAG272QR', 'MSI MAG274QRF', 5, $false),
    @('GSM5BD3', 'LG ULTRAGEAR', 'LG 27GP850', 0, $true), @('AOC2403', 'AOC', 'AOC 24B36H3', 0, $false), @('DELA196', 'S2721QS', 'Digital Flat Panel', 0, $true), @('BNQ7F83', 'ZOWIE XL LCD', 'BenQ XL2546K', 0, $true)) {
    Is "$($c[0]) calls itself $($c[1]), the driver is for $($c[2])" "$(Get-ModelMatch (Get-ModelWords $c[1]) $c[2]) $(Test-ModelMatch $c[0] (Get-ModelWords $c[1]) $c[2])" "$($c[3]) $($c[4])" }
$script:Lists.AOC = @((Pack 'AOC 24G2' 'AOC2402' 'https://www.aoc.com/api/asset/pi1?ext=zip')); $script:Lists.AOC[0].Says = @('AOC 24G2W1G4'); $aoc = Mon 'AOC2402'
$script:Names[$aoc.PnpId] = '24G2W1G8'; Is 'sold under the same name, but another model' (Look $aoc) ''; $script:Names[$aoc.PnpId] = '24G2W1G4'; Is '... the right one' (Look $aoc) 'AOC 24G2W1G4 + color profile [AOC] MONITOR\AOC2402'
Is 'names without a model' ((Get-ModelWords 'LG ULTRAGEAR', 'Odyssey G5', 'LG HDR 4K', 'HDMI1', 'DisplayPort1 HDR', 'USB Type-C1', '') -join ' ') ''
Is 'a connector next to one' ((Get-ModelWords 'Dell S2719DGF(HDMI1_HDMI1.4),Dell S2719DGF(DisplayPort1)') -join ' ') 'S2719DGF'
$script:Lists.PHL = @((Pack 'Philips 273V7QSB / 273V7QDSB' 'PHLC156' 'https://gz-dlsw.tpv-tech.com/p.zip')); $phl = Mon 'PHLC156'; $script:Names[$phl.PnpId] = 'PHL 273V7'; Is 'the title: maker and the name of this monitor' (Look $phl) 'Philips 273V7 + color profile [Philips] MONITOR\PHLC156'
$script:Lists.HTT = @((Pack 'Bad' 'HTT0001' 'http://not-safe/x.zip'), [pscustomobject]@{ Name = 'No address'; Ids = @('HTT0001') }); Is 'entries that are not right are left out' (Look (Mon 'HTT0001')) ''

# those nothing was found for, with the page of their maker
$cfg | Add-Member -NotePropertyName Makers -NotePropertyValue ([pscustomobject]@{ GBT = [pscustomobject]@{ Name = 'Gigabyte'; Url = 'https://g/' }; AUS = [pscustomobject]@{ Name = 'ASUS'; Url = 'https://a/' } })
$bare = { param($Devs, $Covered) @(Get-MonitorsWithoutDriver -Devices $Devs -Covered $Covered -Cfg $cfg | ForEach-Object { "$($_.Name) $($_.Maker) $($_.Url)" }) -join ' | ' }
Is 'without a driver: only monitors by a maker with a page, that none was found for' (& $bare @((Mon 'GBT2709'), (Mon 'AUS27FD'), (Mon 'BOE0A1B'), $none, (Mon 'GBT270D' 'Gigabyte' '1.0.0.0')) @('DISPLAY\AUS27FD\1')) 'Generic PnP Monitor GBT2709 Gigabyte https://g/'
$script:HasProfile = @('x.icm'); Is '... nor when its color profile is there' (& $bare @(Mon 'GBT2709')) ''; $script:HasProfile = @()

# offered and ticked like any other driver, together with what Microsoft's catalog has
$hw = [pscustomobject]@{ CpuVendor = 'Other'; HasNvidia = $true; HasAmdGpu = $false; Devices = @(Mon 'AUS27FD') }; $script:MonitorLists = @{}
$items = @(Get-MonitorDriverItems -Devices $hw.Devices -Cfg $cfg); $it = @(Select-MatchingDrivers -Items $items -Hw $hw 6>$null)[0]
Ok 'offered and ticked, without reading its package on the website first' ($it.Recommended -and $it.Reason -match "Windows' generic driver$" -and $it.Installed -eq 'Windows generic' -and -not (Test-ScannablePackage $it))
$cat = New-DriverItem -Title 'ASUS monitor' -Version '1.0.0.5' -Date ([datetime]'2025-01-01') -Url 'https://x/y.cab' -Source 'catalog' -Category 'Monitor'; $cat.HardwareIds = @('MONITOR\AUS27FD')
Is 'a newer one in the catalog wins' (@(Select-MatchingDrivers -Items ($items + $cat) -Hw $hw 6>$null | ForEach-Object Source) -join ' ') 'catalog'

# ---------------- Samsung's archives (.egg at the end of an .exe)
$le = { param($N, $Size) , ([BitConverter]::GetBytes([uint64]$N)[0..($Size - 1)]) }
function Add-Egg {
    param($Out, [string]$Name, [byte[]]$Data, [int]$Method = 1, [int]$Blocks = 1, [switch]$Wide)
    $w = { param($B) $Out.Write([byte[]]$B, 0, @($B).Count) }
    & $w (0xE3, 0x90, 0x85, 0x0A); & $w (& $le 1 4); & $w (& $le $Data.Length 8)
    & $w (0x0B, 0x95, 0x86, 0x2C); & $w 0; & $w (& $le 9 2); & $w (1..9)   # another field: the date
    $n = [Text.Encoding]::UTF8.GetBytes($Name); & $w (0xAC, 0x91, 0x85, 0x0A); & $w $(if ($Wide) { 1 } else { 0 }); & $w (& $le $n.Length $(if ($Wide) { 4 } else { 2 })); & $w $n; & $w (0x22, 0x82, 0xE2, 0x08)
    $part = [math]::Ceiling($Data.Length / $Blocks)
    for ($i = 0; $i -lt $Blocks; $i++) {
        $raw = [byte[]]$Data[($i * $part)..([math]::Min($Data.Length, ($i + 1) * $part) - 1)]; $packed = $raw
        if ($Method -eq 1) { $ms = New-Object IO.MemoryStream; $ds = New-Object IO.Compression.DeflateStream($ms, [IO.Compression.CompressionMode]::Compress, $true); $ds.Write($raw, 0, $raw.Length); $ds.Dispose(); $packed = $ms.ToArray() }
        & $w (0x13, 0x0C, 0xB5, 0x02); & $w ($Method, 0); & $w (& $le $raw.Length 4); & $w (& $le $packed.Length 4); & $w (& $le 0 4); & $w (0x22, 0x82, 0xE2, 0x08); & $w $packed
    }
}
$inf = [Text.Encoding]::ASCII.GetBytes("[Version]`r`n" + ("; a longer text`r`n" * 200)); $icm = [byte[]](0..255)
$ms = New-Object IO.MemoryStream; $ms.Write([byte[]](0x4D, 0x5A) + (New-Object byte[] 5000), 0, 5002)
Add-Egg $ms 'Samsung\C27.inf' $inf 1 3; Add-Egg $ms '..\..\C27.icm' $icm 0 1 -Wide; Add-Egg $ms 'c27.cat' $icm; Add-Egg $ms 'Samsung_Installer.exe' $icm; [IO.File]::WriteAllBytes("$W\s.exe", $ms.ToArray())
$ok = Expand-EggArchive -Path "$W\s.exe" -Destination "$W\egg\in"
Is 'archive: only what a driver consists of, and nothing outside the folder' "$ok $(@(Get-ChildItem -LiteralPath "$W\egg" -Recurse -File | ForEach-Object { $_.FullName.Substring("$W\egg\".Length) } | Sort-Object) -join ' ')" 'True in\c27.cat in\C27.icm in\C27.inf'
Ok 'archive: every byte is right' ([Convert]::ToBase64String([IO.File]::ReadAllBytes("$W\egg\in\C27.inf")) -eq [Convert]::ToBase64String($inf) -and [Convert]::ToBase64String([IO.File]::ReadAllBytes("$W\egg\in\C27.icm")) -eq [Convert]::ToBase64String($icm))
[IO.File]::WriteAllBytes("$W\cut.exe", $ms.ToArray()[0..5200]); Ok 'archive: cut off, or none at all' (-not (Expand-EggArchive -Path "$W\cut.exe" -Destination "$W\cut" 6>$null) -and -not (Expand-EggArchive -Path "$script:AppDir\FoxOS.ico" -Destination "$W\cut"))
$ms = New-Object IO.MemoryStream; Add-Egg $ms 'x.inf' $inf 3; [IO.File]::WriteAllBytes("$W\azo.exe", $ms.ToArray()); Ok 'archive: packed in an unknown way' (-not (Expand-EggArchive -Path "$W\azo.exe" -Destination "$W\azo" 6>$null))

# ---------------- installing: the driver, or only the color profile
Set-Content -LiteralPath "$W\egg\in\a.inf" -Value "[Version]`r`nCatalogFile.NTamd64 = `"c27.cat`" ; x"
Ok 'signed? not without a catalog, and not with one that is no signature' (-not (Test-MicrosoftSignedInf "$W\egg\in\C27.inf") -and -not (Test-MicrosoftSignedInf "$W\egg\in\a.inf"))
$real = Get-ChildItem "$env:windir\System32\CatRoot\{F750E6C3-38EE-11D1-85E5-00C04FC295EE}" -Filter *.cat -ErrorAction SilentlyContinue | Where-Object { (Get-FileSigner $_.FullName).By -eq 'Microsoft Windows Hardware Compatibility Publisher' } | Select-Object -First 1
$signed = [bool]$real; if ($signed) { Copy-Item -LiteralPath $real.FullName -Destination "$W\egg\in\ASUS XG27.cat"; Set-Content -LiteralPath "$W\egg\in\b.inf" -Value "[Version]`r`nCatalogFile = ASUS XG27.cat   ; a name with a space"; Ok "signed by Microsoft's hardware program" (Test-MicrosoftSignedInf "$W\egg\in\b.inf") }

# ---------------- what an .inf says: its color profile, and whether it brings a program along
$full = "[Version]`r`nCatalogFile = ASUS XG27.cat`r`n[Manufacturer]`r`n%M%=Asus,NTx86,NTamd64.10.0...16299`r`n[Asus.NTx86]`r`n%D%=Old,Monitor\AUS0001`r`n[Asus.NTamd64.10.0...16299]`r`n%D% = Dp.Install, Monitor\%Id%`r`n%D%=Hdmi.Install,Monitor\AUS0002`r`n[Dp.Install]`r`nAddReg = Dp.Reg, `"Max Res`"`r`n[Hdmi.Install.NTamd64]`r`nAddReg=Hdmi.Reg`r`n[Hdmi.Install]`r`nAddReg=Dp.Reg`r`n[Dp.Install.Services]`r`nAddService = monitor, 2, Svc`r`n[Svc]`r`nServiceBinary = %12%\monitor.sys`r`n" +
    "[Old]`r`nAddReg=Old.Reg`r`n[Old.Reg]`r`nHKR,,ICMProfile,0,old.icm`r`n[Dp.Reg]`r`nHKR,,ICMProfile,0x10000,`"P3; wide.icm`", `"sRGB.icm`" ; two of them`r`nHKR,`"`",ICMProfileAC,0,%Hdr%`r`n[Hdmi.Reg]`r`nHKR,,ICMProfileAC, \`r`n  0, hdmi.icm`r`n[Strings]`r`nM=`"ASUS`"`r`nD=`"XG27`"`r`nId=AUS0001`r`nHdr=`"hdr.icm`"`r`n"
[IO.File]::WriteAllText("$W\egg\in\full.inf", $full)
$at = { param($Id, [switch]$Hdr) Get-InfColorProfile -Path "$W\egg\in\full.inf" -HardwareId $Id -Hdr:$Hdr }
Is 'the profile: of this processor''s section, the last of several, names from the end of the file' "$(& $at 'MONITOR\AUS0001') $(& $at 'MONITOR\AUS0001' -Hdr)" 'sRGB.icm hdr.icm'
Is '... a section for 64 bit goes first; a long line in two parts' "'$(& $at 'MONITOR\AUS0002')' $(& $at 'MONITOR\AUS0002' -Hdr)" "'' hdmi.icm"
Is '... a monitor that is not in it' (& $at 'MONITOR\AUS0003') ''
if ($signed) {
    Is 'nothing but a driver (Windows'' own service for monitors is fine)' (Get-MonitorInfProblem "$W\egg\in\full.inf") ''
    foreach ($c in @('a service of its own', 'AddService = DisplayWidgetCenterInstallService, 0x800, X'), @('an app from the Store', 'AddSoftware=UWPAppxInstall,, UWPAppx_Inst'), @('a component', 'AddComponent = X,,Y'), @('a program file', 'CopyFiles=@Setup.exe')) {
        [IO.File]::WriteAllText("$W\egg\in\more.inf", $full.Replace('AddService = monitor, 2, Svc', "AddService = monitor, 2, Svc`r`n$($c[1])")); Is "it brings along $($c[0])" (Get-MonitorInfProblem "$W\egg\in\more.inf") 'its driver would also install a program'
    }
}
Is 'not signed by Microsoft' (Get-MonitorInfProblem "$W\egg\in\a.inf") "its driver isn't signed by Microsoft"

function New-Inf { param([string]$Id, [string]$Icm) return "[Version]`r`nSignature=`"`$Windows NT`$`"`r`nClass=Monitor`r`nClassGuid={4d36e96e-e325-11ce-bfc1-08002be10318}`r`nProvider=X`r`nCatalogFile=m.cat`r`nDriverVer=01/02/2024,1.0.0.0`r`n[Manufacturer]`r`nX=X,NTamd64`r`n[X.NTamd64]`r`nX=I,MONITOR\$Id`r`n[I]`r`nAddReg=R`r`n[R]`r`nHKR,,ICMProfile,0,`"$Icm`"`r`n" }
Add-Type -AssemblyName System.IO.Compression.FileSystem
$d = "$W\src"; [void][IO.Directory]::CreateDirectory($d); foreach ($n in 'AUS27FD', 'AUS9999') { Set-Content -LiteralPath "$d\$n.inf" -Value (New-Inf $n "$n.icm") -Encoding ASCII; [IO.File]::WriteAllBytes("$d\$n.icm", $icm) }; [IO.File]::WriteAllBytes("$d\m.cat", $icm); [IO.Compression.ZipFile]::CreateFromDirectory($d, "$W\pack.zip")
$icmSha = (Get-FileHash -LiteralPath "$d\AUS27FD.icm").Hash
$script:DriverNow = '10.0.26100.1'; $script:PnpExit = 0; $script:Started = @(); $script:Ran = @(); $script:Set = @(); $script:Microsoft = $true
function Save-WebFile { param($Url, $Destination, $Headers) return $script:From }
$script:Here = Mon 'AUS27FD'; function Get-DeviceInventory { param($Pnp) return $script:Here }
function Get-DeviceDriver { param($PnpId) return [pscustomobject]@{ DriverVersion = $script:DriverNow; InfName = 'x.inf'; MatchingId = '*PNP09FF' } }
function Get-DeviceProblem { param($PnpId) return 0 }
function Start-Sleep { }
function Get-MonitorInfProblem { param($Path) if (-not $script:Microsoft) { return "its driver isn't signed by Microsoft" }; return '' }
function Invoke-Program { param($FilePath, $Arguments, [switch]$Hidden, $TimeoutMinutes) $script:Started += Split-Path $FilePath -Leaf; $script:Ran += $Arguments -replace [regex]::Escape($script:WorkRoot), '~'; if (-not $script:PnpExit) { $script:DriverNow = '1.0.0.0'; $script:HasProfile = @('AUS27FD.icm') }; return $script:PnpExit }
function Set-MonitorColorProfile { param($PnpId, $File) $script:Set += "$PnpId $(Split-Path $File -Leaf)"; $script:HasProfile = @(Split-Path $File -Leaf) }
function Install { param([bool]$Microsoft, $Exit = 0, $Sha = $icmSha, [string]$From)
    $script:Microsoft = $Microsoft; $script:PnpExit = $Exit; $script:DriverNow = '10.0.26100.1'; $script:HasProfile = @(); $script:Ran = @(); $script:Set = @(); Clear-Results
    $p = Pack 'ASUS PG27AQDM' 'AUS27FD' 'https://dlcdnets.asus.com/a.zip'; $p.ProfileSha256 = $Sha; $script:Lists.AUS = @($p); $script:MonitorLists = @{}; $script:From = if ($From) { $From } else { "$W\pack.zip" }
    $i = @(Select-MatchingDrivers -Items @(Get-MonitorDriverItems -Devices $hw.Devices -Cfg $cfg) -Hw $hw 6>$null)[0]; Install-DriverItem -Item $i -Silent 6>$null
    return "$(Get-ResultText)`npnputil: $($script:Ran -join ' ; ')`nset by the app: $($script:Set -join ' ; ')" }
$t = 'Driver: ASUS PG27AQDM + color profile 1.0.0.0'; $m = 'Generic PnP Monitor AUS27FD'
Is 'signed by Microsoft: its driver, and of a package with many only the file for this monitor' (Install $true) "OK $t`: $m`: driver 1.0.0.0, color profile AUS27FD.icm`npnputil: /add-driver `"~\Extract\pack\AUS27FD.inf`" /install`nset by the app:"
Is 'not signed by Microsoft: only the color profile, and Windows is not even asked' (Install $false) "OK $t`: $m`: color profile AUS27FD.icm (its driver isn't signed by Microsoft, so only the profile was added)`npnputil: `nset by the app: DISPLAY\AUS27FD\1 AUS27FD.icm"
Is 'Windows refuses the driver: the color profile all the same' (Install $true -536870325) "OK $t`: $m`: color profile AUS27FD.icm (Windows refused its driver (pnputil exit code -536870325), so only the profile was added)`npnputil: /add-driver `"~\Extract\pack\AUS27FD.inf`" /install`nset by the app: DISPLAY\AUS27FD\1 AUS27FD.icm"
Is 'the maker has changed the profile, and nobody vouches for it: nothing' (Install $false 0 ('cd' * 32)) "Failed $t`: its driver isn't signed by Microsoft, and its color profile isn't the one this app knows: the maker has changed the package`npnputil: `nset by the app:"
Is '... changed, but signed by Microsoft: fine' ((Install $true 0 ('cd' * 32)) -split "`n")[0] "OK $t`: $m`: driver 1.0.0.0, color profile AUS27FD.icm"
Remove-Item -LiteralPath "$d\AUS27FD.icm"; [IO.Compression.ZipFile]::CreateFromDirectory($d, "$W\bare.zip")
Is 'no color profile in it' ((Install $false 0 $icmSha "$W\bare.zip") -split "`n")[0] "Failed $t`: its driver isn't signed by Microsoft, and it has no color profile"

# Real packages: a zip in the zip (ASUS), files of a Mac next to the real ones (AOC), addresses without a file name (LG), an installer only.
[IO.File]::WriteAllBytes("$d\AUS27FD.icm", $icm); $mac = "$W\mac"; [void][IO.Directory]::CreateDirectory("$mac\__MACOSX"); [IO.File]::WriteAllBytes("$mac\__MACOSX\._AUS27FD.inf", $icm); foreach ($n in 'AUS27FD.inf', 'AUS27FD.icm', 'm.cat') { Copy-Item -LiteralPath "$d\$n" -Destination $mac }
[IO.Compression.ZipFile]::CreateFromDirectory($mac, "$W\mac.zip"); $out = "$W\outer"; [void][IO.Directory]::CreateDirectory("$out\logs"); Copy-Item -LiteralPath "$W\mac.zip" -Destination "$out\Signed_1152921505.zip"; [IO.Compression.ZipFile]::CreateFromDirectory($out, "$W\outer.zip")
$good = "OK $t`: $m`: driver 1.0.0.0, color profile AUS27FD.icm"
Is 'files of a Mac in the package are not given to Windows' (Install $true 0 $icmSha "$W\mac.zip") "$good`npnputil: /add-driver `"~\Extract\mac\*.inf`" /install`nset by the app:"
Is 'a zip in the zip' ((Install $true 0 $icmSha "$W\outer.zip") -split "`n")[0] $good
$e = "$W\setup"; [void][IO.Directory]::CreateDirectory($e); [IO.File]::WriteAllBytes("$e\Setup.exe", $icm); [IO.Compression.ZipFile]::CreateFromDirectory($e, "$W\setup.zip")
$script:Started = @(); Is 'only an installer in it: failed' ((Install $true 0 $icmSha "$W\setup.zip") -split "`n")[0] "Failed $t`: no driver could be taken out of its package"
Ok '... which is only looked into, never started' ($script:Started -contains 'tar.exe' -and $script:Started -notcontains 'Setup.exe')
$n1 = Get-MonitorFileName (Pack 'LG A' 'GSM5B80' 'https://gscs-b2c.lge.com/downloadFile?fileId=abc'); $n2 = Get-MonitorFileName (Pack 'LG B' 'GSM5B80' 'https://gscs-b2c.lge.com/downloadFile?fileId=abd'); $n3 = Get-MonitorFileName (Pack 'S' 'SAM0001' 'https://downloadcenter.samsung.com/content/DR/1/X.exe')
Ok "names for files without one ($n1, $n3)" ($n1 -match '^monitor-GSM5B80-[0-9A-F]{8}\.zip$' -and $n1 -ne $n2 -and $n3 -match '^monitor-SAM0001-[0-9A-F]{8}\.exe$')

# ---------------- a color profile picked by hand
foreach ($c in @('nobody has picked one', @('a.icm', 'b.icm'), @(), $false, 'b.icm', $false), @('none at all', @(), @(), $false, '', $false), @('picked by hand', @('a.icm'), @('x.icm', 'mine.icm'), $true, 'mine.icm', $true), @('picked once, but the box is off', @('a.icm'), @('mine.icm'), $false, 'a.icm', $false), @('the box is on, but nothing is picked', @('a.icm'), @(''), $true, 'a.icm', $false)) {
    $p = Select-ColorProfile -All $c[1] -Mine $c[2] -UseMine $c[3]; Is "profile: $($c[0])" "$($p.Name) $($p.ByHand)" "$($c[4]) $($c[5])"
}
function Get-MonitorColorProfile { param($PnpId) return (Select-ColorProfile -All 'maker.icm' -Mine 'mine.icm' -UseMine $true) }
Is 'picked by hand: it stays, and the result says so' (Get-MonitorColorText 'x') 'the color profile you have picked yourself stays (mine.icm)'
function Get-MonitorColorProfile { param($PnpId) return (Select-ColorProfile -Hdr 'hdr.icm') }
Is 'only one for HDR: the result says what it is for' (Get-MonitorColorText 'x') 'color profile hdr.icm, which Windows uses with HDR and automatic color management'

Complete-Tests
