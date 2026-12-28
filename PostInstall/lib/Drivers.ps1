# Drivers: where they come from (DriverSources.ps1, DriverCatalog.ps1, DriverMonitors.ps1), what a package is for (DriverFiles.ps1), which of them this PC
# needs (DriverMatch.ps1) and installing them (DriverInstall.ps1). Here: what all of these share.
# Windows PowerShell 5.1 compatible. Keep this file ASCII-only.

$script:DriversLibDir = $PSScriptRoot
$script:DriverCategoryOrder = @('Chipset', 'ME', 'SerialIO', 'HID', 'Software', 'LAN', 'WLAN', 'Bluetooth', 'Audio', 'USB', 'Storage', 'Monitor', 'Graphics', 'Utility', 'Other')

# Silent switches for installers we know. First match wins, so specific installers come before wrappers.
# Signer: whose digital signature it has to have. Program: its name in Programs and Features. When the installer returns an unknown
# exit code, the installed version there decides (AMD Chipset Software's /S returned 2 after installing every driver).
$script:KnownInstallers = @(
    @{ Pattern = '^amd_chipset_software.*\.exe$';      Args = '/S';             Signer = '^Advanced Micro Devices'; Program = '^AMD Chipset Software$' }
    @{ Pattern = '^SetupChipset\.exe$';                Args = '-s -norestart';  Signer = '^Intel';   Program = '^Intel\(R\) Chipset Device Software$' }
    @{ Pattern = '^SetupME\.exe$';                     Args = '-s';             Signer = '^Intel' }   # no -norestart switch in this installer
    @{ Pattern = '^Setup_?SerialIO.*\.exe$';           Args = '-s';             Signer = '^Intel' }
    @{ Pattern = '^WiFi-[\d.]+-Driver64.*\.exe$';      Args = '-q';             Signer = '^Intel' }
    @{ Pattern = '^BT-[\d.]+-.*\.exe$';                Args = '-q';             Signer = '^Intel' }
    @{ Pattern = '^AsusSetup\.exe$';                   Args = '-s';             Signer = '^ASUSTeK' }
)

# Devices whose working driver isn't replaced without asking: Windows starts from storage (RAID, Intel VMD, Samsung's NVMe driver), and
# the graphics card has a tab of its own.
$script:AskFirst = @('Storage', 'Graphics')

# For these categories a plain INF install (pnputil) is cleaner than the vendor's setup program.
$script:PreferInfCategories = @('LAN', 'WLAN', 'Bluetooth', 'Audio', 'SerialIO', 'HID', 'USB', 'Storage', 'Monitor')

function ConvertTo-SortableVersion {
    param([string]$Version)
    $nums = [regex]::Matches(($Version -as [string]), '\d+') | Select-Object -First 4 | ForEach-Object { [int64]$_.Value }
    $nums = @($nums) + @(0, 0, 0, 0) | Select-Object -First 4
    return ('{0:D10}.{1:D10}.{2:D10}.{3:D10}' -f $nums[0], $nums[1], $nums[2], $nums[3])
}

function Get-DriverCategory {
    param([string]$Title, [string]$VendorCategory)
    foreach ($text in @($Title, $VendorCategory)) {
        switch -Regex ($text) {
            'Management Engine|\bME\b|\bMEI\b|CSME'                         { return 'ME' }
            'Serial ?I/?O'                                                  { return 'SerialIO' }
            'HID Event Filter'                                              { return 'HID' }
            'GNA|Gaussian|Dynamic Tuning|\bDTT\b|Innovation Platform|\bIPF\b|NPU' { return 'Other' }
            '\bUtility\b'                                                   { return 'Utility' }
            'Bluetooth|\bBT\b'                                              { return 'Bluetooth' }
            'Wi-?Fi|WLAN|Wireless'                                          { return 'WLAN' }
            'Chipset|\bINF\b'                                               { return 'Chipset' }
            '\bLAN\b|Ethernet|Network|I22[56]|Killer|Marvell|AQtion|Aquantia' { return 'LAN' }
            'Audio|Sound|Nahimic'                                           { return 'Audio' }
            'RAID|\bRST\b|Rapid Storage|\bVMD\b|SATA|NVMe'                  { return 'Storage' }
            'USB|Thunderbolt|ASMedia'                                       { return 'USB' }
            'VGA|Graphics'                                                  { return 'Graphics' }
            'Utilit|Armoury|Software|App\b|Center|RGB|Polychrome|BIOS'      { return 'Utility' }
        }
    }
    return 'Other'
}

function Get-ChipVendorFromTitle {
    param([string]$Title)
    switch -Regex ($Title) {
        'AMD.*(Wi-?Fi|WLAN|Bluetooth|RZ6)' { return 'MediaTek' }
        'Intel'                 { return 'Intel' }
        'Realtek|\bRTK\b'       { return 'Realtek' }
        'MediaTek|\bMTK\b|MT79' { return 'MediaTek' }
        'Qualcomm|Atheros'      { return 'Qualcomm' }
        'Killer'                { return 'Killer' }
        'Marvell|AQtion|Aquantia' { return 'Aquantia' }
        '\bAMD\b'               { return 'AMD' }
    }
    return ''
}

function New-DriverItem {
    param(
        [string]$Title, [string]$VendorCategory = '', [string]$Version = '', $Date = $null,
        [string]$Url, [string]$Source, [hashtable]$Headers = @{}, [string]$Category, [string]$Size = ''
    )
    $clean = (($Title -replace '<br\s*/?>', ' / ' -replace '<[^>]+>', '') -replace '\s+', ' ').Trim()
    if (-not $Category) { $Category = Get-DriverCategory -Title $clean -VendorCategory $VendorCategory }
    [pscustomobject]@{
        Id          = [guid]::NewGuid().ToString('N').Substring(0, 10)
        Category    = $Category
        Title       = $clean
        Version     = ($Version -as [string]).Trim()
        Date        = $Date
        Url         = $Url
        Source      = $Source
        Headers     = $Headers
        ChipVendor  = Get-ChipVendorFromTitle -Title $clean
        Size        = $Size
        Recommended = $false
        Reason      = ''
        Match       = ''
        Devices     = @()
        HardwareIds = @()   # set when the source already says which hardware IDs the driver is for
        Installed   = ''
        # Devices it is offered for, checked after installing: PnpId, Name, Category, Ids, Version and State before, Wanted (the version
        # the package has for it, '' when only the package's own version is known), Ask (a disk controller or graphics card that works).
        Targets     = @()
        AlsoChanges = @()   # names of other devices it would change, see Select-MatchingDrivers
        AlsoIds     = @()   # their PnpIds: named in the question before Start, so approved when it gets installed
        Settled     = @()   # PnpIds of devices whose driver has been decided about already: it may not change those
    }
}

. (Join-Path $PSScriptRoot 'DriverSources.ps1')
. (Join-Path $PSScriptRoot 'DriverFiles.ps1')
. (Join-Path $PSScriptRoot 'DriverCatalog.ps1')
. (Join-Path $PSScriptRoot 'DriverMonitors.ps1')
. (Join-Path $PSScriptRoot 'DriverMatch.ps1')
. (Join-Path $PSScriptRoot 'DriverInstall.ps1')
