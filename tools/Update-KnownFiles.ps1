<#
.SYNOPSIS
    Tells FoxOS Post-Install which of FoxOS' own files it may start as administrator.

.DESCRIPTION
    The app starts these files only when their SHA-256 is on its list, so that nobody can slip it another file:
    - the FoxOS NVIDIA drivers on Google Drive: PostInstall\config\nvidia-drivers.json. The app reads this list from GitHub every
      time, so a new driver needs no new version of the app - only a line in the list. Drag the driver's .exe onto
      "Add NVIDIA driver.bat" in this folder, before or after uploading it.
    - the tweak scripts and tools in the FoxOS Desktop folders: PostInstall\config\desktop-files.json. Only used on PCs where the
      signed-in account isn't Windows' built-in Administrator. Run this with -Desktop after changing one of them in the image.
      Earlier versions stay on the list: older FoxOS images have them.

.PARAMETER Driver
    One or more drivers (.exe). A driver on the list with the same name is replaced.

.PARAMETER Desktop
    The Desktop folder of the FoxOS image: the one that holds 2. Tweaking.

.PARAMETER ConfigDir
    Where the lists are.

.PARAMETER LocalOnly
    Only change the list, don't offer to put it on GitHub.

.EXAMPLE
    powershell -ExecutionPolicy Bypass -File tools\Update-KnownFiles.ps1 -Desktop "D:\FoxOS image\Users\Default\Desktop"
#>
[CmdletBinding(PositionalBinding = $false)]
param(
    [Parameter(Position = 0, ValueFromRemainingArguments)][string[]]$Driver = @(),
    [string]$Desktop,
    [string]$ConfigDir,
    [switch]$LocalOnly
)
$ErrorActionPreference = 'Stop'
trap { Write-Host "That didn't work: $($_.Exception.Message)" -ForegroundColor Red; exit 1 }
$repo = Split-Path $PSScriptRoot -Parent
if (-not $ConfigDir) { $ConfigDir = Join-Path $repo 'PostInstall\config' }
foreach ($lib in 'Common', 'Hardware', 'Drivers', 'Tasks') { . (Join-Path $repo "PostInstall\lib\$lib.ps1") }
$settings = Read-JsonFile (Join-Path $repo 'PostInstall\config\settings.json')
$changed = New-Object System.Collections.Generic.List[string]
function Save-List { param([string]$Path, [string[]]$Lines) [IO.File]::WriteAllText($Path, (($Lines -join "`r`n") + "`r`n"), (New-Object Text.UTF8Encoding($false))) }

if ($Driver.Count) {
    $path = Join-Path $ConfigDir 'nvidia-drivers.json'
    $list = New-Object System.Collections.Generic.List[object]
    if (Test-Path -LiteralPath $path) { foreach ($d in (Read-JsonFile $path)) { $list.Add($d) } }
    $online = @(try { Get-GoogleDriveFolderFiles -FolderId $settings.Nvidia.DriveFolderId } catch { Write-Host "The Google Drive folder can't be read right now: $($_.Exception.Message)" -ForegroundColor Yellow })
    foreach ($f in $Driver) {
        if (-not (Test-Path -LiteralPath $f -PathType Leaf)) { throw "there is no file $f" }
        $file = Get-Item -LiteralPath $f
        if ($file.Extension -ne '.exe') { throw "$($file.Name) is not a driver (.exe)" }
        Write-Host "Reading $($file.Name) ($([int]($file.Length / 1MB)) MB)..."
        $hash = (Get-FileHash -LiteralPath $file.FullName -Algorithm SHA256).Hash.ToLowerInvariant()
        $there = @($online | Where-Object Name -eq $file.Name)[0]
        for ($i = $list.Count - 1; $i -ge 0; $i--) { if ($list[$i].Name -eq $file.Name) { $list.RemoveAt($i) } }
        $list.Add([pscustomobject]@{ Name = $file.Name; Id = [string]$there.Id; Size = $file.Length; Sha256 = $hash })
        $changed.Add($file.Name)
        Write-Host "  SHA-256 $hash" -ForegroundColor Green
        if (-not $there) { Write-Host '  Not in the Google Drive folder yet: upload it with exactly this name.' -ForegroundColor Yellow }
        if ($file.Name -notmatch '(?<!\d)\d{3}\.\d{2}(?!\d)') { Write-Host '  There is no version in its name (like 621.35), so the app cannot tell which cards it is for.' -ForegroundColor Yellow }
    }
    $rows = @($list | Sort-Object { [regex]::Match($_.Name, '\d{3}\.\d{2}').Value }, Name -Descending | ForEach-Object { '  { "Name": ' + (ConvertTo-Json ([string]$_.Name)) + ', "Id": "' + $_.Id + '", "Size": ' + $_.Size + ', "Sha256": "' + $_.Sha256 + '" }' })
    Save-List $path (@('[') + @(for ($i = 0; $i -lt $rows.Count; $i++) { $rows[$i] + $(if ($i -lt $rows.Count - 1) { ',' }) }) + ']')
}

