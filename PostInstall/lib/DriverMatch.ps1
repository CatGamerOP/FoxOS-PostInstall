# Which of the drivers found this PC needs: made for a hardware ID of one of its devices, newer than what is installed, and without
# changing anything nobody asked about. Loaded by Drivers.ps1.
# Windows PowerShell 5.1 compatible. Keep this file ASCII-only.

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

# Would Windows itself take a driver instead of the one a device uses? How exactly it is made for the device counts first, then its
# date, then its version. $false as well when that can't be told, because one of the dates isn't known. -Ids: those the driver lists.
function Test-WindowsPrefers {
    param([string]$Version, $Date, [Parameter(Mandatory)]$Device, $Ids)
    if (-not $Version -or -not $Device.DriverVersion -or (Compare-DriverVersion $Version $Device.DriverVersion) -eq 0) { return $false }
    $own = Get-DeviceMatchingId $Device.PnpId
    if ($own -and $Ids) {
        $have = [array]::IndexOf([object[]]@($Device.Ids), $own)
        $new = Get-MatchRank -Device $Device -DriverIds $Ids
        if ($have -ge 0 -and $new -ge 0 -and $new -ne $have) { return $new -lt $have }
    }
    if (-not $Date -or -not $Device.DriverDate) { return $false }
    $days = ([datetime]$Date - [datetime]$Device.DriverDate).TotalDays   # (the catalog's list is up to a day off)
    return ($days -ge 2 -or ($days -gt -2 -and (Compare-DriverVersion $Version $Device.DriverVersion) -gt 0))
}

# Is a driver whose .inf file is known (-Ids: what it lists) newer than what a device uses? Made more exactly for the device, Windows
# takes a higher version although its date is older.
function Test-NewerFile {
    param([string]$Version, $Date, [Parameter(Mandatory)]$Device, $Ids)
    if (Test-NewerDriver -Version $Version -Date $Date -Device $Device) { return $true }
    if (-not $Ids -or -not (Test-WindowsPrefers -Version $Version -Date $Date -Device $Device -Ids $Ids)) { return $false }
    return (Test-NewerDriver -Version $Version -Device $Device)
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
# Updates left unticked: storage and graphics ($script:AskFirst); mice, headsets... (their maker's app looks after those); sound
# add-ons such as Realtek's or Dolby's (tuned per PC maker, they belong to the installed sound driver).
function Get-DriverOffer {
    param($Cand)
    $d = $Cand.Device
    # A package is named after one of the devices it is for. Whether one of them needs to be asked about goes by the device itself.
    $cat = if ($d.Category -in $script:AskFirst) { $d.Category } else { $Cand.Item.Category }
    $date = Get-CandidateDate $Cand
    $newer = [bool]($Cand.Exact -and (Test-NewerFile -Version $Cand.Ver -Date $date -Device $d -Ids $Cand.Ids))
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
            return @{ Tick = ($cat -notin $script:AskFirst -and -not $gadget -and -not $addOn); Text = $update }
        }
    }
}

# The date of the driver itself, $null when it isn't known: vendor sites only give the date of the release.
function Get-CandidateDate {
    param($Cand)
    if ($Cand.Date) { return $Cand.Date }   # from its .inf
    if ($Cand.Item.Source -eq 'catalog') { return $Cand.Item.Date }
    return $null
}

# Windows gives a package to every device its .inf files list, not only to those it is offered for. Would that change this device
# without anybody having been asked? What is offered and ticked by itself is fine, unless the decision about the device has been
# made before (-Settled). -Cand: Item, Device, Ver, Exact and, if known, Date and Ids of the driver.
function Test-UnaskedChange {
    param([Parameter(Mandatory)]$Cand, [switch]$Settled)
    $offer = Get-DriverOffer $Cand
    if ($offer) { return [bool]($Settled -or -not $offer.Tick) }
    # Not offered, because it isn't worth it. Windows' own driver would be replaced all the same,
    if ($Cand.Device.State -eq 'Generic') { return [bool]($Settled -or $Cand.Device.Category -in $script:AskFirst) }
    if ($Cand.Device.State -ne 'Vendor') { return $false }
    # and a maker's too when Windows likes this one better (a lower version with a later date, another build for a Realtek network chip),
    # or when nobody can say which version it is (a package with only an installer in it) and Windows may start from the device.
    if (-not $Cand.Exact -and $Cand.Device.Category -in $script:AskFirst) { return $true }
    $ids = if ($Cand.Ids) { $Cand.Ids } else { $Cand.Item.HardwareIds }
    return (Test-WindowsPrefers -Version $Cand.Ver -Date (Get-CandidateDate $Cand) -Device $Cand.Device -Ids $ids)
}

