# The whole app with everything around it made up: hardware, answers, and every step that would change this PC. For tests that have $W, a
# folder of their own. Start-App runs it: 'customer' only leaves a mark for each step, 'dry' keeps the real steps.
$env:ProgramData = "$W\data"; $env:LOCALAPPDATA = "$W\local"; $env:APPDATA = "$W\roaming"
foreach ($d in 'data', 'roaming') { [void][IO.Directory]::CreateDirectory("$W\$d\Microsoft\Windows\Start Menu\Programs") }
$app = "$W\app"; Copy-Item -LiteralPath $script:AppDir -Destination $app -Recurse
Set-Content -LiteralPath "$app\fakes.ps1" -Encoding ASCII -Value @'
# Never on a real PC. (A function is found before a program or cmdlet of the same name.)
foreach ($n in 'Start-Process', 'Stop-Process', 'Set-TimeZone', 'Set-Service', 'Start-Service', 'Stop-Service', 'New-ItemProperty', 'Set-ItemProperty', 'Remove-ItemProperty', 'Add-AppxPackage', 'Invoke-CimMethod', 'Set-CimInstance',
    'Register-ScheduledTask', 'Start-ScheduledTask', 'Disable-ScheduledTask', 'Restart-Computer', 'shutdown.exe', 'w32tm.exe', 'sc.exe', 'reg.exe', 'winget.exe', 'taskkill.exe', 'pnputil.exe', 'powercfg.exe') {
    Set-Item -LiteralPath "function:$n" -Value ([scriptblock]::Create("`$global:Trace.Add('FORBIDDEN $n ' + (`$args -join ' '))"))
}
function Test-IsAdmin { return $true }
function Test-Internet { return -not $global:Offline }
function Get-WebText { param($Url) throw "a test asked for $Url" }
function Get-WebJson { param($Url) if ($Url -notlike '*/rustdesk/*') { throw "a test asked for $Url" }; return [pscustomobject]@{ tag_name = '1.5.5'; assets = @([pscustomobject]@{ name = 'rustdesk-1.5.5-x86_64.msi'; digest = 'sha256:' + ('ab' * 32); browser_download_url = 'https://x/rustdesk.msi' }) } }
function Get-KnownNvidiaDrivers { param($Url) return @([pscustomobject]@{ Name = '621.35 Game Ready.exe'; Id = 'd1'; Sha256 = 'ab' * 32 }) }
function Get-ExistingWebFiles { param($Urls) return @($Urls)[0] }
function Get-HardwareInfo { return $global:Hw }
function Get-DriverCatalog { param($Hw, $Monitors, [switch]$Offline) return $global:Catalog }
function Get-NvidiaCardDriver { param($PnpId, $Build) return $global:Official }
function Get-NvidiaDriveDrivers { param($FolderId, $Known) if ($global:DriveFails) { throw 'busy' }; return @([pscustomobject]@{ Id = 'd1'; Name = '621.35 Game Ready.exe'; Version = '621.35'; Studio = $false; Label = '621.35 Game Ready'; Sha256 = $(if (-not $global:DriverUnknown) { 'ab' * 32 }) }) }
function Get-TimeZoneFromIp { return [pscustomobject]@{ Iana = 'Europe/Berlin'; WindowsId = 'W. Europe Standard Time' } }
function Test-WingetInstalled { param($Id) return $false }
function Show-WaitWindow { param($Title) $global:Trace.Add("FORBIDDEN window $Title"); return $false }
function Set-MonitorColorProfile { param($PnpId, $File) $global:Trace.Add("FORBIDDEN color profile $File") }
function Get-WingetPath { if (-not $global:NoWinget) { return 'C:\nowhere\winget.exe' } }
function Reset-WindowsVariables { $global:Trace.Add('Windows'' own folders') }   # (the real one would lead the app out of this test's folder)
function Protect-WorkFolder { param($Path, [switch]$OnlyNew) $global:Trace.Add("work folder, only when new $OnlyNew"); return '' }
function Get-ConsoleUserDesktop { return $global:Desktop }
# Windows' services for Store apps: $global:Off names those that are switched off.
function Get-OffServices { param($Names) return @($Names | Where-Object { $global:Off -contains $_ }) }
function Get-AppServiceState { $off = @(Get-OffServices 'AppXSvc'); return [pscustomobject]@{ Problem = $(if ($off) { 'the Windows service AppXSvc is switched off' } else { '' }); Off = $off } }
function Enable-OffServices { param($Names) $global:Trace.Add("switched on: $($Names -join ' ')") }
function Get-StoreApps { param($Name) return @() }
'@
# For the run of a customer: every step that would install something only leaves its mark and a result.
Set-Content -LiteralPath "$app\steps.ps1" -Encoding ASCII -Value @'
function Step { param($What) $global:Trace.Add("$What [$script:Tab]") }
function Initialize-Gui { param($Theme) }
function Show-PostInstallGui { param($Hw, $Catalog, $Apps, $Settings, $DetectedTimeZone, $Online, $NvidiaDrivers, $NvidiaUnfit, $NvidiaUnknown, [switch]$NvidiaListFailed, $NvidiaOfficial, $InstalledApps, $RgbInstalled, [switch]$DriversOnly, $SnapshotDir) $global:Trace.Add("window$(if ($DriversOnly) { ' for drivers only' }): $(@($NvidiaDrivers).Count) FoxOS drivers, $NvidiaUnfit unfit, $(@($NvidiaUnknown).Count) unknown, failed $NvidiaListFailed, own $($NvidiaOfficial.Version)"); return $global:Choices }
function Show-WaitWindow { param($Title, $Text, $Ok, $Skip, $Minutes, [switch]$OkWhenOver, $Countdown) $global:Trace.Add("asked: $Title, by itself $OkWhenOver"); return $global:RestartNow }
function Get-OpenInstallers { return $global:StillOpen }
function Show-FinishWindow { param($Results, $ManualSteps, $RebootNeeded, $Title, $LogFile, $Credits, $Report, $StepsFile, $SnapshotDir) $global:End = @{ Results = $Results; Steps = $ManualSteps; Report = $Report; File = $StepsFile }; return 'Close' }
function Get-InstalledApps { param($Apps) return @() }
function Get-RgbToolsInstalled { return [pscustomobject]@{ OpenRgb = $false; PawnIo = $false; OpenRgbServiceOn = $false } }
function Remove-StalePortableShortcut { param($Apps) $global:Shortcuts++ }
function Initialize-Winget { Step 'winget'; return -not (Get-AppServiceState).Problem }
function Get-AutostartEntries { return @($global:Autostart | ForEach-Object { [pscustomobject]@{ Id = $_ } }) }
function Set-SystemTimeZone { param($Id) Step "time zone $Id"; Add-Result -Task 'Time zone' -Status OK }
function Sync-SystemClock { Step 'clock'; Add-Result -Task 'Clock sync' -Status OK }
function Install-Browser { param($Browser, $Hw) Step "browser $($Browser.Key)"; $global:Autostart += 'browser'; Add-Result -Task $Browser.Name -Status OK; return $true }
function Install-DriverItem { param($Item, [switch]$Silent) Step "driver $($Item.Title)"; $global:Autostart += 'driver'; Add-Result -Task "Driver: $($Item.Title)" -Status Failed -Detail 'made up' }
function Install-NewDeviceDrivers { param($Hw, $Known, $Monitors, $Category, [switch]$Silent) Step "new devices$(if ($Category) { " ($Category, not $($Known -join ' '))" })" }
function Get-DeviceInventory { param($Pnp) return [pscustomobject]@{ PnpId = 'DISPLAY\DEFAULT_MONITOR\1' } }
function Get-MonitorsWithoutDriver { param($Devices, $Cfg) if ($global:BareMonitors) { return $global:BareMonitors } }
function Add-MissingDeviceStep { param($Declined, $SupportUrl) }
function Invoke-NvidiaSetup { param($Options, $Settings, $Hw, $Official) $global:NvidiaOptions = $Options; Step "nvidia $($Options.DriverMethod)"; Add-Result -Task 'NVIDIA driver 582.78 (from nvidia.com)' -Status $global:NvidiaResult -Detail 'made up' }
function Test-NvidiaDriver { return $global:NvidiaResult -eq 'OK' }
function Install-WingetPackage { param($Id, $Name, $Source, $Scope, $Location, $App) Step "app $Name"; $global:Autostart += "app $Name"; $s = $(if ($Name -like 'Battle*') { 'Failed' } else { 'OK' }); Add-Result -Task $Name -Status $s -Detail 'made up'; return $s -eq 'OK' }
function Get-BrowserWindow { param($Title) return @() }
function Invoke-DiscordDebloat { param($Settings, [switch]$RemoveOverlay, [switch]$JustInstalled) Step "discord script, just installed $JustInstalled"; $script:Debloated['Discord'] = -not ($JustInstalled -and $global:DiscordLate) }
function Invoke-SpotifyDebloat { param($Settings) Step 'spotify script'; $script:Debloated['Spotify'] = $true }
function Install-OpenRgbAndPawnIo { param($Cfg) Step 'rgb' }
function Invoke-BrowserTweaks { param($Browser) Step "browser tweaks $($Browser.Key)" }
function Set-AfterburnerSettings { param($Cfg) Step 'afterburner' }
function Disable-ExitLagService { Step 'exitlag' }
function Disable-NewAutostarts { param([string[]]$Before, $Keep, $Apps) Step "autostart of $(@($Apps | ForEach-Object Name) -join ', ')"; $global:LeftOn = @($Before | Select-Object -Unique | Sort-Object) -join ', ' }
function Update-StoreApps { Step 'store' }
function Disable-DriveIndexing { param($Drive) Step 'indexing' }
'@
$main = [IO.File]::ReadAllText("$app\PostInstall.ps1")
$m = [regex]::Match($main, "(?m)^foreach \(\`$lib in 'Common'.*$")
if (-not $m.Success) { throw 'PostInstall.ps1 loads its libraries differently than this test expects' }
foreach ($k in @('customer', ". '$app\fakes.ps1'; . '$app\steps.ps1'"), @('dry', ". '$app\fakes.ps1'")) { [IO.File]::WriteAllText("$app\_$($k[0]).ps1", $main.Insert($m.Index + $m.Length, "`r`n$($k[1])")) }

