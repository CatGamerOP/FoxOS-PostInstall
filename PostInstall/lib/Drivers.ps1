# Drivers: latest AMD chipset from amd.com, board drivers from the motherboard vendor's support site (ASUS, ASRock,
# Gigabyte) and a lookup of the PC's devices in the Microsoft Update Catalog. Kept only when made for a hardware ID of a
# device in this PC, recommended by each device's driver state, installed, then scanned again for devices that only show
# up once their parent has a driver.
# Windows PowerShell 5.1 compatible. Keep this file ASCII-only.

$script:DriversLibDir = $PSScriptRoot
$script:DriverCategoryOrder = @('Chipset', 'ME', 'SerialIO', 'HID', 'Software', 'LAN', 'WLAN', 'Bluetooth', 'Audio', 'USB', 'Storage', 'Monitor', 'Graphics', 'Utility', 'Other')

# Silent switches for installers we know. First match wins, so specific installers come before wrappers.
# Signer: whose digital signature it has to have. Program: its name in Programs and Features. When the installer returns an unknown
# exit code, the installed version there decides (AMD Chipset Software's /S returned 2 after installing every driver).
$script:KnownInstallers = @(
    @{ Pattern = '^amd_chipset_software.*\.exe$';      Args = '/S';             Signer = '^Advanced Micro Devices'; Program = '^AMD Chipset Software$' }
    @{ Pattern = '^SetupChipset\.exe$';                Args = '-s -norestart';  Signer = '^Intel';   Program = '^Intel\(R\) Chipset Device Software$' }
    @{ Pattern = '^SetupME\.exe$';                     Args = '-s';             Signer = '^Intel' }   # no -norestart switch in this installer
    @{ Pattern = '^Setup_?SerialIO.*\.exe$';           Args = '-s';             Signer = '^Intel' }
    @{ Pattern = '^WiFi-[\d.]+-Driver64.*\.exe$';      Args = '-q';             Signer = '^Intel' }
    @{ Pattern = '^BT-[\d.]+-.*\.exe$';                Args = '-q';             Signer = '^Intel' }
    @{ Pattern = '^AsusSetup\.exe$';                   Args = '-s';             Signer = '^ASUSTeK' }
)

# For these categories a plain INF install (pnputil) is cleaner than the vendor's setup program.
$script:PreferInfCategories = @('LAN', 'WLAN', 'Bluetooth', 'Audio', 'SerialIO', 'HID', 'USB', 'Storage')

function ConvertTo-SortableVersion {
    param([string]$Version)
    $nums = [regex]::Matches(($Version -as [string]), '\d+') | Select-Object -First 4 | ForEach-Object { [int64]$_.Value }
    $nums = @($nums) + @(0, 0, 0, 0) | Select-Object -First 4
    return ('{0:D10}.{1:D10}.{2:D10}.{3:D10}' -f $nums[0], $nums[1], $nums[2], $nums[3])
}

function Get-DriverCategory {
    param([string]$Title, [string]$VendorCategory)
    foreach ($text in @($Title, $VendorCategory)) {
        switch -Regex ($text) {
            'Management Engine|\bME\b|\bMEI\b|CSME'                         { return 'ME' }
            'Serial ?I/?O'                                                  { return 'SerialIO' }
            'HID Event Filter'                                              { return 'HID' }
            'GNA|Gaussian|Dynamic Tuning|\bDTT\b|Innovation Platform|\bIPF\b|NPU' { return 'Other' }
            '\bUtility\b'                                                   { return 'Utility' }
            'Bluetooth|\bBT\b'                                              { return 'Bluetooth' }
            'Wi-?Fi|WLAN|Wireless'                                          { return 'WLAN' }
            'Chipset|\bINF\b'                                               { return 'Chipset' }
            '\bLAN\b|Ethernet|Network|I22[56]|Killer|Marvell|AQtion|Aquantia' { return 'LAN' }
            'Audio|Sound|Nahimic'                                           { return 'Audio' }
            'RAID|\bRST\b|Rapid Storage|\bVMD\b|SATA|NVMe'                  { return 'Storage' }
            'USB|Thunderbolt|ASMedia'                                       { return 'USB' }
            'VGA|Graphics'                                                  { return 'Graphics' }
            'Utilit|Armoury|Software|App\b|Center|RGB|Polychrome|BIOS'      { return 'Utility' }
        }
    }
    return 'Other'
}

function Get-ChipVendorFromTitle {
    param([string]$Title)
    switch -Regex ($Title) {
        'AMD.*(Wi-?Fi|WLAN|Bluetooth|RZ6)' { return 'MediaTek' }
        'Intel'                 { return 'Intel' }
        'Realtek|\bRTK\b'       { return 'Realtek' }
        'MediaTek|\bMTK\b|MT79' { return 'MediaTek' }
        'Qualcomm|Atheros'      { return 'Qualcomm' }
        'Killer'                { return 'Killer' }
        'Marvell|AQtion|Aquantia' { return 'Aquantia' }
        '\bAMD\b'               { return 'AMD' }
    }
    return ''
}

function New-DriverItem {
    param(
        [string]$Title, [string]$VendorCategory = '', [string]$Version = '', $Date = $null,
        [string]$Url, [string]$Source, [hashtable]$Headers = @{}, [string]$Category, [string]$Size = ''
    )
    $clean = (($Title -replace '<br\s*/?>', ' / ' -replace '<[^>]+>', '') -replace '\s+', ' ').Trim()
    if (-not $Category) { $Category = Get-DriverCategory -Title $clean -VendorCategory $VendorCategory }
    [pscustomobject]@{
        Id          = [guid]::NewGuid().ToString('N').Substring(0, 10)
        Category    = $Category
        Title       = $clean
        Version     = ($Version -as [string]).Trim()
        Date        = $Date
        Url         = $Url
        Source      = $Source
        Headers     = $Headers
        ChipVendor  = Get-ChipVendorFromTitle -Title $clean
        Size        = $Size
        Recommended = $false
        Reason      = ''
        Match       = ''
        Devices     = @()
        HardwareIds = @()   # set when the source already says which hardware IDs the driver is for
        Installed   = ''
        Targets     = @()   # devices it is offered for (PnpId, Name, Ids, Version and State before, Wanted version), checked after installing
        AlsoChanges = @()   # names of other devices it would change, see Select-MatchingDrivers
    }
}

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

# ---------------------------------------------------------------- hardware IDs inside driver packages
# A driver fits a device when one of the package's .inf files lists one of the device's hardware IDs
# (that is how Windows itself picks drivers). Packages are zips on the vendor CDN: we read only the
# zip's directory and the .inf files with HTTP range requests, not the whole download.

$script:MaxInfBytes = 4MB
$script:MaxInfFiles = 120
$script:HwIdCacheVersion = 6   # goes up when IDs are read differently, so that kept lists are read again
# Intel Wi-Fi chips the current Intel package no longer supports (7260, 3160, 7265, 3165, 3168, 8260, 8265).
$script:IntelLegacyWifiRx = 'PCI\\VEN_8086&DEV_(08B[1-4]|095[AB]|316[56]|24F[3-6]|24FB|24FD)'

# Reads bytes From..To of a file over HTTP (From < 0: the last -From bytes). Refuses servers that ignore ranges.
function Get-HttpRange {
    param([Parameter(Mandatory)][string]$Url, [long]$From, [long]$To = -1, [hashtable]$Headers = @{})
    $req = [Net.HttpWebRequest]::Create($Url)
    $req.UserAgent = $script:UA
    $req.Timeout = 20000
    $req.ReadWriteTimeout = 30000
    foreach ($k in $Headers.Keys) {
        switch ($k) { 'Referer' { $req.Referer = $Headers[$k] } 'Accept' { $req.Accept = $Headers[$k] } default { $req.Headers[$k] = $Headers[$k] } }
    }
    if ($From -lt 0) { $req.AddRange([long]$From) } else { $req.AddRange([long]$From, [long]$To) }
    $resp = $req.GetResponse()
    try {
        if ([int]$resp.StatusCode -ne 206 -or $resp.Headers['Content-Range'] -notmatch 'bytes (\d+)-(\d+)/(\d+)') {
            $req.Abort()
            throw 'the download server does not allow partial reads'
        }
        $start = [long]$Matches[1]; $total = [long]$Matches[3]
        $ms = New-Object IO.MemoryStream
        $resp.GetResponseStream().CopyTo($ms)
        return [pscustomobject]@{ Bytes = $ms.ToArray(); Start = $start; Total = $total }
    } finally { $resp.Close() }
}

function Copy-ByteRange {
    param([byte[]]$Source, [long]$Offset, [long]$Count)
    $b = New-Object byte[] $Count
    [Array]::Copy($Source, $Offset, $b, 0, $Count)
    return , $b
}

# Lists the .inf files in a remote zip: name, compression, sizes and where their data starts.
function Read-RemoteZipInfList {
    param([Parameter(Mandatory)][string]$Url, [hashtable]$Headers = @{})
    $tail = Get-HttpRange -Url $Url -From (-65600) -Headers $Headers
    $b = $tail.Bytes
    $eocd = -1
    for ($i = $b.Length - 22; $i -ge 0; $i--) {
        if ($b[$i] -eq 0x50 -and $b[$i + 1] -eq 0x4B -and $b[$i + 2] -eq 5 -and $b[$i + 3] -eq 6) { $eocd = $i; break }
    }
    if ($eocd -lt 0) { throw 'the package is not a zip file' }
    $cdSize = [long][BitConverter]::ToUInt32($b, $eocd + 12)
    $cdOff = [long][BitConverter]::ToUInt32($b, $eocd + 16)
    if ($cdOff -eq [uint32]::MaxValue -or $cdSize -eq [uint32]::MaxValue) {
        # Zip64: the real values are in the zip64 end record, found through the locator just before.
        $loc = $eocd - 20
        if ($loc -lt 0 -or [BitConverter]::ToUInt32($b, $loc) -ne 0x07064b50) { throw 'damaged zip64 directory' }
        $z64 = [BitConverter]::ToInt64($b, $loc + 8)
        if ($z64 -ge $tail.Start) { $zb = $b; $p = [int]($z64 - $tail.Start) }
        else { $zb = (Get-HttpRange -Url $Url -From $z64 -To ($z64 + 55) -Headers $Headers).Bytes; $p = 0 }
        if ([BitConverter]::ToUInt32($zb, $p) -ne 0x06064b50) { throw 'damaged zip64 directory' }
        $cdSize = [BitConverter]::ToInt64($zb, $p + 40)
        $cdOff = [BitConverter]::ToInt64($zb, $p + 48)
    }
    if ($cdSize -le 0 -or $cdSize -gt 16MB) { throw "unexpected zip directory size ($cdSize bytes)" }
    if ($cdOff -ge $tail.Start -and ($cdOff + $cdSize) -le ($tail.Start + $b.Length)) { $cd = Copy-ByteRange $b ($cdOff - $tail.Start) $cdSize }
    else { $cd = (Get-HttpRange -Url $Url -From $cdOff -To ($cdOff + $cdSize - 1) -Headers $Headers).Bytes }

    $max = [uint32]::MaxValue
    $list = New-Object System.Collections.Generic.List[object]
    $p = 0
    while ($p + 46 -le $cd.Length -and [BitConverter]::ToUInt32($cd, $p) -eq 0x02014b50) {
        $nlen = [BitConverter]::ToUInt16($cd, $p + 28)
        $xlen = [BitConverter]::ToUInt16($cd, $p + 30)
        $clen = [BitConverter]::ToUInt16($cd, $p + 32)
        $name = [Text.Encoding]::UTF8.GetString($cd, $p + 46, $nlen)
        if ($name -match '\.inf$' -and $name -notmatch '(^|/)autorun\.inf$') {
            $method = [BitConverter]::ToUInt16($cd, $p + 10)
            $csize = [long][BitConverter]::ToUInt32($cd, $p + 20)
            $usize = [long][BitConverter]::ToUInt32($cd, $p + 24)
            $off = [long][BitConverter]::ToUInt32($cd, $p + 42)
            if ($usize -eq $max -or $csize -eq $max -or $off -eq $max) {
                $x = $p + 46 + $nlen; $xe = $x + $xlen
                while ($x + 4 -le $xe) {
                    $xid = [BitConverter]::ToUInt16($cd, $x); $xsz = [BitConverter]::ToUInt16($cd, $x + 2)
                    if ($xid -eq 1) {
                        $q = $x + 4
                        if ($usize -eq $max) { $usize = [BitConverter]::ToInt64($cd, $q); $q += 8 }
                        if ($csize -eq $max) { $csize = [BitConverter]::ToInt64($cd, $q); $q += 8 }
                        if ($off -eq $max) { $off = [BitConverter]::ToInt64($cd, $q) }
                        break
                    }
                    $x += 4 + $xsz
                }
            }
            if ($method -in 0, 8 -and $usize -le $script:MaxInfBytes) {
                $list.Add([pscustomobject]@{ Name = $name; Method = $method; CSize = $csize; Offset = $off; NameLen = $nlen; ExtraLen = $xlen })
            }
        }
        $p += 46 + $nlen + $xlen + $clen
    }
    return [pscustomobject]@{ Total = $tail.Total; Infs = @($list | Sort-Object Offset | Select-Object -First $script:MaxInfFiles) }
}

