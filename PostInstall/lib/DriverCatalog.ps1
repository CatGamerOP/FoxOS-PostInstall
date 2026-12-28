# Looks the PC's devices up in the Microsoft Update Catalog. Loaded by Drivers.ps1.
# Windows PowerShell 5.1 compatible. Keep this file ASCII-only.

# ---------------------------------------------------------------- Microsoft Update Catalog
# Every driver Windows Update knows, searchable by hardware ID, as small packages of .inf files (.cab). Often newer than
# the motherboard's site, and it also covers boards whose site refuses scripts (Gigabyte, MSI). What to know about it:
# - A search shows 25 rows, newest first, but out of at most 1000 hits: for common chips the newest drivers aren't among
#   them. With the year added ("PCI\VEN_8086&DEV_7A68 2026" - each entry's description names it) they are.
# - After some 200 searches within a few minutes it answers "Too many search requests" for about three minutes. So there is
#   one search per driver package instead of one per device, a limit per run, and answers are kept for half a day.
# - A row doesn't say which hardware IDs and which processor an entry is for. Its details page does.
# - The same driver is listed many times: once per PC maker and Windows version it was published for.

$script:CatalogBase = 'https://www.catalog.update.microsoft.com'
$script:CatalogMaxSearches = 60
$script:CatalogCacheHours = 12
$script:CatalogSearches = 0      # sent in this run
$script:CatalogBusy = $null      # a stopwatch: since when it asks to wait (the PC's clock jumps when the time zone is set)
$script:CatalogDown = ''         # why it can't be reached
$script:CatalogFails = 0         # pages that failed in a row
$script:CatalogUnread = @{}      # entries whose details page failed (url -> error), not asked for again
$script:CatalogCache = $null
$script:Win11ReleaseBuilds = @{ '21H2' = 22000; 'Cobalt' = 22000; '22H2' = 22621; 'Nickel' = 22621; '23H2' = 22631; '24H2' = 26100; 'Germanium' = 26100; '25H2' = 26200; '26H1' = 28000; '26H2' = 26300 }
# Checklist links for when a driver couldn't be installed. intel.com refuses scripts, so these pages open in the browser.
$script:IntelWifiDownloadUrl = 'https://www.intel.com/content/www/us/en/download/19351/intel-wireless-wi-fi-drivers-for-windows-10-and-windows-11.html'
$script:IntelMeDownloadUrl = 'https://www.intel.com/content/www/us/en/download/682431/intel-management-engine-drivers-for-windows-10-and-windows-11.html'

# Rows of a search result page: @{ Busy; Total; Rows }. Throws when it isn't a result page.
function ConvertFrom-CatalogSearchPage {
    param([Parameter(Mandatory)][string]$Html)
    $busy = $Html -match 'id="[^"]*searchThrottled"'
    $rows = @(foreach ($m in [regex]::Matches($Html, '(?s)<tr id="(?<id>[0-9a-f\-]{36})_R\d+".*?</tr>')) {
            $cells = @([regex]::Matches($m.Value, '(?s)<td[^>]*>(.*?)</td>') | ForEach-Object {
                    [Net.WebUtility]::HtmlDecode((($_.Groups[1].Value -replace '<[^>]+>', ' ') -replace '\s+', ' ').Trim()) })
            if ($cells.Count -lt 7) { continue }
            $date = ''
            try { $date = [datetime]::Parse($cells[4], [Globalization.CultureInfo]::GetCultureInfo('en-US')).ToString('yyyy-MM-dd', [Globalization.CultureInfo]::InvariantCulture) } catch {}
            # Older entries have no version of their own, only in the title ("INTEL - System - 7/18/1968 12:00:00 AM - 10.1.46.5"; not
            # the size of "Philips 242B7Q (23.8 inch Wide LCD MONITOR)").
            $ver = $cells[5]
            if ($ver -notmatch '^\d+(\.\d+)+$') { $v = [regex]::Matches($cells[1], '(?<![\d.])\d+(?:\.\d+)+(?![\d.]|\s*-?\s*inch)'); $ver = if ($v.Count) { $v[$v.Count - 1].Value } else { '' } }
            [pscustomobject]@{ Id = $m.Groups['id'].Value; Title = $cells[1]; Products = $cells[2]; Class = $cells[3]; Date = $date; Version = $ver; Size = ($cells[6] -replace '\s+\d+$', ''); Bytes = ($cells[6] -replace '^.*\s', '') }
        })
    if (-not $busy -and -not $rows -and $Html -notmatch 'id="[^"]*noResultText"') { throw 'unexpected answer from the catalog' }
    $total = [regex]::Match($Html, '(?s)searchDuration"[^>]*>[^<]*?\bof\s+(\d+)')
    return [pscustomobject]@{ Busy = $busy; Total = $(if ($total.Success) { [int]$total.Groups[1].Value } else { $rows.Count }); Rows = $rows }
}

