# Monitors: their makers' own packages (the name, the modes and the color profile of a monitor), found through lists in this project,
# and the color profile Windows uses for a screen. Loaded by Drivers.ps1.
# Windows PowerShell 5.1 compatible. Keep this file ASCII-only.
#
# - Microsoft's Update Catalog has hardly any gaming monitor, and no maker's website can be asked for the ID a monitor has in Windows
#   (AUS27FD). So the packages on those websites were read once, and lists say which one is for which monitor: monitors/AUS.json in
#   this project on GitHub, made by tools\Update-MonitorList.ps1. The files themselves always come from the maker.
# - Windows installs a package without a word when Microsoft has signed it. When only the maker has, it asks, and one without a
#   signature it refuses. Of those only the color profile is used, with Windows' own functions for it.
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
        try { $list = @(Get-WebJson -Url ($Url -f $Maker) -TimeoutSec 15 | ForEach-Object { $_ } | Where-Object { $_.Url -match '^https://' -and $_.Ids -and $_.Files }) }
        catch { if ("$($_.Exception.Message)" -notmatch '\(404\)') { Write-Log "Couldn't read the list of monitor drivers for $Maker on GitHub: $($_.Exception.Message)" 'Warn' } }   # 404: no list for this maker
        $script:MonitorLists[$Maker] = $list
    }
    return $script:MonitorLists[$Maker]
}

