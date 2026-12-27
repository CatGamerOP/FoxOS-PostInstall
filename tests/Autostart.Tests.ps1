# Installed apps that start with Windows: found, named as customers know them, and switched off - but only those of the apps that were
# picked, and not what belongs to Windows, a driver, a mouse or keyboard, or somebody else. What is changed can be undone. The registry is
# only read; what would be written there is caught.
. "$PSScriptRoot\lib\TestHelpers.ps1" -Name 'autostart'
$realUninstall = ${function:Get-UninstallEntries}

# ---------------- this PC's entries
$list = @(Get-AutostartEntries)
Ok "autostart entries are read ($($list.Count))" (@($list | Where-Object { -not $_.Id -or -not $_.Switch }).Count -eq 0)
$notepad = "$env:windir\System32\notepad.exe"   # its product name, "Microsoft Windows Operating System", is too long to be a name
Is 'name of a program' (Get-AutostartTitle ([pscustomobject]@{ Name = 'x'; Command = '"' + $notepad + '" /a' })) (Get-Item -LiteralPath $notepad).VersionInfo.FileDescription
Is 'unknown program: the name of the entry' (Get-AutostartTitle ([pscustomobject]@{ Name = 'EADM'; Command = '"C:\nowhere\x.exe" -silent' })) 'EADM'
Is 'spelled like its folder' (Get-AutostartTitle ([pscustomobject]@{ Name = 'exitlag'; Command = 'C:\nowhere\ExitLag\exitlag_autostart.exe --minimized' })) 'ExitLag'
Add-Type -OutputAssembly (Join-Path $script:Tmp 'Named.exe') -OutputType WindowsApplication -TypeDefinition '[assembly: System.Reflection.AssemblyProduct("Discord - https://discord.com/")] public class P { public static void Main() { } }'
Is 'a name with a web address' (Get-AutostartTitle ([pscustomobject]@{ Name = 'x'; Command = '"' + (Join-Path $script:Tmp 'Named.exe') + '" --checkInstall' })) 'Discord'
# Discord starts through its updater, which calls itself "Update".
Add-Type -OutputAssembly (Join-Path $script:Tmp 'Update.exe') -OutputType WindowsApplication -TypeDefinition '[assembly: System.Reflection.AssemblyProduct("Update")] [assembly: System.Reflection.AssemblyTitle("Update")] public class P { public static void Main() { } }'
Is 'an updater: the name of the entry' (Get-AutostartTitle ([pscustomobject]@{ Name = 'Discord'; Command = '"' + (Join-Path $script:Tmp 'Update.exe') + '" --processStart Discord.exe' })) 'Discord'

# ---------------- an entry without a command starts nothing (GOG Galaxy leaves one behind)
$run = [pscustomobject]@{}; $run | Add-Member ScriptMethod GetValueNames { 'GalaxyClient', 'GogGalaxy' }; $run | Add-Member ScriptMethod GetValue { param($n) if ($n -eq 'GogGalaxy') { 'C:\nowhere\GalaxyClient.exe /launchViaAutoStart' } else { '' } }
function Get-Item { param($LiteralPath, $ErrorAction) if ($LiteralPath -like '*HKEY_LOCAL_MACHINE\Software\Microsoft\Windows\CurrentVersion\Run') { return $run } }
Is 'an entry without a command is none' (@(Get-AutostartEntries | Where-Object Id -like '*\Run|*' | ForEach-Object Name) -join ', ') 'GogGalaxy'
Remove-Item function:Get-Item

# ---------------- scheduled tasks that only start a program at sign-in (as they were on a test PC on 2026-12-27)
function Get-ScheduledTask {
    param($ErrorAction)
    $t = { param($Path, $Name, $Kinds, $Exe, $Arg, $State = 'Ready') [pscustomobject]@{ TaskPath = $Path; TaskName = $Name; State = $State; Actions = @([pscustomobject]@{ Execute = $Exe; Arguments = $Arg }); Triggers = @($Kinds | ForEach-Object { [pscustomobject]@{ CimClass = [pscustomobject]@{ CimClassName = "MSFT_Task$_" } } }) } }
    & $t '\' 'exitlag-S-1-5-21-143475735-1826056232-247107245-500' 'LogonTrigger' 'C:\Program Files\ExitLag\exitlag_autostart.exe' '--minimized'
    & $t '\' 'SamsungMagician' 'LogonTrigger' '"C:\Program Files (x86)\Samsung\Samsung Magician\SamsungMagician.exe"' '/AUTOHIDE' 'Disabled'
    & $t '\' 'BraveSoftwareUpdateTaskMachineCore{5F5E}' @('LogonTrigger', 'DailyTrigger') '"C:\Program Files (x86)\BraveSoftware\Update\BraveUpdate.exe"' '/c'
    & $t '\' 'Some Updater' 'LogonTrigger' 'C:\x\updater.exe' ''
    & $t '\' 'Overwolf Task' 'TimeTrigger' 'C:\x\overwolf.exe' ''
    & $t '\Microsoft\Windows\Shell\' 'Something' 'LogonTrigger' 'C:\x\y.exe' ''
    & $t '\' 'No action' 'LogonTrigger' $null ''
}
$found = @(Get-AutostartEntries | Where-Object Switch -eq 'task')
Is 'tasks: only those that do nothing else, without the ID of the account in the name' (@($found | ForEach-Object { "$($_.Name) off=$($_.Off)" }) -join ', ') 'exitlag off=False, SamsungMagician off=True'
Remove-Item function:Get-ScheduledTask