# An entry's details page: processor, hardware IDs, device names, driver maker and driver date.
function ConvertFrom-CatalogDetailsPage {
    param([Parameter(Mandatory)][string]$Html)
    $field = { param($id) $m = [regex]::Match($Html, ('(?s)id="ScopedViewHandler_{0}"[^>]*>(.*?)</span>' -f $id)); [Net.WebUtility]::HtmlDecode(($m.Groups[1].Value -replace '<[^>]+>', ' ' -replace '\s+', ' ')).Trim() }
    # One <div> per ID, up to the "Supported Update IDs" box.
    $ids = [regex]::Match($Html, '(?s)id="driverhwIDs"[^>]*>(.*?)(?:id="ScopedViewHandler_labelSupportedUpdateIDs"|id="driverupdateIDs"|$)')
    if (-not $ids.Success) { throw 'unexpected answer from the catalog' }
    $text = [Net.WebUtility]::HtmlDecode($ids.Groups[1].Value)
    $date = ''
    try { $date = [datetime]::Parse((& $field 'versionDate'), [Globalization.CultureInfo]::GetCultureInfo('en-US')).ToString('yyyy-MM-dd', [Globalization.CultureInfo]::InvariantCulture) } catch {}
    return [pscustomobject]@{
        Arch     = [regex]::Match($Html, '(?s)id="archDiv"[^>]*>.*?</span>\s*([^<]*?)\s*</div>').Groups[1].Value
        Ids      = @([regex]::Matches($text, '(?i)\b[a-z0-9_]+\\[^<\s"]+') | ForEach-Object { ConvertTo-MatchId $_.Value } | Select-Object -Unique)
        Models   = (& $field 'driverModel')
        Provider = (& $field 'driverProvider')
        Date     = $date
    }
}

# Why no more pages are asked for ('' = go on).
function Get-CatalogStopReason {
    if ($script:CatalogBusy) { return 'it says "Too many search requests" and wants a break of a few minutes' }
    if ($script:CatalogDown) { return "it can't be reached ($($script:CatalogDown))" }
    if ($script:CatalogSearches -ge $script:CatalogMaxSearches) { return "the limit of $script:CatalogMaxSearches searches per run is reached" }
    return ''
}

# Catalog pages, with a second try for those that fail. After three failed ones in a row the catalog counts as down: a blocked
# or dead server would otherwise cost a timeout for every device.
function Get-CatalogPages {
    param([Parameter(Mandatory)][string[]]$Urls, [int]$AtOnce = 8)
    $out = @{}
    foreach ($u in $Urls) {
        if ($script:CatalogDown) { $out[$u] = @{ Text = ''; Error = $script:CatalogDown } }
        elseif ($script:CatalogUnread.ContainsKey($u)) { $out[$u] = @{ Text = ''; Error = $script:CatalogUnread[$u] } }
    }
    $ask = @($Urls | Where-Object { -not $out.ContainsKey($_) })
    if (-not $ask) { return $out }
    $got = Get-WebTexts -Urls $ask -AtOnce $AtOnce -TimeoutSec 30
    $bad = @($ask | Where-Object { $got[$_].Error })
    if ($bad) {
        $again = Get-WebTexts -Urls $bad -AtOnce $AtOnce -TimeoutSec 30
        foreach ($u in $bad) { $got[$u] = $again[$u]; if ($got[$u].Error) { $script:CatalogUnread[$u] = $got[$u].Error } }
        $bad = @($bad | Where-Object { $got[$_].Error })
    }
    if ($bad.Count -lt $ask.Count) { $script:CatalogFails = 0 }
    else {
        $script:CatalogFails += $bad.Count
        if ($script:CatalogFails -ge 3) { $script:CatalogDown = "$($got[$bad[0]].Error)".Trim(' ', '.') }
    }
    foreach ($u in $ask) { $out[$u] = $got[$u] }
    return $out
}

function Get-CatalogCachePath { return (Join-Path $script:WorkRoot 'Cache\update-catalog-v1.json') }

