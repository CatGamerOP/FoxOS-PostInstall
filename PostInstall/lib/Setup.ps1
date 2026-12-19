# Installing FoxOS Post-Install (C:\Program Files\FoxOS Post-Install plus a Desktop shortcut, on this PC or into a
# FoxOS image folder) and updating an installed copy from the latest GitHub release.
# Windows PowerShell 5.1 compatible. Keep this file ASCII-only.

$script:AppFolderName = 'FoxOS Post-Install'
$script:ShortcutName = 'FoxOS Post-Install.lnk'

# 1.2 -> 1.2.0.0, so that 1.2 and 1.2.0 compare equal.
function ConvertTo-FullVersion {
    param([version]$Version)
    return New-Object Version($Version.Major, $Version.Minor, [Math]::Max($Version.Build, 0), [Math]::Max($Version.Revision, 0))
}

# Version of the copy in -AppDir (its version.txt), 0.0.0.0 when unknown.
function Get-AppVersion {
    param([Parameter(Mandatory)][string]$AppDir)
    $text = ''
    try { $text = ([string](Get-Content -LiteralPath (Join-Path $AppDir 'version.txt') -Raw -ErrorAction Stop)).Trim() } catch {}
    $v = $null
    if ([version]::TryParse($text, [ref]$v)) { return (ConvertTo-FullVersion $v) }
    return [version]'0.0.0.0'
}

# Release tag 'v1.2.0' -> 1.2.0.0; $null when the tag isn't a version number.
function ConvertTo-ReleaseVersion {
    param([string]$Tag)
    $text = ([string]$Tag).Trim() -replace '^[vV]', ''
    $v = $null
    if ([version]::TryParse($text, [ref]$v)) { return (ConvertTo-FullVersion $v) }
    return $null
}

