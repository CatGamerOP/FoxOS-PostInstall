# Individual setup tasks: time zone, browsers, NVIDIA, apps, OpenRGB/PawnIO, app debloat scripts.
# Windows PowerShell 5.1 compatible. Keep this file ASCII-only.

function Expand-PathList {
    param($Paths)
    return @($Paths | Where-Object { $_ } | ForEach-Object { [Environment]::ExpandEnvironmentVariables($_) })
}

function Test-AnyPath {
    param($Paths)
    foreach ($p in (Expand-PathList $Paths)) { if (Test-Path -LiteralPath $p) { return $true } }
    return $false
}

function Get-DesktopPath {
    param([string]$Relative)
    if (-not $Relative) { return $null }
    return (Join-Path $script:DesktopDir $Relative)
}

# ---------------------------------------------------------------- time zone

function Convert-IanaToWindowsTimeZone {
    param([Parameter(Mandatory)][string]$Iana)
    try {
        if (-not ('PostInstall.Icu' -as [type])) {
            Add-Type -Namespace PostInstall -Name Icu -MemberDefinition @'
[DllImport("icu.dll", CharSet = CharSet.Unicode)]
public static extern int ucal_getWindowsTimeZoneID(string id, int len, System.Text.StringBuilder winid, int winidCapacity, ref int status);
'@
        }
        $sb = New-Object System.Text.StringBuilder 128
        $st = 0
        $n = [PostInstall.Icu]::ucal_getWindowsTimeZoneID($Iana, $Iana.Length, $sb, 128, [ref]$st)
        if ($st -le 0 -and $n -gt 0) { return $sb.ToString() }
    } catch {}
    return $null
}

# Looks up the time zone of this internet connection (IP geolocation) and maps it to a Windows id.
function Get-TimeZoneFromIp {
    $iana = $null
    try { $t = (Get-WebText -Url 'https://ipapi.co/timezone/' -TimeoutSec 8).Trim(); if ($t -match '^[A-Za-z_]+(/[A-Za-z0-9_+\-]+)+$') { $iana = $t } } catch {}
    if (-not $iana) {
        try { $j = Invoke-RestMethod -Uri 'http://ip-api.com/json/?fields=status,timezone' -TimeoutSec 8; if ($j.status -eq 'success') { $iana = $j.timezone } } catch {}
    }
    if (-not $iana) { return $null }
    $win = Convert-IanaToWindowsTimeZone -Iana $iana
    if (-not $win) { return $null }
    return [pscustomobject]@{ Iana = $iana; WindowsId = $win }
}

function Set-SystemTimeZone {
    param([Parameter(Mandatory)][string]$Id)
    $cur = (Get-TimeZone).Id
    if ($cur -eq $Id) { Add-Result -Task 'Time zone' -Status Skipped -Detail "already $Id"; return }
    if ($script:IsDryRun) { Write-Log "would set time zone $cur -> $Id" 'Dry'; Add-Result -Task 'Time zone' -Status OK -Detail 'dry run'; return }
    try { Set-TimeZone -Id $Id -ErrorAction Stop; Add-Result -Task 'Time zone' -Status OK -Detail $Id }
    catch { Add-Result -Task 'Time zone' -Status Failed -Detail $_.Exception.Message }
}

function Sync-SystemClock {
    if ($script:IsDryRun) { Write-Log 'would start w32time and resync the clock' 'Dry'; Add-Result -Task 'Clock sync' -Status OK -Detail 'dry run'; return }
    try {
        $svc = Get-Service -Name w32time -ErrorAction Stop
        if ($svc.StartType -eq 'Disabled') { Set-Service -Name w32time -StartupType Manual }
        if ($svc.Status -ne 'Running') { Start-Service -Name w32time -ErrorAction Stop; Start-Sleep -Seconds 2 }
        $out = & w32tm.exe /resync /force 2>&1 | Out-String
        if ($LASTEXITCODE -eq 0) { Add-Result -Task 'Clock sync' -Status OK -Detail (Get-Date -Format 'yyyy-MM-dd HH:mm:ss') }
        else { Add-Result -Task 'Clock sync' -Status Failed -Detail ($out.Trim() -replace '\s+', ' ') }
    } catch { Add-Result -Task 'Clock sync' -Status Failed -Detail $_.Exception.Message }
}

# ---------------------------------------------------------------- browsers

function Install-Browser {
    param([Parameter(Mandatory)]$Browser, [Parameter(Mandatory)]$Hw)
    $name = $Browser.Name
    Write-Log "Browser: $name" 'Step'
    if (Test-AnyPath $Browser.DetectPaths) { Add-Result -Task $name -Status Skipped -Detail 'already installed'; return $true }

    $wingetId = $Browser.WingetId
    if ($Browser.WingetIdNoAvx2 -and -not $Hw.CpuHasAvx2) { $wingetId = $Browser.WingetIdNoAvx2 }
    $local = if ($Browser.LocalFilter) { Find-DesktopFile -Folder 'Browsers' -Filter $Browser.LocalFilter } else { $null }

    if ($local -and -not $Browser.PreferWinget) {
        Write-Log "Using installer from the Browsers folder: $local"
        $code = Invoke-Program -FilePath $local -Arguments $Browser.LocalArgs -TimeoutMinutes 15
        if ($script:IsDryRun) { Add-Result -Task $name -Status OK -Detail 'dry run (Browsers folder)'; return $true }
        for ($i = 0; $i -lt 15 -and -not (Test-AnyPath $Browser.DetectPaths); $i++) { Start-Sleep -Seconds 2 }
        if (Test-AnyPath $Browser.DetectPaths) { Add-Result -Task $name -Status OK -Detail 'from Browsers folder'; return $true }
        Write-Log "The Browsers folder installer did not finish (exit code $code) - trying winget." 'Warn'
    }
    # (as an entry of apps.json, so that winget's OK is checked: the browser has to be there)
    $app = [pscustomobject]@{ Name = $name; Id = $wingetId; Url = [string]$Browser.Url; Detect = $Browser.DetectPaths }
    if ($wingetId -and (Install-WingetPackage -Id $wingetId -Name $name -App $app)) { return $true }
    if ($local -and $Browser.PreferWinget) {
        Write-Log 'Opening the installer from the Browsers folder - please click through it.' 'Warn'
        $code = Invoke-Program -FilePath $local -TimeoutMinutes 20
        Clear-TaskResult -Task $name   # what winget said doesn't matter any more
        if ($code -eq 0 -and -not $script:IsDryRun) {
            for ($i = 0; $i -lt 15 -and -not (Test-AnyPath $Browser.DetectPaths); $i++) { Start-Sleep -Seconds 2 }
            if (-not (Test-AnyPath $Browser.DetectPaths)) { Add-Result -Task $name -Status Failed -Detail 'its installer was closed before it was done' -Url ([string]$Browser.Url); return $false }
        }
        Complete-InstallerResult -Name $name -Code $code -Interactive -Url ([string]$Browser.Url)
        return ($code -eq 0)
    }
    if (-not $wingetId) { Add-Result -Task $name -Status Failed -Detail 'its installer is missing' -Url ([string]$Browser.Url) }
    return $false
}

function Invoke-BrowserTweaks {
    param([Parameter(Mandatory)]$Browser)
    if (-not (Test-AnyPath $Browser.DetectPaths) -and -not $script:IsDryRun) { Add-Result -Task "$($Browser.Name) tweaks" -Status Skipped -Detail 'browser not installed'; return }
    foreach ($rel in @($Browser.TweakScripts)) {
        if (-not $rel) { continue }
        $path = Get-DesktopPath $rel
        $label = "$($Browser.Name) tweak: $([IO.Path]::GetFileName($rel))"
        if (-not (Test-Path -LiteralPath $path)) { Add-Result -Task $label -Status Skipped -Detail 'script not found on Desktop'; continue }
        Write-Log $label 'Step'
        Add-ScriptResult -Task $label -Done (Invoke-DesktopScript -Path $path)
    }
    if ($Browser.Key -eq 'firefox' -and -not $script:IsDryRun) { Remove-MozillaMaintenanceService }
}

# Result of a script from the Desktop folders (what Invoke-DesktopScript returned). -Hidden: it ran without a window.
function Add-ScriptResult {
    param([Parameter(Mandatory)][string]$Task, $Done, [string]$Detail = '', [switch]$Hidden)
    if ($null -eq $Done) { Add-Result -Task $Task -Status Manual -Detail $(if ($Hidden) { "it didn't finish - restart the PC, then tick it again in FoxOS Post-Install" } else { 'it is still running - look for its window' }) }
    elseif ($Done) { Add-Result -Task $Task -Status OK -Detail $Detail }
    else { Add-Result -Task $Task -Status Failed -Detail 'the script reported an error' }
}

# "!Firefox Debloat.bat" opens the uninstaller of Mozilla's maintenance service, which then waits for clicks. Closed, and done silently.
function Remove-MozillaMaintenanceService {
    $exe = "${env:ProgramFiles(x86)}\Mozilla Maintenance Service\Uninstall.exe"
    if (-not (Test-Path -LiteralPath $exe)) { return }
    $window = { Get-Process -ErrorAction SilentlyContinue | Where-Object { $_.MainWindowTitle -like 'Mozilla Maintenance Service Uninstall*' } }
    for ($i = 0; $i -lt 10 -and -not (& $window); $i++) { Start-Sleep -Milliseconds 500 }
    & $window | Stop-Process -Force -ErrorAction SilentlyContinue
    [void](Invoke-Program -FilePath $exe -Arguments '/S' -Hidden -TimeoutMinutes 2)
}

# ---------------------------------------------------------------- NVIDIA

function Test-NvidiaDriver {
    $cards = @(Get-CimInstance Win32_PnPEntity -Filter "PNPClass='Display'" -ErrorAction SilentlyContinue)
    return [bool]($cards | Where-Object { (Get-DeviceDriver $_.PNPDeviceID).DriverProviderName -match 'NVIDIA' })
}

# Version of the NVIDIA driver in use the way NVIDIA writes it (591.35), '' when there is none.
function Get-NvidiaDriverVersion {
    foreach ($c in @(Get-CimInstance Win32_PnPEntity -Filter "PNPClass='Display'" -ErrorAction SilentlyContinue)) {
        $drv = Get-DeviceDriver $c.PNPDeviceID
        if ($drv -and $drv.DriverProviderName -match 'NVIDIA') {
            $v = ConvertTo-NvidiaVersion $drv.DriverVersion
            return $(if ($v) { $v } else { [string]$drv.DriverVersion })
        }
    }
    return ''
}