$gtx = [pscustomobject]@{ Name = 'NVIDIA GeForce GTX 1080'; Vendor = 'NVIDIA'; PnpId = 'PCI\VEN_10DE&DEV_1B80&SUBSYS_85AA1043'; DriverProvider = ''; DriverVersion = ''; HasVendorDriver = $false }
$global:Hw = [pscustomobject]@{ BoardVendor = 'ASUS'; BoardManufacturer = 'ASUSTeK COMPUTER INC.'; BoardProduct = 'PRIME B650-PLUS'; BoardVersion = '1'; BiosVersion = '3067'; BiosDate = '2026-01-01'; SystemModel = 'ASUS System'; IsLaptop = $false; CpuName = 'AMD Ryzen 7 7800X3D'; CpuVendor = 'AMD'; CpuHasAvx2 = $true; RamGB = 32
    OsCaption = 'Windows 11'; OsBuild = '26300.1'; Gpus = @($gtx); HasNvidia = $true; NvidiaDriverOk = $false; HasAmdGpu = $false; NetDevices = @(); Devices = @(); MissingDevices = @(); LogitechGMice = @(); HasLogitechGMouse = $false; SamsungSsds = @(); HasSamsungSsd = $false }
$driver = [pscustomobject]@{ Title = 'Realtek Audio'; Version = '1.0'; Category = 'Audio'; Url = 'https://x/audio.zip'; Source = 'asus.com'; Targets = @(); Headers = @{}; Recommended = $true; Installed = '0.9'; Match = 'hardware ID'; Reason = 'Sound'; Devices = @('Sound'); Date = $null; Size = ''; AlsoChanges = @() }
$global:Catalog = [pscustomobject]@{ Items = @($driver); Status = [pscustomobject]@{ SupportUrl = 'https://www.asus.com/support/'; Message = ''; Ok = $true; Unchecked = @(); Uncovered = @(); UpToDate = @(); NotNeeded = @{} } }
$global:Official = [pscustomobject]@{ Version = '582.78'; Name = 'GeForce Security Update Driver'; Url = 'https://us.download.nvidia.com/x.exe'; Ended = $true }
$global:Desktop = "$W\Desktop"; [void][IO.Directory]::CreateDirectory($global:Desktop)
$global:Choices = [pscustomobject]@{ Drivers = @('https://x/audio.zip'); DriversSilent = $true; RescanDevices = $true; OpenSupportPage = $true; Browsers = @('chrome'); BrowserTweaks = $true
    Nvidia = [pscustomobject]@{ DriverMethod = 'Official'; DriveFileId = ''; DriveFileName = ''; OfficialVersion = '582.78'; OfficialUrl = 'https://us.download.nvidia.com/x.exe'; ControlPanel = $true; Profile = $true; App = $false }; AmdDriverPage = $false
    Apps = @('Discord', 'Battle.net', 'Razer Synapse 4', 'Steam'); TimeZoneId = 'W. Europe Standard Time'; SyncClock = $true; Rgb = $true; DiscordDebloat = $true; DiscordOverlay = $false; SpotifyDebloat = $true; AfterburnerSettings = $true; ExitLagService = $true; NoAutostart = $true; StoreUpdates = $true; DisableIndexing = $true; ShowChecklist = $true; Reboot = $false }
function Start-App {
    param([string]$Kind, [hashtable]$With = @{}, [switch]$OldPage, [string[]]$Off = @())
    $global:Trace = New-Object Collections.Generic.List[string]; $global:End = $null; $global:Off = @($Off); $global:Shortcuts = 0; $global:LeftOn = ''; $global:Autostart = @('mine')
    Get-ChildItem -LiteralPath $global:Desktop | Remove-Item -Force
    if ($OldPage) { Set-Content -LiteralPath "$global:Desktop\FoxOS - what is left.html" -Value 'last week' }
    $all = @(& "$app\_$Kind.ps1" -NoUpdate @With *>&1); $script:Exit = $LASTEXITCODE; $script:Said = ($all | Out-String -Width 4096)   # (as wide as it takes: GitHub's console has 80 columns)
    $script:Errors = @($all | Where-Object { $_ -is [Management.Automation.ErrorRecord] } | ForEach-Object { "$_ $($_.InvocationInfo.PositionMessage)" }) -join "`n"
    if ($env:ProgramData -ne "$W\data") { $global:Trace.Add("FORBIDDEN work folder in $env:ProgramData") }
    $script:Forbidden = @($global:Trace | Where-Object { $_ -like 'FORBIDDEN*' }) -join "`n"
}
