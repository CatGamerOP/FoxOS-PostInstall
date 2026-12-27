<#
.SYNOPSIS
    FoxOS post-install assistant: drivers, browser, NVIDIA, time zone, apps, OpenRGB/PawnIO and tweaks.

.DESCRIPTION
    1. Detects the motherboard, CPU, GPU and devices without drivers.
    2. Looks up the latest chipset driver (amd.com for AMD), the board's drivers on the vendor site (ASUS, ASRock,
       Gigabyte) and the PC's devices in the Microsoft Update Catalog.
    3. Shows a window where you pick what to do, then runs everything in order and logs it. After the drivers it scans
       for devices that have shown up since and installs their drivers too.
    4. Ends with a checklist of what still needs you (logins, anything that couldn't be done automatically).
    Nothing needs the FoxOS Discord customer role: the NVIDIA driver comes from the public FoxOS Google Drive folder,
    and the settings from the customer channels (steps 4.1, 5, 8, 10, 11, 12, 13) are in the checklist's How buttons.
    Made by CatGamerOP - links are in the window header and in "Credits" in config\settings.json.

.PARAMETER DryRun
    Detect, look up and show the window, but download and install nothing.

.PARAMETER NoUpdate
    Don't check GitHub for a newer version. (Otherwise the app updates itself when it starts.)

.PARAMETER SelectionFile
    Skip the window and reuse the choices saved by an earlier run (Logs\last-selection.json in the work folder).

.PARAMETER DesktopRoot
    Folder holding Browsers, 1. Drivers and 2. Tweaking. Found automatically when omitted.

.PARAMETER Theme
    Dark (black window, the default from config\settings.json) or Light.

.EXAMPLE
    .\PostInstall.ps1 -DryRun
#>
[CmdletBinding()]
param(
    [switch]$DryRun,
    [switch]$NoUpdate,
    [string]$SelectionFile,
    [string]$DesktopRoot,
    [ValidateSet('', 'Dark', 'Light')][string]$Theme = '',
    [string]$SnapshotDir
)

$ErrorActionPreference = 'Continue'
$here = $PSScriptRoot
foreach ($lib in 'Common', 'Hardware', 'Drivers', 'Tasks', 'Gui', 'Setup', 'Report') { . (Join-Path $here "lib\$lib.ps1") }

# ---------------------------------------------------------------- elevation / STA

$needRelaunch = -not (Test-IsAdmin) -or [Threading.Thread]::CurrentThread.GetApartmentState() -ne 'STA'
if ($needRelaunch) {
    $argList = @('-NoProfile', '-ExecutionPolicy', 'Bypass', '-STA', '-File', ('"{0}"' -f $PSCommandPath))
    if ($DryRun) { $argList += '-DryRun' }
    if ($NoUpdate) { $argList += '-NoUpdate' }
    if ($SelectionFile) { $argList += @('-SelectionFile', ('"{0}"' -f $SelectionFile)) }
    if ($DesktopRoot) { $argList += @('-DesktopRoot', ('"{0}"' -f $DesktopRoot)) }
    if ($Theme) { $argList += @('-Theme', $Theme) }
    $sp = @{ FilePath = 'powershell.exe'; ArgumentList = ($argList -join ' ') }
    if (-not (Test-IsAdmin)) { $sp.Verb = 'RunAs' }
    try { Start-Process @sp } catch { Write-Host "Administrator rights are required: $($_.Exception.Message)" -ForegroundColor Red; Start-Sleep 5 }
    exit
}

# ---------------------------------------------------------------- setup

$settings = Read-JsonFile (Join-Path $here 'config\settings.json')
$apps = @(Read-JsonFile (Join-Path $here 'config\apps.json'))
$script:IsDryRun = [bool]$DryRun
$workRoot = [Environment]::ExpandEnvironmentVariables($settings.WorkFolder)
Initialize-Environment -WorkRoot $workRoot
$script:DesktopDir = Resolve-DesktopRoot -ScriptRoot $here -Override $DesktopRoot
try { $Host.UI.RawUI.WindowTitle = $settings.Title } catch {}

Write-Log $settings.Title 'Title'
if ($settings.Credits.MadeBy) {
    Write-Host "  Made by $($settings.Credits.MadeBy)" -ForegroundColor DarkYellow
    foreach ($l in @($settings.Credits.Links)) { if ($l.Url) { Write-Host ('  {0,-10} {1}' -f $l.Name, $l.Url) -ForegroundColor DarkGray } }
}
Write-Log "Version        : $((Get-AppVersion -AppDir $here).ToString(3))"
Write-Log "Log file       : $($script:LogFile)"
Write-Log "Desktop folder : $($script:DesktopDir)"
if ($script:IsDryRun) { Write-Log 'DRY RUN - nothing will be downloaded or installed.' 'Dry' }

$online = Test-Internet
if ($online) { Write-Log 'Internet connection OK' 'Ok' } else { Write-Log 'No internet connection - online steps will fail. Connect and run again for drivers and apps.' 'Error' }

# ---------------------------------------------------------------- self-update

# An older copy replaces itself with the latest GitHub release, then runs that in this window.
# An update that was cut off leaves files of two versions, and this has to work with any mix of them to repair the copy:
# everything the update uses keeps its name and parameters, see "For a new release" in README.md.
if ($online -and -not $NoUpdate -and $settings.Update.Enabled) {
    if (-not (Test-UpdatableInstall -AppDir $here)) {
        Write-Log 'This copy is in a git checkout or a kept older version - it does not update itself.'
    } elseif (Update-PostInstallApp -AppDir $here -Config $settings.Update) {
        Write-Log 'Starting the new version...' 'Step'
        $fwd = @('-NoProfile', '-ExecutionPolicy', 'Bypass', '-STA', '-File', (Join-Path $here 'PostInstall.ps1'), '-NoUpdate')
        if ($DryRun) { $fwd += '-DryRun' }
        if ($SelectionFile) { $fwd += @('-SelectionFile', $SelectionFile) }
        if ($DesktopRoot) { $fwd += @('-DesktopRoot', $DesktopRoot) }
        if ($Theme) { $fwd += @('-Theme', $Theme) }
        if ($SnapshotDir) { $fwd += @('-SnapshotDir', $SnapshotDir) }
        & (Join-Path $PSHOME 'powershell.exe') @fwd
        exit $LASTEXITCODE
    }
}

Write-Log 'Detecting hardware...' 'Step'
$hw = Get-HardwareInfo
Write-HardwareSummary -Hw $hw

$catalog = Get-DriverCatalog -Hw $hw -Offline:(-not $online)
# NVIDIA drivers: those on the FoxOS Google Drive that support this card, and NVIDIA's own newest one for it.
$nvDrivers = @(); $nvUnfit = 0; $nvListFailed = $false; $nvOfficial = $null
if ($hw.HasNvidia -and $online) {
    $nvCard = [string]@($hw.Gpus | Where-Object Vendor -eq 'NVIDIA' | Sort-Object { [regex]::Match([string]$_.PnpId, 'DEV_[0-9A-F]{4}').Value } -Descending)[0].PnpId   # two cards: the newer one
    $nvOfficial = Get-NvidiaCardDriver -PnpId $nvCard -Build ([int](($hw.OsBuild -split '\.')[0]))
    if ($nvOfficial) { Write-Log "NVIDIA's newest driver for this card: $($nvOfficial.Version) ($($nvOfficial.Name))" }
    if ($settings.Nvidia.DriveFolderId) {
        try {
            $all = @(Get-NvidiaDriveDrivers -FolderId $settings.Nvidia.DriveFolderId)
            $nvDrivers = @($all | Where-Object { Test-NvidiaVersionFits -Version $_.Version -PnpId $nvCard -CardDriver $nvOfficial })
            $nvUnfit = $all.Count - $nvDrivers.Count
            Write-Log ('FoxOS NVIDIA drivers on Google Drive: ' + $(if ($nvDrivers.Count) { (@($nvDrivers | ForEach-Object { $_.Label -replace '\s+\(.*$' }) -join ', ') } else { 'none for this card' }) + $(if ($nvUnfit) { " ($nvUnfit left out: they don't support this card)" }))
        } catch { $nvListFailed = $true; Write-Log "Couldn't list the FoxOS NVIDIA driver folder on Google Drive: $($_.Exception.Message)" 'Warn' }
    }
}
$detectedTz = $null
if ($online) {
    $detectedTz = Get-TimeZoneFromIp
    if ($detectedTz) { Write-Log "Time zone from IP: $($detectedTz.Iana) -> $($detectedTz.WindowsId)" }
}

# ---------------------------------------------------------------- choices

Initialize-Gui -Theme $(if ($Theme) { $Theme } else { $settings.Theme })
if ($SelectionFile) {
    $sel = Read-JsonFile $SelectionFile
    Write-Log "Using saved choices from $SelectionFile"
} else {
    $installedApps = @(Get-InstalledApps -Apps $apps)
    if ($installedApps) { Write-Log ('Already installed (left unticked): ' + ($installedApps -join ', ')) }
    $rgbInstalled = Get-RgbToolsInstalled
    if ($rgbInstalled.OpenRgb -and $rgbInstalled.PawnIo) {
        if ($rgbInstalled.OpenRgbServiceOn) { Write-Log 'OpenRGB and PawnIO are already installed, but the OpenRGB service is on - step 9 ticked to turn it off' }
        else { Write-Log 'OpenRGB and PawnIO are already installed - step 9 left unticked' }
    }
    Write-Log 'Waiting for your choices in the setup window...' 'Step'
    $sel = Show-PostInstallGui -Hw $hw -Catalog $catalog -Apps $apps -Settings $settings -DetectedTimeZone $detectedTz -Online $online -NvidiaDrivers $nvDrivers -NvidiaUnfit $nvUnfit -NvidiaListFailed:$nvListFailed -NvidiaOfficial $nvOfficial -InstalledApps $installedApps -RgbInstalled $rgbInstalled -SnapshotDir $SnapshotDir
    if (-not $sel) { Write-Log 'Cancelled - nothing was changed.' 'Warn'; Start-Sleep -Seconds 2; exit }
}
try { $sel | ConvertTo-Json -Depth 5 | Set-Content -LiteralPath (Join-Path $workRoot 'Logs\last-selection.json') -Encoding UTF8 } catch {}

# One part of the run. -Tab: the tab of the setup window that its boxes are on, for the advice when something fails.
function Invoke-Section {
    param([string]$Name, [scriptblock]$Body, [string]$Tab)
    Write-Log $Name 'Title'
    $script:Tab = $Tab
    try { & $Body } catch { Add-Result -Task $Name -Status Failed -Detail $_.Exception.Message }
}

# ---------------------------------------------------------------- run

$clock = [Diagnostics.Stopwatch]::StartNew()   # not Get-Date: setting the time zone and the clock makes that jump by hours
Remove-StalePortableShortcut -Apps $apps
# What starts with Windows now. Entries that come with the browsers and apps are turned off at the end, those of drivers aren't.
$autostartBefore = @(if ($sel.NoAutostart) { Get-AutostartEntries | ForEach-Object Id })
$selectedApps = @($apps | Where-Object { $sel.Apps -contains $_.Name })
$selectedBrowsers = @($settings.Browsers | Where-Object { $sel.Browsers -contains $_.Key })
$selectedDrivers = @($catalog.Items | Where-Object { $sel.Drivers -contains $_.Url } |
    Sort-Object @{ e = { [array]::IndexOf($script:DriverCategoryOrder, $_.Category) } })

$needsWinget = @($selectedApps | Where-Object Id).Count -or $selectedBrowsers.Count -or $sel.Rgb -or $sel.Nvidia.App -or   # the other apps don't use winget
    $sel.Nvidia.ControlPanel -or $sel.Nvidia.DriverMethod -eq 'NVCleanstall'   # their Store / winget fallback when the Desktop file is missing
if ($online -and $needsWinget) {
    Invoke-Section 'Preparing winget' {
        if (Initialize-Winget) { Write-Log "winget: $(Get-WingetPath)" 'Ok' }
        else { Add-Result -Task 'winget' -Status Failed -Detail 'App installs will fail - install "App Installer" from the Microsoft Store' }
    }
}

if ($sel.TimeZoneId -or $sel.SyncClock) {
    Invoke-Section 'Time zone and clock (guide step 6)' -Tab 'System & Tweaks' {
        if ($sel.TimeZoneId) { Set-SystemTimeZone -Id $sel.TimeZoneId }
        if ($sel.SyncClock -and $online) { Sync-SystemClock }
    }
}

if ($selectedBrowsers.Count) {
    Invoke-Section 'Browser (guide step 3)' -Tab 'Browser' {
        foreach ($b in $selectedBrowsers) { [void](Install-Browser -Browser $b -Hw $hw) }
    }
}
$autostartBrowsers = @(if ($sel.NoAutostart) { Get-AutostartEntries | ForEach-Object Id | Where-Object { $autostartBefore -notcontains $_ } })

# Devices without a driver that the Update Catalog couldn't be asked about while the window was prepared: tried again after
# the drivers, unless another source's driver for them was in the list (then ticking it was the user's choice).
$listed = @($catalog.Items | ForEach-Object { $_.Targets } | ForEach-Object { $_.PnpId })
$unchecked = @($catalog.Status.Unchecked | Where-Object { $_.State -eq 'Missing' -and $listed -notcontains $_.PnpId } | ForEach-Object PnpId)
foreach ($id in $unchecked) { $script:DeviceNotes[$id] = "couldn't be looked up (the Update Catalog didn't answer)" }
if (-not $online) { foreach ($d in @($hw.Devices | Where-Object State -eq 'Missing')) { $script:DeviceNotes[$d.PnpId] = "couldn't be looked up (no internet connection)" } }
$rescan = $online -and $sel.RescanDevices -ne $false -and ($selectedDrivers.Count -or $unchecked)
if ($selectedDrivers.Count -or $rescan -or $sel.OpenSupportPage -or $hw.MissingDevices.Count) {
    Invoke-Section 'Drivers' -Tab 'Drivers' {
        foreach ($d in $selectedDrivers) { Install-DriverItem -Item $d -Silent:([bool]$sel.DriversSilent) }
        if ($rescan) {
            Install-NewDeviceDrivers -Hw $hw -Known @($hw.Devices | ForEach-Object PnpId | Where-Object { $unchecked -notcontains $_ }) -Silent:([bool]$sel.DriversSilent)
        }
        if (-not $script:IsDryRun) {
            $declined = @($catalog.Items | Where-Object { $sel.Drivers -notcontains $_.Url } | ForEach-Object { $_.Targets } | ForEach-Object { $_.PnpId })
            Add-MissingDeviceStep -Declined $declined -SupportUrl $catalog.Status.SupportUrl
        }
        if ($sel.OpenSupportPage -and $catalog.Status.SupportUrl) {
            $page = if ($hw.BoardVendor -eq 'Other') { "the support page of your PC's maker for drivers ($($hw.BoardManufacturer) $($hw.BoardProduct))" } else { "the $($hw.BoardVendor) support page for $($hw.BoardProduct) drivers" }
            Add-ManualStep -Title "Check $page" -Url $catalog.Status.SupportUrl -Note 'chipset, LAN, Wi-Fi/Bluetooth, Intel ME / Serial IO if listed'
        }
    }
}

if ($hw.HasNvidia -and ($sel.Nvidia.DriverMethod -ne 'Skip' -or $sel.Nvidia.ControlPanel -or $sel.Nvidia.Profile -or $sel.Nvidia.App)) {
    Invoke-Section 'NVIDIA (guide steps 4 and 4.1)' -Tab 'GPU' { Invoke-NvidiaSetup -Options $sel.Nvidia -Settings $settings -Hw $hw }
}
# What the drivers have added (Realtek's sound service, say) stays on.
if ($sel.NoAutostart) { $autostartBefore += @(Get-AutostartEntries | ForEach-Object Id | Where-Object { $autostartBrowsers -notcontains $_ }) }
if ($sel.AmdDriverPage) {
    Add-ManualStep -Title 'Install the AMD Adrenalin graphics driver' -Url $settings.AmdGpuDriverUrl -Note 'Radeon Software Slimmer and the AMD tweaks are in 2. Tweaking\GPU\AMD'
}

if ($selectedApps.Count) {
    # The debloat scripts close their app, so they run as soon as it is installed and not later, when it's in use already.
    $then = @{}
    if ($sel.DiscordDebloat) { $then['Discord'] = { Invoke-DiscordDebloat -Settings $settings -RemoveOverlay:([bool]$sel.DiscordOverlay) -JustInstalled } }
    if ($sel.SpotifyDebloat) { $then['Spotify'] = { Invoke-SpotifyDebloat -Settings $settings } }
    Invoke-Section 'Apps (guide step 7)' -Tab 'Apps' { Install-SelectedApps -Apps $selectedApps -Then $then }
}

if ($sel.Rgb) {
    Invoke-Section 'OpenRGB and PawnIO (guide step 9)' -Tab 'System & Tweaks' { Install-OpenRgbAndPawnIo -Cfg $settings.Rgb }
}

if (($sel.BrowserTweaks -and $selectedBrowsers.Count) -or $sel.DiscordDebloat -or $sel.SpotifyDebloat -or $sel.AfterburnerSettings -or $sel.ExitLagService) {
    Invoke-Section 'Tweaks (guide steps 8, 12 and 13)' -Tab 'Browser' {
        if ($sel.BrowserTweaks) { foreach ($b in $selectedBrowsers) { Invoke-BrowserTweaks -Browser $b } }
        $script:Tab = 'System & Tweaks'
        if ($sel.DiscordDebloat -and -not $script:Debloated['Discord']) { Invoke-DiscordDebloat -Settings $settings -RemoveOverlay:([bool]$sel.DiscordOverlay) }
        if ($sel.SpotifyDebloat -and -not $script:Debloated['Spotify']) { Invoke-SpotifyDebloat -Settings $settings }
        if ($sel.AfterburnerSettings) { Set-AfterburnerSettings -Cfg $settings.Afterburner }
        if ($sel.ExitLagService) { Disable-ExitLagService }
    }
}

if ($sel.NoAutostart -and ($selectedApps.Count -or $selectedBrowsers.Count)) {
    Invoke-Section 'Autostart' -Tab 'System & Tweaks' { Disable-NewAutostarts -Before $autostartBefore -Keep $settings.AutostartKeep }
}

if (($sel.StoreUpdates -and $online) -or $sel.DisableIndexing) {
    Invoke-Section 'Windows (guide steps 10 and 11)' -Tab 'System & Tweaks' {
        if ($sel.StoreUpdates -and $online) { Update-StoreApps }
        if ($sel.DisableIndexing) { Disable-DriveIndexing -Drive $env:SystemDrive }
    }
}

# ---------------------------------------------------------------- summary

Update-LateApps
$elapsed = $clock.Elapsed
Write-Log ('Done in {0:00}:{1:00}' -f [math]::Floor($elapsed.TotalMinutes), $elapsed.Seconds) 'Title'
foreach ($r in $script:Results) {
    $lvl = switch ($r.Status) { 'OK' { 'Ok' } 'Failed' { 'Error' } 'Manual' { 'Warn' } default { 'Info' } }
    Write-Log ('{0,-8} {1}{2}' -f $r.Status, $r.Task, $(if ($r.Detail) { " - $($r.Detail)" } else { '' })) $lvl
}

# Checklist: what didn't work, then what was collected while running (logins...), then the guide's settings in guide order.
$checklist = New-Object System.Collections.Generic.List[object]
foreach ($s in @(Get-ResultSteps -Results $script:Results -ManualSteps $script:Manual -SupportUrl $catalog.Status.SupportUrl -HelpUrl $settings.SupportUrl)) { if ($s) { $checklist.Add($s) } }
foreach ($m in $script:Manual) { $checklist.Add($m) }
if ($sel.ShowChecklist) {
    $nvidiaMissing = $hw.HasNvidia -and -not $script:IsDryRun -and -not (Test-NvidiaDriver)
    $haveApps = @(Get-InstalledApps -Apps $apps)   # read again: also counts what was just installed, wherever it went
    foreach ($g in $settings.Guide) {
        if ($g.Only -eq 'nvidia' -and -not $hw.HasNvidia) { continue }
        if ($g.ShowAtEnd -eq $false -and -not ($g.Key -eq 'nvidia-driver' -and $nvidiaMissing)) { continue }
        # App / browser settings only when that app was picked or is installed.
        if ($g.Apps -or $g.Detect -or $g.Browser) {
            $br = if ($g.Browser) { $settings.Browsers | Where-Object Key -eq $g.Browser | Select-Object -First 1 } else { $null }
            $want = (@($g.Apps | Where-Object { $sel.Apps -contains $_ -or $haveApps -contains $_ }).Count -gt 0) -or (Test-AnyPath $g.Detect) -or
                ($g.Browser -and ($sel.Browsers -contains $g.Browser -or ($br -and (Test-AnyPath $br.DetectPaths))))
            if (-not $want) { continue }
        }
        # Steps the post-install already did.
        if ($g.SkipIfDone -and ($script:Results | Where-Object { $_.Status -eq 'OK' -and $_.Task -like "$($g.SkipIfDone)*" })) { continue }
        $url = if ($g.Url -eq '{BoardSupportUrl}') { $catalog.Status.SupportUrl } else { $g.Url }   # this board's support page, when known
        $title = $g.Title
        if ($g.Key -eq 'nvidia-driver') {
            # Not when there is a step for it already, and not the FoxOS folder when nothing in it supports this card.
            if (@($script:Results | Where-Object { $_.Task -like 'NVIDIA driver*' -and $_.Status -in 'Failed', 'Manual' }).Count) { continue }
            if (-not $nvDrivers.Count -and ($nvUnfit -or ($nvListFailed -and $nvOfficial.Ended))) {
                $url = $settings.Nvidia.DriverPageUrl
                $title = "Install the NVIDIA driver $(if ($nvOfficial) { "$($nvOfficial.Version) " })from nvidia.com$(if ($nvUnfit) { " (the FoxOS drivers don't support this card)" })"
            }
        }
        $checklist.Add([pscustomobject]@{ Title = "Step $($g.Step): $title"; Url = $url; Note = ''; Details = (@($g.Details) -join "`n") })
    }
    if ($settings.PostInstallGuideUrl) { $checklist.Add([pscustomobject]@{ Title = 'FoxOS Post Install Guide (the full guide; its step numbers differ from the ones here)'; Url = $settings.PostInstallGuideUrl; Note = ''; Details = '' }) }
}

# The same list as a page on the Desktop: it is still there after a restart, and holds the report for support.
$appVersion = (Get-AppVersion -AppDir $here).ToString(3)
$report = Get-SupportReport -Hw $hw -Results $script:Results -Version $appVersion -Elapsed $elapsed -LogFile $script:LogFile
$stepsFile = Save-StepsPage -OnlyUpdate:($checklist.Count -eq 0) -Html (ConvertTo-StepsPage -Steps $checklist -Results $script:Results -Report $report -Version $appVersion -HelpUrl $settings.SupportUrl -LogFile $script:LogFile)
if ($stepsFile) { Write-Log "Everything that is left is saved on the Desktop: $stepsFile" 'Ok' }

$action = 'Close'
if ($SnapshotDir -or -not $SelectionFile) {
    $action = Show-FinishWindow -Results $script:Results -ManualSteps $checklist -RebootNeeded $script:RebootNeeded -Title $settings.Title -LogFile $script:LogFile -Credits $settings.Credits -Report $report -StepsFile $stepsFile -SnapshotDir $SnapshotDir
}

if ($sel.Reboot -or $action -eq 'Restart') {
    if ($script:IsDryRun) { Write-Log 'would restart the PC now' 'Dry' }
    else {
        Write-Log 'Restarting in 15 seconds (run "shutdown /a" to cancel)...' 'Warn'
        & shutdown.exe /r /t 15 /c "Post-install finished - restarting"
    }
} elseif ($script:RebootNeeded) {
    Write-Log 'Restart the PC to finish the driver installs.' 'Warn'
}
