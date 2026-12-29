# Loaded first by every test: the app's functions, a folder of its own in TEMP, and Is / Ok. Nothing here installs anything or
# writes outside that folder. -NoApp: without the app's functions (a test that loads other versions of them itself).
param([Parameter(Mandatory)][string]$Name, [switch]$NoApp)
$script:Repo = Split-Path (Split-Path $PSScriptRoot -Parent) -Parent
$script:AppDir = Join-Path $script:Repo 'PostInstall'
$script:Tmp = Join-Path ([IO.Path]::GetTempPath()) "foxos-tests\$Name"
if (Test-Path -LiteralPath $script:Tmp) { Remove-Item -LiteralPath $script:Tmp -Recurse -Force }
[void][IO.Directory]::CreateDirectory($script:Tmp)
# Run-Tests.ps1 -Culture: as on a PC with other region settings (Turkish has a dotless i, others write dates and numbers differently).
if ($env:FOXOS_TEST_CULTURE) {
    $c = [Globalization.CultureInfo]::GetCultureInfo($env:FOXOS_TEST_CULTURE)
    [Threading.Thread]::CurrentThread.CurrentCulture = $c; [Globalization.CultureInfo]::DefaultThreadCurrentCulture = $c
}
if (-not $NoApp) {
    foreach ($lib in 'Common', 'Hardware', 'Drivers', 'Tasks', 'Gui', 'Setup', 'Report', 'Choices') { . (Join-Path $script:AppDir "lib\$lib.ps1") }
    Initialize-Environment -WorkRoot (Join-Path $script:Tmp 'work')
}

# No test may open a window or a web page on this PC either. A test that expects one of these puts its own in its place.
if (-not $NoApp) { foreach ($n in 'Open-Url', 'Open-ForUser', 'Set-MonitorColorProfile', 'Show-WaitWindow', 'Show-FinishWindow', 'Show-PostInstallGui', 'Show-TextWindow') { Set-Item -LiteralPath "function:$n" -Value ([scriptblock]::Create("`$global:TestForbidden.Add('$n ' + (`$args -join ' ')); throw 'a test must not call $n'")) } }

# What no test may do to the PC it runs on: a test can slip past its fakes, on a PC that has what they pretend is missing. A function
# is found before a program or cmdlet of the same name. A test that expects one of these puts its own in its place.
$global:TestForbidden = New-Object Collections.Generic.List[string]
foreach ($n in 'Set-Service', 'Start-Service', 'Stop-Service', 'New-Service', 'Set-TimeZone', 'Set-Date', 'New-ItemProperty', 'Set-ItemProperty', 'Remove-ItemProperty', 'Add-AppxPackage', 'Remove-AppxPackage', 'Invoke-CimMethod', 'Set-CimInstance',
    'Register-ScheduledTask', 'Start-ScheduledTask', 'Unregister-ScheduledTask', 'Disable-ScheduledTask', 'Enable-ScheduledTask', 'Set-ScheduledTask', 'Restart-Computer', 'Stop-Computer', 'shutdown.exe', 'w32tm.exe', 'sc.exe', 'reg.exe', 'pnputil.exe', 'powercfg.exe') {
    Set-Item -LiteralPath "function:$n" -Value ([scriptblock]::Create("`$global:TestForbidden.Add('$n ' + (`$args -join ' ')); throw 'a test must not run $n'"))
}

$script:Passed = 0; $script:FailedTests = 0
# Same text?
function Is {
    param([string]$What, $Got, $Want)
    $g = ($Got | Out-String).Trim(); $w = ($Want | Out-String).Trim()
    if ($g -ceq $w) { $script:Passed++ } else { $script:FailedTests++; Write-Output "FAIL $What`n     got:    $g`n     wanted: $w" }
}
# True?
function Ok {
    param([string]$What, $Condition)
    if ($Condition) { $script:Passed++ } else { $script:FailedTests++; Write-Output "FAIL $What" }
}
# What the last Add-Result calls said, as "Status Task: Detail".
function Get-ResultText { param([int]$Last = 1) return (@($script:Results | Select-Object -Last $Last | ForEach-Object { "$($_.Status) $($_.Task): $($_.Detail)" }) -join ' | ') }
function Clear-Results { $script:Results.Clear(); $script:Manual.Clear() }
function Complete-Tests {
    if ($global:TestForbidden.Count) { $script:FailedTests++; Write-Output "FAIL this test tried to change the PC: $($global:TestForbidden -join ' | ')" }
    Remove-Item -LiteralPath $script:Tmp -Recurse -Force -ErrorAction SilentlyContinue
    Write-Output "$script:Passed ok, $script:FailedTests failed"
    exit [int]($script:FailedTests -gt 0)
}
