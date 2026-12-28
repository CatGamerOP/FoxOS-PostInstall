# Monitors: their makers' own packages (the name, the modes and the color profile of a monitor), found through lists in this project,
# and the color profile Windows uses for a screen. Loaded by Drivers.ps1.
# Windows PowerShell 5.1 compatible. Keep this file ASCII-only.
#
# - Microsoft's Update Catalog has hardly any gaming monitor, and no maker's website can be asked for the ID a monitor has in Windows
#   (AUS27FD). So the packages on those websites were read once, and lists say which one is for which monitor: monitors/AUS.json in
#   this project on GitHub, made by tools\Update-MonitorList.ps1. The files themselves always come from the maker.
# - Windows installs a package without a word when Microsoft has signed it. When only the maker has, it asks, and one without a
#   signature it refuses. And a few install a program along with it (ASUS' DisplayWidget Center, HP's app from the Store). Of all
#   these only the color profile is used, with Windows' own functions for it.
# - A color profile that somebody has picked for a screen by hand stays: Windows prefers it to the one that comes with a driver.
# - Without a graphics driver Windows doesn't know what is connected (MONITOR\DEFAULT_MONITOR), so monitors are looked at again after it.

$script:MonitorLists = @{}   # maker (AUS) -> its packages, once read

# The ID of a monitor without "MONITOR\": three letters for its maker and four digits. '' when Windows doesn't know what is connected.
function Get-MonitorId {
    param([Parameter(Mandatory)]$Device)
    foreach ($i in @($Device.Ids)) { if ($i -match '^MONITOR\\([A-Z]{3}[0-9A-F]{4})$') { return $Matches[1] } }
    return ''
}

# What a monitor calls itself ("PG27AQDM"), from its EDID, which Windows keeps with the device. '' when it doesn't say.
function Get-MonitorName {
    param([Parameter(Mandatory)][string]$PnpId)
    $key = [Microsoft.Win32.Registry]::LocalMachine.OpenSubKey("SYSTEM\CurrentControlSet\Enum\$PnpId\Device Parameters")
    if (-not $key) { return '' }
    try { return (Get-EdidName -Edid $key.GetValue('EDID')) } finally { $key.Close() }
}
function Get-EdidName {
    param($Edid)
    if ($Edid -isnot [byte[]] -or $Edid.Length -lt 128) { return '' }
    foreach ($o in 54, 72, 90, 108) {   # four descriptors; 0xFC is the name
        if ($Edid[$o] -eq 0 -and $Edid[$o + 1] -eq 0 -and $Edid[$o + 3] -eq 0xFC) { return ([Text.Encoding]::ASCII.GetString($Edid, $o + 5, 13) -split "[`n`0]")[0].Trim() }
    }
    return ''
}

# The packages of one maker, from the list in this project on GitHub (-Url with {0} for the maker). Without an answer: none.
function Get-MonitorList {
    param([Parameter(Mandatory)][string]$Maker, [Parameter(Mandatory)][string]$Url)
    if (-not $script:MonitorLists.ContainsKey($Maker)) {
        $list = @()
        try { $list = @(Get-WebJson -Url ($Url -f $Maker) -TimeoutSec 15 | ForEach-Object { $_ } | Where-Object { $_.Url -match '^https://' -and $_.Name -and $_.Ids }) }
        catch { if ("$($_.Exception.Message)" -notmatch '\(404\)') { Write-Log "Couldn't read the list of monitor drivers for $Maker on GitHub: $($_.Exception.Message)" 'Warn' } }   # 404: no list for this maker
        $script:MonitorLists[$Maker] = $list
    }
    return $script:MonitorLists[$Maker]
}

# The words in a name that can be a model: with a digit, not too short and no connector ("LG ULTRAGEAR" and "Odyssey G5" have none, "PHL 273V7"
# and "S2719DGF(HDMI1)" have one). (Samsung's monitors call themselves C27G5xT or LC27G5xT.)
function Get-ModelWords {
    param([string[]]$Name)
    return @([regex]::Matches("$Name".ToUpperInvariant(), '[A-Z0-9+]+(?:-[A-Z0-9+]+)*') | ForEach-Object { $_.Value -replace '^L(?=[SCFU]\d\d)' } | Where-Object { $_.Length -ge 4 -and $_ -match '\d' -and $_ -notmatch '^(HDMI|DISPLAYPORT|DP|DVI|VGA|USB|TYPE)' } | Select-Object -Unique)
}

