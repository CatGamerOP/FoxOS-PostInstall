# Driver packages thrown together by chance, on PCs thrown together by chance. A small Windows stands in for the real one: it gives an .inf to
# every device that it lists and takes it when it fits more exactly, is newer by date, or else by version (measured on a test PC). Whatever
# comes up, some things may never happen: a working disk controller or graphics card changed without a question, a device that isn't
# done behind an OK. -Cases / -Seed: more or other ones.
param([int]$Cases = 150, [int]$Seed = 20261228)
. "$PSScriptRoot\lib\TestHelpers.ps1" -Name "driverrandom$Seed"
$dice = New-Object Random $Seed; $pick = { param($List) @($List)[$dice.Next(@($List).Count)] }
$W = $script:Tmp; $script:DriverSupportUrl = ''

# ---------------- the made-up Windows
$script:Pc = [ordered]@{}   # device path -> what it is and what it has
function Get-DeviceInventory { return @($script:Pc.Values | ForEach-Object { [pscustomobject]@{ PnpId = $_.Id; Ids = $_.Ids; Name = $_.Name; Category = $_.Kind; Vendor = 'Intel'; State = $_.State; DriverVersion = $_.Ver; DriverProvider = $(if ($_.State -eq 'Generic') { 'Microsoft' } elseif ($_.State -eq 'Vendor') { 'Intel' } else { '' }); DriverDate = $_.Date; ErrorCode = 0; InfName = 'x.inf' } }) }
function Get-DeviceDriverVersion { param($PnpId) return $script:Pc[$PnpId].Ver }
function Get-DeviceMatchingId { param($PnpId) return $script:Pc[$PnpId].By }
function Get-DeviceProblem { param($PnpId) return $script:Pc[$PnpId].Code }
function Start-Sleep { }
function Save-WebFile { param($Url, $Destination, $Headers) return $Destination }
function Expand-DriverArchive { param($Zip) return $script:Folder }
function Test-Internet { return $true }
function Invoke-Program { param($FilePath, $Arguments, $TimeoutMinutes, [switch]$Hidden)
    $what = [regex]::Match($Arguments, '^/add-driver "(.+)" /install$').Groups[1].Value; if (-not $what) { throw "unexpected: $FilePath $Arguments" }
    $script:Given += @(Get-ChildItem -Path $what | ForEach-Object Name); $code = 259
    foreach ($f in Get-ChildItem -Path $what) {
        $i = Read-Inf -Path $f.FullName
        foreach ($d in $script:Pc.Values) {
            $rank = Get-MatchRank -Device $d -DriverIds $i.Ids; if ($rank -lt 0 -or $i.Kind -ne 'Driver') { continue }
            if ($d.State -eq 'Vendor') {
                $has = [array]::IndexOf([object[]]$d.Ids, $d.By); $days = ($i.Date - $d.Date).TotalDays
                if ($rank -gt $has -or ($rank -eq $has -and ($days -lt 0 -or ($days -eq 0 -and (Compare-DriverVersion $i.Version $d.Ver) -le 0)))) { continue }
            }
            $d.State = 'Vendor'; $d.Ver = $i.Version; $d.Date = $i.Date; $d.By = $d.Ids[$rank]; $code = 0
            $d.Code = $(if ($dice.Next(12) -eq 0) { & $pick @(10, 43, 14) } else { 0 })
        }
    }
    return $(if ($code -eq 0 -and $dice.Next(15) -eq 0) { 3010 } else { $code })
}

