# Discord's script: it waits until Discord has all its parts, starts Discord with no more rights than its user has, says what is really
# gone, and closes only the page its own installer has opened. No real Discord is touched.
. "$PSScriptRoot\lib\TestHelpers.ps1" -Name 'discord'
$sw = [Diagnostics.Stopwatch]::StartNew()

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

# ---------------- Discord isn't running: it is started once, with no more rights than its user has
$script:Began = @(); Set-Content -LiteralPath "$env:LOCALAPPDATA\Discord\Update.exe" -Value 'x'; $always = ${function:Test-AlwaysAdmin}
function Get-Process { }
function Start-Process { param($FilePath, $ArgumentList) $script:Began += "as administrator: $(Split-Path $FilePath -Leaf)" }
function Invoke-AsLoggedOnUser { param($CommandLine, $TimeoutMinutes, [switch]$NoWait) $script:Began += "as the user, waiting $(-not $NoWait): $($CommandLine.Replace($env:LOCALAPPDATA, '...'))" }
function Start-Sleep { }   # it looks once a second, here as fast as it can
foreach ($m in Get-DiscordModules) { Remove-Item -LiteralPath $m.FullName -Recurse }
foreach ($a in $true, $false) { $script:Admin = $a; function Test-AlwaysAdmin { return $script:Admin }; [void](Wait-DiscordModules -Seconds 1 6>$null) }
Is 'on FoxOS directly, elsewhere as the signed-in user' ($script:Began -join ' | ') 'as administrator: Update.exe | as the user, waiting False: "...\Discord\Update.exe" --processStart Discord.exe --process-start-args "--start-minimized"'
Remove-Item function:Get-Process, function:Start-Process, function:Invoke-AsLoggedOnUser, function:Start-Sleep; Set-Item function:Test-AlwaysAdmin $always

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