function Get-CatalogCache {
    if ($script:CatalogCache) { return $script:CatalogCache }
    $c = @{ Searches = @{}; Details = @{} }
    if ($script:WorkRoot -and (Test-Path -LiteralPath (Get-CatalogCachePath))) {
        try {
            $j = Read-JsonFile (Get-CatalogCachePath)
            $oldest = (Get-Date).AddHours(-$script:CatalogCacheHours)
            foreach ($x in $j.Searches.PSObject.Properties) { if ([datetime]$x.Value.Read -ge $oldest) { $c.Searches[$x.Name] = $x.Value } }
            foreach ($x in $j.Details.PSObject.Properties) { $c.Details[$x.Name] = $x.Value }   # an entry never changes
        } catch { $c = @{ Searches = @{}; Details = @{} } }
    }
    $script:CatalogCache = $c
    return $c
}

function Save-CatalogCache {
    if (-not $script:CatalogCache -or -not $script:WorkRoot) { return }
    try {
        $p = Get-CatalogCachePath
        New-Item -ItemType Directory -Force -Path ([IO.Path]::GetDirectoryName($p)) | Out-Null
        $script:CatalogCache | ConvertTo-Json -Depth 6 -Compress | Set-Content -LiteralPath $p -Encoding UTF8
    } catch { Write-Log "Couldn't save the Update Catalog answers: $($_.Exception.Message)" 'Warn' }
}

# Catalog searches, six at a time. Returns a hashtable query -> @{ Total; Rows }; a query without an answer is missing in it.
# A query can end in a tab and a page number ("PCI\VEN_10EC&DEV_8125 2026<tab>2" = rows 26 to 50).
function Search-UpdateCatalog {
    param([Parameter(Mandatory)][string[]]$Query)
    $cache = Get-CatalogCache
    $out = @{}
    $ask = @(foreach ($q in ($Query | Select-Object -Unique)) { if ($cache.Searches.ContainsKey($q)) { $out[$q] = $cache.Searches[$q] } else { $q } })
    while ($ask.Count -and -not (Get-CatalogStopReason)) {
        $part = @($ask | Select-Object -First ([math]::Min(6, $script:CatalogMaxSearches - $script:CatalogSearches)))
        $ask = @($ask | Select-Object -Skip $part.Count)
        $script:CatalogSearches += $part.Count
        $url = @{}
        foreach ($q in $part) {
            $text, $page = $q -split "`t"
            $url[$q] = "$script:CatalogBase/Search.aspx?q=" + [uri]::EscapeDataString($text) + $(if ($page) { "&p=$([int]$page - 1)" })
        }
        $pages = Get-CatalogPages -Urls @($url.Values) -AtOnce 6
        if ($script:CatalogDown) { break }
        foreach ($q in $part) {
            $p = $pages[$url[$q]]
            try {
                if ($p.Error) { throw $p.Error }
                $r = ConvertFrom-CatalogSearchPage -Html $p.Text
                if ($r.Busy) { $script:CatalogBusy = [Diagnostics.Stopwatch]::StartNew(); continue }
                $out[$q] = [pscustomobject]@{ Read = (Get-Date).ToString('s'); Total = $r.Total; Rows = $r.Rows }
                $cache.Searches[$q] = $out[$q]
            } catch { Write-Log "Update Catalog search for '$q' failed: $($_.Exception.Message)" 'Warn' }
        }
    }
    return $out
}

# Details of catalog entries. Returns a hashtable id -> details; an entry that couldn't be read is missing in it.
function Get-CatalogDetails {
    param([Parameter(Mandatory)][string[]]$Id)
    $cache = Get-CatalogCache
    $url = @{}
    foreach ($i in $Id) { if (-not $cache.Details.ContainsKey($i)) { $url[$i] = "$script:CatalogBase/ScopedViewInline.aspx?updateid=$i" } }
    if ($url.Count) {
        $pages = Get-CatalogPages -Urls @($url.Values)
        $bad = @(foreach ($i in $url.Keys) {
                try {
                    if ($pages[$url[$i]].Error) { throw $pages[$url[$i]].Error }
                    $cache.Details[$i] = ConvertFrom-CatalogDetailsPage -Html $pages[$url[$i]].Text
                } catch { $_.Exception.Message }
            })
        if ($bad -and -not $script:CatalogDown) { Write-Log "$($bad.Count) of $($url.Count) Update Catalog entries couldn't be read: $($bad[0])" 'Warn' }
    }
    $out = @{}
    foreach ($i in $Id) { if ($cache.Details.ContainsKey($i)) { $out[$i] = $cache.Details[$i] } }
    return $out
}

