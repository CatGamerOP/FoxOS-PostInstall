# What is left at the end: steps for failures, the report for support, and the page on the Desktop.
. "$PSScriptRoot\lib\TestHelpers.ps1" -Name 'report'
$hw = [pscustomobject]@{ BoardManufacturer = 'ASUSTeK COMPUTER INC.'; BoardProduct = 'ROG STRIX B650E-F'; BiosVersion = '3067'; CpuName = 'AMD Ryzen 7 7800X3D'; RamGB = 32; OsBuild = '26300.1'; Gpus = @([pscustomobject]@{ Name = 'NVIDIA GeForce GTX 1080'; Vendor = 'NVIDIA'; HasVendorDriver = $true; DriverVersion = '32.0.15.8278' }) }
Add-Result -Task 'Steam' -Status OK 6>$null
Add-Result -Task 'Battle.net' -Status Failed -Detail 'the download server refused' -Url 'https://download.battle.net/' 6>$null
Add-Result -Task 'Driver: Intel Wi-Fi driver 23.1' -Status Failed -Detail 'stopped in C:\Users\Max Mustermann\AppData\x.cab <b>&' 6>$null
Add-Result -Task 'Razer Synapse 4' -Status Manual -Detail 'its installer is open' 6>$null; Add-ManualStep -Title 'Finish installing Razer Synapse 4' -Task 'Razer Synapse 4' -Url 'https://www.razer.com/'
Add-Result -Task 'Chrome tweak: x.bat' -Status Manual -Detail 'it is still running' 6>$null
$script:Results[1].Tab = 'Apps'; $script:Results[2].Tab = 'Drivers'
$steps = @(Get-ResultSteps -Results $script:Results -ManualSteps $script:Manual -SupportUrl 'https://www.asus.com/support/' -HelpUrl 'https://discord.gg/x')

Is 'a step for each failure, none twice' (@($steps | ForEach-Object Title) -join ' | ') "Battle.net didn't work | Driver: Intel Wi-Fi driver 23.1 didn't work | Chrome tweak: x.bat: it is still running"
Is 'where to get it by hand' (@($steps | ForEach-Object Url) -join ' ') 'https://download.battle.net/ https://www.asus.com/support/'
Ok 'says what to do' ($steps[0].Details -match '1\. Open FoxOS Post-Install again, tick "Battle\.net" once more on the Apps tab' -and $steps[0].Details -match '2\. If it doesn.t work again, get it by hand' -and $steps[0].Details -match '3\. .*https://discord\.gg/x')
Ok 'for a driver too' ($steps[1].Details -match 'tick the driver once more on the Drivers tab')
Ok 'nobody is told that the other boxes start unticked' (-not ($steps | Where-Object { $_.Details -match 'can stay unticked' }))
# One failure, with a name like something else in the list, or without a box in the window.
function Step { param([string]$Task, [string]$Detail = 'x', [string]$Tab = 'Apps', $Manual = @()) return @(Get-ResultSteps -Results @([pscustomobject]@{ Task = $Task; Status = 'Failed'; Detail = $Detail; Url = ''; Tab = $Tab }) -ManualSteps $Manual -SupportUrl 'https://support' -HelpUrl 'https://help') }
$me = [pscustomobject]@{ Title = 'Install the Intel Management Engine driver from intel.com'; Task = '' }
Is 'a failed Intel driver next to the step for another Intel driver' (Step 'Driver: Intel(R) Thunderbolt Driver V1.41' -Tab 'Drivers' -Manual @($me)).Title "Driver: Intel(R) Thunderbolt Driver V1.41 didn't work"
Is 'a failed Discord next to a step for "lightweight Discord"' (Step 'Discord' -Manual @([pscustomobject]@{ Title = 'Finish installing Vesktop (lightweight Discord)'; Task = 'Vesktop (lightweight Discord)' })).Title "Discord didn't work"
Is 'a step that names the task takes its place' (Step 'Driver: X 1.0' -Tab 'Drivers' -Manual @([pscustomobject]@{ Title = 'Pick the driver by hand: X'; Task = 'Driver: X 1.0' })).Count 0
Ok 'winget has no box: App Installer from the Store' ((Step 'winget' -Tab '').Details -match '1\. Open the Microsoft Store, search for "App Installer"')
Ok 'time zone: choose, not tick' ((Step 'Time zone' -Tab 'System & Tweaks').Details -match 'choose it once more on the System & Tweaks tab')
Ok 'browser script: tick the browser' ((Step 'Google Chrome tweak: x.reg' -Tab 'Browser').Details -match 'tick the browser once more on the Browser tab')
$no = (Step 'Driver: Y' "the package's .inf files don't list Y (PCI\VEN_1) - not installed" -Tab 'Drivers').Details
Ok "a driver that doesn't fit: no advice to try again" ($no -match "Trying again won't help" -and $no -match '2\. Look for one here: https://support' -and $no -notmatch 'once more')

