# Hardware detection: motherboard, CPU, GPUs, network/Bluetooth chips and devices without drivers.
# Windows PowerShell 5.1 compatible. Keep this file ASCII-only.

$script:PciVendors = @{
    '8086' = 'Intel'; '1022' = 'AMD'; '1002' = 'AMD'; '10DE' = 'NVIDIA'; '10EC' = 'Realtek'
    '14C3' = 'MediaTek'; '1969' = 'Killer'; '168C' = 'Qualcomm'; '17CB' = 'Qualcomm'; '1D6A' = 'Aquantia'
    '11AB' = 'Marvell'; '1B21' = 'ASMedia'; '1B4B' = 'Marvell'; '144D' = 'Samsung'
}
$script:UsbVendors = @{ '8087' = 'Intel'; '0E8D' = 'MediaTek'; '0BDA' = 'Realtek'; '0CF3' = 'Qualcomm'; '0489' = 'Foxconn'; '13D3' = 'AzureWave' }
# Logitech G mice that Onboard Memory Manager supports, by the USB PID Windows sees: the mouse's own PID over its cable,
# or the LIGHTSPEED receiver it ships with. An allowlist: a mouse missing here only isn't pre-ticked, while a wrong
# entry would pre-tick OMM for an office mouse or a keyboard. Receivers that also ship with keyboards are left out
# (C547; C53D/C541/C545 are keyboard receivers), since every receiver shows a mouse in Windows whatever is paired.
# Sources: Linux hid-logitech-dj/-hidpp, libratbag, Solaar, usb.ids, Logitech spec pages and OMM release notes.
$script:LogitechGMice = @{
    'C07D' = 'G502 Proteus Core'; 'C07E' = 'G402'; 'C07F' = 'G302'; 'C080' = 'G303'; 'C081' = 'G900'
    'C082' = 'G403 Wireless'; 'C083' = 'G403'; 'C084' = 'G102/G203'; 'C085' = 'PRO'; 'C086' = 'G903'; 'C087' = 'G703'
    'C088' = 'PRO Wireless'; 'C08B' = 'G502 HERO'; 'C08C' = 'PRO HERO'; 'C08D' = 'G502 LIGHTSPEED'; 'C08E' = 'MX518'
    'C08F' = 'G403 HERO'; 'C090' = 'G703 HERO'; 'C091' = 'G903 HERO'; 'C092' = 'G102/G203 LIGHTSYNC'
    'C094' = 'PRO X SUPERLIGHT'; 'C09A' = 'PRO 2 LIGHTSPEED'; 'C09B' = 'PRO X SUPERLIGHT 2'; 'C09D' = 'G102/G203 LIGHTSYNC'
    'C09F' = 'PRO X SUPERLIGHT 2c'; 'C0A0' = 'PRO X SUPERLIGHT 2 DEX'; 'C0A7' = 'G304 X'; 'C0A8' = 'PRO X2 SUPERSTRIKE'
    'C0A9' = 'PRO X3 SUPERSTRIKE'
    'C332' = 'G502 Proteus Spectrum'
    'C539' = 'LIGHTSPEED receiver (G703/G903/G403/G502/PRO Wireless/G603/G604)'; 'C53A' = 'POWERPLAY mat'
    'C53F' = 'LIGHTSPEED receiver (G305/G304)'; 'C543' = 'LIGHTSPEED receiver (PRO 2)'
    'C54D' = 'LIGHTSPEED receiver (PRO X SUPERLIGHT 2/2c/DEX, PRO X2)'
    'C54F' = 'LIGHTSPEED receiver (PRO X3 SUPERSTRIKE)'   # needs OMM 2.7, which winget has since September 2026
}

function Get-BoardVendor {
    param([string]$Manufacturer)
    switch -Regex ($Manufacturer) {
        'ASUS'                 { return 'ASUS' }
        'Micro-Star|^MSI\b'    { return 'MSI' }
        'Gigabyte|AORUS'       { return 'Gigabyte' }
        'ASRock'               { return 'ASRock' }
        'Biostar'              { return 'Biostar' }
        'NZXT'                 { return 'NZXT' }
        'Dell|Alienware'       { return 'Dell' }
        'HP|Hewlett'           { return 'HP' }
        'Lenovo'               { return 'Lenovo' }
        default                { return 'Other' }
    }
}