# Download links of catalog entries. Returns a hashtable id -> link; an entry without one is missing in it.
function Get-CatalogDownloadUrls {
    param([Parameter(Mandatory)][string[]]$Id)
    $url = @{}
    foreach ($i in $Id) { $url[$i] = "$script:CatalogBase/DownloadDialog.aspx?updateIDs=" + [uri]::EscapeDataString(('[{{"size":0,"languages":"","uidInfo":"{0}","updateID":"{0}"}}]' -f $i)) }
    $pages = Get-CatalogPages -Urls @($url.Values)
    $out = @{}
    foreach ($i in $Id) {
        $m = [regex]::Match([string]$pages[$url[$i]].Text, "downloadInformation\[0\]\.files\[0\]\.url\s*=\s*'([^']+)'")
        if ($m.Success) { $out[$i] = $m.Groups[1].Value }
        else { Write-Log "The Update Catalog returned no download link for an entry: $(if ($pages[$url[$i]].Error) { $pages[$url[$i]].Error } else { $i })" 'Warn' }
    }
    return $out
}

# Is an entry published for this Windows? 2 = yes, 1 = only for an older one (good enough for a device without any driver:
# the .inf decides), 0 = no.
function Get-CatalogFit {
    param([string]$Products, [int]$Build)
    if ($Build -lt 22000) { if ($Products -match 'Windows 10') { return 2 } }
    else {
        foreach ($m in [regex]::Matches($Products, 'Windows (?:11|-) Client(?: S)?, version (\w+) and later')) {
            $need = $script:Win11ReleaseBuilds[$m.Groups[1].Value]
            if ($need -and $Build -ge $need) { return 2 }
        }
        if ($Products -match 'Windows 10') { return 1 }
    }
    if ($Products -match 'Windows (7|8|8\.1)\b') { return 1 }
    return 0
}

# Names of the Windows versions whose drivers fit this one, newest first (24H2 for build 26100...).
function Get-CatalogWindowsNames {
    param([int]$Build)
    return @($script:Win11ReleaseBuilds.GetEnumerator() | Where-Object { $_.Key -match '^\d\dH\d$' -and $Build -ge $_.Value } | Sort-Object Value -Descending | ForEach-Object Key)
}

# USB sound chips on motherboards carry the board maker's ID (ASUS, MSI, ASRock, Gigabyte) or Realtek's; others are headsets.
$script:BoardSoundRx = '^USB\\VID_(0B05|0DB0|26CE|0414|0BDA)&'

# Devices worth a search: those without a driver, those with a maker's driver, and of those that run on Windows' own
# driver the kinds where the maker's is better or carries more. The rest (USB hubs, disks, keyboards, PCI bridges...) gets
# its updates with Windows.
function Test-CatalogDevice {
    param([Parameter(Mandatory)]$Device)
    $id = [string]@(Get-DeviceSearchIds $Device)[0]
    if (-not $id -or $id -match 'VEN_(10DE|1002)|VID_0955') { return $false }   # NVIDIA and AMD graphics cards with their sound: GPU tab
    # Not when Windows doesn't know what is connected (no graphics driver yet), nor when its maker's driver is of no use (the catalog has the same)
    # or its color profile is there already.
    if ($id -match '^MONITOR\\' -and (-not (Get-MonitorId $Device) -or $script:MonitorsFine[$Device.PnpId] -or $script:MonitorsDone[$Device.PnpId])) { return $false }
    if ($Device.State -ne 'Generic') { return $true }
    if ($Device.Category -eq 'Audio') { return $id -match '^HDAUDIO\\FUNC_01&VEN_(?!8086)' -or $id -match $script:BoardSoundRx }
    return $Device.Category -in 'LAN', 'WLAN', 'Bluetooth', 'SerialIO', 'HID', 'ME', 'Software', 'Monitor' -or ($Device.Category -eq 'Graphics' -and $id -match 'VEN_8086')
}

# Devices with the same key most likely get their driver from the same package: one search serves them all.
function Get-CatalogGroupKey {
    param([Parameter(Mandatory)]$Device)
    if ($Device.State -eq 'Vendor' -and $Device.InfName) { return "inf $($Device.InfName)" }
    if ($Device.PnpId -match '^PCI\\(VEN_[0-9A-F]{4})') { return "$($Matches[1]) $($Device.Category)" }
    return @(Get-DeviceSearchIds $Device)[0]
}