# ---------------------------------------------------------------- catalog + matching

function Get-DriverCatalog {
    param([Parameter(Mandatory)]$Hw, [Parameter(Mandatory)]$Monitors, [switch]$Offline)   # -Monitors: Monitors in config\settings.json
    $items = New-Object System.Collections.Generic.List[object]
    $status = [pscustomobject]@{ Ok = $false; Message = ''; SupportUrl = ''; Uncovered = @(); UpToDate = @(); Unchecked = @(); Monitors = @(); MonitorsFine = @(); MonitorListDown = $false; NotNeeded = @{} }   # NotNeeded: address of a package -> why this PC doesn't need it; Monitors: those nothing was found for; MonitorsFine: what is said about those that need nothing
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
    if (-not $Offline) { foreach ($m in @(Get-MonitorDriverItems -Devices $Hw.Devices -Cfg $Monitors)) { if ($m) { $items.Add($m) } } }
    # Every device in the Microsoft Update Catalog, next to the drivers found so far: the newest wins per device.
    $look = $null
    if (-not $Offline) {
        $look = Get-CatalogDriverItems -Devices $Hw.Devices -Build ([int](($Hw.OsBuild -split '\.')[0]))
        foreach ($c in $look.Items) { $items.Add($c) }
        $status.Unchecked = @($look.Unchecked)
    }

    $matched = @(Select-MatchingDrivers -Items $items -Hw $Hw -Status $status)
    if (-not $Offline) {
        $status.Monitors = @(Get-MonitorsWithoutDriver -Devices $Hw.Devices -Cfg $Monitors)
        $status.MonitorListDown = $script:MonitorListsDown.Count -gt 0
        $status.MonitorsFine = @($script:MonitorsFine.Values | Sort-Object -Unique)
        if ($status.Monitors) { Write-Log "No driver found for: $(@($status.Monitors | ForEach-Object { "$($_.Name) (monitor by $($_.Maker))" }) -join ', ')" }
    }
    if ($look -and $look.UpToDate) {
        $names = @($look.UpToDate | ForEach-Object { "$($_.Name) $($_.DriverVersion)" } | Select-Object -Unique | Where-Object { $status.UpToDate -notcontains $_ })
        if ($names) { Write-Log ('Up to date with the Update Catalog: ' + ($names -join ', ')) 'Ok' }
        $status.UpToDate = @($status.UpToDate) + $names
    }
    if ($status.Ok) {
        $fromSite = @($matched | Where-Object { $_.Source -notin 'amd.com', 'Desktop', 'catalog' -and -not $_.Monitors })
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
    if ($Item.Source -eq 'Desktop' -or $Item.Monitors -or $Item.Category -in 'Chipset', 'ME', 'Graphics') { return $false }   # (Monitors: from a list that says what is in it)
    try { return ([uri]$Item.Url).AbsolutePath -match '\.zip$' } catch { return $false }
}

# Keeps only the drivers this PC needs and that are newer than what is installed:
# - Chipset software: one package (amd.com's for AMD CPUs, the board vendor's INF for Intel), unless the installed
#   chipset software (Programs and Features) is the same version or newer.
# - Everything else is matched to devices by hardware ID: the package's .inf files, or the IDs the Microsoft Update
#   Catalog lists the driver for. Packages with only an installer inside fall back to chip maker + device type (Intel ME
#   packages: the ME controller). Each device keeps its newest matching driver; Get-DriverOffer decides whether it is
#   offered (see there).
# A package that would also change a working device nobody gets an update for without asking (Test-UnaskedChange) isn't ticked, and
# it says so.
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
    $files = @{}   # package -> what its .inf files say
    foreach ($it in $rest) {
        if ($mePick -and $it.Id -eq $mePick.Id) {
            $it.Match = 'ME controller'
            foreach ($d in $devices | Where-Object Category -eq 'ME') { $cands.Add([pscustomobject]@{ Item = $it; Device = $d; Rank = 1; Exact = $true; Ver = $it.Version }) }
            continue
        }
        # Its .inf files: read from the website above, or kept when it was unpacked and held back (Install-DriverItem). They say more than
        # the page a package was found on.
        $scan = if ((Test-ScannablePackage $it) -or $cache.ContainsKey($it.Url)) { Get-PackageHardwareIds -Item $it -Cache $cache } else { $null }
        if ($scan -and $scan.Ok -and $scan.Infs.Count) { $files[$it.Id] = $scan.Infs }
        if ($it.HardwareIds.Count -and -not $files[$it.Id]) {
            $it.Match = 'hardware ID'
            foreach ($id in $it.HardwareIds) {
                $key = ConvertTo-MatchId $id
                if ($index.ContainsKey($key)) {
                    foreach ($d in $index[$key]) {
                        if ($it.Monitors -and -not $it.Monitors[$d.PnpId]) { continue }   # another model with the same ID
                        # (A monitor's package that is only good for its color profile comes after a driver from the catalog.)
                        $cands.Add([pscustomobject]@{ Item = $it; Device = $d; Rank = $(if ($it.ColorOnly -contains $d.PnpId) { 1 } else { 2 }); Exact = $true; Ver = $it.Version })
                    }
                }
            }
            continue
        }
        if ($files[$it.Id]) {
            $it.Match = 'hardware ID'
            foreach ($inf in $scan.Infs) {
                if (-not $inf.Ids.Overlaps($allIds)) { continue }
                $common = [Collections.Generic.HashSet[string]]::new($inf.Ids)
                $common.IntersectWith($allIds)
                foreach ($id in $common) {
                    foreach ($d in $index[$id]) {
                        $cands.Add([pscustomobject]@{ Item = $it; Device = $d; Rank = 2; Exact = [bool]$inf.Version; Ver = $(if ($inf.Version) { $inf.Version } else { $it.Version }); Date = $inf.Date; Ids = $inf.Ids })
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

    # The devices a package would change without being asked: see above.
    $chosen = { param($Device) -not $Only -or $Only -contains $Device.PnpId }
    $settled = @($devices | Where-Object { -not (& $chosen $_) } | ForEach-Object PnpId)
    $side = @{}
    foreach ($c in $cands) {
        if (-not (Test-UnaskedChange -Cand $c -Settled:($settled -contains $c.Device.PnpId))) { continue }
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
        # (Rank 1: matched by the kind of device only, so the version is the package's and not surely the driver's.)
        $it.Targets = @($offers | ForEach-Object { [pscustomobject]@{ PnpId = $_.Hit.Device.PnpId; Name = $_.Hit.Device.Name; Category = $_.Hit.Device.Category; Version = $_.Hit.Device.DriverVersion; State = $_.Hit.Device.State; Ids = @($_.Hit.Device.Ids); Wanted = $(if ($_.Hit.Exact -and $_.Hit.Rank -ge 2) { $_.Hit.Ver } else { '' }); Ask = $_.Hit.Device.State -ne 'Missing' -and $_.Hit.Device.Category -in $script:AskFirst } })
        $it.Settled = $settled
        $more = if ($offers.Count -gt 1) { " (+$($offers.Count - 1) more)" } else { '' }
        $it.Reason = "$($main.Hit.Device.Name)$more - $($main.Text)"
        $it.Installed = Get-InstalledText $main.Hit.Device
        if ($main.Hit.Exact -and $main.Hit.Ver -and $main.Hit.Ver -ne $it.Version) { $it.Version = $main.Hit.Ver }   # show the driver's own version
        $it.Recommended = [bool]$main.Tick
        # Intel graphics without Intel's driver, and no other graphics card to do the work: the GPU tab has nothing for this PC.
        if ($it.Category -eq 'Graphics' -and $main.Hit.Device.Vendor -eq 'Intel' -and $main.Hit.Device.State -ne 'Vendor' -and -not $Hw.HasNvidia -and -not $Hw.HasAmdGpu) { $it.Recommended = $true }
        # (Nobody ticks this one by itself: then every device it is offered for is meant when somebody does.)
        $meant = if ($main.Tick) { @($main.Hit.Device.PnpId) } else { @($offers | ForEach-Object { $_.Hit.Device.PnpId }) }
        $others = @(if ($side.ContainsKey($it.Id)) { $side[$it.Id].Values | Where-Object { $meant -notcontains $_.PnpId } })
        # With its .inf files known: also what the installation would hold it back for (Install-DriverItem asks the same function).
        if ($files[$it.Id]) {
            $more = @(Get-UnaskedInfs -Item $it -Infs $files[$it.Id] -Devices $devices | Where-Object { $_.For.Count } | ForEach-Object { $_.Others })
            $others += @($devices | Where-Object { $more -contains $_.PnpId -and @($others | ForEach-Object PnpId) -notcontains $_.PnpId })
        }
        if ($others) {
            $it.Recommended = $false
            $it.AlsoIds = @($others | ForEach-Object PnpId)
            $it.AlsoChanges = @($others | ForEach-Object { "$($_.Name)$(if ($_.DriverVersion) { " (now $($_.DriverVersion))" })" } | Select-Object -Unique)
            $it.Reason = "Also changes $($it.AlsoChanges -join ', ')! $($it.Reason)"
        }
        if ($it.Category -eq 'Monitor') { foreach ($t in $it.Targets) { $script:MonitorsCovered[$t.PnpId] = $true } }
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
