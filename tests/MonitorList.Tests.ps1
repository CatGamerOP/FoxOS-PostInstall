# The tool that makes the lists of the monitor makers' packages (tools\Update-MonitorList.ps1): what it reads from a package and which entries
# it keeps. With made-up packages: no website is asked.
. "$PSScriptRoot\lib\TestHelpers.ps1" -Name 'monitorlist' -NoApp
$W = $script:Tmp; $env:FOXOS_TEST_MONITORS = '1'   # only its functions
. "$script:Repo\tools\Update-MonitorList.ps1" -ListDir "$W\lists" -Cache "$W\cache"
$script:Client = $null   # no way to the internet

# ---------------- color profiles: red, green and blue for the white of paper, as the format wants it
function New-Icc {
    param([double[]]$Xyz, [string]$Kind = 'mntr')
    $b = New-Object byte[] (132 + 36 + 60); $put = { param($At, $N) $x = [BitConverter]::GetBytes([int]$N); [Array]::Reverse($x); [Array]::Copy($x, 0, $b, $At, 4) }; $say = { param($At, $T) [Array]::Copy([Text.Encoding]::ASCII.GetBytes($T), 0, $b, $At, 4) }
    & $put 0 $b.Length; & $say 12 $Kind; & $say 16 'RGB '; & $say 20 'XYZ '; & $say 36 'acsp'; & $put 128 3; $i = 0
    foreach ($k in 'rXYZ', 'gXYZ', 'bXYZ') {
        & $say (132 + 12 * $i) $k; & $put (136 + 12 * $i) (168 + 20 * $i); & $put (140 + 12 * $i) 20; & $say (168 + 20 * $i) 'XYZ '
        foreach ($n in 0..2) { & $put (176 + 20 * $i + 4 * $n) ([math]::Round($Xyz[3 * $i + $n] * 65536)) }
        $i++
    }
    return , $b
}
$srgb = 0.4361, 0.2225, 0.0139, 0.3851, 0.7169, 0.0971, 0.1431, 0.0606, 0.7141; $p3 = 0.5151, 0.2412, -0.0011, 0.2920, 0.6922, 0.0419, 0.1571, 0.0666, 0.7841
[IO.File]::WriteAllBytes("$W\srgb.icm", (New-Icc $srgb)); [IO.File]::WriteAllBytes("$W\p3.icm", (New-Icc $p3)); [IO.File]::WriteAllBytes("$W\printer.icm", (New-Icc $p3 'prtr')); [IO.File]::WriteAllBytes("$W\cut.icm", [byte[]](1..100))
$near = { param($File, $Want) $c = @((Read-ColorProfile $File).Colors); $c.Count -eq 12 -and -not @(0..5 | Where-Object { [math]::Abs($c[6 + $_] - $Want[$_]) -gt 0.002 }).Count }
Ok 'the colors of sRGB, for the white of a screen' (& $near "$W\srgb.icm" (0.64, 0.33, 0.3, 0.6, 0.15, 0.06))
Ok 'the colors of P3' (& $near "$W\p3.icm" (0.68, 0.32, 0.265, 0.69, 0.15, 0.06))
Is '... and as they are in the file' (((Read-ColorProfile "$W\srgb.icm").Colors[0..1] | ForEach-Object { $_.ToString('0.00', [Globalization.CultureInfo]::InvariantCulture) }) -join ' ') '0.65 0.33'
Is 'only sRGB, which Windows assumes anyway' "$((Read-ColorProfile "$W\srgb.icm").Srgb) $((Read-ColorProfile "$W\p3.icm").Srgb)" 'True False'
$b = New-Icc $p3; $b[136] = 0x55; [IO.File]::WriteAllBytes("$W\odd.icm", $b); $b = New-Icc $p3; $b[128] = 0x7F; [IO.File]::WriteAllBytes("$W\tags.icm", $b)
Is 'none: for a printer, half a file, colors outside of the file, a million tags' (('printer', 'cut', 'odd', 'tags' | ForEach-Object { $null -eq (Read-ColorProfile "$W\$_.icm") }) -join ' ') 'True True True True'