# The searches to try for a device until one finds its driver: a list of steps, each with the queries to send together.
function Get-CatalogSteps {
    param([Parameter(Mandatory)]$Device)
    $ids = @(Get-DeviceSearchIds $Device)
    $year = (Get-Date).Year
    $chip = $ids[0]
    $card = if ($ids.Count -gt 1) { $ids[1] } else { '' }   # chip + card maker: few entries, so no year needed
    if ($chip -match '&SUBSYS_|^MONITOR\\') { return , @(, @($chip)) }
    $steps = @(@("$chip $year"), @("$chip $($year - 1)"), @($chip))
    if ($Device.State -ne 'Vendor') {
        if ($card) { $steps[0] = @($card, "$chip $year") }
        return , $steps
    }
    # Only something newer than the installed driver counts, listed under the ID Windows picked that one by.
    if ($card -and (Get-DeviceMatchingId $Device.PnpId) -match '&SUBSYS_') { return , @(, @($card)) }
    $age = if ($Device.DriverDate) { $year - $Device.DriverDate.Year } else { 2 }
    return , @($steps | Select-Object -First ([math]::Max(1, [math]::Min(3, $age + 1))))
}

# Place of the first of the device's IDs that a driver lists: 0 is its most exact ID, -1 = the driver isn't for this device.
function Get-MatchRank {
    param([Parameter(Mandatory)]$Device, $DriverIds)
    if ($DriverIds -is [Collections.Generic.HashSet[string]]) { $listed = $DriverIds }
    else { $listed = New-Object 'System.Collections.Generic.HashSet[string]'; foreach ($i in @($DriverIds)) { if ($i) { [void]$listed.Add($i) } } }
    $n = 0
    foreach ($i in @($Device.Ids)) { if ($listed.Contains($i)) { return $n }; $n++ }
    return -1
}

# Rows that could be the driver for a device, as one list per package (same version and size), newest first: drivers for this
# Windows (-Fit 2, or 1 for an older one) and, for a device that has the maker's driver, newer than that one. Those of monitors often
# have no version in the list.
function Get-CatalogCandidates {
    param([Parameter(Mandatory)]$Device, $Rows, [Parameter(Mandatory)][int]$Build, [int]$Fit = 2)
    $packs = [ordered]@{}
    $order = @{ e = { $_.Date }; Descending = $true }, @{ e = { ConvertTo-SortableVersion $_.Version }; Descending = $true }
    foreach ($r in @($Rows | Where-Object { ($_.Version -or $Device.Category -eq 'Monitor') -and $_.Class -match '^Drivers' } | Sort-Object $order)) {
        if ((Get-CatalogFit -Products $r.Products -Build $Build) -ne $Fit) { continue }
        $k = "$($r.Date) $($r.Version) $($r.Bytes)"
        if (-not $packs.Contains($k)) {
            if ($Device.State -eq 'Vendor' -and -not (Test-NewerDriver -Version $r.Version -Date $r.Date -Device $Device)) { continue }
            $packs[$k] = New-Object System.Collections.Generic.List[object]
        }
        if (-not @($packs[$k] | Where-Object Id -eq $r.Id).Count) { $packs[$k].Add($r) }
    }
    foreach ($k in $packs.Keys) { [pscustomobject]@{ Package = $k; Rows = $packs[$k].ToArray() } }
}

