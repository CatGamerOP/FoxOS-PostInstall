<#
.SYNOPSIS
    Makes the lists that tell FoxOS Post-Install which package on a monitor maker's website is for which monitor: monitors\<maker>.json.

.DESCRIPTION
    Windows knows a monitor only by an ID like AUS27FD, and no maker's website can be asked for that. So this reads the support pages of the
    makers, looks once into every package it finds there, and writes down for which monitors it is and what its color profile is. The app
    reads the lists from GitHub and downloads the packages from the makers: nothing of theirs is copied here.
    Nothing is started or installed. It asks one page after the other, so the first time takes up to an hour for a maker. What it has read and
    the .inf files and color profiles of every package are kept (tools\cache), so later it only looks at what is new. Start it for several
    makers at once in windows of their own. When a website doesn't answer, what was known before stays.
    Afterwards: look at the changes in monitors\ (git diff), run tests\Run-Tests.ps1 -Only Config, and put them on GitHub.
    The websites of Gigabyte (AORUS), Acer, Dell and some others refuse programs. A package of theirs can be added by hand: open the
    monitor's support page in a browser, copy the address behind its Download button into tools\monitor-addresses.txt, and run this with
    -Maker ByHand.

.PARAMETER Maker
    One or more of the makers below. Left out: all, one after the other.

.PARAMETER Days
    Pages that were read in the last so many days aren't read again.

.PARAMETER Fresh
    Read every page and every package again: makers can put another file at the same address. What doesn't answer now stays as it was.

.PARAMETER Kept
    Ask no website for its pages: make the lists from what was read before. For changes in this script.

.PARAMETER Force
    Also write a list that lacks many of the monitors in the one that is there.

.PARAMETER Pages
    At most so many pages of each maker, to try it out.

.EXAMPLE
    powershell -ExecutionPolicy Bypass -File tools\Update-MonitorList.ps1 -Maker ASUS, LG
#>
[CmdletBinding()]
param(
    [string[]]$Maker,
    [int]$Days = 60,
    [switch]$Fresh,
    [switch]$Kept,
    [switch]$Force,
    [int]$Pages = 100000,
    [string]$ListDir,
    [string]$Cache
)
$ErrorActionPreference = 'Stop'
$repo = Split-Path $PSScriptRoot -Parent
if (-not $ListDir) { $ListDir = Join-Path $repo 'monitors' }
if (-not $Cache) { $Cache = Join-Path $PSScriptRoot 'cache' }   # (.gitignore leaves it out)
foreach ($lib in 'Common', 'Hardware', 'Drivers') { . (Join-Path $repo "PostInstall\lib\$lib.ps1") }
$work = Join-Path ([IO.Path]::GetTempPath()) "foxos-monitors-$PID"
Initialize-Environment -WorkRoot $work; $script:LogFile = $null
Add-Type -AssemblyName System.Net.Http
function Say { param([string]$Text) Write-Host "$((Get-Date).ToString('HH:mm:ss')) $Text" }

# ---------------------------------------------------------------- reading pages

