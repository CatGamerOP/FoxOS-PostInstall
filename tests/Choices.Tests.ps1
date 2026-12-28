# Saved choices (-SelectionFile): a file that isn't all right is refused, only what it names is done, and what can't be found is reported.
. "$PSScriptRoot\lib\TestHelpers.ps1" -Name 'choices'
$f = Join-Path $script:Tmp 'choices.json'
function Read-Text { param($Text) if ($null -eq $Text) { Remove-Item -LiteralPath $f -ErrorAction SilentlyContinue } else { [IO.File]::WriteAllText($f, $Text) }; try { $script:C = Read-SavedChoices -Path $f; return 'fine' } catch { return $_.Exception.Message.Replace($f, 'FILE') } }

# ---------------- files that are refused
Is 'no file' (Read-Text $null) 'there is no file FILE'
Ok 'empty' ((Read-Text '') -like "FILE *")
Ok 'cut off' ((Read-Text '{ "Apps": [ "Steam"') -like "FILE isn't valid JSON: *")
foreach ($t in '[]', '[ "Steam" ]', '"Steam"', '5', 'true', 'null') { Is "just $t" (Read-Text $t) "FILE doesn't hold the choices of FoxOS Post-Install" }
foreach ($c in @('{ "App": [ "Steam" ] }', 'there is no choice called App'), @('{ "Apps": "Steam" }', 'Apps has to be a list of texts'), @('{ "Apps": [ "Steam", 5 ] }', 'Apps has to be a list of texts'), @('{ "Apps": { "Steam": true } }', 'Apps has to be a list of texts'),
    @('{ "Rgb": "true" }', 'Rgb has to be true or false'), @('{ "Reboot": 1 }', 'Reboot has to be true or false'), @('{ "RescanDevices": "no" }', 'RescanDevices has to be true or false'), @('{ "TimeZoneId": 5 }', 'TimeZoneId has to be a text'),
    @('{ "Nvidia": "Drive" }', "Nvidia doesn't hold choices"), @('{ "Nvidia": { "Method": "Drive" } }', 'there is no choice called Nvidia.Method'), @('{ "Nvidia": { "App": "x" } }', 'Nvidia.App has to be true or false'),
    @('{ "Nvidia": { "DriverMethod": "Internet" } }', "Nvidia.DriverMethod can't be 'Internet', only Skip, Drive, Guide, Official, NVCleanstall")) { Is $c[0] (Read-Text $c[0]) "FILE: $($c[1])" }

# ---------------- files that are fine
Is 'a small one' (Read-Text '{ "Apps": [ "Steam" ], "SyncClock": true }') 'fine'
Is '... what it does not name is off, also the scan for new devices' "$($script:C.Apps -join ','); $($script:C.SyncClock) $($script:C.RescanDevices) $($script:C.Reboot) $($script:C.DisableIndexing); $($script:C.Drivers.Count) drivers; $($script:C.Nvidia.DriverMethod)" 'Steam; True False False False; 0 drivers; Skip'
Is 'null is the same as not there' "$(Read-Text '{ "Apps": null, "RescanDevices": null, "Nvidia": null }') $($script:C.Apps.Count) $($script:C.RescanDevices) $($script:C.Nvidia.DriverMethod)" 'fine 0 False Skip'
Is 'nothing chosen' (Read-Text '{ }') 'fine'
# What every version has saved: the names of all its choices.
foreach ($v in @('1.0.0', 'Drivers DriversSilent OpenSupportPage Browsers BrowserTweaks AmdDriverPage Apps TimeZoneId SyncClock Rgb DiscordDebloat SpotifyDebloat ShowChecklist Reboot', 'DriverMethod ControlPanel Profile App'),
    @('1.3.0', 'Drivers DriversSilent RescanDevices OpenSupportPage Browsers BrowserTweaks AmdDriverPage Apps TimeZoneId SyncClock Rgb DiscordDebloat SpotifyDebloat AfterburnerSettings ExitLagService StoreUpdates DisableIndexing ShowChecklist Reboot', 'DriverMethod DriveFileId DriveFileName ControlPanel Profile App'),
    @('1.4.0', 'Drivers DriversSilent RescanDevices OpenSupportPage Browsers BrowserTweaks AmdDriverPage Apps TimeZoneId SyncClock Rgb DiscordDebloat DiscordOverlay SpotifyDebloat AfterburnerSettings ExitLagService NoAutostart StoreUpdates DisableIndexing ShowChecklist Reboot', 'DriverMethod DriveFileId DriveFileName OfficialVersion OfficialUrl ControlPanel Profile App')) {
    $val = { param($n) if ($n -in 'Drivers', 'Browsers', 'Apps') { , @() } elseif ($n -in 'TimeZoneId', 'DriveFileId', 'DriveFileName', 'OfficialVersion', 'OfficialUrl') { '' } elseif ($n -eq 'DriverMethod') { 'Guide' } else { $true } }
    $o = [ordered]@{}; foreach ($n in $v[1] -split ' ') { $o[$n] = & $val $n }; $nv = [ordered]@{}; foreach ($n in $v[2] -split ' ') { $nv[$n] = & $val $n }; $o.Nvidia = $nv
    Is "the choices of $($v[0]) can still be read" (Read-Text ($o | ConvertTo-Json -Depth 5)) 'fine'
}
# The window saves exactly the choices this file knows.
$gui = [IO.File]::ReadAllText("$script:AppDir\lib\Gui.ps1"); $i = $gui.IndexOf('$state.Result = [pscustomobject]@{'); $made = $gui.Substring($i, $gui.IndexOf("`$form.DialogResult = 'OK'", $i) - $i)
$names = @([regex]::Matches($made, '(?m)^ {12}(\w+) +=') | ForEach-Object { $_.Groups[1].Value }); $sub = @([regex]::Matches($made, '(?m)^ {16}(\w+) +=') | ForEach-Object { $_.Groups[1].Value })
Is 'the window saves exactly these choices' "$(($names | Sort-Object) -join ' ') / $(($sub | Sort-Object) -join ' ')" "$((@($script:ChoiceKinds.Keys) | Sort-Object) -join ' ') / $((@($script:ChoiceKinds.Nvidia.Keys) | Sort-Object) -join ' ')"

