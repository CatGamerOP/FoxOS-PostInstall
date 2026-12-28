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
$sha = 'ab' * 32
function Pack { param($Name, [string[]]$Ids, $Url, [bool]$Signed = $true, $Profile = "$Name.icm", $Date = '2024-01-01') return [pscustomobject]@{ Name = $Name; Url = $Url; Version = '1.0.0.0'; Date = $Date; Signed = $Signed; Profile = $Profile; Ids = $Ids; Files = [pscustomobject]@{ "$Name.icm" = $sha } } }
$script:Lists = @{ AUS = @((Pack 'ASUS PG27AQDM' 'AUS27FD', 'AUS27FE' 'https://dlcdnets.asus.com/a.zip')); SAM = @((Pack 'Samsung LU28R55' 'SAM1017' 'https://downloadcenter.samsung.com/u.exe' $false))
    ACR = @((Pack 'Acer XV272U' 'ACR0001' 'https://global-download.acer.com/x.zip' $true 'x.icm' '2025-01-01'), (Pack 'Acer VG270' 'ACR0001' 'https://global-download.acer.com/v.zip'), (Pack 'Acer ED270' 'ACR0001' 'https://global-download.acer.com/e.zip' $false 'e.icm' '2026-01-01')) }
$script:Asked = @(); $script:Names = @{}; $script:HasProfile = @()
function Get-WebJson { param($Url, $TimeoutSec) $script:Asked += $Url; $m = [regex]::Match($Url, '/(\w+)\.json$').Groups[1].Value; if ($m -eq 'XXX') { throw 'made-up failure' }; if (-not $script:Lists[$m]) { throw 'The remote server returned an error: (404) Not Found.' }; return $script:Lists[$m] }
function Get-MonitorName { param($PnpId) return [string]$script:Names[$PnpId] }
function Get-MonitorColorProfile { param($PnpId) return (Select-ColorProfile -All $script:HasProfile) }
function Look { param($Devs) $script:MonitorLists = @{}; $script:Asked = @(); return (@(Get-MonitorDriverItems -Devices $Devs -Cfg $cfg 6>$null | ForEach-Object { "$($_.Title) [$($_.Source)] $($_.HardwareIds -join ' ')" }) -join ' | ') }
Is 'the package for a monitor' (Look (Mon 'AUS27FD')) 'ASUS PG27AQDM with its color profile [asus.com] MONITOR\AUS27FD'
Is 'two monitors, one package' (Look @((Mon 'AUS27FD'), (Mon 'AUS27FE'))) 'ASUS PG27AQDM with its color profile [asus.com] MONITOR\AUS27FD MONITOR\AUS27FE'
Is '... and the list was read once' ($script:Asked -join ' ') 'https://lists/AUS.json'
Is 'two makers' (Look @((Mon 'AUS27FD'), (Mon 'SAM1017'))) 'ASUS PG27AQDM with its color profile [asus.com] MONITOR\AUS27FD | Samsung LU28R55 color profile [samsung.com] MONITOR\SAM1017'
$script:HasProfile = @('Samsung LU28R55.icm'); Is 'only its color profile can be used, and it is there: not offered again' (Look (Mon 'SAM1017')) ''; $script:HasProfile = @()
Is 'a monitor that has its driver' (Look (Mon 'AUS27FD' 'ASUS' '1.0.0.0')) ''
Is 'not in the list; a maker without a list; the list cannot be read' "$(Look (Mon 'AUS0000'))$(Look (Mon 'BOE0001'))$(Look (Mon 'XXX0001'))" ''
Is 'nothing is asked without a monitor' "$(Look @($none))$($script:Asked)" ''
$acer = Mon 'ACR0001'; $script:Names[$acer.PnpId] = 'VG270'; Is 'one ID for several models: the one with the name of this monitor' (Look $acer) 'Acer VG270 with its color profile [acer.com] MONITOR\ACR0001'
$script:Names[$acer.PnpId] = 'unknown'; Is '... none has it: the newest that Windows installs' (Look $acer) 'Acer XV272U with its color profile [acer.com] MONITOR\ACR0001'
$script:Lists.HTT = @((Pack 'Bad' 'HTT0001' 'http://not-safe/x.zip'), [pscustomobject]@{ Name = 'No files'; Url = 'https://x/y.zip'; Ids = @('HTT0001') }); Is 'entries that are not right are left out' (Look (Mon 'HTT0001')) ''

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
if ($real) { Copy-Item -LiteralPath $real.FullName -Destination "$W\egg\in\hw.cat"; Set-Content -LiteralPath "$W\egg\in\b.inf" -Value "[Version]`r`nCatalogFile=hw.cat"; Ok "signed by Microsoft's hardware program" (Test-MicrosoftSignedInf "$W\egg\in\b.inf") }