$handler = New-Object Net.Http.HttpClientHandler; $handler.AutomaticDecompression = 'GZip, Deflate'
$script:Client = New-Object Net.Http.HttpClient($handler); $script:Client.Timeout = [TimeSpan]::FromSeconds(90)
[void]$script:Client.DefaultRequestHeaders.TryAddWithoutValidation('User-Agent', $script:UA)
[void]$script:Client.DefaultRequestHeaders.TryAddWithoutValidation('Accept-Language', 'en-US,en;q=0.9')
$script:Refused = 0
# The text of a page, '' when it isn't there. Throws when there is no answer: then what was known before stays. A site that refuses three
# times in a row doesn't want programs: that ends this maker (UnauthorizedAccessException). -From: the page of the site that links it (some
# only answer then).
function Get-Page {
    param([Parameter(Mandatory)][string]$Url, [int]$PauseMs = 500, [string]$From)
    Start-Sleep -Milliseconds $PauseMs; $why = ''
    for ($try = 1; $try -le 3; $try++) {
        if ($try -gt 1) { Start-Sleep -Seconds (5 * $try) }
        try {
            $q = New-Object Net.Http.HttpRequestMessage([Net.Http.HttpMethod]::Get, $Url); if ($From) { $q.Headers.Referrer = [uri]$From }
            $r = $script:Client.SendAsync($q).GetAwaiter().GetResult(); $code = [int]$r.StatusCode
            if ($r.IsSuccessStatusCode) { $script:Refused = 0; return $r.Content.ReadAsStringAsync().GetAwaiter().GetResult() }
        } catch { $e = $_.Exception; while ($e.InnerException) { $e = $e.InnerException }; $why = $e.Message; continue }
        $why = "HTTP $code"
        if ($code -in 401, 403, 429) { $script:Refused++; if ($script:Refused -ge 3) { throw [UnauthorizedAccessException]"$(([uri]$Url).Host) refuses programs ($code)" } }
        elseif ($code -lt 500) { return '' }
    }
    throw "no answer ($why)"
}
# A page that has to be there: a website's list of its pages. Without it a maker would seem to have fewer monitors.
function Get-Index { param([Parameter(Mandatory)][string]$Url) $t = Get-Page $Url; if (-not $t) { throw "$Url isn't there any more" }; return $t }
# Is there something at this address? Throws when nobody answers.
function Test-Address {
    param([Parameter(Mandatory)][string]$Url)
    Start-Sleep -Milliseconds 200
    $r = $script:Client.GetAsync($Url, [Net.Http.HttpCompletionOption]::ResponseHeadersRead).GetAwaiter().GetResult(); $code = [int]$r.StatusCode; $r.Dispose()
    if ($code -ge 500 -or $code -in 401, 403, 429) { throw "HTTP $code" }
    return $code -lt 300
}
# What monitors call themselves, from a public collection (github.com/linuxhw/EDID): Id, Name and Inch of those that begin with -Letters.
function Get-KnownMonitors {
    param([Parameter(Mandatory)][string]$Letters)
    if (-not $script:Collection) { $script:Collection = Get-Page 'https://raw.githubusercontent.com/linuxhw/EDID/master/DigitalDisplay.md' }
    foreach ($m in [regex]::Matches($script:Collection, "(?m)^\|[^|]*\| ($Letters[0-9A-F]{4}) \| ([^|]*?) *\|[^|]*\| *([\d.]*) *\|")) { [pscustomobject]@{ Id = $m.Groups[1].Value; Name = $m.Groups[2].Value.Trim(); Inch = [double]("0$($m.Groups[3].Value)") } }
}
# A web address as a browser would write it: no spaces, tabs or line breaks, &amp; and \u0026 as &.
function ConvertTo-CleanUrl { param([string]$Url) return ([Net.WebUtility]::HtmlDecode($Url) -replace '\\u0026', '&' -replace '[\t\r\n]', '').Trim() -replace ' ', '%20' }

# ---------------------------------------------------------------- the makers

