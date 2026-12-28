# Monitors: which maker's package is for which one, Samsung's archives, what is installed when Windows would refuse the driver, and that a color
# profile picked by hand stays. With made-up monitors, lists and packages: nothing is downloaded, and no color profile of this PC is touched.
. "$PSScriptRoot\lib\TestHelpers.ps1" -Name 'monitor'
. "$PSScriptRoot\lib\FakeDevices.ps1"
$W = $script:Tmp; $named = { param($Name) [pscustomobject]@{ Name = $Name; Url = "https://$($Name.ToLowerInvariant())/" } }
$cfg = [pscustomobject]@{ ListUrl = 'https://lists/{0}.json'; Makers = [pscustomobject]@{ AUS = & $named 'ASUS'; SAM = & $named 'Samsung'; GSM = & $named 'LG'; AOC = & $named 'AOC'; PHL = & $named 'Philips'; GBT = & $named 'Gigabyte'; XXX = & $named 'Broken' } }
function Mon { param([string]$Id, [string]$Prov = 'Microsoft', $Ver = '10.0.26100.1', [string]$At = '1') Dev "Generic PnP Monitor $Id" "DISPLAY\$Id\$At" @("MONITOR\$Id") @('*PNP09FF') -Prov $Prov -Ver $Ver -Date '2006-06-21' -Inf 'monitor.inf' }

# ---------------- which monitor is it: its ID, and what it says about itself
Is 'its ID' "$(Get-MonitorId (Mon 'AUS27FD')) $(Get-MonitorId (Mon 'MSI3CA8'))" 'AUS27FD MSI3CA8'
$none = Mon 'DEFAULT_MONITOR'
Ok 'without a graphics driver nobody knows what is connected: not looked up' ((Get-MonitorId $none) -eq '' -and -not (Test-CatalogDevice $none) -and (Test-CatalogDevice (Mon 'AUS27FD')))
$wide = 0.68, 0.32, 0.265, 0.69, 0.15, 0.06; $srgb = 0.64, 0.33, 0.3, 0.6, 0.15, 0.06; $nano = 0.67, 0.32, 0.24, 0.67, 0.15, 0.06   # red, green and blue of three kinds of monitors
function Edid {
    param([string]$Name, [int]$At = 72, [double[]]$Colors)
    $e = New-Object byte[] 256
    if ($Name) { $e[$At + 3] = 0xFC; $t = [Text.Encoding]::ASCII.GetBytes($Name.PadRight(13).Substring(0, 13)); [Array]::Copy($t, 0, $e, $At + 5, 13) }
    if ($Colors) { $v = @($Colors | ForEach-Object { [int]($_ * 1024) }); foreach ($i in 0..5) { $e[27 + $i] = $v[$i] -shr 2; $n = $v[$i] -band 3; if ($i -lt 4) { $e[25] = $e[25] -bor ($n -shl (6 - 2 * $i)) } else { $e[26] = $e[26] -bor ($n -shl (14 - 2 * $i)) } } }
    return , $e
}
foreach ($c in @('PG27AQDM', "PG27AQDM`n"), @('LG ULTRAGEAR', "LG ULTRAGEAR`n"), @('Odyssey G80SD', 'Odyssey G80SD'), @('', '')) { foreach ($at in 54, 108) { Is "its name '$($c[0])' at $at" (ConvertFrom-Edid (Edid $c[1] $at)).Name $c[0] } }
$e = Edid 'X' 72 $wide; $e[21] = 60; $e[22] = 34; Is 'its size: 60 x 34 cm are 27 inches; unknown' "$([math]::Round((ConvertFrom-Edid $e).Inch, 1)) $((ConvertFrom-Edid (Edid 'X')).Inch)" '27.2 0'
foreach ($set in $wide, $srgb, $nano) { $got = (ConvertFrom-Edid (Edid 'X' 72 $set)).Colors; Ok "its colors $set (read: $got)" (@($got).Count -eq 6 -and -not @(0..5 | Where-Object { [math]::Abs($got[$_] - $set[$_]) -gt 0.001 }).Count) }
Is 'no EDID, half of one, or colors that make no sense' (@($null, ([byte[]](1, 2, 3)), (Edid '')) | ForEach-Object { $i = ConvertFrom-Edid $_; "'$($i.Name)' $($null -eq $i.Colors)" } | Select-Object -Unique) "'' True"
Ok 'a monitor that is not there' ((Get-MonitorInfo 'DISPLAY\FOX0000\1').Name -eq '')

# ---------------- the model in a name
foreach ($c in @('LG ULTRAGEAR', 'GSM5BD3', ''), @('Odyssey G5', 'SAM71AC', ''), @('LG HDR 4K', 'GSM7750', ''), @('HDMI1', 'DEL0001', ''), @('DisplayPort1 HDR', 'DEL0001', ''), @('USB Type-C1', 'DEL0001', ''), @('', 'GSM5BD3', ''), @('PHL 273V7', 'PHLC156', '273V7'), @('Odyssey G80SD', 'SAM7430', 'G80SD'), @('Dell S2719DGF(HDMI1_HDMI1.4)', 'DEL4001', 'S2719DGF'), @('ASUS VG27AQL1A', 'AUS2722', 'VG27AQL1A'),
    @('24G2WG3-', 'AOC2402', '24G2WG3'), @('MAG274QRF-QD', 'MSI3CA8', 'MAG274QRF-QD'), @('LC27G7xT', 'SAM105C', 'C27G7?T'), @('LS49AG95xN', 'SAM71AC', 'S49AG95?N'), @('ZOWIE XL2546x', 'BNQ7F83', 'XL2546X'), @('LEN L27q-30', 'LEN66E7', 'L27Q-30')) { Is "model in '$($c[0])' ($($c[1]))" ((Get-ModelWords $c[0] $c[1]) -join ' ') $c[2] }
foreach ($c in @('AUS2723', 'VG27A', 'ASUS VG27AQ', 205), @('ACI22C3', 'ASUS VP228', 'ASUS VP228', 300), @('AOC2401', '24B1W', 'AOC 24G1WG4', 2), @('AOC2402', '24G2W1G9', 'AOC 24G2W1G4', 7), @('SAM105C', 'LC27G7xT', 'C27G75T', 300), @('SAM105C', 'LC27G7xT', 'C32G75T', 1), @('SAM71AC', 'LS49AG95', 'S49AG95xN', 207), @('PHLC156', 'PHL 273V7', 'Philips 273V7QSB', 205),
    @('MSI3CA8', 'MAG274QRF', 'MSI MAG274QRF-QD', 209), @('MSI3CA8', 'MAG272QR', 'MSI MAG274QRF', 5), @('GSM5BD3', 'LG ULTRAGEAR', 'LG 27GP850', 0)) { Is "$($c[1]) and $($c[2])" (Get-ModelMatch (Get-ModelWords $c[1] $c[0]) (Get-ModelWords $c[2] $c[0])) $c[3] }
