# Does a driver package fit a device? A "no" means the app refuses to install it, so no ID may be misread. First small .inf files
# with every kind of ID, then the driver packages Windows itself keeps on this PC (only read): each device they list has to be
# accepted, devices of other packages must not be. -All: all of them instead of every fifth.
param([switch]$All)
. "$PSScriptRoot\lib\TestHelpers.ps1" -Name 'driverfit'

function Fits { param([string]$Dir, [string[]]$Ids) return (-not @(Get-UnlistedTargets -Folders $Dir -Targets @([pscustomobject]@{ Name = 'x'; Ids = $Ids })).Count) }
$dir = Join-Path $script:Tmp 'pkg'; [void][IO.Directory]::CreateDirectory($dir)
function Write-Inf {
    param([string]$Class, [string[]]$Lines, [Text.Encoding]$Encoding = [Text.Encoding]::ASCII)
    $t = @('[Version]', 'Signature = "$Windows NT$"', "Class = $Class", '[Manufacturer]', '%M% = Std,NTamd64.10.0', '[Std.NTamd64.10.0]') + $Lines + @('[Strings]', 'M = "Maker"')
    [IO.File]::WriteAllText("$dir\x.inf", ($t -join "`r`n"), $Encoding)
}

# ---------------- every kind of ID
Write-Inf 'System' @(
    '%A% = I,PCI\VEN_8086&DEV_7A68', '%B%=I, PCI\VEN_10EC&DEV_8125&SUBSYS_E0001458&REV_05,PCI\VEN_10EC&DEV_8126', '"Quoted, name" = I, "USB\VID_1532&PID_0084&MI_02"',
    '%C% = I, RZCONTROL\VID_1532&PID_0084&MI_00', '%D% = I, *INT34C5', '%E% = I, ACPI\AMDI0030', '%F% = I,HDAUDIO\FUNC_01&VEN_10EC&DEV_0897 ; HDAUDIO\FUNC_01&VEN_10EC&DEV_1168',
    '; %G% = I, PCI\VEN_1022&DEV_1649', '%H% = I, INTELAUDIO\FUNC_01&VEN_10EC&DEV_0274', '%I% = I, {5d624f94-8850-40c3-a3fa-a4fd2080baf3}\vwifimp_wfd')
foreach ($id in 'PCI\VEN_8086&DEV_7A68', 'PCI\VEN_10EC&DEV_8125&SUBSYS_E0001458&REV_05', 'PCI\VEN_10EC&DEV_8126', 'USB\VID_1532&PID_0084&MI_02', 'RZCONTROL\VID_1532&PID_0084&MI_00', '*INT34C5', 'ACPI\INT34C5', 'ACPI\AMDI0030', 'HDAUDIO\FUNC_01&VEN_10EC&DEV_0897', 'INTELAUDIO\FUNC_01&VEN_10EC&DEV_0274', 'pci\ven_8086&dev_7a68', '{5D624F94-8850-40C3-A3FA-A4FD2080BAF3}\vwifimp_wfd') { Ok "listed: $id" (Fits $dir $id) }
foreach ($id in 'PCI\VEN_8086&DEV_7A6', 'PCI\VEN_8086&DEV_7A68&SUBSYS_11111111', 'HDAUDIO\FUNC_01&VEN_10EC&DEV_1168', 'PCI\VEN_1022&DEV_1649', 'USB\VID_1532&PID_0084') { Ok "not listed: $id" (-not (Fits $dir $id)) }
Ok 'one of the IDs of a device is enough' (Fits $dir @('PCI\VEN_8086&DEV_7A68&SUBSYS_11111111', 'PCI\VEN_8086&DEV_7A68'))
Ok 'a device without IDs counts as fitting' (Fits $dir @())
# The customer's Intel component of 2026-12-25: its ID has a dot, which the app took for the end of it.
Write-Inf 'SoftwareComponent' @('%A% = I,SWC\VID8086_IPFEF_1.0', '%B% = I,PCI\VEN_8086&DEV_1111')
Ok 'an ID with a dot' (Fits $dir 'SWC\VID8086_IPFEF_1.0'); Ok '... is not cut off there' (-not (Fits $dir 'SWC\VID8086_IPFEF_1'))
Ok 'a software component drives only its component' (-not (Fits $dir 'PCI\VEN_8086&DEV_1111'))
Is 'IDs read from a package on a website, with the dot' ((Get-InfHardwareIds -Text '%A% = I,SWC\VID8086_IPFEF_1.0') -join ' ') 'SWC\VID8086_IPFEF_1.0'
# IDs built from pieces that are defined in [Strings] (Brocade's bfadfcoe.inf in Windows Server, found by the first run on GitHub), and
# a ; inside quotes, which is no comment.
[IO.File]::WriteAllText("$dir\x.inf", (@('[Version]', 'Class = SCSIAdapter', '[Manufacturer]', '%M% = Std,NTamd64', '[Std.NTamd64]', '%A% = I, PCI\%VENDOR%&%DEVICE_1%&CC_0C0400', '"Adapter; dual port" = I, PCI\VEN_1657&DEV_0099 ; PCI\VEN_1657&DEV_0098', '%B% = I, %WHOLE%', '%C% = I, %BUS%\VID_1532&PID_0084', '%D% = I, PCI\VEN_1657&%NOT_DEFINED%',
            'CopyFiles = "%12%\drivers\x;y.sys"', '[Strings]', 'M = "Maker"', 'VENDOR = "VEN_1657"', 'DEVICE_1= "DEV_0014"', 'WHOLE = "PCI\VEN_1657&DEV_0022&SUBSYS_00221657"', 'BUS = USB', '[Strings.0409]', 'VENDOR = "VEN_FFFF"') -join "`r`n"))