# ---------------- whose is a program: only the folder of a picked app counts, not that something appeared at the same time
$pf = $env:ProgramFiles; $x86 = ${env:ProgramFiles(x86)}
$script:Uninstall = @()
function Get-UninstallEntries { return @($script:Uninstall | ForEach-Object { [pscustomobject]@{ Name = $_[0]; Version = ''; Folders = @($_ | Select-Object -Skip 1) } }) }
function App { param($Name, [hashtable]$More = @{}) $h = [ordered]@{ Name = $Name; Id = "Some.$Name" }; foreach ($k in $More.Keys) { $h[$k] = $More[$k] }; return [pscustomobject]$h }
$script:Uninstall = @(@('Steam', "$x86\Steam"), @('Steam Backup Tool', "$x86\Steam Backup Tool"), @('Discord', "$env:LOCALAPPDATA\Discord\"), @('Lazy App', $pf, "$env:windir\System32", "$env:ProgramData\Package Cache\{1}", "$env:USERPROFILE", 'C:\', "$env:LOCALAPPDATA\Programs", "$pf\Lazy App"))
Is 'folders of the picked apps' (@(Get-AppFolders -Apps @((App 'Steam'), (App 'Discord'), (App 'ExitLag' @{ Detect = @('%ProgramFiles%\ExitLag\ExitLag.exe') }))) -join ' | ') "$x86\Steam | $env:LOCALAPPDATA\Discord | $pf\ExitLag"
Is 'a folder that many programs share says nothing' (@(Get-AppFolders -Apps @(App 'Lazy App')) -join ' | ') "$pf\Lazy App"
Ok 'this PC''s own list is read' (@(& $realUninstall | Where-Object { $_.Folders }).Count -gt 0)

# ---------------- which ones are switched off
$keep = (Read-JsonFile "$script:AppDir\config\settings.json").AutostartKeep
$script:Written = New-Object Collections.Generic.List[string]
function New-ItemProperty { param($LiteralPath, $Name, $Value, $PropertyType, [switch]$Force, $ErrorAction) $script:Written.Add("$Name=$($Value[0])/$($Value.Length)") }
function Remove-ItemProperty { param($LiteralPath, $Name, [switch]$Force, $ErrorAction) $script:Written.Add("$Name removed") }
function New-Item { param($Path, [switch]$Force, $ErrorAction) }
function Disable-ScheduledTask { param($TaskPath, $TaskName, $ErrorAction) $script:Written.Add("task $TaskPath + $TaskName") }
function Enable-ScheduledTask { param($TaskPath, $TaskName, $ErrorAction) if ($script:TaskGone) { throw 'no such task' }; $script:Written.Add("task $TaskPath + $TaskName on") }
function Entry { param($Name, $Command, [switch]$Off, [switch]$Task) return [pscustomobject]@{ Id = "run|$Name"; Name = $Name; Command = $Command; Switch = $(if ($Task) { 'task' } else { 'HKCU:\Software\FoxOS-test-nowhere' }); Value = $(if ($Task) { "\$Name" } else { $Name }); Off = [bool]$Off } }
function Get-AutostartEntries { return $script:Entries }
$steam = Entry 'Steam' """$x86\Steam\steam.exe"" -silent"; $exit = Entry 'exitlag' "$pf\ExitLag\exitlag_autostart.exe --minimized" -Task; $backup = Entry 'NightlyBackupAgent' 'C:\Tools\backup.exe /quiet' -Task
$picked = @((App 'Steam'), (App 'ExitLag' @{ Detect = @('%ProgramFiles%\ExitLag\ExitLag.exe') }), (App 'Logitech G HUB'))
function TurnOff { param($Entries, [string[]]$Before = @(), $Apps = $picked) Clear-Results; $script:Written.Clear(); $script:Entries = $Entries; Disable-NewAutostarts -Before $Before -Keep $keep -Apps $Apps 6>$null; return "$($script:Written -join ' ') | $(Get-ResultText)" }
Is 'an app' (TurnOff @($steam)) 'Steam=3/12 | OK Installed apps: start with Windows: turned off for Steam (to change it: Task Manager > Startup apps)'
Is 'a task, and where to turn it on again' (TurnOff @($steam, $exit)) 'Steam=3/12 task \ + exitlag | OK Installed apps: start with Windows: turned off for Steam, ExitLag (to change it: Task Manager > Startup apps, for ExitLag the settings in the program itself)'
Is 'only a task' (TurnOff @($exit)) 'task \ + exitlag | OK Installed apps: start with Windows: turned off for ExitLag (to change it: for ExitLag the settings in the program itself)'
Is 'somebody else''s, set up at the same time: left alone and named' (TurnOff @($steam, $backup)) "Steam=3/12 | OK Installed apps: start with Windows: turned off for Steam; left alone, because it isn't one of these apps: NightlyBackupAgent (to change it: Task Manager > Startup apps)"
Is 'a program with a similar folder' (TurnOff @((Entry 'Backup' """$x86\Steam Backup Tool\b.exe"""))) " | Skipped Installed apps: start with Windows: none of them does; left alone, because it isn't one of these apps: Backup"
Is 'an app that was not picked' (TurnOff @($steam) @() @(App 'Discord')) " | Skipped Installed apps: start with Windows: none of them does; left alone, because it isn't one of these apps: Steam"
# Everything is an .msi that doesn't say where it put itself; then its name has to do, but only the whole of it.
$every = @(App 'Everything (file search)')
Is 'an app whose folder nobody knows: its name' (TurnOff @((Entry 'Everything' '"C:\Program Files\Everything\Everything.exe" -startup')) @() $every) 'Everything=3/12 | OK Installed apps: start with Windows: turned off for Everything (to change it: Task Manager > Startup apps)'
Is 'the name that its program carries' (TurnOff @((Entry 'x' ('"' + (Join-Path $script:Tmp 'Named.exe') + '"'))) @() @(App 'Discord')) 'x=3/12 | OK Installed apps: start with Windows: turned off for Discord (to change it: Task Manager > Startup apps)'
Is 'only a part of the name' (TurnOff @((Entry 'Everything Toolbar' 'C:\nowhere\Toolbar.exe')) @() $every) " | Skipped Installed apps: start with Windows: none of them does; left alone, because it isn't one of these apps: Everything Toolbar"
Is 'one that was there before, even of a picked app' (TurnOff @($steam, $backup) @('run|Steam', 'run|NightlyBackupAgent')) ' | Skipped Installed apps: start with Windows: none of them does'
Is 'one that is off already' (TurnOff @((Entry 'Steam' """$x86\Steam\steam.exe""" -Off))) ' | Skipped Installed apps: start with Windows: none of them does'
Is 'mouse software stays on' (TurnOff @((Entry 'LGHUB' '"C:\Program Files\LGHUB\system_tray\lghub_system_tray.exe" --minimized'))) ' | Skipped Installed apps: start with Windows: none of them does; still on: LGHUB'
Is 'a part of Windows or a driver is left alone' (TurnOff @((Entry 'SecurityHealth' '%windir%\system32\SecurityHealthSystray.exe'), (Entry 'RtkAudUService' '"C:\WINDOWS\System32\DriverStore\FileRepository\realtekservice.inf_amd64_1\RtkAudUService64.exe" -background'.Replace('C:\WINDOWS', $env:windir)))) ' | Skipped Installed apps: start with Windows: none of them does'
$list = @(Read-JsonFile "$script:AppDir\config\apps.json" | ForEach-Object { $_ })
foreach ($c in @('Discord', 'Discord Machine Installer', 'C:\ProgramData\SquirrelMachineInstalls\Discord.exe --checkInstall'), @('VALORANT (Riot Client)', 'RiotClient', '"C:\Riot Games\Riot Client\RiotClientServices.exe" --launch-background-mode'), @('CurseForge', 'Overwolf', '"C:\Program Files (x86)\Overwolf\OverwolfLauncher.exe" -overwolfsilent')) {
    Ok "$($c[0]) starts through $($c[1])" ((TurnOff @((Entry $c[1] $c[2])) @() @($list | Where-Object Name -eq $c[0])) -like "$($c[1])=3/12 | OK*")
}

# ---------------- undoing it
$undo = Get-AutostartUndoPath; Remove-Item -LiteralPath $undo
$old = [pscustomobject]@{}; $old | Add-Member ScriptMethod GetValue { param($n) if ($n -eq 'Steam') { return , [byte[]](2, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0) } }
function Get-Item { param($LiteralPath, $ErrorAction) if ($LiteralPath -like 'HKCU:\Software\FoxOS-test-nowhere') { return $old }; return (Microsoft.PowerShell.Management\Get-Item -LiteralPath $LiteralPath -ErrorAction SilentlyContinue) }
[void](TurnOff @($steam)); [void](TurnOff @($exit, (Entry 'SteamTwo' """$x86\Steam\two.exe""")))
$rows = @(Read-AutostartUndo)
Is 'every change is written down, with what was there before' (@($rows | ForEach-Object { "$($_.Title) [$($_.Switch)] $(if ($_.Was) { [Convert]::FromBase64String($_.Was)[0] } else { '-' })" }) -join ', ') 'Steam [HKCU:\Software\FoxOS-test-nowhere] 2, ExitLag [task] -, SteamTwo [HKCU:\Software\FoxOS-test-nowhere] -'
[void](TurnOff @($backup)); Is 'nothing new: the list stays' @(Read-AutostartUndo).Count 3
$script:IsDryRun = $true; Clear-Results; $script:Written.Clear(); Restore-Autostarts 6>$null; Ok 'a dry run undoes nothing' (-not $script:Written.Count -and (Test-Path -LiteralPath $undo)); $script:IsDryRun = $false
$script:TaskGone = $true; Clear-Results; $script:Written.Clear(); Restore-Autostarts 6>$null
Is 'undone, except for a program that is gone' "$($script:Written -join ', ') | $(Get-ResultText) | $(@(Read-AutostartUndo | ForEach-Object Title) -join ', ')" 'Steam=2/12, SteamTwo removed | Failed Start with Windows again: not for ExitLag: it may have been uninstalled | ExitLag'
$script:TaskGone = $false; Clear-Results; $script:Written.Clear(); Restore-Autostarts 6>$null
Is 'then that one too' "$($script:Written -join ', ') | $(Get-ResultText) | $(Test-Path -LiteralPath $undo)" 'task \ + exitlag on | OK Start with Windows again: ExitLag | False'
Clear-Results; Restore-Autostarts 6>$null; Is 'nothing to undo' (Get-ResultText) 'Skipped Start with Windows again: nothing was switched off'
Remove-Item function:Get-Item

# ---------------- which programs may be switched off at all
foreach ($c in @('Steam', '"C:\Program Files (x86)\Steam\steam.exe" -silent'), @('Discord', '"C:\Users\a\AppData\Local\Discord\Update.exe" --processStart Discord.exe'), @('EpicGamesLauncher', '"C:\Epic Games\Launcher\Portal\Binaries\Win64\EpicGamesLauncher.exe" -silent'), @('EADM', '"C:\Program Files\Electronic Arts\EA Desktop\EA Desktop\EALauncher.exe" -silent'),
    @('Battle.net', '"C:\Program Files (x86)\Battle.net\Battle.net.exe" --autostarted'), @('GogGalaxy', 'C:\GOG Galaxy\GalaxyClient.exe /launchViaAutoStart'), @('Spotify', 'C:\Users\a\AppData\Roaming\Spotify\Spotify.exe --autostart --minimized'), @('Medal', '"C:\Users\a\AppData\Local\Medal\update.exe" --processStart Medal.exe'), @('Overwolf', '"C:\Overwolf\OverwolfLauncher.exe" -overwolfsilent'),
    @('TeamViewer', 'C:\TeamViewer\TeamViewer.exe'), @('Chat', '"C:\x\chat.exe" --loginStartup -autologin'), @('RiotClient', '"C:\Riot Games\Riot Client\RiotClientServices.exe" --launch-background-mode'), @('ShareX', 'C:\Program Files\ShareX\ShareX.exe -silent')) { Ok "off: $($c[0])" ("$($c[0]) $($c[1])" -notmatch $keep) }
foreach ($c in @('SteelSeriesGG', '"C:\Program Files\SteelSeries\GG\SteelSeriesGG.exe" -dataPath='), @('Corsair iCUE5 Software', '"C:\Program Files\Corsair\Corsair iCUE5 Software\iCUE Launcher.exe" --autorun'), @('LogiOptions', 'C:\Program Files\Logitech\LogiOptions\LogiOptions.exe /noui'), @('Razer Synapse', '"C:\Program Files (x86)\Razer\Razer Services\Razer Central\RazerCentral.exe" -n'), @('SignalRgb', 'C:\Users\a\AppData\Local\VortxEngine\SignalRgbLauncher.exe --silent'),
    @('Stream Deck', 'C:\Program Files\Elgato\StreamDeck\StreamDeck.exe --runinbk'), @('NZXT.CAM', 'C:\Program Files\NZXT CAM\NZXT CAM.exe --startup'), @('Parsec.App.0', 'C:\Program Files\Parsec\parsecd.exe app_silent=1'), @('Session agent for Process Lasso', '"C:\Program Files\Process Lasso\bitsumsessionagent.exe"'), @('RTHDVCPL', '"C:\Program Files\Realtek\Audio\HDA\RtkNGUI64.exe" -s')) { Ok "stays on: $($c[0])" ("$($c[0]) $($c[1])" -match $keep) }

Complete-Tests
