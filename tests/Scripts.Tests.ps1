# The FoxOS scripts from the Desktop folders: they never wait for a key, their result is what they have really changed, on a PC that
# isn't FoxOS only known ones are started, and Discord's waits until Discord is ready for it. Nothing real is changed.
. "$PSScriptRoot\lib\TestHelpers.ps1" -Name 'scripts'
$sw = [Diagnostics.Stopwatch]::StartNew()

# ---------------- scripts from the Desktop folders that ask something or wait for a key
$bat = Join-Path $script:Tmp 'ask me (twice).bat'
Set-Content -LiteralPath $bat -Encoding ASCII -Value "@echo off`r`nCHOICE /C YN >nul 2>&1`r`nIF %ERRORLEVEL% EQU 1 (echo yes>""%~dp0answer.txt"") ELSE (echo no>""%~dp0answer.txt"")`r`npause`r`necho end>>""%~dp0answer.txt"""
foreach ($a in @('N', 'no end'), @('Y', 'yes end'), @('', 'no end')) {
    $sw.Restart(); $r = Invoke-DesktopScript -Path $bat -Answer $a[0] -TimeoutMinutes 0.3 6>$null
    Is "answer '$($a[0])'" "$r $((Get-Content -LiteralPath (Join-Path $script:Tmp 'answer.txt')) -join ' ')" "True $($a[1])"
    Ok "... without waiting ($([math]::Round($sw.Elapsed.TotalSeconds, 1)) s)" ($sw.Elapsed.TotalSeconds -lt 8)
}
Set-Content -LiteralPath $bat -Encoding ASCII -Value '@exit /b 3'; Is 'a script that reports an error' (Invoke-DesktopScript -Path $bat 6>$null) $false
Is '... also one that was given an answer' (Invoke-DesktopScript -Path $bat -Answer 'N' 6>$null) $false

# ---------------- the result of a script: its exit code can be any line's, so what counts is whether its work is done
$ran = ${function:Invoke-DesktopScript}; $trusted = ${function:Get-DesktopFileToRun}
function Invoke-DesktopScript { param($Path, $Answer, $TimeoutMinutes) return $script:Ended }
function Get-DesktopFileToRun { param($Path) if ($script:Strange) { throw "$(Split-Path $Path -Leaf) isn't one of the files FoxOS Post-Install knows" }; return $Path }
function Get-Service { param($Name, $ErrorAction) if ($Name -eq 'stays') { return 'a service' } }
function Result { param($Lines, $Ended, [hashtable]$More = @{}) Clear-Results; $script:Ended = $Ended; Set-Content -LiteralPath $bat -Encoding ASCII -Value $Lines; Invoke-TweakScript -Task 'X' -Path $bat @More 6>$null; return "$(Get-ResultText) [$($script:Manual.Count) step]" }
$lines = '@echo off', 'sc delete gone >nul 2>&1', 'del "C:\nowhere\at all.exe" /f /q', ':: sc delete stays', '@REM del "C:\Windows\explorer.exe"', 'reg add "HKLM\SOFTWARE\Microsoft\Windows NT\CurrentVersion" /v "CurrentMajorVersionNumber" /t REG_DWORD /d "10" /f'
Is 'it worked' (Result $lines $true @{ Detail = { 'fine' } }) 'OK X: fine [0 step]'
Is 'an error, but everything it should do is done (a second run)' (Result $lines $false) 'OK X:  [0 step]'
Is 'an error, and the service is still there' (Result ($lines + 'sc.exe delete "stays"') $false) 'Failed X: not everything it should do is done: the service stays is still there [0 step]'
Is 'an error, and a setting is missing' (Result ($lines + 'reg add "HKCU\Software\FoxOS-test-nowhere" /v "Some Thing" /t REG_DWORD /d 1 /f' + 'sc delete stays') $false) "Failed X: not everything it should do is done: the setting Some Thing isn't set (+1 more) [0 step]"
Is 'an error, and a file is still there' (Result ('del /f "' + $bat + '"') $false) 'Failed X: not everything it should do is done: ask me (twice).bat is still there [0 step]'
Is 'an error in a script nobody can check' (Result 'echo hello' $false) 'Failed X: not everything it should do is done: the script ended with an error [0 step]'
Is 'whoever starts it knows what to look for' "$(Result 'pause' $false @{ Answer = ''; Left = { } }) / $(Result 'pause' $true @{ Answer = ''; Left = { 'one thing'; 'another' } })" 'OK X:  [0 step] / Failed X: not everything it should do is done: one thing (+1 more) [0 step]'
Is 'still running, in a window' (Result 'pause' $null) 'Manual X: it is still running - look for its window [0 step]'
Is 'still running, without a window: nobody is told to look for one' (Result 'pause' $null @{ Answer = 'N' }) "Manual X: it didn't finish - restart the PC, then tick it again in FoxOS Post-Install [0 step]"
$script:Strange = $true; Is 'a file nobody knows is not started' (Result 'pause' $true) "Manual X: ask me (twice).bat isn't one of the files FoxOS Post-Install knows [1 step]"; $script:Strange = $false
Remove-Item -LiteralPath $bat; Clear-Results; Invoke-TweakScript -Task 'X' -Path $bat 6>$null; Is 'not there' (Get-ResultText) 'Skipped X: script not found on Desktop'
Remove-Item function:Get-Service; Set-Item function:Invoke-DesktopScript $ran; Set-Item function:Get-DesktopFileToRun $trusted