function Test-CpuAvx2 {
    try {
        if (-not ('PostInstall.Cpu' -as [type])) {
            Add-Type -Namespace PostInstall -Name Cpu -MemberDefinition '[DllImport("kernel32.dll")] public static extern bool IsProcessorFeaturePresent(uint feature);'
        }
        return [PostInstall.Cpu]::IsProcessorFeaturePresent(40)  # PF_AVX2_INSTRUCTIONS_AVAILABLE
    } catch { return $true }
}

function Get-IdVendor {
    param([string[]]$Ids)
    $s = ($Ids -join ' ')
    if ($s -match 'VEN_([0-9A-F]{4})') { $v = $script:PciVendors[$Matches[1].ToUpper()]; if ($v) { return $v } }
    if ($s -match 'VID_([0-9A-F]{4})') { $v = $script:UsbVendors[$Matches[1].ToUpper()]; if ($v) { return $v } }
    if ($s -match 'HDAUDIO\\FUNC_\w+&VEN_([0-9A-F]{4})') { $v = $script:PciVendors[$Matches[1].ToUpper()]; if ($v) { return $v } }
    if ($s -match 'ACPI\\(VEN_INT|INT[0-9A-F]|INTC)') { return 'Intel' }
    if ($s -match 'ACPI\\(VEN_AMDI|AMDI)') { return 'AMD' }
    return ''
}