# The newest of these packages that is really for the device: by the hardware IDs and the processor on the details page.
# Most entries for common chips are for one PC maker's card only, and entries of the same package can list different IDs, so an
# older package only counts once all entries of the newer ones were read. Returns @{ Entry = @{ Row; Detail; Ids } or $null; Unread }
# (Unread: a newer entry couldn't be read, so the answer isn't certain).
function Select-CatalogEntry {
    param([Parameter(Mandatory)]$Device, $Packages)
    $res = [pscustomobject]@{ Entry = $null; Unread = $false }
    $packs = @($Packages | Where-Object { $_ })
    if (-not $packs) { return $res }
    $have = [int]::MaxValue
    if ($Device.State -eq 'Vendor') {
        # Windows prefers a driver made for the exact card over a newer one for the chip in general.
        $own = Get-DeviceMatchingId $Device.PnpId
        if ($own) { $have = [array]::IndexOf([object[]]@($Device.Ids), $own); if ($have -lt 0) { $have = [int]::MaxValue } }
    }
    $cpu = if ("$env:PROCESSOR_ARCHITEW6432$env:PROCESSOR_ARCHITECTURE" -match 'ARM64') { 'ARM64' } else { 'AMD64' }
    # Intel publishes its Wi-Fi package for a few card models only, although its .inf files list every card of the chip:
    # taken for the chip, and checked against the .inf files before installing.
    $chip = if ($Device.Category -eq 'WLAN' -and $Device.Vendor -eq 'Intel') { @(Get-DeviceSearchIds $Device)[0] } else { '' }
    $screen = if ($Device.Category -eq 'Monitor') { Get-MonitorId $Device } else { '' }   # another model can have the same ID
    $name = if ($screen) { (Get-MonitorInfo $Device.PnpId).Name }

    # Details pages are slow (over a second), so they are read side by side: first one entry of the two newest packages (often
    # x64 and ARM), then the open entries in order, 16 at a time.
    $asked = New-Object 'System.Collections.Generic.HashSet[string]'
    $det = @{}
    $next = @($packs | Select-Object -First 2 | ForEach-Object { $_.Rows[0].Id })
    while ($next) {
        foreach ($i in $next) { [void]$asked.Add($i) }
        $got = Get-CatalogDetails -Id $next
        foreach ($i in $got.Keys) { $det[$i] = $got[$i] }
        $next = @()   # entries still to be read in packages newer than the first one that fits
        $res.Unread = $false; $best = $null
        foreach ($pack in $packs) {
            $fits = $null; $open = @()
            foreach ($r in $pack.Rows) {
                if (-not $asked.Contains($r.Id)) { $open += $r.Id; continue }
                $x = $det[$r.Id]
                if (-not $x) { $res.Unread = $true; continue }
                if ($x.Arch -and $x.Arch -notmatch $cpu) { $open = @(); break }   # the whole package is for another processor
                $rank = Get-MatchRank -Device $Device -DriverIds $x.Ids
                if ($screen -and -not (Test-CatalogModel -Id $screen -Name $name -Names $x.Models)) { continue }
                if ($rank -ge 0 -and $rank -le $have) { $fits = [pscustomobject]@{ Row = $r; Detail = $x; Ids = @($x.Ids) }; break }
                if ($rank -lt 0 -and $chip -and -not $fits -and @($x.Ids | Where-Object { $_ -eq $chip -or $_.StartsWith("$chip&") }).Count) {
                    $fits = [pscustomobject]@{ Row = $r; Detail = $x; Ids = @($x.Ids) + $chip }
                }
            }
            if ($fits) {
                if (-not $next) { $res.Entry = $fits; return $res }
                $best = $fits
                break
            }
            $next += $open
        }
        $next = @($next | Select-Object -First 16)
        if ($script:CatalogDown) { $res.Unread = $true; break }
        if ($asked.Count -ge 96) { $res.Entry = $best; $res.Unread = $true; break }   # enough: what fits so far, if anything
    }
    return $res
}

# Looks one device up. Returns @{ Answered; Known; Entry }: Answered = the catalog replied to everything needed (if not, the
# device counts as unchecked), Known = it lists drivers for this ID, Entry = the one to offer.
function Find-CatalogDriver {
    param([Parameter(Mandatory)]$Device, [Parameter(Mandatory)][int]$Build)
    $res = [pscustomobject]@{ Answered = $true; Known = $false; Entry = $null }
    $seen = @()
    foreach ($step in (Get-CatalogSteps $Device)) {
        $a = Search-UpdateCatalog -Query $step
        $rows = @(); $more = @(); $until = ''; $capped = $false   # $until: date of the last row shown of a longer list
        foreach ($q in $step) {
            if (-not $a[$q]) { $res.Answered = $false; return $res }
            $rows += @($a[$q].Rows)
            $total = $a[$q].Total
            if ($total -gt 0) { $res.Known = $true }
            if ($total -le @($a[$q].Rows).Count) { continue }
            $last = @($a[$q].Rows)[-1]
            if ($last.Date -gt $until) { $until = $last.Date }
            # What isn't on the first page: all of it when that's little, else the drivers for this version of Windows.
            if ($total -ge 1000 -and $Build -ge 22000) {
                $capped = $true
                $more += @(Get-CatalogWindowsNames -Build $Build | Select-Object -First 2 | ForEach-Object { "$q $_" })
            } elseif ($Device.State -ne 'Vendor' -or (Test-NewerDriver -Version $last.Version -Date $last.Date -Device $Device)) {
                $more += @(2..[math]::Min(4, [math]::Ceiling($total / 25)) | ForEach-Object { "$q`t$_" })
            }
        }
        if (-not $capped) {   # (more than 1000 entries: the newest may be missing in the list, so the narrower search comes first)
            $pick = Select-CatalogEntry -Device $Device -Packages (Get-CatalogCandidates -Device $Device -Rows $rows -Build $Build)
            if ($pick.Entry -and (-not $more -or $pick.Entry.Row.Date -ge $until)) { $res.Entry = $pick.Entry; return $res }   # nothing newer further down
            if ($pick.Unread) { $res.Answered = $false }
        }
        if ($more) {
            $b = Search-UpdateCatalog -Query $more
            foreach ($q in $more) { if ($b[$q]) { $rows += @($b[$q].Rows) } else { $res.Answered = $false } }
            $pick = Select-CatalogEntry -Device $Device -Packages (Get-CatalogCandidates -Device $Device -Rows $rows -Build $Build)
            if ($pick.Entry) { $res.Entry = $pick.Entry; return $res }
            if ($pick.Unread) { $res.Answered = $false }
        }
        $seen += $rows
    }
    # No driver at all: one published for an older Windows is better than none. A monitor's is only its name, its modes and its color
    # profile, the same for every Windows, and most of them were published for "Windows 10 and later".
    if ($Device.State -eq 'Missing' -or $Device.Category -eq 'Monitor') {
        $pick = Select-CatalogEntry -Device $Device -Packages (Get-CatalogCandidates -Device $Device -Rows $seen -Build $Build -Fit 1)
        $res.Entry = $pick.Entry
        if ($pick.Unread) { $res.Answered = $false }
    }
    return $res
}