# Twenty apps that fail for one reason must not push everything else out of the report (2000 characters is all Discord takes).
$many = @(1..20 | ForEach-Object { [pscustomobject]@{ Task = "Application number $_"; Status = 'Failed'; Detail = "winget can't install it: " + 'a long reason ' * 6; Url = ''; Tab = 'Apps' } }) + @([pscustomobject]@{ Task = 'Driver: Z'; Status = 'Failed'; Detail = 'another reason'; Url = ''; Tab = 'Drivers' })
$r = Get-SupportReport -Hw $hw -Results $many -Version '1.0' -Elapsed ([timespan]::FromMinutes(3))
Ok 'the report names every app, the reason once, and still the rest' ($r -match 'Application number 1, Application number 2, .*Application number 20: winget can' -and [regex]::Matches($r, "winget can't install it").Count -eq 1 -and $r -match '- Driver: Z: another reason' -and $r -notmatch 'more in the log')

$env:USERPROFILE = 'C:\Users\Eva Beispiel'
foreach ($c in @('in C:\Users\Max Mustermann\AppData\x', 'in C:\Users\...\AppData\x'), @('"C:\Users\max\a b"', '"C:\Users\...\a b"'), @('C:\Users\Eva Beispiel\Desktop', '%USERPROFILE%\Desktop'), @('see C:\Users\max', 'see C:\Users\...'), @('D:\Games', 'D:\Games'), @("path 'C:\Users\Max Mustermann' is denied", "path 'C:\Users\...' is denied")) { Is "no names: $($c[0])" (Hide-UserName $c[0]) $c[1] }
$rep = Get-SupportReport -Hw $hw -Results $script:Results -Version '1.4.0' -Elapsed ([timespan]::FromMinutes(8.3)) -LogFile $script:LogFile
Ok 'the report names version, PC and driver' ($rep -match '1\.4\.0' -and $rep -match 'ROG STRIX B650E-F' -and $rep -match 'GTX 1080, driver 582\.78' -and $rep -match 'took 9 min')
Ok 'and what failed' ($rep -match '- Battle\.net: the download server refused' -and $rep -match '1 steps OK')
Ok 'but nobody' ($rep -notmatch 'Mustermann')
# Warnings from the log: what explains a failure stays in, repeated results and devices that have got their driver since don't.
$log = Join-Path $script:Tmp 'a.log'
Set-Content -LiteralPath $log -Encoding UTF8 -Value @('[10:00:00] [!] 1 device(s) without a working driver:', '[10:00:00] [!]   [Software] Generic software component - SWC\X', '[10:00:01] [!] amd.com chipset lookup failed: timeout', '[10:00:02] ==> Waiting for your choices in the setup window...',
    '[10:05:00] [x] winget install failed: no license file', '[10:05:01] [x] winget - Failed (App installs will fail)', "[10:06:00] [!] Discord hasn't started yet", '[10:07:00] [!] 1 device(s) without a working driver:', '[10:07:00] [!]   Other thing [Other] PCI\Y - no driver found', '[10:08:00] [x] Failed   winget - App installs will fail')
$few = @([pscustomobject]@{ Task = 'winget'; Status = 'Failed'; Detail = 'App installs will fail'; Url = ''; Tab = '' }, [pscustomobject]@{ Task = 'Discord'; Status = 'OK'; Detail = ''; Url = ''; Tab = 'Apps' })
$w = @((Get-SupportReport -Hw $hw -Results $few -Version '1' -Elapsed ([timespan]::FromMinutes(1)) -LogFile $log) -split "`r`n"); $w = $w[([array]::IndexOf($w, 'Warnings:') + 1)..($w.Count - 1)]
Is 'warnings in the report' ($w -join "`n") "- amd.com chipset lookup failed: timeout`n- winget install failed: no license file`n- Discord hasn't started yet`n- 1 device(s) without a working driver:`n- Other thing [Other] PCI\Y - no driver found"
foreach ($n in 1..80) { Add-Result -Task "App number $n" -Status Failed -Detail 'something quite long went wrong here' 6>$null }
Ok 'fits into one Discord message' ((Get-SupportReport -Hw $hw -Results $script:Results -Version '1.4.0' -Elapsed ([timespan]::FromMinutes(1))).Length -le 1900)

