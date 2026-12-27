# Which driver is newer, which devices are looked up, what is offered and ticked. With made-up devices, without the internet.
. "$PSScriptRoot\lib\TestHelpers.ps1" -Name 'drivers'
. "$PSScriptRoot\lib\FakeDevices.ps1"
$script:LogFile = $null
# ---------------- what kind of device: its IDs and what Windows takes it for count, its name only when these leave it open
foreach ($c in @('WLAN', 'Network Controller', '', 'PCI\VEN_8086&DEV_7AF0&CC_0280'), @('WLAN', 'Intel(R) Wi-Fi 7 BE200 320MHz', 'Net', 'PCI\VEN_8086&DEV_272B&CC_0280'), @('WLAN', '802.11ac NIC', '', 'USB\VID_0BDA&PID_8812'), @('WLAN', 'Realtek 8812BU Wireless LAN 802.11ac USB NIC', 'Net', 'USB\VID_0BDA&PID_B812'), @('WLAN', 'Wireless Network Adapter', '', 'USB\VID_2357&PID_012D'),
    @('LAN', 'Ethernet Controller', '', 'PCI\VEN_10EC&DEV_8125&CC_0200'), @('Bluetooth', 'Intel(R) Wireless Bluetooth(R)', 'Bluetooth', 'USB\VID_8087&PID_0036'), @('Audio', 'Realtek USB Audio', 'MEDIA', 'USB\VID_0B05&PID_1B9B&MI_00'), @('HID', 'Intel(R) HID Event Filter', 'HIDClass', 'ACPI\INTC1078'), @('SerialIO', 'Intel(R) Serial IO I2C Host Controller', '', 'ACPI\INTC10D9'),
    @('Other', 'Wireless Mouse', 'Mouse', 'HID\VID_046D&PID_1234'), @('Other', 'Razer DeathAdder V3 Pro Wireless', 'HIDClass', 'USB\VID_1532&PID_00B7&MI_00'), @('Other', 'HyperX Cloud II Wireless', '', 'USB\VID_03F0&PID_018B&MI_03'), @('Other', 'Xbox Wireless Controller', 'XboxComposite', 'USB\VID_045E&PID_0B12'), @('Other', 'Wireless Receiver', '', 'USB\VID_1532&PID_007E'),
    @('Other', 'Bluetooth Mouse', 'Mouse', 'HID\{00001812-0000-1000-8000-00805F9B34FB}_DEV_VID&02046D_PID&B034'), @('Other', 'Wireless LAN Keyboard', 'Keyboard', 'HID\VID_1234&PID_5678'), @('Chipset', 'AMD Wireless Button Driver', 'HIDClass', 'ACPI\AMDI0051'), @('Software', 'Realtek Wireless Effects', '', 'SWC\VEN_10EC&AID_0001'),
    # Windows can start from any of these.
    @('Storage', 'RAID Controller', '', 'PCI\VEN_8086&DEV_467F&CC_0104'), @('Storage', 'Standard NVM Express Controller', 'SCSIAdapter', 'PCI\VEN_144D&DEV_A80A&CC_0108'), @('Storage', 'Intel(R) ICH10 Family 4 port Serial ATA Storage Controller', 'hdc', 'PCI\VEN_8086&DEV_3A20&CC_0101'), @('Storage', 'SAS Controller', '', 'PCI\VEN_1000&DEV_0097&CC_0107'),
    @('Storage', 'Intel RST VMD Managed Controller 09AB', 'SCSIAdapter', 'PCI\VEN_8086&DEV_09AB&CC_0880'), @('Storage', 'AMD-RAID Bottom Device', 'SCSIAdapter', 'PCI\VEN_1022&DEV_43BD'), @('Storage', 'Mass storage', '', 'PCI\VEN_1B21&DEV_1064&CC_0180'), @('SerialIO', 'Intel(R) Serial IO SPI Host Controller', 'System', 'PCI\VEN_8086&DEV_7A2A&CC_0C80')) {
    Is "$($c[1])" (Get-DeviceDriverCategory -Name $c[1] -Class $c[2] -Ids @($c[3])) $c[0]
}