# ---------------- chance
$dates = @('2024-01-10', '2025-01-10', '2026-01-10' | ForEach-Object { [datetime]$_ })
function New-Pc {
    $script:Pc = [ordered]@{}
    foreach ($n in 1..$dice.Next(2, 6)) {
        $chip = "PCI\VEN_8086&DEV_$('{0:X4}' -f $n)"; $ids = @("$chip&SUBSYS_0001104$n", $chip); $state = & $pick @('Missing', 'Missing', 'Generic', 'Vendor', 'Vendor', 'Vendor')
        $script:Pc["$chip\1"] = [pscustomobject]@{ Id = "$chip\1"; Ids = $ids; Name = "Device $n"; Kind = & $pick @('Storage', 'Storage', 'Graphics', 'Chipset', 'Chipset', 'LAN', 'Audio', 'Other', 'USB'); State = $state; Code = 0
            Ver = $(switch ($state) { 'Missing' { '' } 'Generic' { '10.0.26100.1' } default { "$($dice.Next(2, 6)).0.0.0" } }); Date = $(if ($state -eq 'Vendor') { & $pick $dates }); By = $(if ($state -eq 'Vendor') { & $pick $ids } else { '' }) }
    }
}
function New-Package {
    param([int]$Number)
    $script:Folder = "$W\p$Number"; [void][IO.Directory]::CreateDirectory($script:Folder); $page = @(); $best = $null
    foreach ($k in 1..$dice.Next(1, 4)) {
        $on = @($script:Pc.Values | Where-Object { $dice.Next(100) -lt 55 }); if (-not $on) { $on = @(& $pick @($script:Pc.Values)) }
        $ids = @($on | ForEach-Object { & $pick $_.Ids }); $ver = "$($dice.Next(2, 7)).0.0.0"; $date = & $pick $dates; $ext = $k -gt 1 -and $dice.Next(8) -eq 0
        $t = @('[Version]', 'Signature = "$Windows NT$"', "Class = $(if ($ext) { 'Extension' } else { 'System' })", 'Provider = Intel', "DriverVer = $($date.ToString('MM/dd/yyyy', [Globalization.CultureInfo]::InvariantCulture)),$ver", '[Manufacturer]', 'M = Std,NTamd64,NTarm64') + @(foreach ($a in 'amd64', 'arm64') { "[Std.NT$a]"; $ids | ForEach-Object { "d = I, $_" } })
        [IO.File]::WriteAllText("$script:Folder\f$k.inf", ($t -join "`r`n")); if ($ext) { continue }
        # Its page can leave devices out.
        $page += @($ids | Where-Object { $dice.Next(100) -lt 65 }); if (-not $best -or (Compare-DriverVersion $ver $best.Ver) -gt 0) { $best = @{ Ver = $ver; Date = $date } }
    }
    if (-not $page) { return }
    $i = New-DriverItem -Title "Package $Number" -Version $best.Ver -Date $best.Date -Url "https://x/p$Number.cab" -Source 'catalog' -Category (& $pick @('Storage', 'Chipset', 'LAN', 'Other', 'USB')); $i.HardwareIds = @($page | Select-Object -Unique); return $i
}
function Get-Offer { param($Item) return @(Select-MatchingDrivers -Items @($Item) -Hw ([pscustomobject]@{ CpuVendor = 'Other'; HasNvidia = $false; HasAmdGpu = $false; Devices = @(Get-DeviceInventory) }) 6>$null)[0] }