if ($Desktop) {
    $path = Join-Path $ConfigDir 'desktop-files.json'
    $old = if (Test-Path -LiteralPath $path) { Read-JsonFile $path } else { [pscustomobject]@{} }
    $tool = $settings.Nvidia.ProfileInspector
    $names = @($settings.Browsers | ForEach-Object { $_.TweakScripts }) + @($settings.AppTweaks.DiscordDebloat, $settings.AppTweaks.SpotifyDebloat, $tool) +
        @($settings.Nvidia.ProfileInspectorFiles | ForEach-Object { Join-Path (Split-Path $tool -Parent) $_ }) | Where-Object { $_ } | Sort-Object -Unique
    $rows = @(foreach ($n in $names) {
            $file = Join-Path $Desktop $n
            $known = @($old.$n | Where-Object { $_ })
            if (Test-Path -LiteralPath $file) {
                $hash = (Get-FileHash -LiteralPath $file -Algorithm SHA256).Hash.ToLowerInvariant()
                if ($known -notcontains $hash) { $known = @($hash) + $known; $changed.Add((Split-Path $n -Leaf)); Write-Host "New version: $n" -ForegroundColor Green }
            } else { Write-Host "Not there: $n" -ForegroundColor Yellow }
            if ($known) { '  ' + (ConvertTo-Json $n) + ': [ ' + (@($known | ForEach-Object { "`"$_`"" }) -join ', ') + ' ]' }
        })
    Save-List $path (@('{') + @(for ($i = 0; $i -lt $rows.Count; $i++) { $rows[$i] + $(if ($i -lt $rows.Count - 1) { ',' }) }) + '}')
}

if ($LocalOnly) { Write-Host $(if ($changed.Count) { "The list is saved: $path" } else { 'Nothing new.' }); return }

# On GitHub it counts for every copy of the app right away. (git writes its messages to the error stream: they don't stop this script.)
$ErrorActionPreference = 'Continue'
$files = 'PostInstall/config/nvidia-drivers.json', 'PostInstall/config/desktop-files.json'
function Invoke-Git { $out = @(& git.exe -C $repo @args 2>&1 | ForEach-Object { "$_" }); $script:GitOk = $LASTEXITCODE -eq 0; return $out }
$saved = 'The list is saved in this folder, but not on GitHub yet, so the app does not know it'
[void](Invoke-Git fetch --quiet origin main)
if (-not $script:GitOk) { Write-Host "${saved}: GitHub can't be reached. Run this again later." -ForegroundColor Yellow; exit 1 }
if (-not @(Invoke-Git diff --name-only origin/main -- @files).Count) { Write-Host 'Nothing new: GitHub has the same list.'; return }
if ("$(Invoke-Git rev-parse --abbrev-ref HEAD)" -ne 'main' -or @(Invoke-Git diff --name-only origin/main..HEAD | Where-Object { $files -notcontains $_ }).Count) {
    Write-Host "${saved}: this folder has other changes that aren't on GitHub. Commit the list too and send it together with them." -ForegroundColor Yellow
    exit 1
}
if ((Read-Host 'Put the list on GitHub now, so that every copy of FoxOS Post-Install knows it? (y/n)') -notmatch '^\s*y') { Write-Host "$saved. Run this again to send it."; return }
[void](Invoke-Git add -- @files)
if (@(Invoke-Git diff --cached --name-only -- @files).Count) { [void](Invoke-Git commit --quiet -m "Known files$(if ($changed.Count) { ": $($changed -join ', ')" })" -- @files) }
$said = Invoke-Git push --quiet origin main
if ($script:GitOk) { Write-Host 'Done: it is on GitHub.' -ForegroundColor Green } else { Write-Host "${saved}: GitHub didn't take it. Run this again later.`n$($said -join "`n")" -ForegroundColor Red; exit 1 }