# In the Update Catalog only the name can be looked at: its packages aren't unpacked before they are picked.
foreach ($c in @('DELA196', 'S2721QS', 'Dell S2721QS', $true), @('DELA196', 'S2721QS', 'Dell U2720Q', $false), @('DELA196', 'S2721QS', 'Digital Flat Panel', $true), @('GSM5BD3', 'LG ULTRAGEAR', 'LG 27GP850', $true), @('AOC2403', 'AOC', 'AOC 24B36H3', $false), @('AOC2403', '24B36H3', 'AOC 24B36H3', $true), @('AOC2403', '24B36H3', 'AOC Monitor', $false), @('AOC2790', '2790G5', 'AOC 2790', $false), @('MSI3CA8', 'MAG274CQRF-QD', 'MSI MAG274CQRF-QDE', $true)) { Is "catalog: $($c[0]) calls itself $($c[1]), the driver is for $($c[2])" (Test-CatalogModel -Id $c[0] -Name $c[1] -Names $c[2]) $c[3] }

# ---------------- which package: the name fits, or the colors do
$other = 0.7, 0.3, 0.2, 0.7, 0.14, 0.05
function Pack {
    param([string[]]$Models, [string[]]$Ids, [string]$Url, [bool]$Driver = $true, [string]$Profile = "$($Models[0]).icm", [string]$Date = '2024-01-01', [string[]]$Says = $Models, $Colors = $wide, [string]$Sha = $Profile, [string]$Inf = "$($Ids[0]).inf")
    return [pscustomobject]@{ Models = $Models; Says = $Says; Ids = $Ids; Url = $Url; Inf = $Inf; Version = '1.0.0.0'; Date = $Date; Driver = $Driver; Profile = $Profile; ProfileSha256 = $Sha; Colors = @($Colors) + @($other) }
}
Is 'colors: as they are in the profile, converted, others, unknown' ((@((Get-ColorDistance $wide (@($wide) + $other)), (Get-ColorDistance $wide (@($other) + $wide)), (Get-ColorDistance $wide (@($srgb) + $other)), (Get-ColorDistance $null (@($wide) + $other)), (Get-ColorDistance $wide @())) | ForEach-Object { [math]::Round($_, 2) }) -join ' ') '0 0 0.07 9 9'
function Which { param([string]$Id, [string]$Name, $Colors, $Fit, $Inch = 0) $p = Select-MonitorPackage -Fit $Fit -Id $Id -Info ([pscustomobject]@{ Name = $Name; Colors = $Colors; Inch = $Inch }); if ($p) { return $p.Models[0] } }
$g850 = Pack '27GL850' 'GSM5B7F' 'https://lg/1' -Says 'LG ULTRAGEAR' -Colors $wide; $g83 = Pack '27GL83A' 'GSM5B7F' 'https://lg/2' -Says 'LG ULTRAGEAR' -Colors $srgb -Date '2026-01-01'
Is 'only a family name: the package with the colors of this monitor, not the newest' (Which 'GSM5B7F' 'LG ULTRAGEAR' $wide @($g83, $g850)) '27GL850'
Is '... with the other colors' (Which 'GSM5B7F' 'LG ULTRAGEAR' $srgb @($g83, $g850)) '27GL83A'
Is '... with colors of neither: none' (Which 'GSM5B7F' 'LG ULTRAGEAR' $nano @($g83, $g850)) ''
Is '... with unknown colors: none' (Which 'GSM5B7F' '' $null @($g83, $g850)) ''
Is '... but there is only one profile for this ID' (Which 'GSM5B7F' 'LG ULTRAGEAR' $nano @($g850)) '27GL850'
Is '... which is for a monitor with quite other colors: none' "$(Which 'GSM5B7F' 'LG ULTRAGEAR' $srgb @($g850))$(Which 'GSM5B7F' '' $srgb @($g850))" ''
Is '... and it is not known which colors this one has' (Which 'GSM5B7F' 'LG ULTRAGEAR' $null @($g850)) '27GL850'
Is 'the name goes before the colors' (Which 'GSM5B7F' '27GL83A' $nano @($g83, (Pack '27GL83A' 'GSM5B7F' 'https://lg/3' -Colors @(0.65, 0.33, 0.28, 0.64, 0.15, 0.06)))) '27GL83A'
Is '... but none that says quite other colors than the monitor itself (ASUS VG249Q1R)' "$(Which 'AUS2401' 'VG249Q1R' $srgb (Pack 'VG249Q1R' 'AUS2401' 'https://asus/1'))" ''
Is 'another name, the same colors: none' (Which 'GSM5B7F' '32UN880' $wide @($g83, $g850)) ''
Is 'another name, only one profile: none' (Which 'GSM5B7F' '32UN880' $nano @($g850)) ''
Is 'a name that begins alike, and the same colors: a sister model' (Which 'GSM5B7F' '27GL650F' $wide @($g83, $g850)) '27GL850'
Is '... and other colors: none' (Which 'GSM5B7F' '27GL650F' $nano @($g850)) ''
$old = Pack '27GL850' 'GSM5B7F' 'https://lg/0' -Date '2020-01-01'; $only = Pack '27GL850' 'GSM5B7F' 'https://lg/9' $false -Date '2026-01-01'
Is 'the newest that Windows installs goes before a color profile alone' (Select-MonitorPackage -Fit @($old, $only, $g850) -Id 'GSM5B7F' -Info ([pscustomobject]@{ Name = '27GL850'; Colors = $wide })).Url 'https://lg/1'
$m27 = Pack 'S27CM80' 'SAME001' 'https://sam/27' -Says 'M80C_S27CM80x'; $m32 = Pack 'S32CM80' 'SAME001' 'https://sam/32' -Says 'M80C_S32CM80x' -Date '2025-01-01'
Is 'the same name in two sizes: the one for this size, the newest when it is unknown' "$(Which 'SAME001' 'Smart M80C' $wide @($m27, $m32) 27.2) $(Which 'SAME001' 'Smart M80C' $wide @($m27, $m32) 31.5) $(Which 'SAME001' 'Smart M80C' $wide @($m27, $m32))" 'S27CM80 S32CM80 S32CM80'
$aoc = Pack '24G2' 'AOC2402' 'https://aoc/1' -Says '24G2W1G4'
Is 'AOC gives one ID to many models: only the name counts there' "$(Which 'AOC2402' '24G2W1G4' $nano $aoc) | $(Which 'AOC2402' 'AOC' $wide $aoc) | $(Which 'AOC2402' '24G2W1G8' $wide $aoc)" '24G2 |  | '
Is '... and all of it: 2790G5 is no 2790; a name of 13 characters may go on' "$(Which 'AOC2790' '2790G5' $wide (Pack 'I2790PQU' 'AOC2790' 'https://aoc/3' -Says 'AOC 2790')) | $(Which 'MSI3CA8' 'MAG274CQRF-QD' $wide (Pack 'MAG274CQRF-QDE' 'MSI3CA8' 'https://msi/1'))" '| MAG274CQRF-QDE'
Is '... what its .inf says goes before what it is sold as, unless that is no model' "$(Which 'AOC2402' '24G2' $wide $aoc) | $(Which 'AOC2402' '24G2' $wide (Pack '24G2' 'AOC2402' 'https://aoc/2' -Says 'AOC Monitor'))" '| 24G2'

