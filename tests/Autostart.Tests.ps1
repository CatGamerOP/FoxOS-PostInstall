# Installed apps that start with Windows: found, named as customers know them, and switched off - but not what belongs to Windows, to a
# driver, or to a mouse or keyboard. The registry is only read; what would be written there is caught.
. "$PSScriptRoot\lib\TestHelpers.ps1" -Name 'autostart'

# ---------------- this PC's entries
$list = @(Get-AutostartEntries)
Ok "autostart entries are read ($($list.Count))" (@($list | Where-Object { -not $_.Id -or -not $_.Switch }).Count -eq 0)
$notepad = "$env:windir\System32\notepad.exe"   # its product name, "Microsoft Windows Operating System", is too long to be a name
Is 'name of a program' (Get-AutostartTitle ([pscustomobject]@{ Name = 'x'; Command = '"' + $notepad + '" /a' })) (Get-Item -LiteralPath $notepad).VersionInfo.FileDescription
Is 'unknown program: the name of the entry' (Get-AutostartTitle ([pscustomobject]@{ Name = 'EADM'; Command = '"C:\nowhere\x.exe" -silent' })) 'EADM'
Is 'spelled like its folder' (Get-AutostartTitle ([pscustomobject]@{ Name = 'exitlag'; Command = 'C:\nowhere\ExitLag\exitlag_autostart.exe --minimized' })) 'ExitLag'
# Discord starts through its updater, which calls itself "Update".
Add-Type -OutputAssembly (Join-Path $script:Tmp 'Update.exe') -OutputType WindowsApplication -TypeDefinition '[assembly: System.Reflection.AssemblyProduct("Update")] [assembly: System.Reflection.AssemblyTitle("Update")] public class P { public static void Main() { } }'
Is 'an updater: the name of the entry' (Get-AutostartTitle ([pscustomobject]@{ Name = 'Discord'; Command = '"' + (Join-Path $script:Tmp 'Update.exe') + '" --processStart Discord.exe' })) 'Discord'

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

