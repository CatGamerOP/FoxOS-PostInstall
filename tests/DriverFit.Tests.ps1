# Does a driver package fit a device? A "no" means the app refuses to install it, so no ID may be misread - and an ID that only stands
# somewhere in the file isn't a device it is for. First small .inf files with every kind of ID, then the driver packages Windows itself
# keeps on this PC (only read): each device they list has to be accepted, devices of other packages must not be. -All: all of them
# instead of every fifth.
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
    '; %G% = I, PCI\VEN_1022&DEV_1649', '%H% = I, INTELAUDIO\FUNC_01&VEN_10EC&DEV_0274', '%I% = I, {5d624f94-8850-40c3-a3fa-a4fd2080baf3}\vwifimp_wfd', '%J% = I, \', '  PCI\VEN_1022&DEV_1650')
foreach ($id in 'PCI\VEN_8086&DEV_7A68', 'PCI\VEN_10EC&DEV_8125&SUBSYS_E0001458&REV_05', 'PCI\VEN_10EC&DEV_8126', 'USB\VID_1532&PID_0084&MI_02', 'RZCONTROL\VID_1532&PID_0084&MI_00', '*INT34C5', 'ACPI\INT34C5', 'ACPI\AMDI0030', 'HDAUDIO\FUNC_01&VEN_10EC&DEV_0897', 'INTELAUDIO\FUNC_01&VEN_10EC&DEV_0274', 'pci\ven_8086&dev_7a68', '{5D624F94-8850-40C3-A3FA-A4FD2080BAF3}\vwifimp_wfd', 'PCI\VEN_1022&DEV_1650') { Ok "listed: $id" (Fits $dir $id) }
foreach ($id in 'PCI\VEN_8086&DEV_7A6', 'PCI\VEN_8086&DEV_7A68&SUBSYS_11111111', 'HDAUDIO\FUNC_01&VEN_10EC&DEV_1168', 'PCI\VEN_1022&DEV_1649', 'USB\VID_1532&PID_0084') { Ok "not listed: $id" (-not (Fits $dir $id)) }
Ok 'one of the IDs of a device is enough' (Fits $dir @('PCI\VEN_8086&DEV_7A68&SUBSYS_11111111', 'PCI\VEN_8086&DEV_7A68'))
Ok 'a device without IDs counts as fitting' (Fits $dir @())
# The customer's Intel component of 2026-12-25: its ID has a dot, which the app took for the end of it.
Write-Inf 'SoftwareComponent' @('%A% = I,SWC\VID8086_IPFEF_1.0', '%B% = I,PCI\VEN_8086&DEV_1111')
Ok 'an ID with a dot' (Fits $dir 'SWC\VID8086_IPFEF_1.0'); Ok '... is not cut off there' (-not (Fits $dir 'SWC\VID8086_IPFEF_1'))
Ok 'a software component drives only its component' (-not (Fits $dir 'PCI\VEN_8086&DEV_1111'))
Is 'IDs read from a package on a website, with the dot' ((Get-InfHardwareIds -Text ([IO.File]::ReadAllText("$dir\x.inf"))) -join ' ') 'SWC\VID8086_IPFEF_1.0 PCI\VEN_8086&DEV_1111'
# IDs built from pieces that are defined in [Strings] (Brocade's bfadfcoe.inf in Windows Server, found by the first run on GitHub), a ;
# inside quotes, which is no comment, and an ID that only stands in [Strings] (from the review of 1.4.0).
[IO.File]::WriteAllText("$dir\x.inf", (@('[Version]', 'Signature = "$Windows NT$"', 'Class = SCSIAdapter', '[Manufacturer]', '%M% = Std,NTamd64', '[Std.NTamd64]', '%A% = I, PCI\%VENDOR%&%DEVICE_1%&CC_0C0400', '"Adapter; dual port" = I, PCI\VEN_1657&DEV_0099 ; PCI\VEN_1657&DEV_0098', '%B% = I, %WHOLE%', '%C% = I, %BUS%\VID_1532&PID_0084', '%D% = I, PCI\VEN_1657&%NOT_DEFINED%',
            '[I]', 'AddReg = "PCI\VEN_1657&DEV_0077"', '[Strings]', 'M = "Maker"', 'VENDOR = "VEN_1657"', 'DEVICE_1= "DEV_0014"', 'WHOLE = "PCI\VEN_1657&DEV_0022&SUBSYS_00221657"', 'BUS = USB', 'UNUSED = "PCI\VEN_1657&DEV_0055"') -join "`r`n"))
