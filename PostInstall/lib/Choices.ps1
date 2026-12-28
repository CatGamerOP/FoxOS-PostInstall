# The choices of the setup window as a file: saved after every real run (Logs\last-selection.json in the work folder) and read
# again for a run without the window (-SelectionFile). Such a run has nobody to ask, so a file that isn't all right is refused
# before anything happens, and what it names but can't be found is reported.
# Windows PowerShell 5.1 compatible. Keep this file ASCII-only.

# Every choice and the kind of value it has. What a file doesn't name is off: such a run does only what the file asks for.
$script:ChoiceKinds = [ordered]@{
    Drivers = 'list'; DriversAlsoChange = 'list'; DriversSilent = 'switch'; RescanDevices = 'switch'; OpenSupportPage = 'switch'
    Browsers = 'list'; BrowserTweaks = 'switch'
    Nvidia = [ordered]@{
        DriverMethod = 'text'; DriveFileId = 'text'; DriveFileName = 'text'; OfficialVersion = 'text'; OfficialUrl = 'text'
        ControlPanel = 'switch'; Profile = 'switch'; App = 'switch'
    }
    AmdDriverPage = 'switch'; Apps = 'list'; TimeZoneId = 'text'; SyncClock = 'switch'; Rgb = 'switch'
    DiscordDebloat = 'switch'; DiscordOverlay = 'switch'; SpotifyDebloat = 'switch'; AfterburnerSettings = 'switch'
    ExitLagService = 'switch'; NoAutostart = 'switch'; StoreUpdates = 'switch'; DisableIndexing = 'switch'
    ShowChecklist = 'switch'; Reboot = 'switch'
    DriversOnly = 'switch'   # nothing but the choices about drivers counts, see Select-DriverChoices
}
$script:NvidiaMethods = 'Skip', 'Drive', 'Guide', 'Official', 'NVCleanstall'   # Guide: what Drive was called in the first version

# Checks the values of a file (-Raw) against their kinds. Returns all choices, throws at the first one that isn't right.
function ConvertTo-Choices {
    param($Raw, [Parameter(Mandatory)]$Kinds, [string]$In = '')
    if ($null -ne $Raw -and $Raw -isnot [Management.Automation.PSCustomObject]) { throw "$(if ($In) { $In.TrimEnd('.') } else { 'the file' }) doesn't hold choices" }
    if ($Raw) { foreach ($p in $Raw.PSObject.Properties) { if (@($Kinds.Keys) -notcontains $p.Name) { throw "there is no choice called $In$($p.Name)" } } }
    $out = [ordered]@{}
    foreach ($k in @($Kinds.Keys)) {
        $v = $null; if ($Raw) { $v = $Raw.$k }   # (as the result of an if, a list of one would come out as its only item)
        if ($Kinds[$k] -isnot [string]) { $out[$k] = ConvertTo-Choices -Raw $v -Kinds $Kinds[$k] -In "$k." }
        elseif ($Kinds[$k] -eq 'list') {
            if ($null -ne $v -and ($v -isnot [array] -or @($v | Where-Object { $_ -isnot [string] }).Count)) { throw "$In$k has to be a list of texts" }
            $out[$k] = [string[]]@($v | Where-Object { $_ })
        } elseif ($Kinds[$k] -eq 'switch') {
            if ($null -ne $v -and $v -isnot [bool]) { throw "$In$k has to be true or false" }
            $out[$k] = [bool]$v
        } else {
            if ($null -ne $v -and $v -isnot [string]) { throw "$In$k has to be a text" }
            $out[$k] = [string]$v
        }
    }
    return [pscustomobject]$out
}

# Reads a file with choices. Throws (with the reason in plain words) when it isn't there or isn't right.
function Read-SavedChoices {
    param([Parameter(Mandatory)][string]$Path)
    if (-not (Test-Path -LiteralPath $Path -PathType Leaf)) { throw "there is no file $Path" }
    try { $raw = Get-Content -LiteralPath $Path -Raw -Encoding UTF8 -ErrorAction Stop | ConvertFrom-Json -ErrorAction Stop } catch { throw "$Path isn't valid JSON: $($_.Exception.Message)" }
    if ($raw -isnot [Management.Automation.PSCustomObject]) { throw "$Path doesn't hold the choices of FoxOS Post-Install" }
    try { $c = ConvertTo-Choices -Raw $raw -Kinds $script:ChoiceKinds } catch { throw "${Path}: $($_.Exception.Message)" }
    if (-not $c.Nvidia.DriverMethod) { $c.Nvidia.DriverMethod = 'Skip' }
    if ($script:NvidiaMethods -notcontains $c.Nvidia.DriverMethod) { throw "${Path}: Nvidia.DriverMethod can't be '$($c.Nvidia.DriverMethod)', only $($script:NvidiaMethods -join ', ')" }
    return $c
}

