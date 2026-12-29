# "Tweaked" Windows: services for Store apps that are switched off, and devices that are switched off in Device Manager. Services, registry
# and answers are made up, nothing on this PC is changed.
. "$PSScriptRoot\lib\TestHelpers.ps1" -Name 'switchedoff'

# ---------------- made up: which services are off, whether Windows can list Store apps, and what its registry has
$script:Off = @(); $script:Lists = $true; $script:Asked = 0; $script:Written = @(); $script:Stuck = $false
function Get-ItemProperty {
    param($LiteralPath, $Path, $Name, $ErrorAction)
    if ($LiteralPath -match '\\Services\\(\w+)$') { return [pscustomobject]@{ Start = $(if ($script:Off -contains $Matches[1]) { 4 } else { 3 }) } }
    return Microsoft.PowerShell.Management\Get-ItemProperty @PSBoundParameters
}
function Get-Service { param($Name, $ErrorAction) $t = @{ AppXSvc = 'AppX Deployment Service (AppXSVC)'; ClipSVC = 'Client License Service (ClipSVC)'; InstallService = 'Microsoft Store Install Service'; StateRepository = 'State Repository Service' }[$Name]; if ($t) { [pscustomobject]@{ DisplayName = $t } } }
function Get-AppxPackage {
    param($Name = '*', $ErrorAction)
    $script:Asked++
    # As the real one: it throws, whatever -ErrorAction says.
    if (-not $script:Lists) { throw (New-Object Runtime.InteropServices.COMException "The service cannot be started, either because it is disabled or because it has no enabled devices associated with it.`r`nThe service cannot be started.", $script:Code) }
    foreach ($n in 'SpotifyAB.SpotifyMusic', 'Microsoft.WindowsStore') { if ($n -like $Name) { [pscustomobject]@{ Name = $n; Version = '1.2.0.0'; InstallLocation = 'C:\here' } } }
}
$there = "$script:Tmp\there"; [void][IO.Directory]::CreateDirectory($there); Set-Content -LiteralPath "$there\winget.exe" -Value 'x'
function Get-ChildItem {
    param($LiteralPath, $Path, $Filter, [switch]$File, [switch]$Directory, [switch]$Recurse, [switch]$Force, $ErrorAction)
    if ($LiteralPath -notlike '*\AppModel\Repository\Packages') { return Microsoft.PowerShell.Management\Get-ChildItem @PSBoundParameters }
    foreach ($p in @('SpotifyAB.SpotifyMusic_1.250.0.0_x64__zpdnekdrzrea0', $there), @('2414FC7A.Viber_1.0.0.0_x64__p61zvh252yqyr', "$script:Tmp\removed"), @('Microsoft.DesktopAppInstaller_1.9.1.0_x64__8wekyb3d8bbwe', "$script:Tmp\older"),
        @('Microsoft.DesktopAppInstaller_1.29.380.0_x64__8wekyb3d8bbwe', $there), @('NVIDIACorp.NVIDIAControlPanel_8.1.969.0_x64__56jybvy8sckqj', $there), @('Broken', '')) {
        $k = [pscustomobject]@{ PSChildName = $p[0]; Folder = $p[1] }; $k | Add-Member ScriptMethod GetValue { param($n) if ($n -eq 'PackageRootFolder') { $this.Folder } } -PassThru
    }
}
function State { param([string[]]$Off = @(), [bool]$Lists = $true, [int]$Code = 0x80070422) $script:Off = $Off; $script:Lists = $Lists; $script:Code = $Code; $script:AppServiceState = $null; $script:Asked = 0; Clear-Results }
$appx = 'the Windows service AppX Deployment Service (AppXSVC) is switched off'