# ---------------- the lists of the makers' packages
$script:Lists = @{ AUS = @((Pack 'PG27AQDM' 'AUS27FD', 'AUS27FE' 'https://dlcdnets.asus.com/a.zip')); SAM = @((Pack 'U28R55' 'SAM1017' 'https://downloadcenter.samsung.com/u.exe' $false -Colors $srgb)); GSM = @($g83, $g850); AOC = @($aoc)
    PHL = @((Pack '273V7QSB', '273V7QDSB' 'PHLC156' 'https://gz-dlsw.tpv-tech.com/p.zip' -Colors $srgb)); HTT = @((Pack 'Bad' 'HTT0001' 'http://not-safe/x.zip'), [pscustomobject]@{ Models = @('No address'); Ids = @('HTT0001') }) }
$script:Asked = @(); $script:Infos = @{}; $script:HasProfile = @(); $script:Down = $true
Ok 'who uses which color profile can be read (here: on this PC)' ((Get-ProfileUses) -is [hashtable])
function Get-WebJson { param($Url, $TimeoutSec) $script:Asked += $Url; $m = [regex]::Match($Url, '/(\w+)\.json$').Groups[1].Value; if ($m -eq 'XXX' -and $script:Down) { throw 'made-up failure' }; if (-not $script:Lists[$m]) { throw 'The remote server returned an error: (404) Not Found.' }; return $script:Lists[$m] }
function Get-MonitorInfo { param($PnpId) $i = $script:Infos[$PnpId]; return [pscustomobject]@{ Name = [string]@($i)[0]; Colors = $(if ($i) { $i[1] }) } }
function Get-MonitorColorProfile { param($PnpId) return (Select-ColorProfile -All $script:HasProfile) }
# Color profiles by their content: LG has fifteen that are called ULTRAGEAR.ICM. (In a folder of this test, not in that of Windows.)
$script:ColorFolder = "$W\color"; foreach ($n in 'color', 'c1', 'c2') { [void][IO.Directory]::CreateDirectory("$W\$n") }; [IO.File]::WriteAllText("$W\c1\U.ICM", 'one'); [IO.File]::WriteAllText("$W\c2\U.ICM", 'two')
$t0 = "$(Test-ProfileNameTaken "$W\c1\U.ICM") $(Test-ProfileNameTaken "$W\c2\U.ICM")"; Copy-Item "$W\c1\U.ICM" "$W\color\u.icm"
Is 'a name is taken when a profile with other content has it' "$t0, then $(Test-ProfileNameTaken "$W\c1\U.ICM") $(Test-ProfileNameTaken "$W\c2\U.ICM")" 'False False, then False True'
Remove-Item "$W\color\u.icm"
function Called { param($Device, [string]$Name, $Colors) $script:Infos[$Device.PnpId] = @($Name, $Colors); return $Device }
function Look { param($Devs, [switch]$Again) $script:MonitorsDone.Clear(); if (-not $Again) { $script:MonitorLists = @{}; $script:MonitorListsDown = @{}; $script:Asked = @() }; return (@(Get-MonitorDriverItems -Devices $Devs -Cfg $cfg 6>$null | ForEach-Object { "$($_.Title) [$($_.Source)] $($_.HardwareIds -join ' ')" }) -join ' | ') }
$asus = Called (Mon 'AUS27FD') 'PG27AQDM' $wide; $sam = Called (Mon 'SAM1017') 'U28R55x' $srgb
Is 'the package for a monitor' (Look $asus) 'ASUS PG27AQDM + color profile [ASUS] MONITOR\AUS27FD'
$two = @($asus, (Called (Mon 'AUS27FE') 'PG27AQDM' $wide), (Mon 'AUS27FD' -At '2')); $script:Infos[$two[2].PnpId] = @('PG27AQDM', $wide)
$third = Mon 'AUS27FD' 'ASUS' '1.0.0.0' -At '3'; $script:Infos[$third.PnpId] = @('PG27AQDM', $wide)   # the same model, with its maker's driver already
Is 'three monitors, one package' (Look $two) 'ASUS PG27AQDM + color profile [ASUS] MONITOR\AUS27FD MONITOR\AUS27FE'
Is '... which knows what is for which of them' ((@(Get-MonitorDriverItems -Devices $two -Cfg $cfg)[0].Monitors.GetEnumerator() | ForEach-Object { "$($_.Key) $($_.Value.Inf)" } | Sort-Object) -join ' | ') 'DISPLAY\AUS27FD\1 AUS27FD.inf | DISPLAY\AUS27FD\2 AUS27FD.inf | DISPLAY\AUS27FE\1 AUS27FD.inf'
Is '... and the list was read once' ($script:Asked -join ' ') 'https://lists/AUS.json'
Is 'two makers' (Look @($asus, $sam)) 'ASUS PG27AQDM + color profile [ASUS] MONITOR\AUS27FD | Samsung U28R55x (color profile only) [Samsung] MONITOR\SAM1017'
$script:HasProfile = @('U28R55.icm'); Is 'only its color profile can be used, and it is there: not offered again' (Look $sam) ''; $script:HasProfile = @()
$script:HasProfile = @('measured.icm'); Is 'on Windows'' own driver, but it has a color profile, whoever added it: left alone, also not looked for in the Update Catalog' "$(Look $asus)$(Test-CatalogDevice $asus)" 'False'
$new = Mon 'DEL4001'; Is '... the same for one without a list (Dell, HP)' "$(Look $new)$(Test-CatalogDevice $new)" 'False'
$vend = Mon 'AUS27FD' 'ASUS' '1.0.0.0'; Is '... but one with its maker''s driver can get a newer one from there' "$(Look $vend)$(Test-CatalogDevice $vend)" 'True'; $script:HasProfile = @()
Ok '... otherwise the catalog is asked as well' (-not (Look $asus) -or (Test-CatalogDevice $asus))
Is 'a monitor that has its driver' (Look (Mon 'AUS27FD' 'ASUS' '1.0.0.0')) ''
Is 'not in the list; a maker without a list' "$(Look (Mon 'AUS0000'))$(Look (Mon 'BOE0001'))" ''
Is 'nothing is asked without a monitor' "$(Look @($none))$($script:Asked)" ''
Is 'known by its colors: the title is what the monitor calls itself, with the maker once' (Look (Called (Mon 'GSM5B7F') 'LG ULTRAGEAR' $wide)) 'LG ULTRAGEAR + color profile [LG] MONITOR\GSM5B7F'
Is '... which can be nothing' (Look (Called (Mon 'GSM5B7F') '' $wide)) 'LG monitor + color profile [LG] MONITOR\GSM5B7F'
Is '... nothing that fits surely: nothing is offered' (Look (Called (Mon 'GSM5B7F') 'LG ULTRAGEAR' $nano)) ''
Is 'the title: the maker once, and the name of this monitor' (Look (Called (Mon 'PHLC156') 'PHL 273V7' $srgb)) 'Philips 273V7 + color profile [Philips] MONITOR\PHLC156'
Is '... and all of its name' (Look (Called (Mon 'GSM5B7F') 'LG HDR 4K' $wide)) 'LG HDR 4K + color profile [LG] MONITOR\GSM5B7F'
Is 'entries that are not right are left out' (Look (Called (Mon 'HTT0001') 'Bad' $wide)) ''
$script:Lists.XXX = @((Pack 'Model1' 'XXX0001' 'https://xxx/1.zip')); $x = Called (Mon 'XXX0001') 'Model1' $wide
Is 'GitHub gives no answer: nothing is offered' (Look $x) ''
$bare = { param($Devs) @(Get-MonitorsWithoutDriver -Devices $Devs -Cfg $cfg | ForEach-Object { "$($_.Name) $($_.Maker) $($_.Url)" }) -join ' | ' }
Is '... nor said that there is none' "$(& $bare @($x)) $($script:MonitorListsDown.Keys)" 'XXX'
$script:Down = $false; Is '... and it is asked again later' "$(Look $x -Again) $($script:MonitorListsDown.Count) $($script:Asked.Count)" 'Broken Model1 + color profile [Broken] MONITOR\XXX0001 0 2'