# Makers that give one ID to several models: AOC2703 is thirty of them. With these the name has to fit, with the others it may only not
# contradict.
$script:SharedMonitorIds = 'AOC', 'MSI'

# How well the model a monitor says it is (-Words) goes with the names of a driver: 300 the same; 200 and more: one is the beginning of the
# other ("VG27A" and "VG27AQ"); below, the number of characters they have in common from the start.
function Get-ModelMatch {
    param([string[]]$Words, [string[]]$Names)
    $best = 0
    foreach ($w in $Words) { foreach ($p in Get-ModelWords $Names) {
            if ($w -eq $p) { return 300 }
            $n = 0; while ($n -lt $w.Length -and $n -lt $p.Length -and $w[$n] -eq $p[$n]) { $n++ }
            if ($n -eq $w.Length -or $n -eq $p.Length) { $n += 200 }
            if ($n -gt $best) { $best = $n }
        } }
    return $best
}

# Is a driver with these names for this monitor (-Id: AUS27FD), and not for another model with the same ID? A wrong color profile is worse than none.
function Test-ModelMatch {
    param([Parameter(Mandatory)][string]$Id, [string[]]$Words, [string[]]$Names)
    $shared = $script:SharedMonitorIds -contains $Id.Substring(0, 3)
    if (-not $Words -or -not (Get-ModelWords $Names)) { return -not $shared }   # one of them only has a family name ("LG ULTRAGEAR"): then the ID decides
    return (Get-ModelMatch $Words $Names) -ge $(if ($shared) { 200 } else { 4 })
}

# What to call a downloaded package: not every address ends in a file name. (Another address, another name, so that an older one isn't
# taken for it. Samsung's are programs that unpack themselves, some of BenQ's are .7z or .rar.)
function Get-MonitorFileName {
    param([Parameter(Mandatory)]$Package)
    $sha = [Security.Cryptography.SHA256]::Create()
    try { $tag = [BitConverter]::ToString($sha.ComputeHash([Text.Encoding]::UTF8.GetBytes([string]$Package.Url)), 0, 4) -replace '-' } finally { $sha.Dispose() }
    return "monitor-$(@($Package.Ids)[0])-$tag.$(if (([uri]$Package.Url).AbsolutePath -match '\.(exe|7z|rar)$') { $Matches[1].ToLowerInvariant() } else { 'zip' })"
}

