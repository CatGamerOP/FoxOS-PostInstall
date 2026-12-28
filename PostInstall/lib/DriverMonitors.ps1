# Monitors: their makers' own packages (the name, the modes and the color profile of a monitor), found through lists in this project,
# and the color profile Windows uses for a screen. Loaded by Drivers.ps1.
# Windows PowerShell 5.1 compatible. Keep this file ASCII-only.
#
# - Microsoft's Update Catalog has hardly any gaming monitor, and no maker's website can be asked for the ID a monitor has in Windows
#   (AUS27FD). So the packages on those websites were read once, and lists say which one is for which monitor: monitors/AUS.json in
#   this project on GitHub, made by tools\Update-MonitorList.ps1. The files themselves always come from the maker.
# - The ID alone doesn't say which model it is: AOC2703 is thirty of them, and a color profile for another model is worse than none. So the
#   name the monitor gives itself has to fit too. Many only say "LG ULTRAGEAR". But they also say which red, green and blue they have, and
#   so does a color profile. Measured with 1,100 real monitors: with their own profile most agree to 0.01, with any other 4 of 100. And a
#   few profiles say something quite different from what the monitor itself does, although the name fits: those aren't used either.
# - Windows installs a package without a word when Microsoft has signed it. When only the maker has, it asks, and one without a
#   signature it refuses. And a few install a program along with it (ASUS' DisplayWidget Center, HP's app from the Store). Of all
#   these only the color profile is used, with Windows' own functions for it.
# - A color profile that somebody has picked for a screen by hand stays: Windows prefers it to the one that comes with a driver.
# - Windows keeps all color profiles in one folder, and LG calls fifteen different ones ULTRAGEAR.ICM. A driver replaces the one that is there,
#   whichever monitor uses it, and a profile that is added alone doesn't get there, without a word. So when its name is taken by another one,
#   the driver stays out and the profile gets a name of its own.
# - Without a graphics driver Windows doesn't know what is connected (MONITOR\DEFAULT_MONITOR), so monitors are looked at again after it.

$script:MonitorLists = @{}        # maker (AUS) -> its packages, once read
$script:MonitorListsDown = @{}    # maker -> why its list couldn't be read
$script:MonitorsFine = @{}        # device path -> what to say about a monitor whose maker has a driver that is of no use
$script:MonitorsLooked = @{}      # device path -> $true: its maker's list was asked
$script:MonitorsCovered = @{}     # device path -> $true: a driver was found for it, whatever became of that
$script:MonitorsDone = @{}        # device path -> $true: not to be looked for in the Update Catalog
$script:MonitorMakers = $null     # Monitors.Makers in config\settings.json
$script:ColorFolder = Join-Path $env:windir 'System32\spool\drivers\color'
# Makers that give one ID to several models (AOC a quarter of its IDs, MSI every 16th, the others hardly any): there the name decides alone,
# and it has to be the very same (AOC's 2790G5 is for games, its 2790 for the office).
$script:SharedMonitorIds = 'AOC', 'MSI'

# ---------------------------------------------------------------- which monitor is it

# The ID of a monitor without "MONITOR\": three letters for its maker and four digits. '' when Windows doesn't know what is connected.
function Get-MonitorId {
    param([Parameter(Mandatory)]$Device)
    foreach ($i in @($Device.Ids)) { if ($i -match '^MONITOR\\([A-Z]{3}[0-9A-F]{4})$') { return $Matches[1] } }
    return ''
}

# What a monitor says about itself in its EDID, which Windows keeps with the device: Name ("PG27AQDM", '' when it gives none), Colors, its red,
# green and blue as x and y of the CIE 1931 diagram ($null when they make no sense), and Inch, its diagonal (0: unknown).
function Get-MonitorInfo {
    param([Parameter(Mandatory)][string]$PnpId)
    $key = [Microsoft.Win32.Registry]::LocalMachine.OpenSubKey("SYSTEM\CurrentControlSet\Enum\$PnpId\Device Parameters")
    if (-not $key) { return (ConvertFrom-Edid $null) }
    try { return (ConvertFrom-Edid $key.GetValue('EDID')) } finally { $key.Close() }
}
function ConvertFrom-Edid {
    param($Edid)
    $r = [pscustomobject]@{ Name = ''; Colors = $null; Inch = 0.0 }
    if ($Edid -isnot [byte[]] -or $Edid.Length -lt 128) { return $r }
    foreach ($o in 54, 72, 90, 108) {   # four descriptors; 0xFC is the name
        if ($Edid[$o] -eq 0 -and $Edid[$o + 1] -eq 0 -and $Edid[$o + 3] -eq 0xFC) { $r.Name = ([Text.Encoding]::ASCII.GetString($Edid, $o + 5, 13) -split "[`n`0]")[0].Trim(); break }
    }
    # Numbers of 10 bits: the upper 8 have a byte of their own, the lower 2 share one.
    $c = foreach ($n in @(27, 25, 6), @(28, 25, 4), @(29, 25, 2), @(30, 25, 0), @(31, 26, 6), @(32, 26, 4)) { (([int]$Edid[$n[0]] -shl 2) + (([int]$Edid[$n[1]] -shr $n[2]) -band 3)) / 1024 }
    if ($c[0] -gt 0.4 -and $c[3] -gt 0.4 -and $c[4] -gt 0.05) { $r.Colors = $c }
    if ($Edid[21] -and $Edid[22]) { $r.Inch = [math]::Sqrt([math]::Pow($Edid[21], 2) + [math]::Pow($Edid[22], 2)) / 2.54 }   # (they are centimeters)
    return $r
}