# Each has Ids (the letters its monitors begin with), List (its pages: Url and Model) and Read (page text -> packages: Url, Model). What they
# offer besides drivers (firmware, manuals, control programs) is left out by its name where that is possible; the rest shows when it is unpacked.
$notDriver = 'manual|firmware|_FW|OSC|OnScreen|Control|switch|Dual|calibrat|TrueColor|Studio|i-?menu|G-?menu|software|widget|user.?guide|Mac_|\.pdf|energy|label|_UM_|ScreenSplit|SmartControl|e-?Saver'
$makers = [ordered]@{
    ASUS = @{
        Ids = 'AUS', 'ACI'
        List = {
            # Its search names every monitor that begins with a few letters; the names of the drivers' pages are the models in them.
            $models = New-Object 'Collections.Generic.SortedSet[string]'
            $keys = foreach ($line in 'VG', 'PG', 'XG', 'PA', 'VA', 'VZ', 'VP', 'VY', 'VX', 'VU', 'VC', 'VS', 'VN', 'VE', 'BE', 'MX', 'MB', 'MG', 'MZ', 'CG', 'CP', 'PB', 'PQ', 'SD', 'VQ', 'VT') { foreach ($inch in 15, 16, 19, 21, 22, 23, 24, 25, 26, 27, 28, 29, 30, 31, 32, 34, 35, 38, 39, 42, 43, 45, 48, 49) { "$line$inch" } }
            foreach ($key in $keys) {
                $j = Get-Page "https://odinapi.asus.com/recent-data/apiv2/SearchSuggestion?SystemCode=asus&WebsiteCode=global&SearchKey=$key&SearchType=ProductsAll&RowLimit=1000&sitelang=" 250
                if (-not $j) { continue }
                foreach ($t in @((ConvertFrom-Json $j).Result | ForEach-Object { $_.Content } | Where-Object { $_.AIProductLine -match 'monitor' -or $_.Url -match '/monitors?/' } | ForEach-Object Title)) {
                    foreach ($m in [regex]::Matches($t, '\b[A-Z]{2,3}\d{2}[A-Z0-9]*(?:-[A-Z0-9]+)?\b')) { [void]$models.Add($m.Value) }
                }
            }
            foreach ($m in $models) { @{ Model = $m; Url = "https://www.asus.com/support/webapi/ProductV2/GetPDDrivers?website=global&model=$([uri]::EscapeDataString($m))&osid=45" } }
        }
        Read = { param($Text, $Page)
            # 45: for Windows 10, where most of them are. 52: Windows 11.
            foreach ($t in $Text, $null) {
                if (-not $t) { $t = Get-Page ($Page.Url -replace '45$', '52') }
                $found = @(if ($t) { (ConvertFrom-Json $t).Result.Obj | Where-Object { $_.Name -match 'Driver' } | ForEach-Object { $_.Files } | ForEach-Object { [string]$_.DownloadUrl.Global } | Where-Object { $_ -match '\.zip$' } })
                foreach ($u in $found) { @{ Model = $Page.Model; Url = (ConvertTo-CleanUrl "https://dlcdnets.asus.com$u") } }
                if ($found) { break }
            }
        }
    }
    LG = @{
        Ids = 'GSM'
        List = {
            $seen = @{}
            foreach ($m in [regex]::Matches((Get-Index 'https://www.lg.com/uk/sitemap-cs.xml'), 'https://www\.lg\.com/uk/support/product-support/cs-((?:1[789]|[234]\d)(?:G[LNPQRSX]|MK|ML|MP|MQ|MR|MS|B[KLNPQR]|U[KLMNPQSR]|Q[NPS]|W[KLNPQR]|SR|EA|EB|MB|CB|HQ|HK|UM|UD|UC|UB|EN|MT)\d{2,3}[A-Z]{0,3})-[A-Z]{1,3}\.[A-Z0-9]+/')) {
                if (-not $seen[$m.Groups[1].Value]) { $seen[$m.Groups[1].Value] = 1; @{ Model = $m.Groups[1].Value; Url = $m.Value } }
            }
        }
        Read = { param($Text, $Page)
            foreach ($m in [regex]::Matches($Text, '\\"originalFileName\\":\\"([^"\\]*\.zip)\\",\\"fileName\\":\\"([^"\\]+)\\".{0,400}?\\"fileSize\\":\\"(\d*)')) {
                if ($m.Groups[1].Value -notmatch "$notDriver|^Win_" -and [int]$m.Groups[3].Value -lt 30000) { @{ Model = $Page.Model; Url = "https://gscs-b2c.lge.com/downloadFile?fileId=$($m.Groups[2].Value)" } } }
        }
    }
    Samsung = @{
        Ids = 'SAM'
        List = {
            # Many of its models only differ in the letters for the country at the end, and have the same package.
            $seen = @{}
            foreach ($m in [regex]::Matches((Get-Index 'https://www.samsung.com/uk/support/sitemap.xml'), 'https://www\.samsung\.com/uk/support/model/(L[SCFU]\d{2}[A-Z0-9]+)/')) {
                $code = $m.Groups[1].Value; $short = if ($code.Length -gt 11) { $code.Substring(0, $code.Length - 3) } else { $code }
                if (-not $seen[$short]) { $seen[$short] = 1; @{ Model = $code.Substring(1, [math]::Min(8, $code.Length - 1)); Url = $m.Value } }
            }
        }
        Read = { param($Text, $Page)
            foreach ($m in [regex]::Matches($Text, '"filePath":"(DR/\d+/\d+/[^"]+\.(?:exe|zip))"')) { @{ Model = $Page.Model; Url = "https://downloadcenter.samsung.com/content/$($m.Groups[1].Value)" } }
        }
    }
    AOC = @{
        Ids = , 'AOC'
        List = {
            $seen = @{}
            foreach ($region in 'en-us', 'en-gb', 'de-de', 'en-au', 'fr-fr', 'pl-pl', 'es-es', 'en-in', 'pt-br', 'en-nz') {
                foreach ($m in [regex]::Matches((Get-Index "https://www.aoc.com/sitemap-$region.xml"), 'https://www\.aoc\.com/[^<\s]*?monitors/([a-z0-9_\-]+)(?=[<\s"])')) {
                    if (-not $seen[$m.Groups[1].Value]) { $seen[$m.Groups[1].Value] = 1; @{ Model = ($m.Groups[1].Value -replace '[_\-](bk|\d\d)$', '').ToUpperInvariant(); Url = $m.Value } }
                }
            }
        }
        Read = { param($Text, $Page)
            foreach ($m in [regex]::Matches($Text, '(?s)href="([^"]*?/api/asset/pi\d+\s*\?[^"]*?)"')) {
                $u = ConvertTo-CleanUrl $m.Groups[1].Value; if ($u -match 'ext=zip' -and $u -notmatch $notDriver) { @{ Model = $Page.Model; Url = $(if ($u -like '/*') { "https://www.aoc.com$u" } else { $u }) } } }
        }
    }
    Philips = @{
        Ids = , 'PHL'
        List = {
            $seen = @{}   # (one country's website has drivers that another one lacks, for the very same monitor)
            foreach ($top in 'usa.philips.com en_US', 'philips.co.uk en_GB', 'philips.de de_DE', 'philips.com.sg en_SG', 'philips.co.in en_IN', 'philips.com.au en_AU') {
                foreach ($map in [regex]::Matches((Get-Index ('https://www.{0}/prx/sitemap-B2C-{1}-products-index.xml' -f ($top -split ' '))), '<loc>([^<]+)</loc>')) {
                    foreach ($m in [regex]::Matches((Get-Index $map.Groups[1].Value), 'https://www\.(?:usa\.)?philips\.[a-z.]+/c-p/([A-Z0-9]+)_(\d\d)/[a-z0-9\-]*monitor[a-z0-9\-]*/support')) {
                        if (-not $seen["$($m.Groups[1].Value)_$($m.Groups[2].Value)"]) { $seen["$($m.Groups[1].Value)_$($m.Groups[2].Value)"] = 1; @{ Model = $m.Groups[1].Value; Url = $m.Value } }
                    }
                }
            }
        }
        Read = { param($Text, $Page)
            foreach ($m in [regex]::Matches($Text, 'https://gz-dlsw\.tpv-tech\.com/MNT/PHILIPS/files/Driver/[^"''<>]+?\.zip')) { @{ Model = $Page.Model; Url = (ConvertTo-CleanUrl $m.Value) } }
        }
    }
    MSI = @{
        # Its website refuses programs, its download server doesn't, and the files are named after the monitor.
        Ids = , 'MSI'
        List = {
            $names = New-Object 'Collections.Generic.SortedSet[string]'
            foreach ($m in Get-KnownMonitors 'MSI') { $n = $m.Name -replace '^(MSI|Optix)\s+' -replace '\s+', '-'; if ($n -match '\d') { [void]$names.Add($n) } }
            [void]$names.Add('MAG274QRF')   # (nobody has sent that one in; its newer monitors have nothing there)
            foreach ($n in $names) { foreach ($f in "$n-INF", "${n}_INF", "$n-driver", "WHQL-$n", "${n}R-INF", "$n-QD-INF") { @{ Model = ($f -replace '[_-]INF$|-driver$|^WHQL-'); Url = "https://download.msi.com/dvr_exe/monitor/$f.zip" } } }
        }
        Read = $null   # each address is a package itself, or isn't there
    }
    BenQ = @{
        # ZOWIE's monitors all call themselves "ZOWIE XL LCD", so their models are named here: add new ones.
        Ids = , 'BNQ'
        List = {
            $names = New-Object 'Collections.Generic.SortedSet[string]'
            foreach ($m in Get-KnownMonitors 'BNQ') { $n = $m.Name -replace '^BenQ\s+'; if ($n -match '\d') { [void]$names.Add($n) } }
            foreach ($n in 'RL2455', 'RL2460', 'RL2755', 'XL2411', 'XL2411K', 'XL2411P', 'XL2411Z', 'XL2420G', 'XL2420T', 'XL2420Z', 'XL2430', 'XL2430T', 'XL2436K', 'XL2536', 'XL2536K', 'XL2540', 'XL2540K', 'XL2540KE', 'XL2540X', 'XL2540X+', 'XL2546', 'XL2546K', 'XL2546S', 'XL2546X', 'XL2546X+',
                'XL2566K', 'XL2566X', 'XL2566X+', 'XL2586X', 'XL2586X+', 'XL2720', 'XL2720Z', 'XL2730', 'XL2730Z', 'XL2731', 'XL2731K', 'XL2735', 'XL2740', 'XL2746K', 'XL2746S', 'XL2746X', 'XQ2566X', 'XQ2766X') { [void]$names.Add($n) }
            foreach ($n in $names) { @{ Model = $n; Url = "https://www.benq.com/api/esupport-tm/getFiles/en_gb/$([uri]::EscapeDataString($n))/en_gb,ge_ge" } }
        }
        From = 'https://www.benq.com/'
        Read = { param($Text, $Page)
            foreach ($d in @((ConvertFrom-Json $Text).response.list.detail | Where-Object { $_.type -eq 'Driver' -and "$($_.Description) $($_.Download)" -match 'whql|driver|dirver' -and $_.Description -notmatch 'Test program|FTDI' })) {
                if ("$($d.Download)" -match '^https://esupportdownload\.benq\.com/.+\.(zip|7z|rar)$') { @{ Model = $Page.Model; Url = (ConvertTo-CleanUrl $d.Download) } }
            }
        }
    }
    ByHand = @{
        # The addresses in monitor-addresses.txt, for makers whose websites refuse programs.
        Ids = 'ACR', 'AOP', 'GBT', 'DEL', 'IVM', 'ENC', 'HPN', 'HWP', 'VSC'
        List = {
            foreach ($l in Get-Content -LiteralPath (Join-Path $PSScriptRoot 'monitor-addresses.txt') -Encoding UTF8) { if ($l -match '^\s*([^#\t][^\t]*?)\s*\t\s*(https://\S+)\s*$') { @{ Url = $Matches[2]; Model = $Matches[1] -replace '^\S+\s+' } } }
        }
        Read = $null
    }
    Lenovo = @{
        # The four digits of the ID are Lenovo's number for the kind of machine.
        Ids = , 'LEN'
        List = {
            foreach ($g in Get-KnownMonitors 'LEN' | Where-Object { $_.Inch -ge 19 } | Group-Object Id) {
                @{ Model = [string](@($g.Group | ForEach-Object { $_.Name -replace '^(LEN|Lenovo)\s+' } | Where-Object { $_ -match '\d' }) + $g.Name)[0]; Url = "https://pcsupport.lenovo.com/us/en/api/v4/mse/getproducts?productId=$($g.Name.Substring(3))" }
            }
        }
        Read = { param($Text, $Page)
            $id = @(ConvertFrom-Json $Text | ForEach-Object { $_ } | Where-Object { $_.Id -like 'MONITORS*' } | ForEach-Object Id)[0]; if (-not $id) { return }
            $t = Get-Page "https://pcsupport.lenovo.com/us/en/api/v4/downloads/drivers?productId=$([uri]::EscapeDataString($id))" -From "https://pcsupport.lenovo.com/us/en/products/$($id.ToLowerInvariant())/downloads/driver-list"
            if ($t) { foreach ($u in @((ConvertFrom-Json $t).body.DownloadItems | Where-Object { $_.Title -match 'driver' -and $_.Title -notmatch "$notDriver|LADM|Artery|USB|Ethernet" } | ForEach-Object { $_.Files } | ForEach-Object { [string]$_.URL } | Where-Object { $_ -match '^https://download\.lenovo\.com/.+\.zip$' })) { @{ Model = $Page.Model; Url = (ConvertTo-CleanUrl $u) } } }
        }
    }
}