foreach ($id in 'PCI\VEN_1657&DEV_0014&CC_0C0400', 'PCI\VEN_1657&DEV_0099', 'PCI\VEN_1657&DEV_0022&SUBSYS_00221657', 'USB\VID_1532&PID_0084') { Ok "put together: $id" (Fits $dir $id) }
foreach ($id in 'PCI\VEN_1657&DEV_0098', 'PCI\VEN_1657', 'PCI\VEN_1657&DEV_0055', 'PCI\VEN_1657&DEV_0077') { Ok "not a device it is for: $id" (-not (Fits $dir $id)) }
$ids = Get-InfHardwareIds -Text ([IO.File]::ReadAllText("$dir\x.inf"))
Is 'the same for a package on a website: missing' (@('PCI\VEN_1657&DEV_0014&CC_0C0400', 'PCI\VEN_1657&DEV_0099', 'PCI\VEN_1657&DEV_0022&SUBSYS_00221657', 'USB\VID_1532&PID_0084' | Where-Object { $ids -notcontains $_ }) -join ' ') ''
Is '... and nothing that only stands somewhere in it' (@('PCI\VEN_1657&DEV_0098', 'PCI\VEN_1657&DEV_0055', 'PCI\VEN_1657&DEV_0077' | Where-Object { $ids -contains $_ }) -join ' ') ''
# Sections for other processors and for a later Windows; a section for this Windows takes the place of a general one.
$arm = "$env:PROCESSOR_ARCHITEW6432$env:PROCESSOR_ARCHITECTURE" -match 'ARM64'; $me, $not = if ($arm) { 'arm64', 'amd64' } else { 'amd64', 'arm64' }
[IO.File]::WriteAllText("$dir\x.inf", (@('[Version]', 'Signature = "$Windows NT$"', 'Class = System', '[Manufacturer]', "%M% = Std,NT$me,NT$me.10.0...19041,NT$me.10.0...99999,NT$not,NTx86", "%M% = Other,NT$me",
            "[Std.NT$me]", 'a = I, PCI\VEN_1111&DEV_0001', "[Std.NT$me.10.0...19041]", 'a = I, PCI\VEN_1111&DEV_0002', "[Std.NT$me.10.0...99999]", 'a = I, PCI\VEN_1111&DEV_0003', "[Std.NT$not]", 'a = I, PCI\VEN_1111&DEV_0004', '[Std.NTx86]', 'a = I, PCI\VEN_1111&DEV_0005', "[Other.NT$me]", 'a = I, PCI\VEN_1111&DEV_0006', '[Strings]', 'M = "Maker"') -join "`r`n"))
Is 'only the devices for this processor and this Windows' ((Get-InfHardwareIds -Text ([IO.File]::ReadAllText("$dir\x.inf"))) -join ' ') 'PCI\VEN_1111&DEV_0002 PCI\VEN_1111&DEV_0006'
Write-Inf 'Extension' @('%A% = I,PCI\VEN_8086&DEV_1111'); Ok 'an extension alone is no driver for the device' (-not (Fits $dir 'PCI\VEN_8086&DEV_1111'))
Write-Inf 'System' @('%A% = I,PCI\VEN_8086&DEV_7A68') ([Text.Encoding]::Unicode); Ok 'file in Unicode' (Fits $dir 'PCI\VEN_8086&DEV_7A68')
[IO.File]::WriteAllText("$dir\x.inf", "just some text about PCI\VEN_8086&DEV_7A68"); Ok 'not an .inf at all: fits nothing, and no error' (-not (Fits $dir 'PCI\VEN_8086&DEV_7A68'))
Write-Inf 'Net' @('%A% = I,PCI\VEN_10EC&DEV_8125'); $t = [IO.File]::ReadAllText("$dir\x.inf") -replace '(?m)^Class = Net', "Class = Net`r`nProvider = %M%`r`nDriverVer = 06/03/2026,1125.31.50.603"
[IO.File]::WriteAllText("$dir\x.inf", $t); $r = Read-Inf -Path "$dir\x.inf"; Is 'version, maker and kind' "$($r.Version) $($r.Provider) $($r.Kind)" '1125.31.50.603 Maker Driver'