# The words in a name that can be a model: with a digit, not too short and no connector ("LG ULTRAGEAR" and "Odyssey G5" have none, "PHL 273V7"
# and "S2719DGF(HDMI1)" have one). Samsung writes LC27G7xT for its C27G70T, C27G75T...: the small x can be anything (? here).
function Get-ModelWords {
    param([string[]]$Name, [string]$Id)
    $text = "$Name"; if ($Id -like 'SAM*') { $text = $text -creplace 'x', '?' }
    return @([regex]::Matches($text.ToUpperInvariant(), '[A-Z0-9+?]+(?:-[A-Z0-9+?]+)*') | ForEach-Object { $_.Value -replace '^L(?=[SCFU][\d?]{2})' } |
            Where-Object { $_.Length -ge 4 -and $_ -match '\d' -and $_ -notmatch '^(HDMI|DISPLAYPORT|DP|DVI|VGA|USB|TYPE)' } | Select-Object -Unique)
}

# How well the model a monitor says it is (-Words) goes with those of a driver (-Of): 300 the same; 200 and more: one is the beginning of the
# other ("VG27A" and "VG27AQ"); below, the number of characters they have in common from the start.
function Get-ModelMatch {
    param([string[]]$Words, [string[]]$Of)
    $best = 0
    foreach ($w in $Words) { foreach ($p in $Of) {
            $n = 0; while ($n -lt $w.Length -and $n -lt $p.Length -and ($w[$n] -eq $p[$n] -or $w[$n] -eq '?' -or $p[$n] -eq '?')) { $n++ }
            if ($n -eq $w.Length -and $n -eq $p.Length) { return 300 }
            if ($n -eq $w.Length -or $n -eq $p.Length) { $n += 200 }
            if ($n -gt $best) { $best = $n }
        } }
    return $best
}

# How well the name has to fit (Get-ModelMatch). An EDID has room for 13 characters: a name that fills them may go on.
function Get-NeededMatch { param([string]$Id, [string]$Name) if ($script:SharedMonitorIds -contains $Id.Substring(0, 3) -and $Name.Length -lt 13) { return 300 } else { return 200 } }

# Can a driver of the Update Catalog for devices with these names (-Names) be for this monitor? Its colors aren't known before it is unpacked.
function Test-CatalogModel {
    param([Parameter(Mandatory)][string]$Id, [string]$Name, [string[]]$Names)
    $words = @(Get-ModelWords $Name $Id); $of = @(Get-ModelWords $Names $Id)
    if (-not $words -or -not $of) { return $script:SharedMonitorIds -notcontains $Id.Substring(0, 3) }   # one of them only has a family name: then the ID decides
    return (Get-ModelMatch $words $of) -ge (Get-NeededMatch $Id $Name)
}

# How far the colors of a monitor (6 numbers) are from those of a color profile: the largest distance of red, green and blue, 9 when one of
# them isn't known. (A profile holds them for the white of paper. Makers convert them in two ways, so the list has both: 12 numbers.)
function Get-ColorDistance {
    param($Monitor, $Package)
    $best = 9.0
    if (@($Monitor).Count -ne 6 -or @($Package).Count -ne 12) { return $best }
    foreach ($set in 0, 6) {
        $far = 0.0
        foreach ($c in 0, 2, 4) { $far = [math]::Max($far, [math]::Sqrt([math]::Pow($Monitor[$c] - $Package[$set + $c], 2) + [math]::Pow($Monitor[$c + 1] - $Package[$set + $c + 1], 2))) }
        $best = [math]::Min($best, $far)
    }
    return $best
}

# ---------------------------------------------------------------- the lists

# The packages of one maker, from the list in this project on GitHub (-Url with {0} for the maker). Without an answer: none, and the next
# call asks again.
function Get-MonitorList {
    param([Parameter(Mandatory)][string]$Maker, [Parameter(Mandatory)][string]$Url)
    if ($script:MonitorLists.ContainsKey($Maker)) { return $script:MonitorLists[$Maker] }
    $script:MonitorListsDown.Remove($Maker)
    try {
        $list = @(Get-WebJson -Url ($Url -f $Maker) -TimeoutSec 15 | ForEach-Object { $_ })
        if (-not $list -or -not $list[0].Url) { throw "GitHub's answer isn't a list" }
        $list = @($list | Where-Object { $_.Url -match '^https://' -and $_.Ids -and $_.Inf })
    } catch {
        if ("$($_.Exception.Message)" -notmatch '\(404\)') {   # 404: there is no list for this maker
            $script:MonitorListsDown[$Maker] = $_.Exception.Message
            Write-Log "Couldn't read the list of monitor drivers for $Maker on GitHub: $($_.Exception.Message)" 'Warn'
            return @()
        }
        $list = @()
    }
    $script:MonitorLists[$Maker] = $list
    return $list
}