foreach ($id in 'PCI\VEN_1657&DEV_0014&CC_0C0400', 'PCI\VEN_1657&DEV_0099', 'PCI\VEN_1657&DEV_0022&SUBSYS_00221657', 'USB\VID_1532&PID_0084') { Ok "put together: $id" (Fits $dir $id) }
foreach ($id in 'PCI\VEN_1657&DEV_0098', 'PCI\VEN_FFFF&DEV_0014&CC_0C0400', 'PCI\VEN_1657') { Ok "not in it: $id" (-not (Fits $dir $id)) }
$ids = Get-InfHardwareIds -Text ([IO.File]::ReadAllText("$dir\x.inf"))
Is 'the same for a package on a website: missing' (@('PCI\VEN_1657&DEV_0014&CC_0C0400', 'PCI\VEN_1657&DEV_0099', 'PCI\VEN_1657&DEV_0022&SUBSYS_00221657', 'USB\VID_1532&PID_0084' | Where-Object { $ids -notcontains $_ }) -join ' ') ''
Ok '... and nothing from the comment' (-not @($ids -like '*DEV_0098*').Count)
Write-Inf 'Extension' @('%A% = I,PCI\VEN_8086&DEV_1111'); Ok 'an extension alone is no driver for the device' (-not (Fits $dir 'PCI\VEN_8086&DEV_1111'))
foreach ($e in [Text.Encoding]::Unicode, [Text.Encoding]::BigEndianUnicode, (New-Object Text.UTF8Encoding($true))) { Write-Inf 'System' @('%A% = I,PCI\VEN_8086&DEV_7A68') $e; Ok "file in $($e.EncodingName)" (Fits $dir 'PCI\VEN_8086&DEV_7A68') }

