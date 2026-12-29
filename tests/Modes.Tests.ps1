# Runs that must not change anything - a dry run, pictures only - and runs with saved choices: the whole app, with everything around it made up.
. "$PSScriptRoot\lib\TestHelpers.ps1" -Name 'modes' -NoApp
$W = $script:Tmp
. "$PSScriptRoot\lib\FakeApp.ps1"
$global:NvidiaResult = 'OK'; $global:DiscordLate = $false; $global:DriveFails = $false
$last = "$W\data\FoxOS-PostInstall\Logs\last-selection.json"
Start-App 'customer'; Ok 'a real run keeps its choices' ((Get-Content -LiteralPath $last -Raw) -match 'Battle\.net')

# ---------------- a dry run with everything ticked: the real steps, and none of them may touch the PC
$drive = $env:SystemDrive; $env:SystemDrive = "$W\drive"   # should the indexing step ever forget that this is a dry run
$apps = @(Get-Content -LiteralPath "$app\config\apps.json" -Raw -Encoding UTF8 | ConvertFrom-Json); $set = Get-Content -LiteralPath "$app\config\settings.json" -Raw -Encoding UTF8 | ConvertFrom-Json
$global:Choices.Apps = @($apps | ForEach-Object { $_ } | ForEach-Object Name); $global:Choices.Browsers = @($set.Browsers | ForEach-Object Key)
$lastChoices = Get-Content -LiteralPath $last -Raw
foreach ($method in 'Official', 'Drive', 'NVCleanstall') {
    $global:Choices.Nvidia.DriverMethod = $method; $global:Choices.Nvidia.App = $true
    $global:Choices | ConvertTo-Json -Depth 5 | Set-Content -LiteralPath "$W\choices.json" -Encoding UTF8
    Start-App 'dry' @{ DryRun = $true; SelectionFile = "$W\choices.json" }
    Is "dry run ($method): no errors" $script:Errors ''
    Is "dry run ($method): changes nothing" $script:Forbidden ''
    Ok "dry run ($method): no page on the Desktop" (@(Get-ChildItem -LiteralPath "$W\Desktop").Count -eq 0)
    Ok "dry run ($method): the work folder is left as it is" ($global:Trace -contains 'work folder, only when new True')
}
$global:NoWinget = $true; Start-App 'dry' @{ DryRun = $true; SelectionFile = "$W\choices.json" }; $global:NoWinget = $false
Is 'dry run on a PC without winget: App Installer is not registered' $script:Forbidden ''
$log = Get-Content -LiteralPath (Get-ChildItem -LiteralPath "$W\data\FoxOS-PostInstall\Logs" -Filter *.log | Sort-Object LastWriteTime | Select-Object -Last 1).FullName -Encoding UTF8
$result = @($log | Where-Object { $_ -match '^\[[\d:]+\] .{4}(OK|Skipped|Failed|Manual)  +\S' })
Ok "dry run: a result for every app and browser ($($result.Count))" ($result.Count -ge $global:Choices.Apps.Count + $global:Choices.Browsers.Count)
Is 'dry run: nothing failed' (@($result | Where-Object { $_ -match '\] .{4}Failed' -and $_ -notmatch 'profile import' }) -join "`n") ''   # the profile lies in the FoxOS folders, which aren't here

Is 'dry run: a preview does not take the place of the last real choices' (Get-Content -LiteralPath $last -Raw) $lastChoices
Ok '... it is kept on its own' ((Get-Content -LiteralPath "$W\data\FoxOS-PostInstall\Logs\last-dry-run.json" -Raw) -match '7-Zip')