function New-Inf { param([string]$Id, [string]$Icm) return "[Version]`r`nSignature=`"`$Windows NT`$`"`r`nClass=Monitor`r`nClassGuid={4d36e96e-e325-11ce-bfc1-08002be10318}`r`nProvider=X`r`nCatalogFile=m.cat`r`nDriverVer=01/02/2024,1.0.0.0`r`n[Manufacturer]`r`nX=X,NTamd64`r`n[X.NTamd64]`r`nX=I,MONITOR\$Id`r`n[I]`r`nAddReg=R`r`n[R]`r`nHKR,,ICMProfile,0,`"$Icm`"`r`n" }
Add-Type -AssemblyName System.IO.Compression.FileSystem
$d = "$W\src"; [void][IO.Directory]::CreateDirectory($d); foreach ($n in 'AUS27FD', 'AUS9999') { Set-Content -LiteralPath "$d\$n.inf" -Value (New-Inf $n "$n.icm") -Encoding ASCII; [IO.File]::WriteAllBytes("$d\$n.icm", $icm) }; [IO.File]::WriteAllBytes("$d\m.cat", $icm); [IO.Compression.ZipFile]::CreateFromDirectory($d, "$W\pack.zip")
$icmSha = (Get-FileHash -LiteralPath "$d\AUS27FD.icm").Hash
$script:DriverNow = '10.0.26100.1'; $script:PnpExit = 0; $script:Ran = @(); $script:Set = @(); $script:Microsoft = $true
function Save-WebFile { param($Url, $Destination, $Headers) return "$W\pack.zip" }
$script:Here = Mon 'AUS27FD'; function Get-DeviceInventory { param($Pnp) return $script:Here }
function Get-DeviceDriver { param($PnpId) return [pscustomobject]@{ DriverVersion = $script:DriverNow; InfName = 'x.inf'; MatchingId = '*PNP09FF' } }
function Get-DeviceProblem { param($PnpId) return 0 }
function Start-Sleep { }
function Test-MicrosoftSignedInf { param($Path) return $script:Microsoft }
function Invoke-Program { param($FilePath, $Arguments, [switch]$Hidden, $TimeoutMinutes) $script:Ran += $Arguments -replace [regex]::Escape($script:WorkRoot), '~'; if (-not $script:PnpExit) { $script:DriverNow = '1.0.0.0'; $script:HasProfile = @('AUS27FD.icm') }; return $script:PnpExit }
function Set-MonitorColorProfile { param($PnpId, $File) $script:Set += "$PnpId $(Split-Path $File -Leaf)"; $script:HasProfile = @(Split-Path $File -Leaf) }
function Install { param([bool]$Microsoft, $Exit = 0, $Sha = $icmSha, $Profile = 'AUS27FD.icm')
    $script:Microsoft = $Microsoft; $script:PnpExit = $Exit; $script:DriverNow = '10.0.26100.1'; $script:HasProfile = @(); $script:Ran = @(); $script:Set = @(); Clear-Results
    $p = Pack 'ASUS PG27AQDM' 'AUS27FD' 'https://dlcdnets.asus.com/a.zip'; $p.Profile = $Profile; $p.Files = [pscustomobject]@{ 'aus27fd.icm' = $Sha }; $script:Lists.AUS = @($p); $script:MonitorLists = @{}
    $i = @(Select-MatchingDrivers -Items @(Get-MonitorDriverItems -Devices $hw.Devices -Cfg $cfg) -Hw $hw 6>$null)[0]; Install-DriverItem -Item $i -Silent 6>$null
    return "$(Get-ResultText)`npnputil: $($script:Ran -join ' ; ')`nset by the app: $($script:Set -join ' ; ')" }
$t = 'Driver: ASUS PG27AQDM with its color profile 1.0.0.0'; $m = 'Generic PnP Monitor AUS27FD'
Is 'signed by Microsoft: its driver, and of a package with many only the file for this monitor' (Install $true) "OK $t`: $m`: driver 1.0.0.0, color profile AUS27FD.icm`npnputil: /add-driver `"~\Extract\pack\AUS27FD.inf`" /install`nset by the app:"
Is 'not signed by Microsoft: only the color profile, and Windows is not even asked' (Install $false) "OK $t`: $m`: color profile AUS27FD.icm (its driver isn't signed by Microsoft, so only the profile was added)`npnputil: `nset by the app: DISPLAY\AUS27FD\1 AUS27FD.icm"
Is 'Windows refuses the driver: the color profile all the same' (Install $true -536870325) "OK $t`: $m`: color profile AUS27FD.icm (Windows refused its driver (pnputil exit code -536870325), so only the profile was added)`npnputil: /add-driver `"~\Extract\pack\AUS27FD.inf`" /install`nset by the app: DISPLAY\AUS27FD\1 AUS27FD.icm"
Is 'the maker has changed the profile, and nobody vouches for it: nothing' (Install $false 0 ('cd' * 32)) "Failed $t`: its driver isn't signed by Microsoft, and its color profile isn't the one this app knows: the maker has changed the package`npnputil: `nset by the app:"
Is '... changed, but signed by Microsoft: fine' ((Install $true 0 ('cd' * 32)) -split "`n")[0] "OK $t`: $m`: driver 1.0.0.0, color profile AUS27FD.icm"
Is 'no color profile in it' ((Install $false 0 $icmSha 'other.icm') -split "`n")[0] "Failed $t`: its driver isn't signed by Microsoft, and it has no color profile"

# ---------------- a color profile picked by hand
foreach ($c in @('nobody has picked one', @('a.icm', 'b.icm'), @(), $false, 'b.icm', $false), @('none at all', @(), @(), $false, '', $false), @('picked by hand', @('a.icm'), @('x.icm', 'mine.icm'), $true, 'mine.icm', $true), @('picked once, but the box is off', @('a.icm'), @('mine.icm'), $false, 'a.icm', $false), @('the box is on, but nothing is picked', @('a.icm'), @(''), $true, 'a.icm', $false)) {
    $p = Select-ColorProfile -All $c[1] -Mine $c[2] -UseMine $c[3]; Is "profile: $($c[0])" "$($p.Name) $($p.ByHand)" "$($c[4]) $($c[5])"
}
function Get-MonitorColorProfile { param($PnpId) return (Select-ColorProfile -All 'maker.icm' -Mine 'mine.icm' -UseMine $true) }
Is 'picked by hand: it stays, and the result says so' (Get-MonitorColorText 'x') 'the color profile you have picked yourself stays (mine.icm)'

Complete-Tests