# ---------------- on a PC that isn't FoxOS (programs run without administrator rights): only files that are known, from where nobody can change them
function Test-AlwaysAdmin { return $false }
$script:DesktopDir = Join-Path $script:Tmp 'Desk'; $known = 'Tweaks\good one.bat'; $file = "$script:DesktopDir\$known"; [void][IO.Directory]::CreateDirectory((Split-Path $file))
Set-Content -LiteralPath $file, "$script:DesktopDir\Tweaks\tool.exe", "$script:DesktopDir\Tweaks\tool.exe.config" -Value 'as FoxOS made it'
$hash = (Get-FileHash -LiteralPath $file).Hash.ToLower()
$realRead = ${function:Read-JsonFile}
function Read-JsonFile { param($Path) if ($Path -like '*desktop-files.json') { return [pscustomobject]@{ $known = @('00', $hash); 'Tweaks\tool.exe' = @($hash); 'Tweaks\tool.exe.config' = @($hash) } }; return (& $realRead -Path $Path) }
function Run-File { param($Path, $With = @()) try { return (Get-DesktopFileToRun -Path $Path -With $With) } catch { return "refused: $($_.Exception.Message)" } }
$r = Run-File $file; Ok 'a known script runs as a copy in the work folder' ($r -eq "$script:WorkRoot\Desktop\$known" -and (Get-FileHash -LiteralPath $r).Hash -eq $hash)
$r = Run-File "$script:DesktopDir\Tweaks\tool.exe" @('tool.exe.config', 'not there.xml'); Ok 'a tool with what it needs next to it' ($r -eq "$script:WorkRoot\Desktop\Tweaks\tool.exe" -and (Test-Path -LiteralPath "$r.config"))
Add-Content -LiteralPath "$script:DesktopDir\Tweaks\tool.exe.config" -Value 'load evil.dll'; Is 'a file next to the tool was changed' (Run-File "$script:DesktopDir\Tweaks\tool.exe" @('tool.exe.config')) "refused: tool.exe.config isn't one of the files FoxOS Post-Install knows, so it doesn't start it as administrator"
Ok '... and is not left in the work folder' (-not (Test-Path -LiteralPath "$script:WorkRoot\Desktop\Tweaks\tool.exe.config"))
Add-Content -LiteralPath $file -Value 'format c:'; Is 'a script that was changed' (Run-File $file) "refused: good one.bat isn't one of the files FoxOS Post-Install knows, so it doesn't start it as administrator"
$script:IsDryRun = $true; Is 'a dry run says the same and copies nothing' "$(Run-File $file) $(Test-Path -LiteralPath "$script:WorkRoot\Desktop\$known")" "refused: good one.bat isn't one of the files FoxOS Post-Install knows, so it doesn't start it as administrator False"; $script:IsDryRun = $false
function Test-AlwaysAdmin { return $true }
Is 'on FoxOS, where every program is an administrator, it runs as it is' (Run-File $file) $file
Set-Item function:Read-JsonFile $realRead; $script:DesktopDir = $script:Tmp

