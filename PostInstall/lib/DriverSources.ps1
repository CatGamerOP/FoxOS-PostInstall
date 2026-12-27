# Drivers from the makers' websites: the latest AMD chipset software from amd.com and the board's drivers from the motherboard vendor's
# support site (ASUS, ASRock, Gigabyte), and those that lie in the FoxOS Desktop folder. Loaded by Drivers.ps1.
# Windows PowerShell 5.1 compatible. Keep this file ASCII-only.

# ---------------------------------------------------------------- sources

$script:AmdChipsetPage = 'https://www.amd.com/en/support/download/drivers.html'   # for the customer, when it has to be done by hand
function Get-AmdChipsetDriver {
    $page = 'https://www.amd.com/en/support/downloads/drivers.html/chipsets/am5/b650.html'
    $html = Get-WebText -Url $page
    $rx = 'https://drivers\.amd\.com/drivers/amd_chipset_software_([\d.]+)\.exe'
    # The page has one section per Windows version (today both link the same file). Take the link from
    # this PC's section; any chipset link on the page if the layout changes.
    $os = if ([Environment]::OSVersion.Version.Build -ge 22000) { 'Windows 11' } else { 'Windows 10' }
    $hits = @()
    $i = $html.IndexOf("$os - 64-Bit Edition")
    if ($i -ge 0) {
        $next = [regex]::Match($html.Substring($i + 1), 'Windows \d+ - 64-Bit Edition')
        $part = if ($next.Success) { $html.Substring($i, $next.Index + 1) } else { $html.Substring($i) }
        $hits = @([regex]::Matches($part, $rx))
    }
    if (-not $hits) { $os = ''; $hits = @([regex]::Matches($html, $rx)) }
    $hits = @($hits | Sort-Object { ConvertTo-SortableVersion $_.Groups[1].Value } -Descending)
    if (-not $hits) { throw 'No chipset download link found on amd.com' }
    $ver = $hits[0].Groups[1].Value
    $for = if ($os) { " for $os" } else { '' }
    # drivers.amd.com only serves files to requests that come from amd.com.
    New-DriverItem -Title "AMD Chipset Software $ver (latest$for from amd.com)" -Version $ver -Url $hits[0].Value `
        -Source 'amd.com' -Headers @{ Referer = 'https://www.amd.com/' } -Category 'Chipset'
}

function Get-AsusDrivers {
    param([Parameter(Mandatory)][string]$Product)
    $q = [uri]::EscapeDataString(($Product -replace '\s+', ' ').Trim())
    $check = Get-WebJson -Url "https://www.asus.com/support/webapi/product/CheckModelExists?website=global&model=$q"
    if ($check.Message -ne 'SUCCESS') { throw "ASUS does not know the model '$Product'" }
    $r = Get-WebJson -Url "https://www.asus.com/support/webapi/ProductV2/GetPDDrivers?website=global&model=$q&pdid=$($check.Result.Obj.productId)&pdhashedid=&cpu=&osid=52"
    if ($r.Status -ne 'SUCCESS') { throw 'ASUS returned no driver list' }
    foreach ($cat in $r.Result.Obj) {
        foreach ($f in $cat.Files) {
            if ($f.IsRelease -eq '0') { continue }
            $p = $f.DownloadUrl.Global
            if (-not $p) { continue }
            $url = if ($p -match '^https?://') { $p } else { 'https://dlcdnets.asus.com' + ($p -replace ' ', '%20') }
            $date = $null; try { $date = [datetime]($f.ReleaseDate -replace '/', '-') } catch {}
            New-DriverItem -Title $f.Title -VendorCategory $cat.Name -Version $f.Version -Date $date -Url $url -Source 'asus.com' -Size $f.FileSize
        }
    }
}

# ASRock's site is behind Imperva: a blocked request comes back as HTTP 200 with a tiny challenge page.
function Get-AsrockPage {
    param([Parameter(Mandatory)][string]$PathAndQuery)
    for ($i = 1; $i -le 2; $i++) {
        try {
            $txt = Get-WebText -Url ('https://www.asrock.com' + $PathAndQuery) -Headers @{ Accept = 'text/html,application/xhtml+xml,*/*;q=0.8' }
            if ($txt -notmatch '_Incapsula_Resource') { return $txt }
        } catch {
            if ($_.Exception.Response -and [int]$_.Exception.Response.StatusCode -eq 404) { return $null }
        }
        if ($i -lt 2) { Start-Sleep -Seconds 5 }
    }
    throw 'asrock.com did not answer the request (it may be rate-limiting automated requests)'
}

function Resolve-AsrockModel {
    param([Parameter(Mandatory)][string]$Product, [string]$CpuVendor)
    $html = Get-AsrockPage ('/support/index.asp?Model=' + [uri]::EscapeDataString($Product.Trim()))
    $rx = '<div class="Results"><h6[^>]*><a href="/MB/(?<plat>[^/"]+)/(?<slug>[^/"]+)/index\.asp"[^>]*>(?<name>[^<]+)</a>'
    foreach ($m in [regex]::Matches([string]$html, $rx)) {
        if ([Net.WebUtility]::HtmlDecode($m.Groups['name'].Value).Trim() -eq $Product.Trim()) {
            return [pscustomobject]@{ Platform = $m.Groups['plat'].Value; Slug = $m.Groups['slug'].Value }
        }
    }
    # Fallback: build the path ourselves ('/' is dropped from model names in ASRock URLs).
    $plat = if ($CpuVendor -eq 'Intel') { 'Intel' } else { 'AMD' }
    return [pscustomobject]@{ Platform = $plat; Slug = ($Product.Trim() -replace '/', '') }
}

function Get-AsrockDrivers {
    param([Parameter(Mandatory)][string]$Product, [string]$CpuVendor)
    $model = Resolve-AsrockModel -Product $Product -CpuVendor $CpuVendor
    $script:AsrockModelPath = "/mb/$($model.Platform)/$([uri]::EscapeDataString($model.Slug))"
    $html = Get-AsrockPage ($script:AsrockModelPath + '/Download.html')
    if (-not $html) { throw "ASRock has no download page for '$Product'" }
    foreach ($row in ($html -split '(?=<tr[\s>])')) {
        if ($row -notmatch '^<tr[^>]*class="(?<cls>[^"]*)"') { continue }
        $cls = $Matches.cls -split '\s+'
        if ($cls -notcontains 'osW1164' -or $cls -contains 'Beta') { continue }
        if ($row -notmatch 'href="(?<url>https://download\.asrock\.com/[^"]+)"') { continue }
        $url = $Matches.url -replace ' ', '%20'
        $cat = ''; $ver = ''
        if ($row -match "ClickRate\('(?<c>[^']*)',\s*'(?<v>[^']*)'") { $cat = $Matches.c; $ver = $Matches.v }
        $desc = if ($row -match '<td align=left>(?<d>.*?)(<br>|</td>)') { ($Matches.d -replace '<[^>]+>', '').Trim() } else { $cat }
        $date = $null
        if ($row -match '<td>(?<dt>\d{4}/\d{1,2}/\d{1,2})</td>') { $date = [datetime]::ParseExact($Matches.dt, 'yyyy/M/d', [Globalization.CultureInfo]::InvariantCulture) }
        $size = if ($row -match '<td>(?<s>[\d.]+\s*[KMG]B)</td>') { $Matches.s } else { '' }
        $title = ($desc -replace '\s+ver:.*$', '').Trim()
        if (-not $title) { $title = $cat }
        New-DriverItem -Title $title -VendorCategory $cat -Version $ver -Date $date -Url $url -Source 'asrock.com' -Size $size
    }
}

# Gigabyte's site sits behind bot protection that often refuses scripted requests. We make one
# ordinary request; if it is refused, the caller falls back to opening the support page.
function Get-GigabyteDrivers {
    param([Parameter(Mandatory)][string]$Product, [string]$Version)
    $api = 'https://www.gigabyte.com/iisApplicationNuxt/api/proxy/api/v1.0'
    $h = @{ Referer = 'https://www.gigabyte.com/' }
    $p = ($Product -replace '\s+', ' ').Trim()
    try {
        $res = Get-WebJson -Url ("$api/AutoComplete/global/Product/Consumer?keywords=" + [uri]::EscapeDataString($p) + '&max=20') -Headers $h
    } catch {
        throw 'gigabyte.com refused the automated request'
    }
    $cands = @($res.data | Where-Object { $_.link -like '/Motherboard/*' -and (($_.title -replace '\s*\(rev\.[^)]*\)\s*$', '').Trim() -eq $p) })
    if (-not $cands) { throw "Gigabyte does not know the model '$Product'" }
    $pick = $cands[0]
    if ($cands.Count -gt 1) {
        $hit = $null
        if ($Version -match '^\d+\.\d+$') {
            $hit = $cands | Where-Object { ($_.version -split '/') | Where-Object { $Version -like ($_ -replace 'x', '*') } } | Select-Object -First 1
        }
        if ($hit) { $pick = $hit }
        else {
            $pick = $cands | Sort-Object { $_.version } -Descending | Select-Object -First 1
            Write-Log "Several PCB revisions of $Product exist and Windows does not report which one this is; using rev $($pick.version). Check the sticker on the board." 'Warn'
        }
    }
    $parts = $pick.link.Trim('/').Split('/')
    $j = Get-WebJson -Url "$api/Consumer/global/Consumer/$($parts[0])/$($parts[1])?type=support" -Headers $h
    if ($j.data.baseSeo.redirect.url) {
        $parts = $j.data.baseSeo.redirect.url.Trim('/').Split('/')
        $j = Get-WebJson -Url "$api/Consumer/global/Consumer/$($parts[0])/$($parts[1])?type=support" -Headers $h
    }
    $script:GigabyteModelPath = "/$($parts[0])/$($parts[1])"
    $dl = $j.data.tabSupport | Where-Object key -eq 'download'
    foreach ($kind in 'driver', 'utility') {
        foreach ($f in ($dl.child | Where-Object key -eq $kind).data) {
            $oses = @($f.info | Where-Object infoParentId -eq 35 | ForEach-Object infoName)
            if ($oses -notcontains 'Windows 11 64bit') { continue }
            $cat = (@($f.info | Where-Object infoParentId -eq 32 | ForEach-Object infoName) -join ',')
            $title = ($f.fileDescription -split '<br', 2)[0]
            $date = $null; try { $date = [datetime]$f.fileReleaseDate } catch {}
            New-DriverItem -Title $title -VendorCategory $cat -Version $f.fileVersion -Date $date -Url $f.filePath -Source 'gigabyte.com' -Size ('{0:N0} MB' -f ($f.fileSize / 1MB))
        }
    }
}

function Get-BoardSupportUrl {
    param([Parameter(Mandatory)]$Hw)
    $p = $Hw.BoardProduct
    $e = [uri]::EscapeDataString($p)
    switch ($Hw.BoardVendor) {
        'ASUS'     { return "https://www.asus.com/supportonly/$e/helpdesk_download/" }
        'MSI'      { return 'https://www.msi.com/Motherboard/{0}/support' -f (($p -replace '\s*\(MS-[0-9A-Z]+\)\s*$', '').Trim() -replace '\s+', '-') }
        'Gigabyte' { if ($script:GigabyteModelPath) { return "https://www.gigabyte.com$($script:GigabyteModelPath)/support#support-dl-driver" } else { return "https://www.gigabyte.com/Search?kw=$e" } }
        'ASRock'   { if ($script:AsrockModelPath) { return "https://www.asrock.com$($script:AsrockModelPath)/index.asp#Download" } else { return "https://www.asrock.com/support/index.asp?Model=$e" } }
        default    { return 'https://www.google.com/search?q=' + [uri]::EscapeDataString("$($Hw.SystemModel) $p drivers") }
    }
}

# Drivers that ship in the FoxOS Desktop folder.
function Get-LocalDriverItems {
    param([Parameter(Mandatory)]$Hw)
    $hasIntelWifi = [bool]($Hw.Devices | Where-Object { $_.Category -eq 'WLAN' -and $_.Vendor -eq 'Intel' })
    $wifi = if ($hasIntelWifi) { Find-DesktopFile -Folder '1. Drivers\Intel WiFi' -Filter 'WiFi-*.exe' } else { $null }
    if ($wifi) {
        $ver = if ($wifi -match 'WiFi-([\d.]+)-') { $Matches[1] } else { '' }
        New-DriverItem -Title "Intel Wi-Fi driver (Desktop\1. Drivers\Intel WiFi)" -Version $ver -Url $wifi -Source 'Desktop' -Category 'WLAN' |
            ForEach-Object { $_.ChipVendor = 'Intel'; $_ }
    }
}