# Of the packages with a monitor's ID (-Fit) the one that is for its model, $null when that isn't certain: the name fits, or the colors do and
# no name says otherwise, or there is only one color profile for this ID and the monitor doesn't say its model. None whose colors are quite
# others than the monitor's (LG has a package for the 34WK95C, with P3, and the same for the 34WN80C, which only has sRGB). Of several that
# fit, the one for this size (Samsung's "Smart M80C" is 27 and 32 inches). -Info: Get-MonitorInfo.
function Select-MonitorPackage {
    param([Parameter(Mandatory)]$Fit, [Parameter(Mandatory)][string]$Id, [Parameter(Mandatory)]$Info)
    $shared = $script:SharedMonitorIds -contains $Id.Substring(0, 3)
    $words = @(Get-ModelWords $Info.Name $Id); $need = Get-NeededMatch $Id $Info.Name
    $rows = @(foreach ($p in $Fit) {
            # Says: what its .inf calls the monitors, mostly just like they call themselves. Models: what they are sold as. (AOC sells the
            # 24G2W1G4 and the 24G2W1G8 as "24G2", so there only the first counts.)
            $of = @(Get-ModelWords $p.Says $Id); if (-not $shared -or -not $of) { $of += @(Get-ModelWords $p.Models $Id) }
            $far = Get-ColorDistance $Info.Colors $p.Colors; if ($far -ge 0.05 -and $far -lt 9) { continue }
            # (The first two digits in a model are its size: 27GL850, VG279Q, S32DG70. 80 in M80C is none.)
            $size = $Info.Inch -and @($of | Where-Object { $_ -match '\d\d' -and [math]::Abs([int]$Matches[0] - $Info.Inch) -lt 1 }).Count -gt 0
            [pscustomobject]@{ Package = $p; Match = Get-ModelMatch $words $of; Named = $of.Count -gt 0; Fits = $far -lt 0.01; Size = $size }
        })
    $take = @($rows | Where-Object { $_.Match -ge $need })
    if (-not $take -and -not $shared) {
        $take = @($rows | Where-Object { $_.Fits -and (-not $words -or -not $_.Named -or $_.Match -ge 4) })
        if (-not $take -and $rows.Count -eq @($Fit).Count -and -not @($rows | Where-Object { $words -and $_.Named }).Count -and @($rows | ForEach-Object { [string]$_.Package.ProfileSha256 } | Select-Object -Unique).Count -eq 1) { $take = $rows }
    }
    $pick = $take | Sort-Object @{ e = { $_.Match }; Descending = $true }, @{ e = { $_.Size }; Descending = $true }, @{ e = { $_.Fits }; Descending = $true }, @{ e = { [bool]$_.Package.Driver }; Descending = $true }, @{ e = { [string]$_.Package.Date }; Descending = $true } | Select-Object -First 1
    if (-not $pick) { return $null }
    return $pick.Package
}

# What to call a downloaded package: not every address ends in a file name. (Another address, another name, so that an older one isn't
# taken for it. Samsung's are programs that unpack themselves, some of BenQ's are .7z or .rar.)
function Get-MonitorFileName {
    param([Parameter(Mandatory)][string]$Url)
    $sha = [Security.Cryptography.SHA256]::Create()
    try { $tag = [BitConverter]::ToString($sha.ComputeHash([Text.Encoding]::UTF8.GetBytes($Url)), 0, 6) -replace '-' } finally { $sha.Dispose() }
    return "monitor-$tag.$(if (([uri]$Url).AbsolutePath -match '\.(exe|7z|rar)$') { $Matches[1].ToLowerInvariant() } else { 'zip' })"
}