# ---------------------------------------------------------------- looking into a package

# Is the .inf in the catalog that Microsoft has signed? (Samsung has one that isn't: Windows refuses it.) The catalog holds its SHA-1 or SHA-256.
function Test-InCatalog {
    param([Parameter(Mandatory)][string]$Path)
    $l1 = [Text.Encoding]::GetEncoding(28591); $b = [IO.File]::ReadAllBytes($Path)
    $want = @(foreach ($a in [Security.Cryptography.SHA1]::Create(), [Security.Cryptography.SHA256]::Create()) { $h = $a.ComputeHash($b); $l1.GetString($h); $l1.GetString([Text.Encoding]::Unicode.GetBytes(([BitConverter]::ToString($h) -replace '-'))) })
    foreach ($c in Get-ChildItem -LiteralPath (Split-Path $Path -Parent) -Filter *.cat) { $t = $l1.GetString([IO.File]::ReadAllBytes($c.FullName)); foreach ($w in $want) { if ($t.IndexOf($w, [StringComparison]::Ordinal) -ge 0) { return $true } } }
    return $false
}

# What a color profile says, $null when it is broken or not for a screen. Srgb: it is only what Windows assumes anyway, so there is no use in
# adding it alone. Colors: its red, green and blue as x and y (CIE 1931), 12 numbers, for Get-ColorDistance in the app: as they are in the file,
# and taken from the white of paper (D50), which the format asks for, to that of a screen (D65). Makers do one or the other.
function Read-ColorProfile {
    param([Parameter(Mandatory)][string]$Path)
    $b = [IO.File]::ReadAllBytes($Path); $text = { param($At) [Text.Encoding]::ASCII.GetString($b, $At, 4) }
    if ($b.Length -lt 132 -or (& $text 36) -ne 'acsp' -or (& $text 12) -ne 'mntr') { return $null }
    $s32 = { param($At) $x = [byte[]]$b[$At..($At + 3)]; [Array]::Reverse($x); [BitConverter]::ToInt32($x, 0) }; $c = @{}
    $tags = & $s32 128; if ($tags -lt 1 -or $tags -gt 200 -or $b.Length -lt 132 + 12 * $tags) { return $null }
    for ($i = 0; $i -lt $tags; $i++) {
        $k = & $text (132 + 12 * $i); if ($k -cnotmatch '^[rgb]XYZ$') { continue }
        $o = & $s32 (136 + 12 * $i); if ($o -lt 132 -or $o -gt $b.Length - 20) { return $null }
        $c[$k] = @(0, 4, 8 | ForEach-Object { (& $s32 ($o + 8 + $_)) / 65536 })
    }
    $r = [pscustomobject]@{ Srgb = $false; Colors = @() }; $asIs = @(); $screen = @(); $same = 0
    if ($c.Count -ne 3) { return $r }   # (it has tables instead)
    foreach ($t in @('rXYZ', 0.4361, 0.2225, 0.0139), @('gXYZ', 0.3851, 0.7169, 0.0971), @('bXYZ', 0.1431, 0.0606, 0.7141)) {
        $x, $y, $z = $c[$t[0]]; if ($x + $y + $z -le 0) { return $null }
        if ([math]::Max([math]::Abs($x - $t[1]), [math]::Max([math]::Abs($y - $t[2]), [math]::Abs($z - $t[3]))) -le 0.004) { $same++ }
        $asIs += @(($x / ($x + $y + $z)), ($y / ($x + $y + $z)))
        $u = 0.9555766 * $x - 0.0230393 * $y + 0.0631636 * $z; $v = -0.0282895 * $x + 1.0099416 * $y + 0.0210077 * $z; $w = 0.0122982 * $x - 0.0204830 * $y + 1.3299098 * $z
        $screen += @(($u / ($u + $v + $w)), ($v / ($u + $v + $w)))
    }
    $r.Srgb = $same -eq 3; $r.Colors = @($asIs + $screen | ForEach-Object { [math]::Round($_, 4) })
    return $r
}