# ---------------- Realtek Ethernet: release number only
foreach($c in @(
 @('1125.31.603.2026','1125.31.20.603',$false,'same June 3 build, Windows Update number'), @('1125.31.50.603','1125.31.20.603',$false,'same build with power saving'),
 @('1125.33.50.909','1125.31.20.603',$false,'newer, but with power saving'), @('1125.34.20.1201','1125.31.20.603',$true,'newer without power saving'), @('1125.34.20','1125.31.20.603',$true,'three numbers'),
 @('1126.31.603.2026','1126.30.508.2026',$true,'next release'), @('1126.31.50.603','1126.31.603.2026',$false,'same release'), @('10.80.407.2026','1125.21.903.2024',$false,'other line'), @('10.80.407.2026','10.74.1128.2024',$true,'NDIS newer'), @('10.74.1128.2024','10.80.407.2026',$false,'NDIS older'))){
 Is "Realtek $($c[3])" (Test-NewerRealtekLan -Version $c[0] -Installed $c[1]) $c[2] }
function D($cat,$ver,$date,$pnp='PCI\VEN_8086&DEV_1',$state='Vendor',$prov='X'){ [pscustomobject]@{ Category=$cat; DriverVersion=$ver; DriverDate=$(if($date){[datetime]$date}); PnpId=$pnp; State=$state; DriverProvider=$prov; Ids=@('PCI\VEN_8086&DEV_1'); Name='dev'; Vendor=''; ErrorCode=0; InfName='oem1.inf' } }
foreach($c in @(
 @('26.40.3.69','2026-08-23',(D WLAN '26.30.3.61' '2026-03-16'),$true,'MediaTek same line'), @('5.7.0.6342','2026-08-14',(D WLAN '26.30.3.61' '2026-03-16'),$false,'MediaTek other line'),
 @('1.0.4.55794','2026-10-15',(D Software '10.0.26100.6710' '2026-03-31'),$true,'Voice Clarity by date'), @('10.0.26100.6710','2026-03-30',(D Software '1.0.4.55794' '2026-10-16'),$false,'Voice Clarity back'),
 @('1.48.2026.223','2026-04-19',(D Software '1.48.2026.223' '2026-04-19'),$false,'same version'), @('1.2.0.133','2026-09-08',(D Chipset '1.2.0.134' '2026-11-05'),$false,'AMD I2C older'),
 @('2.0','2020-01-01',(D USB '1.0' '2024-01-01'),$false,'higher number, older date'), @('2.0','2024-01-01',(D USB '1.0' '2024-01-02'),$true,'a day off counts as equal'), @('2.0',$null,(D USB '1.0' '2024-01-02'),$true,'no date known'), @('2.0','2024-01-01',(D USB '' $null),$false,'nothing installed'))){
 Is "newer: $($c[4])" (Test-NewerDriver -Version $c[0] -Date $c[1] -Device $c[2]) $c[3] }
Is 'line 5 vs 26' (Test-SameDriverLine '5.7' '26.40') $false; Is 'line 10 vs 1125' (Test-SameDriverLine '10.80' '1125.1') $false; Is 'line 23 vs 24' (Test-SameDriverLine '23.1' '24.9') $true; Is 'line 0' (Test-SameDriverLine '0.1' '24.9') $true

# ---------------- Windows versions
$p11='Windows 11 Client, version 24H2 and later, Servicing Drivers'
foreach($c in @(@($p11,26300,2),@($p11,26100,2),@($p11,22631,0),@('Windows 11 Client, version 26H1 and later, Servicing Drivers',26300,0),@('Windows 11 Client, version 26H1 and later, x',28000,2),@('Windows - Client, version 21H2 and later, Servicing Drivers',22631,2),@('Windows 10, Vibranium and later, Servicing Drivers',26300,1),@('Windows 10, Vibranium and later, Servicing Drivers',19045,2),@($p11,19045,0),@('Windows - Server, version 21H2 and later, Servicing Drivers',26300,0),@('Windows 11 Client S, version 25H2 and later, x',26300,2),@('Windows 7',26300,1),@('Windows 11 Client, version 27H2 and later, x',26300,0))){ Is "fit '$($c[0].Substring(0,[math]::Min(46,$c[0].Length)))' on $($c[1])" (Get-CatalogFit -Products $c[0] -Build $c[1]) $c[2] }
Is 'names 26300' ((Get-CatalogWindowsNames 26300) -join ' ') '26H2 25H2 24H2 23H2 22H2 21H2'; Is 'names 26100' ((Get-CatalogWindowsNames 26100)[0]) '24H2'