function Expand-DeflateBytes {
    param([byte[]]$Raw)
    $src = New-Object IO.MemoryStream (, $Raw)
    $ds = New-Object IO.Compression.DeflateStream($src, [IO.Compression.CompressionMode]::Decompress)
    $out = New-Object IO.MemoryStream
    try { $ds.CopyTo($out) } finally { $ds.Dispose() }
    return , $out.ToArray()
}

# Loads the reader below. Before it is used in several threads at once, it has to be there already.
function Initialize-InfReader {
    if ('PostInstall.Inf' -as [type]) { return }
    Add-Type -TypeDefinition @'
using System; using System.Collections.Generic; using System.Runtime.InteropServices; using System.Text;
namespace PostInstall {
    // An .inf as Windows' own setup code reads it: the devices in its [Manufacturer] and models sections for this processor and
    // this version of Windows, with every %NAME% filled in and without comments.
    public sealed class Inf {
        public string Class = "", ClassGuid = "", Provider = "", Version = "";
        public HashSet<string> Ids = new HashSet<string>(StringComparer.OrdinalIgnoreCase);

        [StructLayout(LayoutKind.Sequential)] struct Line { public IntPtr Inf, CurrentInf; public uint Section, Number; }
        [DllImport("setupapi.dll", CharSet = CharSet.Unicode)] static extern IntPtr SetupOpenInfFileW(string file, string cls, uint style, out uint errorLine);
        [DllImport("setupapi.dll")] static extern void SetupCloseInfFile(IntPtr inf);
        [DllImport("setupapi.dll", CharSet = CharSet.Unicode)] static extern bool SetupFindFirstLineW(IntPtr inf, string section, string key, out Line line);
        [DllImport("setupapi.dll")] static extern bool SetupFindNextLine(ref Line line, out Line next);
        [DllImport("setupapi.dll")] static extern uint SetupGetFieldCount(ref Line line);
        [DllImport("setupapi.dll", CharSet = CharSet.Unicode)] static extern bool SetupGetStringFieldW(ref Line line, uint field, StringBuilder text, uint size, out uint need);
        [DllImport("setupapi.dll", CharSet = CharSet.Unicode)] static extern bool SetupDiGetActualModelsSectionW(ref Line line, IntPtr platform, StringBuilder text, uint size, out uint need, IntPtr reserved);

        static string Field(ref Line line, uint field) {
            uint need;
            var text = new StringBuilder(1024);
            if (SetupGetStringFieldW(ref line, field, text, 1024, out need)) return text.ToString().Trim();
            if (need <= 1024) return "";
            text = new StringBuilder((int)need);
            return SetupGetStringFieldW(ref line, field, text, need, out need) ? text.ToString().Trim() : "";
        }
        static string Value(IntPtr inf, string key, uint field) { Line line; return SetupFindFirstLineW(inf, "Version", key, out line) ? Field(ref line, field) : ""; }

        // null: Windows can't read this file.
        public static Inf Read(string path) {
            uint errorLine;
            IntPtr inf = SetupOpenInfFileW(path, null, 2, out errorLine);
            if (inf == new IntPtr(-1)) return null;
            try {
                var r = new Inf { Class = Value(inf, "Class", 1), ClassGuid = Value(inf, "ClassGuid", 1), Provider = Value(inf, "Provider", 1), Version = Value(inf, "DriverVer", 2) };
                Line maker, model, next;
                for (bool more = SetupFindFirstLineW(inf, "Manufacturer", null, out maker); more; maker = next) {
                    uint need;
                    var section = new StringBuilder(256);
                    if (SetupDiGetActualModelsSectionW(ref maker, IntPtr.Zero, section, 256, out need, IntPtr.Zero)) {
                        for (bool on = SetupFindFirstLineW(inf, section.ToString(), null, out model); on; model = next) {
                            uint count = SetupGetFieldCount(ref model);
                            for (uint i = 2; i <= count; i++) {   // 1 is what to install
                                string id = Field(ref model, i).ToUpperInvariant();
                                if (id.Length > 0) r.Ids.Add(id[0] == '*' ? "ACPI\\" + id.Substring(1) : id);
                            }
                            on = SetupFindNextLine(ref model, out next);
                        }
                    }
                    more = SetupFindNextLine(ref maker, out next);
                }
                return r;
            } finally { SetupCloseInfFile(inf); }
        }
    }
}
'@
}

# What an .inf file says: Ids of the devices it is for (upper case, *X is ACPI\X), Version, Provider and Kind: 'Driver', or 'Extension'
# and 'Component' (SWC\...), which only add to another driver. $null when Windows can't read the file.
function Read-Inf {
    param([Parameter(Mandatory)][string]$Path)
    Initialize-InfReader
    $r = [PostInstall.Inf]::Read($Path)
    if (-not $r) { return $null }
    $kind = switch -Regex ("$($r.Class) $($r.ClassGuid)") { 'SoftwareComponent|5c4c3332-344d-483c-8739-259e934c9cc8' { 'Component'; break } '^Extension|e2f84ce7-8efa-411c-aa69-97454ca4cb57' { 'Extension'; break } default { 'Driver' } }
    return [pscustomobject]@{ Path = $Path; Kind = $kind; Provider = $r.Provider; Version = [regex]::Match($r.Version, '^[\d.]+').Value; Ids = $r.Ids }
}

# The same for an .inf that isn't on the disk.
function Read-InfBytes {
    param([Parameter(Mandatory)][byte[]]$Bytes)
    $file = Join-Path ([IO.Path]::GetTempPath()) "foxos-$([guid]::NewGuid().ToString('N')).inf"
    try { [IO.File]::WriteAllBytes($file, $Bytes); return (Read-Inf -Path $file) } finally { [IO.File]::Delete($file) }
}

# Downloads just the listed .inf files of a remote zip (neighbours are fetched together): Name and Bytes.
function Get-RemoteZipInfs {
    param([Parameter(Mandatory)][string]$Url, [hashtable]$Headers = @{}, $Entries, [long]$Total)
    $groups = New-Object System.Collections.Generic.List[object]
    $cur = $null
    foreach ($e in $Entries) {
        $end = [math]::Min($Total - 1, $e.Offset + 30 + $e.NameLen + $e.ExtraLen + $e.CSize + 1024)
        if ($cur -and ($e.Offset - $cur.End) -lt 256KB -and ($end - $cur.Start) -lt 8MB) {
            $cur.End = [math]::Max($cur.End, $end); $cur.Entries.Add($e)
        } else {
            $cur = [pscustomobject]@{ Start = $e.Offset; End = $end; Entries = (New-Object System.Collections.Generic.List[object]) }
            $cur.Entries.Add($e); $groups.Add($cur)
        }
    }
    foreach ($g in $groups) {
        $r = Get-HttpRange -Url $Url -From $g.Start -To $g.End -Headers $Headers
        $buf = $r.Bytes
        foreach ($e in $g.Entries) {
            $p = [long]($e.Offset - $r.Start)
            if ($p + 30 -gt $buf.Length -or [BitConverter]::ToUInt32($buf, $p) -ne 0x04034b50) { continue }
            $ds = $p + 30 + [BitConverter]::ToUInt16($buf, $p + 26) + [BitConverter]::ToUInt16($buf, $p + 28)
            if ($ds + $e.CSize -le $buf.Length) { $raw = Copy-ByteRange $buf $ds $e.CSize }
            else { $abs = $r.Start + $ds; $raw = (Get-HttpRange -Url $Url -From $abs -To ($abs + $e.CSize - 1) -Headers $Headers).Bytes }
            $data = $null
            if ($e.Method -eq 8) { $data = Expand-DeflateBytes $raw } else { $data = $raw }
            [pscustomobject]@{ Name = $e.Name; Bytes = $data }
        }
    }
}

# The IDs of the devices in the text of an .inf file.
function Get-InfHardwareIds {
    param([string]$Text)
    $utf16 = New-Object Text.UnicodeEncoding($false, $true)
    $inf = Read-InfBytes -Bytes ([byte[]]($utf16.GetPreamble() + $utf16.GetBytes($Text)))
    return , @(if ($inf) { $inf.Ids })
}

# Hardware IDs per .inf in a remote driver zip: @{ Infs = @( @{ Name; Ver; Ids } ); InfFiles }.
function Read-PackageHardwareIds {
    param([Parameter(Mandatory)][string]$Url, [hashtable]$Headers = @{})
    $zip = Read-RemoteZipInfList -Url $Url -Headers $Headers
    $infs = New-Object System.Collections.Generic.List[object]
    if ($zip.Infs.Count) {
        foreach ($f in (Get-RemoteZipInfs -Url $Url -Headers $Headers -Entries $zip.Infs -Total $zip.Total)) {
            $inf = Read-InfBytes -Bytes $f.Bytes
            if ($inf -and $inf.Kind -eq 'Driver' -and $inf.Ids.Count) { $infs.Add([pscustomobject]@{ Name = $f.Name; Ver = $inf.Version; Ids = @($inf.Ids) }) }
        }
    }
    return [pscustomobject]@{ Infs = $infs.ToArray(); InfFiles = $zip.Infs.Count; Read = (Get-Date).ToString('s') }
}

function Get-HwIdCachePath { return (Join-Path $script:WorkRoot "Cache\driver-hardware-ids-v$($script:HwIdCacheVersion).json") }

function Read-HwIdCache {
    $h = @{}
    $p = Get-HwIdCachePath
    if (Test-Path -LiteralPath $p) {
        try { foreach ($prop in (Read-JsonFile $p).PSObject.Properties) { $h[$prop.Name] = $prop.Value } } catch {}
    }
    return $h
}

function Save-HwIdCache {
    param([hashtable]$Cache)
    try {
        $p = Get-HwIdCachePath
        New-Item -ItemType Directory -Force -Path ([IO.Path]::GetDirectoryName($p)) | Out-Null
        $Cache | ConvertTo-Json -Depth 6 -Compress | Set-Content -LiteralPath $p -Encoding UTF8
    } catch { Write-Log "Couldn't save the hardware ID cache: $($_.Exception.Message)" 'Warn' }
}