# The newest driver NVIDIA offers for exactly this card (asked by its device ID, like the NVIDIA App does): @{ Version; Name; Url;
# Ended }. Ended: NVIDIA only makes security updates for the card any more (GTX 900 and 10: 582.x, GTX 600 and 700: 475.x).
# $null when NVIDIA doesn't answer or doesn't know the card.
function Get-NvidiaCardDriver {
    param([Parameter(Mandatory)][string]$PnpId, [int]$Build = 26100)
    $m = [regex]::Match($PnpId, 'VEN_10DE&DEV_([0-9A-F]{4})(?:&SUBSYS_([0-9A-F]{4})([0-9A-F]{4}))?')
    if (-not $m.Success) { return $null }
    $card = '{0}_10DE_{1}_{2}' -f $m.Groups[1].Value, $(if ($m.Groups[2].Success) { $m.Groups[2].Value } else { '0000' }), $(if ($m.Groups[3].Success) { $m.Groups[3].Value } else { '0000' })
    $ask = '{"dIDa":["' + $card + '"],"osC":"10.0","osB":"' + $Build + '","is6":"1","lg":"1033","iLp":"0","prvMd":"0","gcV":"3.28.0.417","gIsB":"0","dch":"1","upCRD":"0","isCRD":"0"}'
    try {
        $a = (Get-WebJson -Url ('https://gfwsl.geforce.com/nvidia_web_services/controller.gfeclientcontent.NG.php/com.nvidia.services.GFEClientContent_NG.getDispDrvrByDevid/' + [uri]::EscapeDataString($ask)) -TimeoutSec 15).DriverAttributes
    } catch { Write-Log "NVIDIA didn't say which driver fits this card: $($_.Exception.Message)" 'Warn'; return $null }
    $url = if ($a.DownloadURLAdmin) { [string]$a.DownloadURLAdmin } else { [string]$a.DownloadURL }
    if ([string]$a.Version -notmatch '^\d{3}\.\d{2}$' -or $url -notmatch '^https://[a-z0-9.\-]+\.nvidia\.com/') { return $null }
    return [pscustomobject]@{ Version = [string]$a.Version; Name = [string]$a.Name; Url = $url; Ended = [string]$a.Name -match 'Security Update' }
}

# Does this driver version still support the card? Once NVIDIA has ended support for a card, only drivers up to the branch of
# the one it still gets do. Release 590 dropped everything older than RTX 20 and GTX 16 (device IDs below 1E00), so that is
# known without NVIDIA's answer too.
function Test-NvidiaVersionFits {
    param([string]$Version, [string]$PnpId, $CardDriver)
    if ($Version -notmatch '^(\d{3})\.') { return $true }   # no version in the file name: can't tell
    $branch = [int]$Matches[1]
    if ($branch -ge 590 -and $PnpId -match 'DEV_([0-9A-F]{4})' -and [Convert]::ToInt32($Matches[1], 16) -lt 0x1E00) { return $false }
    if ($CardDriver -and $CardDriver.Ended -and $branch -gt [int]($CardDriver.Version -split '\.')[0]) { return $false }
    return $true
}

# What the GPU tab offers. Drive: can a FoxOS driver be picked? Official: is NVIDIA's own offered? Pick: what is preselected (Skip,
# Drive, Official or NVCleanstall). Note: the text below. -Drivers: the FoxOS drivers that support the card, -Unfit: how many don't.
# Preselected is a driver when there is none yet, or when the newest one for this card (the Game Ready driver on the Drive, else
# NVIDIA's own) is newer than the installed one.
# NVIDIA's own is offered only when no FoxOS driver supports the card. When the folder couldn't be read (-ListFailed), that is
# certain only for cards whose support has ended; for all others the folder opens in the browser.
function Get-NvidiaChoice {
    param($Drivers = @(), [int]$Unfit, [switch]$ListFailed, $Official, [string]$Installed, [bool]$DriverOk)
    $list = @($Drivers | Where-Object { $_ })
    $offer = [bool]($Official -and -not $list.Count -and (-not $ListFailed -or $Official.Ended))
    $drive = $list.Count -gt 0 -or -not $Unfit
    $newest = $list | Where-Object { -not $_.Studio -and $_.Version } | Select-Object -First 1
    $version = if ($newest) { [string]$newest.Version } elseif ($offer) { [string]$Official.Version } else { '' }
    $newer = $version -and $Installed -and (Compare-DriverVersion $version $Installed) -gt 0
    $pick = if ($DriverOk -and -not $newer) { 'Skip' } elseif ($offer) { 'Official' } elseif ($drive) { 'Drive' } else { 'NVCleanstall' }
    $note = if (-not $Installed) { 'No NVIDIA driver is installed yet.' }
            elseif ($newer) { "Installed now: $Installed - $version is newer." }
            elseif ($newest) { "Installed now: $Installed - the FoxOS drivers have nothing newer." }
            elseif ($offer) { "Installed now: $Installed - nothing newer for this card." }
            else { "Installed now: $Installed." }
    if ($Official -and $Official.Ended) { $note += " NVIDIA only makes security updates for this card any more: $($Official.Version) is the newest, later drivers don't support it." }
    return [pscustomobject]@{ Drive = $drive; Official = $offer; Pick = $pick; Note = $note }
}

# Windows' NVIDIA driver version (e.g. 32.0.15.9135) as NVIDIA writes it (591.35).
function ConvertTo-NvidiaVersion {
    param([string]$DriverVersion)
    $p = "$DriverVersion".Split('.')
    if ($p.Count -lt 4 -or -not $p[2] -or -not $p[3]) { return '' }
    $s = $p[2].Substring($p[2].Length - 1) + $p[3].PadLeft(4, '0')
    return '{0}.{1}' -f $s.Substring(0, 3), $s.Substring(3)
}

# ---------------------------------------------------------------- Google Drive (public "anyone with the link" files)

# Lists the files of a public Google Drive folder, without signing in. Returns Id, Name, Modified.
function Get-GoogleDriveFolderFiles {
    param([Parameter(Mandatory)][string]$FolderId)
    $html = Get-WebText -Url "https://drive.google.com/embeddedfolderview?id=$FolderId" -TimeoutSec 20
    $files = @()
    foreach ($chunk in @($html -split '<div class="flip-entry" id="entry-' | Select-Object -Skip 1)) {
        if ($chunk -notmatch '/file/d/') { continue }   # sub-folders
        $id = $chunk.Substring(0, $chunk.IndexOf('"'))
        $title = [regex]::Match($chunk, 'class="flip-entry-title">([^<]+)<').Groups[1].Value
        $modified = [regex]::Match($chunk, 'class="flip-entry-last-modified"><div>([^<]*)<').Groups[1].Value
        if ($id -and $title) { $files += [pscustomobject]@{ Id = $id; Name = [Net.WebUtility]::HtmlDecode($title); Modified = $modified } }
    }
    return $files
}

# The FoxOS NVIDIA drivers in the Google Drive folder: newest Game Ready driver first, Studio drivers last.
function Get-NvidiaDriveDrivers {
    param([Parameter(Mandatory)][string]$FolderId)
    $list = foreach ($f in @(Get-GoogleDriveFolderFiles -FolderId $FolderId | Where-Object { $_.Name -match '\.exe$' })) {
        $ver = [regex]::Match($f.Name, '(?<!\d)(\d{3}\.\d{2})(?!\d)').Groups[1].Value
        $studio = $f.Name -match 'Studio'
        $label = if ($ver) { '{0} {1}' -f $ver, $(if ($studio) { 'Studio' } else { 'Game Ready' }) } else { [IO.Path]::GetFileNameWithoutExtension($f.Name) }
        if ($f.Modified) { $label += "   (uploaded $($f.Modified))" }
        [pscustomobject]@{ Id = $f.Id; Name = $f.Name; Version = $ver; Studio = $studio; Label = $label }
    }
    return @($list | Sort-Object @{ e = { $_.Studio } }, @{ e = { ConvertTo-SortableVersion $_.Version }; Descending = $true })
}

# Downloads a public Google Drive file. Files too big for Google's virus scan get a warning page first;
# this confirms it the same way the page's "Download anyway" button does.
function Save-GoogleDriveFile {
    param([Parameter(Mandatory)][string]$Id, [Parameter(Mandatory)][string]$Destination)
    if ((Test-Path -LiteralPath $Destination) -and (Get-Item -LiteralPath $Destination).Length -gt 0) {
        Write-Log "Using cached download: $Destination"
        return $Destination
    }
    if ($script:IsDryRun) { Write-Log "would download Google Drive file $Id to $Destination" 'Dry'; return $Destination }

    $url = "https://drive.usercontent.google.com/download?id=$Id&export=download"
    $html = $null
    $req = [Net.HttpWebRequest]::Create($url)
    $req.UserAgent = $script:UA
    $req.Timeout = 60000
    $resp = $req.GetResponse()
    try {
        if ($resp.ContentType -like 'text/html*') {
            $sr = New-Object IO.StreamReader($resp.GetResponseStream(), [Text.Encoding]::UTF8)
            $html = $sr.ReadToEnd()
            $sr.Close()
        }
    } finally { $req.Abort(); $resp.Close() }

    if ($html) {
        $fields = [ordered]@{}
        foreach ($m in [regex]::Matches($html, '<input type="hidden" name="([^"]+)" value="([^"]*)"')) { $fields[$m.Groups[1].Value] = [Net.WebUtility]::HtmlDecode($m.Groups[2].Value) }
        $action = [Net.WebUtility]::HtmlDecode([regex]::Match($html, '<form[^>]+action="([^"]+)"').Groups[1].Value)
        if (-not $fields.Contains('id') -or $action -notmatch '^https://drive\.(usercontent\.)?google\.com/') {
            if ($html -match 'Too many users|quota') { throw "Google Drive's download limit for this file is used up for now (too many downloads today)." }
            throw 'Google Drive returned a page instead of the file.'
        }
        $url = $action + '?' + (@($fields.Keys | ForEach-Object { '{0}={1}' -f $_, [Uri]::EscapeDataString($fields[$_]) }) -join '&')
    }
    return Save-WebFile -Url $url -Destination $Destination
}

# NVCleanstall.exe: the copy on the Desktop, else the installed one (Programs and Features, then the default folder).
function Find-NVCleanstall {
    $exe = Find-DesktopFile -Filter 'NVCleanstall*.exe'
    if ($exe) { return $exe }
    $keys = 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall\*',
            'HKLM:\SOFTWARE\WOW6432Node\Microsoft\Windows\CurrentVersion\Uninstall\*',
            'HKCU:\SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall\*'
    $dirs = @(Get-ItemProperty -Path $keys -ErrorAction SilentlyContinue | Where-Object { $_.DisplayName -match '^NVCleanstall' } |
            ForEach-Object { [string]$_.InstallLocation }) + @("$env:ProgramFiles\NVCleanstall", "${env:ProgramFiles(x86)}\NVCleanstall")
    foreach ($d in $dirs) {
        if (-not $d.Trim('" ')) { continue }
        $p = Join-Path $d.Trim('" ') 'NVCleanstall.exe'
        if (Test-Path -LiteralPath $p) { return $p }
    }
    return $null
}

