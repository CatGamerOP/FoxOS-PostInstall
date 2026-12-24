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
    if ($wingetId -and (Install-WingetPackage -Id $wingetId -Name $name)) { return $true }
    if ($local -and $Browser.PreferWinget) {
        Write-Log 'Opening the installer from the Browsers folder - please click through it.' 'Warn'
        $code = Invoke-Program -FilePath $local -TimeoutMinutes 20
        Complete-InstallerResult -Name "$name (Browsers folder)" -Code $code -Interactive
        return ($code -eq 0)
    }
    if ($Browser.Url) { Add-ManualStep -Title "Install $name" -Url $Browser.Url }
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
        if (Invoke-DesktopScript -Path $path) { Add-Result -Task $label -Status OK } else { Add-Result -Task $label -Status Failed }
    }
}

# ---------------------------------------------------------------- NVIDIA

function Test-NvidiaDriver {
    $cards = @(Get-CimInstance Win32_PnPEntity -Filter "PNPClass='Display'" -ErrorAction SilentlyContinue)
    return [bool]($cards | Where-Object { (Get-DeviceDriver $_.PNPDeviceID).DriverProviderName -match 'NVIDIA' })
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

function Invoke-NvidiaSetup {
    param([Parameter(Mandatory)]$Options, [Parameter(Mandatory)]$Settings, [Parameter(Mandatory)]$Hw)
    $cfg = $Settings.Nvidia
    $folderUrl = "https://drive.google.com/drive/folders/$($cfg.DriveFolderId)"

    switch ($Options.DriverMethod) {
        { $_ -in 'Drive', 'Guide' } {   # 'Guide' = the old Discord option in a saved selection
            Write-Log 'NVIDIA driver from the FoxOS Google Drive folder' 'Step'
            $pick = $null
            if ($Options.DriveFileId) { $pick = [pscustomobject]@{ Id = $Options.DriveFileId; Name = $Options.DriveFileName } }
            else {
                try { $pick = @(Get-NvidiaDriveDrivers -FolderId $cfg.DriveFolderId) | Select-Object -First 1 }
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
                    Write-Host ''
                    Write-Host '  The NVIDIA driver installer is opening. Leave "NVIDIA App" UNticked (unless you clip with it)' -ForegroundColor Yellow
                    Write-Host '  and finish the install. This script continues when the installer is closed.' -ForegroundColor Yellow
                    Write-Host ''
                }
                $code = Invoke-Program -FilePath $exe -TimeoutMinutes 90
                if (-not $script:IsDryRun) { Wait-NvidiaInstaller }
                Add-Result -Task "NVIDIA driver ($([IO.Path]::GetFileNameWithoutExtension($pick.Name)))" -Status OK -Detail $(if ($null -eq $code) { 'installer still running' } else { "installer closed (exit code $code)" })
            } else {
                Open-Url $folderUrl
                if (-not $script:IsDryRun) {
                    Write-Host ''
                    Write-Host "  The FoxOS NVIDIA driver folder was opened in your browser instead." -ForegroundColor Yellow
                    Write-Host '  Download the newest driver there (sign in to Google if it says the download limit is reached),' -ForegroundColor Yellow
                    Write-Host '  run it, and leave "NVIDIA App" unticked unless you clip with it.' -ForegroundColor Yellow
                    Read-Host '  Press Enter here once the driver is installed'
                }
                Add-Result -Task 'NVIDIA driver (Google Drive)' -Status Manual -Detail 'downloaded in the browser - the automatic download failed'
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
                Add-ManualStep -Title 'Install the NVIDIA driver with NVCleanstall' -Url $cfg.NVCleanstallUrl
                break
            }
            Write-Host ''
            Write-Host '  NVCleanstall is opening. Pick "Install best driver for my hardware",' -ForegroundColor Yellow
            Write-Host '  leave "NVIDIA App" UNticked (unless you clip with it) and click Install.' -ForegroundColor Yellow
            Write-Host '  This script continues when NVCleanstall is closed.' -ForegroundColor Yellow
            Write-Host ''
            # Its installer may have opened it already.
            $open = @(Get-Process -Name 'NVCleanstall' -ErrorAction SilentlyContinue)
            if ($open.Count -and -not $script:IsDryRun) {
                Write-Log 'NVCleanstall is already open - waiting for it to close.'
                $open | Wait-Process -Timeout 5400 -ErrorAction SilentlyContinue
            } else {
                $null = Invoke-Program -FilePath $exe -TimeoutMinutes 90
            }
            Add-Result -Task 'NVIDIA driver (NVCleanstall)' -Status OK -Detail 'NVCleanstall closed'
        }
    }

    if (-not ($Options.App -or $Options.ControlPanel -or $Options.Profile)) { return }

    $ok = $script:IsDryRun -or (Test-NvidiaDriver)
    while (-not $ok) {
        Write-Host ''
        $ans = Read-Host '  No NVIDIA driver detected yet. Finish the driver install and press Enter, or type S to skip the NVIDIA steps'
        if ($ans -match '^[sS]') { break }
        $ok = Test-NvidiaDriver
    }
    if (-not $ok) {
        Add-Result -Task 'NVIDIA Control Panel / profile' -Status Skipped -Detail 'no NVIDIA driver installed'
        return
    }

    if ($Options.App) {
        if (-not (Install-WingetPackage -Id $cfg.NvidiaAppStoreId -Source 'msstore' -Name 'NVIDIA App')) {
            Add-ManualStep -Title 'Install the NVIDIA App (for clipping)' -Url $cfg.NvidiaAppUrl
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
                    Add-ManualStep -Title 'Install the NVIDIA Control Panel from the Microsoft Store' -Url $cfg.ControlPanelStoreUrl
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

function Install-SelectedApps {
    param([Parameter(Mandatory)]$Apps)
    foreach ($a in $Apps) {
        if ($a.GitHub) {
            $ok = Install-GitHubReleaseApp -App $a
        } elseif ($a.Download) {
            $ok = Install-DownloadedApp -App $a
        } elseif ($a.Id) {
            $src = if ($a.Source) { $a.Source } else { 'winget' }
            $ok = Install-WingetPackage -Id $a.Id -Name $a.Name -Source $src -Scope ([string]$a.Scope)
            if ($ok -and $a.Portable) { Add-PortableShortcut -Id $a.Id -Name $a.Name }
        } else {
            Add-Result -Task $a.Name -Status Manual -Detail 'no silent installer - download page opens at the end'
            Add-ManualStep -Title "Install $($a.Name)" -Url $a.Url -Note $a.Note
            continue
        }
        if (-not $ok -and $a.Url) { Add-ManualStep -Title "Install $($a.Name) manually" -Url $a.Url }
        if ($ok -and $a.After) { Add-ManualStep -Title $a.After -Url $a.AfterUrl }
    }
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
        Add-ManualStep -Title 'Install PawnIO' -Url $Cfg.PawnIoUrl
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
        Complete-InstallerResult -Name "OpenRGB $($best.Groups['v'].Value)" -Code $code
    } catch {
        Write-Log "openrgb.org download failed ($($_.Exception.Message)) - trying winget." 'Warn'
        if (-not (Install-WingetPackage -Id $Cfg.OpenRgbWingetId -Name 'OpenRGB' -Custom $script:OpenRgbMsiProperties)) {
            Add-ManualStep -Title 'Install OpenRGB' -Url $Cfg.OpenRgbReleasesUrl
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

function Wait-DiscordModules {
    # Discord downloads its modules on first start; the debloat script needs them to exist.
    $modules = { Get-ChildItem -Path "$env:LOCALAPPDATA\Discord\app-*\modules" -Directory -ErrorAction SilentlyContinue }
    if (@(& $modules).Count -ge 5) { return $true }
    $update = Join-Path $env:LOCALAPPDATA 'Discord\Update.exe'
    if (-not (Test-Path -LiteralPath $update)) { return $false }
    Write-Log 'Starting Discord once so it can download its modules (up to 2 minutes)...'
    Start-Process -FilePath $update -ArgumentList '--processStart Discord.exe'
    for ($i = 0; $i -lt 60; $i++) {
        Start-Sleep -Seconds 2
        if (@(& $modules).Count -ge 5) { Start-Sleep -Seconds 10; return $true }
    }
    return $false
}

function Invoke-AppDebloat {
    param([Parameter(Mandatory)]$Settings, [switch]$Discord, [switch]$Spotify)
    if ($Discord) {
        $bat = Get-DesktopPath $Settings.AppTweaks.DiscordDebloat
        if (-not (Test-Path -LiteralPath "$env:LOCALAPPDATA\Discord") -and -not $script:IsDryRun) { Add-Result -Task 'Discord debloat' -Status Skipped -Detail 'Discord not installed' }
        elseif (-not (Test-Path -LiteralPath $bat)) { Add-Result -Task 'Discord debloat' -Status Skipped -Detail 'script not found on Desktop' }
        else {
            Write-Log 'Discord debloat (the script closes Discord and asks Y/N about removing the overlay)' 'Step'
            if (-not $script:IsDryRun -and -not (Wait-DiscordModules)) { Write-Log 'Discord modules not downloaded yet - run the debloat script again later.' 'Warn' }
            if (Invoke-DesktopScript -Path $bat) { Add-Result -Task 'Discord debloat' -Status OK -Detail 'the script says to run it twice: run it again after Discord updates' }
            else { Add-Result -Task 'Discord debloat' -Status Failed }
        }
    }
    if ($Spotify) {
        $bat = Get-DesktopPath $Settings.AppTweaks.SpotifyDebloat
        if (-not (Test-Path -LiteralPath "$env:APPDATA\Spotify") -and -not $script:IsDryRun) { Add-Result -Task 'Spotify debloat' -Status Skipped -Detail 'Spotify not installed' }
        elseif (-not (Test-Path -LiteralPath $bat)) { Add-Result -Task 'Spotify debloat' -Status Skipped -Detail 'script not found on Desktop' }
        else {
            Write-Log 'Spotify debloat (press a key in its window when it finishes)' 'Step'
            if (Invoke-DesktopScript -Path $bat) { Add-Result -Task 'Spotify debloat' -Status OK } else { Add-Result -Task 'Spotify debloat' -Status Failed }
        }
    }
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
