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
    $d = Get-CimInstance Win32_PnPSignedDriver -Filter "DeviceClass='DISPLAY'" -ErrorAction SilentlyContinue |
        Where-Object { $_.DriverProviderName -match 'NVIDIA' }
    return [bool]$d
}

function Invoke-NvidiaSetup {
    param([Parameter(Mandatory)]$Options, [Parameter(Mandatory)]$Settings, [Parameter(Mandatory)]$Hw)
    $cfg = $Settings.Nvidia
    $driverGuide = ($Settings.Guide | Where-Object Key -eq 'nvidia-driver' | Select-Object -First 1).Url

    switch ($Options.DriverMethod) {
        'NVCleanstall' {
            Write-Log 'NVIDIA driver via NVCleanstall' 'Step'
            $exe = Find-DesktopFile -Filter 'NVCleanstall*.exe'
            if (-not $exe) {
                Add-Result -Task 'NVIDIA driver' -Status Manual -Detail 'NVCleanstall.exe not found on the Desktop'
                Add-ManualStep -Title 'Install the NVIDIA driver with NVCleanstall' -Url $cfg.NVCleanstallUrl
                break
            }
            Write-Host ''
            Write-Host '  NVCleanstall is opening. Pick "Install best driver for my hardware",' -ForegroundColor Yellow
            Write-Host '  leave "NVIDIA App" UNticked (unless you clip with it) and click Install.' -ForegroundColor Yellow
            Write-Host '  This script continues when NVCleanstall is closed.' -ForegroundColor Yellow
            Write-Host ''
            $code = Invoke-Program -FilePath $exe -TimeoutMinutes 90
            Add-Result -Task 'NVIDIA driver (NVCleanstall)' -Status OK -Detail 'NVCleanstall closed'
        }
        'Guide' {
            Write-Log 'NVIDIA driver from the FoxOS Discord channel' 'Step'
            Open-Url $driverGuide
            if (-not $script:IsDryRun) {
                Write-Host ''
                Write-Host '  The FoxOS NVIDIA driver channel was opened in your browser.' -ForegroundColor Yellow
                Write-Host '  Download and install the driver from there (without the NVIDIA App unless you clip).' -ForegroundColor Yellow
                Read-Host '  Press Enter here once the driver is installed'
            }
            Add-Result -Task 'NVIDIA driver (FoxOS channel)' -Status OK -Detail 'installed by user'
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
            $appx = Find-DesktopFile -Folder $cfg.ControlPanelFolder -Filter $cfg.ControlPanelFilter
            if (-not $appx) { Add-Result -Task 'NVIDIA Control Panel' -Status Failed -Detail 'appx not found in the Tweaking folder' }
            elseif ($script:IsDryRun) { Write-Log "would Add-AppxPackage $appx" 'Dry'; Add-Result -Task 'NVIDIA Control Panel' -Status OK -Detail 'dry run' }
            else {
                try { Add-AppxPackage -Path $appx -ErrorAction Stop; Add-Result -Task 'NVIDIA Control Panel' -Status OK }
                catch { Add-Result -Task 'NVIDIA Control Panel' -Status Failed -Detail $_.Exception.Message }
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

function Install-SelectedApps {
    param([Parameter(Mandatory)]$Apps)
    foreach ($a in $Apps) {
        if (-not $a.Id) {
            Add-Result -Task $a.Name -Status Manual -Detail 'no silent installer - download page opens at the end'
            Add-ManualStep -Title "Install $($a.Name)" -Url $a.Url -Note $a.Note
            continue
        }
        $src = if ($a.Source) { $a.Source } else { 'winget' }
        $ok = Install-WingetPackage -Id $a.Id -Name $a.Name -Source $src -AsUser:([bool]$a.AsUser)
        if (-not $ok -and $a.Url) { Add-ManualStep -Title "Install $($a.Name) manually" -Url $a.Url }
        if ($ok -and $a.After) { Add-ManualStep -Title $a.After -Url $a.AfterUrl }
    }
}

# ---------------------------------------------------------------- OpenRGB + PawnIO

function Install-OpenRgbAndPawnIo {
    param([Parameter(Mandatory)]$Cfg)
    # PawnIO first: OpenRGB uses it for SMBus (RAM / motherboard RGB) access.
    if (-not (Install-WingetPackage -Id $Cfg.PawnIoWingetId -Name 'PawnIO')) {
        Add-ManualStep -Title 'Install PawnIO' -Url $Cfg.PawnIoUrl
    }

    Write-Log 'OpenRGB' 'Step'
    if (Test-AnyPath @('%ProgramFiles%\OpenRGB\OpenRGB.exe', '%ProgramFiles(x86)%\OpenRGB\OpenRGB.exe')) {
        Add-Result -Task 'OpenRGB' -Status Skipped -Detail 'already installed'; return
    }
    try {
        $html = Get-WebText -Url $Cfg.OpenRgbReleasesUrl
        $rx = 'https://[^"''<> ]+/release_(?<v>[\d.]+)/OpenRGB_[\d.]+_Windows_64_[0-9a-f]+\.msi'
        $best = [regex]::Matches($html, $rx) | Sort-Object { ConvertTo-SortableVersion $_.Groups['v'].Value } -Descending | Select-Object -First 1
        if (-not $best) { throw 'no Windows installer link on the releases page' }
        Write-Log "Latest OpenRGB release: $($best.Groups['v'].Value)"
        $msi = Save-WebFile -Url $best.Value -Destination (Join-Path $script:WorkRoot ('Downloads\' + [IO.Path]::GetFileName($best.Value)))
        $code = Invoke-Program -FilePath "$env:windir\System32\msiexec.exe" -Arguments ('/i "{0}" /qn /norestart' -f $msi) -TimeoutMinutes 10
        Complete-InstallerResult -Name "OpenRGB $($best.Groups['v'].Value)" -Code $code
    } catch {
        Write-Log "openrgb.org download failed ($($_.Exception.Message)) - trying winget." 'Warn'
        if (-not (Install-WingetPackage -Id $Cfg.OpenRgbWingetId -Name 'OpenRGB')) {
            Add-ManualStep -Title 'Install OpenRGB' -Url $Cfg.OpenRgbReleasesUrl
        }
    }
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