# ---------------- does Windows' part for apps work?
State; Is 'all on' "$((Get-AppServiceState).Problem)|$(Get-StoreProblem)" '|'
[void](Get-AppServiceState); Is 'looked at once, not at every question' $script:Asked 1
State 'AppXSvc' $false; Is 'the service for app packages is off' "$((Get-AppServiceState).Problem) [$((Get-AppServiceState).Off)]" "$appx [AppXSvc]"
Is '... so the Store can''t install anything either' (Get-StoreProblem) $appx
State 'StateRepository' $false 0x8007042C; Is 'only the one it depends on is off: Windows calls the error something else' (Get-AppServiceState).Problem 'the Windows service State Repository Service (StateRepository) is switched off'
State 'AppXSvc'; Is 'off, but it still runs because the PC was not restarted yet' "$((Get-AppServiceState).Problem)|$((Get-AppServiceState).Off)" '|AppXSvc'
State 'AppXSvc', 'StateRepository' $false; Is 'both are off' (Get-AppServiceState).Problem 'these Windows services are switched off: AppX Deployment Service (AppXSVC), State Repository Service (StateRepository)'
State @() $false; Is 'on again, but not restarted since' "$((Get-AppServiceState).Problem) [$((Get-AppServiceState).Off)]" 'a Windows service for apps (AppXSVC) only starts again after a restart of the PC []'
State @() $false 0x8007042C; Ok '... the one it depends on' ((Get-AppServiceState).Problem -like '*only starts again after a restart*')
State @() $false 0x80073CF9; Is 'another error is no switched-off service' (Get-AppServiceState).Problem ''
State 'InstallService', 'LicenseManager'; Is 'only the Store is off: winget works' "$((Get-AppServiceState).Problem)|$(Get-StoreProblem)" '|these Windows services are switched off: Microsoft Store Install Service (InstallService), LicenseManager'
State 'wuauserv', 'BITS', 'UsoSvc'; Is 'Windows Update off: the Store works all the same' (Get-StoreProblem) ''

# ---------------- which Store apps are there: from Windows, else from its registry
State; Is 'from Windows' (@(Get-StoreApps) -join ' ') 'SpotifyAB.SpotifyMusic Microsoft.WindowsStore'
$names = 'SpotifyAB.SpotifyMusic Microsoft.DesktopAppInstaller NVIDIACorp.NVIDIAControlPanel'
State 'AppXSvc' $false; Is 'from the registry, without what is only left there' (@(Get-StoreApps) -join ' ') $names
Is '... one of them' (@(Get-StoreApps -Name 'NVIDIACorp.NVIDIAControlPanel') -join ' ') 'NVIDIACorp.NVIDIAControlPanel'
Is '... and without a word in red' (@(& { Get-StoreApps; Get-InstalledApps -Apps @([pscustomobject]@{ Name = 'Spotify'; Appx = '^SpotifyAB\.SpotifyMusic$' }) } 2>&1 | Where-Object { $_ -is [Management.Automation.ErrorRecord] }).Count) 0
State @() $false 0x80073CF9; Is 'Windows can''t tell for another reason: the registry too' (@(Get-StoreApps) -join ' ') $names
State 'AppXSvc' $false
function Get-UninstallEntries { return @() }
Is 'installed apps are still recognized' (@(Get-InstalledApps -Apps @(@('Spotify', '^SpotifyAB\.SpotifyMusic$'), @('Viber', 'Viber'), @('NanaZip', 'NanaZip') | ForEach-Object { [pscustomobject]@{ Name = $_[0]; Appx = $_[1] } })) -join ' ') 'Spotify'
$local = $env:LOCALAPPDATA; $env:LOCALAPPDATA = "$script:Tmp\nobody"; function Get-Command { param($Name, $ErrorAction) }
$account = ${function:Test-AlwaysAdmin}; function Test-AlwaysAdmin { return $true }   # (a normal account: Traps.Tests.ps1)
$script:WingetExe = $null; Is 'winget is never started from a folder the registry names: every program of the account can write there' (Get-WingetPath) ''
State; $real = ${function:Get-AppxPackage}
function Get-AppxPackage { param($Name, $ErrorAction) foreach ($v in '1.9.1.0', '1.29.380.0', '1.3.0.0') { [pscustomobject]@{ Name = $Name; Version = $v; InstallLocation = $(if ($v -eq '1.29.380.0') { $there } else { "$script:Tmp\old" }) } } }
Is '... from the one Windows names: the newest version' (Get-WingetPath) "$there\winget.exe"; $script:WingetExe = $null; Set-Item function:Get-AppxPackage $real
Set-Item function:Test-AlwaysAdmin $account
$env:LOCALAPPDATA = $local; Remove-Item function:Get-Command

