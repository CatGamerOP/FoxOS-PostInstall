<#
.SYNOPSIS
    Installs FoxOS Post-Install to C:\Program Files\FoxOS Post-Install with a "FoxOS Post-Install" Desktop shortcut.

.DESCRIPTION
    On this PC: copies this folder to C:\Program Files\FoxOS Post-Install, puts the shortcut on the Desktop of every
    user (the Public Desktop) and opens the app. Asks for administrator rights. Run from the installed folder, it only
    (re)creates the shortcut.
    The installed copy checks GitHub when it starts and updates itself to the latest release.

.PARAMETER ImageRoot
    For building a FoxOS image instead: the folder that is copied over C:\ when the image is built. The app goes to
    <ImageRoot>\Program Files\FoxOS Post-Install and the shortcut to <ImageRoot>\Users\Public\Desktop (every user's
    Desktop), pointing at C:\Program Files\FoxOS Post-Install. Nothing on this PC changes.

.PARAMETER NoStart
    Don't open the app after installing it on this PC.

.EXAMPLE
    .\Install.ps1 -ImageRoot "D:\FoxOS\Image"
#>
[CmdletBinding()]
param(
    [string]$ImageRoot,
    [switch]$NoStart
)

$ErrorActionPreference = 'Stop'
# Where PowerShell finds its commands: only in Windows' own folders. Otherwise the account's Documents folder comes first, and on a normal account
# any program could have put a command there, which would then run with administrator rights. (Before the first command, they all come from there.)
$env:PSModulePath = "$([Environment]::GetFolderPath('ProgramFiles'))\WindowsPowerShell\Modules;$PSHOME\Modules"
$here = $PSScriptRoot
foreach ($lib in 'Common', 'Setup') { . (Join-Path $here "lib\$lib.ps1") }
Reset-WindowsVariables
$programFiles = if ($env:ProgramW6432) { $env:ProgramW6432 } else { $env:ProgramFiles }
$final = Join-Path $programFiles $script:AppFolderName
$ps = Join-Path $env:SystemRoot 'System32\WindowsPowerShell\v1.0\powershell.exe'

try {
    if ($ImageRoot) {
        if (-not (Test-Path -LiteralPath $ImageRoot -PathType Container)) { throw "$ImageRoot doesn't exist" }
        $target = Join-Path $ImageRoot "Program Files\$($script:AppFolderName)"
        $lnk = Join-Path $ImageRoot "Users\Public\Desktop\$($script:ShortcutName)"
        Install-PostInstallApp -SourceDir $here -TargetDir $target -FinalDir $final -ShortcutPath $lnk
        Write-Host "Copied the app to  $target" -ForegroundColor Green
        Write-Host "Desktop shortcut   $lnk  (starts $final\PostInstall.ps1)" -ForegroundColor Green
        exit 0
    }

    if (-not (Test-IsAdmin)) {
        $a = @('-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', ('"{0}"' -f $PSCommandPath))
        if ($NoStart) { $a += '-NoStart' }
        Start-Process -FilePath $ps -ArgumentList ($a -join ' ') -Verb RunAs
        exit 0
    }
    $lnk = Join-Path ([Environment]::GetFolderPath('CommonDesktopDirectory')) $script:ShortcutName
    Install-PostInstallApp -SourceDir $here -TargetDir $final -FinalDir $final -ShortcutPath $lnk
    Write-Host "Installed to       $final" -ForegroundColor Green
    Write-Host "Desktop shortcut   $lnk" -ForegroundColor Green
    if (-not $NoStart) {
        Start-Process -FilePath $ps -ArgumentList ('-NoProfile -ExecutionPolicy Bypass -STA -File "{0}"' -f (Join-Path $final 'PostInstall.ps1')) -WorkingDirectory $final
    }
} catch {
    Write-Host "Install failed: $($_.Exception.Message)" -ForegroundColor Red
    if (-not $ImageRoot) { Start-Sleep -Seconds 10 }
    exit 1
}