# ---------------- Discord's modules
$env:LOCALAPPDATA = Join-Path $script:Tmp 'local'
foreach ($m in 1..7) { [void][IO.Directory]::CreateDirectory("$env:LOCALAPPDATA\Discord\app-1.0.9\modules\discord_m$m-1") }
Is 'counts the modules, not their folder' @(Get-DiscordModules).Count 7
# Discord's updater log, as it was on 2026-12-27: 6 modules first, then Discord starts and asks for the others.
$env:APPDATA = Join-Path $script:Tmp 'roaming'; $log = "$env:APPDATA\discord\logs\Discord_updater_rCURRENT.log"; [void][IO.Directory]::CreateDirectory((Split-Path $log))
$update = '[2026-12-27 21:19:16.96 +04:00] INFO [updater_client]: Updater received command 0: UpdateToLatest { options: Some(UpdateOptions { skip_host_delta: false }) }'
$ask = { param($M) "[2026-12-27 21:19:20.49 +04:00] INFO [updater_client]: Updater received command 8: InstallModule { name: ""discord_$M"", options: Some(UpdateOptions { skip_host_delta: false }) }" }
$got = { param($M) "[2026-12-27 21:19:20.69 +04:00] INFO [updater_client::install]: Install of module discord_$M finished successfully." }
function Get-Process { return 'it is running' }
function Start-Process { throw 'nothing may be started in a test' }
function Wait-For { param([string[]]$Lines, [int]$Seconds = 3) if ($Lines) { Set-Content -LiteralPath $log -Value $Lines -Encoding UTF8 } else { Remove-Item -LiteralPath $log -ErrorAction SilentlyContinue }; $sw.Restart(); $r = Wait-DiscordModules -Seconds $Seconds -Calm 1 -CalmBlind 2 6>$null; return "$r after $([int][math]::Floor($sw.Elapsed.TotalSeconds)) s" }
Is 'everything it asked for is there' (Wait-For @($update, (& $ask 'zstd'), (& $ask 'media'), (& $got 'zstd'), (& $got 'media'))) 'True after 1 s'
Is 'between the two steps: only the updater is done' (Wait-For @($update)) 'False after 3 s'
Is 'one part is still missing' (Wait-For @($update, (& $ask 'zstd'), (& $ask 'media'), (& $got 'zstd'))) 'False after 3 s'
Is 'what an earlier start had asked for does not count' (Wait-For @($update, (& $ask 'zstd'), (& $got 'zstd'), $update)) 'False after 3 s'
Is 'no log: nothing new for longer' (Wait-For @()) 'True after 2 s'
Is 'another kind of log: the same' (Wait-For @('Discord updater 9.0 says hello')) 'True after 2 s'
Remove-Item -LiteralPath "$env:LOCALAPPDATA\Discord\app-1.0.9\modules\discord_m1-1", "$env:LOCALAPPDATA\Discord\app-1.0.9\modules\discord_m2-1", "$env:LOCALAPPDATA\Discord\app-1.0.9\modules\discord_m3-1"
Is 'hardly any part there' (Wait-For @($update, (& $ask 'zstd'), (& $got 'zstd'))) 'False after 3 s'
Remove-Item function:Get-Process, function:Start-Process

