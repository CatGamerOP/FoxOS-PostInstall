# tools\Update-KnownFiles.ps1: the list of tweak scripts and tools gets new versions, keeps old ones, and stays as it is when nothing is new.
# It writes to a folder of this test, not to the project.
. "$PSScriptRoot\lib\TestHelpers.ps1" -Name 'tools'
$tool = "$script:Repo\tools\Update-KnownFiles.ps1"; $conf = "$script:Tmp\config"; $desk = "$script:Tmp\Desktop"; [void][IO.Directory]::CreateDirectory($conf)
$settings = Read-JsonFile "$script:AppDir\config\settings.json"; $discord = $settings.AppTweaks.DiscordDebloat; $reg = @($settings.Browsers | Where-Object Key -eq 'chrome')[0].TweakScripts[0]
function Get-ConfigState { return (@(Get-ChildItem -LiteralPath "$script:AppDir\config" -File | Sort-Object Name | ForEach-Object { "$($_.Name) $((Get-FileHash -LiteralPath $_.FullName).Hash)" }) -join "`n") }; $state = Get-ConfigState
foreach ($f in $discord, $reg) { [void][IO.Directory]::CreateDirectory((Split-Path "$desk\$f")); Set-Content -LiteralPath "$desk\$f" -Value 'first' }
function Run-Tool { $o = @(& powershell.exe -NoProfile -ExecutionPolicy Bypass -File $tool -ConfigDir $conf -LocalOnly @args 2>&1 | ForEach-Object { "$_" }); $script:Code = $LASTEXITCODE; return ($o -join "`n") }
function Get-List { return (Read-JsonFile "$conf\desktop-files.json") }
$out = Run-Tool -Desktop $desk; $first = (Get-FileHash -LiteralPath "$desk\$discord").Hash.ToLower()
Ok 'a new list: what is there, and a word about what is not' ($script:Code -eq 0 -and (Get-List).$discord -eq $first -and (Get-List).$reg -eq $first -and $out -match 'Not there: .*nvidiaProfileInspector\.exe')
Ok 'the same again: nothing new' ((Run-Tool -Desktop $desk) -match 'Nothing new\.')
Set-Content -LiteralPath "$desk\$discord" -Value 'second'; $out = Run-Tool -Desktop $desk; $second = (Get-FileHash -LiteralPath "$desk\$discord").Hash.ToLower()
Is 'a changed script: both versions are known, older images have the first one' (@((Get-List).$discord) -join ' ') "$second $first"
Is 'the other one is as before' (Get-List).$reg $first
Set-Content -LiteralPath "$script:Tmp\readme.txt" -Value 'x'; $out = Run-Tool "$script:Tmp\readme.txt"
Ok 'something that is no driver: a plain sentence, nothing changed' ($script:Code -eq 1 -and $out.Trim() -eq 'That didn''t work: readme.txt is not a driver (.exe)' -and -not (Test-Path -LiteralPath "$conf\nvidia-drivers.json"))
Is 'the project itself is untouched' (Get-ConfigState) $state

Complete-Tests
