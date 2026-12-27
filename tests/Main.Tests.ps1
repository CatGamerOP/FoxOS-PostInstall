# The app as a whole: PostInstall.ps1 runs from start to end with made-up hardware and answers, once as a customer's run and once as a
# dry run, and Install.ps1 builds an image folder. Whatever would change this PC is replaced and must not even be called.
. "$PSScriptRoot\lib\TestHelpers.ps1" -Name 'main' -NoApp
$W = $script:Tmp
$libs = @(Get-ChildItem -LiteralPath "$script:AppDir\lib" -Filter *.ps1)

# ---------------- every function that is called exists, with the parameters it is given
function Get-Ast { param($File) return [Management.Automation.Language.Parser]::ParseFile($File, [ref]$null, [ref]$null) }
function Get-Functions {
    param([string[]]$Files)
    $h = @{}
    foreach ($f in $Files) {
        foreach ($d in (Get-Ast $f).FindAll({ $args[0] -is [Management.Automation.Language.FunctionDefinitionAst] }, $true)) {
            $h[$d.Name] = @(@($d.Parameters) + @($d.Body.ParamBlock.Parameters) | Where-Object { $_ } | ForEach-Object { $_.Name.VariablePath.UserPath })
        }
    }
    return $h
}
$common = 'Verbose', 'Debug', 'ErrorAction', 'WarningAction', 'ErrorVariable', 'WarningVariable', 'OutVariable', 'OutBuffer'
function Get-WrongCalls {
    param([string]$File, [hashtable]$Known)
    foreach ($c in (Get-Ast $File).FindAll({ $args[0] -is [Management.Automation.Language.CommandAst] }, $true)) {
        $name = $c.GetCommandName(); if (-not $name) { continue }
        $at = "$(Split-Path $File -Leaf):$($c.Extent.StartLineNumber)"
        if ($Known.ContainsKey($name)) {
            foreach ($p in $c.CommandElements | Where-Object { $_ -is [Management.Automation.Language.CommandParameterAst] }) {
                $fits = @(@($Known[$name]) + $common | Where-Object { $_ -like "$($p.ParameterName)*" })
                if (-not $fits) { "$at $name has no -$($p.ParameterName)" }
            }
        } elseif (-not (Get-Command $name -ErrorAction SilentlyContinue)) { "$at $name does not exist" }
    }
}
foreach ($s in @('PostInstall.ps1', $libs.BaseName), @('Install.ps1', @('Common', 'Setup'))) {
    $text = [IO.File]::ReadAllText("$script:AppDir\$($s[0])")
    $loads = @([regex]::Matches([regex]::Match($text, "(?m)^foreach \(\`$lib in ([^)]+)\)").Groups[1].Value, "'(\w+)'") | ForEach-Object { $_.Groups[1].Value })
    Is "$($s[0]) loads what it needs" (($loads | Sort-Object) -join ' ') (($s[1] | Sort-Object) -join ' ')
    $known = Get-Functions -Files @($loads | ForEach-Object { "$script:AppDir\lib\$_.ps1" })
    foreach ($f in (Get-Functions "$script:AppDir\$($s[0])").GetEnumerator()) { $known[$f.Key] = $f.Value }
    $files = @("$script:AppDir\$($s[0])") + @(if ($s[0] -eq 'Install.ps1') { "$script:AppDir\lib\Setup.ps1" } else { $libs.FullName })
    Is "$($s[0]): every call fits" (@($files | ForEach-Object { Get-WrongCalls $_ $known }) -join "`n") ''
}
if (Test-Path -LiteralPath "$script:Repo\.git") { Is 'the release (made from git) would have every file' (@(& git.exe -C $script:Repo ls-files --others -- PostInstall) -join ', ') '' }

