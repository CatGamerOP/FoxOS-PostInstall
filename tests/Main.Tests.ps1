# The app as a whole: PostInstall.ps1 runs from start to end as a customer's run with made-up hardware and answers, and Install.ps1 builds
# an image folder. Whatever would change this PC is replaced and must not even be called.
. "$PSScriptRoot\lib\TestHelpers.ps1" -Name 'main' -NoApp
$W = $script:Tmp
$libs = @(Get-ChildItem -LiteralPath "$script:AppDir\lib" -Filter *.ps1)

# ---------------- every function that is called exists, with the parameters it is given
function Get-Ast { param($File) return [Management.Automation.Language.Parser]::ParseFile($File, [ref]$null, [ref]$null) }
function Get-Functions {
    param([string[]]$Files)
    $h = @{}
    foreach ($f in $Files) {
        foreach ($d in (Get-Ast $f).FindAll({ $args[0] -is [Management.Automation.Language.FunctionDefinitionAst] }, $true)) {
            $h[$d.Name] = @(@($d.Parameters) + @($d.Body.ParamBlock.Parameters) | Where-Object { $_ } | ForEach-Object { $_.Name.VariablePath.UserPath })
        }
    }
    return $h
}
$common = 'Verbose', 'Debug', 'ErrorAction', 'WarningAction', 'ErrorVariable', 'WarningVariable', 'OutVariable', 'OutBuffer'
function Get-WrongCalls {
    param([string]$File, [hashtable]$Known)
    foreach ($c in (Get-Ast $File).FindAll({ $args[0] -is [Management.Automation.Language.CommandAst] }, $true)) {
        $name = $c.GetCommandName(); if (-not $name) { continue }
        $at = "$(Split-Path $File -Leaf):$($c.Extent.StartLineNumber)"
        if ($Known.ContainsKey($name)) {
            foreach ($p in $c.CommandElements | Where-Object { $_ -is [Management.Automation.Language.CommandParameterAst] }) {
                $fits = @(@($Known[$name]) + $common | Where-Object { $_ -like "$($p.ParameterName)*" })
                if (-not $fits) { "$at $name has no -$($p.ParameterName)" }
            }
        } elseif (-not (Get-Command $name -ErrorAction SilentlyContinue)) { "$at $name does not exist" }
    }
}
foreach ($s in @('PostInstall.ps1', $libs.BaseName), @('Install.ps1', @('Common', 'Setup'))) {
    $text = [IO.File]::ReadAllText("$script:AppDir\$($s[0])")
    $loads = @([regex]::Matches([regex]::Match($text, "(?m)^foreach \(\`$lib in ([^)]+)\)").Groups[1].Value, "'(\w+)'") | ForEach-Object { $_.Groups[1].Value })
    # Some of them load others themselves.
    $within = @($libs | ForEach-Object { [regex]::Matches([IO.File]::ReadAllText($_.FullName), "(?m)^\. \(Join-Path \`$PSScriptRoot '(\w+)\.ps1'\)") } | ForEach-Object { $_.Groups[1].Value })
    Is "$($s[0]) loads what it needs" (($loads | Sort-Object) -join ' ') (($s[1] | Where-Object { $within -notcontains $_ } | Sort-Object) -join ' ')
    $known = Get-Functions -Files @(@($loads) + $within | ForEach-Object { "$script:AppDir\lib\$_.ps1" })
    foreach ($f in (Get-Functions "$script:AppDir\$($s[0])").GetEnumerator()) { $known[$f.Key] = $f.Value }
    $files = @("$script:AppDir\$($s[0])") + @(if ($s[0] -eq 'Install.ps1') { "$script:AppDir\lib\Setup.ps1" } else { $libs.FullName })
    Is "$($s[0]): every call fits" (@($files | ForEach-Object { Get-WrongCalls $_ $known }) -join "`n") ''
}
if (Test-Path -LiteralPath "$script:Repo\.git") { Is 'the release (made from git) would have every file' (@(& git.exe -C $script:Repo ls-files --others -- PostInstall) -join ', ') '' }

. "$PSScriptRoot\lib\FakeApp.ps1"
$titles = { @($global:End.Steps | ForEach-Object Title) }