# The packages from the makers' websites for the monitors in -Devices that run on Windows' own driver. -Cfg: Monitors in config\settings.json.
# Each item has Monitors: device path -> its entry in the list. Peers: the same for all monitors, also those that have their maker's driver.
function Get-MonitorDriverItems {
    param($Devices, [Parameter(Mandatory)]$Cfg)
    $items = [ordered]@{}; $script:MonitorMakers = $Cfg.Makers; $picks = @{}; $names = @{}
    $all = @($Devices | Where-Object { $_.Category -eq 'Monitor' -and (Get-MonitorId $_) })
    # Two models with one ID: the Update Catalog knows only the ID, and Windows would give its driver to both.
    foreach ($g in $all | Group-Object { Get-MonitorId $_ } | Where-Object Count -gt 1) {
        if (@($g.Group | ForEach-Object { (Get-MonitorInfo $_.PnpId).Name } | Select-Object -Unique).Count -gt 1) { foreach ($d in $g.Group) { $script:MonitorsDone[$d.PnpId] = $true } }
    }
    # One that runs on Windows' own driver and has a color profile for everybody all the same is left alone. Either this app has added it, and
    # trying again would end the same way, or somebody has measured the monitor, and a driver would put the maker's profile in its place. (So
    # it counts as another model below, even when it is the same: Windows gives a driver to every monitor with the ID.)
    $have = @($all | Where-Object { $_.State -ne 'Vendor' } | Where-Object { $c = Get-MonitorColorProfile $_.PnpId; $c.Names.Count -or $c.Hdr })
    foreach ($d in $have) { $script:MonitorsDone[$d.PnpId] = $true; Write-Log "$($d.Name): it has a color profile already" 'Ok' }
    foreach ($d in $all | Where-Object { $have -notcontains $_ }) {
        $id = Get-MonitorId $d; $script:MonitorsLooked[$d.PnpId] = $true
        $fit = @(Get-MonitorList -Maker $id.Substring(0, 3) -Url $Cfg.ListUrl | Where-Object { $_.Ids -contains $id })
        if (-not $fit) { continue }
        $info = Get-MonitorInfo $d.PnpId; $p = Select-MonitorPackage -Fit $fit -Id $id -Info $info
        if (-not $p -and $d.State -eq 'Vendor') { continue }
        if (-not $p) { Write-Log "The list has drivers for $id, but not surely for this monitor ('$($info.Name)'): $(@($fit | ForEach-Object { @($_.Models)[0] } | Select-Object -Unique -First 5) -join ', ')"; continue }
        $picks[$d.PnpId] = $p; $names[$d.PnpId] = $info.Name
    }
    foreach ($d in $all | Where-Object { $_.State -ne 'Vendor' -and $picks[$_.PnpId] }) {
        $id = Get-MonitorId $d; $p = $picks[$d.PnpId]; $maker = [string]$Cfg.Makers.($id.Substring(0, 3)).Name
        if (-not $p.Driver -and -not $p.Profile) {   # (all of ASUS' newest ones)
            $script:MonitorsFine[$d.PnpId] = "the driver $maker has for the $($d.Name -replace ' \(monitor\)$') has no color profile of its own and $(if ($p.Left -eq 'program') { 'would also install a program' } else { "isn't signed by Microsoft" })"
            Write-Log "Nothing to install for a monitor: $($script:MonitorsFine[$d.PnpId])." 'Ok'; continue
        }
        # (Another model is connected that this .inf is for as well: Windows would give it this driver too, see Install-DriverItem.)
        $for = @(Get-MonitorList -Maker $id.Substring(0, 3) -Url $Cfg.ListUrl | Where-Object { $_.Url -eq $p.Url -and $_.Inf -eq $p.Inf } | ForEach-Object Ids)
        $twin = @($all | Where-Object { $for -contains (Get-MonitorId $_) -and "$($picks[$_.PnpId].Url) $($picks[$_.PnpId].Inf)" -ne "$($p.Url) $($p.Inf)" }).Count -gt 0
        $only = $twin -or -not $p.Driver; if ($twin) { $script:MonitorsDone[$d.PnpId] = $true }   # (the same driver in the Update Catalog would do the same)
        if ($only -and -not $p.Profile) { $script:MonitorsCovered[$d.PnpId] = $true; Write-Log "$($d.Name): its maker's driver is left out, Windows would give it to another monitor as well"; continue }
        if (-not $items.Contains($p.Url)) {
            $date = $null; if ("$($p.Date)" -match '^(\d{4})-(\d\d)-(\d\d)$') { $date = New-Object datetime ([int]$Matches[1]), ([int]$Matches[2]), ([int]$Matches[3]) }
            # What the monitor calls itself, with the maker once: "PHL 273V7" is a Philips 273V7, "LG HDR 4K" stays.
            $model = $names[$d.PnpId] -replace "^($maker|$($id.Substring(0, 3)))\s+"; if (-not $model) { $model = 'monitor' }
            $it = New-DriverItem -Title "$maker $model$(if ($only) { ' (color profile only)' } elseif ($p.Profile) { ' + color profile' })" -Version ([string]$p.Version) -Date $date -Url $p.Url -Source $maker -Category 'Monitor'
            $it | Add-Member -NotePropertyMembers @{ Monitors = @{}; Peers = $picks; ColorOnly = @() }
            $items[$p.Url] = $it
        }
        $items[$p.Url].HardwareIds = @(@($items[$p.Url].HardwareIds) + "MONITOR\$id" | Select-Object -Unique)
        $items[$p.Url].Monitors[$d.PnpId] = $p
        if ($only) { $items[$p.Url].ColorOnly += $d.PnpId }
    }
    return @($items.Values)
}