# ---------------- the main script with everything around it made up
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
function Get-WebJson { param($Url) if ($Url -notlike '*/rustdesk/*') { throw "a test asked for $Url" }; return [pscustomobject]@{ tag_name = '1.5.5'; assets = @([pscustomobject]@{ name = 'rustdesk-1.5.5-x86_64.msi'; browser_download_url = 'https://x/rustdesk.msi' }) } }
function Get-ExistingWebFiles { param($Urls) return @($Urls)[0] }
function Get-HardwareInfo { return $global:Hw }
function Get-DriverCatalog { param($Hw, [switch]$Offline) return $global:Catalog }
function Get-NvidiaCardDriver { param($PnpId, $Build) return $global:Official }
function Get-NvidiaDriveDrivers { param($FolderId) if ($global:DriveFails) { throw 'busy' }; return @([pscustomobject]@{ Id = 'd1'; Name = '621.35 Game Ready.exe'; Version = '621.35'; Studio = $false; Label = '621.35 Game Ready' }) }
function Get-TimeZoneFromIp { return [pscustomobject]@{ Iana = 'Europe/Berlin'; WindowsId = 'W. Europe Standard Time' } }
function Test-WingetInstalled { param($Id) return $false }
function Get-WingetPath { return 'C:\nowhere\winget.exe' }
function Get-ConsoleUserDesktop { return $global:Desktop }
'@
# For the run of a customer: every step that would install something only leaves its mark and a result.
Set-Content -LiteralPath "$app\steps.ps1" -Encoding ASCII -Value @'
function Step { param($What) $global:Trace.Add("$What [$script:Tab]") }
function Initialize-Gui { param($Theme) }
function Show-PostInstallGui { param($Hw, $Catalog, $Apps, $Settings, $DetectedTimeZone, $Online, $NvidiaDrivers, $NvidiaUnfit, [switch]$NvidiaListFailed, $NvidiaOfficial, $InstalledApps, $RgbInstalled, $SnapshotDir) $global:Trace.Add("window: $(@($NvidiaDrivers).Count) FoxOS drivers, $NvidiaUnfit unfit, failed $NvidiaListFailed, own $($NvidiaOfficial.Version)"); return $global:Choices }
function Show-FinishWindow { param($Results, $ManualSteps, $RebootNeeded, $Title, $LogFile, $Credits, $Report, $StepsFile, $SnapshotDir) $global:End = @{ Results = $Results; Steps = $ManualSteps; Report = $Report; File = $StepsFile }; return 'Close' }
function Get-InstalledApps { param($Apps) return @() }
function Get-RgbToolsInstalled { return [pscustomobject]@{ OpenRgb = $false; PawnIo = $false; OpenRgbServiceOn = $false } }
function Remove-StalePortableShortcut { param($Apps) }
function Initialize-Winget { Step 'winget'; return $true }
function Get-AutostartEntries { return @($global:Autostart | ForEach-Object { [pscustomobject]@{ Id = $_ } }) }
function Set-SystemTimeZone { param($Id) Step "time zone $Id"; Add-Result -Task 'Time zone' -Status OK }
function Sync-SystemClock { Step 'clock'; Add-Result -Task 'Clock sync' -Status OK }
function Install-Browser { param($Browser, $Hw) Step "browser $($Browser.Key)"; $global:Autostart += 'browser'; Add-Result -Task $Browser.Name -Status OK; return $true }
function Install-DriverItem { param($Item, [switch]$Silent) Step "driver $($Item.Title)"; $global:Autostart += 'driver'; Add-Result -Task "Driver: $($Item.Title)" -Status Failed -Detail 'made up' }
function Install-NewDeviceDrivers { param($Hw, $Known, [switch]$Silent) Step 'new devices' }
function Add-MissingDeviceStep { param($Declined, $SupportUrl) }
function Invoke-NvidiaSetup { param($Options, $Settings, $Hw) Step "nvidia $($Options.DriverMethod)"; Add-Result -Task 'NVIDIA driver 582.78 (from nvidia.com)' -Status $global:NvidiaResult -Detail 'made up' }
function Test-NvidiaDriver { return $global:NvidiaResult -eq 'OK' }
function Install-WingetPackage { param($Id, $Name, $Source, $Scope, $Location, $App) Step "app $Name"; $global:Autostart += "app $Name"; $s = $(if ($Name -like 'Battle*') { 'Failed' } else { 'OK' }); Add-Result -Task $Name -Status $s -Detail 'made up'; return $s -eq 'OK' }
function Get-BrowserWindow { param($Title) return @() }
function Invoke-DiscordDebloat { param($Settings, [switch]$RemoveOverlay, [switch]$JustInstalled) Step "discord script, just installed $JustInstalled"; $script:Debloated['Discord'] = -not ($JustInstalled -and $global:DiscordLate) }
function Invoke-SpotifyDebloat { param($Settings) Step 'spotify script'; $script:Debloated['Spotify'] = $true }
function Install-OpenRgbAndPawnIo { param($Cfg) Step 'rgb' }
function Invoke-BrowserTweaks { param($Browser) Step "browser tweaks $($Browser.Key)" }
function Set-AfterburnerSettings { param($Cfg) Step 'afterburner' }
function Disable-ExitLagService { Step 'exitlag' }
function Disable-NewAutostarts { param([string[]]$Before, $Keep) Step 'autostart'; $global:LeftOn = @($Before | Select-Object -Unique | Sort-Object) -join ', ' }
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
$driver = [pscustomobject]@{ Title = 'Realtek Audio'; Version = '1.0'; Category = 'Audio'; Url = 'https://x/audio.zip'; Source = 'asus.com'; Targets = @(); Headers = @{}; Recommended = $true }
$global:Catalog = [pscustomobject]@{ Items = @($driver); Status = [pscustomobject]@{ SupportUrl = 'https://www.asus.com/support/'; Message = ''; Ok = $true; Unchecked = @() } }
$global:Official = [pscustomobject]@{ Version = '582.78'; Name = 'GeForce Security Update Driver'; Url = 'https://us.download.nvidia.com/x.exe'; Ended = $true }
$global:Desktop = "$W\Desktop"; [void][IO.Directory]::CreateDirectory($global:Desktop)
$global:Choices = [pscustomobject]@{ Drivers = @('https://x/audio.zip'); DriversSilent = $true; RescanDevices = $true; OpenSupportPage = $true; Browsers = @('chrome'); BrowserTweaks = $true
    Nvidia = [pscustomobject]@{ DriverMethod = 'Official'; DriveFileId = ''; DriveFileName = ''; OfficialVersion = '582.78'; OfficialUrl = 'https://us.download.nvidia.com/x.exe'; ControlPanel = $true; Profile = $true; App = $false }; AmdDriverPage = $false
    Apps = @('Discord', 'Battle.net', 'Razer Synapse 4', 'Steam'); TimeZoneId = 'W. Europe Standard Time'; SyncClock = $true; Rgb = $true; DiscordDebloat = $true; DiscordOverlay = $false; SpotifyDebloat = $true; AfterburnerSettings = $true; ExitLagService = $true; NoAutostart = $true; StoreUpdates = $true; DisableIndexing = $true; ShowChecklist = $true; Reboot = $false }