# ---------------- pages
$b=ConvertFrom-CatalogSearchPage -Html '<div id="ctl00_catalogBody_searchThrottled" class="x"><span>Too many</span></div>'; Is 'busy' $b.Busy $true
$n=ConvertFrom-CatalogSearchPage -Html '<span id="ctl00_catalogBody_noResultText">We did not find any results for </span>'; Is 'none' "$($n.Busy) $($n.Total) $(@($n.Rows).Count)" 'False 0 0'
$e=''; try { ConvertFrom-CatalogSearchPage -Html '<html>proxy login</html>' } catch { $e=$_.Exception.Message }; Is 'strange page' $e 'unexpected answer from the catalog'
$o=ConvertFrom-CatalogSearchPage -Html '<tr id="11111111-2222-3333-4444-555555555555_R0"><td>x</td><td>INTEL - System - 7/18/1968 12:00:00 AM - 10.1.46.5</td><td>Windows 10</td><td>Drivers (Other Hardware)</td><td>7/18/1968</td><td>n/a</td><td>12 KB 12345</td><td></td></tr>'; Is 'old title' "$($o.Rows[0].Version) $($o.Rows[0].Date) $($o.Rows[0].Size) $($o.Rows[0].Bytes)" '10.1.46.5 1968-07-18 12 KB 12345'

# ---------------- offers
function Offer($dev,$cat,$ver,$date=$null,$src='catalog',$exact=$true){ $o=Get-DriverOffer ([pscustomobject]@{ Item=[pscustomobject]@{Category=$cat;Source=$src;Date=$date}; Device=$dev; Exact=$exact; Ver=$ver }); if($o){ "$($o.Tick) $($o.Text)" } else { 'none' } }
Is 'missing' (Offer (D ME '' $null -state Missing) ME '1.0') 'True no driver'; Is 'missing graphics' (Offer (D Graphics '' $null -state Missing) Graphics '1.0') 'False no driver'
Is 'broken, same driver' (Offer (D Bluetooth '1.0' '2024-01-01' -state Missing) Bluetooth '1.0' '2024-01-01') 'none'; Is 'broken, newer driver' (Offer (D Bluetooth '1.0' '2024-01-01' -state Missing) Bluetooth '1.1' '2024-05-01') "True doesn't work with 1.0"
Is 'broken, Windows driver' (Offer (D Bluetooth '10.0.1' '2006-06-21' -state Missing -prov Microsoft) Bluetooth '1.1' '2024-05-01') 'True no driver'
Is 'generic LAN' (Offer (D LAN '10.0' '2006-06-21' -state Generic) LAN '1.1') "True Windows' generic driver"; Is 'generic audio' (Offer (D Audio '10.0' '2006-06-21' -state Generic) Audio '1.1') "False Windows' generic driver"; Is 'generic storage' (Offer (D Storage '10.0' '2006-06-21' -state Generic) Storage '1.1') 'none'; Is 'generic chipset' (Offer (D Chipset '10.0' '2006-06-21' -state Generic) Chipset '1.1') 'none'
Is 'Windows component, newer' (Offer (D Software '10.0.26100.6710' '2026-03-31' -state Generic) Software '1.0.4.55794' ([datetime]'2026-10-16')) 'True update 10.0.26100.6710 (2026-03-31) -> 1.0.4.55794 (2026-10-16)'; Is 'Windows component, older' (Offer (D Software '1.0.4.55794' '2026-10-16' -state Generic) Software '1.0.4.7057' ([datetime]'2026-06-16')) 'none'
Is 'mouse with maker driver' (Offer (D Other '1.0' '2024-01-01' -pnp 'USB\VID_1532&PID_1') Other '2.0' '2025-01-01') 'False update 1.0 -> 2.0'; Is 'PCI card with maker driver' (Offer (D Other '1.0' '2024-01-01') Other '2.0' '2025-01-01') 'True update 1.0 -> 2.0'
Is 'chip maker match never over a driver' (Offer (D Audio '1.0' '2024-01-01') Audio '2.0' $null 'asus.com' $false) 'none'; Is 'site package: its date is not the driver date' (Offer (D Audio '1.0' '2024-01-01') Audio '2.0' ([datetime]'2020-01-01') 'asus.com') 'True update 1.0 -> 2.0'