# ---------------- what may never happen
$broken = New-Object Collections.Generic.List[string]; $seen = @{}
for ($c = 1; $c -le $Cases; $c++) {
    New-Pc; $item = New-Package $c; if (-not $item) { continue }
    $o = Get-Offer $item; if (-not $o) { $seen['nothing offered']++; continue }
    foreach ($round in 1, 2) {
        # Ticked by itself, or by the customer, who then has said yes to what the window named.
        $self = $o.Recommended; $before = @{}; foreach ($d in $script:Pc.Values) { $before[$d.Id] = $d.PSObject.Copy() }
        $all = @(Read-InfFolders -Folders $script:Folder); $script:Given = @(); $script:DeviceNotes = @{}; Clear-Results
        Install-DriverItem -Item $o -Silent 6>$null; $r = $script:Results[0]
        $say = "case $c.$round ($(if ($self) { 'ticked' } else { 'asked' })) $($r.Status) '$($r.Detail)' given $($script:Given -join '+'):"; $fine = @($o.Targets | ForEach-Object PnpId) + @($o.AlsoIds)
        $seen[$r.Status]++; if ($script:Results.Count -ne 1) { $broken.Add("$say $($script:Results.Count) results") }
        foreach ($d in $script:Pc.Values) {
            $was = $before[$d.Id]; $works = $was.State -ne 'Missing'; $changed = $d.Ver -ne $was.Ver -or $d.State -ne $was.State; if (-not $changed) { continue }
            if ($self -and $works -and $was.Kind -in 'Storage', 'Graphics') { $broken.Add("$say $($d.Name) ($($was.Kind)) went from $($was.Ver) to $($d.Ver) without a question") }
            if ($fine -notcontains $d.Id -and $was.State -eq 'Vendor' -and ($was.Kind -in 'Storage', 'Graphics' -or (Compare-DriverVersion $d.Ver $was.Ver) -lt 0)) { $broken.Add("$say nobody was told about $($d.Name) ($($was.Kind)): $($was.Ver) to $($d.Ver)") }
        }
        foreach ($t in $o.Targets) {
            $d = $script:Pc[$t.PnpId]; $was = $before[$t.PnpId]
            # What the package has for it: Windows' choice among all of its files, and the newest of them.
            $for = @(Get-InfsFor -Target $d -Infs $all); $has = $for[0]; $newest = @($for | ForEach-Object Version | Sort-Object { ConvertTo-SortableVersion $_ } -Descending)[0]
            $done = $has -and $d.State -eq 'Vendor' -and (Compare-DriverVersion $d.Ver $has.Version) -ge 0 -and $d.Code -in 0, 14 -and -not ($was.State -eq 'Vendor' -and (Compare-DriverVersion $d.Ver $was.Ver) -lt 0)
            if (-not $done -and $r.Status -in 'OK', 'Skipped') { $broken.Add("$say $($d.Name) isn't done: $($was.Ver) -> $($d.Ver), the package has $($has.Version), code $($d.Code)") }
            if (-not $done -and $r.Status -in 'Manual', 'Failed' -and "$($r.Detail) $(@($script:Manual | ForEach-Object Details) -join ' ')" -notlike "*$($d.Name)*") { $broken.Add("$say $($d.Name) isn't named") }
            if ($done -and $d.Code -eq 0 -and (Compare-DriverVersion $d.Ver $newest) -ge 0 -and $r.Status -eq 'Failed' -and "$($r.Detail)" -like "*$($d.Name) *") { $broken.Add("$say $($d.Name) is fine") }
        }
        if (((Get-InstalledPackages) -contains $o.Url) -ne ($r.Status -in 'OK', 'Skipped')) { $broken.Add("$say in the list of installed packages: $((Get-InstalledPackages) -contains $o.Url)") }
        if ($round -eq 2 -or $r.Detail -notmatch 'left out|not installed, because') { break }
        # Held back: the next start offers it again. The customer agrees to what it names now, and then it goes through.
        $o = Get-Offer $item; if (-not $o) { $broken.Add("$say isn't offered at the next start"); break }
        $seen['held back, then agreed']++
    }
    if ($round -eq 2 -and $script:Results[0].Detail -match 'left out|not installed, because') { $broken.Add("$say still held back after the customer agreed") }
    Remove-Item -LiteralPath $script:Folder -Recurse -Force
}
Write-Output "   ($(($seen.Keys | Sort-Object | ForEach-Object { "$_ $($seen[$_])" }) -join ', '))"
Is "$Cases packages" (@($broken | Select-Object -First 12) -join "`n") ''
Ok 'every kind of result came up' ($seen['OK'] -and $seen['Manual'] -and $seen['Failed'] -and $seen['held back, then agreed'] -ge 3)

Complete-Tests