function Start-App {
    param([string]$Kind, [hashtable]$With = @{}, [switch]$OldPage)
    $global:Trace = New-Object Collections.Generic.List[string]; $global:End = $null; $global:LeftOn = ''; $global:Autostart = @('mine')
    Get-ChildItem -LiteralPath $global:Desktop | Remove-Item -Force
    if ($OldPage) { Set-Content -LiteralPath "$global:Desktop\FoxOS - what is left.html" -Value 'last week' }
    $all = @(& "$app\_$Kind.ps1" -NoUpdate @With *>&1)
    $script:Errors = @($all | Where-Object { $_ -is [Management.Automation.ErrorRecord] } | ForEach-Object { "$_ $($_.InvocationInfo.PositionMessage)" }) -join "`n"
    $script:Forbidden = @($global:Trace | Where-Object { $_ -like 'FORBIDDEN*' }) -join "`n"
}
$titles = { @($global:End.Steps | ForEach-Object Title) }

# ---- a customer with a GTX 1080: the driver and Battle.net fail, NVIDIA's installer is closed too early, Discord is slow
$global:NvidiaResult = 'Failed'; $global:DiscordLate = $true; $global:DriveFails = $false
Start-App 'customer'
Is 'customer: no errors' $script:Errors ''
Is 'customer: nothing is done behind the back of this test' $script:Forbidden ''
Is 'customer: every step once and in order, with the tab its box is on' ($global:Trace -join "`n") (@('window: 0 FoxOS drivers, 1 unfit, failed False, own 582.78', 'winget []', 'time zone W. Europe Standard Time [System & Tweaks]', 'clock [System & Tweaks]', 'browser chrome [Browser]', 'driver Realtek Audio [Drivers]', 'new devices [Drivers]', 'nvidia Official [GPU]',
        'app Discord [Apps]', 'discord script, just installed True [System & Tweaks]', 'app Steam [Apps]', 'app Battle.net [Apps]', 'app Razer Synapse 4 [Apps]', 'rgb [System & Tweaks]', 'browser tweaks chrome [Browser]', 'discord script, just installed False [System & Tweaks]', 'spotify script [System & Tweaks]',
        'afterburner [System & Tweaks]', 'exitlag [System & Tweaks]', 'autostart [System & Tweaks]', 'store [System & Tweaks]', 'indexing [System & Tweaks]') -join "`n")