# Reads several packages at once (4 at a time). Returns a hashtable Url -> @{ Ok; Entry; Error }.
function Read-PackageHardwareIdsParallel {
    param([object[]]$Items)
    $results = @{}
    if (-not $Items) { return $results }
    # .NET allows only 2 connections per host by default; the readers all talk to the same CDN.
    if ([Net.ServicePointManager]::DefaultConnectionLimit -lt 12) { [Net.ServicePointManager]::DefaultConnectionLimit = 12 }
    Initialize-InfReader
    $task = {
        param($LibDir, $Url, $Headers)
        foreach ($f in 'Common', 'Hardware', 'Drivers') { . (Join-Path $LibDir "$f.ps1") }
        try { [pscustomobject]@{ Ok = $true; Entry = (Read-PackageHardwareIds -Url $Url -Headers $Headers); Error = '' } }
        catch { [pscustomobject]@{ Ok = $false; Entry = $null; Error = $_.Exception.Message } }
    }
    $pool = [runspacefactory]::CreateRunspacePool(1, 4)
    $pool.Open()
    try {
        $jobs = foreach ($it in $Items) {
            $ps = [powershell]::Create()
            $ps.RunspacePool = $pool
            [void]$ps.AddScript($task.ToString()).AddArgument($script:DriversLibDir).AddArgument($it.Url).AddArgument($it.Headers)
            [pscustomobject]@{ Ps = $ps; Handle = $ps.BeginInvoke(); Url = $it.Url }
        }
        $deadline = (Get-Date).AddMinutes(3)
        foreach ($j in $jobs) {
            try {
                $left = [math]::Max(1000, ($deadline - (Get-Date)).TotalMilliseconds)
                if ($j.Handle.AsyncWaitHandle.WaitOne([int]$left)) {
                    $r = @($j.Ps.EndInvoke($j.Handle)) | Select-Object -Last 1
                    $results[$j.Url] = if ($r) { $r } else { [pscustomobject]@{ Ok = $false; Entry = $null; Error = 'no result' } }
                } else {
                    $j.Ps.Stop()
                    $results[$j.Url] = [pscustomobject]@{ Ok = $false; Entry = $null; Error = 'timed out' }
                }
            } catch {
                $results[$j.Url] = [pscustomobject]@{ Ok = $false; Entry = $null; Error = $_.Exception.Message }
            } finally { $j.Ps.Dispose() }
        }
    } finally { $pool.Close(); $pool.Dispose() }
    return $results
}

# Returns @{ Ok; Infs = @( @{ Name; Ver; Set } ) } for a driver item from the cache filled by
# Read-PackageHardwareIdsParallel. Ok = $false when the package could not be read.
function Get-PackageHardwareIds {
    param([Parameter(Mandatory)]$Item, [Parameter(Mandatory)][hashtable]$Cache)
    $entry = $Cache[$Item.Url]
    if (-not $entry) { return [pscustomobject]@{ Ok = $false; Infs = @() } }
    $infs = foreach ($inf in @($entry.Infs)) {
        if (-not $inf -or -not $inf.Ids) { continue }
        [pscustomobject]@{ Name = $inf.Name; Ver = $inf.Ver; Set = [Collections.Generic.HashSet[string]]::new([string[]]@($inf.Ids)) }
    }
    return [pscustomobject]@{ Ok = $true; Infs = @($infs) }
}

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
            # Older entries have no version of their own, only in the title ("INTEL - System - 7/18/1968 12:00:00 AM - 10.1.46.5").
            $ver = $cells[5]
            if ($ver -notmatch '^\d+(\.\d+)+$') { $v = [regex]::Matches($cells[1], '\d+(?:\.\d+)+'); $ver = if ($v.Count) { $v[$v.Count - 1].Value } else { '' } }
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
    $listed = New-Object 'System.Collections.Generic.HashSet[string]'
    foreach ($i in @($DriverIds)) { if ($i) { [void]$listed.Add($i) } }
    $n = 0
    foreach ($i in @($Device.Ids)) { if ($listed.Contains($i)) { return $n }; $n++ }
    return -1
}