# ---- a customer with a GTX 1080: the driver and Battle.net fail, NVIDIA's installer is closed too early, Discord is slow
$global:NvidiaResult = 'Failed'; $global:DiscordLate = $true; $global:DriveFails = $false
Start-App 'customer'
Is 'customer: no errors' $script:Errors ''
Is 'customer: nothing is done behind the back of this test' $script:Forbidden ''
Is 'customer: every step once and in order, with the tab its box is on' ($global:Trace -join "`n") (@('Windows'' own folders', 'work folder, only when new False', 'window: 0 FoxOS drivers, 1 unfit, 0 unknown, failed False, own 582.78', 'winget []', 'time zone W. Europe Standard Time [System & Tweaks]', 'clock [System & Tweaks]', 'browser chrome [Browser]', 'driver Realtek Audio [Drivers]', 'new devices [Drivers]', 'nvidia Official [GPU]',
        'app Discord [Apps]', 'discord script, just installed True [System & Tweaks]', 'app Steam [Apps]', 'app Battle.net [Apps]', 'app Razer Synapse 4 [Apps]', 'rgb [System & Tweaks]', 'browser tweaks chrome [Browser]', 'discord script, just installed False [System & Tweaks]', 'spotify script [System & Tweaks]',
        'afterburner [System & Tweaks]', 'exitlag [System & Tweaks]', 'autostart of Discord, Steam, Battle.net, Razer Synapse 4, Google Chrome [System & Tweaks]', 'store [System & Tweaks]', 'indexing [System & Tweaks]') -join "`n")
Is 'customer: what drivers start with Windows stays on, what browser and apps start does not' $global:LeftOn 'driver, mine'
$t = & $titles
Ok "customer: a step for each failure ($($t.Count) steps)" ($t -contains "Driver: Realtek Audio didn't work" -and $t -contains "Battle.net didn't work" -and $t -contains "NVIDIA driver 582.78 (from nvidia.com) didn't work")
Ok 'customer: not sent to a folder where no driver supports the card' (-not ($t -like '*Google Drive*'))
Ok 'customer: login steps only for what is there' ($t -contains 'Discord: log in and turn off the in-game overlay (User Settings > Game Overlay)' -and -not ($t -like 'Battle.net: log in*'))
Ok 'customer: the page is on the Desktop' ($global:End.File -eq "$W\Desktop\FoxOS - what is left.html" -and (Get-Content -LiteralPath $global:End.File -Raw -Encoding UTF8) -match 'Battle\.net didn')
Ok 'customer: the report has the version and took a minute, not half a day' ($global:End.Report -match "FoxOS Post-Install $([regex]::Escape((Get-Content -LiteralPath "$app\version.txt" -Raw).Trim())), " -and $global:End.Report -match 'took 1 min')

# ---- the same with the checklist box unticked, all fine except Battle.net
$global:NvidiaResult = 'OK'; $global:DiscordLate = $false; $global:Choices.ShowChecklist = $false
Start-App 'customer'; $t = & $titles
Is 'checklist unticked: failures and logins still show, the settings do not' ($script:Errors + (($t | Where-Object { $_ -like 'Step *' -or $_ -notmatch "didn't work|log in|support page|Finish" }) -join ', ')) ''
Ok '... among them Battle.net' ($t -contains "Battle.net didn't work")
Ok 'Discord was ready: its script ran once' (@($global:Trace -like 'discord script*').Count -eq 1)
$global:Choices.ShowChecklist = $true; $global:Choices.Nvidia.DriverMethod = 'Skip'; $global:NvidiaResult = 'Skipped'
Start-App 'customer'; $t = & $titles
Ok "driver left out on purpose: the step names NVIDIA's site" (@($t -like "Step 4: Install the NVIDIA driver 582.78 from nvidia.com*").Count -eq 1)
$global:DriveFails = $true; Start-App 'customer'; Ok 'the Google Drive folder cannot be read: the window is told' ($global:Trace -contains 'window: 0 FoxOS drivers, 0 unfit, 0 unknown, failed True, own 582.78'); $global:DriveFails = $false
$rtx = [pscustomobject]@{ Name = 'NVIDIA GeForce RTX 4070'; Vendor = 'NVIDIA'; PnpId = 'PCI\VEN_10DE&DEV_2786&SUBSYS_85AA1043'; DriverProvider = ''; DriverVersion = ''; HasVendorDriver = $false }; $global:Hw.Gpus = @($rtx); $own = $global:Official; $global:Official = $null
Start-App 'customer'; Ok 'a FoxOS driver that fits and is known' ($global:Trace -contains 'window: 1 FoxOS drivers, 0 unfit, 0 unknown, failed False, own ')
$global:DriverUnknown = $true; Start-App 'customer'; Ok 'one whose SHA-256 is not known is not offered' ($global:Trace -contains 'window: 0 FoxOS drivers, 0 unfit, 1 unknown, failed False, own ' -and $script:Said -match "isn't on the list of FoxOS drivers yet: 621\.35 Game Ready\.exe"); $global:DriverUnknown = $false; $global:Hw.Gpus = @($gtx); $global:Official = $own