Is 'customer: what drivers start with Windows stays on, what browser and apps start does not' $global:LeftOn 'driver, mine'
$t = & $titles
Ok "customer: a step for each failure ($($t.Count) steps)" ($t -contains "Driver: Realtek Audio didn't work" -and $t -contains "Battle.net didn't work" -and $t -contains "NVIDIA driver 582.78 (from nvidia.com) didn't work")
Ok 'customer: not sent to a folder where no driver supports the card' (-not ($t -like '*Google Drive*'))
Ok 'customer: login steps only for what is there' ($t -contains 'Discord: log in and turn off the in-game overlay (User Settings > Game Overlay)' -and -not ($t -like 'Battle.net: log in*'))
Ok 'customer: the page is on the Desktop' ($global:End.File -eq "$W\Desktop\FoxOS - what is left.html" -and (Get-Content -LiteralPath $global:End.File -Raw -Encoding UTF8) -match 'Battle\.net didn')
Ok 'customer: the report has the version and took a minute, not half a day' ($global:End.Report -match "FoxOS Post-Install $([regex]::Escape((Get-Content -LiteralPath "$app\version.txt" -Raw).Trim())), " -and $global:End.Report -match 'took 1 min')

# ---- the same with the checklist box unticked, all fine except Battle.net
$global:NvidiaResult = 'OK'; $global:DiscordLate = $false; $global:Choices.ShowChecklist = $false
Start-App 'customer'; $t = & $titles
Is 'checklist unticked: failures and logins still show, the settings do not' ($script:Errors + (($t | Where-Object { $_ -like 'Step *' -or $_ -notmatch "didn't work|log in|support page|Finish" }) -join ', ')) ''
Ok '... among them Battle.net' ($t -contains "Battle.net didn't work")
Ok 'Discord was ready: its script ran once' (@($global:Trace -like 'discord script*').Count -eq 1)
$global:Choices.ShowChecklist = $true; $global:Choices.Nvidia.DriverMethod = 'Skip'; $global:NvidiaResult = 'Skipped'
Start-App 'customer'; $t = & $titles
Ok "driver left out on purpose: the step names NVIDIA's site" (@($t -like "Step 4: Install the NVIDIA driver 582.78 from nvidia.com*").Count -eq 1)
$global:DriveFails = $true; Start-App 'customer'; Ok 'the Google Drive folder cannot be read: the window is told' ($global:Trace[0] -eq 'window: 0 FoxOS drivers, 0 unfit, failed True, own 582.78'); $global:DriveFails = $false

# ---- without internet: nothing that needs it, and no errors
$global:Offline = $true; $global:Choices.Nvidia.DriverMethod = 'Drive'; $global:NvidiaResult = 'Manual'
Start-App 'customer'
Is 'offline: no errors' $script:Errors ''
Ok 'offline: neither winget nor the Store is asked' (-not @($global:Trace | Where-Object { $_ -match '^(winget|store|clock) ' }).Count)
Ok 'offline: the window has nothing to offer for NVIDIA' ($global:Trace[0] -eq 'window: 0 FoxOS drivers, 0 unfit, failed False, own ')
$global:Offline = $false
# ---- a small second run with nothing left: an old page on the Desktop doesn't go on claiming otherwise
$few = $global:Choices | ConvertTo-Json -Depth 5 | ConvertFrom-Json
$few.Drivers = @(); $few.Apps = @('7-Zip'); $few.Browsers = @(); $few.OpenSupportPage = $false; $few.ShowChecklist = $false; $few.Nvidia.DriverMethod = 'Skip'; $few.Nvidia.ControlPanel = $false; $few.Nvidia.Profile = $false
$all = $global:Choices; $global:Choices = $few
Start-App 'customer'; Is 'nothing left: no page is made' "steps $($global:End.Steps.Count), page '$($global:End.File)', on the Desktop $(@(Get-ChildItem -LiteralPath $global:Desktop).Count)" "steps 0, page '', on the Desktop 0"
Start-App 'customer' -OldPage; Ok 'nothing left: an old page is brought up to date' ((Get-Content -LiteralPath "$W\Desktop\FoxOS - what is left.html" -Raw) -match 'Nothing\. Have fun!')
$global:Choices = $all