# What to call a package: the device name when it's for one device, "Intel Wi-Fi driver" when it covers a maker's whole range,
# "Intel Serial IO I2C Host Controller / GPIO Host Controller" for the parts of a chipset.
function Get-CatalogDriverTitle {
    param($Entries, [string]$Category)
    $names = New-Object System.Collections.Generic.List[string]
    $kinds = 0
    foreach ($e in @($Entries)) {
        $all = @("$($e.Detail.Models)" -split ',' | ForEach-Object { ($_ -replace '\((R|TM|C)\)', '' -replace '\s+-\s+[0-9A-Z]{4,8}$', '' -replace '\s*#\d+$|\s*\([^)]*\)\s*$', '' -replace '\s+', ' ').Trim() } | Where-Object { $_ } | Select-Object -Unique)
        $kinds = [math]::Max($kinds, $all.Count)
        $n = if ($all) { $all[0] } else { ($e.Row.Title -replace '\s*\([\d.]+\)\s*$', '').Trim() }
        if ($n -and -not $names.Contains($n)) { $names.Add($n) }
    }
    $range = @{ WLAN = 'Wi-Fi'; Bluetooth = 'Bluetooth'; LAN = 'Ethernet'; Audio = 'audio'; Graphics = 'graphics' }[$Category]
    if ($range -and $kinds -gt 1) {
        $maker = ("$(@($Entries)[0].Detail.Provider)" -replace '\((R|TM|C)\)', '' -replace ',?\s*(Semiconductor\s+)?(Inc|Corp|Corporation|Co|Ltd|LLC)\b\.?(,?\s*Ltd\.?)?\s*$', '').Trim()
        if ($maker) { return "$maker $range driver" }
    }
    if ($names.Count -lt 2) { return "$names" }
    # The second name without the words it shares with the first.
    $w1 = @($names[0] -split ' '); $w2 = @($names[1] -split ' '); $k = 0
    while ($k -lt $w1.Count -and $k -lt $w2.Count - 1 -and $w1[$k] -eq $w2[$k]) { $k++ }
    return "$($names[0]) / $(@($w2 | Select-Object -Skip $k) -join ' ')$(if ($names.Count -gt 2) { ' ...' })"
}