# ---------------- saved choices: refused before anything happens, and what can't be found makes the run a failed one
foreach ($c in @('not there', $null, 'there is no file'), @('cut off', '{ "Apps": [', "isn't valid JSON"), @('a wrong name', '{ "App": [ "Steam" ] }', 'there is no choice called App'), @('a wrong value', '{ "Reboot": "yes" }', 'Reboot has to be true or false')) {
    if ($c[1]) { [IO.File]::WriteAllText("$W\bad.json", $c[1]) } else { Remove-Item -LiteralPath "$W\bad.json" -ErrorAction SilentlyContinue }
    Start-App 'customer' @{ SelectionFile = "$W\bad.json" }
    Ok "saved choices, $($c[0]): refused, exit code 2, nothing done" ($script:Exit -eq 2 -and $script:Said.Contains($c[2]) -and -not $global:Trace.Count)
}
[IO.File]::WriteAllText("$W\few.json", '{ "Apps": [ "Steam" ], "DriversSilent": true }'); Start-App 'customer' @{ SelectionFile = "$W\few.json" }
Is 'saved choices: only what they name is done, without a window' ($global:Trace -join "`n") (@('Windows'' own folders', 'work folder, only when new False', 'winget []', 'app Steam [Apps]') -join "`n")
Ok '... exit code 0, and no scan for new devices without a word about it' ($script:Exit -eq 0 -and -not $script:Errors)
[IO.File]::WriteAllText("$W\few.json", '{ "Apps": [ "Steam", "Gone App" ], "Drivers": [ "https://x/old-audio.zip" ], "RescanDevices": true }'); Start-App 'customer' @{ SelectionFile = "$W\few.json" }
Ok 'saved choices that cannot all be found: the rest is done, exit code 1' ($script:Exit -eq 1 -and $global:Trace -contains 'app Steam [Apps]' -and $script:Said -match 'Failed +Gone App' -and $script:Said -match 'Failed +Driver: old-audio\.zip')
# A driver that would also change a device that works: the window asks, saved choices have to say that it's fine.
$driver.AlsoChanges = @('Working NVMe (now 1.0)'); $driver | Add-Member AlsoIds @('PCI\NVME')
[IO.File]::WriteAllText("$W\also.json", '{ "Drivers": [ "https://x/audio.zip" ] }'); Start-App 'customer' @{ SelectionFile = "$W\also.json" }
Ok 'saved choices with a driver that would change more than they say: not installed, exit code 1' ($script:Exit -eq 1 -and -not ($global:Trace -like 'driver *') -and $script:Said -match 'Manual +Driver: Realtek Audio 1\.0 - not installed: it would change Working NVMe \(now 1\.0\)')
[IO.File]::WriteAllText("$W\also.json", '{ "Drivers": [ "https://x/audio.zip" ], "DriversAlsoChange": [ "PCI\\NVME" ] }'); Start-App 'customer' @{ SelectionFile = "$W\also.json" }
Ok '... they do say it: installed' ($global:Trace -contains 'driver Realtek Audio [Drivers]')
# The same package is for a disk controller that works by now, not for the part it was chosen for.
$driver.AlsoChanges = @(); $driver.AlsoIds = @(); $driver.Targets = @([pscustomobject]@{ PnpId = 'PCI\NVME'; Name = 'Working NVMe'; Version = '1.0'; Ask = $true })
Start-App 'customer' @{ SelectionFile = "$W\also.json" }; Ok '... ticked by hand for a disk controller, and saved like that: installed' ($global:Trace -contains 'driver Realtek Audio [Drivers]')
[IO.File]::WriteAllText("$W\also.json", '{ "Drivers": [ "https://x/audio.zip" ] }'); Start-App 'customer' @{ SelectionFile = "$W\also.json" }
Ok 'saved choices with a package that is for a working disk controller by now: not installed' ($script:Exit -eq 1 -and -not ($global:Trace -like 'driver *') -and $script:Said -match 'not installed: it would change Working NVMe \(now 1\.0\)'); $driver.Targets = @()
$global:NvidiaResult = 'Manual'; [IO.File]::WriteAllText("$W\nv.json", '{ "Nvidia": { "DriverMethod": "Official" } }'); Start-App 'customer' @{ SelectionFile = "$W\nv.json" }; $global:NvidiaResult = 'OK'
Ok 'something that still needs the customer is not "all done": exit code 1' ($script:Exit -eq 1 -and $script:Said -match 'Manual +NVIDIA driver')
Start-App 'customer' @{ SelectionFile = "$W\few.json" }
Ok '... and they are on the page on the Desktop' ((Get-Content -LiteralPath "$W\Desktop\FoxOS - what is left.html" -Raw -Encoding UTF8) -match 'Gone App didn')