# ---- a monitor nothing was found for: a step with its maker's page, and only then
$look = { @($global:End.Steps | Where-Object Title -like '*driver for your monitor*' | ForEach-Object { "$($_.Title) $($_.Url)" }) -join ' | ' }
Is 'monitors: nothing about them when all have their driver' (& $look) ''
$global:BareMonitors = @([pscustomobject]@{ Name = 'G27QC'; Maker = 'Gigabyte'; Url = 'https://www.gigabyte.com/Support' }); Start-App 'customer'
Is 'monitors: the page of the maker' (& $look) "If you want its color profile: look for a driver for your monitor (G27QC) on Gigabyte's website https://www.gigabyte.com/Support"
$global:Choices.ShowChecklist = $false; Start-App 'customer'; Is '... not when only what failed was asked for' (& $look) ''; $global:Choices.ShowChecklist = $true

# ---- AMD graphics: the customer installs that driver, and only then Windows knows the monitor
$global:Choices.AmdDriverPage = $true; $amd = { [string]($global:End.Steps | Where-Object Title -like '*AMD Adrenalin*').Note }
Start-App 'customer'; Ok 'AMD: start the app once more when the monitor is not known yet' ((& $amd) -match 'start FoxOS Post-Install once more')
$global:Hw.Devices = @([pscustomobject]@{ PnpId = 'DISPLAY\AUS27FD\1'; Ids = @('MONITOR\AUS27FD'); Category = 'Monitor'; State = 'Vendor'; Name = 'PG27AQDM' }); Start-App 'customer'
Ok 'AMD: ... not when it is' ((& $amd) -and (& $amd) -notmatch 'once more'); $global:Hw.Devices = @(); $global:Choices.AmdDriverPage = $false

# ---- the restart that was asked for
$global:Choices.Reboot = $true; $global:RestartNow = $true
Start-App 'customer'; Ok 'restart: asked first, then without force, and no finish window' ($global:Trace -contains 'asked: Restart, by itself True' -and $script:Forbidden -eq 'FORBIDDEN shutdown.exe /r /t 0' -and -not $global:End)
$global:RestartNow = $false; Start-App 'customer'; Ok '"Not now": the finish window comes' (-not $script:Forbidden -and $global:End)

# ---- a tweak has switched off what winget needs: asked before anything else, and "yes" only does that and restarts
$ask = 'asked: A Windows service is off, by itself False'
$global:RestartNow = $true; Start-App 'customer' -Off 'AppXSvc', 'ClipSVC'
Is 'services for apps are off, "Switch on and restart": that, a restart without force, and nothing else' ($global:Trace -join "`n") (@('Windows'' own folders', 'work folder, only when new False', $ask, 'switched on: AppXSvc ClipSVC', 'FORBIDDEN shutdown.exe /r /t 0') -join "`n")
$global:Choices.Reboot = $false; $global:RestartNow = $false; Start-App 'customer' -Off 'AppXSvc'
Is '"Go on without it": no errors' ($script:Errors + $script:Forbidden) ''
Ok '... asked once, nothing switched on, and all other steps are done' (@($global:Trace -eq $ask).Count -eq 1 -and -not ($global:Trace -like 'switched on*') -and $global:Trace -contains 'driver Realtek Audio [Drivers]' -and $global:Trace -contains 'indexing [System & Tweaks]')
Is '... the last page has the reason and the way out first' "$($global:End.Steps[0].Title): $($global:End.Steps[0].Note) $([bool]($global:End.Steps[0].Details -match 'Switch on and restart'))" "winget didn't work: it can't install anything: the Windows service AppXSvc is switched off True"
Start-App 'customer' -Off 'InstallService', 'LicenseManager', 'StorSvc', 'DoSvc'; Ok 'only the Store is off: no question' (-not ($global:Trace -like 'asked*'))
Start-App 'customer' @{ DriversOnly = $true } -Off 'AppXSvc'; Ok 'only drivers: no question either, they don''t need it' (-not ($global:Trace -like 'asked*') -and $script:Said -match 'AppXSvc is switched off')
$global:Choices.Reboot = $true
$global:RestartNow = $true; $global:StillOpen = @('Razer Synapse 4'); Start-App 'customer'
Ok 'something is still being installed: no restart, a step instead' (-not $script:Forbidden -and -not ($global:Trace -like 'asked*') -and @($global:End.Steps | Where-Object { $_.Title -eq 'Restart the PC when everything is closed' -and $_.Note -like '*Razer Synapse 4*' }).Count -eq 1)
$global:StillOpen = @(); $global:Choices.Reboot = $false