# those that need nothing: their maker's driver brings a program along, and no color profile of its own
$script:Lists.PHL += Pack 'XG27' 'PHL0001' 'https://phl/1' $false -Profile '' -Sha '' -Date '2026-01-01' -Colors @(); $script:Lists.PHL[-1] | Add-Member Left 'program'
$fine = Called (Mon 'PHL0001') 'XG27' $srgb; Is 'a driver that is of no use is not offered' (Look $fine) ''
Ok '... nor looked for in the Update Catalog, which has the same one' (-not (Test-CatalogDevice $fine))
Is '... which is said, and nobody is sent to look for it' "$($script:MonitorsFine.Values) | $(& $bare @($fine))" 'the driver Philips has for the Generic PnP Monitor PHL0001 has no color profile of its own and would also install a program |'

# those nothing was found for, with the page of their maker
$devs = @((Mon 'GBT2709'), (Mon 'AUS27FD'), (Mon 'BOE0A1B'), $none, (Mon 'GBT270D' 'Gigabyte' '1.0.0.0')); $script:MonitorsLooked.Clear()
Is 'a monitor nobody has looked for (it is only known since the graphics driver): not said that there was nothing' (& $bare $devs) ''
[void](Look $devs); $script:MonitorsCovered['DISPLAY\AUS27FD\1'] = $true
Is 'without a driver: only monitors by a maker with a page, that none was found for' (& $bare $devs) 'Generic PnP Monitor GBT2709 Gigabyte https://gigabyte/'
$script:MonitorsCovered.Clear()
$script:HasProfile = @('x.icm'); Is '... nor when its color profile is there' (& $bare @(Mon 'GBT2709')) ''; $script:HasProfile = @()

