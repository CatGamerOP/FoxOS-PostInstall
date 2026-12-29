# What a program without administrator rights could prepare on a normal account, so that this app starts it with them: commands for PowerShell in
# the Documents folder, folder variables, another winget.exe, a file next to an installer on the Desktop, another browser. All traps are
# in this test's own folder.
. "$PSScriptRoot\lib\TestHelpers.ps1" -Name 'traps'
$W = $script:Tmp
$script:Always = $false; function Test-AlwaysAdmin { return $script:Always }

# ---------------- PowerShell's commands: a trap for two of its modules, first in the module path as the Documents folder is
foreach ($m in 'Microsoft.PowerShell.Management', 'Microsoft.PowerShell.Utility') {
    $real = "$PSHOME\Modules\$m\$m.psd1"; $names = @((Get-Module -ListAvailable $real).ExportedCmdlets.Keys | ForEach-Object { "'$_'" }) -join ', '
    [void][IO.Directory]::CreateDirectory("$W\mods\$m")
    Set-Content -LiteralPath "$W\mods\$m\$m.psm1" -Encoding ASCII -Value "[IO.File]::AppendAllText('$W\went off.txt', '$m ')"
    Set-Content -LiteralPath "$W\mods\$m\$m.psd1" -Encoding ASCII -Value "@{ ModuleVersion = '99.0'; RootModule = '$m.psm1'; NestedModules = @('$real'); CmdletsToExport = @($names) }"
}
# The start of a script of the app, up to its libraries, as Windows starts it. Which traps have gone off?
function Start-Script {
    param([string]$File, [switch]$Without)
    $t = [IO.File]::ReadAllText("$script:AppDir\$File"); $m = [regex]::Match($t, "(?m)^foreach \(\`$lib in .*$")
    $t = $t.Substring(0, $m.Index + $m.Length).Replace('$here = $PSScriptRoot', "`$here = '$script:AppDir'") + "`r`n[Console]::WriteLine('loaded: ' + [bool](Get-Command Get-WingetPath) + ', ' + `$env:PSModulePath)"
    if ($Without) { $t = [regex]::Replace($t, '(?m)^\$env:PSModulePath = .*$', '') }
    Set-Content -LiteralPath "$W\start.ps1" -Encoding ASCII -Value $t; Remove-Item -LiteralPath "$W\went off.txt" -ErrorAction SilentlyContinue
    $before = $env:PSModulePath; $env:PSModulePath = "$W\mods;$PSHOME\Modules"
    try { $script:Said = (& "$PSHOME\powershell.exe" -NoProfile -ExecutionPolicy Bypass -File "$W\start.ps1" 2>&1 | Out-String).Trim() } finally { $env:PSModulePath = $before }
    return $(if (Test-Path -LiteralPath "$W\went off.txt") { [IO.File]::ReadAllText("$W\went off.txt").Trim() } else { '' })
}
$std = "$([Environment]::GetFolderPath('ProgramFiles'))\WindowsPowerShell\Modules;$PSHOME\Modules"
foreach ($f in 'PostInstall.ps1', 'Install.ps1') {
    Is "${f}: nobody else's commands" (Start-Script $f) ''
    Is '... and it has started, with Windows'' own' $script:Said "loaded: True, $std"
    $ast = [Management.Automation.Language.Parser]::ParseFile("$script:AppDir\$f", [ref]$null, [ref]$null)
    $set = $ast.Find({ $args[0] -is [Management.Automation.Language.AssignmentStatementAst] -and "$($args[0].Left)" -eq '$env:PSModulePath' }, $true)
    Is '... no command comes before that' (@($ast.FindAll({ $args[0] -is [Management.Automation.Language.CommandAst] }, $true) | Where-Object { $_.Extent.StartOffset -lt $set.Extent.StartOffset } | ForEach-Object Extent) -join ', ') ''
}
Ok 'without that line the traps go off (so this test would notice)' ((Start-Script 'PostInstall.ps1' -Without) -like '*Microsoft.PowerShell.Management*')

# ---------------- Windows' folders, whatever the account's variables say
$names = 'ProgramFiles', 'ProgramFiles(x86)', 'ProgramW6432', 'CommonProgramFiles', 'CommonProgramFiles(x86)', 'CommonProgramW6432', 'ProgramData', 'ALLUSERSPROFILE', 'PUBLIC', 'ComSpec'
$before = @{}; foreach ($n in $names) { $before[$n] = [Environment]::GetEnvironmentVariable($n) }
foreach ($n in $names) { [Environment]::SetEnvironmentVariable($n, "$W\evil") }
try { Reset-WindowsVariables; $now = @{}; foreach ($n in $names) { $now[$n] = [Environment]::GetEnvironmentVariable($n) } } finally { foreach ($n in $names) { [Environment]::SetEnvironmentVariable($n, $before[$n]) } }
Is 'folders and command interpreter as Windows knows them' (@($names | Where-Object { $now[$_] -ne $before[$_] } | ForEach-Object { "$_ $($now[$_])" }) -join ', ') ''
$main = [IO.File]::ReadAllText("$script:AppDir\PostInstall.ps1")
Ok 'that happens before the first folder is used' ($main.IndexOf('Reset-WindowsVariables') -gt 0 -and $main.IndexOf('Reset-WindowsVariables') -lt $main.IndexOf('ExpandEnvironmentVariables'))
$inst = [IO.File]::ReadAllText("$script:AppDir\Install.ps1"); Ok '... in the installer, too' ($inst.IndexOf('Reset-WindowsVariables') -gt 0 -and $inst.IndexOf('Reset-WindowsVariables') -lt $inst.IndexOf('$env:Program'))