Ok '... and what was agreed to: devices a driver would change too, and disk controllers that were ticked by hand' ($made -match 'DriversAlsoChange = @\(\$lv\.Items \| Where-Object Checked \| ForEach-Object \{ Get-DevicesToApprove -Item \$_\.Tag \}\)')
$pack = [pscustomobject]@{ AlsoIds = @('A'); AlsoChanges = @('Also (now 1)'); Targets = @([pscustomobject]@{ PnpId = 'B'; Name = 'NVMe'; Version = '3'; Ask = $true }, [pscustomobject]@{ PnpId = 'C'; Name = 'Part'; Version = ''; Ask = $false }) }
Is 'who has to be agreed to' ((Get-DevicesToApprove -Item $pack) -join ', ') 'A, B'
foreach ($a in @('', 'Also (now 1), NVMe (now 3)'), @('A', 'NVMe (now 3)'), @('B', 'Also (now 1)'), @('A B', '')) { Is "agreed to '$($a[0])': open is" (Get-UnapprovedChanges -Item $pack -Choices ([pscustomobject]@{ DriversAlsoChange = @($a[0] -split ' ' | Where-Object { $_ }) })) $a[1] }
Is 'a driver entry without any of this' (Get-UnapprovedChanges -Item ([pscustomobject]@{ Url = 'x' }) -Choices ([pscustomobject]@{ Drivers = @() })) ''