# ---------------- installing: not even tried when it can't work, and the reason is named
function Get-WingetPath { return 'C:\winget.exe' }
function Test-WingetInstalled { param($Id) $script:Steps += 'list'; return $false }
function Start-Process { param($FilePath, $ArgumentList) $script:Steps += 'START'; throw 'started' }
function Get-InstalledApps { param($Apps) return @($Apps | ForEach-Object Name | Where-Object { $_ -eq 'Here' }) }
function Install { param($Name, $Source = 'winget', $Id = 'x.y') Clear-Results; $script:Steps = @(); try { $r = Install-WingetPackage -Id $Id -Name $Name -Source $Source -App ([pscustomobject]@{ Name = $Name; Url = 'https://x/' }) 6>$null } catch { $r = "$_" }; return "$r $($script:Steps -join ',') $(if ($script:Results.Count) { "$(Get-ResultText) $($script:Results[0].Url)" })".Trim() }
State 'AppXSvc' $false
Is 'winget can''t install a normal app' (Install 'Steam') "False  Failed Steam: winget can't install it: $appx https://x/"
Is '... one that is there is no failure' (Install 'Here') 'True  Skipped Here: already installed'
Ok 'winget is not prepared, downloaded or repaired either' (-not (Initialize-Winget))
State 'AppXSvc'; Is 'off, but it still runs: winget works for now' "$(Initialize-Winget) $(Install 'Steam')" 'True started list,START'
State 'InstallService'
Is 'the Store is off: a normal app is installed' (Install 'Steam') 'started list,START'
Is '... an ordinary installer that the Store lists as well' (Install 'Magician' 'msstore' 'XPDDT99J9GKB5C') 'started list,START'
Is '... a Store app is tried: on another Windows it may work' (Install 'NVIDIA Control Panel' 'msstore' '9NF8H0H7WMLT') 'started list,START'
Ok 'winget itself is fine' (Initialize-Winget)
State 'ClipSVC'; Is 'the license service is off: winget would wait forever, so a Store app is not even tried' (Install 'NVIDIA Control Panel' 'msstore' '9NF8H0H7WMLT') "False  Failed NVIDIA Control Panel: winget can't install it: the Windows service Client License Service (ClipSVC) is switched off https://x/"
Is '... everything else is' (Install 'Steam') 'started list,START'
State 'InstallService'
Clear-Results; Update-StoreApps 6>$null; Is 'Store updates: left out, with the reason' (Get-ResultText) "Skipped Microsoft Store app updates (guide step 10): the Microsoft Store can't install anything on this PC: the Windows service Microsoft Store Install Service (InstallService) is switched off"

# ---------------- the question at the start
function Set-ItemProperty { param($LiteralPath, $Name, $Value, $Type, $ErrorAction) $n = Split-Path $LiteralPath -Leaf; $script:Written += "$n $Name=$Value $Type"; if (-not $script:Stuck) { $script:Off = @($script:Off | Where-Object { $_ -ne $n }) } }
function Show-WaitWindow { param($Title, $Text, $Ok, $Skip, $Minutes) $script:Window = "$Ok / $Skip"; $script:Text = $Text; return $script:Yes }
function Ask { param([bool]$Yes = $true, [hashtable]$With = @{}) $script:Yes = $Yes; $script:Window = ''; $script:Text = ''; $script:Written = @(); $r = Request-AppServices @With 6>&1; $script:Log = @($r | Where-Object { $_ -isnot [bool] }) -join "`n"; return "$(@($r | Where-Object { $_ -is [bool] })) [$script:Window] $($script:Written -join ', ')".Trim() }
State; Is 'nothing is off: no question' (Ask) 'False []'
State 'InstallService', 'wuauserv'; Is 'only the Store is off: the owner''s choice, no question' (Ask -With @{ NvidiaCard = $true }) 'False []'
State 'AppXSvc' $false; Is 'yes: switched on, and the PC has to be restarted' (Ask) 'True [Switch on and restart / Go on without it] AppXSvc Start=3 DWord'
Ok '... the window names the service, what doesn''t work and what happens' ($script:Text -like "The Windows service AppX Deployment Service (AppXSVC) is switched off, probably by a tweak. Without it, winget can't install any app, and the NVIDIA Control Panel*Switch it on again?*restart*open FoxOS Post-Install again.")
State 'AppXSvc'; Is 'off, but it still runs: asked now, not found out in the middle of the run' (Ask) 'True [Switch on and restart / Go on without it] AppXSvc Start=3 DWord'
Ok '... no word of a black screen: Windows starts without it' ($script:Text -notmatch 'black screen')
State 'StateRepository'; Is 'the one Windows itself needs, right after the tweak' (Ask) 'True [Switch on and restart / Go on without it] StateRepository Start=3 DWord'
Ok '... the window warns before the restart, and says it in a proper sentence' ($script:Text -like "*other Store apps can't be installed. After the next restart, Windows may even show only a black screen. Drivers don't need it.*Switch it on again?*")
State 'AppXSvc', 'StateRepository'; [void](Ask -With @{ NoAsking = $true }); Ok '... the log does it when nobody is asked' ($script:Log -match '\[!\] These Windows services are switched off: .*Without them, .*black screen\.')
State 'StateRepository' $false 0x8007042C; [void](Ask); Ok '... but not when Windows has started without it' ($script:Text -notmatch 'black screen')
State 'AppXSvc', 'ClipSVC' $false; Is 'the license service along with it' (Ask) 'True [Switch on and restart / Go on without them] AppXSvc Start=3 DWord, ClipSVC Start=3 DWord'
State 'AppXSvc' $false; Is 'no: nothing is changed' (Ask $false) 'False [Switch on and restart / Go on without it]'
Is '... the log says what is off' ($script:Log -like "*``[!``] The Windows service AppX Deployment Service (AppXSVC) is switched off. Without it, winget can't install any app*") $true
State 'AppXSvc' $false; Is 'nobody there to answer: only the log' (Ask -With @{ NoAsking = $true }) 'False []'
$script:IsDryRun = $true; State 'AppXSvc' $false; Is 'dry run: only the log' (Ask) 'False []'; $script:IsDryRun = $false
State @() $false; Is 'on again, only the restart is missing' (Ask) 'True [Restart now / Go on without it]'
State 'ClipSVC'; Is 'only the license service, with an NVIDIA card' (Ask -With @{ NvidiaCard = $true }) 'True [Switch on and restart / Go on without it] ClipSVC Start=3 DWord'
Ok '... winget works, so that is not what the window says' ($script:Text -notmatch 'winget' -and $script:Text -match 'don''t start')
State 'ClipSVC'; Is '... without one it is not worth a question' (Ask) 'False []'
$script:Stuck = $true; State 'AppXSvc' $false; Is 'Windows doesn''t let the change through: no restart' (Ask) 'False [Switch on and restart / Go on without it] AppXSvc Start=3 DWord'
Ok '... and the log says so' ($script:Log -match "Couldn't switch it on: AppXSvc is still switched off"); $script:Stuck = $false