# ---------------- which devices are looked up
function T($d){ Test-CatalogDevice $d }
Is 'NVIDIA card' (T (Pci 'RTX' '10DE' '2F04' '0300' -Err 0 -Prov NVIDIA -Ver 1)) $false; Is 'NVIDIA sound' (T (Dev 'HD Audio' 'HDAUDIO\X' @('HDAUDIO\FUNC_01&VEN_10DE&DEV_00A4&SUBSYS_104388BF') -Prov Microsoft)) $false
Is 'missing SMBus' (T (Pci 'SM Bus Controller' '8086' '7A23' '0C05')) $true; Is 'SMBus on Windows driver' (T (Pci 'SMBus' '8086' '7A23' '0C05' -Err 0 -Prov Microsoft -Ver 10)) $false; Is 'NVMe' (T (Pci 'NVMe' '144D' 'A80A' '0108' -Err 0 -Prov Microsoft -Ver 10)) $false
Is 'keyboard' (T (Dev 'HID Keyboard' 'HID\VID_046D&PID_1\1' @('HID\VID_046D&PID_C33F&MI_00') -Prov Microsoft)) $false; Is 'headset' (T (Dev 'USB Audio' 'USB\VID_0951&PID_1\1' @('USB\VID_0951&PID_16A4&MI_00') -Prov Microsoft)) $false; Is 'board USB sound' (T (Dev 'Realtek USB2.0 Audio' 'USB\VID_0DB0&PID_1\1' @('USB\VID_0DB0&PID_CD0E&MI_00') -Prov Microsoft)) $true
Is 'virtual device' (@(Dev 'VMware' 'ROOT\VMWVMCIHOSTDEV\0000' @('ROOT\VMWVMCIHOSTDEV') -Prov Broadcom).Count) 0; Is 'printer (software device)' (@(Dev 'PDF' 'SWD\PRINTENUM\1' @('PRINTENUM\LocalPrintQueue') -Prov Microsoft).Count) 0; Is 'disabled device' (@(Pci 'x' '8086' '7A23' '0C05' -Err 22).Count) 0
$g=Dev 'Generic software component' 'SWD\DRIVERENUM\OEM_DAL&1' @('SWC\3C4852D6-D47B-4F46-B05E-B5EDC1AA440E') @('SWC\GENERIC') -Prov Microsoft -Ver '10.0.26100.1' -Date '2006-06-21' -Inf c_swcomponent.inf; Is 'placeholder counts as no driver' "$($g.State)|$($g.DriverVersion)|$($g.DriverProvider)" 'Missing||'

# ---------------- ME package from the board's site next to the catalog's driver
$me=Pci 'PCI Simple Communications Controller' '8086' '7A68' '0780' -Sub '50011458'; $hw=[pscustomobject]@{ CpuVendor='Intel'; Devices=@($me) }
$site=New-DriverItem -Title 'Intel ME driver' -Version '2433.6.3.0' -Date ([datetime]'2025-01-01') -Url 'https://x/me.zip' -Source 'asus.com' -Category ME; $site2=New-DriverItem -Title 'Intel ME driver B' -Version '2406.5.5.0' -Date ([datetime]'2024-01-01') -Url 'https://x/me2.zip' -Source 'asus.com' -Category ME
$c=New-DriverItem -Title 'Intel ME Interface' -Version '2632.10.6.0' -Url 'https://x/me.cab' -Source 'catalog' -Category ME; $c.HardwareIds=@('PCI\VEN_8086&DEV_7A68')
function Pick($items){ (@(Select-MatchingDrivers -Items $items -Hw $hw 6>$null) | % { "$($_.Source) $($_.Version) $($_.Match)" }) -join '; ' }
Is 'ME: catalog wins' (Pick @($site,$site2,$c)) 'catalog 2632.10.6.0 hardware ID'; Is 'ME: newest site package without the catalog' (Pick @($site2,$site)) 'asus.com 2433.6.3.0 ME controller'
$hw.CpuVendor='AMD'; Is 'no Intel ME package on AMD' (Pick @($site)) ''

Complete-Tests