# Waits while an NVIDIA installer started by a self-extracting package is still running.
function Wait-NvidiaInstaller {
    param([int]$TimeoutMinutes = 60)
    $deadline = (Get-Date).AddMinutes($TimeoutMinutes)
    $running = { @(Get-Process -Name 'setup', 'NVI2' -ErrorAction SilentlyContinue | Where-Object { $_.Company -match 'NVIDIA' -or $_.Path -match '\\NVIDIA\\' }) }
    if (-not (& $running).Count) { return }
    Write-Log 'Waiting for the NVIDIA installer to finish...'
    while ((& $running).Count -and (Get-Date) -lt $deadline) { Start-Sleep -Seconds 3 }
}

# Runs an NVIDIA driver installer the customer clicks through, then says what the card really uses. The installer's exit code
# isn't enough: closing it isn't an error to it. -Wanted: the version that should be there afterwards, if known.
function Install-NvidiaPackage {
    param([Parameter(Mandatory)][string]$Path, [Parameter(Mandatory)][string]$Task, [string]$Wanted, [string]$Url)
    $before = if ($script:IsDryRun) { '' } else { Get-NvidiaDriverVersion }
    if (-not $script:IsDryRun) {
        Write-Host ''
        Write-Host '  The NVIDIA driver installer is opening. Leave "NVIDIA App" UNticked (unless you clip with it)' -ForegroundColor Yellow
        Write-Host '  and finish the install. This script continues when the installer is closed.' -ForegroundColor Yellow
        Write-Host ''
    }
    $code = Invoke-Program -FilePath $Path -TimeoutMinutes 90
    if ($script:IsDryRun) { Add-Result -Task $Task -Status OK; return }
    Wait-NvidiaInstaller
    Add-NvidiaDriverResult -Task $Task -Before $before -Wanted $Wanted -Url $Url -Closed:($null -ne $code)
}

# Result of an NVIDIA driver step by the version in use before and now.
function Add-NvidiaDriverResult {
    param([Parameter(Mandatory)][string]$Task, [string]$Before, [string]$Wanted, [string]$Url, [switch]$Closed)
    $now = Get-NvidiaDriverVersion
    if (-not $Closed) { Add-Result -Task $Task -Status Manual -Detail 'its installer is still open - finish it'; return }
    if (-not $now) {
        Add-Result -Task $Task -Status Failed -Detail 'no NVIDIA driver is installed: the installer was closed too early, or it needs a restart'
        Add-ManualStep -Title 'Install the NVIDIA driver' -Task $Task -Url $Url -Note 'open FoxOS Post-Install again (GPU tab), or restart first if the installer asked for it'
    } elseif ($Wanted -and $now -ne $Wanted -and $now -eq $Before) {
        Add-Result -Task $Task -Status Manual -Detail "the card still uses $now - $Wanted was not installed"
        Add-ManualStep -Title "Install the NVIDIA driver $Wanted" -Task $Task -Url $Url -Note 'open FoxOS Post-Install again (GPU tab)'
    } elseif ($Before -and $now -eq $Before -and -not $Wanted) {
        Add-Result -Task $Task -Status Skipped -Detail "closed - the card still uses driver $now"
    } else {
        Add-Result -Task $Task -Status OK -Detail "driver $now is installed"
    }
}