# ---- without internet: nothing that needs it, and no errors
$global:Offline = $true; $global:Choices.Nvidia.DriverMethod = 'Drive'; $global:NvidiaResult = 'Manual'; $global:BareMonitors = @([pscustomobject]@{ Name = 'G27QC'; Maker = 'Gigabyte'; Url = 'https://www.gigabyte.com/Support' })
Start-App 'customer'; Is 'offline: nobody has looked for a monitor driver, so nothing is said about it' (& $look) ''; $global:BareMonitors = @()
Is 'offline: no errors' $script:Errors ''
Ok 'offline: what needs the internet is on the list' (@($global:End.Results | Where-Object { $_.Task -in 'Clock sync', 'Microsoft Store app updates (guide step 10)' -and $_.Status -eq 'Failed' -and $_.Detail -eq 'there is no internet connection' }).Count -eq 2)
Ok 'offline: neither winget nor the Store is asked' (-not @($global:Trace | Where-Object { $_ -match '^(winget|store|clock) ' }).Count)
Ok 'offline: the window has nothing to offer for NVIDIA' ($global:Trace -contains 'window: 0 FoxOS drivers, 0 unfit, 0 unknown, failed False, own ')
$global:Offline = $false
# ---- a small second run with nothing left: an old page on the Desktop doesn't go on claiming otherwise
$few = $global:Choices | ConvertTo-Json -Depth 5 | ConvertFrom-Json
$few.Drivers = @(); $few.Apps = @('7-Zip'); $few.Browsers = @(); $few.OpenSupportPage = $false; $few.ShowChecklist = $false; $few.Nvidia.DriverMethod = 'Skip'; $few.Nvidia.ControlPanel = $false; $few.Nvidia.Profile = $false
$all = $global:Choices; $global:Choices = $few; $few.Apps = @(); Start-App 'customer'; Is 'without the only-drivers switch old shortcuts are looked after, also when no app is ticked' $global:Shortcuts 1; $few.Apps = @('7-Zip')
Start-App 'customer'; Is 'nothing left: no page is made' "steps $($global:End.Steps.Count), page '$($global:End.File)', on the Desktop $(@(Get-ChildItem -LiteralPath $global:Desktop).Count)" "steps 0, page '', on the Desktop 0"
Start-App 'customer' -OldPage; Ok 'nothing left: an old page is brought up to date' ((Get-Content -LiteralPath "$W\Desktop\FoxOS - what is left.html" -Raw) -match 'Nothing\. Have fun!')
$global:Choices = $all

