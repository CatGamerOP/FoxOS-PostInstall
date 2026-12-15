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
    'C332' = 'G502 Proteus Spectrum'
    'C539' = 'LIGHTSPEED receiver (G703/G903/G403/G502/PRO Wireless/G603/G604)'; 'C53A' = 'POWERPLAY mat'
    'C53F' = 'LIGHTSPEED receiver (G305/G304)'; 'C543' = 'LIGHTSPEED receiver (PRO 2)'
    'C54D' = 'LIGHTSPEED receiver (PRO X SUPERLIGHT 2/2c/DEX, PRO X2)'
    # PRO X3 SUPERSTRIKE (cable C0A9, receiver C54F) needs OMM 2.7.4428+, but winget only has 2.6.1749 so far.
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
    return @($ids | Select-Object -Unique)
}

# Maps a device (by hardware/compatible IDs and name) to the driver category that would fix it.
function Get-DeviceDriverCategory {
    param([string]$Name, [string[]]$Ids)
    $s = (($Ids + $Name) -join ' ').ToUpperInvariant()
    if ($s -match 'ACPI\\(INT33D5|INTC1051|INTC1054|INTC1070|INTC1078)')          { return 'HID' }
    if ($s -match 'ACPI\\(INT34|INT33C|INTC10[0-9A-F]{2})')                        { return 'SerialIO' }
    if ($s -match 'PCI\\VEN_8086' -and $s -match 'CC_0780|MANAGEMENT ENGINE|HECI')  { return 'ME' }
    if ($s -match 'PCI\\VEN_8086' -and $s -match 'CC_0C80|CC_0700|SERIAL')          { return 'SerialIO' }
    if ($s -match 'CC_0200|ETHERNET')                                              { return 'LAN' }
    if ($s -match 'CC_0280')                                                       { return 'WLAN' }
    # Before the Wi-Fi name check: Intel's adapter is called "Intel(R) Wireless Bluetooth(R)".
    if ($s -match 'BLUETOOTH|USB\\VID_8087|BTH|CLASS_E0&SUBCLASS_01&PROT_01')      { return 'Bluetooth' }
    if ($s -match 'WI-?FI|WIRELESS|WLAN')                                          { return 'WLAN' }
    if ($s -match 'CC_0403|HDAUDIO\\|AUDIO')                                       { return 'Audio' }
    if ($s -match 'CC_0104|CC_0106|CC_0108|RAID|NVME')                             { return 'Storage' }
    if ($s -match 'CC_0C03|USB4|THUNDERBOLT')                                      { return 'USB' }
    if ($s -match 'CC_03')                                                         { return 'Graphics' }
    if ($s -match 'PCI\\VEN_(8086|1022)|ACPI\\AMDI|ACPI\\INT')                     { return 'Chipset' }
    return 'Other'
}

function Get-HardwareInfo {
    $bb   = Get-CimInstance Win32_BaseBoard
    $cs   = Get-CimInstance Win32_ComputerSystem
    $bios = Get-CimInstance Win32_BIOS
    $cpu  = Get-CimInstance Win32_Processor | Select-Object -First 1
    $os   = Get-CimInstance Win32_OperatingSystem
    $enc  = Get-CimInstance Win32_SystemEnclosure -ErrorAction SilentlyContinue | Select-Object -First 1

    # Driver info per device (provider tells us whether a vendor driver or an inbox driver is in use).
    $signed = @{}
    Get-CimInstance Win32_PnPSignedDriver -ErrorAction SilentlyContinue | ForEach-Object {
        if ($_.DeviceID) { $signed[$_.DeviceID.ToUpperInvariant()] = $_ }
    }
    $pnp = @(Get-CimInstance Win32_PnPEntity -ErrorAction SilentlyContinue)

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

    # Devices that have no driver (code 28) or failed to start because of the driver (code 1/10/31/39).
    $missing = foreach ($d in $pnp | Where-Object { $_.ConfigManagerErrorCode -in 1, 10, 18, 28, 31, 39 }) {
        $ids = @($d.HardwareID) + @($d.CompatibleID)
        [pscustomobject]@{
            Name      = if ($d.Name) { $d.Name } else { 'Unknown device' }
            Category  = Get-DeviceDriverCategory -Name $d.Name -Ids $ids
            Vendor    = Get-IdVendor -Ids ($ids + $d.PNPDeviceID)
            ErrorCode = $d.ConfigManagerErrorCode
            HardwareId = if ($d.HardwareID) { @($d.HardwareID)[0] } else { $d.PNPDeviceID }
        }
    }
    $missing = @($missing)

    # Every physical device with its IDs and driver state, for matching driver packages by hardware ID.
    # Software devices (SWD, ROOT...) only exist once a driver created them, so they are left out.
    $devices = foreach ($d in $pnp) {
        if (-not $d.PNPDeviceID -or $d.PNPDeviceID -match '^(SWD|ROOT|HTREE|UMB|SW|STORAGE|SCSI|DISPLAY|MONITOR)\\') { continue }
        if ($d.ConfigManagerErrorCode -eq 22) { continue }   # disabled on purpose
        $ids = Get-DeviceMatchIds -HardwareIds $d.HardwareID -CompatibleIds $d.CompatibleID
        if (-not $ids) { continue }
        $drv = $signed[$d.PNPDeviceID.ToUpperInvariant()]
        $provider = if ($drv) { [string]$drv.DriverProviderName } else { '' }
        $state = if ($d.ConfigManagerErrorCode -in 1, 10, 18, 28, 31, 39) { 'Missing' }
                 elseif (-not $provider -or $provider -match '^Microsoft') { 'Generic' }
                 else { 'Vendor' }
        $all = @($d.HardwareID) + @($d.CompatibleID)
        [pscustomobject]@{
            Name           = if ($d.Name) { $d.Name } else { 'Unknown device' }
            PnpId          = $d.PNPDeviceID
            Ids            = $ids
            Category       = Get-DeviceDriverCategory -Name $d.Name -Ids $all
            Vendor         = Get-IdVendor -Ids ($all + $d.PNPDeviceID)
            ErrorCode      = $d.ConfigManagerErrorCode
            State          = $state
            DriverProvider = $provider
            DriverVersion  = if ($drv) { [string]$drv.DriverVersion } else { '' }
        }
    }
    $devices = @($devices)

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

    # Intel ME driver present?
    $meiOk = [bool]($pnp | Where-Object { $_.Name -match 'Management Engine Interface|Intel\(R\) MEI' -and $_.ConfigManagerErrorCode -eq 0 })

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
        MeiInstalled      = $meiOk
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
        foreach ($m in $Hw.MissingDevices) { Write-Log ("  [{0}] {1} - {2} (code {3})" -f $m.Category, $m.Name, $m.HardwareId, $m.ErrorCode) 'Warn' }
    } else {
        Write-Log 'All devices have drivers.' 'Ok'
    }
}