# The monitors nothing was found for, and the support page of their maker (-Cfg): Name, Maker, Url. (The panel of a laptop has no such page.)
# Not those with a color profile, those that need nothing, and those nobody has looked for or whose list couldn't be read.
function Get-MonitorsWithoutDriver {
    param($Devices, [Parameter(Mandatory)]$Cfg)
    foreach ($d in @($Devices | Where-Object { $_.Category -eq 'Monitor' -and $_.State -eq 'Generic' -and $script:MonitorsLooked[$_.PnpId] -and -not $script:MonitorsCovered[$_.PnpId] -and -not $script:MonitorsFine[$_.PnpId] })) {
        $id = Get-MonitorId $d
        $maker = if ($id -and -not $script:MonitorListsDown[$id.Substring(0, 3)]) { $Cfg.Makers.($id.Substring(0, 3)) }
        $c = Get-MonitorColorProfile $d.PnpId
        if ($maker -and -not $c.Names.Count -and -not $c.Hdr) { [pscustomobject]@{ Name = ($d.Name -replace ' \(monitor\)$'); Maker = $maker.Name; Url = $maker.Url } }
    }
}

# ---------------------------------------------------------------- color profiles

# Where Windows keeps what belongs to a monitor's driver: {4d36e96e-e325-11ce-bfc1-08002be10318}\0004.
function Get-DriverKey {
    param([Parameter(Mandatory)][string]$PnpId)
    $dev = [Microsoft.Win32.Registry]::LocalMachine.OpenSubKey("SYSTEM\CurrentControlSet\Enum\$PnpId")
    if (-not $dev) { return '' }
    try { return [string]$dev.GetValue('Driver') } finally { $dev.Close() }
}

# The color profiles of a monitor: Names (all that are there for everybody; the last one counts), Name (what Windows uses, '' = none: then
# it takes sRGB), ByHand (the signed-in user has picked it in Windows' color management, so it goes before all others) and Hdr (the one for
# HDR and "Automatically manage color for apps": newer packages often have only that).
function Get-MonitorColorProfile {
    param([Parameter(Mandatory)][string]$PnpId)
    $driver = Get-DriverKey $PnpId
    if (-not $driver) { return (Select-ColorProfile) }
    $read = { param($Hive, $Path, $Value) $k = $Hive.OpenSubKey($Path); if ($k) { @($k.GetValue($Value)); $k.Close() } }
    $user = "$(Get-ConsoleUserSid)\Software\Microsoft\Windows NT\CurrentVersion\ICM\ProfileAssociations\Display\$driver"
    return (Select-ColorProfile -All @(& $read ([Microsoft.Win32.Registry]::LocalMachine) "SYSTEM\CurrentControlSet\Control\Class\$driver" 'ICMProfile') `
            -Mine @(& $read ([Microsoft.Win32.Registry]::Users) $user 'ICMProfile') -UseMine ((& $read ([Microsoft.Win32.Registry]::Users) $user 'UsePerUserProfiles') -eq 1) `
            -Hdr @(& $read ([Microsoft.Win32.Registry]::LocalMachine) "SYSTEM\CurrentControlSet\Control\Class\$driver" 'ICMProfileAC'))
}
# -All: the profiles for everybody, -Mine: those of the user, -UseMine: "Use my settings for this device" is ticked in Windows. The last of a list counts.
function Select-ColorProfile {
    param([string[]]$All = @(), [string[]]$Mine = @(), [bool]$UseMine, [string[]]$Hdr = @())
    $names = @($All | Where-Object { $_ }); $own = @(if ($UseMine) { $Mine | Where-Object { $_ } })
    return [pscustomobject]@{ Names = $names; Name = $(if ($own.Count) { $own[-1] } elseif ($names.Count) { $names[-1] } else { '' }); ByHand = $own.Count -gt 0; Hdr = [string]($Hdr | Where-Object { $_ } | Select-Object -Last 1) }
}

# Is there another color profile with the name of this file already? (In -Folder, by default that of Windows.)
function Test-ProfileNameTaken {
    param([Parameter(Mandatory)][string]$File, [string]$Folder = $script:ColorFolder)
    $there = Join-Path $Folder (Split-Path $File -Leaf)
    return (Test-Path -LiteralPath $there) -and (Get-FileHash -LiteralPath $there -Algorithm SHA256).Hash -ne (Get-FileHash -LiteralPath $File -Algorithm SHA256).Hash
}