# ---------------- what this PC or this version doesn't have
$apps = @([pscustomobject]@{ Name = 'Steam' }); $browsers = @([pscustomobject]@{ Key = 'brave' })
$catalog = [pscustomobject]@{ Items = @([pscustomobject]@{ Url = 'https://x/lan-2.zip' }); Status = [pscustomobject]@{ NotNeeded = @{ 'https://x/audio-1.zip' = 'Realtek Audio already has version 1' } } }
function Unmatched { param($Text, [bool]$Nvidia, [bool]$Online = $true, [string[]]$Installed = @()) [void](Read-Text $Text); return (@(Get-UnmatchedChoices -Choices $script:C -Apps $apps -Browsers $browsers -Catalog $catalog -Hw ([pscustomobject]@{ HasNvidia = $Nvidia }) -Online $Online -Installed $Installed | ForEach-Object { "$($_.Status) $($_.Task): $($_.Detail)" }) -join ' | ') }
Is 'everything there' (Unmatched '{ "Apps": [ "Steam" ], "Browsers": [ "brave" ], "Drivers": [ "https://x/lan-2.zip" ] }') ''
Is 'an app and a browser this version does not have' (Unmatched '{ "Apps": [ "Steam", "Old App" ], "Browsers": [ "netscape" ] }') "Failed Old App: the saved choices name it, but this version's app list doesn't have it | Failed Browser netscape: the saved choices name it, but this version doesn't have it"
Is 'a driver a newer one has replaced' (Unmatched '{ "Drivers": [ "https://x/lan-1.zip" ] }') "Failed Driver: lan-1.zip: the saved choices name it, but it isn't offered for this PC now: a newer one may have taken its place. Choose again in the window"
Is 'a driver that is not needed any more' (Unmatched '{ "Drivers": [ "https://x/audio-1.zip" ] }') 'Skipped Driver: audio-1.zip: Realtek Audio already has version 1'
Is 'a driver an earlier run has installed' (Unmatched '{ "Drivers": [ "https://x/lan-1.zip" ] }' $false $true @('https://x/lan-1.zip')) 'Skipped Driver: lan-1.zip: installed by an earlier run'
Is 'drivers without the internet' (Unmatched '{ "Drivers": [ "https://x/lan-1.zip" ] }' $false $false) "Failed Driver: lan-1.zip: the driver lists couldn't be read without an internet connection"
$catalog.Items += [pscustomobject]@{ Url = 'https://x/raid.cab'; Title = 'RAID'; Version = '2.0'; AlsoIds = @('PCI\1', 'PCI\2'); AlsoChanges = @('NVMe (now 1.0)', 'AHCI (now 10.0)') }
foreach ($a in '', ', "DriversAlsoChange": [ "PCI\\1" ]') { Is "a driver that would change more than the choices agree to$a" (Unmatched "{ ""Drivers"": [ ""https://x/raid.cab"" ]$a }") "Manual Driver: RAID 2.0: not installed: it would change NVMe (now 1.0), AHCI (now 10.0), and the saved choices don't agree to that. Open FoxOS Post-Install and tick it on the Drivers tab" }
Is '... they agree to all of it' (Unmatched '{ "Drivers": [ "https://x/raid.cab" ], "DriversAlsoChange": [ "PCI\\1", "PCI\\2" ] }') ''
Is 'an NVIDIA driver without such a card' (Unmatched '{ "Nvidia": { "DriverMethod": "Drive" } }') 'Skipped NVIDIA driver: this PC has no NVIDIA graphics card'
Is '... with one' (Unmatched '{ "Nvidia": { "DriverMethod": "Drive" } }' $true) ''

# ---------------- "Only install drivers": every choice about drivers stays, everything else is off
$all = [ordered]@{}   # every choice there is, with something in it
foreach ($k in $script:ChoiceKinds.Keys) {
    $fill = { param($Kind, $Name) switch ($Kind) { 'list' { , @("a $Name") } 'switch' { $true } default { "a $Name" } } }
    if ($script:ChoiceKinds[$k] -is [string]) { $all[$k] = & $fill $script:ChoiceKinds[$k] $k } else { $in = [ordered]@{}; foreach ($n in $script:ChoiceKinds[$k].Keys) { $in[$n] = & $fill $script:ChoiceKinds[$k][$n] $n }; $all[$k] = [pscustomobject]$in }
}
$only = Select-DriverChoices -Choices ([pscustomobject]$all)
$on = @(foreach ($p in $only.PSObject.Properties) { if ($p.Name -eq 'Nvidia') { $p.Value.PSObject.Properties | Where-Object { $_.Value } | ForEach-Object { "Nvidia.$($_.Name)=$($_.Value)" } } elseif (@($p.Value | Where-Object { $_ }).Count) { "$($p.Name)=$($p.Value)" } })
Is 'only drivers: what is left' (($on | Sort-Object) -join "`n") (@('AmdDriverPage=True', 'Drivers=a Drivers', 'DriversAlsoChange=a DriversAlsoChange', 'DriversOnly=True', 'DriversSilent=True', 'Nvidia.DriveFileId=a DriveFileId', 'Nvidia.DriveFileName=a DriveFileName', 'Nvidia.DriverMethod=a DriverMethod', 'Nvidia.OfficialUrl=a OfficialUrl', 'Nvidia.OfficialVersion=a OfficialVersion', 'OpenSupportPage=True', 'RescanDevices=True') -join "`n")
Is 'only drivers: it still has every choice, so nothing is asked for that is missing' ((@($only.PSObject.Properties.Name) + @($only.Nvidia.PSObject.Properties.Name)) -join ' ') ((@($script:ChoiceKinds.Keys) + @($script:ChoiceKinds.Nvidia.Keys)) -join ' ')
Ok 'only drivers: a list of one is still a list' ($only.Drivers -is [array] -and $only.Apps -is [array] -and $only.Apps.Count -eq 0)
$none = Select-DriverChoices -Choices ([pscustomobject]@{ Drivers = @(); Nvidia = [pscustomobject]@{ DriverMethod = 'Skip' }; Apps = @('Steam') })
Ok 'only drivers, and none is ticked' ($none.Drivers.Count -eq 0 -and $none.Apps.Count -eq 0 -and $none.Nvidia.DriverMethod -eq 'Skip')

Complete-Tests
