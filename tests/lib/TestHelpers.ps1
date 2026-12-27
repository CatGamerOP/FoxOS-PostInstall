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
    foreach ($lib in 'Common', 'Hardware', 'Drivers', 'Tasks', 'Gui', 'Setup', 'Report') { . (Join-Path $script:AppDir "lib\$lib.ps1") }
    Initialize-Environment -WorkRoot (Join-Path $script:Tmp 'work')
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
    Remove-Item -LiteralPath $script:Tmp -Recurse -Force -ErrorAction SilentlyContinue
    Write-Output "$script:Passed ok, $script:FailedTests failed"
    exit [int]($script:FailedTests -gt 0)
}