# ---------------- what the Discord script should have removed: read from the script itself
$app = "$env:LOCALAPPDATA\Discord\app-1.0.9"; $dbat = Join-Path $script:Tmp 'debloat.bat'
Set-Content -LiteralPath $dbat -Encoding ASCII -Value 'for %%a in (', '    "discord_m1-1"', '    "discord_gone-1"', ') do rmdir /s /q "%%~a"', 'for %%b in ("discord_overlay2-1") do rmdir /s /q "%%~b"'
Is 'nothing of it left' ((Get-DiscordLeftovers -Script $dbat) -join ', ') ''
[void][IO.Directory]::CreateDirectory("$app\modules\discord_overlay2-1"); [void][IO.Directory]::CreateDirectory("$app\locales"); Set-Content -LiteralPath "$app\locales\en-US.pak" -Value 'x'
Is 'the overlay counts only when it should go' "$((Get-DiscordLeftovers -Script $dbat) -join ', ') / $((Get-DiscordLeftovers -Script $dbat -Overlay) -join ', ')" ' / discord_overlay2-1 is still there'
[void][IO.Directory]::CreateDirectory("$app\modules\discord_m1-1"); Set-Content -LiteralPath "$app\locales\de.pak" -Value 'x'
Is 'a part it names, and the languages' ((Get-DiscordLeftovers -Script $dbat) -join ', ') 'discord_m1-1 is still there, other languages are still there'
[void][IO.Directory]::CreateDirectory("$env:LOCALAPPDATA\Discord\app-1.0.8"); Ok 'in the middle of an update of Discord it says so' ("$(Get-DiscordLeftovers -Script $dbat)" -like 'Discord is between two versions*')
Remove-Item -LiteralPath "$env:LOCALAPPDATA\Discord\app-1.0.8", "$app\locales", "$app\modules\discord_overlay2-1", "$app\modules\discord_m1-1" -Recurse

# ---------------- the Discord script: not on a Discord that is still downloading, and only the page its own installer has opened
$set = [pscustomobject]@{ AppTweaks = [pscustomobject]@{ DiscordDebloat = 'discord.bat' } }
Set-Content -LiteralPath (Join-Path $script:Tmp 'discord.bat') -Value '@exit /b 0'; $script:DesktopDir = $script:Tmp
$script:Closed = 0; $page = [pscustomobject]@{ MainWindowTitle = 'Discord | Login' }; $page | Add-Member ScriptMethod CloseMainWindow { $script:Closed++; return $true }
$wait = ${function:Wait-DiscordModules}
function Wait-DiscordModules { return $script:Loaded }
function Get-BrowserWindow { return $page }
function Get-Process { }   # a Discord that runs here has to stay open
function Debloat { param($Loaded, [bool]$BrowserWasOpen, [switch]$JustInstalled) Clear-Results; $script:Debloated = @{}; $script:Closed = 0; $script:Loaded = $Loaded; $script:BrowserWasOpen = $BrowserWasOpen; Invoke-DiscordDebloat -Settings $set -JustInstalled:$JustInstalled 6>$null; return "$(Get-ResultText) [$($script:Manual.Count) step, done: $($script:Debloated['Discord']), closed: $($script:Closed)]" }
Is 'right after the installation: runs, and closes the sign-in page' (Debloat $true $false -JustInstalled) 'OK Discord debloat: nothing left to remove [0 step, done: True, closed: 1]'
Is 'a browser that was open before stays open' (Debloat $true $true -JustInstalled) 'OK Discord debloat: nothing left to remove [0 step, done: True, closed: 0]'
Is 'at the end of the run no browser is closed' (Debloat $true $false) 'OK Discord debloat: nothing left to remove [0 step, done: True, closed: 0]'
Is 'still downloading: left for the end' (Debloat $false $false -JustInstalled) ' [0 step, done: False, closed: 0]'
Is 'still downloading at the end: a step, not OK' (Debloat $false $false) "Manual Discord debloat: Discord hasn't finished downloading its parts [1 step, done: True, closed: 0]"
Remove-Item function:Get-Process, function:Get-BrowserWindow; Set-Item function:Wait-DiscordModules $wait

Complete-Tests