# "Only install drivers" in the window, and -DriversOnly: the same choices without everything else. It names what stays, so a choice that is
# added one day is off here until somebody decides that it's about drivers.
$script:DriverChoices = 'Drivers', 'DriversAlsoChange', 'DriversSilent', 'RescanDevices', 'OpenSupportPage', 'AmdDriverPage'
$script:NvidiaDriverChoices = 'DriverMethod', 'DriveFileId', 'DriveFileName', 'OfficialVersion', 'OfficialUrl'
function Select-DriverChoices {
    param([Parameter(Mandatory)]$Choices)
    $keep = [pscustomobject]@{ DriversOnly = $true; Nvidia = ($Choices.Nvidia | Select-Object $script:NvidiaDriverChoices) }
    foreach ($n in $script:DriverChoices) { $keep | Add-Member -NotePropertyName $n -NotePropertyValue $Choices.$n }
    return (ConvertTo-Choices -Raw $keep -Kinds $script:ChoiceKinds)   # what isn't named is off
}

# Devices somebody has to agree to before a driver package is installed: working ones that it would change besides those it is for, and working
# disk controllers and graphics cards it is for itself. (The same package can be for another device by now than when it was chosen.)
function Get-DevicesToApprove {
    param([Parameter(Mandatory)]$Item)
    return @(@($Item.AlsoIds) + @($Item.Targets | Where-Object Ask | ForEach-Object PnpId) | Where-Object { $_ })
}

# Which of them do the choices not agree to? The window asks about them, or they were ticked there by hand, and it saves that
# (DriversAlsoChange: device paths); a run with saved choices has nobody to ask.
function Get-UnapprovedChanges {
    param([Parameter(Mandatory)]$Item, [Parameter(Mandatory)]$Choices)
    $fine = @($Choices.DriversAlsoChange)
    $names = @()
    if (@($Item.AlsoIds | Where-Object { $_ -and $fine -notcontains $_ }).Count) { $names += @($Item.AlsoChanges) }
    $names += @($Item.Targets | Where-Object { $_.Ask -and $fine -notcontains $_.PnpId } | ForEach-Object { "$($_.Name)$(if ($_.Version) { " (now $($_.Version))" })" })
    return (@($names | Select-Object -Unique) -join ', ')
}

# What the file asks for and this PC or this version of the app doesn't have, as results (Task, Status, Detail). A driver that isn't
# needed any more is only skipped (-Installed: the packages earlier runs have installed), one that would change more than the file
# agrees to is left to the customer; everything else counts as failed, so that nobody takes the run for complete.
function Get-UnmatchedChoices {
    param([Parameter(Mandatory)]$Choices, [Parameter(Mandatory)]$Apps, [Parameter(Mandatory)]$Browsers, [Parameter(Mandatory)]$Catalog, [Parameter(Mandatory)]$Hw, [bool]$Online = $true, [string[]]$Installed = @())
    $row = { param($Task, $Status, $Detail) [pscustomobject]@{ Task = $Task; Status = $Status; Detail = $Detail } }
    foreach ($n in $Choices.Apps) { if (@($Apps | ForEach-Object Name) -notcontains $n) { & $row $n 'Failed' "the saved choices name it, but this version's app list doesn't have it" } }
    foreach ($n in $Choices.Browsers) { if (@($Browsers | ForEach-Object Key) -notcontains $n) { & $row "Browser $n" 'Failed' "the saved choices name it, but this version doesn't have it" } }
    foreach ($u in $Choices.Drivers) {
        $item = @($Catalog.Items | Where-Object Url -eq $u)[0]
        if ($item) {
            $also = Get-UnapprovedChanges -Item $item -Choices $Choices
            if ($also) { & $row "Driver: $($item.Title) $($item.Version)" 'Manual' "not installed: it would change $also, and the saved choices don't agree to that. Open FoxOS Post-Install and tick it on the Drivers tab" }
            continue
        }
        $name = "Driver: $(try { [IO.Path]::GetFileName(([uri]$u).AbsolutePath) } catch { $u })"
        $why = if ($Catalog.Status.NotNeeded -and $Catalog.Status.NotNeeded[$u]) { $Catalog.Status.NotNeeded[$u] } elseif ($Installed -contains $u) { 'installed by an earlier run' }
        if ($why) { & $row $name 'Skipped' $why }
        elseif (-not $Online) { & $row $name 'Failed' "the driver lists couldn't be read without an internet connection" }
        else { & $row $name 'Failed' "the saved choices name it, but it isn't offered for this PC now: a newer one may have taken its place. Choose again in the window" }
    }
    if ($Choices.Nvidia.DriverMethod -ne 'Skip' -and -not $Hw.HasNvidia) { & $row 'NVIDIA driver' 'Skipped' 'this PC has no NVIDIA graphics card' }
}
