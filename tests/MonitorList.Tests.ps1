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
$near = { param($File, $Want) $c = @(Get-ProfileColors $File); $c.Count -eq 12 -and -not @(0..5 | Where-Object { [math]::Abs($c[6 + $_] - $Want[$_]) -gt 0.002 }).Count }
Ok 'the colors of sRGB, for the white of a screen' (& $near "$W\srgb.icm" (0.64, 0.33, 0.3, 0.6, 0.15, 0.06))
Ok 'the colors of P3' (& $near "$W\p3.icm" (0.68, 0.32, 0.265, 0.69, 0.15, 0.06))
Is '... and as they are in the file' ((@(Get-ProfileColors "$W\srgb.icm")[0..1] | ForEach-Object { $_.ToString('0.00', [Globalization.CultureInfo]::InvariantCulture) }) -join ' ') '0.65 0.33'
Is 'half a file has none' (@(Get-ProfileColors "$W\cut.icm").Count) 0
Is 'of no use alone: sRGB, a printer, half a file' (('srgb', 'p3', 'printer', 'cut' | ForEach-Object { Test-UselessProfile "$W\$_.icm" }) -join ' ') 'True False True True'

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
function Get-MonitorInfProblem { param($Path) if ((Split-Path $Path -Leaf) -match $script:Unsigned) { return "its driver isn't signed by Microsoft" }; return '' }
function Test-InCatalog { param($Path) return $true }
$show = { param($E) @($E | ForEach-Object { "$($_.Ids -join '+') '$($_.Says -join '+')' $($_.Inf) $($_.Date) driver $($_.Driver) '$($_.Profile)' $($_.Colors.Count) colors, SHA-256 $($_.ProfileSha256.Length)" }) -join "`n" }
$wide = New-Icc $p3; $plain = New-Icc $srgb
Keep 'https://a/1.zip' @(@{ 'a.inf' = (New-Inf '05/06/2024' @(@('LG ULTRAGEAR (HDMI)', @('GSM5B7F', 'GSM5B80'), 'a.icm'), @('27GN950', @('GSM7750'), 'b.icm'), @('Other maker', @('AUS0001'), 'a.icm'))); 'a.icm' = $wide; 'b.icm' = $plain }, @{ 'hub.inf' = (New-Inf '05/06/2024' @(, @('A hub', 'USB0001', '')) 'System') })
Is 'a package for several monitors: an entry for each color profile, without other makers'' monitors' (& $show @(Read-Package 'https://a/1.zip' 'GSM' | Sort-Object { $_.Ids[0] })) "GSM5B7F+GSM5B80 'LG ULTRAGEAR' a.inf 2024-05-06 driver True 'a.icm' 12 colors, SHA-256 64`nGSM7750 '27GN950' a.inf 2024-05-06 driver True 'b.icm' 12 colors, SHA-256 64"
$script:Unsigned = 'a.inf'; Is '... not signed: only for the one whose color profile says more than sRGB' (& $show @(Read-Package 'https://a/1.zip' 'GSM')) "GSM5B7F+GSM5B80 'LG ULTRAGEAR' a.inf 2024-05-06 driver False 'a.icm' 12 colors, SHA-256 64"
Keep 'https://a/2.zip' @(@{ 'x.inf' = (New-Inf '01/02/2023' @(@('24G2 (DP)', 'AOC2402', 'gone.icm'), @('24B2', 'AOC2403', ''), @('Q27', 'AOC2404', 'hdr.icm', $true))); 'hdr.icm' = $wide })
$script:Unsigned = '^$'; Is 'a color profile that is missing, none, and one for HDR' (& $show @(Read-Package 'https://a/2.zip' 'AOC' | Sort-Object { $_.Ids[0] })) "AOC2402 '24G2' x.inf 2023-01-02 driver True '' 0 colors, SHA-256 0`nAOC2403 '24B2' x.inf 2023-01-02 driver True '' 0 colors, SHA-256 0`nAOC2404 'Q27' x.inf 2023-01-02 driver True 'hdr.icm' 12 colors, SHA-256 64"
$script:Unsigned = 'x.inf'; Is '... not signed: of no use' (& $show @(Read-Package 'https://a/2.zip' 'AOC')) ''
Keep 'https://a/3.zip' @(); Is 'a package without a driver' (& $show @(Read-Package 'https://a/3.zip' 'AOC')) ''

# ---------------- which entries a list keeps
function Entry { param([string[]]$Models, [string[]]$Ids, [string]$Url, [string]$Date, [bool]$Driver = $true, [string[]]$Says = $Models, [string]$Sha = $Url) [pscustomobject]@{ Models = $Models; Says = $Says; Ids = $Ids; Url = $Url; Inf = 'a.inf'; Version = '1'; Date = $Date; Driver = $Driver; Profile = 'a.icm'; ProfileSha256 = $Sha; Colors = @() } }
$kept = { param($All, $Letters = 'GSM') @(Select-Entries -All $All -Letters $Letters | ForEach-Object { "$($_.Url) $($_.Models -join '+')" }) -join ', ' }
Is 'the newest for a model' (& $kept @((Entry 'A1' 'GSM0001' 'u1' '2020-01-01'), (Entry 'A1' 'GSM0001' 'u2' '2024-01-01'))) 'u2 A1'
Is 'one that Windows installs goes before a newer color profile alone' (& $kept @((Entry 'A1' 'GSM0001' 'u1' '2020-01-01'), (Entry 'A1' 'GSM0001' 'u2' '2024-01-01' $false))) 'u1 A1'
Is 'two models with the same ID and the same family name: both stay' (& $kept @((Entry 'A1' 'GSM0001' 'u1' '2020-01-01' -Says 'LG ULTRAGEAR'), (Entry 'B2' 'GSM0001' 'u2' '2024-01-01' -Says 'LG ULTRAGEAR'))) 'u1 A1, u2 B2'
Is 'an older one that has another ID as well stays' (& $kept @((Entry 'A1' @('GSM0001', 'GSM0002') 'u1' '2020-01-01'), (Entry 'A1' 'GSM0001' 'u2' '2024-01-01'))) 'u1 A1, u2 A1'
Is 'the same content sold under several names is one entry' (& $kept @((Entry 'A1' 'GSM0001' 'u1' '2024-01-01' -Says 'X' -Sha 's'), (Entry 'B2' 'GSM0001' 'u2' '2024-01-01' -Says 'X' -Sha 's'))) 'u1 A1+B2'
Is 'only monitors with these letters' (& $kept @((Entry 'A1' 'ACI0001' 'u1' '2024-01-01'), (Entry 'A2' 'AUS0001' 'u2' '2024-01-01')) 'AUS') 'u2 A2'

$env:FOXOS_TEST_MONITORS = $null; Remove-Item -LiteralPath $work -Recurse -Force -ErrorAction SilentlyContinue
Complete-Tests