# ---------------- what the last page tells to do
function Steps { param($Task, $Detail) return (@(Get-ResultSteps -Results @([pscustomobject]@{ Task = $Task; Status = 'Failed'; Detail = $Detail; Url = 'https://x/'; Tab = 'Apps' }) -HelpUrl 'https://help')[0].Details) }
State 'AppXSvc' $false
$t = Steps 'Steam' "winget can't install it: $appx"
Ok 'an app: switch the service on first, then tick it again, or by hand' ($t -match '1\. Open FoxOS Post-Install again and click "Switch on and restart"' -and $t -match '2\. After the restart open it once more, tick "Steam" on the Apps tab and press Start\.' -and $t -match '3\. If it doesn.t work again, get it by hand: https://x/')
Ok 'winget itself: not to the Store, which can''t help' ((Steps 'winget' "it can't install anything: $appx") -notmatch 'Microsoft Store, search')
Ok 'another failure keeps its own advice' ((Steps 'Discord' 'the drive is full') -match 'once more on the Apps tab')
State; Ok 'nothing is off: the advice for winget is App Installer' ((Steps 'winget' 'x') -match 'App Installer')

# ---------------- devices that somebody has switched off in Device Manager
function One { param($Name, $Id, $Code) [pscustomobject]@{ Name = $Name; PNPDeviceID = $Id; HardwareID = @(($Id -split '\\')[0..1] -join '\'); CompatibleID = @(); ConfigManagerErrorCode = $Code; PNPClass = 'Net' } }
$pnp = [pscustomobject]@{ Signed = @{}; Pnp = @((One 'Intel Ethernet' 'PCI\VEN_8086&DEV_15F3\1' 0), (One 'Realtek Wi-Fi' 'PCI\VEN_10EC&DEV_C852\2' 22), (One 'No driver yet' 'PCI\VEN_1022&DEV_1649\3' 28), (One 'Made by a program' 'ROOT\NET\0000' 22)) }
Is 'not looked at when switched off' (@(Get-DeviceInventory -Pnp $pnp | ForEach-Object Name) -join ', ') 'Intel Ethernet, No driver yet'
Is '... but named, without what programs have made' (@(Get-DeviceInventory -Pnp $pnp -SwitchedOff | ForEach-Object Name) -join ', ') 'Realtek Wi-Fi'
$hw = [pscustomobject]@{ BoardManufacturer = 'x'; Gpus = @(); NetDevices = @(); MissingDevices = @(); SwitchedOff = @('Realtek Wi-Fi', 'Sound') }
Ok '... in the log' ((Write-HardwareSummary -Hw $hw 6>&1 | Out-String -Width 500) -match "Switched off in Device Manager, so their drivers aren't looked at: Realtek Wi-Fi, Sound")
$hw.SwitchedOff = @(); Ok 'nothing is switched off: not a word about it' ((Write-HardwareSummary -Hw $hw 6>&1 | Out-String -Width 500) -notmatch 'Switched off')

Complete-Tests