# Who uses which color profile: file name (lower case) -> a Key and an Id for each monitor that has it for everybody, also for those that aren't
# connected now (its driver key, and the ID its driver was picked by), and the Key 'by hand' when a signed-in user has picked it.
function Get-ProfileUses {
    $uses = @{}; $class = '{4d36e96e-e325-11ce-bfc1-08002be10318}'
    $places = @(, @([Microsoft.Win32.Registry]::LocalMachine, "SYSTEM\CurrentControlSet\Control\Class\$class", ''))
    foreach ($sid in [Microsoft.Win32.Registry]::Users.GetSubKeyNames() | Where-Object { $_ -match '^S-1-[\d-]+$' }) { $places += , @([Microsoft.Win32.Registry]::Users, "$sid\Software\Microsoft\Windows NT\CurrentVersion\ICM\ProfileAssociations\Display\$class", 'by hand') }
    foreach ($p in $places) {
        $top = $p[0].OpenSubKey($p[1]); if (-not $top) { continue }
        foreach ($n in $top.GetSubKeyNames() | Where-Object { $_ -match '^\d{4}$' }) {
            $k = $top.OpenSubKey($n); if (-not $k) { continue }
            foreach ($f in @($k.GetValue('ICMProfile')) + @($k.GetValue('ICMProfileAC')) | Where-Object { $_ }) {
                $f = (Split-Path $f -Leaf).ToLowerInvariant()
                $uses[$f] = @($uses[$f] | Where-Object { $_ }) + [pscustomobject]@{ Key = $(if ($p[2]) { $p[2] } else { "$class\$n" }); Id = $(if (-not $p[2]) { ([string]$k.GetValue('MatchingDeviceId')).ToUpperInvariant() }) }
            }
            $k.Close()
        }
        $top.Close()
    }
    return $uses
}

# The name of a color profile that must stay and that these drivers (-Infs) for -Targets would replace, '' if none: that of another monitor, one
# that was picked by hand, one nobody uses now. (Its own older one may be replaced: that is what a newer driver is for.)
function Get-ReplacedProfile {
    param($Infs, $Targets)
    $files = @($Infs | ForEach-Object { Get-InfProfileFiles $_.Path }); $own = @($Targets | ForEach-Object { Get-DriverKey $_.PnpId; $_.Ids } | Where-Object { $_ }); $uses = $null
    foreach ($f in $files) {
        $name = Split-Path $f -Leaf
        if (@($files | Where-Object { Test-ProfileNameTaken $f (Split-Path $_ -Parent) }).Count) { return $name }   # two of that name in this package
        if (-not (Test-ProfileNameTaken $f)) { continue }
        if ($null -eq $uses) { $uses = Get-ProfileUses }
        $by = @($uses[$name.ToLowerInvariant()] | Where-Object { $_ })
        # (The same monitor has another key for every port it was ever connected to: those with its maker's driver go by its ID.)
        if (-not $by.Count -or @($by | Where-Object { $own -notcontains $_.Key -and $own -notcontains $_.Id }).Count) { return $name }
    }
    return ''
}

# Adds a color profile to a monitor and makes it the one Windows uses for everybody, as a driver would. Throws when Windows refuses.
function Set-MonitorColorProfile {
    param([Parameter(Mandatory)][string]$PnpId, [Parameter(Mandatory)][string]$File)
    if (-not ('PostInstall.Color' -as [type])) {
        Add-Type -Namespace PostInstall -Name Color -MemberDefinition @'
[DllImport("mscms.dll", CharSet = CharSet.Unicode, SetLastError = true)] public static extern bool InstallColorProfileW(string machine, string file);
[DllImport("mscms.dll", CharSet = CharSet.Unicode, SetLastError = true)] public static extern bool WcsAssociateColorProfileWithDevice(uint scope, string profile, string device);
[DllImport("mscms.dll", CharSet = CharSet.Unicode, SetLastError = true)] public static extern bool WcsSetDefaultColorProfile(uint scope, string device, uint type, uint subType, uint id, string profile);
'@
    }
    $driver = Get-DriverKey $PnpId
    if (-not $driver) { throw 'the monitor is gone' }
    if (Test-ProfileNameTaken $File) { throw "another color profile is called $(Split-Path $File -Leaf)" }   # (Windows would say yes and use that one)
    $device = "\Registry\Machine\System\CurrentControlSet\Control\Class\$driver"; $name = Split-Path $File -Leaf
    # 0: for everybody, not only for this account. 0, 4: an ICC profile without a special purpose.
    foreach ($step in { [PostInstall.Color]::InstallColorProfileW([NullString]::Value, $File) }, { [PostInstall.Color]::WcsAssociateColorProfileWithDevice(0, $name, $device) }, { [PostInstall.Color]::WcsSetDefaultColorProfile(0, $device, 0, 4, 0, $name) }) {
        if (-not (& $step)) { throw "Windows didn't take the color profile $name (error $([Runtime.InteropServices.Marshal]::GetLastWin32Error()))" }
    }
}

# What to say about the color profile of a monitor after an installation.
function Get-MonitorColorText {
    param([Parameter(Mandatory)][string]$PnpId)
    $p = Get-MonitorColorProfile $PnpId
    if ($p.ByHand) { return "the color profile you have picked yourself stays ($($p.Name))" }
    if ($p.Name) { return "color profile $($p.Name)" }
    if ($p.Hdr) { return "color profile $($p.Hdr), which Windows uses with HDR and automatic color management" }
    return ''
}

# ---------------------------------------------------------------- installing