# Rows that could be the driver for a device, as one list per package (same version and size), newest first: drivers for this
# Windows (-Fit 2, or 1 for an older one) and, for a device that has the maker's driver, newer than that one.
function Get-CatalogCandidates {
    param([Parameter(Mandatory)]$Device, $Rows, [Parameter(Mandatory)][int]$Build, [int]$Fit = 2)
    $packs = [ordered]@{}
    $order = @{ e = { $_.Date }; Descending = $true }, @{ e = { ConvertTo-SortableVersion $_.Version }; Descending = $true }
    foreach ($r in @($Rows | Where-Object { $_.Version -and $_.Class -match '^Drivers' } | Sort-Object $order)) {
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
    # No driver at all: one published for an older Windows is better than none.
    if ($Device.State -eq 'Missing') {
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

# ---------------------------------------------------------------- installed versions

function Compare-DriverVersion {
    param([string]$A, [string]$B)
    return [string]::CompareOrdinal((ConvertTo-SortableVersion $A), (ConvertTo-SortableVersion $B))
}

# Version numbers of two different driver lines of one chip (Realtek NDIS 10.x vs NetAdapterCx 1126.x, MediaTek 5.x vs 26.x)
# say nothing about which is newer.
function Test-SameDriverLine {
    param([string]$A, [string]$B)
    $ma = [regex]::Match($A, '\d+'); $mb = [regex]::Match($B, '\d+')
    if (-not $ma.Success -or -not $mb.Success) { return $true }
    [double]$na = $ma.Value; [double]$nb = $mb.Value   # (not $a / $b: those are the [string] parameters)
    if ($na -le 0 -or $nb -le 0) { return $true }
    return ([math]::Max($na, $nb) / [math]::Min($na, $nb)) -lt 4
}

# Realtek numbers its Ethernet drivers <line>.<release>.<build>.<date> or <line>.<release>.<date>.<year>: 1125.31.20.603,
# 1125.31.50.603 and 1125.31.603.2026 are all the release of June 3, 2026 - without power saving, with it, and as published
# through Windows Update. So only a higher release number of the same line (10 = NDIS, 11xx = NetAdapterCx) is a newer
# driver. The build without power saving (20), which FoxOS comes with, isn't replaced by another build.
function Test-NewerRealtekLan {
    param([string]$Version, [string]$Installed)
    $new = @($Version -split '\.'); $old = @($Installed -split '\.')
    if ($new.Count -lt 3 -or $old.Count -lt 3 -or $new[0] -ne $old[0]) { return $false }
    if ($old[2] -eq '20' -and $new[2] -ne '20') { return $false }
    return ([int]$new[1] -gt [int]$old[1])
}

# Is this driver newer than the one the device uses now? The version has to be higher and, when both driver dates are known,
# the date not older: Windows looks at the date first and would keep the installed driver. Software components switch between
# version schemes (Windows' voice clarity effect: 10.0.26100.6710, then 1.0.4.7057), so for those the date decides.
function Test-NewerDriver {
    param([string]$Version, $Date, [Parameter(Mandatory)]$Device)
    $have = [string]$Device.DriverVersion
    if (-not $Version -or -not $have) { return $false }
    if ($Device.Category -eq 'LAN' -and $Device.PnpId -match '^PCI\\VEN_10EC') { return (Test-NewerRealtekLan -Version $Version -Installed $have) }
    $diff = Compare-DriverVersion $Version $have
    if ($diff -eq 0) { return $false }
    $days = if ($Date -and $Device.DriverDate) { ([datetime]$Date - [datetime]$Device.DriverDate).TotalDays } else { $null }   # the catalog's list is up to a day off
    if (Test-SameDriverLine $Version $have) { return ($diff -gt 0 -and ($null -eq $days -or $days -gt -2)) }
    return ($Device.Category -eq 'Software' -and $null -ne $days -and $days -ge 2)
}

# The ID through which Windows picked the driver a device uses ('' if unknown).
function Get-DeviceMatchingId {
    param([string]$PnpId)
    $drv = Get-DeviceDriver $PnpId
    if ($drv) { return $drv.MatchingId } else { return '' }
}

# DisplayVersion of an installed program (Programs and Features), '' if not installed.
function Get-InstalledProgramVersion {
    param([Parameter(Mandatory)][string]$NamePattern)
    $keys = 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall\*', 'HKLM:\SOFTWARE\WOW6432Node\Microsoft\Windows\CurrentVersion\Uninstall\*'
    $hit = Get-ItemProperty -Path $keys -ErrorAction SilentlyContinue |
        Where-Object { $_.DisplayName -match $NamePattern -and $_.DisplayVersion } |
        Sort-Object { ConvertTo-SortableVersion $_.DisplayVersion } -Descending | Select-Object -First 1
    if ($hit) { return [string]$hit.DisplayVersion } else { return '' }
}

function Get-InstalledText {
    param($Device)
    switch ($Device.State) {
        'Missing' { return 'none' }
        'Generic' { if ($Device.Category -eq 'Software') { return $Device.DriverVersion } else { return 'Windows generic' } }
        default   { return $Device.DriverVersion }
    }
}

# Should this device be offered this driver? Returns $null (no) or @{ Tick; Text }.
# Offered: device has no driver; device has Windows' generic driver (network, Wi-Fi, Bluetooth, Serial IO, HID, Intel ME,
# monitor; sound and Intel graphics unticked); device has the vendor's driver, or one of Windows' own software components, and
# this one is newer. A version we can't compare (installer package matched by chip maker) is never offered over a vendor driver.
# Updates left unticked: graphics; mice, headsets... (their maker's app looks after those); sound add-ons such as Realtek's or
# Dolby's (tuned per PC maker, they belong to the installed sound driver).
function Get-DriverOffer {
    param($Cand)
    $d = $Cand.Device
    $cat = $Cand.Item.Category
    $date = if ($Cand.Item.Source -eq 'catalog') { $Cand.Item.Date } else { $null }   # vendor sites give the date of the release, not the driver's
    $newer = [bool]($Cand.Exact -and (Test-NewerDriver -Version $Cand.Ver -Date $date -Device $d))
    $stamp = { param($v, $when) if ($when -and $cat -eq 'Software') { '{0} ({1:yyyy-MM-dd})' -f $v, $when } else { $v } }   # their version numbers can go down
    $update = 'update {0} -> {1}' -f (& $stamp $d.DriverVersion $d.DriverDate), (& $stamp $Cand.Ver $date)
    switch ($d.State) {
        'Missing' {
            # It has the maker's driver but doesn't start: only a newer one is worth a try.
            if ($d.DriverVersion -and $d.DriverProvider -notmatch '^Microsoft') {
                if (-not $newer) { return $null }
                return @{ Tick = ($cat -ne 'Graphics'); Text = "doesn't work with $($d.DriverVersion)" }
            }
            return @{ Tick = ($cat -ne 'Graphics'); Text = 'no driver' }
        }
        'Generic' {
            if ($cat -in 'LAN', 'WLAN', 'Bluetooth', 'SerialIO', 'HID', 'ME', 'Monitor') { return @{ Tick = $true; Text = "Windows' generic driver" } }
            if ($cat -in 'Audio', 'Graphics') { return @{ Tick = $false; Text = "Windows' generic driver" } }
            if ($cat -eq 'Software' -and $newer) { return @{ Tick = $true; Text = $update } }
            return $null
        }
        default {
            if (-not $newer) { return $null }
            $gadget = $d.PnpId -match '^(USB|HID)\\' -and ($cat -eq 'Other' -or ($cat -eq 'Audio' -and $d.PnpId -notmatch $script:BoardSoundRx))
            $addOn = $cat -eq 'Software' -and $d.DriverProvider -notmatch 'Intel|Microsoft|AMD|Advanced Micro'
            # Storage: Windows starts from it (RAID, Intel VMD, Samsung's NVMe driver), so a working driver is only replaced on request.
            return @{ Tick = ($cat -notin 'Graphics', 'Storage' -and -not $gadget -and -not $addOn); Text = $update }
        }
    }
}

# ---------------------------------------------------------------- catalog + matching

function Get-DriverCatalog {
    param([Parameter(Mandatory)]$Hw, [switch]$Offline)
    $items = New-Object System.Collections.Generic.List[object]
    $status = [pscustomobject]@{ Ok = $false; Message = ''; SupportUrl = ''; Uncovered = @(); UpToDate = @(); Unchecked = @(); NotNeeded = @{} }   # NotNeeded: address of a package -> why this PC doesn't need it
    $listed = 0

    if (-not $Offline -and $Hw.CpuVendor -eq 'AMD') {
        try { $items.Add((Get-AmdChipsetDriver)); Write-Log 'Found latest AMD chipset driver on amd.com' 'Ok' }
        catch {
            Write-Log "amd.com chipset lookup failed: $($_.Exception.Message)" 'Warn'
            Add-ManualStep -Title 'Install the AMD Chipset Software' -Url $script:AmdChipsetPage -Note "amd.com couldn't be read automatically"
        }
    }

    if ($Offline) {
        $status.Message = 'No internet connection - driver lists could not be downloaded.'
    } elseif ($Hw.IsLaptop -or $Hw.BoardVendor -notin 'ASUS', 'ASRock', 'Gigabyte', 'MSI') {
        $status.Message = 'Drivers are looked up in the Microsoft Update Catalog. (The list on the maker''s own site is read for ASUS and ASRock desktop boards.)'
    } elseif ($Hw.BoardVendor -eq 'MSI') {
        $status.Message = "msi.com does not allow automated requests, so MSI drivers can't be listed here. The MSI support page for $($Hw.BoardProduct) will be opened."
    } else {
        Write-Log "Reading the $($Hw.BoardVendor) driver list for $($Hw.BoardProduct)..." 'Step'
        try {
            $list = switch ($Hw.BoardVendor) {
                'ASUS'     { Get-AsusDrivers -Product $Hw.BoardProduct }
                'ASRock'   { Get-AsrockDrivers -Product $Hw.BoardProduct -CpuVendor $Hw.CpuVendor }
                'Gigabyte' { Get-GigabyteDrivers -Product $Hw.BoardProduct -Version $Hw.BoardVersion }
            }
            # Utilities (APP Shop, OC tools...) and the 'Other' extras are not drivers this PC needs.
            $list = @($list | Where-Object { $_.Category -notin 'Utility', 'Other' })
            # Vendor lists carry many older versions (ASUS lists a dozen ME drivers): keep the newest of each title.
            $byDate = @{ e = { if ($_.Date) { $_.Date } else { [datetime]::MinValue } } }, @{ e = { ConvertTo-SortableVersion $_.Version } }
            $newest = @($list | Group-Object { '{0}|{1}' -f $_.Category, (($_.Title -replace '[vV]?\d+(\.\d+){1,}', '' -replace '\([^)]*\)', '' -replace '\s+', ' ').Trim()) } |
                ForEach-Object { $_.Group | Sort-Object $byDate -Descending | Select-Object -First 1 })
            foreach ($i in $newest) { $items.Add($i) }
            $listed = $newest.Count
            $status.Ok = $true
            Write-Log ("{0} Windows 11 x64 drivers found for {1} {2}." -f $listed, $Hw.BoardVendor, $Hw.BoardProduct) 'Ok'
        } catch {
            $status.Message = "Couldn't read the $($Hw.BoardVendor) driver list: $($_.Exception.Message). The support page will be opened instead."
            Write-Log $status.Message 'Warn'
        }
    }
    $status.SupportUrl = Get-BoardSupportUrl -Hw $Hw
    $script:DriverSupportUrl = $status.SupportUrl

    foreach ($l in @(Get-LocalDriverItems -Hw $Hw)) { if ($l) { $items.Add($l) } }
    # Every device in the Microsoft Update Catalog, next to the drivers found so far: the newest wins per device.
    $look = $null
    if (-not $Offline) {
        $look = Get-CatalogDriverItems -Devices $Hw.Devices -Build ([int](($Hw.OsBuild -split '\.')[0]))
        foreach ($c in $look.Items) { $items.Add($c) }
        $status.Unchecked = @($look.Unchecked)
    }

    $matched = @(Select-MatchingDrivers -Items $items -Hw $Hw -Status $status)
    if ($look -and $look.UpToDate) {
        $names = @($look.UpToDate | ForEach-Object { "$($_.Name) $($_.DriverVersion)" } | Select-Object -Unique | Where-Object { $status.UpToDate -notcontains $_ })
        if ($names) { Write-Log ('Up to date with the Update Catalog: ' + ($names -join ', ')) 'Ok' }
        $status.UpToDate = @($status.UpToDate) + $names
    }
    if ($status.Ok) {
        $fromSite = @($matched | Where-Object { $_.Source -notin 'amd.com', 'Desktop', 'catalog' })
        $byChip = @($fromSite | Where-Object Match -eq 'chip maker').Count
        $status.Message = "{0} drivers on the {1} site for {2}; {3} of them fit this PC and are the newest{4}." -f $listed, $Hw.BoardVendor, $Hw.BoardProduct, $fromSite.Count,
            $(if ($byChip) { " ($byChip matched by chip maker: the package lists no hardware IDs or couldn't be read)" } else { '' })
    }
    if ($look -and $look.Checked) {
        $n = @($matched | Where-Object Source -eq 'catalog').Count
        $left = @($status.Unchecked).Count
        $text = if ($left -eq $look.Checked) { '' } else {
            "{0} device{1} checked, {2}. " -f ($look.Checked - $left), $(if ($look.Checked - $left -ne 1) { 's' }), $(if ($n) { "$n driver package$(if ($n -gt 1) { 's' }) to install or update" } else { 'no driver to install or update' }) }
        if ($left) {
            $text += "$left device$(if ($left -gt 1) { 's' }) couldn't be checked: $($look.Why)."
            if (@($status.Unchecked | Where-Object State -eq 'Missing').Count) { $text += ' After Start, the scan for new devices (below) tries those without a driver again.' }
        }
        $status.Message = "$($status.Message)$(if ($status.Message) { "`r`n" })Microsoft Update Catalog: $($text.Trim())"
    }
    $sorted = $matched | Sort-Object @{ e = { [array]::IndexOf($script:DriverCategoryOrder, $_.Category) } }, @{ e = { if ($_.Date) { $_.Date } else { [datetime]::MinValue } }; Descending = $true }
    return [pscustomobject]@{ Items = @($sorted); Status = $status }
}

function Select-NewestDriver {
    param($Items, [switch]$ByVersion)
    $amdFirst = @{ e = { if ($_.Source -eq 'amd.com') { 1 } else { 0 } } }
    $date = @{ e = { if ($_.Date) { $_.Date } else { [datetime]::MinValue } } }
    $ver = @{ e = { ConvertTo-SortableVersion $_.Version } }
    $order = if ($ByVersion) { @($amdFirst, $ver, $date) } else { @($amdFirst, $date, $ver) }
    return ($Items | Sort-Object $order -Descending | Select-Object -First 1)
}

function Get-DeviceStateText {
    param($Device)
    switch ($Device.State) {
        'Missing' { return 'no driver' }
        'Generic' { return "Windows' generic driver" }
        default   { return ('{0} driver {1} installed' -f $Device.DriverProvider, $Device.DriverVersion) }
    }
}

function Test-ScannablePackage {
    param($Item)
    if ($Item.Source -eq 'Desktop' -or $Item.Category -in 'Chipset', 'ME', 'Graphics') { return $false }
    try { return ([uri]$Item.Url).AbsolutePath -match '\.zip$' } catch { return $false }
}

# Keeps only the drivers this PC needs and that are newer than what is installed:
# - Chipset software: one package (amd.com's for AMD CPUs, the board vendor's INF for Intel), unless the installed
#   chipset software (Programs and Features) is the same version or newer.
# - Everything else is matched to devices by hardware ID: the package's .inf files, or the IDs the Microsoft Update
#   Catalog lists the driver for. Packages with only an installer inside fall back to chip maker + device type (Intel ME
#   packages: the ME controller). Each device keeps its newest matching driver; Get-DriverOffer decides whether it is
#   offered (see there).
# Windows gives a package to every device its .inf files list, not only to those it is offered for. So a package that would also
# change a working device nobody gets an update for without asking (a storage controller, say) isn't ticked, and it says so.
# -Only: offer drivers for just these devices (PnpId), the ones that turned up during the run. What was decided about all others
# stands: a package that would change one of them isn't ticked either.
function Select-MatchingDrivers {
    param($Items, [Parameter(Mandatory)]$Hw, $Status, [string[]]$Only)
    $out = New-Object System.Collections.Generic.List[object]
    $upToDate = New-Object System.Collections.Generic.List[string]
    $devices = @($Hw.Devices)
    $stateOrder = @{ Missing = 0; Generic = 1; Vendor = 2 }

    $chip = @($Items | Where-Object { $_.Category -eq 'Chipset' -and -not @($_.HardwareIds).Count })
    $chipPick = if ($Hw.CpuVendor -eq 'AMD') { Select-NewestDriver ($chip | Where-Object { $_.Source -eq 'amd.com' -or $_.Title -match 'AMD' }) }
                else { Select-NewestDriver ($chip | Where-Object { $_.Title -notmatch 'AMD' }) }
    if ($chipPick) {
        $have = Get-InstalledProgramVersion $(if ($Hw.CpuVendor -eq 'AMD') { '^AMD Chipset Software$' } else { '^Intel\(R\) Chipset Device Software$' })
        $chipPick.Match = 'platform'
        $chipPick.Installed = if ($have) { $have } else { 'none' }
        if ($have -and (Compare-DriverVersion $chipPick.Version $have) -le 0) {
            $upToDate.Add("chipset software $have")
            if ($Status) { $Status.NotNeeded[$chipPick.Url] = "version $have is installed already" }
        } else {
            $chipPick.Recommended = $true
            $chipPick.Reason = if ($have) { "$($Hw.CpuVendor) chipset software - update $have -> $($chipPick.Version)" } else { "$($Hw.CpuVendor) chipset software - not installed" }
            $out.Add($chipPick)
        }
    }

    # Hardware ID -> devices
    $index = New-Object 'System.Collections.Generic.Dictionary[string,object]'
    $allIds = New-Object 'System.Collections.Generic.HashSet[string]'
    foreach ($d in $devices) {
        foreach ($id in $d.Ids) {
            if (-not $index.ContainsKey($id)) { $index[$id] = New-Object System.Collections.Generic.List[object] }
            $index[$id].Add($d)
            [void]$allIds.Add($id)
        }
    }

    # The board's Intel ME packages hold an installer for every ME generation: only the newest one counts.
    $mePick = if ($Hw.CpuVendor -eq 'Intel') { Select-NewestDriver ($Items | Where-Object { $_.Category -eq 'ME' -and -not @($_.HardwareIds).Count }) }
    $rest = @($Items | Where-Object { @($_.HardwareIds).Count -or $_.Category -notin 'Chipset', 'ME' -or ($mePick -and $_.Id -eq $mePick.Id) })
    $scannable = @($rest | Where-Object { Test-ScannablePackage $_ })
    $cache = Read-HwIdCache
    $toRead = @($scannable | Where-Object { -not $cache.ContainsKey($_.Url) } | Sort-Object Url -Unique)
    if ($scannable) { Write-Log "Checking $($scannable.Count) driver packages against this PC's hardware IDs..." 'Step' }
    if ($toRead) {
        $sw = [Diagnostics.Stopwatch]::StartNew()
        $read = Read-PackageHardwareIdsParallel -Items $toRead
        $failed = New-Object System.Collections.Generic.List[object]
        foreach ($it in $toRead) {
            $r = $read[$it.Url]
            if ($r -and $r.Ok) { $cache[$it.Url] = $r.Entry }
            else { $failed.Add([pscustomobject]@{ Title = $it.Title; Error = $(if ($r) { $r.Error -replace '^Exception calling "\w+" with "\d+" argument\(s\): ', '' -replace '"', '' } else { 'no result' }) }) }
        }
        if ($toRead.Count -gt $failed.Count) { Save-HwIdCache $cache }
        Write-Log ('Read {0} of {1} packages in {2:N0} s' -f ($toRead.Count - $failed.Count), $toRead.Count, $sw.Elapsed.TotalSeconds)
        foreach ($g in ($failed | Group-Object Error)) {
            Write-Log ("Couldn't read {0} - {1}. Those are matched by chip maker instead." -f (($g.Group | ForEach-Object { "'$($_.Title)'" }) -join ', '), $g.Name.TrimEnd('.', ' ')) 'Warn'
        }
    }
    # Candidates: (driver, device) pairs. Exact = the driver version is the real driver version for
    # that device (from its .inf, the catalog, or Intel's own package), so it can be compared.
    $cands = New-Object System.Collections.Generic.List[object]
    foreach ($it in $rest) {
        if ($mePick -and $it.Id -eq $mePick.Id) {
            $it.Match = 'ME controller'
            foreach ($d in $devices | Where-Object Category -eq 'ME') { $cands.Add([pscustomobject]@{ Item = $it; Device = $d; Rank = 1; Exact = $true; Ver = $it.Version }) }
            continue
        }
        if ($it.HardwareIds.Count) {
            $it.Match = 'hardware ID'
            foreach ($id in $it.HardwareIds) {
                $key = ConvertTo-MatchId $id
                if ($index.ContainsKey($key)) {
                    foreach ($d in $index[$key]) { $cands.Add([pscustomobject]@{ Item = $it; Device = $d; Rank = 2; Exact = $true; Ver = $it.Version }) }
                }
            }
            continue
        }
        $scan = if (Test-ScannablePackage $it) { Get-PackageHardwareIds -Item $it -Cache $cache } else { $null }
        if ($scan -and $scan.Ok -and $scan.Infs.Count) {
            $it.Match = 'hardware ID'
            foreach ($inf in $scan.Infs) {
                if (-not $inf.Set.Overlaps($allIds)) { continue }
                $common = [Collections.Generic.HashSet[string]]::new($inf.Set)
                $common.IntersectWith($allIds)
                foreach ($id in $common) {
                    foreach ($d in $index[$id]) {
                        $cands.Add([pscustomobject]@{ Item = $it; Device = $d; Rank = 2; Exact = [bool]$inf.Ver; Ver = $(if ($inf.Ver) { $inf.Ver } else { $it.Version }) })
                    }
                }
            }
        } elseif ($it.ChipVendor) {
            $it.Match = 'chip maker'
            $desktop = $it.Source -eq 'Desktop'   # Intel's own all-in-one Wi-Fi package: its version is the driver version
            foreach ($d in $devices | Where-Object { $_.Category -eq $it.Category -and $_.Vendor -eq $it.ChipVendor }) {
                if ($desktop -and ($d.Ids -join ' ') -match $script:IntelLegacyWifiRx) { continue }
                $cands.Add([pscustomobject]@{ Item = $it; Device = $d; Rank = $(if ($desktop) { 2 } else { 1 }); Exact = $desktop; Ver = $it.Version })
            }
        }
    }

    # The devices a package would change without being asked: see above. (Storage on Windows' own driver isn't offered anything at
    # all, but Windows would still give it the package's.)
    $chosen = { param($Device) -not $Only -or $Only -contains $Device.PnpId }
    $side = @{}
    foreach ($c in $cands) {
        $offer = Get-DriverOffer $c
        $asked = & $chosen $c.Device
        $changes = if ($offer) { -not $offer.Tick -or -not $asked } else { $c.Device.State -eq 'Generic' -and ($c.Device.Category -eq 'Storage' -or -not $asked) }
        if (-not $changes) { continue }
        if (-not $side.ContainsKey($c.Item.Id)) { $side[$c.Item.Id] = [ordered]@{} }
        $side[$c.Item.Id][$c.Device.PnpId] = $c.Device
    }

    # Best package per device: of those worth offering (all, if none is) the exact match first, then the newest driver
    # version, then the newest release.
    $byItem = @{}
    foreach ($g in ($cands | Where-Object { & $chosen $_.Device } | Group-Object { $_.Device.PnpId })) {
        $worth = @($g.Group | Where-Object { Get-DriverOffer $_ })
        $best = $(if ($worth) { $worth } else { $g.Group }) | Sort-Object @{ e = { $_.Rank }; Descending = $true },
                                       @{ e = { ConvertTo-SortableVersion $_.Ver }; Descending = $true },
                                       @{ e = { if ($_.Item.Date) { $_.Item.Date } else { [datetime]::MinValue } }; Descending = $true } |
            Select-Object -First 1
        if (-not $byItem.ContainsKey($best.Item.Id)) { $byItem[$best.Item.Id] = New-Object System.Collections.Generic.List[object] }
        $byItem[$best.Item.Id].Add($best)
    }

    $covered = New-Object 'System.Collections.Generic.HashSet[string]'
    foreach ($it in $rest) {
        if (-not $byItem.ContainsKey($it.Id)) { continue }
        $hits = $byItem[$it.Id].ToArray()   # @() on a List kept in a hashtable throws in PowerShell 5.1
        $offers = @(foreach ($h in $hits) {
                $o = Get-DriverOffer $h
                if ($o) { [pscustomobject]@{ Hit = $h; Tick = $o.Tick; Text = $o.Text } }
            })
        if (-not $offers) {
            $d = ($hits | Sort-Object @{ e = { $stateOrder[$_.Device.State] } } | Select-Object -First 1).Device
            $upToDate.Add(('{0} {1}' -f $d.Name, $(if ($d.DriverVersion) { $d.DriverVersion } else { $d.State })))
            if ($Status) { $Status.NotNeeded[$it.Url] = "$($d.Name) already has version $($d.DriverVersion)" }
            continue
        }
        foreach ($o in $offers) { [void]$covered.Add($o.Hit.Device.PnpId) }
        $offers = @($offers | Sort-Object @{ e = { $_.Tick }; Descending = $true }, @{ e = { $stateOrder[$_.Hit.Device.State] } },
            @{ e = { if ($_.Hit.Device.PnpId -match '^(PCI|USB|HDAUDIO|ACPI)\\') { 0 } else { 1 } } })
        $main = $offers[0]
        $it.Devices = @($offers | ForEach-Object { "$($_.Hit.Device.Name) - $(@(@(Get-DeviceSearchIds $_.Hit.Device) + @($_.Hit.Device.Ids))[0])" } | Select-Object -Unique)
        $it.Targets = @($offers | ForEach-Object { [pscustomobject]@{ PnpId = $_.Hit.Device.PnpId; Name = $_.Hit.Device.Name; Version = $_.Hit.Device.DriverVersion; State = $_.Hit.Device.State; Ids = @($_.Hit.Device.Ids); Wanted = $(if ($_.Hit.Exact) { $_.Hit.Ver } else { '' }) } })
        $more = if ($offers.Count -gt 1) { " (+$($offers.Count - 1) more)" } else { '' }
        $it.Reason = "$($main.Hit.Device.Name)$more - $($main.Text)"
        $it.Installed = Get-InstalledText $main.Hit.Device
        if ($main.Hit.Exact -and $main.Hit.Ver -and $main.Hit.Ver -ne $it.Version) { $it.Version = $main.Hit.Ver }   # show the driver's own version
        $it.Recommended = [bool]$main.Tick
        # Intel graphics without Intel's driver, and no other graphics card to do the work: the GPU tab has nothing for this PC.
        if ($it.Category -eq 'Graphics' -and $main.Hit.Device.Vendor -eq 'Intel' -and $main.Hit.Device.State -ne 'Vendor' -and -not $Hw.HasNvidia -and -not $Hw.HasAmdGpu) { $it.Recommended = $true }
        $others = @(if ($side.ContainsKey($it.Id)) { $side[$it.Id].Values | Where-Object { $_.PnpId -ne $main.Hit.Device.PnpId } })
        if ($others) {
            $it.Recommended = $false
            $it.AlsoChanges = @($others | ForEach-Object { "$($_.Name)$(if ($_.DriverVersion) { " (now $($_.DriverVersion))" })" } | Select-Object -Unique)
            $it.Reason += "; would also change $($it.AlsoChanges -join ', ')"
        }
        $out.Add($it)
    }

    # Devices without a driver that nothing in the list fits (the chipset package covers its own, the GPU tab the graphics
    # card; those the Update Catalog couldn't be asked about are still open).
    if ($Status) {
        $open = @($Status.Unchecked | ForEach-Object { $_.PnpId })
        $Status.Uncovered = @($devices | Where-Object {
                $_.State -eq 'Missing' -and -not $covered.Contains($_.PnpId) -and $open -notcontains $_.PnpId -and
                -not ($_.Category -eq 'Chipset' -and $chipPick) -and -not ($_.Category -eq 'Graphics' -and $_.Vendor -in 'NVIDIA', 'AMD')
            } | ForEach-Object { "$($_.Name) ($(@(@(Get-DeviceSearchIds $_) + @($_.Ids))[0]))" } | Select-Object -Unique)
    }

    foreach ($it in $out) {
        Write-Log ('  {0} {1,-9} {2} {3}  ->  {4} [{5}]' -f $(if ($it.Recommended) { '[x]' } else { '[ ]' }), $it.Category, $it.Title, $it.Version, $it.Reason, $it.Match)
    }
    if ($upToDate.Count) { Write-Log ('Already up to date (nothing newer found): ' + ($upToDate -join ', ')) 'Ok' }
    if ($Status) { $Status.UpToDate = $upToDate.ToArray() }
    if ($Status -and $Status.Uncovered.Count) {
        Write-Log ("No listed driver fits: {0}" -f ($Status.Uncovered -join ', ')) 'Warn'
    }
    return $out.ToArray()
}

# ---------------------------------------------------------------- install

function Expand-DriverArchive {
    param([Parameter(Mandatory)][string]$Zip)
    $name = [IO.Path]::GetFileNameWithoutExtension($Zip) -replace '[^\w.\-]', '_'
    $dest = Join-Path $script:WorkRoot "Extract\$name"
    if (Test-Path -LiteralPath $dest) { Remove-Item -LiteralPath $dest -Recurse -Force -ErrorAction SilentlyContinue }
    if ([IO.Path]::GetExtension($Zip) -eq '.cab') {
        # Windows Update catalog drivers come as .cab files.
        New-Item -ItemType Directory -Force -Path $dest | Out-Null
        & "$env:windir\System32\expand.exe" $Zip '-F:*' $dest | Out-Null
        if ($LASTEXITCODE -ne 0) { throw "expand.exe could not unpack $Zip (exit code $LASTEXITCODE)" }
        return $dest
    }
    Add-Type -AssemblyName System.IO.Compression.FileSystem
    [IO.Compression.ZipFile]::ExtractToDirectory($Zip, $dest)
    return $dest
}

# Self-extracting installers (Realtek's Install_PCIE_Win11_*.exe is a 7-Zip archive around Setup.exe and
# the WIN11\64 .inf files) are unpacked without running them: Windows' own tar.exe (bsdtar reads 7z on
# Windows 11), else 7-Zip if installed. Returns the folder when it holds .inf files, otherwise $null.
function Expand-SelfExtractingExe {
    param([Parameter(Mandatory)][string]$Exe, [Parameter(Mandatory)][string]$Destination)
    $tools = New-Object System.Collections.Generic.List[object]
    $tar = Join-Path $env:windir 'System32\tar.exe'
    if (Test-Path -LiteralPath $tar) { $tools.Add(@($tar, ('-xf "{0}" -C "{1}"' -f $Exe, $Destination))) }
    foreach ($z in @("$env:ProgramFiles\7-Zip\7z.exe", "${env:ProgramFiles(x86)}\7-Zip\7z.exe")) {
        if (Test-Path -LiteralPath $z) { $tools.Add(@($z, ('x -y "-o{1}" "{0}"' -f $Exe, $Destination))); break }
    }
    foreach ($t in $tools) {
        if (Test-Path -LiteralPath $Destination) { Remove-Item -LiteralPath $Destination -Recurse -Force -ErrorAction SilentlyContinue }
        New-Item -ItemType Directory -Force -Path $Destination | Out-Null
        $code = Invoke-Program -FilePath $t[0] -Arguments $t[1] -Hidden -TimeoutMinutes 5
        if ($code -eq 0 -and (Get-ChildItem -LiteralPath $Destination -Recurse -File -Filter *.inf -ErrorAction SilentlyContinue)) {
            Write-Log "Unpacked $([IO.Path]::GetFileName($Exe)) with $([IO.Path]::GetFileName($t[0]))"
            return $Destination
        }
    }
    if (Test-Path -LiteralPath $Destination) { Remove-Item -LiteralPath $Destination -Recurse -Force -ErrorAction SilentlyContinue }
    return $null
}

# The folders whose .inf files are for this PC: not the Windows PE / WDS copies, not another processor's
# (32-bit, ARM64) when this one's or unmarked ones are there, and only this Windows version's folder when the
# package has one per version (Realtek: WIN11\64, not WIN11\WinPE). Returns full folder paths.
function Select-DriverInfFolders {
    param([Parameter(Mandatory)][string]$Root)
    $infs = @(Get-ChildItem -LiteralPath $Root -Recurse -File -Filter *.inf -ErrorAction SilentlyContinue | Where-Object { $_.Name -ne 'autorun.inf' })
    $rel = { param($f) '\' + $f.DirectoryName.Substring($Root.TrimEnd('\').Length).Trim('\') + '\' }
    $keep = @($infs | Where-Object { (& $rel $_) -notmatch '(?i)\\(WinPE|WDS)[^\\]*\\|\\PE\\' })
    # Processor in the folder names (x86, Win10_32, Win10X86, 32bit / ARM64 / x64, amd64, Win64...), deepest wins.
    $mine = if ("$env:PROCESSOR_ARCHITEW6432$env:PROCESSOR_ARCHITECTURE" -match 'ARM64') { 'arm' } else { '64' }
    $arch = { param($f)
        $t = ''
        foreach ($seg in ((& $rel $f).Trim('\') -split '\\')) {
            if ($seg -match '(?i)arm64|aarch64|(^|[^a-z])arm($|[^a-z])') { $t = 'arm' }
            elseif ($seg -match '(?i)x86|i386|32[ _-]?bit|(^|[^\d])32($|[^\d])') { $t = '32' }
            elseif ($seg -match '(?i)x64|amd64|64[ _-]?bit|(^|[^\d])64($|[^\d])') { $t = '64' }
        }
        $t }
    $ours = @($keep | Where-Object { $a = & $arch $_; -not $a -or $a -eq $mine })
    if ($ours) { $keep = $ours }
    # Folders named for a Windows version (WIN11, Win10_64, Win11X64, Windows 8.1...; not Win32 / Win64), deepest
    # wins: when this version has one, drop the other versions' and keep folders without a version in their name.
    $os = if ([Environment]::OSVersion.Version.Build -ge 22000) { '11' } else { '10' }
    $label = { param($f)
        $m = @([regex]::Matches((& $rel $f), '(?i)\\(?:Win|Windows)[ _-]?(7|8\.1|8|1\d)(?![\d.])'))
        if ($m.Count) { $m[$m.Count - 1].Groups[1].Value } else { '' } }
    if (@($keep | Where-Object { (& $label $_) -eq $os }).Count) {
        $keep = @($keep | Where-Object { $l = & $label $_; -not $l -or $l -eq $os })
    }
    return @($keep | ForEach-Object { $_.DirectoryName } | Select-Object -Unique)
}

# (Windows PowerShell 5.1 ignores -Include together with -LiteralPath, so files are always picked with Where-Object.)
function Find-KnownInstaller {
    param([Parameter(Mandatory)][string]$Folder)
    $exes = @(Get-ChildItem -LiteralPath $Folder -Recurse -File -ErrorAction SilentlyContinue | Where-Object Extension -eq '.exe')
    foreach ($k in $script:KnownInstallers) {
        $hit = $exes | Where-Object { $_.Name -match $k.Pattern } | Sort-Object { $_.FullName.Length } | Select-Object -First 1
        if ($hit) { return [pscustomobject]@{ Path = $hit.FullName; Args = $k.Args; Signer = $k.Signer } }
    }
    return $null
}

# The entry of $script:KnownInstallers for a file, $null when it isn't one of them.
function Get-KnownInstaller {
    param([string]$FileName)
    foreach ($k in $script:KnownInstallers) { if ($FileName -match $k.Pattern) { return $k } }
    return $null
}

# The installer of a package that has none we know: the only one, else the only one that lies highest up, else the Setup.exe there.
# Returns Path and Names: with several that could be meant Path is '', and the customer has to choose. $null: there is none.
function Find-PackageSetup {
    param([Parameter(Mandatory)][string]$Folder)
    $all = @(Get-ChildItem -LiteralPath $Folder -Recurse -File -ErrorAction Stop | Where-Object { $_.Name -match '^(Setup|Install).*\.exe$' -or $_.Extension -eq '.msi' })
    if (-not $all) { return $null }
    $depth = { param($File) $File.FullName.Split('\').Count }
    $top = ($all | ForEach-Object { & $depth $_ } | Measure-Object -Minimum).Minimum
    $best = @($all | Where-Object { (& $depth $_) -eq $top })
    if ($best.Count -gt 1 -and @($best | Where-Object Name -eq 'Setup.exe').Count -eq 1) { $best = @($best | Where-Object Name -eq 'Setup.exe') }
    return [pscustomobject]@{ Path = $(if ($best.Count -eq 1) { $best[0].FullName } else { '' }); Names = @($best | ForEach-Object Name) }
}

# The .inf files in some folders, as Read-Inf reads them.
function Read-InfFolders {
    param([Parameter(Mandatory)][string[]]$Folders)
    foreach ($f in $Folders) {
        foreach ($i in Get-ChildItem -LiteralPath $f -File -Filter *.inf -ErrorAction SilentlyContinue | Where-Object Extension -eq '.inf') {
            $r = Read-Inf -Path $i.FullName
            if ($r) { $r }
        }
    }
}

# Does an .inf drive this device: does it list one of its hardware IDs? A software component's drives only that component (SWC\...),
# an extension none.
function Test-InfDrives {
    param([Parameter(Mandatory)]$Inf, $Device)
    if ($Inf.Kind -eq 'Extension') { return $false }
    foreach ($i in @($Device.Ids)) { if ($i -and ($Inf.Kind -eq 'Driver' -or $i -like 'SWC\*') -and $Inf.Ids.Contains((ConvertTo-MatchId $i))) { return $true } }
    return $false
}

# The devices in -Targets that no .inf file in -Folders lists (by any of their hardware IDs). Catalog packages
# are offered by chip, but an .inf lists card models (SUBSYS); pnputil would only add it to the driver store.
function Get-UnlistedTargets {
    param([string[]]$Folders, $Targets, $Infs = @(Read-InfFolders -Folders $Folders))
    # Targets without IDs can't be checked: counted as listed.
    return @(@($Targets) | Where-Object {
            $t = $_
            @($t.Ids | Where-Object { $_ }).Count -and -not @($Infs | Where-Object { Test-InfDrives -Inf $_ -Device $t }).Count
        })
}

# The .inf files of a package that are only for devices of this PC nobody has picked it for: Windows would change those too. (Files for
# devices this PC doesn't have do nothing, extensions and components belong to the drivers next to them.) -Devices: all that are there.
function Get-UnaskedInfs {
    param($Infs, $Targets, $Devices)
    if (-not @($Targets).Count) { return }
    $picked = @($Targets | ForEach-Object PnpId)
    $rest = @($Devices | Where-Object { $picked -notcontains $_.PnpId })
    foreach ($i in $Infs | Where-Object Kind -eq 'Driver') {
        if (@($Targets | Where-Object { Test-InfDrives -Inf $i -Device $_ }).Count) { continue }
        $hit = @($rest | Where-Object { Test-InfDrives -Inf $i -Device $_ })
        if ($hit) { [pscustomobject]@{ Path = $i.Path; Devices = @($hit | ForEach-Object Name | Select-Object -Unique) } }
    }
}

# pnputil /add-driver /install for the .inf files of each folder (Select-DriverInfFolders), one result. -Skip: files to leave out.
function Install-InfFolders {
    param([Parameter(Mandatory)][string[]]$Folders, [Parameter(Mandatory)][string]$Name, [string[]]$Skip = @())
    $what = foreach ($f in $Folders) {
        $files = @(Get-ChildItem -LiteralPath $f -File -Filter *.inf -ErrorAction SilentlyContinue | Where-Object Extension -eq '.inf' | ForEach-Object FullName)
        $use = @($files | Where-Object { $Skip -notcontains $_ })
        if ($use.Count -eq $files.Count) { "$f\*.inf" } else { $use }
    }
    $codes = @(foreach ($w in $what) {
            Invoke-Program -FilePath "$env:windir\System32\pnputil.exe" -Arguments ('/add-driver "{0}" /install' -f $w) -Hidden -TimeoutMinutes 15
        })
    # $null = pnputil still running after the timeout.
    $bad = @($codes | Where-Object { $null -eq $_ -or $_ -notin 0, 3010, 259 })
    $why = if (-not $bad.Count) { '' } elseif ($null -eq $bad[0]) { 'pnputil still running after 15 min' } else { "pnputil exit code $($bad[0])" }
    $note = if ($bad.Count -and $bad.Count -lt $codes.Count) { "; $why for $($bad.Count) of $($codes.Count) parts" } else { '' }
    if (-not $codes.Count) { Add-Result -Task $Name -Status Failed -Detail 'nothing in the package is for the device it was picked for' }
    elseif ($bad.Count -eq $codes.Count) { Add-Result -Task $Name -Status Failed -Detail $why }
    elseif ($codes -contains 3010) { $script:RebootNeeded = $true; Add-Result -Task $Name -Status OK -Detail "installed, reboot required$note" }
    elseif ($codes -contains 0) { Add-Result -Task $Name -Status OK -Detail "installed with pnputil$note" }
    else { Add-Result -Task $Name -Status OK -Detail "added to driver store (no device needed an update)$note" }
}

function Complete-InstallerResult {
    param([string]$Name, $Code, [switch]$Interactive, [string]$Url)
    if ($null -eq $Code) { Add-Result -Task $Name -Status Manual -Detail 'its installer is still open - finish it' -Url $Url; return }
    switch ($Code) {
        0       { Add-Result -Task $Name -Status OK -Detail $(if ($Interactive) { 'installer finished' } else { '' }) }
        { $_ -in 3010, 1641 } { $script:RebootNeeded = $true; Add-Result -Task $Name -Status OK -Detail 'reboot required' }
        default { Add-Result -Task $Name -Status Failed -Detail (Get-InstallerErrorText -Code $Code) -Url $Url }
    }
}

function New-InfPlan {
    param([string]$Root, [string[]]$Folders)
    $n = @($Folders | ForEach-Object { Get-ChildItem -LiteralPath $_ -File -Filter *.inf -ErrorAction SilentlyContinue }).Count
    $where = ($Folders | ForEach-Object { $r = $_.Substring($Root.TrimEnd('\').Length).Trim('\'); if ($r) { $r } else { '.' } }) -join ', '
    return [pscustomobject]@{ Kind = 'Inf'; Path = ''; Args = "$n .inf file(s) in $where"; Folder = $Root; Folders = $Folders }
}

# Decides how a downloaded driver package gets installed. Extracts zips and, for network / audio / ... drivers,
# self-extracting installers (with tar.exe or 7-Zip); runs no installer.
# Returns Kind = Exe | Msi | Inf | Interactive | Choose | None, plus Path/Args/Signer (Exe, Msi, Interactive) or Folders (Inf). Choose: there
# are several installers (Args) in Folder, and only the customer can say which one is meant.
function Get-DriverInstallPlan {
    param([Parameter(Mandatory)][string]$File, [string]$Category, [switch]$Silent, [switch]$PreferInf)
    $ext = [IO.Path]::GetExtension($File).ToLowerInvariant()
    switch ($ext) {
        '.exe' {
            $k = Get-KnownInstaller -FileName ([IO.Path]::GetFileName($File))
            if ($k) { return [pscustomobject]@{ Kind = 'Exe'; Path = $File; Args = $(if ($Silent) { $k.Args } else { '' }); Signer = $k.Signer; Folder = '' } }
            # Network, audio... drivers: the .inf files inside a self-extracting installer, without its setup program.
            if ($script:PreferInfCategories -contains $Category) {
                $name = [IO.Path]::GetFileNameWithoutExtension($File) -replace '[^\w.\-]', '_'
                $dir = Expand-SelfExtractingExe -Exe $File -Destination (Join-Path $script:WorkRoot "Extract\$name")
                if ($dir) {
                    $folders = @(Select-DriverInfFolders -Root $dir)
                    if ($folders) { return (New-InfPlan -Root $dir -Folders $folders) }
                }
            }
            return [pscustomobject]@{ Kind = 'Interactive'; Path = $File; Args = ''; Folder = '' }
        }
        '.msi' { return [pscustomobject]@{ Kind = 'Msi'; Path = $File; Args = $(if ($Silent) { '/qn /norestart' } else { '/norestart' }); Folder = '' } }
        '.zip' { }
        '.cab' { }
        default { return [pscustomobject]@{ Kind = 'None'; Path = $File; Args = "don't know how to install $ext files"; Folder = '' } }
    }

    $dir = Expand-DriverArchive -Zip $File
    $known = Find-KnownInstaller -Folder $dir
    $folders = @(Select-DriverInfFolders -Root $dir)
    # A zip with only a self-extracting installer inside (Realtek's network drivers): unpack that too.
    if (-not $folders -and -not $known -and $script:PreferInfCategories -contains $Category) {
        $exes = @(Get-ChildItem -LiteralPath $dir -Recurse -File -Filter *.exe -ErrorAction SilentlyContinue | Sort-Object Length -Descending | Select-Object -First 3)
        foreach ($e in $exes) {
            $sub = Expand-SelfExtractingExe -Exe $e.FullName -Destination (Join-Path $e.DirectoryName ($e.BaseName + '_unpacked'))
            if ($sub) { $folders = @(Select-DriverInfFolders -Root $sub); if ($folders) { $dir = $sub; break } }
        }
    }

    if ($folders -and ($PreferInf -or $script:PreferInfCategories -contains $Category -or -not $known)) {
        return (New-InfPlan -Root $dir -Folders $folders)
    }
    if ($known) {
        return [pscustomobject]@{ Kind = 'Exe'; Path = $known.Path; Args = $(if ($Silent) { $known.Args } else { '' }); Signer = $known.Signer; Folder = $dir }
    }
    $setup = Find-PackageSetup -Folder $dir
    if (-not $setup) { return [pscustomobject]@{ Kind = 'None'; Path = ''; Args = "no installer or .inf found in $dir"; Folder = $dir } }
    if (-not $setup.Path) { return [pscustomobject]@{ Kind = 'Choose'; Path = ''; Args = ($setup.Names -join ', '); Folder = $dir } }
    if ($setup.Path -like '*.msi') { return [pscustomobject]@{ Kind = 'Msi'; Path = $setup.Path; Args = '/norestart'; Folder = $dir } }
    return [pscustomobject]@{ Kind = 'Interactive'; Path = $setup.Path; Args = ''; Folder = $dir }
}

# Driver version a device uses right now ('' if it has none; Windows' placeholder for software components counts as none).
function Get-DeviceDriverVersion {
    param([string]$PnpId)
    $drv = Get-DeviceDriver $PnpId
    if (-not $drv -or $drv.InfName -eq $script:PlaceholderInf) { return '' }
    return $drv.DriverVersion
}

# Does at least one device the driver was offered for still need it? A package installed a moment ago (the chipset
# software, say) can have brought the same or a newer one.
function Test-DriverStillNeeded {
    param([Parameter(Mandatory)]$Item)
    if (-not @($Item.Targets).Count) { return $true }
    foreach ($t in @($Item.Targets)) {
        $now = Get-DeviceDriverVersion $t.PnpId
        if (-not $now -or $now -eq $t.Version) { return $true }
        $dev = [pscustomobject]@{ PnpId = $t.PnpId; Category = $Item.Category; DriverVersion = $now; DriverDate = $null }
        if (Test-NewerDriver -Version $Item.Version -Device $dev) { return $true }
    }
    return $false
}

# Windows' error code of a device (0 = it works, 14 = after a restart), $null when it isn't there or can't be asked.
function Get-DeviceProblem {
    param([string]$PnpId)
    $d = Get-CimInstance Win32_PnPEntity -Filter ("PNPDeviceID='{0}'" -f ($PnpId -replace '\\', '\\' -replace "'", "\'")) -Property ConfigManagerErrorCode -ErrorAction SilentlyContinue | Select-Object -First 1
    return $(if ($d) { [int]$d.ConfigManagerErrorCode } else { $null })
}

# After an installer reported success: did every device the driver was offered for get it, and does it work? Windows keeps the
# current driver when it ranks it higher (made for the exact card, or newer). Returns @{ Status; Detail; Manual; Left } for the
# result: OK (all of them, or after a restart), Manual (some of them), Failed (none) or Skipped (nothing newer in the package).
# Left: the devices without it. Manual: steps for the checklist when Windows refused a driver the user asked for.
function Get-DriverInstallCheck {
    param([Parameter(Mandatory)]$Item, [switch]$RebootPending)
    Start-Sleep -Seconds 2
    $done = @(); $kept = @(); $left = @()
    foreach ($t in @($Item.Targets)) {
        $now = Get-DeviceDriverVersion $t.PnpId
        $problem = Get-DeviceProblem $t.PnpId
        if ($problem -eq 14) { $RebootPending = $true }
        $broken = $problem -in $script:NoDriverCodes
        $wanted = if ($t.Wanted) { [string]$t.Wanted } else { [string]$Item.Version }
        $was = if ($t.Version) { [string]$t.Version } else { 'no driver' }
        $row = [pscustomobject]@{ Name = $t.Name; PnpId = $t.PnpId; Now = $now; State = $t.State; Wanted = $wanted; Text = ''; Why = '' }
        $older = $now -and $t.Version -and $now -ne $wanted -and (Test-SameDriverLine $now $t.Version) -and (Compare-DriverVersion $now $t.Version) -lt 0
        if (-not $now) { $row.Text = "$($t.Name) still has no driver"; $row.Why = "Windows didn't install it"; $left += $row }
        elseif ($older) { $row.Text = "$($t.Name) went back from $was to $now"; $row.Why = "that isn't the $wanted of the package"; $left += $row }
        elseif ($now -ne $t.Version) {
            if ($broken) { $row.Text = "$($t.Name) has $now now but doesn't work (code $problem)"; $row.Why = 'the driver may be the wrong one for it'; $left += $row }
            else { $row.Text = "$($t.Name): $was -> $now"; $done += $row }
        }
        # The version it had before. Fine when the package holds nothing newer; else the change the user asked for did not happen.
        elseif ($t.State -eq 'Vendor' -and $wanted -and -not $broken -and (Test-SameDriverLine $wanted $now) -and (Compare-DriverVersion $wanted $now) -le 0) { $kept += $row }
        else { $row.Text = "$($t.Name) still has $now"; $row.Why = $(if ($broken) { "it doesn't work with it (code $problem)" } elseif ($t.State -eq 'Vendor') { 'Windows prefers the installed one' } else { 'Windows kept its driver' }); $left += $row }
    }
    $more = { param($List) if ($List.Count -gt 1) { " (+$($List.Count - 1) more)" } else { '' } }
    $names = { param($List) @($List | ForEach-Object Name | Select-Object -Unique) -join ', ' }
    if (-not $left) {
        if (-not $done) { return @{ Status = 'Skipped'; Detail = "nothing newer in the package - $($kept[0].Name) keeps $($kept[0].Now)$(& $more $kept)"; Left = @() } }
        return @{ Status = 'OK'; Detail = "$($done[0].Text)$(& $more $done)$(if ($kept) { "; unchanged: $(& $names $kept)" })$(if ($RebootPending) { '; restart the PC to finish' })"; Left = @() }
    }
    if ($RebootPending) { return @{ Status = 'OK'; Detail = "reboot required - until then $(@($left | ForEach-Object Text) -join ', ')$(if ($done) { "; already done: $(& $names $done)" })"; Left = @() } }
    $l = $left[0]
    $manual = ("$(@($left | ForEach-Object { "$($_.Text): $($_.Why)." }) -join "`n")`n`n" +
        "Windows has the driver ($($l.Wanted)) but doesn't use it for this device. To look at it yourself:`n" +
        "1. Open Device Manager and double-click $($l.Name).`n" +
        "2. Driver tab > Update Driver > Browse my computer for drivers > Let me pick from a list of available drivers.`n" +
        "3. Leave 'Show compatible hardware' ticked, pick the $($l.Wanted) entry and click Next.`n" +
        "If it isn't in that list, it isn't made for this device: take the driver from the support page of your motherboard or PC$(if ($script:DriverSupportUrl) { ": $script:DriverSupportUrl" })")
    if ($done) { return @{ Status = 'Manual'; Detail = "only $($done.Count) of $(@($Item.Targets).Count) devices have it: $($done[0].Text)$(& $more $done); $(@($left | ForEach-Object Text) -join ', ')"; Manual = $manual; Left = $left } }
    return @{ Status = 'Failed'; Detail = "the installer finished, but $($l.Text)$(& $more $left) - $($l.Why)"; Manual = $manual; Left = $left }
}

# Packages whose installation went well, by address: saved choices that name one again aren't a mistake then (Get-UnmatchedChoices).
function Get-InstalledPackages { return @(Get-Content -LiteralPath (Join-Path $script:WorkRoot 'Cache\installed-drivers.txt') -Encoding UTF8 -ErrorAction SilentlyContinue) }
function Add-InstalledPackage {
    param([Parameter(Mandatory)][string]$Url)
    if ((Get-InstalledPackages) -contains $Url) { return }
    try {
        [void][IO.Directory]::CreateDirectory((Join-Path $script:WorkRoot 'Cache'))
        Add-Content -LiteralPath (Join-Path $script:WorkRoot 'Cache\installed-drivers.txt') -Value $Url -Encoding UTF8 -ErrorAction Stop
    } catch { Write-Log "Couldn't note the installed package: $($_.Exception.Message)" 'Warn' }
}

function Install-DriverItem {
    param([Parameter(Mandatory)]$Item, [switch]$Silent)
    $name = "Driver: $($Item.Title)"
    if ($Item.Version -and $Item.Title -notmatch [regex]::Escape($Item.Version)) { $name += " $($Item.Version)" }
    Write-Log $name 'Step'
    $wasOnline = $Item.Category -in 'LAN', 'WLAN' -and -not $script:IsDryRun -and (Test-Internet)

    try {
        if (-not $script:IsDryRun -and -not (Test-DriverStillNeeded -Item $Item)) {
            Add-Result -Task $name -Status Skipped -Detail 'the driver before it already brought this version or a newer one'
            Add-InstalledPackage -Url $Item.Url
            return
        }
        if ($Item.Source -eq 'Desktop') {
            $file = $Item.Url
        } else {
            $fileName = Get-SafeFileName -Name ([IO.Path]::GetFileName(([Uri]$Item.Url).AbsolutePath))
            $file = Save-WebFile -Url $Item.Url -Destination (Join-Path $script:WorkRoot "Downloads\Drivers\$fileName") -Headers $Item.Headers
        }
        # Also when the package was downloaded before: a dry run unpacks nothing.
        if ($script:IsDryRun) {
            Write-Log "would install $file (category $($Item.Category), silent=$Silent)" 'Dry'
            Add-Result -Task $name -Status OK
            return
        }

        $plan = Get-DriverInstallPlan -File $file -Category $Item.Category -Silent:$Silent -PreferInf:($Item.Source -eq 'catalog')
        # Drivers without an installer are checked by Windows (it only takes signed ones), installers here.
        if ($plan.Kind -in 'Exe', 'Msi', 'Interactive') { Assert-FileSignedBy -Path $plan.Path -Signer $plan.Signer -Keep:($plan.Path -ne $file -or $Item.Source -eq 'Desktop') }
        $resultsBefore = $script:Results.Count
        switch ($plan.Kind) {
            'Inf' {
                $infs = @(Read-InfFolders -Folders $plan.Folders)
                $unlisted = @(if (@($Item.Targets).Count) { Get-UnlistedTargets -Infs $infs -Targets $Item.Targets })
                if ($unlisted.Count -and $unlisted.Count -eq @($Item.Targets).Count) {
                    $u = $unlisted[0]
                    Add-Result -Task $name -Status Failed -Detail "the package's .inf files don't list $($u.Name) ($(@($u.Ids)[0])) - not installed"
                    if ($Item.Category -eq 'WLAN' -and $Item.ChipVendor -eq 'Intel') {
                        Add-ManualStep -Title 'Install the Intel Wi-Fi driver from intel.com' -Task $name -Url $script:IntelWifiDownloadUrl -Note "the package found for it doesn't list $($u.Name)"
                    }
                } else {
                    $unasked = @(if (@($Item.Targets).Count -and $infs.Count -gt 1) { Get-UnaskedInfs -Infs $infs -Targets $Item.Targets -Devices @(Get-DeviceInventory) })
                    foreach ($u in $unasked) { Write-Log "Leaving out $([IO.Path]::GetFileName($u.Path)): it is only for $($u.Devices -join ', '), which this driver wasn't picked for." }
                    Write-Log "Installing the .inf files with pnputil: $($plan.Args)"
                    Install-InfFolders -Folders $plan.Folders -Name $name -Skip @($unasked | ForEach-Object Path)
                }
            }
            'Exe' {
                $code = Invoke-Program -FilePath $plan.Path -Arguments $plan.Args -TimeoutMinutes 20
                # An unknown exit code is not always a failure: if Programs and Features now shows this
                # version (or newer), the install worked.
                $prog = (Get-KnownInstaller -FileName ([IO.Path]::GetFileName($plan.Path))).Program
                $now = ''
                if ($null -ne $code -and $code -notin 0, 3010, 1641 -and $prog -and $Item.Version) { $now = Get-InstalledProgramVersion -NamePattern $prog }
                if ($now -and (ConvertTo-SortableVersion $now) -ge (ConvertTo-SortableVersion $Item.Version)) {
                    Write-Log "The installer returned exit code $code, but version $now is installed now - counted as done." 'Info'
                    Add-Result -Task $name -Status OK -Detail "version $now installed (installer exit code $code)"
                } else {
                    Complete-InstallerResult -Name $name -Code $code -Interactive:(-not $plan.Args)
                }
            }
            'Msi' {
                Complete-InstallerResult -Name $name -Code (Invoke-Program -FilePath "$env:windir\System32\msiexec.exe" -Arguments ('/i "{0}" {1}' -f $plan.Path, $plan.Args) -TimeoutMinutes 20)
            }
            'Interactive' {
                Write-Log "No silent install method known for $([IO.Path]::GetFileName($plan.Path)) - opening the installer, please click through it." 'Warn'
                Complete-InstallerResult -Name $name -Code (Invoke-Program -FilePath $plan.Path -TimeoutMinutes 30) -Interactive
            }
            'Choose' {
                Add-Result -Task $name -Status Manual -Detail "the package has several installers: $($plan.Args)"
                Add-ManualStep -Title "Start the right installer for $($Item.Title)" -Task $name -Url $plan.Folder -Note "the folder has $($plan.Args)"
            }
            default {
                Add-Result -Task $name -Status Failed -Detail $plan.Args
            }
        }
        $last = $script:Results.Count - 1
        if ($last -ge $resultsBefore -and $script:Results[$last].Status -eq 'OK' -and @($Item.Targets).Count) {
            Write-Log 'Checking which driver the device uses now...'
            $check = Get-DriverInstallCheck -Item $Item -RebootPending:($script:Results[$last].Detail -match 'reboot')
            $script:Results.RemoveAt($last)
            Add-Result -Task $name -Status $check.Status -Detail $check.Detail
            if ($check.Manual) { Add-ManualStep -Title "Pick the driver by hand: $($Item.Title)" -Task $name -Url 'devmgmt.msc' -Details $check.Manual }
            foreach ($x in $check.Left) { $script:DeviceNotes[$x.PnpId] = "installing $($Item.Title) $($Item.Version) didn't work" }
        }
        if ($script:Results[$last].Status -in 'OK', 'Skipped') { Add-InstalledPackage -Url $Item.Url }
        if ($script:Results[$last].Status -eq 'Failed') {
            if ($Item.Source -eq 'amd.com') { $script:Results[$last].Url = $script:AmdChipsetPage }
            foreach ($x in @($Item.Targets)) { $script:DeviceNotes[$x.PnpId] = "installing $($Item.Title) $($Item.Version) didn't work" }
        }
    } catch {
        Add-Result -Task $name -Status Failed -Detail $_.Exception.Message
        foreach ($x in @($Item.Targets)) { $script:DeviceNotes[$x.PnpId] = "installing $($Item.Title) $($Item.Version) didn't work" }
    }
    if ($wasOnline) { Wait-Internet }   # the next download needs it
}

# ---------------------------------------------------------------- devices that turn up afterwards

$script:DeviceNotes = @{}   # device path -> why it still has no driver, for the checklist

# Asks Windows to look for new devices and waits until it is done setting them up.
function Invoke-DeviceScan {
    [void](Invoke-Program -FilePath "$env:windir\System32\pnputil.exe" -Arguments '/scan-devices' -Hidden -TimeoutMinutes 5)
    $last = ''
    for ($i = 0; $i -lt 12; $i++) {
        Start-Sleep -Seconds 3
        $now = @(Get-PnpDevice -PresentOnly -ErrorAction SilentlyContinue | ForEach-Object { "$($_.InstanceId) $($_.Status)" } | Sort-Object) -join '|'
        if ($now -eq $last) { return }
        $last = $now
    }
}

# A driver can bring new devices along that need drivers of their own: Intel's ME driver adds two or three software
# components, an I2C driver the touchpad behind it. Scans and installs until nothing new turns up. -Known: devices from
# before that the window already listed (what to do with those was the user's choice, so a package that would change one of them
# too is left to the user).
function Install-NewDeviceDrivers {
    param([Parameter(Mandatory)]$Hw, [string[]]$Known = @(), [switch]$Silent)
    if ($script:IsDryRun) { Write-Log 'would scan for new devices and install their drivers too, until no new ones turn up' 'Dry'; return }
    $build = [int](($Hw.OsBuild -split '\.')[0])
    $seen = New-Object 'System.Collections.Generic.HashSet[string]' ([StringComparer]::OrdinalIgnoreCase)
    foreach ($k in $Known) { if ($k) { [void]$seen.Add($k) } }
    $script:CatalogSearches = 0
    $script:CatalogDown = ''; $script:CatalogFails = 0; $script:CatalogUnread = @{}   # it gets another chance
    $waited = $false
    for ($round = 1; $round -le 8; $round++) {
        Write-Log 'Scanning for new devices...' 'Step'
        Invoke-DeviceScan
        $all = @(Get-DeviceInventory)
        $new = @($all | Where-Object { -not $seen.Contains($_.PnpId) })
        foreach ($d in $new) { [void]$seen.Add($d.PnpId) }
        $new = @($new | Where-Object { Test-CatalogDevice $_ })
        if (-not $new) { Write-Log 'No new devices that need a driver.' 'Ok'; return }
        foreach ($d in $new) { Write-Log ('  [{0}] {1} - {2} ({3})' -f $d.Category, $d.Name, @(Get-DeviceSearchIds $d)[0], (Get-DeviceStateText $d)) }
        # A busy catalog is waited for once, for what is left of its break.
        for ($try = 1; $try -le 2; $try++) {
            $rest = if ($script:CatalogBusy) { [int][math]::Ceiling(200 - $script:CatalogBusy.Elapsed.TotalSeconds) } else { 0 }
            if ($rest -gt 0 -and -not $waited) {
                $waited = $true
                Write-Log "The Update Catalog asked for a break of a few minutes - asking again in $rest seconds..." 'Warn'
                Start-Sleep -Seconds $rest
                $rest = 0
            }
            if ($rest -le 0) { $script:CatalogBusy = $null }
            $look = Get-CatalogDriverItems -Devices $new -Build $build
            if (-not $script:CatalogBusy -or $waited) { break }
        }
        foreach ($d in $new) { $script:DeviceNotes.Remove($d.PnpId) }
        $why = if ($script:CatalogBusy) { 'the Update Catalog is busy' } else { "Update Catalog: $($look.Why)" }
        foreach ($d in $look.Unchecked) { $script:DeviceNotes[$d.PnpId] = "couldn't be looked up ($why)" }
        $pc = $Hw.PSObject.Copy()
        $pc.Devices = $all
        $found = @(Select-MatchingDrivers -Items $look.Items -Hw $pc -Only @($new | ForEach-Object PnpId))
        foreach ($it in $found | Where-Object { $_.AlsoChanges }) {
            foreach ($t in $it.Targets) { $script:DeviceNotes[$t.PnpId] = "a driver was found, but it would also change $($it.AlsoChanges -join ', '): start FoxOS Post-Install again and tick it on the Drivers tab if you want that" }
        }
        $todo = @($found | Where-Object Recommended | Sort-Object @{ e = { [array]::IndexOf($script:DriverCategoryOrder, $_.Category) } })
        if (-not $todo) { if (-not $look.Unchecked) { Write-Log 'Nothing to install for them.' }; continue }
        foreach ($it in $todo) { Install-DriverItem -Item $it -Silent:$Silent }
    }
}

# Checklist entry for the devices that still have no driver at the end: hardware IDs to search for and why. -Declined: device
# paths whose driver was in the list but not ticked - the user's choice, so they are only named in the log.
function Add-MissingDeviceStep {
    param([string[]]$Declined = @(), [string]$SupportUrl)
    $left = @(Get-DeviceInventory | Where-Object { $_.State -eq 'Missing' -and -not ($_.Category -eq 'Graphics' -and $_.Vendor -in 'NVIDIA', 'AMD') })
    if (-not $left) { return }
    $note = { param($d)
        if ($Declined -contains $d.PnpId) { "its driver wasn't ticked" }
        elseif ($script:DeviceNotes[$d.PnpId]) { $script:DeviceNotes[$d.PnpId] }
        elseif ($d.DriverVersion -and $d.DriverProvider -notmatch '^Microsoft') { "has driver $($d.DriverVersion) but doesn't work (code $($d.ErrorCode))$(if ($script:RebootNeeded) { ' - restart first' })" }
        else { 'no driver found' } }
    $row = { param($d) "$($d.Name) [$($d.Category)] $(@(@(Get-DeviceSearchIds $d) + @($d.Ids))[0]) - $(& $note $d)" }
    Write-Log "$($left.Count) device(s) without a working driver:" 'Warn'
    foreach ($d in $left) { Write-Log "  $(& $row $d)" 'Warn' }
    $left = @($left | Where-Object { $Declined -notcontains $_.PnpId })
    if (-not $left) { return }
    $retry = @($left | Where-Object { "$($script:DeviceNotes[$_.PnpId])" -like "couldn't be looked up*" })
    $me = @($left | Where-Object { $_.Category -eq 'ME' -and $retry -notcontains $_ })
    if ($me) { Add-ManualStep -Title 'Install the Intel Management Engine driver from intel.com' -Url $script:IntelMeDownloadUrl -Note "$(& $note $me[0]); the download is 1.2 GB" }
    $url = if ($SupportUrl) { $SupportUrl } else { "$script:CatalogBase/Search.aspx?q=" + [uri]::EscapeDataString("$(@(@(Get-DeviceSearchIds $left[0]) + @($left[0].Ids))[0])") }
    $more = if ($retry) { "`n`nFor those that couldn't be looked up, just start FoxOS Post-Install again in a few minutes." } else { '' }
    Add-ManualStep -Title "$($left.Count) device(s) still have no working driver" -Url $url -Note 'How lists their hardware IDs' -Details (
        (@($left | ForEach-Object { "- $(& $row $_)" }) -join "`n") + $more +
        "`n`nOtherwise look on your motherboard's or PC's support page, or search for an ID on $script:CatalogBase (click a result, then Download).")
}