# Only an installed copy (under Program Files, where only administrators can write) updates itself - never a
# downloaded or development folder.
function Test-UpdatableInstall {
    param([Parameter(Mandatory)][string]$AppDir)
    $full = [IO.Path]::GetFullPath($AppDir).TrimEnd('\') + '\'
    foreach ($pf in @($env:ProgramW6432, $env:ProgramFiles)) {
        if ($pf -and $full.StartsWith($pf.TrimEnd('\') + '\', [StringComparison]::OrdinalIgnoreCase)) { return $true }
    }
    return $false
}

# Copies every file under -From to the same place under -To (creates folders, overwrites files, keeps other files).
# -Skip: paths relative to -From that are not copied.
function Copy-FolderContents {
    param([Parameter(Mandatory)][string]$From, [Parameter(Mandatory)][string]$To, [string[]]$Skip = @())
    $root = [IO.Path]::GetFullPath($From).TrimEnd('\')
    $files = @(Get-ChildItem -LiteralPath $root -Recurse -File -Force -ErrorAction Stop)
    foreach ($f in $files) {
        $rel = $f.FullName.Substring($root.Length + 1)
        if ($Skip -contains $rel) { continue }
        $dest = Join-Path $To $rel
        [void][IO.Directory]::CreateDirectory((Split-Path $dest -Parent))
        Copy-Item -LiteralPath $f.FullName -Destination $dest -Force -ErrorAction Stop
    }
}

# Desktop shortcut that starts the app in -AppDir: the folder as it is on the PC that runs it, so for an image
# C:\Program Files\FoxOS Post-Install even though the files are copied elsewhere now. FoxOS icon, and "Run as
# administrator" set, so there is one UAC prompt and no extra window before it.
function New-AppShortcut {
    param([Parameter(Mandatory)][string]$Path, [Parameter(Mandatory)][string]$AppDir)
    [void][IO.Directory]::CreateDirectory((Split-Path $Path -Parent))
    if (Test-Path -LiteralPath $Path) { Remove-Item -LiteralPath $Path -Force }
    $ws = New-Object -ComObject WScript.Shell
    try {
        $lnk = $ws.CreateShortcut($Path)
        $lnk.TargetPath = Join-Path $env:SystemRoot 'System32\WindowsPowerShell\v1.0\powershell.exe'
        $lnk.Arguments = '-NoProfile -ExecutionPolicy Bypass -STA -File "{0}"' -f (Join-Path $AppDir 'PostInstall.ps1')
        $lnk.WorkingDirectory = $AppDir
        $lnk.IconLocation = (Join-Path $AppDir 'FoxOS.ico') + ',0'
        $lnk.Description = 'FoxOS post-install: drivers, apps and the guide''s tweaks'
        $lnk.Save()
    } finally { [void][Runtime.InteropServices.Marshal]::ReleaseComObject($ws) }
    # LinkFlags (offset 0x14) bit 0x2000 = RunAsUser.
    $b = [IO.File]::ReadAllBytes($Path)
    $b[0x15] = $b[0x15] -bor 0x20
    [IO.File]::WriteAllBytes($Path, $b)
}

# Copies the app from -SourceDir to -TargetDir and creates the shortcut -ShortcutPath, which starts it from
# -FinalDir (where -TargetDir is on the PC that runs it: the same folder on this PC, C:\Program Files\... for an image).
function Install-PostInstallApp {
    param(
        [Parameter(Mandatory)][string]$SourceDir, [Parameter(Mandatory)][string]$TargetDir,
        [Parameter(Mandatory)][string]$FinalDir, [Parameter(Mandatory)][string]$ShortcutPath
    )
    foreach ($f in 'PostInstall.ps1', 'lib\Common.ps1', 'config\settings.json') {
        if (-not (Test-Path -LiteralPath (Join-Path $SourceDir $f))) { throw "$SourceDir has no $f - run this from the extracted PostInstall folder" }
    }
    $src = [IO.Path]::GetFullPath($SourceDir).TrimEnd('\')
    $dst = [IO.Path]::GetFullPath($TargetDir).TrimEnd('\')
    if ($src -ne $dst) { Copy-FolderContents -From $src -To $dst }   # running Install from the installed copy: nothing to copy
    # Files from a downloaded zip are marked as from the internet; the installed copy shouldn't be.
    Get-ChildItem -LiteralPath $dst -Recurse -File -Force | Unblock-File -ErrorAction SilentlyContinue
    New-AppShortcut -Path $ShortcutPath -AppDir $FinalDir
}

# Checks the latest GitHub release (-Config: Repo, Asset) and, when it is newer than the copy in -AppDir, replaces
# the copy's files with it. Returns $true when -AppDir now holds the new version (the caller starts that), $false
# when it is up to date or anything failed (then the copy is unchanged). Uses Common.ps1 (Get-WebJson, Save-WebFile).
function Update-PostInstallApp {
    param([Parameter(Mandatory)][string]$AppDir, [Parameter(Mandatory)]$Config)
    $current = Get-AppVersion -AppDir $AppDir
    Write-Log "Checking GitHub for a newer FoxOS Post-Install..." 'Step'
    try { $rel = Get-WebJson -Url "https://api.github.com/repos/$($Config.Repo)/releases/latest" -TimeoutSec 15 }
    catch { Write-Log "Couldn't check for a newer version: $($_.Exception.Message)" 'Warn'; return $false }
    $latest = ConvertTo-ReleaseVersion $rel.tag_name
    if (-not $latest) { Write-Log "The latest release has an unexpected tag '$($rel.tag_name)' - not updating." 'Warn'; return $false }
    if ($latest -le $current) { Write-Log "Up to date (latest release: $($rel.tag_name))." 'Ok'; return $false }
    $asset = @($rel.assets) | Where-Object { $_.name -eq $Config.Asset } | Select-Object -First 1
    if (-not $asset) { Write-Log "Release $($rel.tag_name) has no $($Config.Asset) - not updating." 'Warn'; return $false }
    if ($script:IsDryRun) { Write-Log "would update FoxOS Post-Install $($current.ToString(3)) -> $($rel.tag_name)" 'Dry'; return $false }

    # Two copies started at once (a double-click on the shortcut) must not update over each other.
    $lock = New-Object Threading.Mutex($false, 'Local\FoxOS-PostInstall-Update')
    $locked = $false
    try { $locked = $lock.WaitOne(0) } catch [Threading.AbandonedMutexException] { $locked = $true }
    if (-not $locked) { Write-Log 'Another FoxOS Post-Install window is updating - running this version.' 'Warn'; $lock.Dispose(); return $false }
    try { return (Install-ReleaseUpdate -AppDir $AppDir -Release $rel -Asset $asset -Current $current -Latest $latest) }
    finally { $lock.ReleaseMutex(); $lock.Dispose() }
}

# The download and file swap of Update-PostInstallApp (run while it holds the update lock).
function Install-ReleaseUpdate {
    param([string]$AppDir, $Release, $Asset, [version]$Current, [version]$Latest)
    $rel = $Release; $asset = $Asset; $current = $Current; $latest = $Latest
    Write-Log "Updating FoxOS Post-Install $($current.ToString(3)) -> $($rel.tag_name)" 'Step'
    # Next to the app folder, so as protected as it (Program Files).
    $stage = "$($AppDir.TrimEnd('\')).update"
    $backup = "$($AppDir.TrimEnd('\')).backup"
    try {
        if (Test-Path -LiteralPath $stage) { Remove-Item -LiteralPath $stage -Recurse -Force -ErrorAction Stop }
        [void][IO.Directory]::CreateDirectory($stage)
        $zip = Save-WebFile -Url $asset.browser_download_url -Destination (Join-Path $stage 'release.zip')
        if ([string]$asset.digest -match '^sha256:([0-9a-fA-F]{64})$') {
            $want = $Matches[1]
            $hash = (Get-FileHash -LiteralPath $zip -Algorithm SHA256).Hash
            if ($hash -ne $want) { throw "the download doesn't match the release's SHA-256" }
        }
        Add-Type -AssemblyName System.IO.Compression.FileSystem
        [IO.Compression.ZipFile]::ExtractToDirectory($zip, (Join-Path $stage 'x'))
        $new = Join-Path $stage 'x\PostInstall'
        foreach ($f in 'PostInstall.ps1', 'lib\Common.ps1', 'config\settings.json') {
            if (-not (Test-Path -LiteralPath (Join-Path $new $f))) { throw "the release zip has no PostInstall\$f" }
        }
    } catch {
        Write-Log "Update failed, running this version: $($_.Exception.Message)" 'Warn'
        Remove-Item -LiteralPath $stage -Recurse -Force -ErrorAction SilentlyContinue
        return $false
    }
    # Back up the current files, copy the new ones over them; on any error put the backup back.
    # version.txt goes away first and is written last: if the copy is cut off (window closed, power lost), the
    # half-updated folder has no version and the next start updates it again.
    $versionFile = Join-Path $AppDir 'version.txt'
    try {
        if (Test-Path -LiteralPath $backup) { Remove-Item -LiteralPath $backup -Recurse -Force -ErrorAction Stop }
        Copy-FolderContents -From $AppDir -To $backup
        try {
            if (Test-Path -LiteralPath $versionFile) { Remove-Item -LiteralPath $versionFile -Force -ErrorAction Stop }
            Copy-FolderContents -From $new -To $AppDir -Skip 'version.txt'
            # The release tag is the version from now on, even if the zip's version.txt was not updated.
            Set-Content -LiteralPath $versionFile -Value ($rel.tag_name.Trim() -replace '^[vV]', '') -Encoding ASCII -ErrorAction Stop
        } catch {
            $err = $_.Exception.Message
            try { Copy-FolderContents -From $backup -To $AppDir; Write-Log "Update failed, kept this version: $err" 'Warn' }
            catch { Write-Log "Update failed ($err) and the old files couldn't all be put back: $($_.Exception.Message). They are in $backup." 'Error'; return $false }
            Remove-Item -LiteralPath $stage, $backup -Recurse -Force -ErrorAction SilentlyContinue
            return $false
        }
    } catch {
        Write-Log "Update failed, running this version: $($_.Exception.Message)" 'Warn'
        Remove-Item -LiteralPath $stage, $backup -Recurse -Force -ErrorAction SilentlyContinue
        return $false
    }
    Remove-Item -LiteralPath $stage, $backup -Recurse -Force -ErrorAction SilentlyContinue
    Write-Log "Updated to $($rel.tag_name)." 'Ok'
    return $true
}
