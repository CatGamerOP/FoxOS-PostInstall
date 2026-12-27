# What is left at the end: steps for failures, the report for support, and the page on the Desktop.
. "$PSScriptRoot\lib\TestHelpers.ps1" -Name 'report'
$hw = [pscustomobject]@{ BoardManufacturer = 'ASUSTeK COMPUTER INC.'; BoardProduct = 'ROG STRIX B650E-F'; BiosVersion = '3067'; CpuName = 'AMD Ryzen 7 7800X3D'; RamGB = 32; OsBuild = '26300.1'; Gpus = @([pscustomobject]@{ Name = 'NVIDIA GeForce GTX 1080'; Vendor = 'NVIDIA'; HasVendorDriver = $true; DriverVersion = '32.0.15.8278' }) }
Add-Result -Task 'Steam' -Status OK 6>$null
Add-Result -Task 'Battle.net' -Status Failed -Detail 'the download server refused' -Url 'https://download.battle.net/' 6>$null
Add-Result -Task 'Driver: Intel Wi-Fi driver 23.1' -Status Failed -Detail 'stopped in C:\Users\Max Mustermann\AppData\x.cab <b>&' 6>$null
Add-Result -Task 'Razer Synapse 4' -Status Manual -Detail 'its installer is open' 6>$null; Add-ManualStep -Title 'Finish installing Razer Synapse 4' -Url 'https://www.razer.com/'
Add-Result -Task 'Chrome tweak: x.bat' -Status Manual -Detail 'it is still running' 6>$null
$steps = @(Get-ResultSteps -Results $script:Results -ManualSteps $script:Manual -SupportUrl 'https://www.asus.com/support/' -HelpUrl 'https://discord.gg/x')

Is 'a step for each failure, none twice' (@($steps | ForEach-Object Title) -join ' | ') "Battle.net didn't work | Driver: Intel Wi-Fi driver 23.1 didn't work | Chrome tweak: x.bat: it is still running"
Is 'where to get it by hand' (@($steps | ForEach-Object Url) -join ' ') 'https://download.battle.net/ https://www.asus.com/support/'
Ok 'says what to do' ($steps[0].Details -match 'tick "Battle\.net" once more' -and $steps[0].Details -match '2\. If it doesn.t work again, get it by hand' -and $steps[0].Details -match '3\. .*https://discord\.gg/x')

$env:USERPROFILE = 'C:\Users\Eva Beispiel'
foreach ($c in @('in C:\Users\Max Mustermann\AppData\x', 'in C:\Users\...\AppData\x'), @('"C:\Users\max\a b"', '"C:\Users\...\a b"'), @('C:\Users\Eva Beispiel\Desktop', '%USERPROFILE%\Desktop'), @('see C:\Users\max', 'see C:\Users\...'), @('D:\Games', 'D:\Games')) { Is "no names: $($c[0])" (Hide-UserName $c[0]) $c[1] }
$rep = Get-SupportReport -Hw $hw -Results $script:Results -Version '1.4.0' -Elapsed ([timespan]::FromMinutes(8.3)) -LogFile $script:LogFile
Ok 'the report names version, PC and driver' ($rep -match '1\.4\.0' -and $rep -match 'ROG STRIX B650E-F' -and $rep -match 'GTX 1080, driver 582\.78' -and $rep -match 'took 9 min')
Ok 'and what failed' ($rep -match '- Battle\.net: the download server refused' -and $rep -match '1 steps OK')
Ok 'but nobody' ($rep -notmatch 'Mustermann')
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
$p = Save-StepsPage -Html $html -Folder $script:Tmp
Ok 'saved as UTF-8' ((Split-Path $p -Leaf) -eq 'FoxOS - what is left.html' -and ([IO.File]::ReadAllText($p, [Text.Encoding]::UTF8)) -eq $html)

Complete-Tests
