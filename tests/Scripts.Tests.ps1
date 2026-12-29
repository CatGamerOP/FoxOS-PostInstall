# The FoxOS scripts from the Desktop folders: they never wait for a key, their result is what they have really changed, and on a PC that
# isn't FoxOS only known ones are started. Nothing real is changed.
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
$script:Strange = $true; $reg = [IO.Path]::ChangeExtension($bat, 'reg'); Set-Content -LiteralPath $reg -Value 'x'; $script:Ended = $true; Clear-Results; Invoke-TweakScript -Task 'X' -Path $reg 6>$null; Is 'how to run a .reg file yourself' $script:Manual[0].Note 'double-click it and say yes'
Is 'a file nobody knows is not started' (Result 'pause' $true) "Manual X: ask me (twice).bat isn't one of the files FoxOS Post-Install knows [1 step]"; $script:Strange = $false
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

# ---------------- a customer deleted "2. Tweaking" (or a file in it) from the Desktop: FoxOS has the same folders for new users
$script:DesktopDir = Join-Path $script:Tmp 'Desk2'; $spare = Join-Path $script:Tmp 'Default desk'
foreach ($d in "$script:DesktopDir\1. Drivers", "$spare\Tweaks", "$spare\Browsers") { [void][IO.Directory]::CreateDirectory($d) }
Set-Content -LiteralPath "$spare\$known" -Value 'as FoxOS made it'; Set-Content -LiteralPath "$spare\Browsers\ChromeSetup.exe" -Value 'x'
Is 'without the spare copy it is looked for on the Desktop only' "$(Get-DesktopPath $known) [$(Find-DesktopFile -Folder 'Browsers' -Filter 'Chrome*.exe')]" "$script:DesktopDir\$known []"
$script:DesktopSpare = $spare
Is 'a deleted script is taken from the spare copy' (Get-DesktopPath $known) "$spare\$known"
Is '... and so is an installer' (Find-DesktopFile -Folder 'Browsers' -Filter 'Chrome*.exe') "$spare\Browsers\ChromeSetup.exe"
Is 'what is nowhere is still missing from the Desktop' "$(Get-DesktopPath 'Tweaks\gone.bat') [$(Find-DesktopFile -Filter 'NVCleanstall*.exe')]" "$script:DesktopDir\Tweaks\gone.bat []"
Is 'on FoxOS it runs from there' (Run-File (Get-DesktopPath $known)) "$spare\$known"
function Test-AlwaysAdmin { return $false }
Remove-Item -LiteralPath "$script:WorkRoot\Desktop" -Recurse -Force -ErrorAction SilentlyContinue
$r = Run-File (Get-DesktopPath $known); Ok 'elsewhere as a checked copy' ($r -eq "$script:WorkRoot\Desktop\$known" -and (Get-FileHash -LiteralPath $r).Hash -eq $hash)
Is 'a file from any other folder is refused' (Run-File "$script:Tmp\Default desk 2\x.bat") "refused: x.bat isn't in the FoxOS Desktop folders, so FoxOS Post-Install doesn't start it as administrator"
Add-Content -LiteralPath "$spare\$known" -Value 'format c:'; Is 'a changed spare copy is refused too' (Run-File (Get-DesktopPath $known)) "refused: good one.bat isn't one of the files FoxOS Post-Install knows, so it doesn't start it as administrator"
[void][IO.Directory]::CreateDirectory("$script:DesktopDir\Tweaks"); Set-Content -LiteralPath "$script:DesktopDir\$known" -Value 'as FoxOS made it'
Is 'the one on the Desktop comes first' (Get-DesktopPath $known) "$script:DesktopDir\$known"
$script:DesktopSpare = $script:DesktopDir; Is 'the same folder twice counts once' @(Get-DesktopRoots).Count 1
$script:DesktopSpare = ''; Set-Item function:Read-JsonFile $realRead; $script:DesktopDir = $script:Tmp

Complete-Tests
