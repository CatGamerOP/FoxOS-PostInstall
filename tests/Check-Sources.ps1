<#
.SYNOPSIS
    Can the app still get everything it installs? Asks every package list, website and download address. Downloads no installer and
    changes nothing. Takes about a minute.

.DESCRIPTION
    GitHub runs this every week (.github\workflows\checks.yml) and sends an e-mail when something is gone. Run it before a release too.
      GONE      customers can't get this any more: removed from winget, address not found, or the source answers but no longer has
                what the app looks for (a renamed file, an empty folder, a changed page). The exit code is 1, also when most
                sources can't be reached.
      unclear   the server refuses or didn't answer in three tries: open the address yourself now and then
    Websites that only refuse scripts are named in one line; the app opens those in the customer's browser anyway.

.PARAMETER NoWinget
    Look the winget packages up in winget's package list on GitHub, as on a machine without winget. (GitHub's own has it: seen on
    2026-12-27.) Uses GITHUB_TOKEN when set: without it GitHub answers only 60 questions an hour.
#>
[CmdletBinding()]
param([switch]$NoWinget)
$repo = Split-Path $PSScriptRoot -Parent
foreach ($lib in 'Common', 'Hardware', 'Drivers', 'Tasks', 'Setup') { . (Join-Path $repo "PostInstall\lib\$lib.ps1") }
$tmp = Join-Path ([IO.Path]::GetTempPath()) "foxos-tests\sources-$PID"
Initialize-Environment -WorkRoot $tmp
$apps = @(Read-JsonFile "$repo\PostInstall\config\apps.json"); $settings = Read-JsonFile "$repo\PostInstall\config\settings.json"
Add-Type -AssemblyName System.Net.Http
[Net.ServicePointManager]::DefaultConnectionLimit = 12
$clock = [Diagnostics.Stopwatch]::StartNew()
$good = New-Object Collections.Generic.List[string]; $gone = New-Object Collections.Generic.List[string]; $unclear = New-Object Collections.Generic.List[string]; $refusing = New-Object Collections.Generic.List[string]
function Note { param([string]$What, [string]$State, [string]$Why = '') $line = if ($Why) { "$What - $Why" } else { $What }; switch ($State) { 'ok' { $good.Add($line) } 'gone' { $gone.Add($line) } default { $unclear.Add($line) } } }
# Runs a piece of the app that asks a source, up to three times. When it still throws: unclear if the source couldn't be reached or is
# busy, else gone (it answered, but without what the app needs).
$noAnswer = 'timed? ?out|unable to connect|could not be (resolved|established)|connection (was|that)|underlying connection|trust relationship|actively refused|connection attempt failed|request was (aborted|canceled)|protocol violation|SSL|\((401|403|407|429|5\d\d)\)|did not answer|no answer|neither service answered|busy|limit is used up'
function Try-Source {
    param([string]$What, [scriptblock]$Body)
    foreach ($pause in 0, 5, 15) {
        Start-Sleep -Seconds $pause
        try { $r = & $Body 6>$null 3>$null; Note $What 'ok' ([string]$r); return } catch { $why = $_.Exception.Message }
        if ($why -match 'refused the automated request$') { $refusing.Add($What); return }
    }
    Note $What $(if ($why -match $noAnswer) { 'unclear' } else { 'gone' }) $why
}