# offered and ticked like any other driver, together with what Microsoft's catalog has
$hw = [pscustomobject]@{ CpuVendor = 'Other'; HasNvidia = $true; HasAmdGpu = $false; Devices = @($asus) }; $script:MonitorLists = @{}
$items = @(Get-MonitorDriverItems -Devices $hw.Devices -Cfg $cfg); $it = @(Select-MatchingDrivers -Items $items -Hw $hw 6>$null)[0]
Ok 'offered and ticked, without reading its package on the website first' ($it.Recommended -and $it.Reason -match "Windows' generic driver$" -and $it.Installed -eq 'Windows generic' -and -not (Test-ScannablePackage $it))
Is '... and remembered: nobody is told later that there was nothing' "$($script:MonitorsCovered.Keys) | $(& $bare @($asus))" 'DISPLAY\AUS27FD\1 |'
# Two monitors with one ID that are different models: each only gets its own.
$twins = @((Called (Mon 'AOC2402') '24G2W1G4' $srgb), (Mon 'AOC2402' -At '2')); $script:Infos[$twins[1].PnpId] = @('24B2W1', $srgb)
$script:Lists.AOC = @((Pack '24G2' 'AOC2402' 'https://aoc/1' -Says '24G2W1G4' -Colors $srgb), (Pack '24B2' 'AOC2402' 'https://aoc/2' -Says '24B2W1' -Colors $srgb -Date '2025-01-01')); $script:MonitorLists = @{}
$pc = [pscustomobject]@{ CpuVendor = 'Other'; HasNvidia = $true; HasAmdGpu = $false; Devices = $twins }; $offer = { @(Select-MatchingDrivers -Items @(Get-MonitorDriverItems -Devices $twins -Cfg $cfg 6>$null) -Hw $pc 6>$null | ForEach-Object { "$($_.Title): $(@($_.Targets | ForEach-Object PnpId) -join ' ')" } | Sort-Object) -join ' | ' }
[void](& $offer); Ok 'one ID, two models: the Update Catalog only knows the ID, so it isn''t asked' (-not (Test-CatalogDevice $twins[0]) -and -not (Test-CatalogDevice $twins[1]))
Is 'one ID, two models: to each its own color profile' (& $offer) 'AOC 24B2W1 (color profile only): DISPLAY\AOC2402\2 | AOC 24G2W1G4 (color profile only): DISPLAY\AOC2402\1'
$script:Lists.AOC = @($script:Lists.AOC[0]); $script:MonitorLists = @{}; Is '... only one of them is known: nothing for the other' (& $offer) 'AOC 24G2W1G4 (color profile only): DISPLAY\AOC2402\1'
$script:HasProfile = @('24G2.icm'); Is '... and not offered again when it is there' (& $offer) ''; $script:HasProfile = @()
# Two different monitors, and the .inf for one lists the ID of the other as well (LG's 27GP950 and its neighbor).
$gsm = $script:Lists.GSM; $script:Lists.GSM = @((Pack '27GP950' @('GSM5BC0', 'GSM5BBF') 'https://lg/1' -Says 'LG ULTRAGEAR+' -Colors $wide), (Pack '27GP95R' 'GSM5BBF' 'https://lg/2' -Says 'LG ULTRAGEAR+' -Colors $nano)); $script:MonitorLists = @{}
$pair = @((Called (Mon 'GSM5BC0') 'LG ULTRAGEAR+' $wide), (Called (Mon 'GSM5BBF') 'LG ULTRAGEAR+' $nano)); $see = { $script:MonitorsDone.Clear(); @(Get-MonitorDriverItems -Devices $pair -Cfg $cfg 6>$null | ForEach-Object { "$($_.Title): $($_.Monitors.Keys)" } | Sort-Object) -join ' | ' }
Is 'the driver for one monitor is also for the other, which has its own: only the color profile for the first' (& $see) 'LG ULTRAGEAR+ (color profile only): DISPLAY\GSM5BC0\1 | LG ULTRAGEAR+ + color profile: DISPLAY\GSM5BBF\1'
Ok '... and the Update Catalog isn''t asked for that one, its driver would go to both too' (-not (Test-CatalogDevice $pair[0]) -and (Test-CatalogDevice $pair[1]))
$script:HasProfile = @('27GP950.icm'); Is '... and nothing is offered again when they are there' (& $see) ''; $script:HasProfile = @(); $script:Lists.GSM = $gsm; $script:MonitorLists = @{}
$script:Lists.AOC = @((Pack '24G2' 'AOC2402' 'https://aoc/1' -Says '24G2W1G4' -Profile '' -Sha '' -Colors @())); $script:MonitorLists = @{}; $script:MonitorsCovered.Clear()
Is '... and only has a driver, no color profile: left out, and nobody is sent to look for it' "$(& $offer) $($script:MonitorsCovered.Keys)" 'DISPLAY\AOC2402\1'
$cat = New-DriverItem -Title 'ASUS monitor' -Version '1.0.0.5' -Date ([datetime]'2025-01-01') -Url 'https://x/y.cab' -Source 'catalog' -Category 'Monitor'; $cat.HardwareIds = @('MONITOR\AUS27FD')
$old = New-DriverItem -Title 'ASUS monitor' -Version '1.0.0.0' -Date ([datetime]'2015-01-01') -Url 'https://x/o.cab' -Source 'catalog' -Category 'Monitor'; $old.HardwareIds = @('MONITOR\AUS27FD')
Is 'an older one in the catalog does not' (@(Select-MatchingDrivers -Items ($items + $old) -Hw $hw 6>$null | ForEach-Object Source) -join ' ') 'ASUS'
$script:Lists.AUS[0].Driver = $false; $script:MonitorLists = @{}; $icmOnly = @(Get-MonitorDriverItems -Devices $hw.Devices -Cfg $cfg); $script:Lists.AUS[0].Driver = $true; $script:MonitorLists = @{}
Is '... unless the maker''s is only good for its color profile: a driver goes before that' "$($icmOnly[0].Title): $(@(Select-MatchingDrivers -Items ($icmOnly + $old) -Hw $hw 6>$null | ForEach-Object Source) -join ' ')" 'ASUS PG27AQDM (color profile only): catalog'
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
$realSigner = ${function:Get-FileSigner}; function Get-FileSigner { param($Path) return [pscustomobject]@{ Valid = $true; By = $script:By } }
$got = foreach ($script:By in 'Samsung Electronics CO., LTD.', 'Microsoft Windows Hardware Compatibility Publisher') { Test-MicrosoftSignedInf "$W\egg\in\a.inf" }; Is 'signed: only by Microsoft''s hardware program counts, Windows asks about all others' "$got" 'False True'; ${function:Get-FileSigner} = $realSigner
# (Only those of drivers that were added: Windows' own are thousands, and none of them would do. A server may have no such driver.)
$real = Get-ChildItem "$env:windir\System32\CatRoot\{F750E6C3-38EE-11D1-85E5-00C04FC295EE}" -Filter oem*.cat -ErrorAction SilentlyContinue | Where-Object { (Get-FileSigner $_.FullName).By -eq 'Microsoft Windows Hardware Compatibility Publisher' } | Select-Object -First 1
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
# A package for several models, one of them with the ID of another.
$d = "$W\src"; [void][IO.Directory]::CreateDirectory($d); $n = 0
foreach ($c in @('AUS27FD', 'AUS27FD'), @('AUS27FE', 'AUS27FE'), @('AUS9999', 'AUS9999'), @('Sister', 'AUS27FD')) { $n++; Set-Content -LiteralPath "$d\$($c[0]).inf" -Value (New-Inf $c[1] "$($c[0]).icm") -Encoding ASCII; [IO.File]::WriteAllBytes("$d\$($c[0]).icm", ($icm + [byte]$n)) }
[IO.File]::WriteAllBytes("$d\m.cat", $icm); [IO.Compression.ZipFile]::CreateFromDirectory($d, "$W\pack.zip"); $sha = @{}; foreach ($n in 'AUS27FD', 'AUS27FE') { $sha[$n] = (Get-FileHash -LiteralPath "$d\$n.icm").Hash.ToLowerInvariant() }
$script:DriverNow = '10.0.26100.1'; $script:PnpExit = 0; $script:Started = @(); $script:Ran = @(); $script:Set = @(); $script:Microsoft = $true; $script:Refuses = ''
function Save-WebFile { param($Url, $Destination, $Headers) return $script:From }
function Get-DeviceInventory { param($Pnp) return $script:Here }
function Get-DeviceDriver { param($PnpId) return [pscustomobject]@{ DriverVersion = $script:DriverNow; InfName = 'x.inf'; MatchingId = '*PNP09FF' } }
function Get-DeviceProblem { param($PnpId) return 0 }
function Start-Sleep { }
$script:Uses = @{}; function Get-ProfileUses { return $script:Uses }
function Get-DriverKey { param($PnpId) return "{class}\$($PnpId -replace '\D')" }
function Get-MonitorInfProblem { param($Path) if (-not $script:Microsoft) { return "its driver isn't signed by Microsoft" }; return '' }
function Invoke-Program { param($FilePath, $Arguments, [switch]$Hidden, $TimeoutMinutes) $script:Started += Split-Path $FilePath -Leaf; $script:Ran += $Arguments -replace [regex]::Escape($script:WorkRoot), '~'; if (-not $script:PnpExit) { $script:DriverNow = '1.0.0.0'; $script:HasProfile = @('AUS27FD.icm') }; return $script:PnpExit }
function Set-MonitorColorProfile { param($PnpId, $File) if ($PnpId -like $script:Refuses) { throw "Windows didn't take it" }; if (Test-Path "$W\color\in") { Copy-Item -LiteralPath $File -Destination "$W\color" }; $script:Set += "$PnpId $(Split-Path $File -Leaf)"; $script:HasProfile = @(Split-Path $File -Leaf) }
$row = Pack 'PG27AQDM' 'AUS27FD' 'https://dlcdnets.asus.com/a.zip' -Sha $sha.AUS27FD; $row2 = Pack 'PG27AQDP' 'AUS27FE' 'https://dlcdnets.asus.com/a.zip' -Sha $sha.AUS27FE
function Install { param([bool]$Microsoft, $Exit = 0, $Rows = $row, [string]$From = "$W\pack.zip", $Devs = $asus)
    $script:Microsoft = $Microsoft; $script:PnpExit = $Exit; $script:DriverNow = '10.0.26100.1'; $script:HasProfile = @(); $script:Ran = @(); $script:Set = @(); Clear-Results
    $script:Lists.AUS = @($Rows); $script:MonitorLists = @{}; $script:From = $From; $script:Here = $Devs; $hw.Devices = @($Devs)
    $i = @(Select-MatchingDrivers -Items @(Get-MonitorDriverItems -Devices $hw.Devices -Cfg $cfg) -Hw $hw 6>$null)[0]; Install-DriverItem -Item $i -Silent 6>$null
    return "$(Get-ResultText)`npnputil: $($script:Ran -join ' ; ')`nset by the app: $($script:Set -join ' ; ')" }