function Invoke-NvidiaSetup {
    param([Parameter(Mandatory)]$Options, [Parameter(Mandatory)]$Settings, [Parameter(Mandatory)]$Hw)
    $cfg = $Settings.Nvidia
    $folderUrl = "https://drive.google.com/drive/folders/$($cfg.DriveFolderId)"
    $later = $false   # the driver has been put off: then nobody is asked about it again

    switch ($Options.DriverMethod) {
        'Official' {
            # NVIDIA's own package, for cards that no driver on the Google Drive supports.
            $task = "NVIDIA driver $($Options.OfficialVersion) (from nvidia.com)"
            Write-Log "$task - the newest one for this card" 'Step'
            try {
                $exe = Save-WebFile -Url $Options.OfficialUrl -Destination (Join-Path $script:WorkRoot ('Downloads\NVIDIA\' + [IO.Path]::GetFileName(([uri]$Options.OfficialUrl).AbsolutePath)))
                if (-not $script:IsDryRun) { Assert-FileSignedBy -Path $exe -Signer '^NVIDIA Corporation' }
                Install-NvidiaPackage -Path $exe -Task $task -Wanted $Options.OfficialVersion -Url $cfg.DriverPageUrl
            } catch {
                Add-Result -Task $task -Status Failed -Detail $_.Exception.Message
                Add-ManualStep -Title "Install the NVIDIA driver $($Options.OfficialVersion)" -Task $task -Url $cfg.DriverPageUrl
            }
        }
        { $_ -in 'Drive', 'Guide' } {   # 'Guide' = the old Discord option in a saved selection
            Write-Log 'NVIDIA driver from the FoxOS Google Drive folder' 'Step'
            $pick = $null
            if ($Options.DriveFileId) { $pick = [pscustomobject]@{ Id = $Options.DriveFileId; Name = $Options.DriveFileName; Version = [regex]::Match([string]$Options.DriveFileName, '(?<!\d)\d{3}\.\d{2}(?!\d)').Value } }
            else {
                $card = [string]@($Hw.Gpus | Where-Object Vendor -eq 'NVIDIA')[0].PnpId
                try { $pick = @(Get-NvidiaDriveDrivers -FolderId $cfg.DriveFolderId | Where-Object { Test-NvidiaVersionFits -Version $_.Version -PnpId $card }) | Select-Object -First 1 }
                catch { Write-Log "Couldn't list the Google Drive folder: $($_.Exception.Message)" 'Warn' }
            }
            $exe = $null
            if ($pick) {
                $dest = Join-Path $script:WorkRoot ('Downloads\NVIDIA\' + (Get-SafeFileName $pick.Name))
                $free = (Get-PSDrive -Name $script:WorkRoot.Substring(0, 1) -ErrorAction SilentlyContinue).Free
                if ($free -and $free -lt 4GB -and -not (Test-Path -LiteralPath $dest)) { Write-Log ('Only {0:N1} GB free on drive {1}: - the driver needs about 3 GB to download and unpack.' -f ($free / 1GB), $script:WorkRoot.Substring(0, 1)) 'Warn' }
                Write-Log "Downloading $($pick.Name) from Google Drive (about 1 GB)..."
                try { $exe = Save-GoogleDriveFile -Id $pick.Id -Destination $dest }
                catch { Write-Log "Google Drive download failed: $($_.Exception.Message)" 'Error' }
            }
            if ($exe) {
                if (-not $script:IsDryRun) {
                    $hash = (Get-FileHash -LiteralPath $exe -Algorithm SHA256).Hash
                    Write-Log "SHA256 $hash  $exe"
                }
                Install-NvidiaPackage -Path $exe -Task "NVIDIA driver ($([IO.Path]::GetFileNameWithoutExtension($pick.Name)))" -Wanted $pick.Version -Url $folderUrl
            } else {
                $task = 'NVIDIA driver (Google Drive)'
                if (-not $script:IsDryRun -and -not (Test-Internet)) {
                    $later = $true
                    Add-Result -Task $task -Status Manual -Detail 'there is no internet connection'
                    Add-ManualStep -Title 'Install the NVIDIA driver' -Task $task -Url $folderUrl -Note 'connect the PC to the internet, then open FoxOS Post-Install again (GPU tab)'
                    break
                }
                Open-Url $folderUrl
                if ($script:IsDryRun) { Add-Result -Task $task -Status Manual -Detail 'the automatic download failed'; break }
                $which = if ($pick) { '"' + $pick.Name + '"' } else { 'the newest driver that supports your card' }
                $before = Get-NvidiaDriverVersion
                $done = (Show-WaitWindow -Title 'NVIDIA driver' -Ok 'It is installed' -Skip 'Later' -Minutes 30 -Text (
                        "Google Drive didn't hand out the driver automatically, so the FoxOS driver folder is open in your browser now.`r`n`r`n" +
                        "1. Download $which there (sign in to Google if it says the download limit is reached).`r`n" +
                        '2. Run it. Leave "NVIDIA App" unticked unless you clip with it.' + "`r`n" + '3. Come back here.'))
                if (-not $done -and (Get-NvidiaDriverVersion) -eq $before) {
                    $later = $true
                    Add-Result -Task $task -Status Manual -Detail "left for later: Google Drive didn't hand it out automatically"
                    Add-ManualStep -Title 'Install the NVIDIA driver from the FoxOS Google Drive folder' -Task $task -Url $folderUrl -Note "$which; leave ""NVIDIA App"" unticked unless you clip with it"
                } else { Add-NvidiaDriverResult -Task $task -Before $before -Url $folderUrl -Closed }
            }
        }
        'NVCleanstall' {
            Write-Log 'NVIDIA driver via NVCleanstall' 'Step'
            $exe = Find-NVCleanstall
            if (-not $exe -and $cfg.NVCleanstallWingetId) {
                Write-Log 'NVCleanstall is not on the Desktop or installed - installing it with winget.'
                if (Install-WingetPackage -Id $cfg.NVCleanstallWingetId -Name 'NVCleanstall') {
                    $exe = Find-NVCleanstall
                    if (-not $exe -and $script:IsDryRun) { $exe = Join-Path $env:ProgramFiles 'NVCleanstall\NVCleanstall.exe' }
                    elseif (-not $script:IsDryRun) { Start-Sleep -Seconds 3 }   # in case its installer opens it: see it below
                }
            }
            if (-not $exe) {
                Add-Result -Task 'NVIDIA driver' -Status Manual -Detail 'NVCleanstall is not on the Desktop and could not be installed'
                Add-ManualStep -Title 'Install the NVIDIA driver with NVCleanstall' -Task 'NVIDIA driver' -Url $cfg.NVCleanstallUrl
                break
            }
            Write-Host ''
            Write-Host '  NVCleanstall is opening. Pick "Install best driver for my hardware",' -ForegroundColor Yellow
            Write-Host '  leave "NVIDIA App" UNticked (unless you clip with it) and click Install.' -ForegroundColor Yellow
            Write-Host '  This script continues when NVCleanstall is closed.' -ForegroundColor Yellow
            Write-Host ''
            $before = if ($script:IsDryRun) { '' } else { Get-NvidiaDriverVersion }
            # Its installer may have opened it already.
            $open = @(Get-Process -Name 'NVCleanstall' -ErrorAction SilentlyContinue)
            if ($open.Count -and -not $script:IsDryRun) {
                Write-Log 'NVCleanstall is already open - waiting for it to close.'
                $open | Wait-Process -Timeout 5400 -ErrorAction SilentlyContinue
            } else {
                $null = Invoke-Program -FilePath $exe -TimeoutMinutes 90
            }
            if ($script:IsDryRun) { Add-Result -Task 'NVIDIA driver (NVCleanstall)' -Status OK; break }
            Wait-NvidiaInstaller
            Add-NvidiaDriverResult -Task 'NVIDIA driver (NVCleanstall)' -Before $before -Url $cfg.NVCleanstallUrl -Closed
        }
    }

    if (-not ($Options.App -or $Options.ControlPanel -or $Options.Profile)) { return }

    $ok = $script:IsDryRun -or (Test-NvidiaDriver)
    # The installer can still be busy although its window is gone. Nobody to ask when the driver was left out on purpose.
    while (-not $ok -and -not $later -and $Options.DriverMethod -ne 'Skip') {
        if (-not (Show-WaitWindow -Title 'NVIDIA driver' -Ok 'Check again' -Skip 'Go on without it' -Minutes 10 -Text (
                    "There is no NVIDIA driver yet. If its installer is still open, finish it and click ""Check again"".`r`n`r`n" +
                    'Without a driver, the NVIDIA Control Panel and the FoxOS profile are left out.'))) { break }
        $ok = Test-NvidiaDriver
    }
    if (-not $ok) {
        Add-Result -Task 'NVIDIA Control Panel / profile' -Status Skipped -Detail 'no NVIDIA driver installed - open FoxOS Post-Install again once there is one'
        return
    }

    if ($Options.App) {
        if (-not (Install-WingetPackage -Id $cfg.NvidiaAppStoreId -Source 'msstore' -Name 'NVIDIA App')) {
            Add-ManualStep -Title 'Install the NVIDIA App (for clipping)' -Task 'NVIDIA App' -Url $cfg.NvidiaAppUrl
        }
    }

    if ($Options.ControlPanel) {
        Write-Log 'NVIDIA Control Panel' 'Step'
        if (Get-AppxPackage -Name 'NVIDIACorp.NVIDIAControlPanel' -ErrorAction SilentlyContinue) {
            Add-Result -Task 'NVIDIA Control Panel' -Status Skipped -Detail 'already installed'
        } else {
            # The appx in the Tweaking folder, else the same app from the Microsoft Store.
            $appx = Find-DesktopFile -Folder $cfg.ControlPanelFolder -Filter $cfg.ControlPanelFilter
            $done = $false
            if ($appx -and $script:IsDryRun) { Write-Log "would Add-AppxPackage $appx" 'Dry'; Add-Result -Task 'NVIDIA Control Panel' -Status OK -Detail 'dry run'; $done = $true }
            elseif ($appx) {
                try { Add-AppxPackage -Path $appx -ErrorAction Stop; Add-Result -Task 'NVIDIA Control Panel' -Status OK; $done = $true }
                catch { Write-Log "Couldn't install $([IO.Path]::GetFileName($appx)): $($_.Exception.Message)" 'Warn' }
            }
            if (-not $done) {
                if (-not $appx) { Write-Log 'No NVIDIA Control Panel appx in the Tweaking folder - installing it from the Microsoft Store.' }
                if (-not (Install-WingetPackage -Id $cfg.ControlPanelStoreId -Source 'msstore' -Name 'NVIDIA Control Panel')) {
                    Add-ManualStep -Title 'Install the NVIDIA Control Panel from the Microsoft Store' -Task 'NVIDIA Control Panel' -Url $cfg.ControlPanelStoreUrl
                }
            }
        }
        # Same as "Enable NVIDIA Control Panel.bat": the panel needs this service.
        $svc = Get-Service -Name 'NVDisplay.ContainerLocalSystem' -ErrorAction SilentlyContinue
        if ($svc -and -not $script:IsDryRun) {
            try {
                Set-Service -Name $svc.Name -StartupType Automatic
                if ($svc.Status -ne 'Running') { Start-Service -Name $svc.Name }
                Add-Result -Task 'NVIDIA Control Panel service' -Status OK -Detail 'automatic + running'
            } catch { Add-Result -Task 'NVIDIA Control Panel service' -Status Failed -Detail $_.Exception.Message }
        }
    }

    if ($Options.Profile) {
        Write-Log 'NVIDIA Profile Inspector: importing the FoxOS profile' 'Step'
        $exe = Get-DesktopPath $cfg.ProfileInspector
        $nip = Get-DesktopPath $cfg.ProfileFile
        if (-not (Test-Path -LiteralPath $exe) -or -not (Test-Path -LiteralPath $nip)) {
            Add-Result -Task 'NVIDIA profile import' -Status Failed -Detail 'Profile Inspector or .nip not found in the Tweaking folder'
        } else {
            $code = Invoke-Program -FilePath $exe -Arguments ('-silentImport "{0}"' -f $nip) -TimeoutMinutes 3
            if ($code -eq 0) { Add-Result -Task 'NVIDIA profile import' -Status OK -Detail ([IO.Path]::GetFileName($nip)) }
            else { Add-Result -Task 'NVIDIA profile import' -Status Failed -Detail "exit code $code - open Profile Inspector and import the .nip by hand" }
        }
    }
}

# ---------------------------------------------------------------- apps

# Names of the apps in apps.json that are already installed, so the Apps tab leaves them unticked.
# Looked up in Programs and Features (machine and user): "Match" (a regex) if the app has one, otherwise
# its name without the part in brackets, alone or followed by a version / bracket ("Discord", "Vesktop 1.6.8",
# "HWiNFO64", "7-Zip 26.05 (x64)", "ExitLag version 5.23.0") - not by more words, so "Medal of Honor" is not
# Medal and "Discord Canary" is not Discord. "MinVersion": older versions don't count (the guide needs the
# Afterburner 4.6.7 beta). "Appx" matches Store apps, "Detect" checks paths.
# Missing an installed app only leaves it ticked (winget then skips it); a wrong match would untick it.
function Get-InstalledApps {
    param([Parameter(Mandatory)]$Apps)
    $keys = 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall\*',
            'HKLM:\SOFTWARE\WOW6432Node\Microsoft\Windows\CurrentVersion\Uninstall\*',
            'HKCU:\SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall\*'
    # Elevated with another admin account: HKCU is that account's, so look at the signed-in user's apps too.
    $sid = Get-ConsoleUserSid
    if ($sid -and $sid -ne [Security.Principal.WindowsIdentity]::GetCurrent().User.Value) {
        $keys += "Registry::HKEY_USERS\$sid\SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall\*"
    }
    $entries = @(Get-ItemProperty -Path $keys -ErrorAction SilentlyContinue | Where-Object { $_.DisplayName } |
        ForEach-Object { [pscustomobject]@{ Name = [string]$_.DisplayName; Version = "$($_.DisplayVersion) $($_.DisplayName)" } })
    $appx = $null
    $found = New-Object System.Collections.Generic.List[string]
    foreach ($a in @($Apps)) {
        $rx = if ($a.Match) { [string]$a.Match } else {
            '^' + [regex]::Escape(($a.Name -replace '\s*\(.*\)\s*$', '').Trim()) + '(?:$|\s*[\d(]|\s+v\d|\s+version\b)'
        }
        $hits = @($entries | Where-Object { $_.Name -match $rx })
        if ($a.MinVersion) {
            $min = [version]$a.MinVersion
            $hits = @($hits | Where-Object {
                    $m = [regex]::Match($_.Version, '\d+(\.\d+){1,3}')
                    $m.Success -and ([version]$m.Value) -ge $min })
        }
        $hit = $hits.Count -gt 0
        if (-not $hit -and $a.Appx) {
            if ($null -eq $appx) { $appx = @(Get-AppxPackage -ErrorAction SilentlyContinue | ForEach-Object Name) }
            $hit = @($appx -match $a.Appx).Count -gt 0
        }
        if (-not $hit -and $a.Detect) { $hit = Test-AnyPath $a.Detect }
        if ($hit) { $found.Add([string]$a.Name) }
    }
    return $found.ToArray()
}

# Start menu name for an app: its name without the bracketed part, e.g. "Logitech Onboard Memory Manager".
function Get-AppShortName {
    param([string]$Name)
    return ($Name -replace '\s*\(.*\)\s*$', '').Trim()
}

# winget installs a portable app as a bare exe in its Packages folder, with no Start menu entry.
# This finds that exe (machine or user scope) and adds a Start menu shortcut for it.
function Add-PortableShortcut {
    param([Parameter(Mandatory)][string]$Id, [Parameter(Mandatory)][string]$Name)
    $title = Get-AppShortName $Name
    if ($script:IsDryRun) { Write-Log "would add a Start menu shortcut for $title" 'Dry'; return }
    # Newer winget keeps the downloaded name (OnboardMemoryManager_2.6.1749.exe) and adds a hard link named after
    # the command (OnboardMemoryManager.exe); that one keeps its name across upgrades, so it wins.
    $hint = ($Id -split '\.')[-1]
    $exe = @("$env:ProgramFiles\WinGet\Packages", "$env:LOCALAPPDATA\Microsoft\WinGet\Packages") |
        Where-Object { Test-Path -LiteralPath $_ } |
        ForEach-Object { Get-ChildItem -LiteralPath $_ -Directory -Filter "${Id}_*" -ErrorAction SilentlyContinue } |
        ForEach-Object { Get-ChildItem -LiteralPath $_.FullName -Filter *.exe -File -Recurse -ErrorAction SilentlyContinue } |
        Sort-Object @{ Expression = { $_.BaseName -eq $hint }; Descending = $true },
                    @{ Expression = { $_.Name -like "$hint*" }; Descending = $true },
                    @{ Expression = 'Length'; Descending = $true },
                    @{ Expression = { $_.Name.Length }; Descending = $false } |
        Select-Object -First 1
    if (-not $exe) { Write-Log "No Start menu shortcut for ${title}: its exe isn't in winget's Packages folder" 'Warn'; return }
    $menu = if ($exe.FullName -like "$env:ProgramFiles\*") { 'CommonPrograms' } else { 'Programs' }
    $lnk = Join-Path ([Environment]::GetFolderPath($menu)) "$title.lnk"
    try {
        $sc = (New-Object -ComObject WScript.Shell).CreateShortcut($lnk)
        $sc.TargetPath = $exe.FullName
        $sc.WorkingDirectory = $exe.DirectoryName
        $sc.Save()
        Write-Log "Start menu shortcut: $lnk -> $($exe.FullName)"
    } catch {
        Write-Log "Start menu shortcut for $title failed: $($_.Exception.Message)" 'Warn'
    }
}

# Uninstalling a portable app (Settings > Apps or winget) deletes its folder but not the shortcut made above.
# Each run removes such a shortcut once its exe is gone - only ours: one that points into that package's folder.
function Remove-StalePortableShortcut {
    param([Parameter(Mandatory)]$Apps)
    foreach ($a in @($Apps | Where-Object { $_.Portable -and $_.Id })) {
        $title = Get-AppShortName $a.Name
        foreach ($menu in 'CommonPrograms', 'Programs') {
            $lnk = Join-Path ([Environment]::GetFolderPath($menu)) "$title.lnk"
            if (-not (Test-Path -LiteralPath $lnk)) { continue }
            try { $target = [string](New-Object -ComObject WScript.Shell).CreateShortcut($lnk).TargetPath } catch { continue }
            if (-not $target -or $target -notlike "*\WinGet\Packages\$($a.Id)_*" -or (Test-Path -LiteralPath $target)) { continue }
            if ($script:IsDryRun) { Write-Log "would remove the Start menu shortcut for $title (the app is uninstalled)" 'Dry'; continue }
            Remove-Item -LiteralPath $lnk -Force -ErrorAction SilentlyContinue
            Write-Log "Removed the Start menu shortcut for ${title}: the app is uninstalled"
        }
    }
}

# Apps that aren't in winget but publish their installer on GitHub (RustDesk): the latest release's file that
# matches Asset, run silently - an .msi with msiexec /qn, an .exe only with the InstallArgs given for it.
function Install-GitHubReleaseApp {
    param([Parameter(Mandatory)]$App)
    $name = $App.Name
    Write-Log "Installing $name (latest release from github.com/$($App.GitHub))" 'Step'
    if (@(Get-InstalledApps -Apps @($App)).Count) { Add-Result -Task $name -Status Skipped -Detail 'already installed'; return $true }
    try {
        $rel = Get-WebJson -Url "https://api.github.com/repos/$($App.GitHub)/releases/latest"
        $asset = @($rel.assets | Where-Object { [string]$_.name -match $App.Asset }) | Select-Object -First 1
        if (-not $asset) { throw "no installer matching '$($App.Asset)' in release $($rel.tag_name)" }
        $isMsi = [string]$asset.name -match '\.msi$'
        if (-not $isMsi -and -not $App.InstallArgs) { throw "no silent install arguments for $($asset.name)" }
        Write-Log "Latest release: $($rel.tag_name) ($($asset.name))"
        $file = Save-WebFile -Url $asset.browser_download_url -Destination (Join-Path $script:WorkRoot ('Downloads\' + $asset.name))
        $code = if ($isMsi) {
            Invoke-Program -FilePath "$env:windir\System32\msiexec.exe" -Arguments ('/i "{0}" /qn /norestart' -f $file) -TimeoutMinutes 10
        } else {
            Invoke-Program -FilePath $file -Arguments ([string]$App.InstallArgs) -TimeoutMinutes 10
        }
        Complete-InstallerResult -Name $name -Code $code
        return ($code -in 0, 3010, 1641)
    } catch {
        Add-Result -Task $name -Status Failed -Detail $_.Exception.Message
        return $false
    }
}

# A "Download" link with a version in braces (SetupExitLag-{5.25.0}-x64.exe) means that version or a newer one. For makers
# without a "latest" link: ExitLag brings out a version every two to four weeks and soon takes the old ones offline, so a
# fixed link wouldn't last. Asks the server which of the version numbers that can follow exist; returns the newest one's link.
function Resolve-DownloadUrl {
    param([Parameter(Mandatory)][string]$Url)
    $m = [regex]::Match($Url, '\{(\d+)\.(\d+)\.(\d+)\}')
    if (-not $m.Success) { return $Url }
    $major, $minor, $patch = foreach ($g in 1..3) { [int]$m.Groups[$g].Value }
    $versions = @(
        foreach ($p in 0..4) { "$major.$minor.$($patch + $p)" }
        foreach ($n in 1..8) { foreach ($p in 0..4) { "$major.$($minor + $n).$p" } }
        foreach ($n in 0..1) { foreach ($p in 0..4) { "$($major + 1).$n.$p" } }
    )
    $byUrl = @{}
    foreach ($v in $versions) { $byUrl[$Url.Replace($m.Value, $v)] = [version]$v }
    $best = Get-ExistingWebFiles -Urls @($byUrl.Keys) | Sort-Object { $byUrl[$_] } -Descending | Select-Object -First 1
    if (-not $best) { throw "no version from $major.$minor.$patch on found on $(([uri]($Url -replace '[{}]')).Host)" }
    Write-Log "Newest version: $($byUrl[$best])"
    return $best
}

# Throws (and deletes the file) unless it has a valid digital signature of its maker. Signer: a regex for the name in it.
function Assert-FileSignedBy {
    param([Parameter(Mandatory)][string]$Path, [string]$Signer)
    $sig = Get-AuthenticodeSignature -LiteralPath $Path
    $by = if ($sig.SignerCertificate) { $sig.SignerCertificate.GetNameInfo('SimpleName', $false) } else { 'nobody' }
    if ($sig.Status -eq 'Valid' -and $by -match $Signer) { Write-Log "Signature OK ($by)"; return }
    Remove-Item -LiteralPath $Path -Force -ErrorAction SilentlyContinue
    throw "the downloaded file was not started: its signature isn't its maker's ($($sig.Status), signed by $by)"
}

# Apps installed silently with their maker's own installer (Download, InstallArgs, Signer), for what winget can't do:
# ExitLag isn't in winget, its Medal version is no longer online, and it refuses Spotify on FoxOS (see
# Invoke-AsLoggedOnUser). AsUser: an app that belongs into the signed-in user's profile.
function Install-DownloadedApp {
    param([Parameter(Mandatory)]$App)
    $name = $App.Name
    Write-Log "Installing $name (its own installer, from $(([uri]($App.Download -replace '[{}]')).Host))" 'Step'
    if (@(Get-InstalledApps -Apps @($App)).Count) { Add-Result -Task $name -Status Skipped -Detail 'already installed'; return $true }
    $good = 0, 3010, 1641
    try {
        $url = Resolve-DownloadUrl -Url $App.Download
        $leaf = [IO.Path]::GetFileName(([uri]$url).AbsolutePath)
        if ($leaf -notmatch '\.exe$') { $leaf = (Get-SafeFileName (Get-AppShortName $name)) + '.exe' }   # a link that only redirects to the file
        $file = Join-Path $script:WorkRoot "Downloads\$leaf"
        if (-not $script:IsDryRun) {
            # No leftover from an earlier run: Spotify's installer has the same name in every version.
            Remove-Item -LiteralPath $file, "$file.part" -Force -ErrorAction SilentlyContinue
        }
        [void](Save-WebFile -Url $url -Destination $file)
        if (-not $script:IsDryRun) { Assert-FileSignedBy -Path $file -Signer $App.Signer }
        $code = if ($App.AsUser) {
            Invoke-AsLoggedOnUser -CommandLine ('"{0}" {1}' -f $file, $App.InstallArgs) -TimeoutMinutes 20   # Medal's loads 130 MB itself
        } else {
            Invoke-Program -FilePath $file -Arguments ([string]$App.InstallArgs) -TimeoutMinutes 10
        }
        if (-not $script:IsDryRun -and $null -ne $code) {
            # What counts is whether the app is there now, not only what its installer says.
            for ($i = 0; $i -lt 5; $i++) {
                $there = @(Get-InstalledApps -Apps @($App)).Count -gt 0
                if ($there) { break }
                Start-Sleep -Seconds 2
            }
            if (-not $there -and $code -in $good) { throw "the installer finished, but $name isn't in the list of installed apps" }
            if ($there -and $code -notin $good) { Write-Log "The installer's exit code is $code, but $name is installed."; $code = 0 }
        }
        Complete-InstallerResult -Name $name -Code $code
        return ($code -in $good)
    } catch {
        Add-Result -Task $name -Status Failed -Detail $_.Exception.Message
        return $false
    }
}

# Is the app among the installed ones now? Some installers register it a few seconds after they have ended.
function Confirm-AppInstalled {
    param([Parameter(Mandatory)]$App, [int]$Tries = 8)
    for ($i = 0; $i -lt $Tries; $i++) {
        if ($i) { Start-Sleep -Seconds 2 }
        if (@(Get-InstalledApps -Apps @($App)).Count) { return $true }
    }
    # Its maker may have given it another name; winget knows its packages by more than that.
    return [bool]($App.Id -and $App.Source -ne 'msstore' -and (Test-WingetInstalled -Id $App.Id))
}

# Some installers go on in the background after they have told winget that they are done (iCUE), and others wait for clicks. Looks
# again for the apps that weren't there right away, and corrects the result of those that are now.
function Update-LateApps {
    foreach ($a in $script:NotThereYet.ToArray()) {
        if (-not (Confirm-AppInstalled -App $a -Tries 1)) { continue }
        [void]$script:NotThereYet.Remove($a)
        Clear-TaskResult -Task $a.Name
        Add-Result -Task $a.Name -Status OK -Detail 'took a little longer'
        if ($a.After) { Add-ManualStep -Title $a.After -Url $a.AfterUrl }
    }
}

# Installs the picked apps one after the other. -Then: app name -> what to do right after it was installed.
function Install-SelectedApps {
    param([Parameter(Mandatory)]$Apps, [hashtable]$Then = @{})
    # Installers that need clicks come last: then it doesn't matter when the customer gets to them.
    $order = @($Apps | Where-Object { -not $_.Clicks }) + @($Apps | Where-Object { $_.Clicks })
    $title = try { [string]$Host.UI.RawUI.WindowTitle } catch { '' }
    $n = 0
    foreach ($a in $order) {
        $n++
        try { $Host.UI.RawUI.WindowTitle = "$title - app $n of $($order.Count): $($a.Name)" } catch {}
        $script:BrowserWasOpen = [bool](Get-BrowserWindow)
        $before = $script:Results.Count
        if ($a.GitHub) {
            $ok = Install-GitHubReleaseApp -App $a
        } elseif ($a.Download) {
            $ok = Install-DownloadedApp -App $a
        } elseif ($a.Id) {
            $src = if ($a.Source) { $a.Source } else { 'winget' }
            $ok = Install-WingetPackage -Id $a.Id -Name $a.Name -Source $src -Scope ([string]$a.Scope) -Location ([string]$a.Location) -App $a
            if ($ok -and $a.Portable) { Add-PortableShortcut -Id $a.Id -Name $a.Name }
        } else {
            Add-Result -Task $a.Name -Status Manual -Detail 'no silent installer - download page opens at the end'
            Add-ManualStep -Title "Install $($a.Name)" -Task $a.Name -Url $a.Url -Note $a.Note
            continue
        }
        $last = if ($script:Results.Count -gt $before) { $script:Results[$script:Results.Count - 1] } else { $null }
        if ($last -and $last.Status -eq 'Failed' -and -not $last.Url) { $last.Url = [string]$a.Url }
        if ($ok -and $a.After) { Add-ManualStep -Title $a.After -Url $a.AfterUrl }
        if ($last -and $last.Status -eq 'OK' -and $Then.ContainsKey($a.Name)) {
            $tab = $script:Tab; $script:Tab = 'System & Tweaks'   # where the boxes of the debloat scripts are
            try { & $Then[$a.Name] } catch { Add-Result -Task "$($a.Name) debloat" -Status Failed -Detail $_.Exception.Message } finally { $script:Tab = $tab }
        }
    }
    try { $Host.UI.RawUI.WindowTitle = $title } catch {}
    Update-LateApps
}

# ---------------------------------------------------------------- OpenRGB + PawnIO

# OpenRGB 1.1's MSI also installs an "OpenRGB" Windows service that starts with Windows and runs as LocalSystem
# (feature OpenRGBRegisterService, Level 2, and the MSI sets INSTALLLEVEL=2). FoxOS keeps RGB apps out of the
# background: INSTALLLEVEL=1 installs only the app (feature OpenRGBApplication, Level 1), and a service that exists
# anyway is stopped and disabled - not deleted. OpenRGB then runs only when it's opened (as administrator for RAM and
# motherboard RGB, since PawnIO needs admin rights). Used for the openrgb.org MSI and for winget (same MSI).
$script:OpenRgbMsiProperties = 'INSTALLLEVEL=1'

# 'None' (no OpenRGB service), 'Off' (disabled and stopped) or 'On'.
function Get-OpenRgbServiceState {
    $s = Get-Service -Name 'OpenRGB' -ErrorAction SilentlyContinue
    if (-not $s) { return 'None' }
    if ([string]$s.StartType -eq 'Disabled' -and [string]$s.Status -eq 'Stopped') { return 'Off' }
    return 'On'
}

# Are OpenRGB and PawnIO installed already? By their Programs and Features name or their files.
# (OpenRGB carries its own PawnIOLib.dll, so PawnIO is checked in its own folder.)
# OpenRgbServiceOn: OpenRGB's background service exists and isn't disabled and stopped.
function Get-RgbToolsInstalled {
    $found = @(Get-InstalledApps -Apps @(
            [pscustomobject]@{ Name = 'OpenRGB'; Detect = @('%ProgramFiles%\OpenRGB\OpenRGB.exe', '%ProgramFiles(x86)%\OpenRGB\OpenRGB.exe') }
            [pscustomobject]@{ Name = 'PawnIO'; Detect = @('%ProgramFiles%\PawnIO\PawnIOUtil.exe') }))
    return [pscustomobject]@{
        OpenRgb          = $found -contains 'OpenRGB'
        PawnIo           = $found -contains 'PawnIO'
        OpenRgbServiceOn = (Get-OpenRgbServiceState) -eq 'On'
    }
}

function Install-OpenRgbAndPawnIo {
    param([Parameter(Mandatory)]$Cfg)
    $have = Get-RgbToolsInstalled
    # PawnIO first: OpenRGB uses it for SMBus (RAM / motherboard RGB) access.
    if ($have.PawnIo) {
        Add-Result -Task 'PawnIO' -Status Skipped -Detail 'already installed'
    } elseif (-not (Install-WingetPackage -Id $Cfg.PawnIoWingetId -Name 'PawnIO')) {
        Add-ManualStep -Title 'Install PawnIO' -Task 'PawnIO' -Url $Cfg.PawnIoUrl
    }

    Write-Log 'OpenRGB' 'Step'
    if ($have.OpenRgb) { Add-Result -Task 'OpenRGB' -Status Skipped -Detail 'already installed' }
    else { Install-OpenRgb -Cfg $Cfg }
    Disable-OpenRgbService
}

# Latest OpenRGB from openrgb.org (winget if that fails), without its background service ($script:OpenRgbMsiProperties).
function Install-OpenRgb {
    param([Parameter(Mandatory)]$Cfg)
    try {
        $html = Get-WebText -Url $Cfg.OpenRgbReleasesUrl
        $rx = 'https://[^"''<> ]+/release_(?<v>[\d.]+)/OpenRGB_[\d.]+_Windows_64_[0-9a-f]+\.msi'
        $best = [regex]::Matches($html, $rx) | Sort-Object { ConvertTo-SortableVersion $_.Groups['v'].Value } -Descending | Select-Object -First 1
        if (-not $best) { throw 'no Windows installer link on the releases page' }
        Write-Log "Latest OpenRGB release: $($best.Groups['v'].Value)"
        $msi = Save-WebFile -Url $best.Value -Destination (Join-Path $script:WorkRoot ('Downloads\' + [IO.Path]::GetFileName($best.Value)))
        $msiexec = "$env:windir\System32\msiexec.exe"
        $code = Invoke-Program -FilePath $msiexec -Arguments ('/i "{0}" /qn /norestart {1}' -f $msi, $script:OpenRgbMsiProperties) -TimeoutMinutes 10
        if (-not $script:IsDryRun -and ($code -in @(0, 3010, 1641)) -and -not (Get-RgbToolsInstalled).OpenRgb) {
            # A later MSI with other feature levels could leave the app itself out: then every feature is installed
            # and Disable-OpenRgbService turns the service off.
            Write-Log "$($script:OpenRgbMsiProperties) didn't install OpenRGB itself - installing all of its features." 'Warn'
            $code = Invoke-Program -FilePath $msiexec -Arguments ('/i "{0}" /qn /norestart ADDLOCAL=ALL' -f $msi) -TimeoutMinutes 10
        }
        Complete-InstallerResult -Name "OpenRGB $($best.Groups['v'].Value)" -Code $code -Url $Cfg.OpenRgbReleasesUrl
    } catch {
        Write-Log "openrgb.org download failed ($($_.Exception.Message)) - trying winget." 'Warn'
        if (-not (Install-WingetPackage -Id $Cfg.OpenRgbWingetId -Name 'OpenRGB' -Custom $script:OpenRgbMsiProperties)) {
            Add-ManualStep -Title 'Install OpenRGB' -Task 'OpenRGB' -Url $Cfg.OpenRgbReleasesUrl
        }
    }
}

# Stops OpenRGB's background service and sets it to Disabled (see $script:OpenRgbMsiProperties). Also when OpenRGB
# was installed before. Nothing to do when there is no such service.
function Disable-OpenRgbService {
    $task = 'OpenRGB: background service'
    $svc = Get-Service -Name 'OpenRGB' -ErrorAction SilentlyContinue
    if (-not $svc) {
        if ($script:IsDryRun) {
            Write-Log 'would stop the OpenRGB service and set it to Disabled if one is installed' 'Dry'
            Add-Result -Task $task -Status OK -Detail 'none installed'
        } elseif ((Get-RgbToolsInstalled).OpenRgb) {
            Add-Result -Task $task -Status OK -Detail 'none installed - OpenRGB runs only when you open it'
        }
        return
    }
    if ([string]$svc.StartType -eq 'Disabled' -and [string]$svc.Status -eq 'Stopped') {
        Add-Result -Task $task -Status Skipped -Detail 'already disabled'
        return
    }
    if ($script:IsDryRun) {
        Write-Log 'would stop the OpenRGB service and set it to Disabled' 'Dry'
        Add-Result -Task $task -Status OK -Detail 'stopped and disabled'
        return
    }
    try {
        Set-Service -Name 'OpenRGB' -StartupType Disabled -ErrorAction Stop
        $detail = 'stopped and disabled'
        if ([string]$svc.Status -ne 'Stopped') {
            try {
                if ([string]$svc.Status -ne 'StopPending') { $svc.Stop() }
                $svc.WaitForStatus('Stopped', [TimeSpan]::FromSeconds(30))
            } catch { $detail = 'disabled - it stops for good after a restart' }
        }
        Add-Result -Task $task -Status OK -Detail $detail
    } catch { Add-Result -Task $task -Status Failed -Detail $_.Exception.Message }
}

# ---------------------------------------------------------------- app debloat scripts

$script:Debloated = @{}        # app -> $true once its script ran in this run
$script:BrowserWasOpen = $true  # was a browser open before the apps were installed?

function Get-BrowserWindow {
    param([string]$Title = '.')
    return @(Get-Process -Name 'msedge', 'chrome', 'brave', 'firefox' -ErrorAction SilentlyContinue | Where-Object { $_.MainWindowTitle -match $Title })
}

function Get-DiscordModules { return @(Get-ChildItem -Path "$env:LOCALAPPDATA\Discord\app-*\modules\*" -Directory -ErrorAction SilentlyContinue) }

# Which parts has Discord asked its updater for since it was started, and how many of them are still missing? Its updater log has a
# line for each: 'InstallModule { name: "discord_media"' and later 'Install of module discord_media finished'. $null: no such log.
function Get-DiscordRequests {
    $text = [string](Get-Content -LiteralPath "$env:APPDATA\discord\logs\Discord_updater_rCURRENT.log" -Raw -ErrorAction SilentlyContinue)
    if ($text -notmatch 'received command \d') { return $null }
    $text = $text.Substring([math]::Max(0, $text.LastIndexOf('received command 0:')))   # the last start
    $asked = @([regex]::Matches($text, 'InstallModule \{ name: "(\w+)"') | ForEach-Object { $_.Groups[1].Value } | Select-Object -Unique)
    $done = @([regex]::Matches($text, 'Install of module (\w+) finished') | ForEach-Object { $_.Groups[1].Value })
    return [pscustomobject]@{ Asked = $asked.Count; Missing = @($asked | Where-Object { $done -notcontains $_ }).Count }
}

# The debloat script removes some of the parts (modules) Discord downloads when it runs for the first time, and they stay away. Run too
# early, Discord would get the rest afterwards and keep it. It comes in two steps: the updater installs about 6 of them, then Discord
# itself starts and asks for as many more. So this waits until everything it has asked for is there and nothing new has come for
# -Calm seconds; without its log, for -CalmBlind seconds. Discord's installer starts it. Only when it isn't running, it is started
# here, minimized: a second start would open its window and the sign-in page.
function Wait-DiscordModules {
    param([int]$Seconds = 120, [int]$Calm = 8, [int]$CalmBlind = 30)
    $clock = [Diagnostics.Stopwatch]::StartNew(); $still = [Diagnostics.Stopwatch]::StartNew()
    $last = ''; $idle = 0; $started = $false
    while ($clock.Elapsed.TotalSeconds -lt $Seconds) {
        $n = @(Get-DiscordModules).Count
        $r = Get-DiscordRequests
        $now = "$n $($r.Asked) $($r.Missing)"
        if ($now -ne $last) { $last = $now; $still.Restart() }
        $ready = $n -ge 5 -and $(if ($r) { $r.Asked -and -not $r.Missing } else { $true })
        if ($ready -and $still.Elapsed.TotalSeconds -ge $(if ($r) { $Calm } else { $CalmBlind })) { return $true }
        if (-not $ready -and -not (Get-Process -Name 'Discord' -ErrorAction SilentlyContinue)) { $idle++ } else { $idle = 0 }
        if ($idle -ge 6 -and -not $started) {
            $started = $true
            $update = "$env:LOCALAPPDATA\Discord\Update.exe"
            if (-not (Test-Path -LiteralPath $update)) { return $false }
            Write-Log 'Starting Discord once so that it downloads its modules...'
            Start-Process -FilePath $update -ArgumentList '--processStart Discord.exe --process-start-args "--start-minimized"'
        }
        Start-Sleep -Seconds 1
    }
    return $false
}

# The FoxOS Discord debloat script. It closes Discord, so it runs right after the installation (-JustInstalled), before the
# customer signs in; when Discord is still downloading then, it is left for the end of the run. It asks whether to remove the
# overlay; the answer comes from the setup window (-RemoveOverlay).
function Invoke-DiscordDebloat {
    param([Parameter(Mandatory)]$Settings, [switch]$RemoveOverlay, [switch]$JustInstalled)
    $task = 'Discord debloat'
    $script:Debloated['Discord'] = $true
    $bat = Get-DesktopPath $Settings.AppTweaks.DiscordDebloat
    if (-not (Test-Path -LiteralPath "$env:LOCALAPPDATA\Discord") -and -not $script:IsDryRun) { Add-Result -Task $task -Status Skipped -Detail 'Discord not installed'; return }
    if (-not (Test-Path -LiteralPath $bat)) { Add-Result -Task $task -Status Skipped -Detail 'script not found on Desktop'; return }
    Write-Log $task 'Step'
    if ($script:IsDryRun) { Write-Log "would wait for Discord's modules, close Discord and run $bat" 'Dry'; Add-Result -Task $task -Status OK; return }
    Write-Log 'Waiting until Discord has downloaded all its parts (usually less than a minute)...'
    if (-not (Wait-DiscordModules)) {
        if ($JustInstalled) {
            $script:Debloated['Discord'] = $false
            Write-Log 'Discord is still downloading its parts - its script runs at the end instead.' 'Warn'
        } else {
            Add-Result -Task $task -Status Manual -Detail "Discord hasn't finished downloading its parts"
            Add-ManualStep -Title 'Run the Discord debloat script again' -Task $task -Note 'open Discord once and wait until its sign-in window is there, then open FoxOS Post-Install and tick it on the System & Tweaks tab'
        }
        return
    }
    # Closed here and not by the script: without a keyboard, the script doesn't wait until Discord has let go of its files.
    Get-Process -Name 'Discord' -ErrorAction SilentlyContinue | Stop-Process -Force -ErrorAction SilentlyContinue
    for ($i = 0; $i -lt 20 -and (Get-Process -Name 'Discord' -ErrorAction SilentlyContinue); $i++) { Start-Sleep -Milliseconds 500 }
    Start-Sleep -Seconds 1
    $had = @(Get-DiscordModules).Count
    $done = Invoke-DesktopScript -Path $bat -Answer $(if ($RemoveOverlay) { 'Y' } else { 'N' }) -TimeoutMinutes 3
    $gone = $had - @(Get-DiscordModules).Count
    Add-ScriptResult -Task $task -Hidden -Done $done -Detail $(if ($gone -gt 0) { "$gone parts removed$(if ($RemoveOverlay) { ' (with the overlay)' }) - run it again after Discord updates" } else { 'nothing left to remove' })
    # The sign-in page Discord opened in the browser leads nowhere now that Discord is closed.
    if ($JustInstalled -and -not $script:BrowserWasOpen) { foreach ($b in (Get-BrowserWindow -Title '^Discord\b')) { [void]$b.CloseMainWindow() } }
}

function Invoke-SpotifyDebloat {
    param([Parameter(Mandatory)]$Settings)
    $task = 'Spotify debloat'
    $script:Debloated['Spotify'] = $true
    $bat = Get-DesktopPath $Settings.AppTweaks.SpotifyDebloat
    if (-not (Test-Path -LiteralPath "$env:APPDATA\Spotify") -and -not $script:IsDryRun) { Add-Result -Task $task -Status Skipped -Detail 'Spotify not installed'; return }
    if (-not (Test-Path -LiteralPath $bat)) { Add-Result -Task $task -Status Skipped -Detail 'script not found on Desktop'; return }
    Write-Log $task 'Step'
    Add-ScriptResult -Task $task -Hidden -Done (Invoke-DesktopScript -Path $bat -Answer '' -TimeoutMinutes 3)
}

# ---------------------------------------------------------------- autostart

# Programs that start with Windows: the Run keys and the Startup folders of everyone and of the signed-in user, each with the
# switch Task Manager > Startup apps uses for it (Explorer\StartupApproved), and scheduled tasks that do nothing else than start a
# program when someone signs in (ExitLag, Samsung Magician; Switch is 'task' then). Returns Id, Name, Command, Switch, Value, Off.
function Get-AutostartEntries {
    $sid = Get-ConsoleUserSid
    $user = if ($sid -and (Test-Path -LiteralPath "Registry::HKEY_USERS\$sid")) { "Registry::HKEY_USERS\$sid" } else { 'Registry::HKEY_CURRENT_USER' }
    $all = 'Registry::HKEY_LOCAL_MACHINE'
    $cv = 'Software\Microsoft\Windows\CurrentVersion'
    $list = New-Object System.Collections.Generic.List[object]
    foreach ($p in @("$all\$cv\Run", "$all\$cv\Explorer\StartupApproved\Run"),
        @("$all\Software\WOW6432Node\Microsoft\Windows\CurrentVersion\Run", "$all\$cv\Explorer\StartupApproved\Run32"),
        @("$user\$cv\Run", "$user\$cv\Explorer\StartupApproved\Run")) {
        $key = Get-Item -LiteralPath $p[0] -ErrorAction SilentlyContinue
        if (-not $key) { continue }
        foreach ($n in $key.GetValueNames()) { if ($n) { $list.Add([pscustomobject]@{ Id = "$($p[0])|$n"; Name = $n; Command = [string]$key.GetValue($n); Switch = $p[1]; Value = $n; Off = $false }) } }
    }
    $mine = [string](Get-ItemProperty -LiteralPath "$user\$cv\Explorer\Shell Folders" -ErrorAction SilentlyContinue).Startup
    foreach ($p in @([Environment]::GetFolderPath('CommonStartup'), "$all\$cv\Explorer\StartupApproved\StartupFolder"), @($mine, "$user\$cv\Explorer\StartupApproved\StartupFolder")) {
        if (-not $p[0] -or -not (Test-Path -LiteralPath $p[0])) { continue }
        foreach ($f in Get-ChildItem -LiteralPath $p[0] -File -ErrorAction SilentlyContinue | Where-Object Name -ne 'desktop.ini') {
            $target = $f.FullName
            if ($f.Extension -eq '.lnk') { try { $target = [string](New-Object -ComObject WScript.Shell).CreateShortcut($f.FullName).TargetPath } catch {} }
            $list.Add([pscustomobject]@{ Id = $f.FullName; Name = $f.BaseName; Command = $target; Switch = $p[1]; Value = $f.Name; Off = $false })
        }
    }
    foreach ($e in $list) {
        $key = Get-Item -LiteralPath $e.Switch -ErrorAction SilentlyContinue
        if ($key) { $b = $key.GetValue($e.Value); $e.Off = $b -is [byte[]] -and $b.Length -and [bool]($b[0] -band 1) }   # 02 = on, 03 = off
    }
    # Updaters run every day too, so they aren't meant.
    foreach ($t in Get-ScheduledTask -ErrorAction SilentlyContinue | Where-Object { $_.TaskPath -notlike '\Microsoft\*' -and "$($_.TaskName) $(@($_.Actions)[0].Execute)" -notmatch 'Updat' }) {
        $kinds = @($t.Triggers | Where-Object { $_ } | ForEach-Object { $_.CimClass.CimClassName })
        if (-not $kinds -or @($kinds | Where-Object { $_ -notmatch 'Logon|Boot' }).Count -or -not @($t.Actions)[0].Execute) { continue }
        $list.Add([pscustomobject]@{ Id = "task|$($t.TaskPath)$($t.TaskName)"; Name = ($t.TaskName -replace '[-_ ]*S-1-5-[\d-]+$', ''); Command = "$(@($t.Actions)[0].Execute) $(@($t.Actions)[0].Arguments)"; Switch = 'task'; Value = "$($t.TaskPath)$($t.TaskName)"; Off = [string]$t.State -eq 'Disabled' })
    }
    return $list.ToArray()
}

# What a customer calls the program behind an autostart entry: "EA app" instead of "EADM".
function Get-AutostartTitle {
    param([Parameter(Mandatory)]$Entry)
    $exe = [regex]::Match([Environment]::ExpandEnvironmentVariables($Entry.Command), '(?i)^\s*"?([a-z]:\\[^"]+?\.exe)').Groups[1].Value
    if ($exe -and (Test-Path -LiteralPath $exe)) {
        $i = (Get-Item -LiteralPath $exe).VersionInfo
        # Not "Update": Discord and others start through an Update.exe, and that reads as if updates were turned off.
        foreach ($t in $i.ProductName, $i.FileDescription) { if ("$t".Trim() -and "$t".Trim().Length -le 32 -and "$t".Trim() -ne 'Update') { return "$t".Trim() } }
    }
    foreach ($p in $exe -split '\\') { if ($p -eq $Entry.Name) { return $p } }   # "exitlag" as its folder spells it: ExitLag
    return $Entry.Name
}

# Turns off the autostart entries that came with the installed apps, the way Task Manager does, so that the customer can turn
# each one on again there. -Before: the Ids of those that didn't come with the apps. -Keep: a regex for programs that have to run
# all the time to do their job (mouse, keyboard and RGB software). What lies in the Windows folder belongs to Windows or a driver.
function Disable-NewAutostarts {
    param([string[]]$Before = @(), [string]$Keep)
    $task = 'Installed apps: start with Windows'
    if ($script:IsDryRun) { Write-Log 'would turn off the autostart entries that came with the installed apps' 'Dry'; Add-Result -Task $task -Status OK; return }
    $off = New-Object System.Collections.Generic.List[string]
    $own = New-Object System.Collections.Generic.List[string]   # of these, the ones Task Manager doesn't show
    $on = New-Object System.Collections.Generic.List[string]
    $bad = ''
    foreach ($e in @(Get-AutostartEntries | Where-Object { $Before -notcontains $_.Id -and -not $_.Off })) {
        if ([Environment]::ExpandEnvironmentVariables($e.Command).TrimStart(' ', '"') -like "$env:windir\*") { continue }
        $title = Get-AutostartTitle $e
        if ($Keep -and "$($e.Name) $($e.Command)" -match $Keep) { if (-not $on.Contains($title)) { $on.Add($title) }; continue }
        try {
            if ($e.Switch -eq 'task') {
                $at = $e.Value.LastIndexOf('\') + 1
                Disable-ScheduledTask -TaskPath $e.Value.Substring(0, $at) -TaskName $e.Value.Substring($at) -ErrorAction Stop | Out-Null
                if (-not $off.Contains($title)) { $off.Add($title); $own.Add($title) }
                continue
            }
            if (-not (Test-Path -LiteralPath $e.Switch)) { New-Item -Path $e.Switch -Force -ErrorAction Stop | Out-Null }
            $value = [byte[]](@(3, 0, 0, 0) + [BitConverter]::GetBytes([datetime]::UtcNow.ToFileTimeUtc()))
            New-ItemProperty -LiteralPath $e.Switch -Name $e.Value -Value $value -PropertyType Binary -Force -ErrorAction Stop | Out-Null
            if (-not $off.Contains($title)) { $off.Add($title) }
        } catch { $bad = $_.Exception.Message }
    }
    $also = if ($on.Count) { "; still on: $($on -join ', ')" } else { '' }
    if ($bad) { Add-Result -Task $task -Status Failed -Detail $bad }
    elseif ($off.Count) {
        $how = @($(if ($off.Count -gt $own.Count) { 'Task Manager > Startup apps' }), $(if ($own.Count) { "for $($own -join ' and ') the settings in the program itself" }) | Where-Object { $_ }) -join ', '
        Add-Result -Task $task -Status OK -Detail "turned off for $($off -join ', ')$also (to change it: $how)"
    }
    else { Add-Result -Task $task -Status Skipped -Detail "none of them does$also" }
}

# ---------------------------------------------------------------- guide steps 8, 10, 11 and ExitLag

# Sets key=value lines inside one [Section] of an INI file, adding the section or keys when missing.
function Set-IniValues {
    param([Parameter(Mandatory)][string]$Path, [Parameter(Mandatory)][string]$Section, [Parameter(Mandatory)]$Values)
    $lines = New-Object System.Collections.Generic.List[string]
    if (Test-Path -LiteralPath $Path) { foreach ($l in [IO.File]::ReadAllLines($Path)) { $lines.Add($l) } }
    $start = -1
    for ($i = 0; $i -lt $lines.Count; $i++) { if ($lines[$i].Trim() -ieq "[$Section]") { $start = $i; break } }
    if ($start -lt 0) { if ($lines.Count) { $lines.Add('') }; $lines.Add("[$Section]"); $start = $lines.Count - 1 }
    $end = $lines.Count
    for ($i = $start + 1; $i -lt $lines.Count; $i++) { if ($lines[$i] -match '^\s*\[') { $end = $i; break } }
    while ($end -gt $start + 1 -and -not $lines[$end - 1].Trim()) { $end-- }   # new keys go before the blank line
    $pairs = if ($Values -is [hashtable]) { $Values.GetEnumerator() } else { $Values.PSObject.Properties }
    foreach ($p in $pairs) {
        $line = '{0}={1}' -f $p.Name, $p.Value
        $found = $false
        for ($i = $start + 1; $i -lt $end; $i++) {
            if ($lines[$i] -match ('^\s*' + [regex]::Escape($p.Name) + '\s*=')) { $lines[$i] = $line; $found = $true; break }
        }
        if (-not $found) { $lines.Insert($end, $line); $end++ }
    }
    $dir = [IO.Path]::GetDirectoryName($Path)
    if (-not (Test-Path -LiteralPath $dir)) { New-Item -ItemType Directory -Path $dir -Force | Out-Null }
    [IO.File]::WriteAllLines($Path, $lines.ToArray())
}

# Guide step 8: the MSI Afterburner options from the guide (no autostart, voltage control unlocked, no update checks...).
function Set-AfterburnerSettings {
    param([Parameter(Mandatory)]$Cfg)
    $task = 'MSI Afterburner settings (guide step 8)'
    $dir = @("${env:ProgramFiles(x86)}\MSI Afterburner", "$env:ProgramFiles\MSI Afterburner") |
        Where-Object { Test-Path -LiteralPath (Join-Path $_ 'MSIAfterburner.exe') } | Select-Object -First 1
    if (-not $dir) {
        if ($script:IsDryRun) { Write-Log 'would apply the guide settings to MSI Afterburner (after it is installed)' 'Dry'; Add-Result -Task $task -Status OK; return }
        Add-Result -Task $task -Status Skipped -Detail 'MSI Afterburner is not installed (tick it on the Apps tab)'
        return
    }
    $file = Join-Path $dir 'Profiles\MSIAfterburner.cfg'
    if ($script:IsDryRun) { Write-Log "would set $(@($Cfg.Settings.PSObject.Properties).Count) options in $file" 'Dry'; Add-Result -Task $task -Status OK; return }
    # Afterburner writes its settings back when it closes, so it must not be running.
    $running = Get-Process -Name 'MSIAfterburner' -ErrorAction SilentlyContinue
    if ($running) { Write-Log 'Closing MSI Afterburner to change its settings...'; $running | Stop-Process -Force; Start-Sleep -Seconds 2 }
    try {
        Set-IniValues -Path $file -Section 'Settings' -Values $Cfg.Settings
        Add-Result -Task $task -Status OK -Detail $(if ($running) { 'Afterburner was closed - start it again' } else { '' })
    } catch { Add-Result -Task $task -Status Failed -Detail $_.Exception.Message }
}

# Guide step 10: ask the Microsoft Store to look for and install app updates, then open its update page.
function Update-StoreApps {
    $task = 'Microsoft Store app updates (guide step 10)'
    if ($script:IsDryRun) { Write-Log 'would start a Microsoft Store update scan and open Library > Updates' 'Dry'; Add-Result -Task $task -Status OK; return }
    try {
        $mdm = Get-CimInstance -Namespace 'root\cimv2\mdm\dmmap' -ClassName 'MDM_EnterpriseModernAppManagement_AppManagement01' -ErrorAction Stop
        $r = $mdm | Invoke-CimMethod -MethodName UpdateScanMethod -ErrorAction Stop
        if ($r.ReturnValue -and $r.ReturnValue -ne 0) { throw "the Store returned $($r.ReturnValue)" }
        Add-Result -Task $task -Status OK -Detail 'the Store installs the updates in the background; check Library > "Get updates" once more'
    } catch {
        Add-Result -Task $task -Status Manual -Detail "couldn't start it automatically: $($_.Exception.Message)"
    }
    try { Start-Process 'ms-windows-store://downloadsandupdates' } catch {}
}

# Guide step 11: untick "Allow files on this drive to have contents indexed" for the drive, its folders and files.
# Files in use (pagefile, swapfile...) are skipped like "Ignore All" in Explorer.
function Disable-DriveIndexing {
    param([string]$Drive = $env:SystemDrive)
    $task = "Turn off content indexing on $Drive (guide step 11)"
    if ($script:IsDryRun) { Write-Log "would untick 'Allow files on this drive to have contents indexed' for $Drive and everything on it" 'Dry'; Add-Result -Task $task -Status OK; return }
    try {
        $vol = Get-CimInstance -ClassName Win32_Volume -Filter ("DriveLetter='{0}'" -f $Drive.TrimEnd('\')) -ErrorAction Stop
        if ($vol -and $vol.IndexingEnabled) { Set-CimInstance -InputObject $vol -Property @{ IndexingEnabled = $false } -ErrorAction Stop }
    } catch { Write-Log "Couldn't change the drive's indexing option: $($_.Exception.Message)" 'Warn' }
    if (-not ('PostInstall.NoIndex' -as [type])) {
        Add-Type -TypeDefinition @'
using System; using System.Collections.Generic; using System.IO;
namespace PostInstall {
    public static class NoIndex {
        // Adds the "not content indexed" attribute to every folder and file under root. Returns { changed, failed }.
        public static long[] Apply(string root) {
            long changed = 0, failed = 0;
            var dirs = new Stack<string>();
            dirs.Push(root);
            while (dirs.Count > 0) {
                string dir = dirs.Pop();
                IEnumerator<string> en;
                try { en = Directory.EnumerateFileSystemEntries(dir).GetEnumerator(); } catch { failed++; continue; }
                while (true) {
                    string path;
                    try { if (!en.MoveNext()) break; path = en.Current; } catch { failed++; break; }
                    try {
                        FileAttributes a = File.GetAttributes(path);
                        if ((a & FileAttributes.NotContentIndexed) == 0) {
                            File.SetAttributes(path, a | FileAttributes.NotContentIndexed);
                            changed++;
                        }
                        if ((a & FileAttributes.Directory) != 0 && (a & FileAttributes.ReparsePoint) == 0) dirs.Push(path);
                    } catch { failed++; }
                }
            }
            return new long[] { changed, failed };
        }
    }
}
'@
    }
    Write-Log "Marking every file on $Drive as not indexed (a few minutes on a full drive)..." 'Step'
    try {
        $root = $Drive.TrimEnd('\') + '\'
        $r = [PostInstall.NoIndex]::Apply($root)
        Add-Result -Task $task -Status OK -Detail ('{0:N0} files and folders changed, {1:N0} in use or protected were skipped' -f $r[0], $r[1])
    } catch { Add-Result -Task $task -Status Failed -Detail $_.Exception.Message }
}

# ExitLag: its ExitLagPmService service isn't needed (ExitLag channel of the guide). It's Intel's PresentMon, which only
# measures FPS and hardware data; the connection doesn't use it.
function Disable-ExitLagService {
    $task = 'ExitLag: disable ExitLagPmService'
    $svc = Get-Service -Name 'ExitLagPmService' -ErrorAction SilentlyContinue
    if (-not $svc) {
        if ($script:IsDryRun) { Write-Log 'would disable the ExitLagPmService service if ExitLag is installed' 'Dry' }
        Add-Result -Task $task -Status Skipped -Detail 'ExitLag is not installed'
        return
    }
    if ($script:IsDryRun) { Write-Log 'would run: sc config ExitLagPmService start= disabled' 'Dry'; Add-Result -Task $task -Status OK; return }
    try {
        & sc.exe config ExitLagPmService start= disabled | Out-Null
        if ($LASTEXITCODE -ne 0) { throw "sc.exe exit code $LASTEXITCODE" }
        if ($svc.Status -ne 'Stopped') { Stop-Service -Name 'ExitLagPmService' -Force -ErrorAction SilentlyContinue }
        Add-Result -Task $task -Status OK
    } catch { Add-Result -Task $task -Status Failed -Detail $_.Exception.Message }
}
