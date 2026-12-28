<#
.SYNOPSIS
    Makes the lists that tell FoxOS Post-Install which package on a monitor maker's website is for which monitor: monitors\<maker>.json.

.DESCRIPTION
    Windows knows a monitor only by an ID like AUS27FD, and no maker's website can be asked for that. So this reads the support pages of the
    makers, looks once into every package it finds there, and writes down for which monitors it is and what its color profile is. The app
    reads the lists from GitHub and downloads the packages from the makers: nothing of theirs is copied here.
    Nothing is started or installed. It asks one page after the other, so the first time takes up to an hour for a maker; what it has read
    is kept (-Cache), so later it only looks at what is new. Start it for several makers at once in windows of their own.
    Afterwards: look at the changes in monitors\ (git diff), run tests\Run-Tests.ps1 -Only Config, and put them on GitHub.
    The websites of Gigabyte (AORUS), Acer, Dell and some others refuse programs. A package of theirs can be added by hand: open the
    monitor's support page in a browser, copy the address behind its Download button into tools\monitor-addresses.txt, and run this with
    -Maker ByHand.

.PARAMETER Maker
    One or more of the makers below. Left out: all, one after the other.

.PARAMETER Days
    Pages that were read in the last so many days aren't read again.

.PARAMETER Pages
    At most so many pages of each maker, to try it out.

.EXAMPLE
    powershell -ExecutionPolicy Bypass -File tools\Update-MonitorList.ps1 -Maker ASUS, LG