# ---------------- which ones are switched off
$keep = (Read-JsonFile "$script:AppDir\config\settings.json").AutostartKeep
$script:Written = New-Object Collections.Generic.List[string]
function New-ItemProperty { param($LiteralPath, $Name, $Value, $PropertyType, [switch]$Force, $ErrorAction) $script:Written.Add("$Name=$($Value[0])/$($Value.Length)") }
function New-Item { param($Path, [switch]$Force, $ErrorAction) }
function Disable-ScheduledTask { param($TaskPath, $TaskName, $ErrorAction) $script:Written.Add("task $TaskPath + $TaskName") }
function Entry { param($Name, $Command, [switch]$Off) return [pscustomobject]@{ Id = "run|$Name"; Name = $Name; Command = $Command; Switch = 'HKCU:\Software\FoxOS-test-nowhere'; Value = $Name; Off = [bool]$Off } }
function Get-AutostartEntries { return $script:Entries }
function TurnOff { param($Entries, [string[]]$Before = @()) Clear-Results; $script:Written.Clear(); $script:Entries = $Entries; Disable-NewAutostarts -Before $Before -Keep $keep 6>$null; return "$($script:Written -join ' ') | $(Get-ResultText)" }
Is 'an app' (TurnOff @((Entry 'Steam' '"C:\Steam\steam.exe" -silent'))) 'Steam=3/12 | OK Installed apps: start with Windows: turned off for Steam (to change it: Task Manager > Startup apps)'
$task = Entry 'exitlag' 'C:\Program Files\ExitLag\exitlag_autostart.exe --minimized'; $task.Switch = 'task'; $task.Value = '\exitlag-S-1-5-21-1'
Is 'a task, and where to turn it on again' (TurnOff @((Entry 'Steam' '"C:\Steam\steam.exe" -silent'), $task)) 'Steam=3/12 task \ + exitlag-S-1-5-21-1 | OK Installed apps: start with Windows: turned off for Steam, ExitLag (to change it: Task Manager > Startup apps, for ExitLag the settings in the program itself)'
Is 'only a task' (TurnOff @($task)) 'task \ + exitlag-S-1-5-21-1 | OK Installed apps: start with Windows: turned off for ExitLag (to change it: for ExitLag the settings in the program itself)'
Is 'one that was there before' (TurnOff @((Entry 'Backup' 'C:\b.exe')) @('run|Backup')) ' | Skipped Installed apps: start with Windows: none of them does'
Is 'one that is off already' (TurnOff @((Entry 'Epic' 'C:\e.exe' -Off))) ' | Skipped Installed apps: start with Windows: none of them does'
Is 'mouse software stays on' (TurnOff @((Entry 'LGHUB' '"C:\Program Files\LGHUB\system_tray\lghub_system_tray.exe" --minimized'))) ' | Skipped Installed apps: start with Windows: none of them does; still on: LGHUB'
Is 'a part of Windows or a driver is left alone' (TurnOff @((Entry 'SecurityHealth' '%windir%\system32\SecurityHealthSystray.exe'), (Entry 'RtkAudUService' '"C:\WINDOWS\System32\DriverStore\FileRepository\realtekservice.inf_amd64_1\RtkAudUService64.exe" -background'.Replace('C:\WINDOWS', $env:windir)))) ' | Skipped Installed apps: start with Windows: none of them does'
foreach ($c in @('Steam', '"C:\Program Files (x86)\Steam\steam.exe" -silent'), @('Discord', '"C:\Users\a\AppData\Local\Discord\Update.exe" --processStart Discord.exe'), @('EpicGamesLauncher', '"C:\Epic Games\Launcher\Portal\Binaries\Win64\EpicGamesLauncher.exe" -silent'), @('EADM', '"C:\Program Files\Electronic Arts\EA Desktop\EA Desktop\EALauncher.exe" -silent'),
    @('Battle.net', '"C:\Program Files (x86)\Battle.net\Battle.net.exe" --autostarted'), @('GogGalaxy', 'C:\GOG Galaxy\GalaxyClient.exe /launchViaAutoStart'), @('Spotify', 'C:\Users\a\AppData\Roaming\Spotify\Spotify.exe --autostart --minimized'), @('Medal', '"C:\Users\a\AppData\Local\Medal\update.exe" --processStart Medal.exe'), @('Overwolf', '"C:\Overwolf\OverwolfLauncher.exe" -overwolfsilent'),
    @('TeamViewer', 'C:\TeamViewer\TeamViewer.exe'), @('Chat', '"C:\x\chat.exe" --loginStartup -autologin'), @('RiotClient', '"C:\Riot Games\Riot Client\RiotClientServices.exe" --launch-background-mode'), @('ShareX', 'C:\Program Files\ShareX\ShareX.exe -silent')) { Ok "off: $($c[0])" ("$($c[0]) $($c[1])" -notmatch $keep) }
foreach ($c in @('SteelSeriesGG', '"C:\Program Files\SteelSeries\GG\SteelSeriesGG.exe" -dataPath='), @('Corsair iCUE5 Software', '"C:\Program Files\Corsair\Corsair iCUE5 Software\iCUE Launcher.exe" --autorun'), @('LogiOptions', 'C:\Program Files\Logitech\LogiOptions\LogiOptions.exe /noui'), @('Razer Synapse', '"C:\Program Files (x86)\Razer\Razer Services\Razer Central\RazerCentral.exe" -n'), @('SignalRgb', 'C:\Users\a\AppData\Local\VortxEngine\SignalRgbLauncher.exe --silent'),
    @('Stream Deck', 'C:\Program Files\Elgato\StreamDeck\StreamDeck.exe --runinbk'), @('NZXT.CAM', 'C:\Program Files\NZXT CAM\NZXT CAM.exe --startup'), @('Parsec.App.0', 'C:\Program Files\Parsec\parsecd.exe app_silent=1'), @('Session agent for Process Lasso', '"C:\Program Files\Process Lasso\bitsumsessionagent.exe"'), @('RTHDVCPL', '"C:\Program Files\Realtek\Audio\HDA\RtkNGUI64.exe" -s')) { Ok "stays on: $($c[0])" ("$($c[0]) $($c[1])" -match $keep) }

Complete-Tests