# ---------------- pictures only: never a start, never an installation
$env:SystemDrive = "$W\drive"; $global:Choices.Apps = @('Steam')
function Start-Preview { param([hashtable]$With = @{}, [string[]]$Off = @()) Start-App 'dry' (@{ SnapshotDir = "$W\pictures" } + $With) -Off $Off }
$gui = [IO.File]::ReadAllText("$app\lib\Gui.ps1")
# What the window does by itself once it is there: it takes pictures of its pages and presses Cancel. Nothing in it presses Start.
Ok 'no line of the window presses Start' ($gui -notmatch '\$start\.PerformClick')
$shown = [regex]::Match($gui, '(?s)\$form\.Add_Shown\(\{\s+& \$placeButtons.*?\n    \}\)').Value; $i = $shown.IndexOf('if ($SnapshotDir) {'); $j = $shown.IndexOf('$cancel.PerformClick()')
Ok 'for pictures it presses Cancel after the last page, and only then' ($i -gt 0 -and $j -gt $shown.IndexOf('Save-UiSnapshot') -and [regex]::Matches($gui, '\$cancel\.PerformClick').Count -eq 1)
[IO.File]::WriteAllText("$app\lib\Gui.ps1", $gui.Replace("    [void]`$form.ShowDialog()`r`n    `$form.Dispose()`r`n    return `$state.Result", "    `$global:Shown = `$true; `$global:Note = `$noteLbl.Text; `$global:Info = `$missingText; `$global:Store = [string]`$cbStore.Checked + ' ' + `$cbStore.Text; `$global:Tips = @(`$lv.Items | ForEach-Object ToolTipText) -join '|'; if (`$SnapshotDir) { `$cancel.PerformClick() } else { `$start.PerformClick() }; return `$state.Result"))
Ok 'the window can be tried without showing it' ([IO.File]::ReadAllText("$app\lib\Gui.ps1") -ne $gui)
Add-Content -LiteralPath "$app\fakes.ps1" -Value 'function Show-FinishWindow { param($Results, $ManualSteps, $RebootNeeded, $Title, $LogFile, $Credits, $Report, $StepsFile, $SnapshotDir) $global:End = @{ Results = $Results; Steps = $ManualSteps; Dir = $SnapshotDir }; return ''Close'' }' -Encoding ASCII
$driver.AlsoChanges = @('Working NVMe (now 1.0)'); $global:Shown = $false; Start-Preview; $driver.AlsoChanges = @()
Ok 'pictures are a dry run too, should anything ever go on' ($global:Note -eq 'DRY RUN: nothing will be downloaded or installed.')
Ok 'the window names what else a driver would change' ($global:Tips -match 'Windows would also give it to: Working NVMe \(now 1\.0\)')
Is 'pictures: no errors' $script:Errors ''
Ok 'nothing is switched off: nothing is said about it' ($global:Info -notmatch 'switched off' -and $global:Store -eq 'True Update the Microsoft Store apps and open Library > Updates')
$global:Hw | Add-Member NoteProperty SwitchedOff @(1..10 | ForEach-Object { "Device $_" }); Start-Preview -Off 'InstallService'; $global:Hw.PSObject.Properties.Remove('SwitchedOff')
Ok 'devices that are switched off are named, not all of a long list' ($global:Info -match 'Not looked at, because they are switched off in Device Manager: Device 1, .*Device 8 and 2 more')
Is 'the Store is switched off: its box says so and isn''t ticked' $global:Store 'False Update the Microsoft Store apps and open Library > Updates (the Store is switched off on this PC)'
Start-Preview -Off 'AppXSvc'; Ok 'pictures: no question about switched-off services' ($script:Forbidden -eq '')
Ok 'pictures: the window, then the finish window with made-up results' ($global:Shown -and $global:End.Dir -eq "$W\pictures" -and @($global:End.Results | ForEach-Object Status | Select-Object -Unique).Count -eq 4)
Is 'pictures: nothing is started, nothing changed' $script:Forbidden ''
Ok 'pictures: neither the work folder nor the last choices are touched' ($script:Exit -eq 0 -and -not ($global:Trace -like 'work folder*') -and $script:Said -notmatch 'would install|would run')
Start-Preview @{ SelectionFile = "$W\few.json" }; Ok 'pictures and saved choices together: refused' ($script:Exit -eq 2 -and -not $global:Trace.Count)
Remove-Item -LiteralPath (Join-Path ([IO.Path]::GetTempPath()) 'FoxOS-PostInstall-preview') -Recurse -Force -ErrorAction SilentlyContinue

$env:SystemDrive = $drive

Complete-Tests