$html = ConvertTo-StepsPage -Steps ($steps + $script:Manual.ToArray()) -Results $script:Results -Report $rep -Version '1.4.0' -HelpUrl 'https://discord.gg/x' -LogFile 'C:\x.log'
Ok 'text from outside is escaped' ($html -notmatch '<b>&' -and $html -match '&lt;b&gt;&amp;')
Ok 'every step can be ticked off' ([regex]::Matches($html, 'data-step="').Count -eq 4)
Ok 'links only to websites and settings' (-not ([regex]::Matches($html, 'href="([^"]+)"') | Where-Object { $_.Groups[1].Value -notmatch '^(https://|ms-)' }))
$shell = ConvertTo-StepsPage -Steps @([pscustomobject]@{ Title = 'Device Manager'; Url = 'devmgmt.msc'; Note = ''; Details = '' }) -Results $script:Results
Ok 'what a browser cannot open is explained' ($shell -match 'Win \+ R and paste <code>devmgmt\.msc</code>')
foreach ($tag in 'ul', 'li', 'details', 'pre', 'div', 'label', 'main') { Is "<$tag> is closed" ([regex]::Matches($html, "<$tag[ >]").Count) ([regex]::Matches($html, "</$tag>").Count) }
Ok 'nothing left: says so' ((ConvertTo-StepsPage -Steps @() -Results @()) -match 'Nothing\. Have fun!')
# Ticks: a step about a result of this run must not come ticked from last week's page, the guide's steps keep theirs.
$two = foreach ($i in 1, 2) { if ($i -eq 2) { Start-Sleep -Seconds 1 }; $h = ConvertTo-StepsPage -Steps @([pscustomobject]@{ Title = "Battle.net didn't work"; Task = 'Battle.net' }, [pscustomobject]@{ Title = 'Step 12: Discord settings' }) -Results @(); , @([regex]::Matches($h, 'data-step="([^"]+)"') | ForEach-Object { $_.Groups[1].Value }) }
Ok 'a failure of this run starts unticked' ($two[0][0] -ne $two[1][0] -and $two[0][0] -like 'Battle.net*'); Is 'a step of the guide keeps its tick' $two[0][1] $two[1][1]
$old = Join-Path $script:Tmp 'old'; [void][IO.Directory]::CreateDirectory($old); function Get-ConsoleUserDesktop { return $old }; $env:PUBLIC = "$old\nobody"
Is "... this PC's own Desktop is out of reach here" ([Environment]::GetFolderPath('Desktop')) ''   # (USERPROFILE is made up)
Is 'nothing left, no page: none is made' (Save-StepsPage -Html $html -OnlyUpdate) ''
Set-Content -LiteralPath (Join-Path $old $script:StepsFileName) -Value 'old'; Is 'nothing left, but an old page: it is brought up to date' (Get-Content -LiteralPath (Save-StepsPage -Html 'new' -OnlyUpdate) -Raw) 'new'
# winget failed for Firefox, then its own installer worked: that is no warning any more
Clear-Results; Set-Content -LiteralPath $log -Encoding UTF8 -Value @('[10:00:00] ==> Waiting for your choices in the setup window...', '[10:05:00] [x] Firefox - Failed (winget said no)', '[10:06:00] [+] Firefox - OK (installer finished)', '[10:07:00] [!] something else')
Add-Result -Task 'Firefox' -Status Failed 6>$null; Clear-TaskResult -Task 'Firefox'; Add-Result -Task 'Firefox' -Status OK 6>$null
$rep = Get-SupportReport -Hw $hw -Results $script:Results -Version '1' -Elapsed ([timespan]::FromMinutes(1)) -LogFile $log
Ok 'a first try that failed is not in the report' ($rep -notmatch 'winget said no' -and $rep -match '- something else')
$p = Save-StepsPage -Html $html -Folder $script:Tmp
Ok 'saved as UTF-8' ((Split-Path $p -Leaf) -eq 'FoxOS - what is left.html' -and ([IO.File]::ReadAllText($p, [Text.Encoding]::UTF8)) -eq $html)

Complete-Tests