#>
[CmdletBinding()]
param(
    [string[]]$Maker,
    [int]$Days = 60,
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
# The text of a page, '' when it isn't there. A site that refuses three times in a row doesn't want programs: that ends this maker.
# -From: the page of the site that links it (some only answer then).
function Get-Page {
    param([Parameter(Mandatory)][string]$Url, [int]$PauseMs = 500, [string]$From)
    Start-Sleep -Milliseconds $PauseMs
    for ($try = 1; $try -le 3; $try++) {
        try {
            $q = New-Object Net.Http.HttpRequestMessage([Net.Http.HttpMethod]::Get, $Url); if ($From) { $q.Headers.Referrer = [uri]$From }
            $r = $script:Client.SendAsync($q).GetAwaiter().GetResult(); $code = [int]$r.StatusCode
            if ($r.IsSuccessStatusCode) { $script:Refused = 0; return $r.Content.ReadAsStringAsync().GetAwaiter().GetResult() }
            if ($code -in 401, 403, 429) { $script:Refused++; if ($script:Refused -ge 3) { throw [InvalidOperationException]"$(([uri]$Url).Host) refuses programs ($code)" }; Start-Sleep -Seconds 20; continue }
            if ($code -lt 500) { return '' }
        } catch [InvalidOperationException] { throw } catch { if ($try -eq 3) { Say "  $Url`: $($_.Exception.Message)" } }
        Start-Sleep -Seconds (5 * $try)
    }
    return ''
}
# Is there something at this address?
function Test-Address {
    param([Parameter(Mandatory)][string]$Url)
    Start-Sleep -Milliseconds 200
    try { $r = $script:Client.GetAsync($Url, [Net.Http.HttpCompletionOption]::ResponseHeadersRead).GetAwaiter().GetResult(); $ok = $r.IsSuccessStatusCode; $r.Dispose(); return $ok } catch { return $false }
}
# What monitors call themselves, from a public collection (github.com/linuxhw/EDID): Id, Name and Inch of those that begin with -Letters.
function Get-KnownMonitors {
    param([Parameter(Mandatory)][string]$Letters)
    if (-not $script:Collection) { $script:Collection = Get-Page 'https://raw.githubusercontent.com/linuxhw/EDID/master/DigitalDisplay.md' }
    foreach ($m in [regex]::Matches($script:Collection, "(?m)^\|[^|]*\| ($Letters[0-9A-F]{4}) \| ([^|]*?) *\|[^|]*\| *([\d.]*) *\|")) { [pscustomobject]@{ Id = $m.Groups[1].Value; Name = $m.Groups[2].Value.Trim(); Inch = [double]("0$($m.Groups[3].Value)") } }
}
# A web address as a browser would write it: no spaces, tabs or line breaks, &amp; as &.
function ConvertTo-CleanUrl { param([string]$Url) return ([Net.WebUtility]::HtmlDecode($Url) -replace '[\t\r\n]', '').Trim() -replace ' ', '%20' }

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
            foreach ($m in [regex]::Matches((Get-Page 'https://www.lg.com/uk/sitemap-cs.xml'), 'https://www\.lg\.com/uk/support/product-support/cs-((?:1[789]|[234]\d)(?:G[LNPQRSX]|MK|ML|MP|MQ|MR|MS|B[KLNPQR]|U[KLMNPQSR]|Q[NPS]|W[KLNPQR]|SR|EA|EB|MB|CB|HQ|HK|UM|UD|UC|UB|EN|MT)\d{2,3}[A-Z]{0,3})-[A-Z]{1,3}\.[A-Z0-9]+/')) {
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
            foreach ($m in [regex]::Matches((Get-Page 'https://www.samsung.com/uk/support/sitemap.xml'), 'https://www\.samsung\.com/uk/support/model/(L[SCFU]\d{2}[A-Z0-9]+)/')) {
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
                foreach ($m in [regex]::Matches((Get-Page "https://www.aoc.com/sitemap-$region.xml"), 'https://www\.aoc\.com/[^<\s]*?monitors/([a-z0-9_\-]+)(?=[<\s"])')) {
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
            $seen = @{}
            foreach ($top in 'https://www.usa.philips.com/prx/sitemap-B2C-en_US-products-index.xml', 'https://www.philips.co.uk/prx/sitemap-B2C-en_GB-products-index.xml') {
                foreach ($map in [regex]::Matches((Get-Page $top), '<loc>([^<]+)</loc>')) {
                    foreach ($m in [regex]::Matches((Get-Page $map.Groups[1].Value), 'https://www\.(?:usa\.philips\.com|philips\.co\.uk)/c-p/([A-Z0-9]+)_(\d\d)/[a-z0-9\-]*monitor[a-z0-9\-]*/support')) {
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
            foreach ($l in Get-Content -LiteralPath (Join-Path $PSScriptRoot 'monitor-addresses.txt') -Encoding UTF8) { if ($l -match '^\s*([^#\t][^\t]*?)\s*\t\s*(https://\S+)\s*$') { @{ Model = $Matches[1]; Url = $Matches[2] } } }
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

# Is a color profile only what Windows assumes anyway (sRGB), or none for a screen at all? Then there is no use in adding it alone.
function Test-UselessProfile {
    param([Parameter(Mandatory)][string]$Path)
    $b = [IO.File]::ReadAllBytes($Path); $text = { param($At) [Text.Encoding]::ASCII.GetString($b, $At, 4) }
    if ($b.Length -lt 132 -or (& $text 36) -ne 'acsp' -or (& $text 12) -ne 'mntr') { return $true }
    $u32 = { param($At) [uint32](([uint32]$b[$At] -shl 24) + ([uint32]$b[$At + 1] -shl 16) + ([uint32]$b[$At + 2] -shl 8) + $b[$At + 3]) }
    $srgb = @{ rXYZ = 0.4361, 0.2225, 0.0139; gXYZ = 0.3851, 0.7169, 0.0971; bXYZ = 0.1431, 0.0606, 0.7141 }; $same = 0
    for ($i = 0; $i -lt (& $u32 128) -and $i -lt 60; $i++) {
        $k = & $text (132 + 12 * $i); if (-not $srgb[$k]) { continue }
        $o = & $u32 (136 + 12 * $i); $near = $true; for ($n = 0; $n -lt 3; $n++) { if ([math]::Abs((& $u32 ($o + 8 + 4 * $n)) / 65536 - $srgb[$k][$n]) -gt 0.004) { $near = $false } }
        if ($near) { $same++ }
    }
    return $same -eq 3
}

# What a package is for: one entry per .inf with monitors of this maker. Nothing in it is started.
function Read-Package {
    param([Parameter(Mandatory)][string]$Url, [string[]]$Letters)
    $dir = Join-Path $work 'one'; if (Test-Path -LiteralPath $dir) { Remove-Item -LiteralPath $dir -Recurse -Force }; [void][IO.Directory]::CreateDirectory($dir)
    $r = $script:Client.GetAsync($Url, [Net.Http.HttpCompletionOption]::ResponseHeadersRead).GetAwaiter().GetResult()
    try {
        if (-not $r.IsSuccessStatusCode) { throw "HTTP $([int]$r.StatusCode)" }
        if ($r.Content.Headers.ContentLength -gt 60MB) { return }   # a program or a manual, no driver
        $bytes = $r.Content.ReadAsByteArrayAsync().GetAwaiter().GetResult()
    } finally { $r.Dispose() }
    # (Named as the app will name it. If that isn't what it is, the app couldn't open it either.)
    $file = Join-Path $dir (Get-MonitorFileName ([pscustomobject]@{ Url = $Url; Ids = @('X') })); [IO.File]::WriteAllBytes($file, $bytes)
    $plan = Get-DriverInstallPlan -File $file -Category 'Monitor' -PreferInf 6>$null
    if ($plan.Kind -ne 'Inf') { return }
    foreach ($inf in @(Read-InfFolders -Folders $plan.Folders)) {
        $ids = @($inf.Ids | Where-Object { $_ -match '^MONITOR\\([A-Z]{3})[0-9A-F]{4}$' -and $Letters -contains $Matches[1] } | ForEach-Object { $_.Substring(8) } | Sort-Object)
        if (-not $ids) { continue }
        $name = Get-InfColorProfile -Path $inf.Path -HardwareId "MONITOR\$($ids[0])"; $sdr = [bool]$name
        if (-not $name) { $name = Get-InfColorProfile -Path $inf.Path -HardwareId "MONITOR\$($ids[0])" -Hdr }
        $icm = if ($name) { Join-Path (Split-Path $inf.Path -Parent) $name }; if ($icm -and -not (Test-Path -LiteralPath $icm)) { $icm = $null; $name = '' }
        $driver = -not (Get-MonitorInfProblem $inf.Path) -and (Test-InCatalog $inf.Path)
        if (-not $driver -and (-not $icm -or -not $sdr -or (Test-UselessProfile $icm))) { continue }
        $s = Read-InfSections -Path $inf.Path
        $says = @($s.Keys | Where-Object { $_ -notmatch '\.nt(x86|ia64|arm)' } | ForEach-Object { $s[$_] } | Where-Object { $_ -match '=' -and $_ -match "MONITOR\\($($ids -join '|'))\b" -and $_ -notmatch '^ExcludeFromSelect' } | ForEach-Object { (($_ -replace '=.*$', '').Trim(' ', "`t", '"') -replace '\s*[\(\[_\-]\s*(HDMI|DP|Display ?Port|DVI|D-?SUB|VGA|Analog|Digital|USB.?C|Type.?C|TB|Thunderbolt|mDP)\b.*$', '').Trim() } | Where-Object { $_ } | Select-Object -Unique -First 4)
        [ordered]@{ Url = $Url; Version = $inf.Version; Date = $(if ($inf.Date) { $inf.Date.ToString('yyyy-MM-dd', [Globalization.CultureInfo]::InvariantCulture) } else { '' }); Driver = $driver; Profile = $name; ProfileSha256 = $(if ($icm) { (Get-FileHash -LiteralPath $icm -Algorithm SHA256).Hash.ToLowerInvariant() } else { '' }); Says = $says; Ids = $ids }
    }
}

# ---------------------------------------------------------------- one maker after the other

function Read-Kept { param($File) $h = @{}; if (Test-Path -LiteralPath $File) { foreach ($p in (Read-JsonFile $File).PSObject.Properties) { $h[$p.Name] = $p.Value } }; return $h }
function Save-Kept { param($Table, $File) [void][IO.Directory]::CreateDirectory((Split-Path $File -Parent)); [IO.File]::WriteAllText($File, ($Table | ConvertTo-Json -Depth 6 -Compress), (New-Object Text.UTF8Encoding($false))) }

if (-not $Maker) { $Maker = @($makers.Keys) }
foreach ($m in $Maker) { if (-not $makers.Contains($m)) { throw "'$m' isn't one of the makers: $(@($makers.Keys) -join ', ')" } }
foreach ($m in $Maker) {
    $x = $makers[$m]; $script:Refused = 0; $pagesFile = Join-Path $Cache "$m-pages.json"; $packFile = Join-Path $Cache "$m-packages.json"
    $read = Read-Kept $pagesFile; $packs = Read-Kept $packFile; $old = (Get-Date).AddDays(-$Days)
    try {
        Say "$m`: which pages are there?"
        $list = @(& $x.List | Select-Object -First $Pages); $todo = @($list | Where-Object { -not $read[$_.Url] -or [datetime]$read[$_.Url].Read -lt $old })
        Say "$m`: $($list.Count) pages, $($todo.Count) to read"
        $n = 0
        foreach ($p in $todo) {
            $n++; $found = @(if ($x.Read) { $text = Get-Page $p.Url -From $x.From; if ($text) { & $x.Read $text $p } } elseif (Test-Address $p.Url) { $p })
            $read[$p.Url] = [pscustomobject]@{ Read = (Get-Date).ToString('s'); Packages = @($found | ForEach-Object { [pscustomobject]@{ Model = $_.Model; Url = $_.Url } }) }
            if ($n % 25 -eq 0) { Save-Kept $read $pagesFile; Say "$m`: page $n of $($todo.Count)" }
        }
    } catch { Say "$m`: $($_.Exception.Message)" }
    Save-Kept $read $pagesFile

    # Every package once, with the models of all pages it is on.
    $models = @{}; foreach ($p in $read.Values) { foreach ($k in @($p.Packages | Where-Object { $_ })) { if (-not $models[$k.Url]) { $models[$k.Url] = New-Object 'Collections.Generic.SortedSet[string]' }; [void]$models[$k.Url].Add($k.Model) } }
    $new = @($models.Keys | Where-Object { -not $packs.ContainsKey($_) }); Say "$m`: $($models.Count) packages, $($new.Count) to look into"
    $n = 0
    foreach ($u in $new) {
        $n++; Start-Sleep -Milliseconds 300
        try { $packs[$u] = @(Read-Package -Url $u -Letters $x.Ids | ForEach-Object { [pscustomobject]$_ }) } catch { Say "  $u`: $($_.Exception.Message)" }
        if ($n % 25 -eq 0) { Save-Kept $packs $packFile; Say "$m`: package $n of $($new.Count)" }
    }
    Save-Kept $packs $packFile

    # The list: for each monitor the newest package of every model that uses its ID.
    $all = foreach ($u in $models.Keys) { foreach ($e in @($packs[$u] | Where-Object { $_ })) { $e | Add-Member -NotePropertyName Name -NotePropertyValue "$(if ($m -ne 'ByHand') { "$m " })$(@($models[$u] | Select-Object -First 3) -join ' / ')" -Force -PassThru } }
    foreach ($letters in $x.Ids) {
        $mine = @($all | Where-Object { @($_.Ids | Where-Object { $_.StartsWith($letters) }).Count } | Sort-Object @{ e = { $_.Driver }; Descending = $true }, @{ e = { $_.Date }; Descending = $true }, @{ e = { $_.Url } })
        $have = @{}; $keep = @(foreach ($e in $mine) {
                $keys = @(foreach ($i in $e.Ids) { "$i $(@($e.Says)[0])" }); if (-not @($keys | Where-Object { -not $have[$_] }).Count) { continue }
                foreach ($k in $keys) { $have[$k] = 1 }; $e })
        if (-not $keep) { continue }
        $lines = @($keep | Sort-Object @{ e = { @($_.Ids)[0] } }, @{ e = { $_.Name } } | ForEach-Object { $_ | Select-Object Name, Says, Ids, Url, Version, Date, Driver, Profile, ProfileSha256 | ConvertTo-Json -Compress })
        [void][IO.Directory]::CreateDirectory($ListDir)
        [IO.File]::WriteAllText((Join-Path $ListDir "$letters.json"), "[`r`n  " + ($lines -join ",`r`n  ") + "`r`n]`r`n", (New-Object Text.UTF8Encoding($false)))
        Say "$m`: monitors\$letters.json has $($keep.Count) packages for $(@($keep | ForEach-Object Ids | Select-Object -Unique).Count) monitors, $(@($keep | Where-Object { -not $_.Driver }).Count) of them only with a color profile"
    }
}
Remove-Item -LiteralPath $work -Recurse -Force -ErrorAction SilentlyContinue