# ---------------- what a package is for. (Its files were kept the last time, so none is downloaded.)
function New-Inf {
    param([string]$Date, $Rows, [string]$Class = 'Monitor')   # Rows: name, IDs, profile
    $t = "[Version]`r`nSignature=`"`$Windows NT`$`"`r`nClass=$Class`r`nClassGuid={4d36e96e-e325-11ce-bfc1-08002be10318}`r`nProvider=X`r`nCatalogFile=m.cat`r`nDriverVer=$Date,1.0.0.0`r`n[Manufacturer]`r`nX=X,NTamd64`r`n[X.NTamd64]`r`n"; $n = 0
    foreach ($r in $Rows) { $n++; foreach ($i in $r[1]) { $t += "`"$($r[0])`"=I$n,MONITOR\$i`r`n" } }
    $n = 0; foreach ($r in $Rows) { $n++; $t += "[I$n]`r`nAddReg=R$n`r`n[R$n]`r`nHKR,,`"MaxResolution`",,`"1,1`"`r`n"; if ($r[2]) { $t += "HKR,,ICMProfile$(if ($r[3]) { 'AC' }),0,`"$($r[2])`"`r`n" } }
    return $t
}
function Keep { param([string]$Url, $Files) $n = 0; $at = "$W\cache\files\$([IO.Path]::GetFileNameWithoutExtension((Get-MonitorFileName $Url)))"; [void][IO.Directory]::CreateDirectory($at); foreach ($f in $Files) { $n++; $d = "$at\$n"; [void][IO.Directory]::CreateDirectory($d); foreach ($k in $f.Keys) { if ($f[$k] -is [string]) { [IO.File]::WriteAllText("$d\$k", $f[$k]) } else { [IO.File]::WriteAllBytes("$d\$k", $f[$k]) } } } }
$script:Unsigned = '^$'   # these .inf files aren't signed by Microsoft
$script:Brings = '^$'     # these would install a program
function Get-MonitorInfProblem { param($Path) $n = Split-Path $Path -Leaf; if ($n -match $script:Unsigned) { return "its driver isn't signed by Microsoft" }; if ($n -match $script:Brings) { return 'its driver would also install a program' }; return '' }
function Test-InCatalog { param($Path) return $true }
$show = { param($E) @($E | ForEach-Object { "$($_.Ids -join '+') '$($_.Says -join '+')' $($_.Inf) $($_.Date) driver $($_.Driver) '$($_.Profile)' $($_.Colors.Count) colors, SHA-256 $($_.ProfileSha256.Length)$(if ($_.Left) { ", left out: $($_.Left)" })" }) -join "`n" }
$wide = New-Icc $p3; $plain = New-Icc $srgb
Keep 'https://a/1.zip' @(@{ 'a.inf' = (New-Inf '05/06/2024' @(@('LG ULTRAGEAR (HDMI)', @('GSM5B7F', 'GSM5B80'), 'a.icm'), @('27GN950', @('GSM7750'), 'b.icm'), @('Other maker', @('AUS0001'), 'a.icm'))); 'a.icm' = $wide; 'b.icm' = $plain }, @{ 'hub.inf' = (New-Inf '05/06/2024' @(, @('A hub', 'USB0001', '')) 'System') })
Is 'a package for several monitors: an entry for each color profile, without other makers'' monitors' (& $show @(Read-Package 'https://a/1.zip' 'GSM' | Sort-Object { $_.Ids[0] })) "GSM5B7F+GSM5B80 'LG ULTRAGEAR' a.inf 2024-05-06 driver True 'a.icm' 12 colors, SHA-256 64`nGSM7750 '27GN950' a.inf 2024-05-06 driver True 'b.icm' 12 colors, SHA-256 64"
$script:Unsigned = 'a.inf'; Is '... not signed: only the color profile, and none that is only sRGB' (& $show @(Read-Package 'https://a/1.zip' 'GSM' | Sort-Object { $_.Ids[0] })) "GSM5B7F+GSM5B80 'LG ULTRAGEAR' a.inf 2024-05-06 driver False 'a.icm' 12 colors, SHA-256 64`nGSM7750 '27GN950' a.inf 2024-05-06 driver False '' 0 colors, SHA-256 0, left out: signature"
Keep 'https://a/2.zip' @(@{ 'x.inf' = (New-Inf '01/02/2023' @(@('24G2 (DP)', 'AOC2402', 'gone.icm'), @('24B2', 'AOC2403', ''), @('Q27', 'AOC2404', 'hdr.icm', $true))); 'hdr.icm' = $wide })
$script:Unsigned = '^$'; Is 'no color profile, one for HDR, and one that is missing: that is left out' (& $show @(Read-Package 'https://a/2.zip' 'AOC' 6>$null | Sort-Object { $_.Ids[0] })) "AOC2403 '24B2' x.inf 2023-01-02 driver True '' 0 colors, SHA-256 0`nAOC2404 'Q27' x.inf 2023-01-02 driver True 'hdr.icm' 12 colors, SHA-256 64"
$script:Unsigned = 'x.inf'; Is '... not signed: of no use, which the app then says' ((@(Read-Package 'https://a/2.zip' 'AOC' 6>$null) | ForEach-Object { "$($_.Ids) '$($_.Profile)' $($_.Left)" } | Sort-Object) -join ' | ') "AOC2403 '' signature | AOC2404 '' signature"
Keep 'https://a/4.zip' @(@{ 'p.inf' = (New-Inf '01/02/2026' @(, @('XG27', 'AUS2799', 'p.icm'))); 'p.icm' = $plain }, @{ 'b.inf' = (New-Inf '01/02/2026' @(, @('VP279', 'AUS27B0', 'b.icm'))); 'b.icm' = [byte[]](1..200) })
$script:Unsigned = '^$'; $script:Brings = 'p.inf'; Is 'a driver that brings a program along and has only sRGB; one with a broken color profile' (& $show @(Read-Package 'https://a/4.zip' 'AUS' 6>$null)) "AUS2799 'XG27' p.inf 2026-01-02 driver False '' 0 colors, SHA-256 0, left out: program"; $script:Brings = '^$'
Keep 'https://a/3.zip' @(); Is 'a package without a driver' (& $show @(Read-Package 'https://a/3.zip' 'AOC')) ''