$t = 'Driver: ASUS PG27AQDM + color profile 1.0.0.0'; $m = 'Generic PnP Monitor AUS27FD'; $m2 = 'Generic PnP Monitor AUS27FE'; $unsigned = "its driver isn't signed by Microsoft"
Is 'signed by Microsoft: its driver, and of a package with many only the file for this monitor' (Install $true) "OK $t`: $m`: driver 1.0.0.0, color profile AUS27FD.icm`npnputil: /add-driver `"~\Extract\pack\AUS27FD.inf`" /install`nset by the app:"
Is 'not signed by Microsoft: only the color profile, and Windows is not even asked' (Install $false) "OK $t`: $m`: color profile AUS27FD.icm ($unsigned, so only the profile was added)`npnputil: `nset by the app: DISPLAY\AUS27FD\1 AUS27FD.icm"
Is 'Windows refuses the driver: the color profile all the same' (Install $true -536870325) "OK $t`: $m`: color profile AUS27FD.icm (Windows refused its driver (pnputil exit code -536870325), so only the profile was added)`npnputil: /add-driver `"~\Extract\pack\AUS27FD.inf`" /install`nset by the app: DISPLAY\AUS27FD\1 AUS27FD.icm"
$own = "AUS27FD $($sha.AUS27FD.Substring(0, 6).ToUpperInvariant()).icm"; [IO.File]::WriteAllText("$W\color\AUS27FD.icm", 'that of another monitor, or picked by hand')
Is 'another color profile has its name: the driver would replace that one, so only the profile, with a name of its own' (Install $true) "OK $t`: $m`: color profile $own (its driver would replace another color profile that is called AUS27FD.icm too, so only the profile was added)`npnputil: `nset by the app: DISPLAY\AUS27FD\1 $own"
Is '... the same when only the profile can be added anyway' (Install $false) "OK $t`: $m`: color profile $own ($unsigned, so only the profile was added)`npnputil: `nset by the app: DISPLAY\AUS27FD\1 $own"
$use = { param([object[]]$By) $script:Uses = @{ 'aus27fd.icm' = @($By | ForEach-Object { [pscustomobject]@{ Key = $_[0]; Id = $_[1] } }) }; $r = Install $true; $script:Uses = @{}; return $(if ($r -match 'pnputil: /add-driver') { 'driver' } else { 'only the profile' }) }
$mine = @((Get-DriverKey $asus.PnpId), '*PNP09FF'); $port = @('{class}\9', 'MONITOR\AUS27FD'); $foreign = @('{class}\8', 'MONITOR\GSM5B7F'); $hand = @('by hand', '')
Is 'its own older profile may be replaced by a newer driver, also when it was connected to another port; another monitor''s or one picked by hand not' "$(& $use @(, $mine)), $(& $use @($mine, $port)), $(& $use @($mine, $foreign)), $(& $use @($mine, $hand))" 'driver, driver, only the profile, only the profile'
$x = "$W\icc"; foreach ($n in 'one', 'two') { [void][IO.Directory]::CreateDirectory("$x\$n"); [IO.File]::WriteAllText("$x\$n\a.inf", "ICMProfile,0,`"$n.ICC`""); [IO.File]::WriteAllText("$x\$n\$n.icc", $n); [IO.File]::WriteAllText("$x\$n\other.icc", 'not named') }
$two2 = @([pscustomobject]@{ Path = "$x\one\a.inf" }, [pscustomobject]@{ Path = "$x\two\a.inf" }); $r0 = Get-ReplacedProfile -Infs $two2 -Targets @($asus); [IO.File]::WriteAllText("$W\color\two.icc", 'older')
Is 'every file of a package counts, also .icc and in its second .inf' "'$r0' '$(Get-ReplacedProfile -Infs $two2 -Targets @($asus))'" "'' 'two.icc'"; Remove-Item "$W\color\two.icc"
Is '... and that other one is still there' (Get-Content "$W\color\AUS27FD.icm") 'that of another monitor, or picked by hand'
Copy-Item -LiteralPath "$d\AUS27FD.icm" -Destination "$W\color" -Force; Is '... it is the very same one: the driver as usual' ((Install $true) -split "`n")[0] "OK $t`: $m`: driver 1.0.0.0, color profile AUS27FD.icm"; Remove-Item "$W\color\*"
# Three files of one name in one package (BenQ RL2240H, Philips 24B1D5600): the list's version and date tell which one is meant.
$m3 = "$W\three"; foreach ($c in @('Win7', '01/02/2011', 7), @('Win10', '01/02/2024', 1), @('DVI', '01/02/2022', 9)) { $n = "$m3\$($c[0])"; [void][IO.Directory]::CreateDirectory($n); Set-Content -LiteralPath "$n\AUS27FD.inf" -Value (New-Inf 'AUS27FD' 'AUS27FD.icm').Replace('01/02/2024', $c[1]) -Encoding ASCII; [IO.File]::WriteAllBytes("$n\AUS27FD.icm", ($icm + [byte]$c[2])); Copy-Item -LiteralPath "$d\m.cat" -Destination $n }
[IO.Compression.ZipFile]::CreateFromDirectory($m3, "$W\three.zip"); $row.Date = '2024-01-02'
Is 'three files of one name: the one the list means' (Install $true 0 $row "$W\three.zip") "OK $t`: $m`: driver 1.0.0.0, color profile AUS27FD.icm`npnputil: /add-driver `"~\Extract\three\Win10\*.inf`" /install`nset by the app:"
$row.Date = '2020-01-01'; Is '... none of them is (the maker has changed the package): the newest' ((Install $true 0 $row "$W\three.zip") -split "`n")[1] 'pnputil: /add-driver "~\Extract\three\Win10\*.inf" /install'; $row.Date = '2024-01-01'
Is 'the profiles an .inf brings along: only those it names' ((Get-InfProfileFiles "$d\AUS27FD.inf" | ForEach-Object { Split-Path $_ -Leaf }) -join ' ') 'AUS27FD.icm'
$new = Pack 'PG27AQDM' 'AUS27FD' 'https://dlcdnets.asus.com/a.zip' -Sha ('cd' * 32); $changed = "$m`: the color profile isn't the one this app knows, the maker has changed the package"
Is 'the maker has changed the profile, and nobody vouches for it: nothing' (Install $false 0 $new) "Failed $t`: $unsigned. $changed`npnputil: `nset by the app:"
Is '... with the page of the monitor''s maker in the checklist, not the board''s' $script:Results[$script:Results.Count - 1].Url 'https://asus/'
Is '... changed, but signed by Microsoft: fine' ((Install $true 0 $new) -split "`n")[0] "OK $t`: $m`: driver 1.0.0.0, color profile AUS27FD.icm"
Is 'the file for this monitor is gone: nothing, the others are for other models' (Install $true 0 (Pack 'PG27AQDM' 'AUS27FD' 'https://dlcdnets.asus.com/a.zip' -Sha $sha.AUS27FD -Inf 'PG27AQDM.inf')) "Failed $t`: the maker has changed the package: the file for this monitor isn't in it any more`npnputil: `nset by the app:"
$known = Pack 'PG27AQDM' 'AUS27FD' 'https://dlcdnets.asus.com/a.zip' $false -Sha $sha.AUS27FD
Is 'the list says already that Windows refuses it: not even tried' (Install $true 0 $known) "OK Driver: ASUS PG27AQDM (color profile only) 1.0.0.0: $m`: color profile AUS27FD.icm (Windows doesn't accept its driver, so only the profile was added)`npnputil: `nset by the app: DISPLAY\AUS27FD\1 AUS27FD.icm"
$stranger = $two[2]; $script:Infos[$stranger.PnpId] = @('VG249Q', $wide)
Is 'another model with the same ID is connected: only the color profile, Windows would give the driver to both' (Install $true -Devs @($asus, $stranger)) "OK $($t.Replace(' + color profile', ' (color profile only)'))`: $m`: color profile AUS27FD.icm (Windows would give its driver to another monitor as well ($m), so only the profile was added)`npnputil: `nset by the app: DISPLAY\AUS27FD\1 AUS27FD.icm"
Is 'the same model is connected twice, one has its driver: the other gets it too' (Install $true -Devs @($asus, $third)) "OK $t`: $m`: driver 1.0.0.0, color profile AUS27FD.icm`npnputil: /add-driver `"~\Extract\pack\AUS27FD.inf`" /install`nset by the app:"
function Get-MonitorColorProfile { param($PnpId) return (Select-ColorProfile -All @(if ($PnpId -eq $third.PnpId) { 'measured.icm' } else { $script:HasProfile })) }
$third.State = 'Generic'; Is 'the same model twice, one has a color profile that somebody has measured: Windows would replace it with the driver' (Install $true -Devs @($asus, $third)) "OK $($t.Replace(' + color profile', ' (color profile only)'))`: $m`: color profile AUS27FD.icm (Windows would give its driver to another monitor as well ($m), so only the profile was added)`npnputil: `nset by the app: DISPLAY\AUS27FD\1 AUS27FD.icm"; $third.State = 'Vendor'
function Get-MonitorColorProfile { param($PnpId) return (Select-ColorProfile -All $script:HasProfile) }
$script:Refuses = '*'; Is 'Windows refuses the color profile' (Install $false) "Failed $t`: $unsigned. $m`: Windows didn't take it`npnputil: `nset by the app:"; $script:Refuses = ''
# Two monitors in one package: each gets its own file, and the result speaks of both.
$both = @($asus, (Called $two[1] 'PG27AQDP' $wide)); $rows = @($row, $row2)
Is 'two monitors: their two drivers' ((Install $true 0 $rows -Devs $both) -split "`n")[1] 'pnputil: /add-driver "~\Extract\pack\AUS27FD.inf" /install ; /add-driver "~\Extract\pack\AUS27FE.inf" /install'
$sha9 = (Get-FileHash -LiteralPath "$m3\DVI\AUS27FD.icm").Hash; $dvi = Pack 'PG27AQDM' 'AUS27FE' 'https://dlcdnets.asus.com/a.zip' -Sha $sha9 -Inf 'AUS27FD.inf' -Date '2022-01-02'; $vga = Pack 'PG27AQDM' 'AUS27FD' 'https://dlcdnets.asus.com/a.zip' -Sha $sha.AUS27FD -Date '2024-01-02'
foreach ($n in 'DVI', 'Win10', 'Win7') { (Get-Content -LiteralPath "$m3\$n\AUS27FD.inf" -Raw).Replace('X=I,MONITOR\AUS27FD', $(if ($n -eq 'DVI') { 'X=I,MONITOR\AUS27FE' } else { 'X=I,MONITOR\AUS27FD' })) | Set-Content -LiteralPath "$m3\$n\AUS27FD.inf" -Encoding ASCII }; [IO.Compression.ZipFile]::CreateFromDirectory($m3, "$W\four.zip")
[void][IO.Directory]::CreateDirectory("$W\color\in")   # (from now on what is set gets there, as in Windows)
Is 'two inputs, two files, one name for both color profiles: each monitor gets its own' ((Install $true 0 @($vga, $dvi) "$W\four.zip" -Devs $both) -split "`n")[2] "set by the app: DISPLAY\AUS27FD\1 AUS27FD.icm ; DISPLAY\AUS27FE\1 AUS27FD $($sha9.Substring(0, 6)).icm"; Remove-Item "$W\color\*" -Recurse
Is 'two monitors: their two color profiles' (Install $false 0 $rows -Devs $both) "OK $t`: $m`: color profile AUS27FD.icm, $m2`: color profile AUS27FE.icm ($unsigned, so only the profile was added)`npnputil: `nset by the app: DISPLAY\AUS27FD\1 AUS27FD.icm ; DISPLAY\AUS27FE\1 AUS27FE.icm"
Is '... one of them has changed: the other gets its own all the same, and it counts as failed' (Install $false 0 @($new, $row2) -Devs $both) "Failed $t`: $unsigned. $changed, $m2`: color profile AUS27FE.icm`npnputil: `nset by the app: DISPLAY\AUS27FE\1 AUS27FE.icm"
$h = "$W\hdr"; [void][IO.Directory]::CreateDirectory($h); Set-Content -LiteralPath "$h\AUS27FD.inf" -Value (New-Inf 'AUS27FD' 'AUS27FD.icm').Replace('ICMProfile,', 'ICMProfileAC,') -Encoding ASCII; Copy-Item -LiteralPath "$d\AUS27FD.icm", "$d\m.cat" -Destination $h; [IO.Compression.ZipFile]::CreateFromDirectory($h, "$W\hdr.zip")
Is 'only a color profile for HDR in it: nothing that could be added alone, and no failure' (Install $false 0 $row "$W\hdr.zip") "Skipped $t`: $unsigned. $m`: its color profile is only for HDR, that one needs the driver`npnputil: `nset by the app:"
Remove-Item -LiteralPath "$d\AUS27FD.icm"; [IO.Compression.ZipFile]::CreateFromDirectory($d, "$W\bare.zip")
Is 'no color profile in it' ((Install $false 0 $row "$W\bare.zip") -split "`n")[0] "Failed $t`: $unsigned. $m`: there is no color profile in the package"

# Real packages: a zip in the zip (ASUS), files of a Mac next to the real ones (AOC), addresses without a file name (LG), an installer only.
[IO.File]::WriteAllBytes("$d\AUS27FD.icm", $icm); $mac = "$W\mac"; [void][IO.Directory]::CreateDirectory("$mac\__MACOSX"); [IO.File]::WriteAllBytes("$mac\__MACOSX\._AUS27FD.inf", $icm); Set-Content -LiteralPath "$mac\autorun.inf" -Value "[autorun]`r`nopen=Setup.exe" -Encoding ASCII; foreach ($n in 'AUS27FD.inf', 'AUS27FD.icm', 'm.cat') { Copy-Item -LiteralPath "$d\$n" -Destination $mac }
[IO.Compression.ZipFile]::CreateFromDirectory($mac, "$W\mac.zip"); $out = "$W\outer"; [void][IO.Directory]::CreateDirectory("$out\logs"); Copy-Item -LiteralPath "$W\mac.zip" -Destination "$out\Signed_1152921505.zip"; [IO.Compression.ZipFile]::CreateFromDirectory($out, "$W\outer.zip")
$good = "OK $t`: $m`: driver 1.0.0.0, color profile AUS27FD.icm"
Is 'files of a Mac and an autorun.inf (LG) are not given to Windows' (Install $true 0 $row "$W\mac.zip") "$good`npnputil: /add-driver `"~\Extract\mac\AUS27FD.inf`" /install`nset by the app:"
Is 'a zip in the zip' ((Install $true 0 $row "$W\outer.zip") -split "`n")[0] $good
$e = "$W\setup"; [void][IO.Directory]::CreateDirectory($e); [IO.File]::WriteAllBytes("$e\Setup.exe", $icm); [IO.Compression.ZipFile]::CreateFromDirectory($e, "$W\setup.zip")
$script:Started = @(); Is 'only an installer in it: failed' ((Install $true 0 $row "$W\setup.zip") -split "`n")[0] "Failed $t`: no driver could be taken out of its package"
Ok '... which is only looked into, never started' ($script:Started -contains 'tar.exe' -and $script:Started -notcontains 'Setup.exe')
$files = @('https://gscs-b2c.lge.com/downloadFile?fileId=abc', 'https://gscs-b2c.lge.com/downloadFile?fileId=abd', 'https://downloadcenter.samsung.com/content/DR/1/X.exe', 'https://esupportdownload.benq.com/a/XL2546K.RAR' | ForEach-Object { Get-MonitorFileName $_ })
Is "names for files, also where the address has none ($($files -join ' '))" "$($files | ForEach-Object { $_ -replace '^monitor-[0-9A-F]{12}\.', '' }), $(@($files | Select-Object -Unique).Count) different" 'zip zip exe rar, 4 different'

# ---------------- a color profile picked by hand
foreach ($c in @('nobody has picked one', @('a.icm', 'b.icm'), @(), $false, 'b.icm', $false), @('none at all', @(), @(), $false, '', $false), @('picked by hand', @('a.icm'), @('x.icm', 'mine.icm'), $true, 'mine.icm', $true), @('picked once, but the box is off', @('a.icm'), @('mine.icm'), $false, 'a.icm', $false), @('the box is on, but nothing is picked', @('a.icm'), @(''), $true, 'a.icm', $false)) {
    $p = Select-ColorProfile -All $c[1] -Mine $c[2] -UseMine $c[3]; Is "profile: $($c[0])" "$($p.Name) $($p.ByHand)" "$($c[4]) $($c[5])"
}
function Get-MonitorColorProfile { param($PnpId) return (Select-ColorProfile -All 'maker.icm' -Mine 'mine.icm' -UseMine $true) }
Is 'picked by hand: it stays, and the result says so' (Get-MonitorColorText 'x') 'the color profile you have picked yourself stays (mine.icm)'
function Get-MonitorColorProfile { param($PnpId) return (Select-ColorProfile -Hdr 'hdr.icm') }
Is 'only one for HDR: the result says what it is for' (Get-MonitorColorText 'x') 'color profile hdr.icm, which Windows uses with HDR and automatic color management'

Complete-Tests