# The .inf files, catalogs and color profiles of a package, as the app would unpack it: from the cache, else downloaded. A folder for each one
# in the package. Nothing in it is started. None: it isn't a driver (a manual, a program). Throws when it can't be had or opened now, and then
# what was kept of it stays.
function Get-PackageFiles {
    param([Parameter(Mandatory)][string]$Url)
    $keep = Join-Path $Cache "files\$([IO.Path]::GetFileNameWithoutExtension((Get-MonitorFileName $Url)))"; $there = Test-Path -LiteralPath $keep
    if (-not $there -or $Fresh) {
        Start-Sleep -Milliseconds 300
        $dir = Join-Path $work 'one'; if (Test-Path -LiteralPath $dir) { Remove-Item -LiteralPath $dir -Recurse -Force }; [void][IO.Directory]::CreateDirectory($dir)
        $r = $null; $folders = @()
        try {
            $r = $script:Client.GetAsync($Url, [Net.Http.HttpCompletionOption]::ResponseHeadersRead).GetAwaiter().GetResult()
            if (-not $r.IsSuccessStatusCode) { throw "HTTP $([int]$r.StatusCode)" }
            if ($r.Content.Headers.ContentLength -le 60MB) {   # (more: a program or a manual, no driver)
                $file = Join-Path $dir (Get-MonitorFileName $Url); $t = $r.Content.ReadAsByteArrayAsync(); if (-not $t.Wait(180000)) { throw 'the download takes more than 3 minutes' }; $b = $t.Result; [IO.File]::WriteAllBytes($file, $b)
                # (Servers also answer with a page that says "try again later".)
                if ($b.Length -lt 100 -or [Text.Encoding]::GetEncoding(28591).GetString($b, 0, 4) -cnotmatch @{ '.exe' = '^MZ'; '.7z' = '^7z'; '.rar' = '^Rar'; '.zip' = '^PK' }[[IO.Path]::GetExtension($file)]) { throw "the server's answer isn't this file" }
                $plan = Get-DriverInstallPlan -File $file -Category 'Monitor' -PreferInf 6>$null; if ($plan.Kind -eq 'Inf') { $folders = @($plan.Folders) } else { Say "  $Url`: no driver in it" }
            }
        } catch { if (-not $there) { throw }; Say "  $Url`: $($_.Exception.Message) (what was known stays)"; return @(Get-ChildItem -LiteralPath $keep -Directory | ForEach-Object FullName) } finally { if ($r) { $r.Dispose() } }
        foreach ($old in "$keep.new", $keep) { if (Test-Path -LiteralPath $old) { Remove-Item -LiteralPath $old -Recurse -Force } }
        [void][IO.Directory]::CreateDirectory("$keep.new"); $n = 0
        foreach ($f in $folders) { $n++; $to = "$keep.new\$n"; [void][IO.Directory]::CreateDirectory($to); Get-ChildItem -LiteralPath $f -File | Where-Object { $_.Extension -in '.inf', '.cat', '.icm', '.icc' } | Copy-Item -Destination $to }
        Move-Item -LiteralPath "$keep.new" -Destination $keep
    }
    return @(Get-ChildItem -LiteralPath $keep -Directory | ForEach-Object FullName)
}