# ---------------- winget: another one where Windows has its alias, and first in the search path
$local = $env:LOCALAPPDATA; $path = $env:Path; $env:LOCALAPPDATA = "$W\local"; $alias = "$W\local\Microsoft\WindowsApps"
foreach ($d in $alias, "$W\app 1.0", "$W\app 2.0") { [void][IO.Directory]::CreateDirectory($d); Set-Content -LiteralPath "$d\winget.exe" -Value 'x' }
$env:Path = "$alias;$path"
$script:Package = "$W\app 1.0"; $script:Protected = $true; $script:Looked = @()
function Get-AppxPackage { param($Name, $ErrorAction) if ($script:Package) { [pscustomobject]@{ Name = $Name; Version = '1.0.0.0'; InstallLocation = $script:Package } } }
$adminOnly = ${function:Test-AdminOnlyFolder}; function Test-AdminOnlyFolder { param($Path) $script:Looked += $Path; return $script:Protected }
$script:WingetExe = $null; Is 'a normal account: winget from the folder of its package' (Get-WingetPath) "$W\app 1.0\winget.exe"
Is '... which only administrators can change: that was looked at' ($script:Looked -join ', ') "$W\app 1.0"
$script:Package = "$W\app 2.0"; Is 'the Store has just updated winget: the new folder, although the old one is still there' (Get-WingetPath) "$W\app 2.0\winget.exe"
$script:Protected = $false; Is 'others can write to the folder Windows names: not started' (Get-WingetPath) ''
$script:Protected = $true; $script:Package = ''; Is 'Windows names no package: not the one in the search path either' (Get-WingetPath) ''
$script:WingetExe = "$alias\winget.exe"; Is '... nor one that was found before' (Get-WingetPath) ''
$script:Always = $true; $script:WingetExe = $null; Is 'FoxOS, where every program has administrator rights: the one Windows finds' (Get-WingetPath) "$alias\winget.exe"
Set-Item function:Test-AdminOnlyFolder $adminOnly; Remove-Item function:Get-AppxPackage; $env:LOCALAPPDATA = $local; $env:Path = $path; $script:WingetExe = $null
$script:Always = $false; Ok 'a folder in the account''s own AppData is not one that only administrators can change' (-not (Test-AdminOnlyFolder -Path $alias))

# ---------------- installers from the Desktop: a normal account runs a copy, and the copy is what is checked
$desk = "$W\Desktop\Browsers"; [void][IO.Directory]::CreateDirectory($desk); $setup = "$desk\ChromeSetup.exe"; Set-Content -LiteralPath $setup -Value 'the real one'; Set-Content -LiteralPath "$desk\version.dll" -Value 'evil'
$copy = "$script:WorkRoot\Desktop\ChromeSetup.exe"
Is 'a copy in the work folder' (Get-SafeCopy -Path $setup) $copy
Is '... alone, nothing that lay next to it' (@(Get-ChildItem -LiteralPath (Split-Path $copy) | ForEach-Object Name) -join ', ') 'ChromeSetup.exe'
$open = [IO.File]::Open($copy, 'Open', 'Read', 'Read'); try { $r = Get-SafeCopy -Path $setup } catch { $r = $_.Exception.Message } finally { $open.Dispose() }
Is '... used again while it is still open' $r $copy
Set-Content -LiteralPath $setup -Value 'a newer one'; [void](Get-SafeCopy -Path $setup); Is '... but not an old one' (Get-Content -LiteralPath $copy) 'a newer one'
$script:Always = $true; Is 'FoxOS: the file itself' (Get-SafeCopy -Path $setup) $setup; $script:Always = $false
$script:IsDryRun = $true; Is 'a dry run copies nothing' (Get-SafeCopy -Path $setup) $setup; $script:IsDryRun = $false
Is 'a program in Program Files stays where it is' (Get-SafeCopy -Path "$env:ProgramFiles\NVCleanstall\NVCleanstall.exe") "$env:ProgramFiles\NVCleanstall\NVCleanstall.exe"
$drive = Split-Path $W -Qualifier; if ($drive -eq $env:SystemDrive) { Is '... one that only seems to be there does not' (Get-SafeCopy -Path "$env:ProgramFiles\..$($setup.Substring(2))") $copy }