# ---------------- which entries a list keeps
function Entry { param([string[]]$Models, [string[]]$Ids, [string]$Url, [string]$Date, [bool]$Driver = $true, [string[]]$Says = $Models, [string]$Sha = $Url, [string]$Left = '') [pscustomobject]@{ Models = $Models; Says = $Says; Ids = $Ids; Url = $Url; Inf = 'a.inf'; Version = '1'; Date = $Date; Driver = $Driver; Profile = 'a.icm'; ProfileSha256 = $Sha; Colors = @(); Left = $Left } }
$chosen = { param($All, $Letters = 'GSM') @(Select-Entries -All $All -Letters $Letters | ForEach-Object { "$($_.Url) $($_.Models -join '+')" }) -join ', ' }
Is 'the newest for a model' (& $chosen @((Entry 'A1' 'GSM0001' 'u1' '2020-01-01'), (Entry 'A1' 'GSM0001' 'u2' '2024-01-01'))) 'u2 A1'
Is 'one that Windows installs goes before a newer color profile alone' (& $chosen @((Entry 'A1' 'GSM0001' 'u1' '2020-01-01'), (Entry 'A1' 'GSM0001' 'u2' '2024-01-01' $false))) 'u1 A1'
Is 'one of no use only counts when there is no other' "$(& $chosen @((Entry 'A1' 'GSM0001' 'u1' '2020-01-01' $false), (Entry 'A1' 'GSM0001' 'u2' '2024-01-01' $false -Left 'program'))) | $(& $chosen @(, (Entry 'A1' 'GSM0001' 'u2' '2024-01-01' $false -Left 'program')))" 'u1 A1 | u2 A1'
Is 'two models with the same ID and the same family name: both stay' (& $chosen @((Entry 'A1' 'GSM0001' 'u1' '2020-01-01' -Says 'LG ULTRAGEAR'), (Entry 'B2' 'GSM0001' 'u2' '2024-01-01' -Says 'LG ULTRAGEAR'))) 'u1 A1, u2 B2'
Is 'an older one that has another ID as well stays' (& $chosen @((Entry 'A1' @('GSM0001', 'GSM0002') 'u1' '2020-01-01'), (Entry 'A1' 'GSM0001' 'u2' '2024-01-01'))) 'u1 A1, u2 A1'
Is 'the same content sold under several names is one entry' (& $chosen @((Entry 'A1' 'GSM0001' 'u1' '2024-01-01' -Says 'X' -Sha 's'), (Entry 'B2' 'GSM0001' 'u2' '2024-01-01' -Says 'X' -Sha 's'))) 'u1 A1+B2'
Is 'only monitors with these letters' (& $chosen @((Entry 'A1' 'ACI0001' 'u1' '2024-01-01'), (Entry 'A2' 'AUS0001' 'u2' '2024-01-01')) 'AUS') 'u2 A2'

# ---------------- writing it: not when much is missing, that is a website that is down
$one = { param([string[]]$Models) @($Models | ForEach-Object { Entry $_ 'GSM0001' "u$_" '2024-01-01' }) }; $f = "$W\lists\GSM.json"; $all = @(1..40 | ForEach-Object { "M$_" }); $script:Told = ''
function Say { param($Text) $script:Told += "$Text`n" }
$has = { @(Read-JsonFile $f | ForEach-Object { $_ }).Count }
Save-MonitorList -Entries (& $one $all) -File $f; Is 'a new list' (& $has) 40
Save-MonitorList -Entries (& $one $all[0..38]) -File $f; Is 'one model less: written, and said' "$(& $has) $($script:Told -match '1 of 40 are missing now: GSM0001 M40')" '39 True'
Save-MonitorList -Entries (& $one $all[0..19]) -File $f; Is 'half of the models gone, although the ID is still there: the old list stays' "$(& $has) $($script:Told -match 'stays as it is')" '39 True'
$Force = $true; Save-MonitorList -Entries (& $one $all[0..19]) -File $f; Is '... unless it is meant' (& $has) 20; $Force = $false

$env:FOXOS_TEST_MONITORS = $null; Remove-Item -LiteralPath $work -Recurse -Force -ErrorAction SilentlyContinue
Complete-Tests