# Normalizes a Plug and Play ID the way driver matching compares them ('*INT34C5' is 'ACPI\INT34C5').
function ConvertTo-MatchId {
    param([string]$Id)
    $u = $Id.Trim().ToUpperInvariant()
    if ($u.StartsWith('*')) { $u = 'ACPI\' + $u.Substring(1) }
    return $u
}

# The IDs a driver's INF has to list for Windows to pick it for this device: every hardware ID, plus the
# compatible IDs that still name the chip (vendor + device). Class-only IDs like PCI\CC_0200 are left out.
function Get-DeviceMatchIds {
    param([string[]]$HardwareIds, [string[]]$CompatibleIds)
    $ids = New-Object System.Collections.Generic.List[string]
    foreach ($id in @($HardwareIds)) { if ($id) { $ids.Add((ConvertTo-MatchId $id)) } }
    foreach ($id in @($CompatibleIds)) { if ($id -and $id -match 'DEV_|PID_') { $ids.Add((ConvertTo-MatchId $id)) } }
    foreach ($id in $ids.ToArray()) { if ($id -match '^ACPI\\VEN_([0-9A-Z]{3,4})&DEV_([0-9A-F]{4})$') { $ids.Add("ACPI\$($Matches[1])$($Matches[2])") } }   # normally listed as well
    return @($ids | Select-Object -Unique)
}

# What to search the Microsoft Update Catalog for, best first (nothing for IDs that don't name a maker). The catalog
# only knows IDs the way drivers list them: ACPI\INTC1085, not Windows' ACPI\VEN_INTC&DEV_1085, and neither
# instance paths (ACPI\INTC1078\2&DABA3FF&0) nor revisions. Sound chips are searched with the board's own ID (SUBSYS):
# their drivers are made per board.
function Get-DeviceSearchIds {
    param([Parameter(Mandatory)]$Device)
    $first = { param([string]$Rx) foreach ($i in @($Device.Ids)) { $m = [regex]::Match([string]$i, $Rx); if ($m.Success) { return $m.Value } } }
    $chip = & $first '^PCI\\VEN_[0-9A-F]{4}&DEV_[0-9A-F]{4}'
    if ($chip) { return @($chip, (& $first '^PCI\\VEN_[0-9A-F]{4}&DEV_[0-9A-F]{4}&SUBSYS_(?!0{8})[0-9A-F]{8}') | Where-Object { $_ }) }
    $sound = & $first '^HDAUDIO\\FUNC_01&VEN_[0-9A-F]{4}&DEV_[0-9A-F]{4}&SUBSYS_[0-9A-F]{8}'
    if ($sound) { return @($sound) }
    foreach ($i in @($Device.Ids)) {
        if ($i -match '^ACPI\\(?:VEN_([0-9A-Z]{3,4})&DEV_|([A-Z]{3,4}|[0-9A-Z]{4}))([0-9A-F]{4})(?![0-9A-Z])') {
            $maker = "$($Matches[1])$($Matches[2])"
            if ($maker -in 'PNP', 'ACPI') { continue }   # standard parts of every PC
            return @("ACPI\$maker$($Matches[3])")
        }
        if ($i -match '^(?:USB|HID)\\VID_[0-9A-F]{4}&PID_[0-9A-F]{4}' -or $i -match '^SWC\\(?!GENERIC$)' -or $i -match '^MONITOR\\') {
            return @($i -replace '&REV_[0-9A-F]+', '')
        }
        if ($i -match '^[A-Z0-9]+\\.*(?:VEN|VID)_') { return @($i -replace '&REV_[0-9A-F]+', '') }
    }
}

# Maps a device to the driver category that would fix it: by its hardware/compatible IDs and by what Windows takes it for (-Class,
# empty while it has no driver). Its name only counts where these leave it open: a "Wireless Mouse" is no Wi-Fi adapter.
function Get-DeviceDriverCategory {
    param([string]$Name, [string[]]$Ids, [string]$Class)
    $s = (($Ids + $Name) -join ' ').ToUpperInvariant()
    if ($s -match '(^|\s)SWC\\')                                                   { return 'Software' }
    if ($s -match '(^|\s)MONITOR\\')                                               { return 'Monitor' }
    # What Windows can start from goes by its class (01xx in its IDs), before any name: "Serial ATA" is no Serial IO, and Intel's
    # "VMD Managed Controller" doesn't say what it is.
    if ($Class -in 'SCSIAdapter', 'HDC' -or $s -match 'CC_01')                     { return 'Storage' }
    # Intel HID Event Filter, IDs from its .inf (2.2.2.20)
    if ($s -match 'ACPI\\(INT33D5|INTC(1051|1054|1070|1076|1077|1078|107B|10CB|10CC|10F1|10F2|110E|1134|113B|114F))') { return 'HID' }
    if ($s -match 'ACPI\\(INT34|INT33C|INTC10[0-9A-F]{2})')                        { return 'SerialIO' }
    if ($s -match 'PCI\\VEN_8086' -and $s -match 'CC_0780|MANAGEMENT ENGINE|HECI')  { return 'ME' }
    if ($s -match 'PCI\\VEN_8086' -and $s -match 'CC_0C80|CC_0700|SERIAL')          { return 'SerialIO' }
    # Mice, keyboards, controllers and the like, whatever they are called.
    if ($Class -in 'Mouse', 'Keyboard', 'HIDClass', 'XnaComposite', 'XboxComposite', 'Battery', 'Camera', 'Image', 'Printer', 'WPD' -or $s -match '(^|\s)HID(\\|_DEVICE)') {
        return $(if ($s -match 'ACPI\\(AMDI|INT)') { 'Chipset' } else { 'Other' })
    }
    if ($s -match 'CC_0200|ETHERNET')                                              { return 'LAN' }
    if ($s -match 'CC_0280')                                                       { return 'WLAN' }
    # Before the Wi-Fi name check: Intel's adapter is called "Intel(R) Wireless Bluetooth(R)".
    if ($s -match 'BLUETOOTH|USB\\VID_8087|BTH|CLASS_E0&SUBCLASS_01&PROT_01')      { return 'Bluetooth' }
    if ($Class -eq 'Net' -and $s -match 'WI-?FI|WIRELESS|WLAN|802\.11')            { return 'WLAN' }
    if (-not $Class -and $Name -match 'WI-?FI|WLAN|802\.11|WIRELESS[ -]*(LAN|NETWORK|NIC|ADAPTER|N|AC|AX|BE)\b' -and
        $Name -notmatch 'MOUSE|KEYBOARD|HEADSET|HEADPHONE|EARBUD|SPEAKER|CONTROLLER|GAMEPAD|RECEIVER|CHARG|DISPLAY|PRINTER|CAMERA') { return 'WLAN' }
    if ($s -match 'CC_0403|HDAUDIO\\|AUDIO')                                       { return 'Audio' }
    if ($s -match 'RAID|NVME')                                                     { return 'Storage' }
    if ($s -match 'CC_0C03|USB4|THUNDERBOLT')                                      { return 'USB' }
    if ($s -match 'CC_03')                                                         { return 'Graphics' }
    if ($s -match 'PCI\\VEN_(8086|1022)|ACPI\\AMDI|ACPI\\INT')                     { return 'Chipset' }
    return 'Other'
}

# Virtual devices (made by a program or a driver), disks, volumes and firmware: nothing to look up a driver for.
$script:VirtualDeviceRx = '^(ROOT|HTREE|UMB|SW|STORAGE|SCSI|NVME|ACPI_HAL|UEFI)\\'
$script:NoDriverCodes = 1, 10, 18, 28, 31, 39   # no driver (28), or it can't start because of the driver
# Windows gives a software component that has no driver yet this placeholder ("Generic software component"), without an error.
$script:PlaceholderInf = 'c_swcomponent.inf'

# The driver a device uses right now ($null: none), as on the Driver tab in Device Manager. From the registry: Windows' own
# list (WMI's Win32_PnPSignedDriver) keeps showing the old drivers for minutes after an installation.
function Get-DeviceDriver {
    param([string]$PnpId)
    $control = 'SYSTEM\CurrentControlSet'
    $dev = [Microsoft.Win32.Registry]::LocalMachine.OpenSubKey("$control\Enum\$PnpId")
    if (-not $dev) { return $null }
    $link = [string]$dev.GetValue('Driver')
    $dev.Close()
    $key = if ($link) { [Microsoft.Win32.Registry]::LocalMachine.OpenSubKey("$control\Control\Class\$link") } else { $null }
    if (-not $key) { return $null }
    $date = if ([string]$key.GetValue('DriverDate') -match '^(\d{1,2})-(\d{1,2})-(\d{4})$') { New-Object datetime ([int]$Matches[3]), ([int]$Matches[1]), ([int]$Matches[2]) } else { $null }
    $drv = [pscustomobject]@{
        DriverProviderName = ([string]$key.GetValue('ProviderName') -replace '^@.*;', '')
        DriverVersion      = [string]$key.GetValue('DriverVersion')
        DriverDate         = $date
        InfName            = [string]$key.GetValue('InfPath')
        MatchingId         = ConvertTo-MatchId ([string]$key.GetValue('MatchingDeviceId'))   # the device ID it was picked by
    }
    $key.Close()
    return $drv
}

function Read-PnpDevices {
    $pnp = @(Get-CimInstance Win32_PnPEntity -ErrorAction SilentlyContinue)
    $signed = @{}
    foreach ($d in $pnp) { if ($d.PNPDeviceID) { $signed[$d.PNPDeviceID.ToUpperInvariant()] = Get-DeviceDriver $d.PNPDeviceID } }
    return [pscustomobject]@{ Signed = $signed; Pnp = $pnp }
}

# Every device in Device Manager that can need a driver, with its IDs and driver state. State: Missing (no driver, or it can't
# start with the one it has), Generic (Windows' own driver) or Vendor.
# Devices that somebody has switched off (disabled) in Device Manager are left out: Windows doesn't load their driver, so a newer one
# changes nothing, and nobody could tell whether it works. -SwitchedOff: only those, to name them.
function Get-DeviceInventory {
    param($Pnp = (Read-PnpDevices), [switch]$SwitchedOff)
    foreach ($d in $Pnp.Pnp) {
        $pnpId = [string]$d.PNPDeviceID
        if (-not $pnpId -or $pnpId -match $script:VirtualDeviceRx) { continue }
        $code = [int]$d.ConfigManagerErrorCode   # (a name instead of a number once the PnpDevice module is loaded)
        if (($code -eq 22) -ne [bool]$SwitchedOff) { continue }
        $all = @($d.HardwareID) + @($d.CompatibleID)
        # Software devices: only the components drivers bring along (Intel ME, sound effects); displays: only monitors.
        if ($pnpId -match '^SWD\\' -and ($all -join ' ') -notmatch 'SWC\\') { continue }
        if ($pnpId -match '^(DISPLAY|MONITOR)\\' -and ($all -join ' ') -notmatch 'MONITOR\\') { continue }
        $ids = @(Get-DeviceMatchIds -HardwareIds $d.HardwareID -CompatibleIds $d.CompatibleID)
        if (-not $ids) {
            # No IDs reported: the device path without its last part (ACPI\INTC1078\2&DABA3FF&0 -> ACPI\INTC1078).
            $ids = @(ConvertTo-MatchId (($pnpId -split '\\')[0..1] -join '\'))
        }
        $drv = $Pnp.Signed[$pnpId.ToUpperInvariant()]
        $provider = if ($drv) { [string]$drv.DriverProviderName } else { '' }
        $inf = if ($drv) { [string]$drv.InfName } else { '' }
        # (A software component without any .inf: Windows hasn't got round to the placeholder yet.)
        $placeholder = $inf -eq $script:PlaceholderInf -or (-not $inf -and $pnpId -match '^SWD\\')
        $state = if ($code -in $script:NoDriverCodes -or $placeholder) { 'Missing' }
                 elseif (-not $provider -or $provider -match '^Microsoft') { 'Generic' }
                 else { 'Vendor' }
        # "Generic PnP Monitor" says nothing to anybody, the monitor's own name does. (Newer Windows: "Generic Monitor (PG27AQDM)".)
        $name = if ($pnpId -match '^DISPLAY\\' -and $d.Name -match '^Generic') { (Get-MonitorInfo $pnpId).Name } else { '' }
        [pscustomobject]@{
            Name           = if ($name) { "$name (monitor)" } elseif ($d.Name) { $d.Name } else { 'Unknown device' }
            PnpId          = $pnpId
            Ids            = $ids
            Category       = Get-DeviceDriverCategory -Name $d.Name -Ids ($all + $ids) -Class ([string]$d.PNPClass)
            Vendor         = Get-IdVendor -Ids ($all + $pnpId)
            ErrorCode      = $code
            State          = $state
            DriverProvider = if ($placeholder) { '' } else { $provider }
            DriverVersion  = if ($drv -and -not $placeholder) { [string]$drv.DriverVersion } else { '' }
            DriverDate     = if ($drv -and -not $placeholder -and $drv.DriverDate) { ([datetime]$drv.DriverDate).Date } else { $null }
            InfName        = $inf
        }
    }
}

# The devices of -Devices without a working driver, for the summary: name, category, error code and the ID to search for.
function Get-MissingDevices {
    param($Devices)
    foreach ($d in @($Devices | Where-Object State -eq 'Missing')) {
        $id = @(Get-DeviceSearchIds $d) + @($d.Ids) | Select-Object -First 1
        [pscustomobject]@{ Name = $d.Name; Category = $d.Category; Vendor = $d.Vendor; ErrorCode = $d.ErrorCode; HardwareId = $id }
    }
}

function Get-HardwareInfo {
    $bb   = Get-CimInstance Win32_BaseBoard
    $cs   = Get-CimInstance Win32_ComputerSystem
    $bios = Get-CimInstance Win32_BIOS
    $cpu  = Get-CimInstance Win32_Processor | Select-Object -First 1
    $os   = Get-CimInstance Win32_OperatingSystem
    $enc  = Get-CimInstance Win32_SystemEnclosure -ErrorAction SilentlyContinue | Select-Object -First 1

    # Driver info per device (provider tells us whether a vendor driver or an inbox driver is in use).
    $read = Read-PnpDevices
    $signed = $read.Signed
    $pnp = $read.Pnp

    $cpuVendor = if ($cpu.Manufacturer -match 'Intel') { 'Intel' } elseif ($cpu.Manufacturer -match 'AMD') { 'AMD' } else { 'Other' }

    # GPUs
    $gpus = foreach ($d in $pnp | Where-Object { $_.PNPDeviceID -like 'PCI\*' -and (@($_.CompatibleID) -join ' ') -match 'CC_03' }) {
        $drv = $signed[$d.PNPDeviceID.ToUpperInvariant()]
        $vendor = Get-IdVendor -Ids @($d.PNPDeviceID)
        $providerRx = switch ($vendor) { 'NVIDIA' { 'NVIDIA' } 'AMD' { 'Advanced Micro Devices|AMD|ATI' } 'Intel' { 'Intel' } default { '^$' } }
        [pscustomobject]@{
            Name           = $d.Name
            Vendor         = $vendor
            PnpId          = $d.PNPDeviceID
            DriverProvider = if ($drv) { $drv.DriverProviderName } else { '' }
            DriverVersion  = if ($drv) { $drv.DriverVersion } else { '' }
            HasVendorDriver = [bool]($drv -and $drv.DriverProviderName -match $providerRx)
        }
    }
    $gpus = @($gpus)

    # Physical network + Bluetooth chips (used to pick the matching vendor driver).
    $net = foreach ($d in $pnp | Where-Object { $_.PNPDeviceID -match '^(PCI|USB)\\' }) {
        $ids = @($d.HardwareID) + @($d.CompatibleID) + @($d.PNPDeviceID)
        $cat = $null
        $idText = ($ids -join ' ')
        if ($idText -match 'CC_0200') { $cat = 'LAN' }
        elseif ($idText -match 'CC_0280') { $cat = 'WLAN' }
        elseif ($d.PNPClass -eq 'Bluetooth' -or $idText -match 'Class_E0&SubClass_01&Prot_01') { $cat = 'Bluetooth' }
        if (-not $cat) { continue }
        $drv = $signed[$d.PNPDeviceID.ToUpperInvariant()]
        [pscustomobject]@{
            Category       = $cat
            Name           = $d.Name
            Vendor         = Get-IdVendor -Ids $ids
            PnpId          = $d.PNPDeviceID
            ErrorCode      = $d.ConfigManagerErrorCode
            DriverProvider = if ($drv) { $drv.DriverProviderName } else { '' }
        }
    }
    $net = @($net | Sort-Object PnpId -Unique)

    # Every device with its IDs and driver state, for matching drivers by hardware ID, and those without a working driver.
    $devices = @(Get-DeviceInventory -Pnp $read)
    $missing = @(Get-MissingDevices -Devices $devices)

    # Logitech G mice on USB (by cable or through their receiver) that Onboard Memory Manager supports.
    $logiMice = @($pnp | Where-Object { $_.PNPClass -eq 'Mouse' -and $_.ConfigManagerErrorCode -eq 0 } | ForEach-Object {
            if ([string]$_.PNPDeviceID -match '^HID\\VID_046D&PID_([0-9A-F]{4})' -and $script:LogitechGMice.ContainsKey($Matches[1])) {
                $script:LogitechGMice[$Matches[1]]
            } } | Select-Object -Unique)

    # Samsung SSDs that Samsung Magician supports: retail drives call themselves "Samsung SSD 990 PRO 2TB" (SATA and NVMe;
    # "NVMe Samsung SSD 970 SCSI Disk Device" with Samsung's own NVMe driver) or "Samsung PSSD T7" / "Samsung Portable
    # SSD T5" (USB). OEM drives in laptops and prebuilts ("SAMSUNG MZVL2512...", "SAMSUNG SSD PM851...") aren't
    # supported by Magician, so they don't count.
    $samsungSsds = @(Get-CimInstance Win32_DiskDrive -ErrorAction SilentlyContinue |
        Where-Object { [string]$_.Model -match '^\s*(?:NVMe\s+)?Samsung\s+(?:SSD|PSSD|Portable\s+SSD)\b(?!\s+[PSC]M\d)' } |
        ForEach-Object { ([string]$_.Model -replace '^\s*NVMe\s+', '' -replace '\s+(SCSI\s+Disk|USB(\s+Disk)?)\s+Device$', '').Trim() } |
        Select-Object -Unique)

    $chassis = @($enc.ChassisTypes)
    $isLaptop = [bool]($chassis | Where-Object { $_ -in 8, 9, 10, 11, 12, 14, 18, 21, 30, 31, 32 })

    $boardVendor = Get-BoardVendor -Manufacturer $bb.Manufacturer
    if ($boardVendor -eq 'Other') { $boardVendor = Get-BoardVendor -Manufacturer $cs.Manufacturer }

    [pscustomobject]@{
        BoardVendor       = $boardVendor
        BoardManufacturer = ($bb.Manufacturer -as [string]).Trim()
        BoardProduct      = (($bb.Product -as [string]) -replace '\s+', ' ').Trim()
        BoardVersion      = ($bb.Version -as [string]).Trim()
        BiosVersion       = $bios.SMBIOSBIOSVersion
        BiosDate          = if ($bios.ReleaseDate) { $bios.ReleaseDate.ToString('yyyy-MM-dd') } else { '' }
        SystemModel       = ('{0} {1}' -f $cs.Manufacturer, $cs.Model).Trim()
        IsLaptop          = $isLaptop
        CpuName           = ($cpu.Name -as [string]).Trim()
        CpuVendor         = $cpuVendor
        CpuHasAvx2        = Test-CpuAvx2
        RamGB             = [math]::Round($cs.TotalPhysicalMemory / 1GB)
        OsCaption         = $os.Caption
        OsBuild           = '{0}.{1}' -f $os.BuildNumber, (Get-ItemProperty 'HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion' -ErrorAction SilentlyContinue).UBR
        Gpus              = $gpus
        HasNvidia         = [bool]($gpus | Where-Object Vendor -eq 'NVIDIA')
        NvidiaDriverOk    = [bool]($gpus | Where-Object { $_.Vendor -eq 'NVIDIA' -and $_.HasVendorDriver })
        HasAmdGpu         = [bool]($gpus | Where-Object Vendor -eq 'AMD')
        NetDevices        = $net
        Devices           = $devices
        MissingDevices    = $missing
        SwitchedOff       = @(Get-DeviceInventory -Pnp $read -SwitchedOff | ForEach-Object Name | Sort-Object -Unique)
        LogitechGMice     = $logiMice
        HasLogitechGMouse = $logiMice.Count -gt 0
        SamsungSsds       = $samsungSsds
        HasSamsungSsd     = $samsungSsds.Count -gt 0
    }
}

function Write-HardwareSummary {
    param([Parameter(Mandatory)]$Hw)
    Write-Log "Motherboard : $($Hw.BoardManufacturer) $($Hw.BoardProduct)  (vendor: $($Hw.BoardVendor), BIOS $($Hw.BiosVersion) $($Hw.BiosDate))"
    Write-Log "CPU         : $($Hw.CpuName)"
    foreach ($g in $Hw.Gpus) { Write-Log ("GPU         : {0}  [{1}]" -f $g.Name, $(if ($g.HasVendorDriver) { "driver $($g.DriverVersion)" } else { 'no vendor driver' })) }
    foreach ($n in $Hw.NetDevices) { Write-Log ("{0,-12}: {1} ({2}, driver by {3})" -f $n.Category, $n.Name, $n.Vendor, $(if ($n.DriverProvider) { $n.DriverProvider } else { 'none' })) }
    Write-Log "Windows     : $($Hw.OsCaption) build $($Hw.OsBuild), RAM $($Hw.RamGB) GB"
    if ($Hw.HasSamsungSsd) { Write-Log ("Samsung SSD : {0}" -f ($Hw.SamsungSsds -join ', ')) }
    if ($Hw.HasLogitechGMouse) { Write-Log ("Mouse       : Logitech {0}" -f ($Hw.LogitechGMice -join ', ')) }
    if ($Hw.MissingDevices.Count) {
        Write-Log "$($Hw.MissingDevices.Count) device(s) without a working driver:" 'Warn'
        foreach ($m in $Hw.MissingDevices) { Write-Log ("  [{0}] {1} - {2}{3}" -f $m.Category, $m.Name, $m.HardwareId, $(if ($m.ErrorCode) { " (code $($m.ErrorCode))" } else { '' })) 'Warn' }
    } else {
        Write-Log 'All devices have drivers.' 'Ok'
    }
    if ($Hw.SwitchedOff) { Write-Log "Switched off in Device Manager, so their drivers aren't looked at: $($Hw.SwitchedOff -join ', ')" }
}
