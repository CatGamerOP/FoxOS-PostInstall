# The search in the Microsoft Update Catalog with a made-up catalog: picks the newest entry that really fits, copes with a busy or
# broken catalog, and asks as little as possible. Without the internet.
. "$PSScriptRoot\lib\TestHelpers.ps1" -Name 'catalog'
. "$PSScriptRoot\lib\FakeDevices.ps1"
$script:LogFile = $null; $script:WorkRoot = $null
$P11='Windows 11 Client, version 24H2 and later, Servicing Drivers'
$script:E=@()   # made-up entries: Id, Q (part of the ID they are found by), Ver, Date, Bytes, Ids, Arch, Prod
function Add($n,$ver,$date,$bytes,$ids,$arch='AMD64',$prod=$P11){ $script:E+=[pscustomobject]@{ Id=('{0:x8}-0000-0000-0000-000000000000' -f $n); Ver=$ver; Date=[datetime]$date; Bytes=$bytes; Ids=$ids; Arch=$arch; Prod=$prod } }
$script:Fail=@(); $script:Calls=0; $script:SearchCalls=0
function Get-WebTexts { param([string[]]$Urls,[int]$AtOnce,[int]$TimeoutSec) $o=@{}
  foreach($u in $Urls){ $script:Calls++; $f=$script:Fail|?{$u -match $_}|select -First 1; if($f){ $o[$u]=@{Text='';Error='made-up failure.'}; continue }
    if($u -match 'Search\.aspx\?q=([^&]+)(?:&p=(\d+))?'){ $script:SearchCalls++; $q=[uri]::UnescapeDataString($Matches[1]); $pg=[int]$Matches[2]
      $id=($q -split ' ')[0]; $yr=if($q -match ' (20\d\d)'){$Matches[1]}
      $hit=@($script:E|?{ $x=$_; @($x.Ids|?{$_.StartsWith($id)}).Count -and (-not $yr -or "$($x.Date.Year)" -eq $yr) }|sort Date -Descending)
      $rows=@($hit|select -Skip ($pg*25) -First 25); $i=-1
      $h=($rows|%{$i++; '<tr id="{0}_R{1}"><td></td><td>X Driver Update ({2})</td><td>{3}</td><td>Drivers (Networking)</td><td>{4}</td><td>{2}</td><td>1 KB {5}</td><td></td></tr>' -f $_.Id,$i,$_.Ver,$_.Prod,$_.Date.ToString('M/d/yyyy',[Globalization.CultureInfo]::InvariantCulture),$_.Bytes}) -join "`n"
      $o[$u]=@{Error='';Text=$(if($hit){"<span id=`"ctl00_catalogBody_searchDuration`">1 - $($rows.Count) of $($hit.Count) (page 1 of 1)</span>$h"}else{'<span id="ctl00_catalogBody_noResultText">none</span>'})} }
    elseif($u -match 'updateid=([0-9a-f\-]+)'){ $x=$script:E|?{$_.Id -eq $Matches[1]}; $o[$u]=@{Error='';Text="<div id=`"archDiv`"><span>Architecture:</span> $($x.Arch) </div><span id=`"ScopedViewHandler_driverModel`">Made-up chip</span><span id=`"ScopedViewHandler_driverProvider`">X</span><span id=`"ScopedViewHandler_versionDate`">$($x.Date.ToString('M/d/yyyy',[Globalization.CultureInfo]::InvariantCulture))</span><div id=`"driverhwIDs`">$(($x.Ids|%{"<div>$($_ -replace '&','&amp;')</div>"}) -join '')</div>"} }
    elseif($u -match 'DownloadDialog'){ $g=[regex]::Match([uri]::UnescapeDataString($u),'updateID":"([0-9a-f\-]+)').Groups[1].Value; $x=$script:E|?{$_.Id -eq $g}; $o[$u]=@{Error='';Text="downloadInformation[0].files[0].url = 'https://x/$($x.Ver)-$($x.Bytes).cab'"} } }
  return $o }
function Go($d,$build=26300){ $script:CatalogCache=$null; $script:CatalogSearches=0; $script:CatalogBusy=$null; $script:CatalogDown=''; $script:CatalogFails=0; $script:CatalogUnread=@{}; $script:Calls=0; $script:SearchCalls=0; $script:Last=Get-CatalogDriverItems -Devices $d -Build $build 6>$null; $l=$script:Last
  "$(@($l.Items|%{$_.Version}) -join '+')|up:$(@($l.UpToDate).Count) none:$(@($l.NotFound).Count) open:$(@($l.Unchecked).Count)" }
$gen='PCI\VEN_14E4&DEV_1111'; $y=(Get-Date).Year
$nic=Pci 'Ethernet Controller' '14E4' '1111' '0200' -Sub 'E0001458' -Rev '05'
# R1: the general entry of the newest package at any place in its list, an older package fits too
foreach($pos in 1..6){ $script:E=@(); foreach($n in 1..6){ Add $n '40.1.0.0' "$y-06-02" 1000 $(if($n -eq $pos){@($gen)}else{@("$gen&SUBSYS_000$($n)17AA")}) }; Add 50 '10.1.0.0' "$y-01-10" 900 @($gen); Is "newest package, fitting entry at place $pos" (Go $nic) '40.1.0.0|up:0 none:0 open:0' }
$script:E=@(); foreach($n in 1..60){ Add $n "40.$n.0.0" ([datetime]"$y-06-02").AddDays(-$n) (1000+$n) @("$gen&SUBSYS_00$($n.ToString('00'))17AA") }; Add 99 '9.9.0.0' "$y-01-02" 7 @($gen); Is 'on page 3 behind 60 others' (Go $nic) '9.9.0.0|up:0 none:0 open:0'; "   (pages asked: $script:Calls, searches: $script:SearchCalls)"
# card-specific entry that is older than a general one: the newer one
$script:E=@(); Add 1 '40.0.0.0' "$y-06-02" 1000 @($gen); Add 2 '20.0.0.0' "$($y-2)-06-02" 1001 @("$gen&SUBSYS_E0001458"); Is 'newer general over older card entry' (Go $nic) '40.0.0.0|up:0 none:0 open:0'
# ARM package first, x64 second; only ARM
$script:E=@(); foreach($n in 1..3){ Add $n '5.0.0.0' "$y-05-05" 2000 @($gen) 'ARM64' }; Add 9 '5.0.0.0' "$y-05-05" 2001 @($gen); Is 'x64 next to ARM' (Go $nic) '5.0.0.0|up:0 none:0 open:0'; Is 'took the x64 one' $script:Last.Items[0].Url 'https://x/5.0.0.0-2001.cab'
$script:E=@($script:E|select -First 3); Is 'only ARM' (Go $nic) '|up:0 none:1 open:0'
# only for a newer Windows / only for Windows 10 / last year's / old
$script:E=@(); Add 1 '5.0' "$y-05-05" 1 @($gen) 'AMD64' 'Windows 11 Client, version 26H1 and later, Servicing Drivers'; Is 'only for 26H1' (Go $nic) '|up:0 none:1 open:0'; Is 'on 26H1' (Go $nic 28000) '5.0|up:0 none:0 open:0'
$script:E=@(); Add 1 '5.0' "$($y-6)-05-05" 1 @($gen) 'AMD64' 'Windows 10, version 1903 and later, Servicing Drivers'; Is 'Windows 10 driver for a device without one' (Go $nic) '5.0|up:0 none:0 open:0'
$gnic=Pci 'NIC' '14E4' '1111' '0200' -Sub 'E0001458' -Rev '05' -Err 0 -Prov Microsoft -Ver '10.0' -Date '2006-06-21' -Inf net.inf; Is 'Windows 10 driver, device runs on Windows driver' (Go $gnic) '|up:0 none:1 open:0'
# monitors: published for Windows 10 is fine, one for this Windows goes first, and the version can be missing
$W10='Windows 10 and later drivers'; $mon={ param($Prov='Microsoft',$Ver='10.0.26100.1',$Date='2006-06-21') Dev 'Generic Monitor (PG27AQDM)' 'DISPLAY\AUS27FD\1' @('MONITOR\AUS27FD') @('*PNP09FF') -Prov $Prov -Ver $Ver -Date $Date -Inf monitor.inf }
$script:E=@(); Add 1 '1.0.0.0' "$($y-9)-05-05" 1 @('MONITOR\AUS27FD') 'AMD64' $W10; Is 'monitor: a Windows 10 driver' (Go (& $mon)) '1.0.0.0|up:0 none:0 open:0'
Add 2 '0.9.0.0' "$($y-10)-05-05" 2 @('MONITOR\AUS27FD'); Is 'monitor: one for this Windows goes first' (Go (& $mon)) '0.9.0.0|up:0 none:0 open:0'
$script:E=@(); Add 1 '' "$($y-9)-05-05" 1 @('MONITOR\AUS27FD') 'AMD64' $W10; Is 'monitor: without a version in the list' "$(Go (& $mon)) $($script:Last.Items[0].Url)" '|up:0 none:0 open:0 https://x/-1.cab'
Is '... no update for one that has its driver' (Go (& $mon 'ASUS' '1.0.0.0' "$($y-9)-05-05")) '|up:1 none:0 open:0'
# ... another model with the same ID: the catalog's names have to fit too
$realInfo=${function:Get-MonitorInfo}; function Get-MonitorInfo { param($PnpId) return [pscustomobject]@{ Name='24B1W'; Colors=$null } }; $aoc=Dev 'Generic PnP Monitor' 'DISPLAY\AOC2401\1' @('MONITOR\AOC2401') @('*PNP09FF') -Prov 'Microsoft' -Ver '10.0.26100.1' -Date '2006-06-21' -Inf monitor.inf
$look=${function:Get-WebTexts}; function Get-WebTexts { param([string[]]$Urls,[int]$AtOnce,[int]$TimeoutSec) $o=& $look -Urls $Urls; foreach($u in @($o.Keys)){ $o[$u].Text=$o[$u].Text -replace 'Made-up chip',$(if($u -match 'updateid=00000001'){'AOC 24G1WG4'}else{'AOC 24B1W1'}) }; return $o }
$script:E=@(); Add 1 '1.0.0.0' "$($y-3)-05-05" 1 @('MONITOR\AOC2401'); Is 'monitor: another model''s driver, same ID' (Go $aoc) '|up:0 none:1 open:0'
Add 2 '1.0.0.0' "$($y-5)-05-05" 2 @('MONITOR\AOC2401'); Is 'monitor: ... next to its own, which is older' "$(Go $aoc) $($script:Last.Items[0].Url)" '1.0.0.0|up:0 none:0 open:0 https://x/1.0.0.0-2.cab'
Set-Item function:Get-WebTexts $look; Set-Item function:Get-MonitorInfo $realInfo
$row={ param($Title) (ConvertFrom-CatalogSearchPage -Html "<tr id=`"00000001-0000-0000-0000-000000000000_R0`"><td></td><td>$Title</td><td>$W10</td><td>Drivers (Other Hardware)</td><td>9/28/2016</td><td>n/a</td><td>24 KB 1</td><td></td></tr>").Rows[0].Version }
foreach($t in @('Philips Electronics - LCD - Philips 242B7Q (23.8 inch Wide LCD MONITOR)',''),@('Philips Electronics - LCD - Philips 243V5Q (23.65inch Wide LCD MONITOR 243V5)',''),@('INTEL - System - 7/18/1968 12:00:00 AM - 10.1.46.5','10.1.46.5')){ Is "version in '$($t[0])'" (& $row $t[0]) $t[1] }
# maker's driver installed
$old=Pci 'NIC' '14E4' '1111' '0200' -Sub 'E0001458' -Rev '05' -Err 0 -Prov Broadcom -Ver '3.0.0.0' -Date "$($y-1)-03-03" -Inf oem1.inf -Match $gen
$script:E=@(); Add 1 '4.0.0.0' "$($y-1)-08-08" 1 @($gen); Is 'update from last year' (Go $old) '4.0.0.0|up:0 none:0 open:0'; $script:E[0].Date=[datetime]"$($y-1)-01-01"; Is 'higher number but older date' (Go $old) '|up:1 none:0 open:0'
$card=Pci 'NIC' '14E4' '1111' '0200' -Sub 'E0001458' -Rev '05' -Err 0 -Prov Broadcom -Ver '3.0.0.0' -Date "$($y-1)-03-03" -Inf oem1.inf -Match "$gen&SUBSYS_E0001458"
$script:E=@(); Add 1 '4.0.0.0' "$y-02-02" 1 @("$gen&SUBSYS_E0001458"); Is 'update for the exact card' (Go $card) '4.0.0.0|up:0 none:0 open:0'
$script:MatchIds[$old.PnpId]=$gen   # (same made-up path as $card)
# R2: details pages fail -> couldn't be checked, not "up to date" / "no driver"
$script:E=@(); Add 1 '4.0.0.0' "$y-02-02" 1 @($gen); $script:Fail=@('updateid='); Is 'details fail, no driver' (Go $nic) '|up:0 none:0 open:1'; Is 'details fail, maker driver' (Go $old) '|up:0 none:0 open:1'; Is 'reason' $script:Last.Why "not all of its entries could be read"
# only the newest entry can't be read: tried twice, then the next one
Add 2 '3.5.0.0' "$y-01-01" 2 @($gen); $script:Fail=@('updateid=00000001'); Is 'newest entry unreadable' (Go $nic) '3.5.0.0|up:0 none:0 open:0'
# R3: no download link
$script:Fail=@('DownloadDialog'); Is 'no link' (Go $nic) '|up:0 none:0 open:1'; $script:Fail=@()
# blocked server: gives up at once
$many=@(1..30|%{ Pci "Dev $_" '14E4' ('{0:X4}' -f (4096+$_)) '0200' -Sub 'E0001458' }) + @(1..30|%{ Dev "U$_" "USB\VID_1234&PID_$('{0:X4}' -f $_)\1" @("USB\VID_1234&PID_$('{0:X4}' -f $_)") -Err 28 }); $script:Fail=@('.'); Is 'blocked: 60 devices open' (Go $many) '|up:0 none:0 open:60'; Is 'blocked: few tries' ($script:Calls -le 12) $true; $script:Fail=@()
# search limit
$script:E=@(); [void](Go $many); Is 'never more than 60 searches' ($script:SearchCalls -le 60) $true; Is 'limit named' ($script:Last.Why -match '60 searches') $true
# second review: many newer entries for other makers' cards
$script:E=@(); foreach($n in 1..70){ Add $n "40.$n.0.0" ([datetime]"$y-06-02").AddDays(-$n) (1000+$n) @("$gen&SUBSYS_0$($n.ToString('000'))17AA") }; Add 999 '9.9.0.0' "$y-01-02" 7 @($gen); Is '70 newer ones for other cards' (Go $nic) '9.9.0.0|up:0 none:0 open:0'
$script:E=@(); foreach($n in 1..70){ Add $n '40.1.0.0' "$y-06-02" 1000 @("$gen&SUBSYS_0$($n.ToString('000'))17AA") }; Add 999 '9.9.0.0' "$y-01-02" 7 @($gen); Is 'newest package listed 70 times for other cards' (Go $nic) '9.9.0.0|up:0 none:0 open:0'
# one entry stays broken: a second run within 12 hours still works
$n2=Pci 'Other NIC' '14E4' '2222' '0200' -Sub 'E0001458'; $script:E=@(); Add 1 '4.0.0.0' "$y-02-02" 1 @($gen); Add 2 '3.5.0.0' "$y-01-01" 2 @($gen); Add 3 '7.0.0.0' "$y-03-03" 3 @('PCI\VEN_14E4&DEV_2222'); $script:Fail=@('updateid=00000001')
Is 'broken entry, run 1' (Go @($nic,$n2)) '7.0.0.0+3.5.0.0|up:0 none:0 open:0'; $keep=$script:CatalogCache
$script:CatalogSearches=0; $script:CatalogDown=''; $script:CatalogFails=0; $script:CatalogUnread=@{}; $script:CatalogCache=$keep; $l=Get-CatalogDriverItems -Devices @($nic,$n2) -Build 26300 6>$null; Is 'broken entry, run 2' ((@($l.Items|% Version) -join '+')+" open:$(@($l.Unchecked).Count)") '7.0.0.0+3.5.0.0 open:0'; $script:Fail=@()
# gadgets of board makers
foreach($v in '046D','0B05'){ $m=[pscustomobject]@{PnpId="USB\VID_$v&PID_1234&MI_00\x";State='Vendor';Category='Other';DriverVersion='1.0';DriverDate=[datetime]'2020-01-01';DriverProvider='ASUS';ErrorCode=0}; Is "mouse VID_$v" (Get-DriverOffer ([pscustomobject]@{Device=$m;Item=[pscustomobject]@{Category='Other';Source='catalog';Date=[datetime]'2026-01-01'};Exact=$true;Ver='2.0'})).Tick $false }
$m.Category='Audio'; Is 'board USB sound' (Get-DriverOffer ([pscustomobject]@{Device=$m;Item=[pscustomobject]@{Category='Audio';Source='catalog';Date=[datetime]'2026-01-01'};Exact=$true;Ver='2.0'})).Tick $true

# The catalog asks for a break, then the PC's clock jumps, because the app sets the time zone before it installs the drivers:
# it still waits for what is left of the 200 seconds, not for hours and not for nothing.
$look=${function:Get-WebTexts}; $script:Slept=@()
function Start-Sleep { param([double]$Seconds,[int]$Milliseconds) if($Seconds){ $script:Slept+=$Seconds } }
function Get-Date { param([string]$Format) $d=(Microsoft.PowerShell.Utility\Get-Date).AddHours($script:Jump); if($Format){ $d.ToString($Format) } else { $d } }
function Invoke-DeviceScan {}; function Get-DeviceInventory { param($Pnp) return $nic }; function Select-MatchingDrivers { param($Items,$Hw) }; function Install-DriverItem { throw 'nothing may be installed in a test' }
foreach($j in 12,-2,0){ $script:Jump=0; $script:Slept=@()
  function Get-WebTexts { param([string[]]$Urls,[int]$AtOnce,[int]$TimeoutSec) $o=@{}; foreach($u in $Urls){ $o[$u]=@{Error='';Text='<div id="ctl00_catalogBody_searchThrottled" class="x"><span>Too many</span></div>'} }; return $o }
  [void](Go $nic); Is "busy catalog noticed" ([bool]$script:CatalogBusy) $true
  $script:Jump=$j; Set-Item function:Get-WebTexts $look; $script:E=@()
  Install-NewDeviceDrivers -Hw ([pscustomobject]@{OsBuild='26300.1';Devices=@()}) -Known @() -Monitors ([pscustomobject]@{ListUrl='x'}) 6>$null
  Ok "clock jumps by $j hours: waits $($script:Slept -join ', ') s" ($script:Slept.Count -eq 1 -and $script:Slept[0] -ge 190 -and $script:Slept[0] -le 200) }

Complete-Tests