# Does Windows install this .inf without asking? Then the catalog it names is there, with a valid signature of Microsoft's hardware program.
function Test-MicrosoftSignedInf {
    param([Parameter(Mandatory)][string]$Path)
    $names = @((Read-InfSections -Path $Path)['version'] | Where-Object { $_ -match '^CatalogFile(\.\w+)?\s*=' } | ForEach-Object { ($_ -replace '^[^=]*=', '').Trim(' ', "`t", '"') } | Where-Object { $_ } | Select-Object -Unique)
    foreach ($c in $names | ForEach-Object { Join-Path (Split-Path $Path -Parent) $_ } | Where-Object { Test-Path -LiteralPath $_ }) { $s = Get-FileSigner -Path $c; if ($s.Valid -and $s.By -eq 'Microsoft Windows Hardware Compatibility Publisher') { return $true } }
    return $false
}

# The text of an .inf file by sections, as Windows reads it: without comments, long lines put together, %NAME% filled in.
function Read-InfSections {
    param([Parameter(Mandatory)][string]$Path)
    $all = @{}; $now = $null
    foreach ($raw in ((Get-Content -LiteralPath $Path -Raw) -replace '\\[ \t]*\r?\n', ' ') -split '\r?\n') {
        $line = ([regex]::Match($raw, '^(?:[^;"]|"[^"]*"?)*').Value).Trim()   # (a semicolon in quotes is no comment)
        if ($line -match '^\[([^\]]+)\]') { $k = $Matches[1].Trim().ToLowerInvariant(); if (-not $all.ContainsKey($k)) { $all[$k] = New-Object Collections.Generic.List[string] }; $now = $all[$k] }
        elseif ($line -and $null -ne $now) { $now.Add($line) }
    }
    $names = @{}; foreach ($l in @($all['strings'] | Where-Object { $_ })) { if ($l -match '^([^=]+?)\s*=\s*"?(.*?)"?$') { $names[$Matches[1].Trim().ToLowerInvariant()] = $Matches[2] } }
    $fill = [Text.RegularExpressions.MatchEvaluator] { param($m) $v = $names[$m.Groups[1].Value.ToLowerInvariant()]; if ($null -ne $v) { $v } else { $m.Value } }
    foreach ($k in @($all.Keys)) { $all[$k] = @($all[$k] | ForEach-Object { [regex]::Replace($_, '%([^%]+)%', $fill) }) }
    return $all
}

# The color profile an .inf gives to a monitor (MONITOR\...), '' if none. Of several, the last one counts in Windows. -Hdr: the one for HDR.
function Get-InfColorProfile {
    param([Parameter(Mandatory)][string]$Path, [Parameter(Mandatory)][string]$HardwareId, [switch]$Hdr)
    $s = Read-InfSections -Path $Path; $value = if ($Hdr) { 'ICMProfileAC' } else { 'ICMProfile' }
    foreach ($models in $s.Keys | Where-Object { $_ -notmatch '\.nt(x86|ia64|arm)' } | Sort-Object { $_ -notmatch '\.ntamd64' }) {
        foreach ($line in $s[$models]) {
            $f = @($line -replace '^[^=]*=', '' -split ',' | ForEach-Object { $_.Trim(' ', "`t", '"') })
            if ($line -notmatch '=' -or $f.Count -lt 2 -or @($f | Select-Object -Skip 1) -notcontains $HardwareId) { continue }
            foreach ($install in "$($f[0]).ntamd64", "$($f[0]).nt", $f[0]) {
                if (-not $s.ContainsKey($install.ToLowerInvariant())) { continue }
                $add = @($s[$install.ToLowerInvariant()] | Where-Object { $_ -match '^AddReg\s*=' } | ForEach-Object { ($_ -replace '^[^=]*=', '') -split ',' } | ForEach-Object { $_.Trim().ToLowerInvariant() } | Where-Object { $_ })
                $found = @($add | ForEach-Object { $s[$_] } | Where-Object { $_ -match ('^HKR\s*,\s*(?:"")?\s*,\s*"?' + $value + '"?\s*,') } | ForEach-Object { @($_ -split ',' | Select-Object -Skip 4 | ForEach-Object { $_.Trim(' ', "`t", '"') } | Where-Object { $_ }) })
                return [string]($found | Select-Object -Last 1)
            }
        }
    }
    return ''
}

# The color profiles an .inf brings along: the files next to it that it names.
function Get-InfProfileFiles {
    param([Parameter(Mandatory)][string]$Path)
    $text = Get-Content -LiteralPath $Path -Raw
    return @(Get-ChildItem -LiteralPath (Split-Path $Path -Parent) -File | Where-Object { $_.Extension -in '.icm', '.icc' -and $text.IndexOf($_.Name, [StringComparison]::OrdinalIgnoreCase) -ge 0 } | ForEach-Object FullName)
}