# The packages from the makers' websites for the monitors in -Devices that run on Windows' own driver. -Cfg: Monitors in config\settings.json.
function Get-MonitorDriverItems {
    param($Devices, [Parameter(Mandatory)]$Cfg)
    $items = [ordered]@{}
    foreach ($d in @($Devices | Where-Object { $_.Category -eq 'Monitor' -and $_.State -ne 'Vendor' })) {
        $id = Get-MonitorId $d
        if (-not $id) { continue }
        $fit = @(Get-MonitorList -Maker $id.Substring(0, 3) -Url $Cfg.ListUrl | Where-Object { $_.Ids -contains $id })
        if (-not $fit) { continue }
        # The one that is called like this monitor, then one with a driver, then the newest.
        $name = Get-MonitorName $d.PnpId; $words = @(Get-ModelWords $name)
        # (Says: what its .inf calls the monitors, mostly just like they call themselves. Name: what it is sold as. AOC sells the 24G2W1G4 and the 24G2W1G8 as "24G2".)
        $names = { param($Package) if ($script:SharedMonitorIds -contains $id.Substring(0, 3) -and (Get-ModelWords $Package.Says)) { @($Package.Says) } else { @($Package.Name) + @($Package.Says) } }
        $p = $fit | Where-Object { Test-ModelMatch $id $words (& $names $_) } | Sort-Object @{ e = { Get-ModelMatch $words (& $names $_) }; Descending = $true }, @{ e = { [bool]$_.Driver }; Descending = $true }, @{ e = { [string]$_.Date }; Descending = $true } | Select-Object -First 1
        if (-not $p) { Write-Log "The drivers in the list for $id are for other models ($(@($fit | Select-Object -First 3 | ForEach-Object Name) -join ', ')), this monitor is '$name'."; continue }
        if (-not $p.Driver -and $p.Profile -and (Get-MonitorColorProfile $d.PnpId).Names -contains $p.Profile) {
            Write-Log "$($p.Name): its color profile is there already ($($p.Profile))" 'Ok'; continue
        }
        if ($items.Contains($p.Url)) { $items[$p.Url].HardwareIds += "MONITOR\$id"; continue }
        $date = $null; if ("$($p.Date)" -match '^(\d{4})-(\d\d)-(\d\d)$') { $date = New-Object datetime ([int]$Matches[1]), ([int]$Matches[2]), ([int]$Matches[3]) }
        $title = if ($words) { "$(($p.Name -split ' ')[0]) $($name -replace '^\p{L}+\s+(?=\S*\d)')" } else { $p.Name }   # "PHL 273V7": Philips 273V7
        $it = New-DriverItem -Title "$title$(if ($p.Driver) { if ($p.Profile) { ' + color profile' } } else { ' (color profile only)' })" -Version ([string]$p.Version) -Date $date -Url $p.Url -Source ($p.Name -split ' ')[0] -Category 'Monitor'
        $it.HardwareIds = @("MONITOR\$id")
        $it | Add-Member -NotePropertyName Monitor -NotePropertyValue $p
        $items[$p.Url] = $it
    }
    return @($items.Values)
}

# The monitors that run on Windows' own driver and have no color profile, and the support page of their maker (-Cfg): Name, Maker, Url.
# -Covered: PnpIds of those a driver was found for. (The panel of a laptop has no such page.)
function Get-MonitorsWithoutDriver {
    param($Devices, [string[]]$Covered = @(), [Parameter(Mandatory)]$Cfg)
    foreach ($d in @($Devices | Where-Object { $_.Category -eq 'Monitor' -and $_.State -eq 'Generic' -and $Covered -notcontains $_.PnpId })) {
        $id = Get-MonitorId $d
        $maker = if ($id) { $Cfg.Makers.($id.Substring(0, 3)) }
        if ($maker -and -not (Get-MonitorColorProfile $d.PnpId).Names.Count) { [pscustomobject]@{ Name = ($d.Name -replace ' \(monitor\)$'); Maker = $maker.Name; Url = $maker.Url } }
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

# Only the color profile of a monitor's package. The .inf isn't installed then, so Windows doesn't check the profile either: it has to be the
# very file that is in this project's list, unless the package comes from Microsoft. Adds the result. -Why: what is wrong with the .inf.
function Install-MonitorProfile {
    param([Parameter(Mandatory)]$Item, [Parameter(Mandatory)][string]$Name, [Parameter(Mandatory)]$Infs, [string]$Why)
    $done = @(foreach ($t in @($Item.Targets)) {
            $inf = $Infs | Where-Object { Test-InfDrives -Inf $_ -Device $t } | Select-Object -First 1
            $file = if ($inf) { Get-InfColorProfile -Path $inf.Path -HardwareId "MONITOR\$(Get-MonitorId $t)" }
            $file = if ($file) { Join-Path (Split-Path $inf.Path -Parent) $file }
            if (-not $file -or -not (Test-Path -LiteralPath $file)) { continue }
            if ($Item.Source -ne 'catalog' -and (Get-FileHash -LiteralPath $file -Algorithm SHA256).Hash -ne $Item.Monitor.ProfileSha256) { throw "$Why, and its color profile isn't the one this app knows: the maker has changed the package" }
            Set-MonitorColorProfile -PnpId $t.PnpId -File $file
            "$($t.Name): $(Get-MonitorColorText $t.PnpId)"
        })
    if ($done) { Add-Result -Task $Name -Status OK -Detail "$($done -join ', ') ($Why, so only the profile was added)" }
    else { Add-Result -Task $Name -Status Failed -Detail "$Why, and it has no color profile" }
}
