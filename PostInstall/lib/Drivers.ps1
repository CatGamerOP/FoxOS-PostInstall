# Driver catalog: latest AMD chipset from amd.com, board drivers from the motherboard vendor's
# support site (ASUS, ASRock, Gigabyte), kept only when their .inf files list a hardware ID of a
# device in this PC, recommendations based on each device's driver state, and installation.
# Windows PowerShell 5.1 compatible. Keep this file ASCII-only.

$script:DriversLibDir = $PSScriptRoot
$script:DriverCategoryOrder = @('Chipset', 'ME', 'SerialIO', 'HID', 'LAN', 'WLAN', 'Bluetooth', 'Audio', 'USB', 'Storage', 'Graphics', 'Utility', 'Other')

# Silent switches for installers we know. First match wins, so specific installers come before wrappers.
# Program: its name in Programs and Features. When the installer returns an unknown exit code, the
# installed version there decides (AMD Chipset Software's /S returned 2 after installing every driver).
$script:KnownInstallers = @(
    @{ Pattern = '^amd_chipset_software.*\.exe$';      Args = '/S';             Program = '^AMD Chipset Software$' }
    @{ Pattern = '^SetupChipset\.exe$';                Args = '-s -norestart';  Program = '^Intel\(R\) Chipset Device Software$' }
    @{ Pattern = '^SetupME\.exe$';                     Args = '-s' }            # no -norestart switch in this installer
    @{ Pattern = '^Setup_?SerialIO.*\.exe$';           Args = '-s' }
    @{ Pattern = '^WiFi-[\d.]+-Driver64.*\.exe$';      Args = '-q' }
    @{ Pattern = '^BT-[\d.]+-.*\.exe$';                Args = '-q' }
    @{ Pattern = '^AsusSetup\.exe$';                   Args = '-s' }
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
        Targets     = @()   # devices it is offered for (PnpId, Name, Version and State before, Switch), checked after installing
    }
}

# ---------------------------------------------------------------- sources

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
        if ($row -match '<td>(?<dt>\d{4}/\d{1,2}/\d{1,2})</td>') { $date = [datetime]::ParseExact($Matches.dt, 'yyyy/M/d', $null) }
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

$script:InfIdRx = New-Object Text.RegularExpressions.Regex (
    '(?i)(?<![\w\\])(?:(?:PCI|USB|HDAUDIO|ACPI|HID|BTHENUM|BTH|INTELAUDIO|SD|SDIO|UEFI|USB4|TBT|NVME|MEI)\\[^\s,;"%.]+|\*[A-Z]{3,4}[0-9A-F]{4}\b)'),
    ([Text.RegularExpressions.RegexOptions]::Compiled)
$script:MaxInfBytes = 4MB
$script:MaxInfFiles = 120
# Extension and software-component INFs only add to another driver; they don't drive the device.
$script:AddOnInfClassRx = '(?im)^\s*Class\s*=\s*"?(Extension|SoftwareComponent)\b|^\s*ClassGuid\s*=\s*\{?(e2f84ce7-8efa-411c-aa69-97454ca4cb57|5c4c3332-344d-483c-8739-259e934c9cc8)'
$script:HwIdCacheVersion = 2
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

function ConvertFrom-InfBytes {
    param([byte[]]$B)
    if ($B.Length -ge 2 -and $B[0] -eq 0xFF -and $B[1] -eq 0xFE) { return [Text.Encoding]::Unicode.GetString($B, 2, $B.Length - 2) }
    if ($B.Length -ge 2 -and $B[0] -eq 0xFE -and $B[1] -eq 0xFF) { return [Text.Encoding]::BigEndianUnicode.GetString($B, 2, $B.Length - 2) }
    if ($B.Length -ge 3 -and $B[0] -eq 0xEF -and $B[1] -eq 0xBB -and $B[2] -eq 0xBF) { return [Text.Encoding]::UTF8.GetString($B, 3, $B.Length - 3) }
    if ($B.Length -ge 4 -and $B[1] -eq 0 -and $B[3] -eq 0) { return [Text.Encoding]::Unicode.GetString($B) }
    return [Text.Encoding]::GetEncoding(1252).GetString($B)
}

# Downloads just the listed .inf files of a remote zip (neighbours are fetched together) and returns their text.
function Get-RemoteZipInfTexts {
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
            [pscustomobject]@{ Name = $e.Name; Text = (ConvertFrom-InfBytes $data) }
        }
    }
}

function Get-InfHardwareIds {
    param([string]$Text)
    $clean = [regex]::Replace($Text, ';[^\r\n]*', '')
    $set = New-Object 'System.Collections.Generic.HashSet[string]'
    foreach ($m in $script:InfIdRx.Matches($clean)) { [void]$set.Add((ConvertTo-MatchId $m.Value)) }
    return , @($set)
}

