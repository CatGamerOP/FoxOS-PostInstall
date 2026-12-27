# Made-up devices for the driver tests, as Windows would report them.
$script:MatchIds = @{}
function Dev {
    param($Name, [string]$PnpId, [string[]]$Hw, [string[]]$Compat = @(), [int]$Err = 0, $Prov = '', $Ver = '', $Date = $null, $Inf = '', $Match = '')
    $r = [pscustomobject]@{ Signed = @{}; Pnp = @([pscustomobject]@{ Name = $Name; PNPDeviceID = $PnpId; HardwareID = $Hw; CompatibleID = $Compat; ConfigManagerErrorCode = $Err }) }
    if ($Prov) { $r.Signed[$PnpId.ToUpperInvariant()] = [pscustomobject]@{ DriverProviderName = $Prov; DriverVersion = $Ver; DriverDate = $(if ($Date) { [datetime]::SpecifyKind([datetime]$Date, 'Utc') }); InfName = $Inf } }
    if ($Match) { $script:MatchIds[$PnpId] = $Match }
    Get-DeviceInventory -Pnp $r
}
function Pci {
    param($Name, $Ven, $Dev, $Cc, $Sub = '00000000', $Rev = '11', [int]$Err = 28, $Prov = '', $Ver = '', $Date = $null, $Inf = '', $Match = '')
    $b = "PCI\VEN_$Ven&DEV_$Dev"
    Dev -Name $Name -PnpId "$b&SUBSYS_$Sub&REV_$Rev\3&11583659&0&$Dev" -Hw @("$b&SUBSYS_$Sub&REV_$Rev", "$b&SUBSYS_$Sub", "$b&CC_${Cc}00", "$b&CC_$Cc") -Compat @("$b&REV_$Rev", $b, "PCI\VEN_$Ven&CC_${Cc}00", "PCI\VEN_$Ven&CC_$Cc", "PCI\VEN_$Ven", "PCI\CC_${Cc}00", "PCI\CC_$Cc") -Err $Err -Prov $Prov -Ver $Ver -Date $Date -Inf $Inf -Match $Match
}
# The ID Windows matched the driver by: made up here, else read from this PC.
$script:RealMatch = ${function:Get-DeviceMatchingId}
function Get-DeviceMatchingId { param([string]$PnpId) if ($script:MatchIds.ContainsKey($PnpId)) { return $script:MatchIds[$PnpId] }; return (& $script:RealMatch -PnpId $PnpId) }