# Asks for addresses, all at once and up to three times, without downloading them: address -> State (ok, moved, refused, gone,
# unclear), Why, Type and, with -Read, Text. "moved" is a redirect that Windows PowerShell doesn't follow by itself; a browser does.
function Get-Answers {
    param([string[]]$Urls, [string]$Agent = $script:UA, [hashtable]$Headers = @{}, [switch]$Read)
    $out = @{}; $todo = @($Urls | Where-Object { $_ } | Select-Object -Unique)
    foreach ($pause in 0, 5, 15) {
        if (-not $todo) { break }
        Start-Sleep -Seconds $pause
        $client = New-Object Net.Http.HttpClient; $client.Timeout = [TimeSpan]::FromSeconds(40)
        [void]$client.DefaultRequestHeaders.TryAddWithoutValidation('User-Agent', $Agent)
        foreach ($h in $Headers.Keys) { [void]$client.DefaultRequestHeaders.TryAddWithoutValidation($h, [string]$Headers[$h]) }
        $kind = if ($Read) { [Net.Http.HttpCompletionOption]::ResponseContentRead } else { [Net.Http.HttpCompletionOption]::ResponseHeadersRead }
        $open = New-Object Collections.Generic.List[object]
        foreach ($u in $todo) { $open.Add([pscustomobject]@{ Url = $u; Task = $client.SendAsync((New-Object Net.Http.HttpRequestMessage([Net.Http.HttpMethod]::Get, $u)), $kind) }) }
        while ($open.Count) {
            # Each answer is closed as soon as it is there: only 12 at a time are open per server, the others wait for them.
            $x = $open[[Threading.Tasks.Task]::WaitAny([Threading.Tasks.Task[]]@($open | ForEach-Object { $_.Task }))]; [void]$open.Remove($x)
            $u = $x.Url; $t = $x.Task
            if ($t.Status -eq 'RanToCompletion') {
                $r = $t.Result; $code = [int]$r.StatusCode
                $out[$u] = [pscustomobject]@{ State = $(if ($r.IsSuccessStatusCode) { 'ok' } elseif ($code -in 404, 410) { 'gone' } elseif ($code -in 301, 302, 303, 307, 308) { 'moved' } elseif ($code -in 401, 403) { 'refused' } else { 'unclear' }); Why = "HTTP $code"; Type = [string]$r.Content.Headers.ContentType; Text = '' }
                if ($Read) { try { $out[$u].Text = $r.Content.ReadAsStringAsync().Result } catch { $out[$u].State = 'unclear'; $out[$u].Why = 'the answer broke off' } }
                $r.Dispose()
            } else {
                $e = $t.Exception; while ($e -and $e.InnerException) { $e = $e.InnerException }
                $why = if ($e) { $e.Message } else { 'no answer within 40 s' }
                $out[$u] = [pscustomobject]@{ State = $(if ($why -match 'could not be resolved|No such host') { 'gone' } else { 'unclear' }); Why = $why; Type = ''; Text = '' }
            }
        }
        $client.Dispose()
        $todo = @($todo | Where-Object { $out[$_].State -in 'gone', 'unclear' })
    }
    return $out
}