# Hardware IDs per .inf in a remote driver zip: @{ Infs = @( @{ Name; Ver; Ids } ); InfFiles }.
function Read-PackageHardwareIds {
    param([Parameter(Mandatory)][string]$Url, [hashtable]$Headers = @{})
    $zip = Read-RemoteZipInfList -Url $Url -Headers $Headers
    $infs = New-Object System.Collections.Generic.List[object]
    if ($zip.Infs.Count) {
        foreach ($t in (Get-RemoteZipInfTexts -Url $Url -Headers $Headers -Entries $zip.Infs -Total $zip.Total)) {
            if ($t.Text -match $script:AddOnInfClassRx) { continue }
            $ids = Get-InfHardwareIds $t.Text
            if (-not $ids.Count) { continue }
            $ver = if ($t.Text -match '(?im)^\s*DriverVer\s*=\s*[^,\r\n]*,\s*([\d.]+)') { $Matches[1] } else { '' }
            $infs.Add([pscustomobject]@{ Name = $t.Name; Ver = $ver; Ids = $ids })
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

# ---------------------------------------------------------------- Realtek Ethernet
# - realtek.com, for the 2.5G / 5G / 10G chips (RTL8125/8126/8127) on Windows 11: always the
#   "Win11 Auto Installation Program (NetAdapterCx) - Not Support Power Saving" package, the FoxOS choice. Each
#   download sits behind a captcha, so the script reads the public version list and, when the driver is needed,
#   opens the download page for the user and picks the file up from the Downloads folder.
# - the Microsoft Update Catalog for every other Realtek chip, Windows 10, or when realtek.com can't be read:
#   every Realtek network driver Microsoft distributes, searchable by hardware ID, as small INF-only .cab files.
# Realtek version numbers: NetAdapterCx 11.031.20 on the site = driver 1126.31.20.x for an RTL8126 (11 + the chip's
# last two digits); NDIS 10.80.20 = 10.80.20.x. The third number is the build: 20 = "Not Support Power Saving",
# 50 = with power saving. The fourth is the build date (1126.31.20.603 = June 3). The site doesn't show it, and
# its update date is the package's, not the driver's: the 11.031.20 package dated 2026/10/05 holds the June 3
# build (x.031.20.0603) for every chip. So only the first three numbers are compared.

$script:RealtekLanListUrl = 'https://www.realtek.com/Download/List?cate_id=584'
# Intel's Wi-Fi driver page (refuses scripts): the checklist link when the catalog package doesn't list a card.
$script:IntelWifiDownloadUrl = 'https://www.intel.com/content/www/us/en/download/19351/intel-wireless-wi-fi-drivers-for-windows-10-and-windows-11.html'

$script:CatalogBase = 'https://www.catalog.update.microsoft.com'
$script:Win11ReleaseBuilds = @{ '21H2' = 22000; 'Cobalt' = 22000; '22H2' = 22621; 'Nickel' = 22621; '23H2' = 22631; '24H2' = 26100; 'Germanium' = 26100; '25H2' = 26200 }

function Search-UpdateCatalog {
    param([Parameter(Mandatory)][string]$Query)
    $html = Get-WebText -Url ("$script:CatalogBase/Search.aspx?q=" + [uri]::EscapeDataString($Query))
    foreach ($m in [regex]::Matches($html, '(?s)<tr id="(?<id>[0-9a-f\-]{36})_R\d+".*?</tr>')) {
        $cells = @([regex]::Matches($m.Value, '(?s)<td[^>]*>(.*?)</td>') | ForEach-Object {
                [Net.WebUtility]::HtmlDecode((($_.Groups[1].Value -replace '<[^>]+>', ' ') -replace '\s+', ' ').Trim()) })
        if ($cells.Count -lt 7) { continue }
        $date = $null
        try { $date = [datetime]::Parse($cells[4], [Globalization.CultureInfo]::GetCultureInfo('en-US')) } catch {}
        [pscustomobject]@{
            Id = $m.Groups['id'].Value; Title = $cells[1]; Products = $cells[2]; Classification = $cells[3]
            Date = $date; Version = $cells[5]; Size = ($cells[6] -replace '\s+\d+$', '')
        }
    }
}

# Does a catalog entry's product list cover this Windows build?
function Test-CatalogProductFits {
    param([string]$Products, [int]$Build)
    if ($Build -lt 22000) { return $Products -match 'Windows 10' }
    foreach ($m in [regex]::Matches($Products, 'Windows 11 Client(?: S)?, version (\w+) and later')) {
        $need = $script:Win11ReleaseBuilds[$m.Groups[1].Value]
        if ($need -and $Build -ge $need) { return $true }
    }
    return $false
}

function Get-CatalogDownloadUrl {
    param([Parameter(Mandatory)][string]$UpdateId)
    $body = 'updateIDs=' + [uri]::EscapeDataString(('[{{"size":0,"languages":"","uidInfo":"{0}","updateID":"{0}"}}]' -f $UpdateId))
    $r = Invoke-WebRequest -Uri "$script:CatalogBase/DownloadDialog.aspx" -Method Post -Body $body -ContentType 'application/x-www-form-urlencoded' `
        -UserAgent $script:UA -UseBasicParsing -TimeoutSec 30
    $m = [regex]::Match($r.Content, "downloadInformation\[0\]\.files\[0\]\.url\s*=\s*'([^']+)'")
    if (-not $m.Success) { throw 'the catalog returned no download link' }
    return $m.Groups[1].Value
}

# Hardware IDs a catalog entry is published for (its details page), upper case. Microsoft publishes an entry for
# a few card models (SUBSYS) only; the package's .inf files can list more. Empty when the page lists none.
function Get-CatalogHardwareIds {
    param([Parameter(Mandatory)][string]$UpdateId)
    $html = Get-WebText -Url "$script:CatalogBase/ScopedViewInline.aspx?updateid=$UpdateId"
    # One <div> per ID, up to the "Supported Update IDs" box.
    $m = [regex]::Match($html, '(?s)id="driverhwIDs"[^>]*>(.*?)(?:id="ScopedViewHandler_labelSupportedUpdateIDs"|id="driverupdateIDs"|$)')
    if (-not $m.Success) { return @() }
    $text = [Net.WebUtility]::HtmlDecode($m.Groups[1].Value)
    return @([regex]::Matches($text, '(?i)\b[a-z0-9]+\\[^<\s"]+') | ForEach-Object { ConvertTo-MatchId $_.Value } | Select-Object -Unique)
}

# 'NDIS' or 'NetAdapterCx' for a Windows driver version, '' when unknown.
function Get-RealtekDriverLine {
    param([string]$Version)
    $major = ($Version -split '\.')[0]
    if ($major -eq '10') { return 'NDIS' }
    if ($major -match '^11\d\d$') { return 'NetAdapterCx' }
    return ''
}

# Build variant of a Realtek driver version: '20' (no power saving), '50' (power saving) or '' (older dated builds).
function Get-RealtekVariant {
    param([string]$Version)
    $p = $Version -split '\.'
    if ($p.Count -ge 3 -and $p[2] -in '20', '50') { return $p[2] }
    return ''
}

# Chips that get Realtek's NetAdapterCx "Not Support Power Saving" driver from realtek.com.
function Test-RealtekSiteChip {
    param([string]$Dev, [int]$Build)
    return ($Build -ge 22000 -and $Dev -match '^DEV_812[5-7]$')
}

# Windows rows of Realtek's Ethernet download page: description, version, date, size and download id.
function Get-RealtekLanSiteRows {
    $html = Get-WebText -Url $script:RealtekLanListUrl
    $start = $html.IndexOf('>Windows</h2>')
    if ($start -lt 0) { throw "the Realtek page has no Windows section" }
    $end = $html.IndexOf('</table>', $start)
    $table = $html.Substring($start, $(if ($end -gt $start) { $end - $start } else { $html.Length - $start }))
    foreach ($m in [regex]::Matches($table, '(?s)<tr>(.*?)</tr>')) {
        $id = [regex]::Match($m.Groups[1].Value, 'mode=first&amp;type=direct&amp;downloadid=(\d+)')
        if (-not $id.Success) { continue }
        $cells = @([regex]::Matches($m.Groups[1].Value, '(?s)<td[^>]*>(.*?)</td>') | ForEach-Object {
                [Net.WebUtility]::HtmlDecode((($_.Groups[1].Value -replace '<[^>]+>', ' ') -replace '\s+', ' ').Trim()) })
        if ($cells.Count -lt 5) { continue }
        $date = $null
        try { $date = [datetime]::ParseExact($cells[3], 'yyyy/MM/dd', [Globalization.CultureInfo]::InvariantCulture) } catch {}
        [pscustomobject]@{ Id = $id.Groups[1].Value; Description = $cells[1]; Version = $cells[2]; Date = $date; Size = $cells[4] }
    }
}

# realtek.com's NetAdapterCx "Not Support Power Saving" driver for each RTL8125/8126/8127 chip (Windows 11).
function Get-RealtekLanSiteItems {
    param([Parameter(Mandatory)]$Hw)
    $build = [int](($Hw.OsBuild -split '\.')[0])
    $chips = @($Hw.Devices | Where-Object { $_.Category -eq 'LAN' -and $_.PnpId -match '^PCI\\VEN_10EC&DEV_[0-9A-F]{4}' })
    $groups = @($chips | Group-Object { ([regex]::Match($_.PnpId, 'DEV_[0-9A-F]{4}')).Value } | Where-Object { Test-RealtekSiteChip -Dev $_.Name -Build $build })
    if (-not $groups) { return }
    Write-Log 'Reading the Realtek Ethernet driver list on realtek.com...' 'Step'
    try { $rows = @(Get-RealtekLanSiteRows) }
    catch { Write-Log "Couldn't read realtek.com: $($_.Exception.Message) - using the Windows Update catalog instead." 'Warn'; return }
    $row = $rows | Where-Object { $_.Description -match 'NetAdapterCx' -and $_.Description -match 'Not Support Power Saving' -and $_.Description -notmatch 'DASH' } |
        Select-Object -First 1
    if (-not $row) { Write-Log 'realtek.com lists no NetAdapterCx "Not Support Power Saving" driver - using the Windows Update catalog instead.' 'Warn'; return }
    $p = $row.Version -split '\.'
    if ($p.Count -lt 3) { Write-Log "Unexpected Realtek version number '$($row.Version)'." 'Warn'; return }
    foreach ($g in $groups) {
        $winVer = '{0}{1}.{2}.{3}' -f $p[0], $g.Name.Substring($g.Name.Length - 2), [int]$p[1], $p[2]
        $it = New-DriverItem -Title 'Realtek Ethernet driver (NetAdapterCx, Not Support Power Saving, realtek.com)' -Version $winVer -Date $row.Date `
            -Url "https://www.realtek.com/Download/ToDownload?mode=first&type=direct&downloadid=$($row.Id)" -Source 'realtek.com' -Category 'LAN' -Size $row.Size
        $it.ChipVendor = 'Realtek'
        $it.HardwareIds = @("PCI\VEN_10EC&$($g.Name)")
        Write-Log ("realtek.com: {0} {1} = driver {2} for {3}" -f $row.Description, $row.Version, $winVer, $g.Name)
        $it
    }
}

# Newest catalog driver for each Realtek Ethernet chip realtek.com doesn't cover (-SkipHwIds). When a Realtek driver
# is installed, stays on its driver line (NDIS 10.x or NetAdapterCx 11xx) and build; a chip without one gets the newest.
function Get-RealtekLanCatalogItems {
    param([Parameter(Mandatory)]$Hw, [string[]]$SkipHwIds = @())
    $build = [int](($Hw.OsBuild -split '\.')[0])
    $chips = @($Hw.Devices | Where-Object { $_.Category -eq 'LAN' -and $_.PnpId -match '^PCI\\VEN_10EC&DEV_[0-9A-F]{4}' })
    foreach ($g in ($chips | Group-Object { ([regex]::Match($_.PnpId, 'DEV_[0-9A-F]{4}')).Value })) {
        $hwid = "PCI\VEN_10EC&$($g.Name)"
        if ($SkipHwIds -contains $hwid) { continue }
        Write-Log "Looking up Realtek Ethernet drivers for $hwid in the Windows Update catalog..." 'Step'
        try {
            $rows = @(Search-UpdateCatalog -Query "VEN_10EC&$($g.Name)" |
                Where-Object { $_.Title -match 'Realtek' -and $_.Classification -match 'Network' -and (Test-CatalogProductFits -Products $_.Products -Build $build) })
        } catch { Write-Log "Windows Update catalog search failed: $($_.Exception.Message)" 'Warn'; continue }
        if (-not $rows) { Write-Log "The catalog has no Realtek driver for $hwid on this Windows version." 'Warn'; continue }
        $dev = $g.Group | Where-Object State -eq 'Vendor' | Select-Object -First 1
        if ($dev -and $dev.DriverVersion) {
            $line = ($dev.DriverVersion -split '\.')[0]
            $rows = @($rows | Where-Object { ($_.Version -split '\.')[0] -eq $line })
            if (-not $rows) { Write-Log "The catalog has no driver on the installed Realtek driver line ($line.x) for $hwid." 'Warn'; continue }
            # Keep the power-saving variant: a "no power saving" (x.x.20) driver isn't replaced by a x.x.50 one.
            $variant = Get-RealtekVariant $dev.DriverVersion
            if ($variant) {
                $rows = @($rows | Where-Object { -not (Get-RealtekVariant $_.Version) -or (Get-RealtekVariant $_.Version) -eq $variant })
                if (-not $rows) { Write-Log "The catalog has no $line.x.$variant driver for $hwid." 'Info'; continue }
            }
        }
        $best = $rows | Sort-Object @{ e = { ConvertTo-SortableVersion $_.Version }; Descending = $true }, @{ e = { $_.Date }; Descending = $true } | Select-Object -First 1
        try { $url = Get-CatalogDownloadUrl -UpdateId $best.Id }
        catch { Write-Log "Couldn't get the catalog download link for Realtek $($best.Version): $($_.Exception.Message)" 'Warn'; continue }
        $line = if ($best.Version -match '^10\.') { 'NDIS' } else { 'NetAdapterCx' }
        $it = New-DriverItem -Title "Realtek Ethernet driver ($line, Windows Update catalog)" -Version $best.Version -Date $best.Date -Url $url `
            -Source 'catalog' -Category 'LAN' -Size $best.Size
        $it.ChipVendor = 'Realtek'
        $it.HardwareIds = @($hwid)
        $it
    }
}

# Newest Windows Update catalog driver for each Intel Wi-Fi chip (intel.com refuses scripts). A search shows at
# most 25 rows and the plain chip search can miss the newest driver, so the chip is searched with and without
# the Windows version. The search is fuzzy (an AX210 search also returns BE200 entries), so an entry is taken
# only when its details page lists the chip. Microsoft publishes the Windows 11 entries for one or two card
# models (SUBSYS) each, but the package is Intel's whole driver, whose .inf files list every card of the chip:
# it is offered for the chip, and Install-DriverItem checks that the .inf files list the card before installing.
function Get-IntelWifiCatalogItems {
    param([Parameter(Mandatory)]$Hw)
    $build = [int](($Hw.OsBuild -split '\.')[0])
    $win = if ($build -ge 22000) { 'Windows 11' } else { 'Windows 10' }
    $chips = @($Hw.Devices | Where-Object { $_.Category -eq 'WLAN' -and $_.PnpId -match '^PCI\\VEN_8086&DEV_[0-9A-F]{4}' })
    $byUrl = [ordered]@{}
    foreach ($g in ($chips | Group-Object { ([regex]::Match($_.PnpId, 'DEV_[0-9A-F]{4}')).Value })) {
        $chip = "PCI\VEN_8086&$($g.Name)"
        Write-Log "Looking up Intel Wi-Fi drivers for $chip in the Windows Update catalog..." 'Step'
        $seen = @{}
        $rows = @(foreach ($q in "VEN_8086&$($g.Name) $win", "VEN_8086&$($g.Name)") {
                try { $found = @(Search-UpdateCatalog -Query $q) }
                catch { Write-Log "Windows Update catalog search failed: $($_.Exception.Message)" 'Warn'; continue }
                foreach ($r in $found) { if (-not $seen.ContainsKey($r.Id)) { $seen[$r.Id] = $true; $r } }
            })
        # Older entries are titled "Intel - net - 18.33.17.1" with no version in the version column.
        foreach ($r in $rows) { if ($r.Version -notmatch '^\d+(\.\d+)+$' -and $r.Title -match '\d+(\.\d+){2,}') { $r.Version = $Matches[0] } }
        $rows = @($rows | Where-Object { $_.Title -match 'Intel' -and $_.Classification -match 'Network' -and $_.Version -match '^\d' -and
                (Test-CatalogProductFits -Products $_.Products -Build $build) } |
            Sort-Object @{ e = { ConvertTo-SortableVersion $_.Version }; Descending = $true }, @{ e = { $_.Date }; Descending = $true } |
            Select-Object -First 10)
        if (-not $rows) { Write-Log "The catalog has no Intel Wi-Fi driver for $chip on this Windows version." 'Warn'; continue }

        $best = $null; $readable = $false; $errors = 0
        foreach ($r in $rows) {
            try { $ids = @(Get-CatalogHardwareIds -UpdateId $r.Id) }
            catch {
                Write-Log "Couldn't read the catalog details of $($r.Title): $($_.Exception.Message)" 'Warn'
                $errors++
                if ($errors -ge 2) { break }   # the details pages are down: don't wait for each
                continue
            }
            if (-not $ids.Count) { continue }
            $readable = $true
            if (@($ids | Where-Object { $_ -eq $chip -or $_.StartsWith("$chip&") }).Count) { $best = $r; break }
        }
        if (-not $best -and -not $readable) {
            Write-Log "Couldn't read which devices the catalog entries are for - taking the newest found for $chip." 'Warn'
            $best = $rows[0]
        }
        if (-not $best) { Write-Log "None of the newest catalog entries found for $chip is for that chip." 'Warn'; continue }
        try { $url = Get-CatalogDownloadUrl -UpdateId $best.Id }
        catch { Write-Log "Couldn't get the catalog download link for Intel Wi-Fi $($best.Version): $($_.Exception.Message)" 'Warn'; continue }
        Write-Log ("Windows Update catalog: Intel Wi-Fi driver {0} ({1}) for {2}" -f $best.Version, $(if ($best.Date) { $best.Date.ToString('yyyy-MM-dd') } else { 'no date' }), $chip)
        # Two Wi-Fi chips with the same package: one item (the driver list is keyed by download link).
        if ($byUrl.Contains($url)) { $byUrl[$url].HardwareIds = @($byUrl[$url].HardwareIds) + $chip; continue }
        $it = New-DriverItem -Title 'Intel Wi-Fi driver (Windows Update catalog)' -Version $best.Version -Date $best.Date -Url $url `
            -Source 'catalog' -Category 'WLAN' -Size $best.Size
        $it.ChipVendor = 'Intel'
        $it.HardwareIds = @($chip)
        $byUrl[$url] = $it
    }
    $byUrl.Values
}

# ---------------------------------------------------------------- installed versions

function Compare-DriverVersion {
    param([string]$A, [string]$B)
    return [string]::CompareOrdinal((ConvertTo-SortableVersion $A), (ConvertTo-SortableVersion $B))
}

# Version numbers of two different driver lines of one chip (Realtek NDIS 10.x vs NetAdapterCx 1126.x)
# say nothing about which is newer.
function Test-SameDriverLine {
    param([string]$A, [string]$B)
    $ma = [regex]::Match([string]$A, '\d+'); $mb = [regex]::Match([string]$B, '\d+')
    if (-not $ma.Success -or -not $mb.Success) { return $true }
    $a = [double]$ma.Value; $b = [double]$mb.Value
    if ($a -le 0 -or $b -le 0) { return $true }
    return ([math]::Max($a, $b) / [math]::Min($a, $b)) -lt 4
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
        'Generic' { return 'Windows generic' }
        default   { return $Device.DriverVersion }
    }
}

# Should this device be offered this driver? Returns $null (no) or @{ Tick; Text }.
# Offered: device has no driver; device has Windows' generic driver (network, Wi-Fi, Bluetooth, Serial IO,
# HID; audio unticked); device has the vendor's driver and this one is a newer version of the same line.
# A version we can't compare (installer package matched by chip maker) is never offered over a vendor driver.
function Get-DriverOffer {
    param($Cand)
    $d = $Cand.Device
    $cat = $Cand.Item.Category
    switch ($d.State) {
        'Missing' { return @{ Tick = ($cat -ne 'Graphics'); Text = 'no driver' } }
        'Generic' {
            if ($cat -in 'LAN', 'WLAN', 'Bluetooth', 'SerialIO', 'HID') { return @{ Tick = $true; Text = "Windows' generic driver" } }
            if ($cat -eq 'Audio') { return @{ Tick = $false; Text = "Windows' generic driver" } }
            return $null
        }
        default {
            if (-not $Cand.Exact -or -not $Cand.Ver -or -not $d.DriverVersion) { return $null }
            # realtek.com's NetAdapterCx "Not Support Power Saving" driver replaces an NDIS driver or a power-saving build.
            if ($Cand.Item.Source -eq 'realtek.com' -and ((Get-RealtekDriverLine $d.DriverVersion) -ne 'NetAdapterCx' -or (Get-RealtekVariant $d.DriverVersion) -eq '50')) {
                return @{ Tick = $true; Switch = $true; Text = "switch $($d.DriverVersion) -> $($Cand.Ver) (NetAdapterCx, Not Support Power Saving)" }
            }
            if (-not (Test-SameDriverLine $Cand.Ver $d.DriverVersion)) { return $null }
            if ((Compare-DriverVersion $Cand.Ver $d.DriverVersion) -le 0) { return $null }
            return @{ Tick = ($cat -ne 'Graphics'); Text = "update $($d.DriverVersion) -> $($Cand.Ver)" }
        }
    }
}

# ---------------------------------------------------------------- catalog + matching

function Get-DriverCatalog {
    param([Parameter(Mandatory)]$Hw, [switch]$Offline)
    $items = New-Object System.Collections.Generic.List[object]
    $status = [pscustomobject]@{ Ok = $false; Message = ''; SupportUrl = ''; Uncovered = @(); UpToDate = @() }
    $listed = 0

    if (-not $Offline -and $Hw.CpuVendor -eq 'AMD') {
        try { $items.Add((Get-AmdChipsetDriver)); Write-Log 'Found latest AMD chipset driver on amd.com' 'Ok' }
        catch { Write-Log "amd.com chipset lookup failed: $($_.Exception.Message)" 'Warn' }
    }

    if ($Offline) {
        $status.Message = 'No internet connection - driver lists could not be downloaded.'
    } elseif ($Hw.IsLaptop -or $Hw.BoardVendor -notin 'ASUS', 'ASRock', 'Gigabyte', 'MSI') {
        $status.Message = "Automatic board driver lookup supports ASUS, ASRock, Gigabyte and MSI desktop boards. Use the manufacturer's support page for this PC."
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

    foreach ($l in @(Get-LocalDriverItems -Hw $Hw)) { if ($l) { $items.Add($l) } }
    if (-not $Offline) {
        $rtSite = @(Get-RealtekLanSiteItems -Hw $Hw | Where-Object { $_ })
        foreach ($c in $rtSite) { $items.Add($c) }
        $rtSkip = @($rtSite | ForEach-Object { $_.HardwareIds })
        foreach ($c in @(Get-RealtekLanCatalogItems -Hw $Hw -SkipHwIds $rtSkip)) { if ($c) { $items.Add($c) } }
        # Next to the Desktop's Intel Wi-Fi package, if there is one: the newer driver wins per card.
        foreach ($c in @(Get-IntelWifiCatalogItems -Hw $Hw)) { if ($c) { $items.Add($c) } }
    }

    $matched = @(Select-MatchingDrivers -Items $items -Hw $Hw -Status $status)
    if ($status.Ok) {
        $fromSite = @($matched | Where-Object { $_.Source -notin 'amd.com', 'Desktop', 'catalog', 'realtek.com' })
        $byChip = @($fromSite | Where-Object Match -eq 'chip maker').Count
        $status.Message = "{0} drivers on the {1} site for {2}; {3} of them fit this PC and are newer than what is installed{4}." -f $listed, $Hw.BoardVendor, $Hw.BoardProduct, $fromSite.Count,
            $(if ($byChip) { " ($byChip matched by chip maker: the package lists no hardware IDs or couldn't be read)" } else { '' })
    } elseif (-not $status.Message) {
        $status.Message = 'Drivers from amd.com, realtek.com, the Windows Update catalog and the Desktop folder only.'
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
# - Chipset: one package (amd.com's for AMD CPUs, the board vendor's INF for Intel), unless the installed
#   chipset software (Programs and Features) is the same version or newer.
# - Intel ME: when the ME controller exists, unless Intel's driver on it is the same version or newer.
# - Everything else is matched to devices by hardware ID: the package's .inf files, or the IDs the
#   Windows Update catalog lists the driver for. Packages with only an installer inside fall back to
#   chip maker + device type. Each device keeps its newest matching driver; Get-DriverOffer decides
#   whether it is offered (see there).
function Select-MatchingDrivers {
    param($Items, [Parameter(Mandatory)]$Hw, $Status)
    $out = New-Object System.Collections.Generic.List[object]
    $upToDate = New-Object System.Collections.Generic.List[string]
    $devices = @($Hw.Devices)
    $stateOrder = @{ Missing = 0; Generic = 1; Vendor = 2 }

    $chip = @($Items | Where-Object Category -eq 'Chipset')
    $chipPick = if ($Hw.CpuVendor -eq 'AMD') { Select-NewestDriver ($chip | Where-Object { $_.Source -eq 'amd.com' -or $_.Title -match 'AMD' }) }
                else { Select-NewestDriver ($chip | Where-Object { $_.Title -notmatch 'AMD' }) }
    if ($chipPick) {
        $have = Get-InstalledProgramVersion $(if ($Hw.CpuVendor -eq 'AMD') { '^AMD Chipset Software$' } else { '^Intel\(R\) Chipset Device Software$' })
        $chipPick.Match = 'platform'
        $chipPick.Installed = if ($have) { $have } else { 'none' }
        if ($have -and (Compare-DriverVersion $chipPick.Version $have) -le 0) {
            $upToDate.Add("chipset software $have")
        } else {
            $chipPick.Recommended = $true
            $chipPick.Reason = if ($have) { "$($Hw.CpuVendor) chipset software - update $have -> $($chipPick.Version)" } else { "$($Hw.CpuVendor) chipset software - not installed" }
            $out.Add($chipPick)
        }
    }

    $meDevs = @($devices | Where-Object Category -eq 'ME' | Sort-Object @{ e = { $stateOrder[$_.State] } })
    $mePick = $null
    if ($Hw.CpuVendor -eq 'Intel' -and $meDevs) {
        $mePick = Select-NewestDriver ($Items | Where-Object Category -eq 'ME')
        if ($mePick) {
            $me = $meDevs[0]
            $mePick.Match = 'ME controller'
            $mePick.Devices = @($meDevs | ForEach-Object Name)
            $mePick.Targets = @([pscustomobject]@{ PnpId = $me.PnpId; Name = $me.Name; Version = $me.DriverVersion; State = $me.State; Switch = $false })
            $mePick.Installed = Get-InstalledText $me
            $offer = Get-DriverOffer ([pscustomobject]@{ Item = $mePick; Device = $me; Exact = $true; Ver = $mePick.Version })
            if ($offer) {
                $mePick.Recommended = $true
                $mePick.Reason = "$($me.Name) - $($offer.Text)"
                $out.Add($mePick)
            } else {
                $upToDate.Add("$($me.Name) $($me.DriverVersion)")
            }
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

    $rest = @($Items | Where-Object { $_.Category -notin 'Chipset', 'ME' })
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

    # Best package per device: exact match first, then the newest driver version, then the newest release.
    $byItem = @{}
    foreach ($g in ($cands | Group-Object { $_.Device.PnpId })) {
        $best = $g.Group | Sort-Object @{ e = { $_.Rank }; Descending = $true },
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
                if ($o) { [pscustomobject]@{ Hit = $h; Tick = $o.Tick; Text = $o.Text; Switch = [bool]$o.Switch } }
            })
        if (-not $offers) {
            $d = ($hits | Sort-Object @{ e = { $stateOrder[$_.Device.State] } } | Select-Object -First 1).Device
            $upToDate.Add(('{0} {1}' -f $d.Name, $(if ($d.DriverVersion) { $d.DriverVersion } else { $d.State })))
            continue
        }
        foreach ($o in $offers) { [void]$covered.Add($o.Hit.Device.PnpId) }
        $offers = @($offers | Sort-Object @{ e = { $_.Tick }; Descending = $true }, @{ e = { $stateOrder[$_.Hit.Device.State] } },
            @{ e = { if ($_.Hit.Device.PnpId -match '^(PCI|USB|HDAUDIO|ACPI)\\') { 0 } else { 1 } } })
        $main = $offers[0]
        $it.Devices = @($offers | ForEach-Object { $_.Hit.Device.Name } | Select-Object -Unique)
        $it.Targets = @($offers | ForEach-Object { [pscustomobject]@{ PnpId = $_.Hit.Device.PnpId; Name = $_.Hit.Device.Name; Version = $_.Hit.Device.DriverVersion; State = $_.Hit.Device.State; Switch = $_.Switch; Ids = @($_.Hit.Device.Ids) } })
        $more = if ($it.Devices.Count -gt 1) { " (+$($it.Devices.Count - 1) more)" } else { '' }
        $it.Reason = "$($main.Hit.Device.Name)$more - $($main.Text)"
        $it.Installed = Get-InstalledText $main.Hit.Device
        if ($main.Hit.Exact -and $main.Hit.Ver -and $main.Hit.Ver -ne $it.Version) { $it.Version = $main.Hit.Ver }   # show the driver's own version
        $it.Recommended = [bool]$main.Tick
        $out.Add($it)
    }

    # Devices without a driver that nothing in the list fits (the chipset and ME packages cover their own).
    if ($Status) {
        $Status.Uncovered = @($devices | Where-Object {
                $_.State -eq 'Missing' -and -not $covered.Contains($_.PnpId) -and
                -not ($_.Category -eq 'Chipset' -and $chipPick) -and -not ($_.Category -eq 'ME' -and $mePick)
            } | ForEach-Object Name | Select-Object -Unique)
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

# Self-extracting installers (realtek.com's Install_PCIE_Win11_*.exe is a 7-Zip archive around Setup.exe and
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
# package has one per version (realtek.com: WIN11\64, not WIN11\WinPE). Returns full folder paths.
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

function Find-KnownInstaller {
    param([Parameter(Mandatory)][string]$Folder)
    $exes = @(Get-ChildItem -LiteralPath $Folder -Recurse -File -Include *.exe -ErrorAction SilentlyContinue)
    foreach ($k in $script:KnownInstallers) {
        $hit = $exes | Where-Object { $_.Name -match $k.Pattern } | Sort-Object { $_.FullName.Length } | Select-Object -First 1
        if ($hit) { return [pscustomobject]@{ Path = $hit.FullName; Args = $k.Args } }
    }
    return $null
}

function Get-KnownInstallerArgs {
    param([string]$FileName)
    foreach ($k in $script:KnownInstallers) { if ($FileName -match $k.Pattern) { return $k.Args } }
    return $null
}

function Get-KnownInstallerProgram {
    param([string]$FileName)
    foreach ($k in $script:KnownInstallers) { if ($FileName -match $k.Pattern) { return $k.Program } }
    return $null
}

# pnputil /add-driver /install for the .inf files of each folder (Select-DriverInfFolders), one result.
function Install-InfFolders {
    param([Parameter(Mandatory)][string[]]$Folders, [Parameter(Mandatory)][string]$Name)
    $codes = @(foreach ($f in $Folders) {
            Invoke-Program -FilePath "$env:windir\System32\pnputil.exe" -Arguments ('/add-driver "{0}\*.inf" /install' -f $f) -Hidden -TimeoutMinutes 15
        })
    # $null = pnputil still running after the timeout.
    $bad = @($codes | Where-Object { $null -eq $_ -or $_ -notin 0, 3010, 259 })
    $what = if (-not $bad.Count) { '' } elseif ($null -eq $bad[0]) { 'pnputil still running after 15 min' } else { "pnputil exit code $($bad[0])" }
    $note = if ($bad.Count -and $bad.Count -lt $codes.Count) { "; $what for $($bad.Count) of $($codes.Count) folders" } else { '' }
    if ($bad.Count -eq $codes.Count) { Add-Result -Task $Name -Status Failed -Detail $what }
    elseif ($codes -contains 3010) { $script:RebootNeeded = $true; Add-Result -Task $Name -Status OK -Detail "installed, reboot required$note" }
    elseif ($codes -contains 0) { Add-Result -Task $Name -Status OK -Detail "installed with pnputil$note" }
    else { Add-Result -Task $Name -Status OK -Detail "added to driver store (no device needed an update)$note" }
}

# The devices in -Targets that no .inf file in -Folders lists (by any of their hardware IDs). Catalog packages
# are offered by chip, but an .inf lists card models (SUBSYS); pnputil would only add it to the driver store.
function Get-UnlistedTargets {
    param([Parameter(Mandatory)][string[]]$Folders, $Targets)
    $listed = New-Object 'System.Collections.Generic.HashSet[string]'
    foreach ($inf in @($Folders | ForEach-Object { Get-ChildItem -LiteralPath $_ -File -Filter *.inf -ErrorAction SilentlyContinue })) {
        $text = ConvertFrom-InfBytes ([IO.File]::ReadAllBytes($inf.FullName))
        if ($text -match $script:AddOnInfClassRx) { continue }
        foreach ($id in (Get-InfHardwareIds $text)) { [void]$listed.Add($id) }
    }
    # Targets without IDs can't be checked: counted as listed.
    return @(@($Targets) | Where-Object {
            $ids = @($_.Ids | Where-Object { $_ })
            $ids.Count -and -not @($ids | Where-Object { $listed.Contains((ConvertTo-MatchId $_)) }).Count
        })
}

function Complete-InstallerResult {
    param([string]$Name, $Code, [switch]$Interactive)
    if ($null -eq $Code) { Add-Result -Task $Name -Status Manual -Detail 'installer still running - finish it manually'; return }
    switch ($Code) {
        0       { Add-Result -Task $Name -Status OK -Detail $(if ($Interactive) { 'installer finished' } else { '' }) }
        { $_ -in 3010, 1641 } { $script:RebootNeeded = $true; Add-Result -Task $Name -Status OK -Detail 'reboot required' }
        default { Add-Result -Task $Name -Status Failed -Detail "installer exit code $Code" }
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
# Returns Kind = Exe | Msi | Inf | Interactive | None, plus Path/Args (Exe, Msi, Interactive) or Folders (Inf).
function Get-DriverInstallPlan {
    param([Parameter(Mandatory)][string]$File, [string]$Category, [switch]$Silent)
    $ext = [IO.Path]::GetExtension($File).ToLowerInvariant()
    switch ($ext) {
        '.exe' {
            $a = Get-KnownInstallerArgs -FileName ([IO.Path]::GetFileName($File))
            if ($a) { return [pscustomobject]@{ Kind = 'Exe'; Path = $File; Args = $(if ($Silent) { $a } else { '' }); Folder = '' } }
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
    # A zip with only a self-extracting installer inside (realtek.com): unpack that too.
    if (-not $folders -and -not $known -and $script:PreferInfCategories -contains $Category) {
        $exes = @(Get-ChildItem -LiteralPath $dir -Recurse -File -Filter *.exe -ErrorAction SilentlyContinue | Sort-Object Length -Descending | Select-Object -First 3)
        foreach ($e in $exes) {
            $sub = Expand-SelfExtractingExe -Exe $e.FullName -Destination (Join-Path $e.DirectoryName ($e.BaseName + '_unpacked'))
            if ($sub) { $folders = @(Select-DriverInfFolders -Root $sub); if ($folders) { $dir = $sub; break } }
        }
    }

    if ($folders -and ($script:PreferInfCategories -contains $Category -or -not $known)) {
        return (New-InfPlan -Root $dir -Folders $folders)
    }
    if ($known) {
        return [pscustomobject]@{ Kind = 'Exe'; Path = $known.Path; Args = $(if ($Silent) { $known.Args } else { '' }); Folder = $dir }
    }
    $setup = Get-ChildItem -LiteralPath $dir -Recurse -File -Include 'Setup*.exe', 'Install*.exe', '*.msi' -ErrorAction SilentlyContinue |
        Sort-Object { $_.FullName.Length } | Select-Object -First 1
    if ($setup -and $setup.Extension -eq '.msi') { return [pscustomobject]@{ Kind = 'Msi'; Path = $setup.FullName; Args = '/norestart'; Folder = $dir } }
    if ($setup) { return [pscustomobject]@{ Kind = 'Interactive'; Path = $setup.FullName; Args = ''; Folder = $dir } }
    return [pscustomobject]@{ Kind = 'None'; Path = ''; Args = "no installer or .inf found in $dir"; Folder = $dir }
}

function Get-DownloadsFolder {
    try {
        $p = (New-Object -ComObject Shell.Application).NameSpace('shell:Downloads').Self.Path
        if ($p -and (Test-Path -LiteralPath $p)) { return $p }
    } catch {}
    return (Join-Path $env:USERPROFILE 'Downloads')
}

# Opens a download page the script can't download from by itself (captcha) and waits for the user's
# browser to finish saving a .zip or .exe into the Downloads folder. Returns its path, or $null after the timeout.
function Wait-UserDownload {
    param([Parameter(Mandatory)][string]$PageUrl, [string]$What = 'the file', [int]$TimeoutMinutes = 10)
    $dir = Get-DownloadsFolder
    $since = (Get-Date).AddSeconds(-5)
    Write-Log "$What is downloaded in your browser: the site asks you to solve a captcha first." 'Warn'
    Write-Log "Download it into $dir - the script continues by itself once the file is there (waits up to $TimeoutMinutes min)." 'Warn'
    try { Start-Process $PageUrl } catch { Write-Log "Could not open $PageUrl : $($_.Exception.Message)" 'Warn'; return $null }
    $deadline = (Get-Date).AddMinutes($TimeoutMinutes)
    while ((Get-Date) -lt $deadline) {
        Start-Sleep -Seconds 2
        $f = Get-ChildItem -LiteralPath $dir -File -ErrorAction SilentlyContinue |
            Where-Object { $_.Extension -in '.zip', '.exe' -and $_.LastWriteTime -ge $since -and $_.Length -gt 0 } |
            Sort-Object LastWriteTime -Descending | Select-Object -First 1
        if (-not $f) { continue }
        # Still being written (Firefox keeps a .part file next to it; others lock it) - check again shortly.
        if (Test-Path -LiteralPath ($f.FullName + '.part')) { continue }
        try { $s = [IO.File]::Open($f.FullName, 'Open', 'Read', 'None'); $s.Close() } catch { continue }
        Start-Sleep -Seconds 2
        $f.Refresh()
        try { $s = [IO.File]::Open($f.FullName, 'Open', 'Read', 'None'); $len = $s.Length; $s.Close() } catch { continue }
        if ($len -ne $f.Length) { continue }
        Write-Log "Found $($f.Name) ($([math]::Round($len / 1MB, 1)) MB)" 'Ok'
        return $f.FullName
    }
    return $null
}

# Driver version a device uses right now ('' if it has none).
function Get-DeviceDriverVersion {
    param([string]$PnpId)
    try { return [string](Get-PnpDeviceProperty -InstanceId $PnpId -KeyName 'DEVPKEY_Device_DriverVersion' -ErrorAction Stop).Data } catch { return '' }
}

# After an installer reported success: did the devices the driver was offered for get it? Windows keeps the
# current driver when the package's is not newer - realtek.com's 11.031.20 package installed fine but held
# the 1126.31.20.603 the network card already used. Returns @{ Status; Detail; Manual } for the result
# (Manual: steps for the checklist when Windows refused a driver the user asked for).
function Get-DriverInstallCheck {
    param([Parameter(Mandatory)]$Item, [switch]$RebootPending)
    Start-Sleep -Seconds 2
    $changed = @(); $kept = @()
    foreach ($t in @($Item.Targets)) {
        $now = Get-DeviceDriverVersion $t.PnpId
        $row = [pscustomobject]@{ Name = $t.Name; Before = $t.Version; Now = $now; State = $t.State; Switch = [bool]$t.Switch }
        if ($now -and $now -ne $t.Version) { $changed += $row } else { $kept += $row }
    }
    $more = { param($list) if ($list.Count -gt 1) { " (+$($list.Count - 1) more)" } else { '' } }
    if ($changed) {
        $c = $changed[0]
        $from = if ($c.Before) { $c.Before } else { 'no driver' }
        return @{ Status = 'OK'; Detail = ('{0}: {1} -> {2}{3}' -f $c.Name, $from, $c.Now, (& $more $changed)) }
    }
    $k = $kept[0]
    $now = if ($k.Now) { $k.Now } else { 'no driver' }
    if ($RebootPending) { return @{ Status = 'OK'; Detail = "reboot required - $($k.Name) shows $now until then" } }
    # An update whose package held nothing newer: fine. A switch (other driver line or build) or a device on
    # Windows' generic driver / no driver that kept it: the change the user asked for did not happen.
    if ($k.State -eq 'Vendor' -and -not $k.Switch -and $k.Now -and $Item.Version -and
        (Test-SameDriverLine $Item.Version $k.Now) -and (Compare-DriverVersion $Item.Version $k.Now) -le 0) {
        return @{ Status = 'Skipped'; Detail = "nothing newer in the package - $($k.Name) keeps $now$(& $more $kept)" }
    }
    $why = if ($k.Switch) { 'Windows ranks the installed build higher' } elseif (-not $k.Now) { "Windows didn't install it" } else { 'Windows kept its driver' }
    $kept1 = if ($k.Now) { "Windows kept $($k.Now) on $($k.Name)." } else { "Windows didn't install the driver on $($k.Name)." }
    $manual = ("{0} To use the driver you picked ({2}):`n" +
        "1. Open Device Manager and double-click {1}.`n" +
        "2. Driver tab > Update Driver > Browse my computer for drivers > Let me pick from a list of available drivers.`n" +
        "3. Pick the {2} entry (untick 'Show compatible hardware' if it isn't listed) and click Next.") -f $kept1, $k.Name, $Item.Version
    return @{ Status = 'Failed'; Detail = "the installer finished, but $($k.Name) still has $now$(& $more $kept) - $why"; Manual = $manual }
}

function Install-DriverItem {
    param([Parameter(Mandatory)]$Item, [switch]$Silent)
    $name = "Driver: $($Item.Title)"
    if ($Item.Version -and $Item.Title -notmatch [regex]::Escape($Item.Version)) { $name += " $($Item.Version)" }
    Write-Log $name 'Step'

    try {
        if ($Item.Source -eq 'Desktop') {
            $file = $Item.Url
        } elseif ($Item.Source -eq 'realtek.com') {
            # realtek.com asks for a captcha before each download, so the user downloads it in the browser.
            if ($script:IsDryRun) {
                Write-Log "would open $($Item.Url) (Realtek asks for a captcha) and install the file you download" 'Dry'
                Add-Result -Task $name -Status OK
                return
            }
            $file = Wait-UserDownload -PageUrl $Item.Url -What "the Realtek Ethernet driver $($Item.Version)"
            if (-not $file) {
                Add-ManualStep -Title "Install the Realtek Ethernet driver $($Item.Version)" -Url $Item.Url -Note 'realtek.com asks for a captcha; run the downloaded Install program'
                Add-Result -Task $name -Status Manual -Detail 'no download arrived in the Downloads folder - it is in the checklist'
                return
            }
        } else {
            $fileName = Get-SafeFileName -Name ([IO.Path]::GetFileName(([Uri]$Item.Url).AbsolutePath))
            $file = Save-WebFile -Url $Item.Url -Destination (Join-Path $script:WorkRoot "Downloads\Drivers\$fileName") -Headers $Item.Headers
        }
        if ($script:IsDryRun -and -not (Test-Path -LiteralPath $file)) {
            Write-Log "would install $file (category $($Item.Category), silent=$Silent)" 'Dry'
            Add-Result -Task $name -Status OK
            return
        }

        $plan = Get-DriverInstallPlan -File $file -Category $Item.Category -Silent:$Silent
        $resultsBefore = $script:Results.Count
        switch ($plan.Kind) {
            'Inf' {
                $unlisted = @(if ($Item.Source -eq 'catalog' -and @($Item.Targets).Count) { Get-UnlistedTargets -Folders $plan.Folders -Targets $Item.Targets })
                if ($unlisted.Count -and $unlisted.Count -eq @($Item.Targets).Count) {
                    $u = $unlisted[0]
                    Add-Result -Task $name -Status Failed -Detail "the package's .inf files don't list $($u.Name) ($(@($u.Ids)[0])) - not installed"
                    if ($Item.Category -eq 'WLAN' -and $Item.ChipVendor -eq 'Intel') {
                        Add-ManualStep -Title 'Install the Intel Wi-Fi driver from intel.com' -Url $script:IntelWifiDownloadUrl -Note "the Windows Update package doesn't list $($u.Name)"
                    }
                } else {
                    Write-Log "Installing the .inf files with pnputil: $($plan.Args)"
                    Install-InfFolders -Folders $plan.Folders -Name $name
                }
            }
            'Exe' {
                $code = Invoke-Program -FilePath $plan.Path -Arguments $plan.Args -TimeoutMinutes 20
                # An unknown exit code is not always a failure: if Programs and Features now shows this
                # version (or newer), the install worked.
                $prog = Get-KnownInstallerProgram -FileName ([IO.Path]::GetFileName($plan.Path))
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
            default {
                Add-Result -Task $name -Status Failed -Detail $plan.Args
            }
        }
        $last = $script:Results.Count - 1
        if (-not $script:IsDryRun -and $last -ge $resultsBefore -and $script:Results[$last].Status -eq 'OK' -and @($Item.Targets).Count) {
            Write-Log 'Checking which driver the device uses now...'
            $check = Get-DriverInstallCheck -Item $Item -RebootPending:($script:Results[$last].Detail -match 'reboot')
            $script:Results.RemoveAt($last)
            Add-Result -Task $name -Status $check.Status -Detail $check.Detail
            if ($check.Manual) { Add-ManualStep -Title "Pick the driver by hand: $($Item.Title)" -Url 'devmgmt.msc' -Details $check.Manual }
        }
    } catch {
        Add-Result -Task $name -Status Failed -Detail $_.Exception.Message
    }
}