# Why Windows shouldn't install an .inf of a monitor's package ('' = it should): it would ask or refuse, or something else would come along.
function Get-MonitorInfProblem {
    param([Parameter(Mandatory)][string]$Path)
    if (-not (Test-MicrosoftSignedInf $Path)) { return "its driver isn't signed by Microsoft" }
    $lines = @((Read-InfSections -Path $Path).Values | ForEach-Object { $_ })
    # (Windows' own service for monitors, monitor.sys, is named in many of them.)
    $more = @($lines | Where-Object { $_ -match '^Add(Component|Software)\s*=' -or ($_ -match '^AddService\s*=\s*"?([^,"\s]+)' -and $Matches[1] -ne 'monitor') -or ($_ -match '\.(exe|dll|msi|sys|cmd|bat|ps1|vbs)\b' -and $_ -notmatch 'monitor\.sys') })
    if ($more) { return 'its driver would also install a program' }
    return ''
}

# The .inf files of a monitor's package that are for the item's monitors, and for no other model: a package can hold those of many, even several
# for one ID. The list names the right one. (From the Update Catalog there is only one.) A few packages have more than one with that name, for
# older versions of Windows or another input of the monitor: then version and date tell which one the list means.
function Select-MonitorInfs {
    param([Parameter(Mandatory)]$Item, $Infs, $Target)
    $take = @(foreach ($t in $(if ($Target) { $Target } else { @($Item.Targets) })) {
            $p = if ($Item.Monitors) { $Item.Monitors[$t.PnpId] }
            $fit = @($Infs | Where-Object { (Test-InfDrives -Inf $_ -Device $t) -and (-not $p -or $p.Inf -eq (Split-Path $_.Path -Leaf)) })
            if ($p -and $fit.Count -gt 1) {
                $fit = $fit | Sort-Object @{ e = { "$($_.Version) $(if ($_.Date) { $_.Date.ToString('yyyy-MM-dd', [Globalization.CultureInfo]::InvariantCulture) })" -eq "$($p.Version) $($p.Date)" }; Descending = $true }, @{ e = { $_.Date }; Descending = $true } | Select-Object -First 1
            }
            $fit | ForEach-Object Path
        })
    return @($Infs | Where-Object { $take -contains $_.Path })
}

# Only the color profile of a monitor's package. The .inf isn't installed then, so Windows doesn't check the profile either: it has to be the
# very file that is in this project's list, unless the package comes from Microsoft. (One that is only for HDR can't be added like that.) Adds
# the result. -Why: what is wrong with the .inf.
function Install-MonitorProfile {
    param([Parameter(Mandatory)]$Item, [Parameter(Mandatory)][string]$Name, [Parameter(Mandatory)]$Infs, [string]$Why)
    $done = @(); $left = @(); $hdr = @()
    foreach ($t in @($Item.Targets | Sort-Object Name)) {
        $inf = Select-MonitorInfs -Item $Item -Infs $Infs -Target $t | Select-Object -First 1; $hw = "MONITOR\$(Get-MonitorId $t)"
        $file = if ($inf) { Get-InfColorProfile -Path $inf.Path -HardwareId $hw }
        if ($inf -and -not $file -and (Get-InfColorProfile -Path $inf.Path -HardwareId $hw -Hdr)) { $hdr += "$($t.Name): its color profile is only for HDR, that one needs the driver"; continue }
        $file = if ($file) { Join-Path (Split-Path $inf.Path -Parent) $file }
        if (-not $file -or -not (Test-Path -LiteralPath $file)) { $left += "$($t.Name): there is no color profile in the package"; continue }
        if ($Item.Source -ne 'catalog' -and (Get-FileHash -LiteralPath $file -Algorithm SHA256).Hash -ne $Item.Monitors[$t.PnpId].ProfileSha256) { $left += "$($t.Name): the color profile isn't the one this app knows, the maker has changed the package"; continue }
        if (Test-ProfileNameTaken $file) {   # "ULTRAGEAR 9CD3DC.ICM"
            $own = Join-Path (Split-Path $file -Parent) ('{0} {1}{2}' -f [IO.Path]::GetFileNameWithoutExtension($file), (Get-FileHash -LiteralPath $file -Algorithm SHA256).Hash.Substring(0, 6), [IO.Path]::GetExtension($file))
            Copy-Item -LiteralPath $file -Destination $own -Force; $file = $own
        }
        try { Set-MonitorColorProfile -PnpId $t.PnpId -File $file; $done += "$($t.Name): $(Get-MonitorColorText $t.PnpId)" } catch { $left += "$($t.Name): $($_.Exception.Message)" }
    }
    if ($left) { Add-Result -Task $Name -Status Failed -Detail "$Why. $(@($left + $hdr + $done) -join ', ')" }
    elseif ($hdr) { Add-Result -Task $Name -Status $(if ($done) { 'OK' } else { 'Skipped' }) -Detail "$Why. $(@($done + $hdr) -join ', ')" }
    else { Add-Result -Task $Name -Status OK -Detail "$($done -join ', ') ($Why, so only the profile was added)" }
}