# ---------------- winget: is each package there, and its installer?
# Package -> Found ($null: couldn't be asked), Version, Urls.
function Get-PackagesFromWinget {
    param([string[]]$Ids)
    $exe = Get-WingetPath; $out = @{}; $todo = New-Object Collections.Generic.Queue[string]; foreach ($i in $Ids) { $todo.Enqueue($i) }
    $tries = @{}; $running = New-Object Collections.Generic.List[object]
    while ($todo.Count -or $running.Count) {
        while ($todo.Count -and $running.Count -lt 6) {
            $id = $todo.Dequeue(); $tries[$id]++; $file = Join-Path $tmp "$id.$($tries[$id]).txt"
            $p = Start-Process $exe -PassThru -WindowStyle Hidden -RedirectStandardOutput $file -ArgumentList "show --id `"$id`" --exact --source winget --accept-source-agreements --disable-interactivity"
            $null = $p.Handle; $running.Add([pscustomobject]@{ Id = $id; Process = $p; File = $file })
        }
        Start-Sleep -Milliseconds 100
        foreach ($r in @($running | Where-Object { $_.Process.HasExited })) {
            [void]$running.Remove($r); $code = $r.Process.ExitCode
            $text = "$(Get-Content -LiteralPath $r.File -Raw -Encoding UTF8)"
            $urls = @([regex]::Matches($text, '(?m)^\s+Installer[ -]Url:\s*(\S+)') | ForEach-Object { $_.Groups[1].Value })
            if ($code -eq 0 -and $urls) { $out[$r.Id] = [pscustomobject]@{ Found = $true; Version = [regex]::Match($text, '(?m)^Version:\s*(\S+)').Groups[1].Value; Urls = $urls; Why = ''; Portable = $text -match '(?m)^\s+Installer Type:\s*portable' } }
            elseif ($code -eq -1978335212) { $out[$r.Id] = [pscustomobject]@{ Found = $false; Version = ''; Urls = @(); Why = 'no longer in winget' } }   # 0x8A150014
            elseif ($tries[$r.Id] -lt 3) { $todo.Enqueue($r.Id) }
            else { $out[$r.Id] = [pscustomobject]@{ Found = $null; Version = ''; Urls = @(); Why = ('winget 0x{0:X8}' -f $code) } }
        }
    }
    return $out
}
function Get-PackagesFromGitHub {
    param([string[]]$Ids)
    $h = @{ Accept = 'application/vnd.github+json' }; if ($env:GITHUB_TOKEN) { $h['Authorization'] = "Bearer $env:GITHUB_TOKEN" }
    $path = @{}; foreach ($id in $Ids) { $path[$id] = 'manifests/' + $id.Substring(0, 1).ToLowerInvariant() + '/' + (@($id.Split('.') | ForEach-Object { [uri]::EscapeDataString($_) }) -join '/') }
    $lists = Get-Answers -Urls @($Ids | ForEach-Object { "https://api.github.com/repos/microsoft/winget-pkgs/contents/$($path[$_])" }) -Headers $h -Read
    $out = @{}; $file = @{}
    foreach ($id in $Ids) {
        $a = $lists["https://api.github.com/repos/microsoft/winget-pkgs/contents/$($path[$id])"]
        $versions = @(if ($a.State -eq 'ok') { ($a.Text | ConvertFrom-Json) | ForEach-Object { $_ } | Where-Object { $_.type -eq 'dir' -and $_.name -match '^v?\d' } | ForEach-Object { [string]$_.name } | Sort-Object { ConvertTo-SortableVersion ($_ -replace '^v') } -Descending })
        $out[$id] = [pscustomobject]@{ Found = $(if ($versions) { $true } elseif ($a.State -in 'ok', 'gone') { $false } else { $null }); Version = [string]($versions | Select-Object -First 1); Urls = @(); Why = $(if ($versions) { '' } elseif ($a.State -in 'ok', 'gone') { 'no longer in winget' } else { "GitHub: $($a.Why)" }) }
        if ($versions) { $file[$id] = "https://raw.githubusercontent.com/microsoft/winget-pkgs/master/$($path[$id])/$([uri]::EscapeDataString($versions[0]))/$([uri]::EscapeDataString($id)).installer.yaml" }
    }
    $texts = Get-Answers -Urls @($file.Values) -Read
    foreach ($id in $file.Keys) {
        $t = $texts[$file[$id]]
        if ($t.State -ne 'ok') { $out[$id].Found = $null; $out[$id].Why = "its description on GitHub: $($t.Why)"; continue }
        # One entry per installer. Those for this kind of PC, up to three: winget may take the .msi or the .exe.
        $list = @([regex]::Split($t.Text, '(?m)^\s*- (?=\w+:)') | ForEach-Object { $u = [regex]::Match($_, '(?m)^\s*InstallerUrl:\s*(\S+)').Groups[1].Value; if ($u) { [pscustomobject]@{ Url = $u; Arch = [regex]::Match($_, '(?m)^\s*Architecture:\s*(\S+)').Groups[1].Value } } })
        $arch = @('x64', 'neutral', 'x86' | Where-Object { $list.Arch -contains $_ }) + '' | Select-Object -First 1
        $out[$id].Urls = @($list | Where-Object { -not $arch -or $_.Arch -eq $arch } | ForEach-Object Url | Select-Object -Unique -First 3)
        $out[$id] | Add-Member NoteProperty Portable ($t.Text -match '(?m)^\s*(- )?(Nested)?InstallerType:\s*portable')
    }
    return $out
}
$packages = [ordered]@{}   # id -> who needs it
foreach ($a in $apps | Where-Object { $_.Id -and $_.Source -ne 'msstore' }) { $packages[[string]$a.Id] = $a.Name }
foreach ($b in $settings.Browsers) { foreach ($i in $b.WingetId, $b.WingetIdNoAvx2) { if ($i) { $packages[[string]$i] = $b.Name } } }
$packages[[string]$settings.Nvidia.NVCleanstallWingetId] = 'NVCleanstall'; $packages[[string]$settings.Rgb.OpenRgbWingetId] = 'OpenRGB'; $packages[[string]$settings.Rgb.PawnIoWingetId] = 'PawnIO'
$byWinget = -not $NoWinget -and (Get-WingetPath)
$found = if ($byWinget) { Get-PackagesFromWinget @($packages.Keys) } else { Get-PackagesFromGitHub @($packages.Keys) }
# The servers get winget's own name: some refuse browsers here, others refuse anything unknown.
$answers = Get-Answers -Urls @($found.Values | ForEach-Object Urls) -Agent 'winget-cli WindowsPackageManager/1.30.320 DesktopAppInstaller/Microsoft.DesktopAppInstaller v1.30.320.0'
foreach ($id in $packages.Keys) {
    $p = $found[$id]; $what = "$($packages[$id]) (winget: $id $($p.Version))"
    if ($p.Found -ne $true) { Note $what $(if ($p.Found -eq $false) { 'gone' } else { 'unclear' }) $p.Why; continue }
    # Without an installer: since version 1.30 winget refuses such a package when an ordinary account installs it with administrator rights,
    # unless it is for all accounts.
    if ($p.Portable -and -not @($apps | Where-Object { $_.Id -eq $id -and $_.Scope -eq 'machine' }).Count) { Note "$what for one account only" 'gone' 'winget 1.30 refuses it (0x8A15007D): it needs "Scope": "machine" in apps.json' }
    foreach ($u in $p.Urls) {
        $a = $answers[$u]
        if ($a.State -eq 'ok' -and $a.Type -like 'text/html*') { Note $what 'unclear' "a web page instead of the installer: $u" } else { Note $what $a.State $(if ($a.State -ne 'ok') { "$($a.Why): $u" }) }
    }
}

# ---------------- Microsoft Store packages
$store = [ordered]@{}; foreach ($a in $apps | Where-Object Source -eq 'msstore') { $store[[string]$a.Id] = $a.Name }
$store[[string]$settings.Nvidia.ControlPanelStoreId] = 'NVIDIA Control Panel'; $store[[string]$settings.Nvidia.NvidiaAppStoreId] = 'NVIDIA App'
$ask = @{}; foreach ($id in $store.Keys) { $ask[$id] = "https://storeedgefd.dsx.mp.microsoft.com/v9.0/packageManifests/${id}?market=US" }
$answers = Get-Answers -Urls @($ask.Values) -Read
foreach ($id in $store.Keys) {
    $a = $answers[$ask[$id]]; $there = $false
    if ($a.State -eq 'ok') { try { $there = (ConvertFrom-Json $a.Text).Data.PackageIdentifier -eq $id } catch { $a.State = 'unclear'; $a.Why = 'an answer that is not JSON' } }
    Note "$($store[$id]) (Microsoft Store: $id)" $(if ($there) { 'ok' } elseif ($a.State -eq 'ok') { 'gone' } else { $a.State }) $(if (-not $there) { if ($a.State -eq 'ok') { 'no longer in the Store' } else { $a.Why } })
}

# ---------------- installers the app downloads itself, the links it opens, and this app's own update
$links = [ordered]@{}   # address -> what for
$files = [ordered]@{}   # the same, but it has to be a file
foreach ($a in $apps) {
    if ($a.Download) { Try-Source "$($a.Name): newest version" { $u = Resolve-DownloadUrl -Url $a.Download; $files[$u] = $a.Name; $u } }
    if ($a.Url -match '^https?:') { $links[[string]$a.Url] = "$($a.Name): website" }
    if ($a.AfterUrl -match '^https?:') { $links[[string]$a.AfterUrl] = "$($a.Name): link in the checklist" }
}
foreach ($g in $settings.Guide) { if ($g.Url -match '^https') { $links[[string]$g.Url] = "guide step $($g.Step)" } }
foreach ($b in $settings.Browsers) { if ($b.Url) { $links[[string]$b.Url] = "$($b.Name): website" } }
foreach ($u in $settings.PostInstallGuideUrl, $settings.AmdGpuDriverUrl, $settings.Nvidia.NVCleanstallUrl, $settings.Nvidia.ControlPanelStoreUrl, $settings.Nvidia.DriverPageUrl, $settings.Nvidia.NvidiaAppUrl, $settings.Rgb.OpenRgbReleasesUrl, $settings.Rgb.PawnIoUrl, $script:IntelWifiDownloadUrl, $script:IntelMeDownloadUrl) { $links[[string]$u] = 'link in the app' }
foreach ($l in $settings.Credits.Links) { if ($l.Url -notmatch 'discord\.gg') { $links[[string]$l.Url] = "link to $($l.Name)" } }
foreach ($a in $apps | Where-Object GitHub) {
    Try-Source "$($a.Name) (GitHub: $($a.GitHub))" {
        $rel = Get-GitHubRelease -Repo $a.GitHub
        $x = @($rel.assets | Where-Object { [string]$_.name -match $a.Asset }) | Select-Object -First 1
        if (-not $x) { throw "release $($rel.tag_name) has no file like $($a.Asset)" }
        if (-not (Get-DigestSha256 $x.digest)) { throw "GitHub gives no SHA-256 for $($x.name): the app would refuse it" }
        $files[[string]$x.browser_download_url] = $a.Name; $rel.tag_name
    }
}
Try-Source "this app's own update" {
    $r = Get-LatestRelease -Config $settings.Update; $x = @($r.assets | Where-Object name -eq $settings.Update.Asset) | Select-Object -First 1
    if (-not $x) { throw "release $($r.tag_name) has no $($settings.Update.Asset): no copy can update itself" }
    if (-not (Get-DigestSha256 $x.digest)) { throw 'GitHub gives no SHA-256 for it: no copy from 1.4.1 on would update itself' }
    $script:Own = @{ Tag = $r.tag_name; Digest = $x.digest }
    $files[[string]$x.browser_download_url] = "this app's update package"; $r.tag_name
}
Try-Source "the same on GitHub's page, for when its API refuses" {
    $x = @(Get-ReleasePageAssets -Repo $settings.Update.Repo -Tag $script:Own.Tag | Where-Object name -eq $settings.Update.Asset) | Select-Object -First 1
    if (-not $x -or $x.digest -ne $script:Own.Digest) { throw "the page of $($script:Own.Tag) looks different than the app expects: it names '$($x.digest)'" }
    $script:Own.Tag
}

# ---------------- driver sources
foreach ($c in @('GTX 1080', '1B80'), @('RTX 4070', '2786'), @('GTX 760', '1187')) {
    Try-Source "NVIDIA's driver for a $($c[0])" {
        $d = Get-NvidiaCardDriver -PnpId "PCI\VEN_10DE&DEV_$($c[1])&SUBSYS_00001043"
        if (-not $d) { throw $(if ([string](Get-Content -LiteralPath $script:LogFile -Tail 1) -match "NVIDIA didn't say which driver fits this card: (.+)$") { $Matches[1] } else { 'NVIDIA answers, but not in a way the app understands' }) }
        if ([bool]$d.Ended -ne ($c[0] -like 'GTX*')) { throw "unexpected: $($d.Version) is called '$($d.Name)'" }
        $files[$d.Url] = "NVIDIA driver $($d.Version)"; "$($d.Version) $($d.Name)"
    }
}
Try-Source 'NVIDIA drivers in the FoxOS Google Drive folder' {
    $d = @(Get-NvidiaDriveDrivers -FolderId $settings.Nvidia.DriveFolderId); if (-not $d) { throw 'the folder is empty' }
    $u = "https://drive.usercontent.google.com/download?id=$($d[0].Id)&export=download"; $a = (Get-Answers -Urls $u -Read)[$u]
    if ($a.State -ne 'ok') { throw "$($d[0].Name): $($a.Why)" }
    if ($a.Type -like 'text/html*' -and $a.Text -notmatch '<input type="hidden" name="id"') { throw "$($d[0].Name): $(if ($a.Text -match 'Too many users|quota') { 'its download limit is used up for now' } else { 'a page that the app does not know' })" }
    @($d | ForEach-Object Version) -join ', '
}
# The app only starts drivers whose SHA-256 is on its list: a new one in the folder that isn't, no customer gets.
$known = @()
Try-Source 'the list of FoxOS drivers on GitHub' { $script:known = @(Get-WebJson -Url $settings.Nvidia.KnownDriversUrl | ForEach-Object { $_ }); if (-not $script:known.Count) { throw 'it is empty' }; "$($script:known.Count) drivers" }
$inFolder = @(try { Get-NvidiaDriveDrivers -FolderId $settings.Nvidia.DriveFolderId -Known $known } catch { })
if ($known.Count) { foreach ($m in $inFolder | Where-Object { -not $_.Sha256 }) { Note "$($m.Name) in the FoxOS Google Drive folder" 'gone' 'the app does not offer it: its SHA-256 is not on the list. Drag the file onto tools\Add NVIDIA driver.bat, or delete it from the folder' } }
Try-Source 'AMD chipset software (amd.com)' { $d = Get-AmdChipsetDriver; $a = (Get-Answers -Urls $d.Url -Headers $d.Headers)[$d.Url]; if ($a.State -ne 'ok' -or $a.Type -like 'text/html*') { throw "$($d.Url): $($a.Why)" }; $d.Version }
Try-Source 'board drivers from asus.com' { $d = @(Get-AsusDrivers -Product 'ROG STRIX B650E-F GAMING WIFI'); if ($d.Count -lt 5) { throw "only $($d.Count) drivers" }; $files[$d[0].Url] = 'ASUS driver'; "$($d.Count) drivers" }
Try-Source 'board drivers from asrock.com' { $d = @(Get-AsrockDrivers -Product 'B650M Pro RS' -CpuVendor 'AMD'); if ($d.Count -lt 3) { throw "only $($d.Count) drivers" }; $files[$d[0].Url] = 'ASRock driver'; "$($d.Count) drivers" }
Try-Source 'board drivers from gigabyte.com' { $d = @(Get-GigabyteDrivers -Product 'B650 AORUS ELITE AX' -Version '1.0'); if ($d.Count -lt 3) { throw "only $($d.Count) drivers" }; "$($d.Count) drivers" }
Try-Source 'Microsoft Update Catalog' {
    $q = 'PCI\VEN_10EC&DEV_8125'; $r = (Search-UpdateCatalog -Query $q)[$q]
    if (-not $r) { throw 'busy or not answering' }
    if (-not @($r.Rows).Count) { throw 'found nothing for a common network chip' }
    "$($r.Total) drivers for a common network chip"
}
# Monitors: the lists on GitHub, and 30 packages of each maker, others every week. Makers rename a file now and then; when many are gone, the list
# has to be made anew.
foreach ($p in $settings.Monitors.Makers.PSObject.Properties) { $links[[string]$p.Value.Url] = "support page for $($p.Value.Name) monitors" }
foreach ($f in Get-ChildItem -LiteralPath "$repo\monitors" -Filter *.json -ErrorAction SilentlyContinue) {
    Try-Source "monitor drivers: the list $($f.Name) on GitHub" { $l = @(Get-WebJson -Url ($settings.Monitors.ListUrl -f $f.BaseName) | ForEach-Object { $_ }); if (-not $l.Count) { throw 'it is empty' }; "$($l.Count) packages" }
    $all = @(Read-JsonFile $f.FullName | ForEach-Object { $_ } | ForEach-Object Url | Select-Object -Unique); $week = [int][math]::Floor((Get-Date).ToUniversalTime().Subtract([datetime]'2026-01-01').TotalDays / 7)
    $some = @(for ($i = 0; $i -lt [math]::Min(30, $all.Count); $i++) { $all[($week * 30 + $i) % $all.Count] })
    $a = Get-Answers -Urls $some; $lost = @($some | Where-Object { $a[$_].State -eq 'gone' }); $busy = @($some | Where-Object { $a[$_].State -in 'unclear', 'refused' })
    $what = "monitor drivers of $($settings.Monitors.Makers.($f.BaseName).Name) ($($f.BaseName)): $($lost.Count) of $($some.Count) gone"
    if ($lost.Count -gt $some.Count / 5) { Note $what 'gone' "make the list anew with tools\Update-MonitorList.ps1: $($lost[0])" } elseif ($busy.Count -gt $some.Count / 2) { Note $what 'unclear' "$($a[$busy[0]].Why): $($busy[0])" } else { Note $what 'ok' }
}
Try-Source 'time zone' { $z = Get-TimeZoneFromIp; if (-not $z) { throw 'neither service answered' }; $z.WindowsId }

# ---------------- ask for all of these addresses
$answers = Get-Answers -Urls @(@($files.Keys) + @($links.Keys) | Select-Object -Unique)
foreach ($u in $files.Keys) { $a = $answers[$u]; if ($a.State -eq 'ok' -and $a.Type -like 'text/html*') { Note $files[$u] 'unclear' "a web page instead of a file: $u" } else { Note $files[$u] $a.State "$($a.Why): $u" } }
foreach ($u in $links.Keys) { $a = $answers[$u]; if ($a.State -eq 'refused') { $refusing.Add($links[$u] -replace ': website$') } else { Note $links[$u] $(if ($a.State -eq 'moved') { 'ok' } else { $a.State }) "$($a.Why): $u" } }
$invites = [ordered]@{}; foreach ($u in @($settings.SupportUrl) + @($settings.Credits.Links | ForEach-Object Url)) { if ($u -match 'discord\.gg/(\w+)') { $invites["https://discord.com/api/v10/invites/$($Matches[1])"] = [string]$u } }
$answers = Get-Answers -Urls @($invites.Keys) -Read
foreach ($u in $invites.Keys) {
    $a = $answers[$u]; $until = ''
    if ($a.State -eq 'ok') { try { $until = [string](ConvertFrom-Json $a.Text).expires_at } catch { $a.State = 'unclear'; $a.Why = 'an answer that is not JSON' } }
    if ($until) { Note "Discord invite $($invites[$u])" 'gone' "it stops working on $until - make one that never expires" } else { Note "Discord invite $($invites[$u])" $a.State $a.Why }
}

# ---------------- result
Remove-Item -LiteralPath $tmp -Recurse -Force -ErrorAction SilentlyContinue
$blind = $unclear.Count -gt $good.Count
$title = if ($gone.Count) { "$($gone.Count) of $($good.Count + $gone.Count + $unclear.Count) sources are gone" } elseif ($blind) { "Most sources could not be reached ($($unclear.Count) of $($good.Count + $unclear.Count)): nothing was checked" } else { "Nothing is gone ($($good.Count) sources fine, $($unclear.Count) unclear)" }
Write-Host ''; Write-Host "$title - $([int]$clock.Elapsed.TotalSeconds) s, packages looked up with $(if ($byWinget) { 'winget' } else { 'GitHub' })" -ForegroundColor $(if ($gone.Count -or $blind) { 'Red' } else { 'Green' })
foreach ($l in $gone) { Write-Host "GONE     $l" -ForegroundColor Red }
foreach ($l in $unclear) { Write-Host "unclear  $l" -ForegroundColor Yellow }
$refusing = @($refusing | Select-Object -Unique) -join ', '
if ($refusing) { Write-Host "Websites that refuse scripts, as always: $refusing" -ForegroundColor DarkGray }
if ($VerbosePreference -ne 'SilentlyContinue') { foreach ($l in $good) { Write-Host "ok       $l" -ForegroundColor DarkGray } }
if ($env:GITHUB_STEP_SUMMARY) {
    $md = @("## $title") + $(if ($gone.Count) { '', '**Gone: customers can''t get these any more**', '' + ($gone | ForEach-Object { "- $_" }) }) + $(if ($unclear.Count) { '', 'Unclear (the server refuses scripts or did not answer): open them yourself now and then', '' + ($unclear | ForEach-Object { "- $_" }) }) + $(if ($refusing) { '', "Websites that refuse scripts, as always: $refusing" })
    Add-Content -LiteralPath $env:GITHUB_STEP_SUMMARY -Value $md -Encoding UTF8
}
exit [int]($gone.Count -gt 0 -or $blind)