# ---------------- a dry run with everything ticked: the real steps, and none of them may touch the PC
$drive = $env:SystemDrive; $env:SystemDrive = "$W\drive"   # should the indexing step ever forget that this is a dry run
$apps = @(Get-Content -LiteralPath "$app\config\apps.json" -Raw -Encoding UTF8 | ConvertFrom-Json); $set = Get-Content -LiteralPath "$app\config\settings.json" -Raw -Encoding UTF8 | ConvertFrom-Json
$global:Choices.Apps = @($apps | ForEach-Object { $_ } | ForEach-Object Name); $global:Choices.Browsers = @($set.Browsers | ForEach-Object Key)
foreach ($method in 'Official', 'Drive', 'NVCleanstall') {
    $global:Choices.Nvidia.DriverMethod = $method; $global:Choices.Nvidia.App = $true
    $global:Choices | ConvertTo-Json -Depth 5 | Set-Content -LiteralPath "$W\choices.json" -Encoding UTF8
    Start-App 'dry' @{ DryRun = $true; SelectionFile = "$W\choices.json" }
    Is "dry run ($method): no errors" $script:Errors ''
    Is "dry run ($method): changes nothing" $script:Forbidden ''
    Ok "dry run ($method): no page on the Desktop" (@(Get-ChildItem -LiteralPath "$W\Desktop").Count -eq 0)
}
$log = Get-Content -LiteralPath (Get-ChildItem -LiteralPath "$W\data\FoxOS-PostInstall\Logs" -Filter *.log | Sort-Object LastWriteTime | Select-Object -Last 1).FullName -Encoding UTF8
$result = @($log | Where-Object { $_ -match '^\[[\d:]+\] .{4}(OK|Skipped|Failed|Manual)  +\S' })
Ok "dry run: a result for every app and browser ($($result.Count))" ($result.Count -ge $global:Choices.Apps.Count + $global:Choices.Browsers.Count)
Is 'dry run: nothing failed' (@($result | Where-Object { $_ -match '\] .{4}Failed' -and $_ -notmatch 'profile import' }) -join "`n") ''   # the profile lies in the FoxOS folders, which aren't here

$env:SystemDrive = $drive

# ---------------- Install.ps1 for an image: all files, and a shortcut that starts the app as administrator
$image = "$W\image (1)"; [void][IO.Directory]::CreateDirectory($image)
$out = @(& powershell.exe -NoProfile -ExecutionPolicy Bypass -File "$script:AppDir\Install.ps1" -ImageRoot $image 2>&1); $code = $LASTEXITCODE
$to = "$image\Program Files\FoxOS Post-Install"
$want = @(Get-ChildItem -LiteralPath $script:AppDir -Recurse -File | ForEach-Object { $_.FullName.Substring($script:AppDir.Length + 1) } | Sort-Object); $have = @(Get-ChildItem -LiteralPath $to -Recurse -File -ErrorAction SilentlyContinue | ForEach-Object { $_.FullName.Substring($to.Length + 1) } | Sort-Object)
Is 'image: every file is there' "$code $($have -join ' ')" "0 $($want -join ' ')"
$lnk = "$image\Users\Public\Desktop\FoxOS Post-Install.lnk"; $s = (New-Object -ComObject WScript.Shell).CreateShortcut($lnk)
$final = Join-Path $(if ($env:ProgramW6432) { $env:ProgramW6432 } else { $env:ProgramFiles }) 'FoxOS Post-Install'
Ok 'image: the shortcut starts the app from Program Files, as administrator' ((Test-Path -LiteralPath $lnk) -and $s.Arguments -like "*-File `"$final\PostInstall.ps1`"" -and ([IO.File]::ReadAllBytes($lnk)[0x15] -band 0x20))
& powershell.exe -NoProfile -ExecutionPolicy Bypass -File "$script:AppDir\Install.ps1" -ImageRoot "$W\not there" 2>&1 | Out-Null
Is 'image: a folder that does not exist is an error' $LASTEXITCODE 1

Complete-Tests