# What a package is for: an entry for each .inf with monitors of this maker, and for each color profile in it. Left: the driver can't be used
# (it brings a 'program' along, or its 'signature' won't do), and its color profile says nothing Windows doesn't assume anyway: the app then
# tells that there is nothing to do for this monitor. Packages with a broken color profile, or without the one they name, are left out.
function Read-Package {
    param([Parameter(Mandatory)][string]$Url, [string[]]$Letters)
    foreach ($inf in @(Read-InfFolders -Folders @(Get-PackageFiles -Url $Url))) {
        $ids = @($inf.Ids | Where-Object { $_ -match '^MONITOR\\([A-Z]{3})[0-9A-F]{4}$' -and $Letters -contains $Matches[1] } | Sort-Object)
        if (-not $ids) { continue }
        $problem = Get-MonitorInfProblem $inf.Path; $driver = -not $problem -and (Test-InCatalog $inf.Path)
        $lines = @((Read-InfSections -Path $inf.Path).GetEnumerator() | Where-Object { $_.Key -notmatch '\.nt(x86|ia64|arm)' } | ForEach-Object { $_.Value } | Where-Object { $_ -match '=' -and $_ -notmatch '^ExcludeFromSelect' })
        foreach ($g in $ids | Group-Object { $n = Get-InfColorProfile -Path $inf.Path -HardwareId $_; if ($n) { $n } else { "hdr $(Get-InfColorProfile -Path $inf.Path -HardwareId $_ -Hdr)" } }) {
            $sdr = -not $g.Name.StartsWith('hdr '); $name = $g.Name -replace '^hdr '
            $icm = if ($name) { Join-Path (Split-Path $inf.Path -Parent) $name }
            $icc = if ($icm -and (Test-Path -LiteralPath $icm)) { Read-ColorProfile $icm }; if ($icm -and -not $icc) { Say "  $Url`: its color profile $name is broken or missing"; continue }
            $colors = @(if ($icc) { $icc.Colors }); $left = ''
            if (-not $driver -and (-not $icm -or -not $sdr -or $icc.Srgb)) { $left = if ($problem -match 'program') { 'program' } else { 'signature' }; $icm = $null; $name = ''; $colors = @() }
            $short = @($g.Group | ForEach-Object { $_.Substring(8) })
            $says = @($lines | Where-Object { $_ -match "MONITOR\\($($short -join '|'))\b" } | ForEach-Object { (($_ -replace '=.*$', '').Trim(' ', "`t", '"') -replace '\s*[\(\[_\-]\s*(HDMI|DP|Display ?Port|DVI|D-?SUB|VGA|Analog|Digital|USB.?C|Type.?C|TB|Thunderbolt|mDP)\b.*$', '').Trim() } | Where-Object { $_ } | Select-Object -Unique -First 12)
            [pscustomobject]@{ Says = $says; Ids = $short; Url = $Url; Inf = Split-Path $inf.Path -Leaf; Version = $inf.Version; Date = $(if ($inf.Date) { $inf.Date.ToString('yyyy-MM-dd', [Globalization.CultureInfo]::InvariantCulture) } else { '' }); Driver = $driver
                Profile = $name; ProfileSha256 = $(if ($icm) { (Get-FileHash -LiteralPath $icm -Algorithm SHA256).Hash.ToLowerInvariant() } else { '' }); Colors = $colors; Left = $left }
        }
    }
}