# ---------------- only the drivers: with everything ticked in saved choices, nothing else happens
$global:Choices.Nvidia.DriverMethod = 'Official'; $global:Choices.Reboot = $true; $global:NvidiaResult = 'OK'
$global:Choices | ConvertTo-Json -Depth 5 | Set-Content -LiteralPath "$W\all.json" -Encoding UTF8; $global:BareMonitors = @([pscustomobject]@{ Name = 'G27QC'; Maker = 'Gigabyte'; Url = 'https://www.gigabyte.com/Support' })
Start-App 'customer' @{ SelectionFile = "$W\all.json"; DriversOnly = $true }; $global:Choices.Reboot = $false
Is 'only drivers: these steps and no others' ($script:Errors + ($global:Trace -join "`n")) (@('Windows'' own folders', 'work folder, only when new False', 'driver Realtek Audio [Drivers]', 'new devices [Drivers]', 'nvidia Official [GPU]', 'new devices (Monitor, not DISPLAY\DEFAULT_MONITOR\1) [Drivers]') -join "`n")
Is 'only drivers: old shortcuts are left alone' $global:Shortcuts 0
Ok 'only drivers: no Control Panel, profile or NVIDIA App' (-not ($global:NvidiaOptions.ControlPanel -or $global:NvidiaOptions.Profile -or $global:NvidiaOptions.App))
Ok 'only drivers: and it says so' ($script:Said -match 'Only the drivers: nothing else is installed or changed')
Ok 'only drivers: the page of a monitor''s maker is there too' ((Get-Content -LiteralPath "$W\Desktop\FoxOS - what is left (drivers).html" -Raw) -match 'G27QC'); $global:BareMonitors = @()
$page = "$W\Desktop\FoxOS - what is left.html"; $all = "$W\all.json"
Start-App 'customer' @{ SelectionFile = $all; DriversOnly = $true } -OldPage; Is 'only drivers: the list of the whole setup on the Desktop stays, this one has its own' "$(Get-Content -LiteralPath $page) | $(@(Get-ChildItem -LiteralPath "$W\Desktop" | ForEach-Object Name | Sort-Object) -join ', ')" 'last week | FoxOS - what is left (drivers).html, FoxOS - what is left.html'
$few = $global:Choices | ConvertTo-Json -Depth 5 | ConvertFrom-Json; $few | Add-Member -NotePropertyName DriversOnly -NotePropertyValue $true; $few | ConvertTo-Json -Depth 5 | Set-Content -LiteralPath "$W\only.json" -Encoding UTF8
Start-App 'customer' @{ SelectionFile = "$W\only.json" }; Ok 'only drivers: said in the saved choices themselves' (-not @($global:Trace | Where-Object { $_ -match '^(app|browser|rgb|store|indexing|time zone|shortcuts)' }).Count -and $global:Trace -contains 'driver Realtek Audio [Drivers]')
Start-App 'customer' @{ DriversOnly = $true }; Ok 'only drivers: the window opens like that' ($global:Trace -like 'window for drivers only:*')
$again = Get-Content -LiteralPath "$app\_customer.ps1" -Raw
Ok 'only drivers: said again after an update and to the start as administrator' ([regex]::Matches($again, "if \(\`$DriversOnly\) \{ \`$(argList|fwd) \+= '-DriversOnly' \}").Count -eq 2)

# ---------------- Install.ps1 for an image: all files, and a shortcut that starts the app as administrator
$image = "$W\image (1)"; [void][IO.Directory]::CreateDirectory($image)
$out = @(& powershell.exe -NoProfile -ExecutionPolicy Bypass -File "$script:AppDir\Install.ps1" -ImageRoot $image 2>&1); $code = $LASTEXITCODE
$to = "$image\Program Files\FoxOS Post-Install"
$want = @(Get-ChildItem -LiteralPath $script:AppDir -Recurse -File | ForEach-Object { $_.FullName.Substring($script:AppDir.Length + 1) } | Sort-Object); $have = @(Get-ChildItem -LiteralPath $to -Recurse -File -ErrorAction SilentlyContinue | ForEach-Object { $_.FullName.Substring($to.Length + 1) } | Sort-Object)
Is 'image: every file is there' "$code $($have -join ' ')" "0 $($want -join ' ')"
$lnk = "$image\Users\Public\Desktop\FoxOS Post-Install.lnk"; $s = (New-Object -ComObject WScript.Shell).CreateShortcut($lnk)
$final = Join-Path $(if ($env:ProgramW6432) { $env:ProgramW6432 } else { $env:ProgramFiles }) 'FoxOS Post-Install'
Ok 'image: the shortcut starts the app from Program Files, as administrator' ((Test-Path -LiteralPath $lnk) -and $s.Arguments -like "*-File `"$final\PostInstall.ps1`"" -and ([IO.File]::ReadAllBytes($lnk)[0x15] -band 0x20))
$b = [IO.File]::ReadAllBytes($lnk); $texts = [Text.Encoding]::Unicode.GetString($b) + [Text.Encoding]::ASCII.GetString($b)
Ok 'image: the shortcut says nothing about this PC (all of it: Shortcut.Tests.ps1)' (-not ([BitConverter]::ToInt32($b, 20) -band 0x8000A) -and -not $texts.Contains([Security.Principal.WindowsIdentity]::GetCurrent().User.Value))
& powershell.exe -NoProfile -ExecutionPolicy Bypass -File "$script:AppDir\Install.ps1" -ImageRoot "$W\not there" 2>&1 | Out-Null
Is 'image: a folder that does not exist is an error' $LASTEXITCODE 1

Complete-Tests