# ---------------- the packages Windows keeps on this PC
# The IDs of an .inf, read a second way: [Manufacturer] names the sections, the one that fits this processor and Windows best counts, %x%
# stands for a text in [Strings].
function Get-ModelIds {
    param([string]$Text)
    $sec = @{}; $cur = ''; $held = ''
    foreach ($line in $Text.Split("`n")) {
        $l = $line.Trim(); if (-not $l -or $l[0] -eq ';') { continue }
        if ($l.Contains(';')) { $l = [regex]::Replace($l, '("[^"]*")|;.*$', '$1').Trim() }
        if ($held) { $l = "$held$l"; $held = '' }
        if ($l.EndsWith('\')) { $held = $l.Substring(0, $l.Length - 1); continue }
        if (-not $l) { continue }
        if ($l[0] -eq '[') { $cur = [regex]::Match($l, '^\[(.*?)\]').Groups[1].Value.Trim().Trim('"').ToLower(); if (-not $sec.ContainsKey($cur)) { $sec[$cur] = New-Object Collections.Generic.List[string] }; continue }
        if ($cur) { $sec[$cur].Add($l) }
    }
    $str = @{}
    foreach ($k in @($sec.Keys | Where-Object { $_ -eq 'strings' -or $_ -like 'strings.*' } | Sort-Object)) { foreach ($l in $sec[$k]) { $a, $b = $l.Split('=', 2); if ($b -and -not $str.ContainsKey($a.Trim().Trim('"'))) { $str[$a.Trim().Trim('"')] = [regex]::Match($b, '^\s*"?([^"]*)').Groups[1].Value.Trim() } } }
    $fill = { param($s) if ($s.Contains('%')) { [regex]::Replace($s, '%([^%\s]+)%', { param($m) if ($str.ContainsKey($m.Groups[1].Value)) { $str[$m.Groups[1].Value] } else { $m.Value } }) } else { $s } }
    $build = [Environment]::OSVersion.Version.Build; $kind = [int](Get-CimInstance Win32_OperatingSystem).ProductType   # 1: Windows for PCs, 2 and 3: Windows Server (GitHub's)
    foreach ($l in $sec['manufacturer']) {
        $p = @((& $fill $l.Substring($l.IndexOf('=') + 1)).Split(',') | ForEach-Object { $_.Trim().Trim('"') })
        $fits = @(foreach ($o in $p | Select-Object -Skip 1) {
                $d = $o.Split('.'); if ($d[0] -ne "NT$me") { continue }
                $v = @(foreach ($i in 1..5) { $x = 0; if ($d.Count -gt $i) { [void][int]::TryParse(($d[$i] -replace '^0x'), [ref]$x) }; $x })   # version, version, kind of Windows, edition, build
                if ($v[0] * 1000 + $v[1] -gt 10000 -or $v[2] -notin 0, $kind -or $v[4] -gt $build) { continue }
                [pscustomobject]@{ Name = "$($p[0]).$o"; Rank = '{0:D3}{1:D3}{2:D7}{3}' -f $v[0], $v[1], $v[4], $v[2] }
            })
        $n = if ($fits) { ($fits | Sort-Object Rank -Descending | Select-Object -First 1).Name } else { continue }
        foreach ($l in $sec[$n.ToLower()]) {
            if (-not $l) { continue }
            $right = [regex]::Match($l, '^(?:"[^"]*"|[^"=])*=(.*)$').Groups[1].Value
            foreach ($i in $right.Split(',') | Select-Object -Skip 1) { $i = (& $fill $i).Trim().Trim('"').Trim(); if ($i.Contains('\') -or $i -like '`**') { $i } }
        }
    }
}
$text = { param($B) if ($B.Length -ge 2 -and $B[0] -eq 0xFF -and $B[1] -eq 0xFE) { [Text.Encoding]::Unicode.GetString($B, 2, $B.Length - 2) } elseif ($B.Length -ge 4 -and $B[1] -eq 0 -and $B[3] -eq 0) { [Text.Encoding]::Unicode.GetString($B) } else { [Text.Encoding]::GetEncoding(1252).GetString($B) } }
$store = "$env:windir\System32\DriverStore\FileRepository"
$dirs = @(Get-ChildItem -LiteralPath $store -Directory -ErrorAction SilentlyContinue | Sort-Object Name)
if (-not $All) { $dirs = @(0..($dirs.Count - 1) | Where-Object { $_ % 5 -eq 0 } | ForEach-Object { $dirs[$_] }) }
$packages = foreach ($d in $dirs) {
    $ids = New-Object 'Collections.Generic.HashSet[string]' ([StringComparer]::OrdinalIgnoreCase); $any = $false
    foreach ($f in Get-ChildItem -LiteralPath $d.FullName -Filter *.inf -File) {
        $t = & $text ([IO.File]::ReadAllBytes($f.FullName)); $any = $true
        $class = [regex]::Match($t, '(?im)^\s*Class\s*=\s*"?(\w+)').Groups[1].Value
        if ($class -eq 'Extension') { continue }
        foreach ($i in Get-ModelIds $t) { if ($class -ne 'SoftwareComponent' -or $i -like 'SWC\*') { [void]$ids.Add($i) } }
    }
    if ($any) { [pscustomobject]@{ Dir = $d; Ids = @($ids) } }
}
$n = 0; $refused = New-Object Collections.Generic.List[string]; $accepted = New-Object Collections.Generic.List[string]; $others = 0
$pool = @($packages | ForEach-Object { $_.Ids | Where-Object { $_ -match 'VEN_|VID_|^SWC' } | Select-Object -First 3 } | Select-Object -Unique)
$k = 0
foreach ($p in $packages) {
    $infs = @(Read-InfFolders -Folders $p.Dir.FullName)
    $t = @($p.Ids | ForEach-Object { [pscustomobject]@{ Name = $_; Ids = @($_) } }); $n += $t.Count
    if ($t) { foreach ($u in Get-UnlistedTargets -Infs $infs -Targets $t) { $refused.Add("$($p.Dir.Name): $($u.Name)") } }
    # IDs of other packages, and everything the app takes for a device of this one although the second way of reading doesn't.
    $t = @(foreach ($j in 1..8) { $k = ($k + 37) % [math]::Max(1, $pool.Count); $i = $pool[$k]; if ($i -and $p.Ids -notcontains $i) { [pscustomobject]@{ Name = $i; Ids = @($i) } } })
    if ($t) { $others += $t.Count; $not = @(Get-UnlistedTargets -Infs $infs -Targets $t | ForEach-Object Name); foreach ($x in $t) { if ($not -notcontains $x.Name) { $accepted.Add("$($p.Dir.Name): $($x.Name)") } } }
    $own = New-Object 'Collections.Generic.HashSet[string]' ([StringComparer]::OrdinalIgnoreCase); foreach ($i in $p.Ids) { [void]$own.Add((ConvertTo-MatchId $i)) }
    foreach ($inf in $infs | Where-Object Kind -eq 'Driver') { foreach ($i in $inf.Ids) { if ($i.Contains('\') -and -not $own.Contains($i)) { $accepted.Add("$($p.Dir.Name): $i (own)") } } }
}
Ok "there are driver packages to look at ($(@($packages).Count), $n devices)" ($n -gt 300)
Is "devices of their own package that are refused (of $n)" (@($refused | Select-Object -First 10) -join "`n") ''
Is "devices that are accepted although the package isn't for them (of $others from other packages)" (@($accepted | Select-Object -First 10) -join "`n") ''

# ---------------- the devices of this PC: Windows has picked their drivers by an ID that has to be on the list
$bad = New-Object Collections.Generic.List[string]; $seen = @{}; $count = 0
foreach ($d in Get-CimInstance Win32_PnPEntity -Property PNPDeviceID -ErrorAction SilentlyContinue) {
    $drv = Get-DeviceDriver $d.PNPDeviceID; if (-not $drv -or -not $drv.InfName -or -not $drv.MatchingId) { continue }
    if (-not $seen.ContainsKey($drv.InfName)) { $seen[$drv.InfName] = Read-Inf -Path "$env:windir\INF\$($drv.InfName)" }
    if (-not $seen[$drv.InfName]) { continue }
    $count++; if (-not $seen[$drv.InfName].Ids.Contains($drv.MatchingId)) { $bad.Add("$($drv.InfName): $($drv.MatchingId)") }
}
Is "drivers in use on this PC that would be refused (of $count)" (@($bad | Select-Object -Unique -First 10) -join "`n") ''
Write-Output "   ($(@($packages).Count) packages, $n devices of their own, $others of others, $count devices of this PC)"
Complete-Tests
