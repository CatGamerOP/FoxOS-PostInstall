# Installing FoxOS Post-Install (C:\Program Files\FoxOS Post-Install plus a Desktop shortcut, on this PC or into a
# FoxOS image folder) and updating the copy that was started from the latest GitHub release.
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

# The version this window runs. Another window may update the folder while this one is open.
$script:RunningVersion = Get-AppVersion -AppDir (Split-Path $PSScriptRoot -Parent)

# Release tag 'v1.2.0' -> 1.2.0.0; $null when the tag isn't a version number.
function ConvertTo-ReleaseVersion {
    param([string]$Tag)
    $text = ([string]$Tag).Trim() -replace '^[vV]', ''
    $v = $null
    if ([version]::TryParse($text, [ref]$v)) { return (ConvertTo-FullVersion $v) }
    return $null
}

# An installed copy is under Program Files, where only administrators can write.
function Test-InstalledCopy {
    param([Parameter(Mandatory)][string]$AppDir)
    $full = [IO.Path]::GetFullPath($AppDir).TrimEnd('\')
    foreach ($pf in @($env:ProgramW6432, $env:ProgramFiles)) {
        if ($pf -and $full.StartsWith($pf.TrimEnd('\') + '\', [StringComparison]::OrdinalIgnoreCase)) { return $true }
    }
    return $false
}

# Every copy updates itself, except an older version that an update has kept (see Install-ReleaseUpdate) and one in a git
# checkout of this project: that one is being worked on, so a release must never replace its files.
function Test-UpdatableInstall {
    param([Parameter(Mandatory)][string]$AppDir)
    if (Test-InstalledCopy -AppDir $AppDir) { return $true }
    if ($script:WorkRoot -and [IO.Path]::GetFullPath($AppDir).StartsWith((Join-Path $script:WorkRoot 'Update\'), [StringComparison]::OrdinalIgnoreCase)) { return $false }
    for ($d = [IO.DirectoryInfo]$AppDir; $d; $d = $d.Parent) {
        if ((Test-Path -LiteralPath (Join-Path $d.FullName '.git')) -and (Test-Path -LiteralPath (Join-Path $d.FullName 'PostInstall\PostInstall.ps1'))) { return $false }
    }
    return $true
}

# Every file under -Dir, as paths relative to it.
function Get-FolderFiles {
    param([Parameter(Mandatory)][string]$Dir)
    $root = [IO.Path]::GetFullPath($Dir).TrimEnd('\')
    return @(Get-ChildItem -LiteralPath $root -Recurse -File -Force -ErrorAction Stop | ForEach-Object { $_.FullName.Substring($root.Length + 1) })
}

# Copies files from -From to the same place under -To (creates folders, overwrites files, keeps other files).
# -Files: which ones, as paths relative to -From. All of them when left out.
function Copy-FolderContents {
    param([Parameter(Mandatory)][string]$From, [Parameter(Mandatory)][string]$To, [string[]]$Files)
    if (-not $PSBoundParameters.ContainsKey('Files')) { $Files = Get-FolderFiles -Dir $From }
    foreach ($rel in $Files) {
        $dest = Join-Path $To $rel
        [void][IO.Directory]::CreateDirectory((Split-Path $dest -Parent))
        Copy-Item -LiteralPath (Join-Path $From $rel) -Destination $dest -Force -ErrorAction Stop
    }
}

# Takes out of a shortcut what Windows notes in it about the PC it was made on: the PC's name and its network card's address
# (tracker), the drive's serial number and name (link info), the ID of the Windows account (property store) and the way from the
# shortcut to its target. What it starts, how, its icon and text stay, and Windows is told not to note the first two again.
# Goes by Microsoft's description of the file (MS-SHLLINK). A file that isn't understood to its last byte is left as it is, with an error.
function Remove-ShortcutTraces {
    param([Parameter(Mandatory)][string]$Path)
    $ErrorActionPreference = 'Stop'   # whatever the caller has set: after an error nothing may be written
    $file = (Get-Item -LiteralPath $Path -Force).FullName
    $b = [IO.File]::ReadAllBytes($file)
    if ($b.Length -lt 80 -or [BitConverter]::ToString($b, 0, 20) -ne '4C-00-00-00-01-14-02-00-00-00-00-00-C0-00-00-00-00-00-00-46') { throw "$Path is no shortcut" }
    $flags = [BitConverter]::ToInt32($b, 20)
    if (-not ($flags -band 0x80)) { throw "$Path is no shortcut with Unicode texts" }
    $keep = New-Object 'Collections.Generic.List[int[]]'   # the parts that stay: where each starts, how long it is
    $keep.Add(@(0, 76)); $at = 76
    if ($flags -band 0x1) { $n = 2 + [BitConverter]::ToUInt16($b, $at); $keep.Add(@($at, $n)); $at += $n }   # the target
    if ($flags -band 0x2) { $n = [BitConverter]::ToInt32($b, $at); if ($n -lt 28) { throw "$Path is damaged" }; $at += $n }   # link info
    foreach ($bit in 0x4, 0x8, 0x10, 0x20, 0x40) {   # text, way to the target, start folder, arguments, icon
        if (-not ($flags -band $bit)) { continue }
        $n = 2 + 2 * [BitConverter]::ToUInt16($b, $at)
        if ($bit -ne 0x8) { $keep.Add(@($at, $n)) }
        $at += $n
    }
    while ($true) {
        $n = [BitConverter]::ToInt32($b, $at)
        if ($n -ge 0 -and $n -lt 4) { $at += 4; break }   # the end
        if ($n -lt 8) { throw "$Path is damaged" }
        if ([BitConverter]::ToInt32($b, $at + 4) -notin 0xA0000003, 0xA0000009) { $keep.Add(@($at, $n)) }   # tracker, property store
        $at += $n
    }
    if ($at -ne $b.Length) { throw "$Path is damaged" }
    $out = New-Object IO.MemoryStream
    foreach ($p in $keep) { $out.Write($b, $p[0], $p[1]) }
    $out.Write((New-Object byte[] 4), 0, 4)
    $clean = $out.ToArray()
    # No link info, way to the target and property store in it any more (0x8000A); don't add link info and tracker (0x40100).
    [BitConverter]::GetBytes([int](($flags -band -bnot 0x8000A) -bor 0x40100)).CopyTo($clean, 20)
    [IO.File]::WriteAllBytes($file, $clean)
}

# Desktop shortcut that starts the app in -AppDir: the folder as it is on the PC that runs it, so for an image
# C:\Program Files\FoxOS Post-Install even though the files are copied elsewhere now. FoxOS icon, and "Run as
# administrator" set, so there is one UAC prompt and no extra window before it.
# -ForImage: it goes to everybody, so without what Windows notes about this PC, or not at all.
function New-AppShortcut {
    param([Parameter(Mandatory)][string]$Path, [Parameter(Mandatory)][string]$AppDir, [switch]$ForImage)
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
    try { Remove-ShortcutTraces -Path $Path }
    catch { if ($ForImage) { Remove-Item -LiteralPath $Path -Force; throw } }   # on a PC of its own it works just as well with them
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
    New-AppShortcut -Path $ShortcutPath -AppDir $FinalDir -ForImage:($dst -ne [IO.Path]::GetFullPath($FinalDir).TrimEnd('\'))
}

# The files of a release the way its page on github.com lists them: name, digest (sha256:...) and browser_download_url, like the
# "assets" of GitHub's API.
function Get-ReleasePageAssets {
    param([Parameter(Mandatory)][string]$Repo, [Parameter(Mandatory)][string]$Tag)
    $html = Get-WebText -Url "https://github.com/$Repo/releases/expanded_assets/$Tag" -TimeoutSec 15
    foreach ($row in @($html -split '<li\b' | Select-Object -Skip 1)) {
        $link = [regex]::Match($row, 'href="(/[^"/]+/[^"/]+/releases/download/[^"/]+/([^"/]+))"')
        if (-not $link.Success) { continue }
        [pscustomobject]@{
            name                 = [uri]::UnescapeDataString([Net.WebUtility]::HtmlDecode($link.Groups[2].Value))
            digest               = [regex]::Match($row, 'sha256:[0-9a-f]{64}').Value
            browser_download_url = 'https://github.com' + $link.Groups[1].Value
        }
    }
}

# Where an address leads to, without following it.
function Get-RedirectTarget {
    param([Parameter(Mandatory)][string]$Url)
    $req = [Net.HttpWebRequest]::Create($Url)
    $req.UserAgent = $script:UA
    $req.Method = 'HEAD'
    $req.AllowAutoRedirect = $false
    $req.Timeout = 10000
    $resp = $req.GetResponse()
    try { return [string]$resp.Headers['Location'] } finally { $resp.Close() }
}

# The latest release of a GitHub project: tag_name and assets, each with its digest. GitHub's API answers only 60 requests an hour
# per internet address, and some providers share one address between many homes. Without an answer the website tells the same:
# releases/latest leads to releases/tag/v1.3.0, and that page names the files and their SHA-256.
function Get-GitHubRelease {
    param([Parameter(Mandatory)][string]$Repo)
    try { return (Get-WebJson -Url "https://api.github.com/repos/$Repo/releases/latest" -TimeoutSec 15) }
    catch { $why = $_.Exception.Message }
    $to = Get-RedirectTarget -Url "https://github.com/$Repo/releases/latest"
    if ($to -notmatch '/releases/tag/([^/?#]+)$') { throw $why }
    return [pscustomobject]@{ tag_name = [uri]::UnescapeDataString($Matches[1]); assets = @(Get-ReleasePageAssets -Repo $Repo -Tag $Matches[1]) }
}

# The latest release of this app (-Config: Repo, Asset).
function Get-LatestRelease {
    param([Parameter(Mandatory)]$Config)
    return (Get-GitHubRelease -Repo $Config.Repo)
}

# Checks the latest GitHub release (-Config: Repo, Asset) and, when it is newer than the copy in -AppDir, replaces
# the copy's files with it. Returns $true when -AppDir now holds the new version (the caller starts that), $false
# when it is up to date or anything failed (then the copy is unchanged). Uses Common.ps1 (Get-WebJson, Save-WebFile).
function Update-PostInstallApp {
    param([Parameter(Mandatory)][string]$AppDir, [Parameter(Mandatory)]$Config, [version]$Running = $script:RunningVersion)
    Write-Log "Checking GitHub for a newer FoxOS Post-Install..." 'Step'
    try { $rel = Get-LatestRelease -Config $Config }
    catch { Write-Log "Couldn't check for a newer version: $($_.Exception.Message)" 'Warn'; return $false }
    $latest = ConvertTo-ReleaseVersion $rel.tag_name
    if (-not $latest) { Write-Log "The latest release has an unexpected tag '$($rel.tag_name)' - not updating." 'Warn'; return $false }
    if ($latest -le $Running) { Write-Log "Up to date (latest release: $($rel.tag_name))." 'Ok'; return $false }
    $asset = @($rel.assets) | Where-Object { $_.name -eq $Config.Asset } | Select-Object -First 1
    if (-not $asset) { Write-Log "Release $($rel.tag_name) has no $($Config.Asset) - not updating." 'Warn'; return $false }
    if ($script:IsDryRun) { Write-Log "would update FoxOS Post-Install $($Running.ToString(3)) -> $($rel.tag_name)" 'Dry'; return $false }

    # Two windows started at once (a second double-click on the shortcut) must not update over each other: the second one
    # waits for the first, then has the new version too.
    $lock = New-Object Threading.Mutex($false, 'Local\FoxOS-PostInstall-Update')
    $locked = $false
    foreach ($seconds in 0, 120) {
        if ($seconds) { Write-Log 'Another FoxOS Post-Install window is updating - waiting for it...' 'Step' }
        try { $locked = $lock.WaitOne($seconds * 1000) } catch [Threading.AbandonedMutexException] { $locked = $true }
        if ($locked) { break }
    }
    if (-not $locked) { Write-Log 'The other window is still updating - running this version.' 'Warn'; $lock.Dispose(); return $false }
    try {
        if ((Get-AppVersion -AppDir $AppDir) -ge $latest) { Write-Log "Another window has updated this copy to $($rel.tag_name)." 'Ok'; return $true }
        return (Install-ReleaseUpdate -AppDir $AppDir -Release $rel -Asset $asset -Current $Running)
    } finally { $lock.ReleaseMutex(); $lock.Dispose() }
}

# The download and file swap of Update-PostInstallApp (run while it holds the update lock).
function Install-ReleaseUpdate {
    param([string]$AppDir, $Release, $Asset, [version]$Current)
    Write-Log "Updating FoxOS Post-Install $($Current.ToString(3)) -> $($Release.tag_name)" 'Step'
    # The download and the replaced files: next to an installed copy, so as protected as it (Program Files). For a copy in
    # any other folder in the work folder, so that nothing appears on the Desktop or a USB stick. There the replaced files
    # are kept, in a folder per update: someone may have changed one by hand.
    $installed = Test-InstalledCopy -AppDir $AppDir
    if ($installed) { $stage = "$($AppDir.TrimEnd('\')).update"; $backup = "$($AppDir.TrimEnd('\')).backup" }
    else {
        $kept = Join-Path $script:WorkRoot 'Update'
        $stage = Join-Path $kept 'new'
        $backup = Join-Path $kept ('{0:yyyyMMdd_HHmmss_fff}_{1}' -f (Get-Date), $Current.ToString(3))
    }
    try {
        # The new version runs as administrator, so it has to be exactly the file GitHub names. Without that it isn't installed.
        if ([string]$Asset.digest -notmatch '^sha256:([0-9a-fA-F]{64})$') { throw "GitHub gives no SHA-256 for the new version, so the download can't be checked" }
        $want = $Matches[1]
        if (Test-Path -LiteralPath $stage) { Remove-Item -LiteralPath $stage -Recurse -Force -ErrorAction Stop }
        [void][IO.Directory]::CreateDirectory($stage)
        $zip = Save-WebFile -Url $Asset.browser_download_url -Destination (Join-Path $stage 'release.zip')
        $hash = (Get-FileHash -LiteralPath $zip -Algorithm SHA256).Hash
        if ($hash -ne $want) { throw "the download doesn't match the release's SHA-256" }
        Add-Type -AssemblyName System.IO.Compression.FileSystem
        [IO.Compression.ZipFile]::ExtractToDirectory($zip, (Join-Path $stage 'x'))
        $new = Join-Path $stage 'x\PostInstall'
        foreach ($f in 'PostInstall.ps1', 'lib\Common.ps1', 'config\settings.json') {
            if (-not (Test-Path -LiteralPath (Join-Path $new $f))) { throw "the release zip has no PostInstall\$f" }
        }
        # A copy that doesn't start any more can't take the fixed release either, so a release with a typo isn't installed.
        foreach ($f in Get-ChildItem -LiteralPath $new -Recurse -File -Filter *.ps1) {
            $typos = $null
            [void][Management.Automation.Language.Parser]::ParseFile($f.FullName, [ref]$null, [ref]$typos)
            if ($typos) { throw "$($f.Name) in the new version has an error in line $($typos[0].Extent.StartLineNumber): $($typos[0].Message)" }
        }
        foreach ($f in Get-ChildItem -LiteralPath (Join-Path $new 'config') -File -Filter *.json) {
            try {
                if (-not "$(Get-Content -LiteralPath $f.FullName -Raw -Encoding UTF8 -ErrorAction Stop)".Trim()) { throw 'it is empty' }
                [void](Read-JsonFile $f.FullName)
            } catch { throw "$($f.Name) in the new version is not valid JSON: $($_.Exception.Message)" }
        }
    } catch {
        Write-Log "Update failed, running this version: $($_.Exception.Message)" 'Warn'
        Remove-Item -LiteralPath $stage -Recurse -Force -ErrorAction SilentlyContinue
        return $false
    }
    # Back up the files the new version replaces and copy the new ones over them; on any error put the old ones back.
    # Whatever else is in the folder stays as it is and isn't backed up (someone may have unpacked the app into Downloads).
    # version.txt loses its version first and gets the new one last: if the copy is cut off (window closed, power lost),
    # the next start updates the half-updated folder again. It also shows whether the folder can be written at all.
    $versionFile = Join-Path $AppDir 'version.txt'
    try {
        if (Test-Path -LiteralPath $backup) { Remove-Item -LiteralPath $backup -Recurse -Force -ErrorAction Stop }
        $files = @(Get-FolderFiles -Dir $new | Where-Object { $_ -ne 'version.txt' })
        foreach ($f in $files) { if (Test-Path -LiteralPath (Join-Path $AppDir $f) -PathType Container) { throw "the new version has a file named $f, but that is a folder here" } }
        $had = @(@($files) + 'version.txt' | Where-Object { Test-Path -LiteralPath (Join-Path $AppDir $_) -PathType Leaf })
        Copy-FolderContents -From $AppDir -To $backup -Files $had
        Set-Content -LiteralPath $versionFile -Value 'updating' -Encoding ASCII -Force -ErrorAction Stop
    } catch {
        # Nothing is replaced yet, e.g. on a write-protected USB stick.
        Write-Log "Update failed, running this version: $($_.Exception.Message)" 'Warn'
        Remove-Item -LiteralPath $stage, $backup -Recurse -Force -ErrorAction SilentlyContinue
        return $false
    }
    try {
        Copy-FolderContents -From $new -To $AppDir -Files $files
        # The release tag is the version from now on, even if the zip's version.txt was not updated.
        Set-Content -LiteralPath $versionFile -Value ($Release.tag_name.Trim() -replace '^[vV]', '') -Encoding ASCII -Force -ErrorAction Stop
    } catch {
        $err = $_.Exception.Message
        $lost = @(foreach ($f in $had) {
                try { Copy-FolderContents -From $backup -To $AppDir -Files $f }
                catch {
                    # A file that is in use can't be written now, but it couldn't be replaced before either.
                    $now = (Get-FileHash -LiteralPath (Join-Path $AppDir $f) -ErrorAction SilentlyContinue).Hash
                    if (-not $now -or $now -ne (Get-FileHash -LiteralPath (Join-Path $backup $f) -ErrorAction SilentlyContinue).Hash) { $f }
                }
            })
        foreach ($f in @($files) + 'version.txt') {
            $added = Join-Path $AppDir $f
            if ($had -notcontains $f -and (Test-Path -LiteralPath $added -PathType Leaf)) { Remove-Item -LiteralPath $added -Force -ErrorAction SilentlyContinue }
        }
        Remove-Item -LiteralPath $stage -Recurse -Force -ErrorAction SilentlyContinue
        if ($lost) { Write-Log "Update failed ($err) and these old files couldn't be put back: $($lost -join ', '). They are in $backup." 'Error'; return $false }
        Write-Log "Update failed, kept this version: $err" 'Warn'
        Remove-Item -LiteralPath $backup -Recurse -Force -ErrorAction SilentlyContinue
        return $false
    }
    Remove-Item -LiteralPath $stage -Recurse -Force -ErrorAction SilentlyContinue
    if ($installed) { Remove-Item -LiteralPath $backup -Recurse -Force -ErrorAction SilentlyContinue }
    else {
        Write-Log "The replaced files are kept in $backup"
        # This one and the four newest others (by name, so it would go first after the clock was set back).
        Get-ChildItem -LiteralPath $kept -Directory | Where-Object { $_.Name -ne (Split-Path $backup -Leaf) } | Sort-Object Name -Descending |
            Select-Object -Skip 4 | Remove-Item -Recurse -Force -ErrorAction SilentlyContinue
    }
    Write-Log "Updated to $($Release.tag_name)." 'Ok'
    return $true
}