# The entries that go into a list, of all that were found (with Models): the newest package for each model and ID. The same package content sold
# under several names is one entry.
function Select-Entries {
    param($All, [string]$Letters)
    $have = @{}; $keep = New-Object Collections.Generic.List[object]
    foreach ($e in @($All | Where-Object { @($_.Ids | Where-Object { $_.StartsWith($Letters) }).Count } | Sort-Object @{ e = { $_.Driver }; Descending = $true }, @{ e = { -not $_.Left }; Descending = $true }, @{ e = { $_.Date }; Descending = $true }, @{ e = { $_.Url } })) {
        $names = @($e.Models | ForEach-Object { "sold $_" }) + @($e.Says | ForEach-Object { "says $_" })
        $new = @($names | Where-Object { $n = $_; @($e.Ids | Where-Object { -not $have["$_ $n"] }).Count })
        $sold = @($new | Where-Object { $_ -like 'sold *' })
        # ("LG ULTRAGEAR" is what many of LG's say. A package is only superseded by a newer one for the same model.)
        if (-not $sold -and @($e.Models).Count) { continue }
        foreach ($n in $names) { foreach ($i in $e.Ids) { $have["$i $n"] = 1 } }
        $same = $keep | Where-Object { $_.ProfileSha256 -eq $e.ProfileSha256 -and $_.Driver -eq $e.Driver -and "$($_.Ids)" -eq "$($e.Ids)" -and "$($_.Says)" -eq "$($e.Says)" } | Select-Object -First 1
        if ($same) { $same.Models = @(@($same.Models) + @($e.Models) | Sort-Object -Unique) } else { $keep.Add(($e | Select-Object Models, Says, Ids, Url, Inf, Version, Date, Driver, Profile, ProfileSha256, Colors, Left)) }
    }
    return @($keep | Sort-Object @{ e = { @($_.Ids)[0] } }, @{ e = { @($_.Models)[0] } }, @{ e = { $_.Url } })
}

# Writes a list, unless it lacks more than one of 20 of the monitors (ID and model) in the one that is there: then something has gone wrong with
# the pages, or with this script (-Force writes it all the same). Says what is new and what is missing.
function Save-MonitorList {
    param([Parameter(Mandatory)]$Entries, [Parameter(Mandatory)][string]$File)
    $pairs = { param($L) foreach ($e in $L) { foreach ($i in $e.Ids) { foreach ($m in $e.Models) { "$i $m" } } } }
    $now = New-Object 'Collections.Generic.HashSet[string]' (, [string[]]@(& $pairs $Entries)); $before = [string[]]@(if (Test-Path -LiteralPath $File) { & $pairs @(Read-JsonFile $File | ForEach-Object { $_ }) })
    $gone = @($before | Where-Object { -not $now.Contains($_) } | Select-Object -Unique); $name = "monitors\$(Split-Path $File -Leaf)"
    if ($gone) { Say "$name`: $($gone.Count) of $($before.Count) are missing now: $(@($gone | Select-Object -First 8) -join ', ')$(if ($gone.Count -gt 8) { '...' })" }
    if ($gone.Count -gt $before.Count / 20 -and -not $Force) { Say "$name stays as it is (-Force writes it all the same)"; return }
    [void][IO.Directory]::CreateDirectory((Split-Path $File -Parent))
    [IO.File]::WriteAllText($File, "[`r`n  " + (@($Entries | ForEach-Object { $_ | ConvertTo-Json -Depth 3 -Compress }) -join ",`r`n  ") + "`r`n]`r`n", (New-Object Text.UTF8Encoding($false)))
    Say "$name has $(@($Entries).Count) packages for $(@($Entries | ForEach-Object Ids | Select-Object -Unique).Count) monitors ($($now.Count) with their models, before $($before.Count)); $(@($Entries | Where-Object { -not $_.Driver -and -not $_.Left }).Count) only with a color profile, $(@($Entries | Where-Object Left).Count) of no use"
}