# The packages from the makers' websites for the monitors in -Devices that run on Windows' own driver. -Cfg: Monitors in config\settings.json.
function Get-MonitorDriverItems {
    param($Devices, [Parameter(Mandatory)]$Cfg)
    $items = [ordered]@{}
    foreach ($d in @($Devices | Where-Object { $_.Category -eq 'Monitor' -and $_.State -ne 'Vendor' })) {
        $id = Get-MonitorId $d
        if (-not $id) { continue }
        $fit = @(Get-MonitorList -Maker $id.Substring(0, 3) -Url $Cfg.ListUrl | Where-Object { $_.Ids -contains $id })
        # Some makers use an ID for several models: then the one that is called like this monitor, then a package Windows installs, then the newest.
        $name = Get-MonitorName $d.PnpId
        $p = $fit | Sort-Object @{ e = { [bool]($name -and $_.Name -like "*$name*") }; Descending = $true }, @{ e = { [bool]$_.Signed }; Descending = $true }, @{ e = { [string]$_.Date }; Descending = $true } | Select-Object -First 1
        if (-not $p) { continue }
        if (-not $p.Signed -and $p.Profile -and (Get-MonitorColorProfile $d.PnpId).Names -contains $p.Profile) {
            Write-Log "$($p.Name): its color profile is there already ($($p.Profile))" 'Ok'; continue
        }
        if ($items.Contains($p.Url)) { $items[$p.Url].HardwareIds += "MONITOR\$id"; continue }
        $date = $null; if ("$($p.Date)" -match '^(\d{4})-(\d\d)-(\d\d)$') { $date = New-Object datetime ([int]$Matches[1]), ([int]$Matches[2]), ([int]$Matches[3]) }
        $it = New-DriverItem -Title "$($p.Name)$(if ($p.Signed) { if ($p.Profile) { ' with its color profile' } } else { ' color profile' })" -Version ([string]$p.Version) -Date $date -Url $p.Url -Source (([uri]$p.Url).Host -replace '^.*?([^.]+\.(?:com?\.)?[^.]+)$', '$1') -Category 'Monitor'
        $it.HardwareIds = @("MONITOR\$id")
        $it | Add-Member -NotePropertyMembers @{ Files = $p.Files; Profile = [string]$p.Profile; MonitorName = [string]$p.Name }
        $items[$p.Url] = $it
    }
    return @($items.Values)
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
# it takes sRGB) and ByHand (the signed-in user has picked it in Windows' color management, so it goes before all others).
function Get-MonitorColorProfile {
    param([Parameter(Mandatory)][string]$PnpId)
    $driver = Get-DriverKey $PnpId
    if (-not $driver) { return (Select-ColorProfile) }
    $read = { param($Hive, $Path, $Value) $k = $Hive.OpenSubKey($Path); if ($k) { @($k.GetValue($Value)); $k.Close() } }
    $user = "$(Get-ConsoleUserSid)\Software\Microsoft\Windows NT\CurrentVersion\ICM\ProfileAssociations\Display\$driver"
    return (Select-ColorProfile -All @(& $read ([Microsoft.Win32.Registry]::LocalMachine) "SYSTEM\CurrentControlSet\Control\Class\$driver" 'ICMProfile') `
            -Mine @(& $read ([Microsoft.Win32.Registry]::Users) $user 'ICMProfile') -UseMine ((& $read ([Microsoft.Win32.Registry]::Users) $user 'UsePerUserProfiles') -eq 1))
}
# -All: the profiles for everybody, -Mine: those of the user, -UseMine: "Use my settings for this device" is ticked in Windows. The last of a list counts.
function Select-ColorProfile {
    param([string[]]$All = @(), [string[]]$Mine = @(), [bool]$UseMine)
    $names = @($All | Where-Object { $_ }); $own = @(if ($UseMine) { $Mine | Where-Object { $_ } })
    return [pscustomobject]@{ Names = $names; Name = $(if ($own.Count) { $own[-1] } elseif ($names.Count) { $names[-1] } else { '' }); ByHand = $own.Count -gt 0 }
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
    return ''
}

# ---------------------------------------------------------------- installing

# Does Windows install this .inf without asking? Then the catalog it names is there, with a valid signature of Microsoft's hardware program.
function Test-MicrosoftSignedInf {
    param([Parameter(Mandatory)][string]$Path)
    $cats = @([regex]::Matches((Get-Content -LiteralPath $Path -Raw), '(?im)^[ \t]*CatalogFile(?:\.\w+)?[ \t]*=[ \t]*"?([^\s";]+)') | ForEach-Object { Join-Path (Split-Path $Path -Parent) $_.Groups[1].Value } | Where-Object { Test-Path -LiteralPath $_ } | Select-Object -Unique)
    foreach ($c in $cats) { $s = Get-FileSigner -Path $c; if ($s.Valid -and $s.By -eq 'Microsoft Windows Hardware Compatibility Publisher') { return $true } }
    return $false
}

# Only the color profile of a monitor's package, because Windows would ask about its .inf or refuse it. No signature vouches for the profile
# then, so it has to be the very file that is in this project's list. Adds the result. -Why: what is wrong with the .inf.
function Install-MonitorProfile {
    param([Parameter(Mandatory)]$Item, [Parameter(Mandatory)][string]$Name, [Parameter(Mandatory)][string]$Folder, [string]$Why)
    $file = Get-ChildItem -LiteralPath $Folder -Recurse -File | Where-Object { $Item.Profile -and $_.Name -eq $Item.Profile } | Select-Object -First 1
    if (-not $file) { Add-Result -Task $Name -Status Failed -Detail "$Why, and it has no color profile"; return }
    $want = [string]($Item.Files.PSObject.Properties | Where-Object Name -eq $file.Name | Select-Object -First 1).Value
    if ($want -ne (Get-FileHash -LiteralPath $file.FullName -Algorithm SHA256).Hash) { Add-Result -Task $Name -Status Failed -Detail "$Why, and its color profile isn't the one this app knows: the maker has changed the package"; return }
    $done = @(foreach ($t in @($Item.Targets)) { Set-MonitorColorProfile -PnpId $t.PnpId -File $file.FullName; "$($t.Name): $(Get-MonitorColorText $t.PnpId)" })
    Add-Result -Task $Name -Status OK -Detail "$($done -join ', ') ($Why, so only the profile was added)"
}