# ---------------- the packages Windows keeps on this PC
# The IDs of an .inf the way Windows reads them: [Manufacturer] names the sections, %x% stands for a text in [Strings].
function Get-ModelIds {
    param([string]$Text)
    $sec = @{}; $cur = ''
    foreach ($line in $Text.Split("`n")) {
        $l = $line.Trim(); if (-not $l -or $l[0] -eq ';') { continue }
        if ($l.Contains(';')) { $l = [regex]::Replace($l, '("[^"]*")|;.*$', '$1').Trim() }
        if ($l[0] -eq '[') { $cur = [regex]::Match($l, '^\[(.*?)\]').Groups[1].Value.Trim().Trim('"').ToLower(); if (-not $sec.ContainsKey($cur)) { $sec[$cur] = New-Object Collections.Generic.List[string] }; continue }
        if ($cur) { $sec[$cur].Add($l) }
    }
    $str = @{}
    foreach ($k in @($sec.Keys | Where-Object { $_ -eq 'strings' -or $_ -like 'strings.*' } | Sort-Object)) { foreach ($l in $sec[$k]) { $a, $b = $l.Split('=', 2); if ($b -and -not $str.ContainsKey($a.Trim().Trim('"'))) { $str[$a.Trim().Trim('"')] = [regex]::Match($b, '^\s*"?([^"]*)').Groups[1].Value.Trim() } } }
    $fill = { param($s) if ($s.Contains('%')) { [regex]::Replace($s, '%([^%\s]+)%', { param($m) if ($str.ContainsKey($m.Groups[1].Value)) { $str[$m.Groups[1].Value] } else { $m.Value } }) } else { $s } }
    $names = foreach ($l in $sec['manufacturer']) { if ($l) { $p = @((& $fill $l.Substring($l.IndexOf('=') + 1)).Split(',') | ForEach-Object { $_.Trim().Trim('"') }); $p[0]; foreach ($o in $p | Select-Object -Skip 1) { "$($p[0]).$o" } } }
    foreach ($n in $names | Select-Object -Unique) {
        foreach ($l in $sec[$n.ToLower()]) {
            if (-not $l) { continue }
            $right = [regex]::Match($l, '^(?:"[^"]*"|[^"=])*=(.*)$').Groups[1].Value
            foreach ($i in $right.Split(',') | Select-Object -Skip 1) { $i = (& $fill $i).Trim().Trim('"').Trim(); if ($i.Contains('\') -or $i -like '`**') { $i } }
        }
    }
}
$store = "$env:windir\System32\DriverStore\FileRepository"
$dirs = @(Get-ChildItem -LiteralPath $store -Directory -ErrorAction SilentlyContinue | Sort-Object Name)
if (-not $All) { $dirs = @(0..($dirs.Count - 1) | Where-Object { $_ % 5 -eq 0 } | ForEach-Object { $dirs[$_] }) }
$packages = foreach ($d in $dirs) {
    $ids = New-Object 'Collections.Generic.HashSet[string]' ([StringComparer]::OrdinalIgnoreCase); $texts = ''
    foreach ($f in Get-ChildItem -LiteralPath $d.FullName -Filter *.inf -File) {
        $t = ConvertFrom-InfBytes ([IO.File]::ReadAllBytes($f.FullName)); $texts += $t
        $addOn = $t -match $script:AddOnInfClassRx
        if ($addOn -and $t -notmatch $script:SoftwareInfClassRx) { continue }
        foreach ($i in Get-ModelIds $t) { if (-not $addOn -or $i -like 'SWC\*') { [void]$ids.Add($i) } }
    }
    if ($texts) { [pscustomobject]@{ Dir = $d; Ids = @($ids); Text = $texts } }
}
$n = 0; $refused = New-Object Collections.Generic.List[string]; $accepted = New-Object Collections.Generic.List[string]; $others = 0
$pool = @($packages | ForEach-Object { $_.Ids | Where-Object { $_ -match 'VEN_|VID_|^SWC' } | Select-Object -First 3 } | Select-Object -Unique)
$k = 0
foreach ($p in $packages) {
    $t = @($p.Ids | ForEach-Object { [pscustomobject]@{ Name = $_; Ids = @($_) } }); $n += $t.Count
    if ($t) { foreach ($u in Get-UnlistedTargets -Folders $p.Dir.FullName -Targets $t) { $refused.Add("$($p.Dir.Name): $($u.Name)") } }
    $t = @(foreach ($j in 1..8) { $k = ($k + 37) % [math]::Max(1, $pool.Count); $i = $pool[$k]; if ($i -and $p.Ids -notcontains $i -and $p.Text.IndexOf($i.Split('\')[1], [StringComparison]::OrdinalIgnoreCase) -lt 0) { [pscustomobject]@{ Name = $i; Ids = @($i) } } })
    if ($t) { $others += $t.Count; $not = @(Get-UnlistedTargets -Folders $p.Dir.FullName -Targets $t | ForEach-Object Name); foreach ($x in $t) { if ($not -notcontains $x.Name) { $accepted.Add("$($p.Dir.Name): $($x.Name)") } } }
}
Ok "there are driver packages to look at ($(@($packages).Count), $n devices)" ($n -gt 300)
# Left out: a tape drive in Windows' own tape.inf, whose SCSI ID holds a space.
$wrong = @($refused | Where-Object { $_ -notmatch ': SCSI\\.*\s' } | Select-Object -First 10)
Is "devices of their own package that are refused (of $n)" ($wrong -join "`n") ''
# The lines about them, to see what the app doesn't understand.
foreach ($w in $wrong | Select-Object -First 3) {
    $dir, $id = $w -split ': ', 2; $part = [regex]::Match($id, '(DEV|PID)_[0-9A-Fa-f]{4}').Value; if (-not $part) { $part = $id.Split('\')[1] }
    ($packages | Where-Object { $_.Dir.Name -eq $dir }).Text -split '\r?\n' | Where-Object { $_.Contains($part) } | Select-Object -First 6 | ForEach-Object { Write-Output "     $id in the .inf: $($_.Trim())" }
}
Is "devices of other packages that are accepted (of $others)" (@($accepted | Select-Object -First 10) -join "`n") ''
Write-Output "   ($(@($packages).Count) packages, $n devices of their own, $others of others)"
Complete-Tests