# ---------------------------------------------------------------- one maker after the other

function Read-Kept { param($File) $h = @{}; if (Test-Path -LiteralPath $File) { foreach ($p in (Read-JsonFile $File).PSObject.Properties) { $h[$p.Name] = $p.Value } }; return $h }
function Save-Kept { param($Table, $File) [void][IO.Directory]::CreateDirectory((Split-Path $File -Parent)); [IO.File]::WriteAllText($File, ($Table | ConvertTo-Json -Depth 6 -Compress), (New-Object Text.UTF8Encoding($false))) }
if ($env:FOXOS_TEST_MONITORS) { return }   # tests\MonitorList.Tests.ps1 only wants the functions

if (-not $Maker) { $Maker = @($makers.Keys) }
foreach ($m in $Maker) { if (-not $makers.Contains($m)) { throw "'$m' isn't one of the makers: $(@($makers.Keys) -join ', ')" } }
foreach ($m in $Maker) {
    $x = $makers[$m]; $script:Refused = 0; $pagesFile = Join-Path $Cache "$m-pages.json"; $read = Read-Kept $pagesFile; $old = (Get-Date).AddDays(-$Days); $lost = 0
    try {
        Say "$m`: which pages are there?"
        $list = @(if (-not $Kept) { & $x.List | Select-Object -First $Pages }); $todo = @($list | Where-Object { $Fresh -or -not $read[$_.Url] -or [datetime]$read[$_.Url].Read -lt $old })
        if ($m -eq 'ByHand' -and -not $Kept) { $read = @{}; $todo = $list }   # only what is in the file now
        Say "$m`: $($list.Count) pages, $($todo.Count) to read"; $n = 0
        foreach ($p in $todo) {
            $n++
            try {
                $found = @(if ($x.Read) { $text = Get-Page $p.Url -From $x.From; if ($text) { & $x.Read $text $p } } elseif (Test-Address $p.Url) { $p })
                # A page without the packages it had: they stay as long as they are on the server. (It may only say "try again later".)
                if (-not $found -and @($read[$p.Url].Packages | Where-Object { $_ -and (Test-Address $_.Url) }).Count) { throw 'nothing there any more, but the packages it had still are (they stay in the list)' }
                $read[$p.Url] = [pscustomobject]@{ Read = (Get-Date).ToString('s'); Packages = @($found | ForEach-Object { [pscustomobject]@{ Model = $_.Model; Url = $_.Url } }) }
            } catch [UnauthorizedAccessException] { throw } catch { $lost++; Say "  $($p.Url): $($_.Exception.Message)" }
            if ($n % 25 -eq 0) { Save-Kept $read $pagesFile; Say "$m`: page $n of $($todo.Count)" }
        }
    } catch { Say "$m`: $($_.Exception.Message)" }
    Save-Kept $read $pagesFile

    # Every package once, with the models of all pages it is on.
    $models = @{}; foreach ($p in $read.Values) { foreach ($k in @($p.Packages | Where-Object { $_ })) { if (-not $models[$k.Url]) { $models[$k.Url] = New-Object 'Collections.Generic.SortedSet[string]' }; [void]$models[$k.Url].Add($k.Model) } }
    Say "$m`: $($models.Count) packages$(if ($lost) { "; $lost pages gave no answer" })"; $n = 0
    $all = @(foreach ($u in @($models.Keys | Sort-Object)) {
            $n++; if ($n % 25 -eq 0) { Say "$m`: package $n of $($models.Count)" }
            try { Read-Package -Url $u -Letters $x.Ids | ForEach-Object { $_ | Add-Member -NotePropertyName Models -NotePropertyValue @($models[$u]) -PassThru } } catch { $e = $_.Exception; while ($e.InnerException) { $e = $e.InnerException }; Say "  $u`: $($e.Message)" }
        })
    foreach ($letters in $x.Ids) {
        $keep = @(Select-Entries -All $all -Letters $letters); if (-not $keep) { continue }
        Save-MonitorList -Entries $keep -File (Join-Path $ListDir "$letters.json")
    }
}
Remove-Item -LiteralPath $work -Recurse -Force -ErrorAction SilentlyContinue