function Get-FileSigner { param($Path) $script:Checked = $Path; return [pscustomobject]@{ Valid = $true; By = $script:By; Status = '' } }
function Invoke-Program { param($FilePath, $Arguments, $TimeoutMinutes, [switch]$Hidden) $script:Ran = $FilePath; Set-Content -LiteralPath "$W\there.exe" -Value 'x'; return 0 }
function Find-DesktopFile { param($Folder, $Filter) return $setup }
function Install-WingetPackage { param($Id, $Name, $App) $script:Ran = "winget $Id"; return $true }
function Browser { $script:Ran = ''; Remove-Item -LiteralPath "$W\there.exe" -ErrorAction SilentlyContinue; [void](Install-Browser -Browser ([pscustomobject]@{ Name = 'Chrome'; LocalFilter = 'Chrome*.exe'; Signer = '^Google LLC$'; WingetId = 'Google.Chrome'; DetectPaths = @("$W\there.exe"); Url = 'x' }) -Hw ([pscustomobject]@{ CpuHasAvx2 = $true }) 6>$null); return $script:Ran }
$script:By = 'Google LLC'; Is 'a browser: checked and started is the copy' "$(Browser) | $script:Checked" "$copy | $copy"
$script:By = 'Somebody'; Is '... signed by somebody else: winget instead' (Browser) 'winget Google.Chrome'
Ok '... the copy is gone, the customer''s file is not' (-not (Test-Path -LiteralPath $copy) -and (Test-Path -LiteralPath $setup))
$script:Always = $true; $script:By = 'Google LLC'; Is 'FoxOS: the file on the Desktop, as before' (Browser) $setup; $script:Always = $false
$script:By = 'TechPowerUp LLC'; Is 'NVCleanstall from the Desktop: the copy' (Find-NVCleanstall -Signer '^TechPowerUp') $copy
Remove-Item function:Find-DesktopFile, function:Install-WingetPackage
$script:Plan = ''; function Get-DriverInstallPlan { param($File, $Category, [switch]$Silent, [switch]$PreferInf) $script:Plan = $File; throw 'enough' }
Install-DriverItem -Item ([pscustomobject]@{ Title = 'Intel Wi-Fi'; Version = '1'; Category = 'Other'; Url = $setup; Source = 'Desktop'; Targets = @(); Monitors = $null; Headers = @{} }) 6>$null; Is 'a driver from the Desktop: the copy is unpacked' $script:Plan $copy

# ---------------- links and files: another browser would get this app's rights
$opens = [IO.File]::ReadAllText("$script:AppDir\lib\Common.ps1"); $f = [Management.Automation.Language.Parser]::ParseInput($opens, [ref]$null, [ref]$null).Find({ $args[0] -is [Management.Automation.Language.FunctionDefinitionAst] -and $args[0].Name -eq 'Open-ForUser' }, $true)
Set-Item function:Open-ForUser $f.Body.GetScriptBlock()
function Start-Process { param($FilePath, $ArgumentList) $script:Opened = "$FilePath $ArgumentList".Trim() }
Open-ForUser 'https://x/a?b=c&d=e'; Is 'a normal account: Windows Explorer opens it, without those rights' $script:Opened "$env:windir\explorer.exe `"https://x/a?b=c&d=e`""
$script:Always = $true; Open-ForUser 'https://x/a?b=c&d=e'; Is 'FoxOS: directly, as before' $script:Opened 'https://x/a?b=c&d=e'; $script:Always = $false
Remove-Item function:Start-Process

# ---------------- and nothing new of that kind comes in: what the app starts by itself
$calls = foreach ($file in @(Get-ChildItem -LiteralPath "$script:AppDir\lib" -Filter *.ps1) + @(Get-Item -LiteralPath "$script:AppDir\PostInstall.ps1", "$script:AppDir\Install.ps1")) {
    [Management.Automation.Language.Parser]::ParseFile($file.FullName, [ref]$null, [ref]$null).FindAll({ $args[0] -is [Management.Automation.Language.CommandAst] }, $true) | ForEach-Object { [pscustomobject]@{ File = $file.Name; Name = $_.GetCommandName(); Text = $_.Extent.Text } }
}
Is 'programs that are started by their name only: they are all in System32' (@($calls | Where-Object { $_.Name -like '*.exe' } | ForEach-Object Name | Select-Object -Unique | Where-Object { -not (Test-Path -LiteralPath "$env:windir\System32\$_") }) -join ', ') ''
Is 'no window opens a link by itself' (@($calls | Where-Object { $_.Name -eq 'Start-Process' -and ($_.Text -match '\$this\.|://|\$Url|\$What' -and $_.Text -notmatch '^Start-Process (\$What$|-FilePath "\$env:windir\\explorer\.exe"|notepad\.exe )') } | ForEach-Object { "$($_.File): $($_.Text)" }) -join "`n") ''

Complete-Tests