# Looks -Devices up and returns the packages to offer: @{ Items; Checked; UpToDate; NotFound; Unchecked; Why } (devices with
# nothing newer, that the catalog has no driver for, and that couldn't be checked, with the reason).
function Get-CatalogDriverItems {
    param($Devices, [Parameter(Mandatory)][int]$Build)
    $res = [pscustomobject]@{ Items = @(); Checked = 0; UpToDate = @(); NotFound = @(); Unchecked = @(); Why = '' }
    $devs = @(@($Devices) | Where-Object { $_ -and (Test-CatalogDevice $_) } | Sort-Object @{ e = { if ($_.State -eq 'Missing') { 0 } else { 1 } } })
    if (-not $devs) { return $res }
    $res.Checked = $devs.Count
    $groups = @($devs | Group-Object { Get-CatalogGroupKey $_ })
    Write-Log "Checking $($devs.Count) devices in the Microsoft Update Catalog ($($groups.Count) driver packages)..." 'Step'
    $sw = [Diagnostics.Stopwatch]::StartNew()
    # Each page takes the catalog a second or two, so what every group needs first is fetched side by side: its first search
    # and the details of the newest packages found. The rest is asked for one by one below, from the kept answers where possible.
    $first = @{}
    foreach ($g in $groups) { $first[$g.Name] = @((Get-CatalogSteps $g.Group[0])[0]) }
    $a = Search-UpdateCatalog -Query @($first.Values | ForEach-Object { $_ })
    $ids = @(foreach ($g in $groups) {
            $rows = @($first[$g.Name] | ForEach-Object { if ($a[$_]) { $a[$_].Rows } })
            Get-CatalogCandidates -Device $g.Group[0] -Rows $rows -Build $Build | Select-Object -First 2 | ForEach-Object { $_.Rows[0].Id }
        })
    if ($ids) { [void](Get-CatalogDetails -Id $ids) }

    $entries = New-Object System.Collections.Generic.List[object]
    $upToDate = @(); $notFound = @(); $unchecked = @()
    foreach ($g in $groups) {
        $asked = $false
        foreach ($d in $g.Group) {
            $hit = $entries | Where-Object { (Get-MatchRank -Device $d -DriverIds $_.Ids) -ge 0 } | Select-Object -First 1
            if (-not $hit) {
                if ($asked -and $d.State -eq 'Vendor') { continue }   # the same .inf as the device before: same answer
                $r = Find-CatalogDriver -Device $d -Build $Build
                $asked = $true
                if ($r.Entry) {
                    $hit = [pscustomobject]@{ Row = $r.Entry.Row; Detail = $r.Entry.Detail; Ids = $r.Entry.Ids; Category = $d.Category; Devices = (New-Object System.Collections.Generic.List[object]) }
                    $entries.Add($hit)
                }
                elseif (-not $r.Answered) { $unchecked += $d; continue }
                elseif ($d.State -eq 'Vendor' -and $r.Known) { $upToDate += $d; continue }
                else { $notFound += $d; continue }
            }
            if ($d.State -eq 'Vendor' -and -not (Test-NewerDriver -Version $hit.Row.Version -Date $hit.Detail.Date -Device $d)) { $upToDate += $d }
            else { $hit.Devices.Add($d) }
        }
    }

    # Entries for the same package (Intel's Serial IO: one .cab for I2C, GPIO, SPI and UART) become one item.
    $byUrl = [ordered]@{}
    $links = if ($entries.Count) { Get-CatalogDownloadUrls -Id @($entries | ForEach-Object { $_.Row.Id }) } else { @{} }
    foreach ($e in $entries) {
        $url = $links[$e.Row.Id]
        if (-not $url) { $unchecked += $e.Devices.ToArray(); continue }
        if (-not $byUrl.Contains($url)) { $byUrl[$url] = New-Object System.Collections.Generic.List[object] }
        $byUrl[$url].Add($e)
    }
    $res.Items = @(foreach ($url in $byUrl.Keys) {
            $es = $byUrl[$url].ToArray()
            $date = $null; try { $date = [datetime]$(if ($es[0].Detail.Date) { $es[0].Detail.Date } else { $es[0].Row.Date }) } catch {}
            $it = New-DriverItem -Title (Get-CatalogDriverTitle -Entries $es -Category $es[0].Category) -Version $es[0].Row.Version -Date $date -Url $url -Source 'catalog' -Category $es[0].Category -Size $es[0].Row.Size
            $it.ChipVendor = Get-ChipVendorFromTitle -Title "$($es[0].Detail.Provider) $($it.Title)"
            $it.HardwareIds = @($es | ForEach-Object { $_.Ids } | Select-Object -Unique)
            $it
        })
    $res.UpToDate = $upToDate; $res.NotFound = $notFound; $res.Unchecked = $unchecked
    Save-CatalogCache
    if ($unchecked.Count -lt $devs.Count) { Write-Log ('Update Catalog: {0} packages found, {1} devices up to date, {2} not in it ({3} searches, {4:N0} s)' -f $res.Items.Count, $upToDate.Count, $notFound.Count, $script:CatalogSearches, $sw.Elapsed.TotalSeconds) 'Ok' }
    if ($unchecked) {
        $res.Why = Get-CatalogStopReason
        if (-not $res.Why) { $res.Why = "not all of its entries could be read" }
        Write-Log ("{0} device(s) couldn't be checked in the Update Catalog - {1}: {2}" -f $unchecked.Count, $res.Why, (@($unchecked | ForEach-Object Name | Select-Object -Unique) -join ', ')) 'Warn'
    }
    return $res
}
