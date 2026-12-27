# The self-update: a copy in any folder and an installed one, and everything that can go wrong on the way. GitHub's answer and the
# download are made up, all copies are in this test's own folder.
. "$PSScriptRoot\lib\TestHelpers.ps1" -Name 'update'
. "$PSScriptRoot\lib\FakeRelease.ps1"
$W = $script:Tmp
$kept = "$W\work\Update"   # where replaced files are kept
$cfg = [pscustomobject]@{ Repo = 'x/y'; Asset = 'FoxOS-PostInstall.zip'; Enabled = $true }
$more = @{ 'lib\New.ps1' = '# new'; 'data\sub\new file.txt' = 'x' }
New-ReleaseZip "$W\now.zip" '1.3.1'
New-ReleaseZip "$W\v9.zip" '1.3.1' { param($f, $t) if ($f -eq 'lib\Tasks.ps1') { "$t# nine`r`n" } else { $t } } $more
New-ReleaseZip "$W\v10.zip" '1.3.1' { param($f, $t) if ($f -eq 'lib\Tasks.ps1') { "$t# ten`r`n" } else { $t } } $more
foreach ($z in 'now', 'v9', 'v10') { [IO.Compression.ZipFile]::ExtractToDirectory("$W\$z.zip", "$W\x$z") }
$rel9 = Get-Tree "$W\xv9\PostInstall"; $rel10 = Get-Tree "$W\xv10\PostInstall"

# The lock against two updates at once under another name: other tests, or the app itself, may be updating right now.
$script:Lock = "Local\FoxOS-test-$PID"
function New-Object {
    param([string]$TypeName, $ArgumentList, $ComObject)
    if ($ComObject) { return (Microsoft.PowerShell.Utility\New-Object -ComObject $ComObject) }
    if ($TypeName -eq 'Threading.Mutex') { $ArgumentList = $false, $script:Lock }
    return , (Microsoft.PowerShell.Utility\New-Object -TypeName $TypeName -ArgumentList $ArgumentList)   # the comma keeps an empty list a list
}
$script:Tag = 'v9.9.9'; $script:Zip = "$W\v9.zip"; $script:Digest = ''; $script:Downloads = 0
function Get-WebJson {
    param($Url, $Headers, $TimeoutSec)
    $digest = if ($script:Digest) { $script:Digest } else { 'sha256:' + (Get-FileHash -LiteralPath $script:Zip).Hash.ToLower() }
    if ($digest -eq 'none') { $digest = $null }
    return [pscustomobject]@{ tag_name = $script:Tag; assets = @([pscustomobject]@{ name = 'other.txt'; browser_download_url = 'x' }, [pscustomobject]@{ name = $cfg.Asset; digest = $digest; browser_download_url = 'https://example.com/x.zip' }) }
}
function Save-WebFile { param($Url, $Destination, $Headers) $script:Downloads++; Copy-Item -LiteralPath $script:Zip -Destination $Destination; return $Destination }
# A copy as a customer has it: some folder, app list changed by hand, other files next to the app's.
function New-Copy {
    param([string]$Dir, [string]$Version = '1.3.1')
    [void][IO.Directory]::CreateDirectory("$Dir\holiday")
    Get-ChildItem -LiteralPath "$W\xnow\PostInstall" -Force | ForEach-Object { Copy-Item -LiteralPath $_.FullName -Destination $Dir -Recurse -Force }
    Set-Content -LiteralPath "$Dir\version.txt" -Value $Version -Encoding ASCII
    Add-Content -LiteralPath "$Dir\config\apps.json" -Value ' ' -Encoding ASCII
    Set-Content -LiteralPath "$Dir\my notes.txt", "$Dir\config\mine.json", "$Dir\holiday\photo.jpg" -Value 'mine'
}
# A start of the copy in -Dir, as far as the update goes, with a log of its own and the error setting the app uses.
$script:LogNumber = 0
function Start-Copy {
    param([string]$Dir)
    $ErrorActionPreference = 'Continue'
    $script:LogNumber++; $script:LogFile = "$W\work\Logs\$($script:LogNumber).log"; Set-Content -LiteralPath $script:LogFile -Value ''
    $script:RunningVersion = Get-AppVersion -AppDir $Dir
    return (Update-PostInstallApp -AppDir $Dir -Config $cfg 6>$null)
}
function Get-Log { return (Get-Content -LiteralPath $script:LogFile -Raw) }
function Get-Version { param([string]$Dir) return (Get-Content -LiteralPath "$Dir\version.txt" -Raw).Trim() }
function Get-Kept { return (Get-ChildItem -LiteralPath $kept -Directory | Sort-Object Name | Select-Object -Last 1).FullName }
function Clear-Kept { Remove-Item -LiteralPath $kept -Recurse -Force -ErrorAction SilentlyContinue }

# ---------------- a copy in a folder with an unusual name
$app = "$W\Desk & top (1)\it's PostInstall"; New-Copy $app; $before = Get-Tree $app
$r = Start-Copy $app; $now = Get-Tree $app; $old = Get-Tree (Get-Kept)
Ok 'folder: answers exactly $true' ($r -is [bool] -and $r)
Is 'folder: the new version' (Get-Version $app) '9.9.9'
Is 'folder: every file of the release' (Get-TreeDifference $rel9 $now 'version.txt') ''
Ok 'folder: other files are untouched, nothing else is added' ($now['my notes.txt'] -eq $before['my notes.txt'] -and $now['config\mine.json'] -eq $before['config\mine.json'] -and $now['holiday\photo.jpg'] -eq $before['holiday\photo.jpg'] -and $now.Count -eq $rel9.Count + 3)
Ok 'folder: nothing appears next to it' (@(Get-ChildItem -LiteralPath (Split-Path $app) -Force).Count -eq 1)
Ok 'folder: the changed app list is kept, and only replaced files are' ($old['config\apps.json'] -eq $before['config\apps.json'] -and $old.Count -eq $before.Count - 3 -and @(Get-ChildItem -LiteralPath $kept -Force).Count -eq 1)
$n = $script:Downloads
Ok 'second start: up to date, no download' (-not (Start-Copy $app) -and $script:Downloads -eq $n -and (Get-Log) -match 'Up to date')
$script:Tag = 'v10.0.0'; $script:Zip = "$W\v10.zip"
Ok 'the next release updates again' ((Start-Copy $app) -and (Get-Version $app) -eq '10.0.0' -and (Get-Tree $app)['lib\Tasks.ps1'] -eq $rel10['lib\Tasks.ps1'] -and (Get-Tree (Get-Kept))['lib\Tasks.ps1'] -eq $rel9['lib\Tasks.ps1'])
$script:Tag = 'v9.9.9'; $script:Zip = "$W\v9.zip"
Ok 'an older release is never installed' (-not (Start-Copy $app) -and (Get-Version $app) -eq '10.0.0')

# ---------------- an installed copy
Clear-Kept
$programs = $env:ProgramFiles, $env:ProgramW6432
$env:ProgramFiles = "$W\PF"; $env:ProgramW6432 = "$W\PF"
$app = "$W\PF\FoxOS Post-Install"; New-Copy $app
Ok 'installed: recognised' ((Test-InstalledCopy -AppDir $app) -and -not (Test-InstalledCopy -AppDir "$W\PFx\FoxOS Post-Install") -and -not (Test-InstalledCopy -AppDir "$W\PF"))
$r = Start-Copy $app
Ok 'installed: updated, nothing left next to it or in the work folder' ($r -and (Get-Version $app) -eq '9.9.9' -and -not (Get-TreeDifference $rel9 (Get-Tree $app) 'version.txt') -and @(Get-ChildItem -LiteralPath "$W\PF" -Force).Count -eq 1 -and -not (Test-Path -LiteralPath $kept))
[void][IO.Directory]::CreateDirectory("$W\PF\.git"); [void][IO.Directory]::CreateDirectory("$W\PF\PostInstall"); Set-Content -LiteralPath "$W\PF\PostInstall\PostInstall.ps1" -Value ''
Ok 'installed: updates whatever is above it' (Test-UpdatableInstall -AppDir $app)
$env:ProgramFiles, $env:ProgramW6432 = $programs

# ---------------- copies that are being worked on
if (Test-Path -LiteralPath "$script:Repo\.git") { Ok 'this repository never updates itself' (-not (Test-UpdatableInstall -AppDir $script:AppDir) -and -not (Test-UpdatableInstall -AppDir "$script:AppDir\") -and -not (Test-UpdatableInstall -AppDir "$script:Repo\some\deeper\copy")) }
[void][IO.Directory]::CreateDirectory("$W\tree\PostInstall"); [void][IO.Directory]::CreateDirectory("$W\home\Desktop\PostInstall"); [void][IO.Directory]::CreateDirectory("$W\home\.git")
Set-Content -LiteralPath "$W\tree\.git", "$W\tree\PostInstall\PostInstall.ps1", "$W\home\Desktop\PostInstall\PostInstall.ps1" -Value ''
Ok 'nor does a git worktree (a .git file)' (-not (Test-UpdatableInstall -AppDir "$W\tree\PostInstall"))
Ok 'a Desktop in a git repository of something else does' (Test-UpdatableInstall -AppDir "$W\home\Desktop\PostInstall")
Ok 'so does a drive or a share as folder' ((Test-UpdatableInstall -AppDir 'C:\') -and (Test-UpdatableInstall -AppDir '\\localhost\nothing\here'))

# ---------------- a folder that can't be written, a file in use, a file that can't be put back
Clear-Kept
$app = "$W\readonly\PostInstall"; New-Copy $app; $before = Get-Tree $app
& icacls.exe $app /deny '*S-1-1-0:(OI)(CI)(WD,AD,DE,DC,WA,WEA)' /Q | Out-Null
$r = Start-Copy $app
Ok 'write-protected: runs this version, unchanged, nothing left' ($r -is [bool] -and -not $r -and (Get-Log) -match 'Update failed, running this version' -and (Test-SameTree $before (Get-Tree $app)) -and @(Get-ChildItem -LiteralPath $kept -Force).Count -eq 0)
& icacls.exe $app /reset /T /Q | Out-Null
foreach ($f in 'lib\Tasks.ps1', 'version.txt', 'FoxOS.ico') {
    $app = "$W\use $(Split-Path $f -Leaf)\PostInstall"; New-Copy $app; $before = Get-Tree $app
    $h = [IO.File]::Open("$app\$f", 'Open', 'Read', 'Read')
    $r = Start-Copy $app; $same = Test-SameTree $before (Get-Tree $app)
    $h.Close()
    Ok "$f in use: runs this version, folder as before, says why" ($r -is [bool] -and -not $r -and $same -and @(Get-ChildItem -LiteralPath $kept -Force).Count -eq 0 -and (Get-Log) -match 'Update failed, (kept|running) this version: ')
    Ok "$f free again: the next start updates" ((Start-Copy $app) -and (Get-Version $app) -eq '9.9.9')
    Clear-Kept
}
$app = "$W\lost\PostInstall"; New-Copy $app; $before = Get-Tree $app
function Copy-Item {
    param([string]$LiteralPath, [string]$Destination, [switch]$Force, [switch]$Recurse)
    if ($Destination -eq "$app\lib\Setup.ps1") { [IO.File]::WriteAllText($Destination, 'half'); throw 'disk error' }
    Microsoft.PowerShell.Management\Copy-Item -LiteralPath $LiteralPath -Destination $Destination -Force:$Force -Recurse:$Recurse -ErrorAction Stop
}
$r = Start-Copy $app
Remove-Item function:Copy-Item
Ok 'a file that cannot be put back: says which one and where the old one is' (-not $r -and (Get-Log) -match "couldn't be put back: lib\\Setup.ps1\. They are in .*\\Update\\\d{8}_\d{6}_\d{3}_1\.3\.1\.")
Is '... only that one differs' (Get-TreeDifference $before (Get-Tree $app)) 'lib\Setup.ps1'
Ok '... and the old one is kept' ((Get-Tree (Get-Kept))['lib\Setup.ps1'] -eq $before['lib\Setup.ps1'] -and -not (Test-Path -LiteralPath "$kept\new"))

# ---------------- closed in the middle: until the last file is there, version.txt must not name a version
$app = "$W\marker\PostInstall"; New-Copy $app; $script:Seen = New-Object Collections.Generic.List[string]
function Copy-Item {
    param([string]$LiteralPath, [string]$Destination, [switch]$Force, [switch]$Recurse)
    if ($Destination.StartsWith("$app\")) { $script:Seen.Add((Get-Content -LiteralPath "$app\version.txt" -Raw).Trim()) }
    Microsoft.PowerShell.Management\Copy-Item -LiteralPath $LiteralPath -Destination $Destination -Force:$Force -Recurse:$Recurse -ErrorAction Stop
}
$r = Start-Copy $app
Remove-Item function:Copy-Item
Ok "version.txt says 'updating' while the $($script:Seen.Count) files are copied" ($r -and $script:Seen.Count -eq $rel9.Count - 1 -and -not @($script:Seen | Where-Object { $_ -ne 'updating' }))
Clear-Kept

# ---------------- two windows at once
$app = "$W\two\PostInstall"; New-Copy $app; $n = $script:Downloads
$hold = '-NoProfile -Command "$m = New-Object Threading.Mutex($false, ''{lock}''); [void]$m.WaitOne(); Set-Content ''{0}\ready'' 1; Start-Sleep {1}; {2}"'
$other = Start-Process powershell.exe -PassThru -WindowStyle Hidden -ArgumentList ($hold.Replace('{lock}', $script:Lock).Replace('{0}', $W).Replace('{1}', '4').Replace('{2}', "Set-Content -LiteralPath '$app\version.txt' 9.9.9; `$m.ReleaseMutex()"))
while (-not (Test-Path -LiteralPath "$W\ready")) { Start-Sleep -Milliseconds 100 }
$r = Start-Copy $app
Ok 'two windows: the second waits for the first and starts the new version, without a download' ($r -is [bool] -and $r -and $script:Downloads -eq $n -and (Get-Log) -match 'waiting for it' -and (Get-Log) -match 'Another window has updated')
$other.WaitForExit()
$app = "$W\two2\PostInstall"; New-Copy $app 'updating'; Remove-Item -LiteralPath "$W\ready"
$other = Start-Process powershell.exe -PassThru -WindowStyle Hidden -ArgumentList ($hold.Replace('{lock}', $script:Lock).Replace('{0}', $W).Replace('{1}', '60').Replace('{2}', ''))
while (-not (Test-Path -LiteralPath "$W\ready")) { Start-Sleep -Milliseconds 100 }
$null = Start-Job { param($id) Start-Sleep 2; Stop-Process -Id $id -Force } -ArgumentList $other.Id
Ok 'the other window is closed half-way: this one updates' ((Start-Copy $app) -and (Get-Version $app) -eq '9.9.9' -and -not (Get-TreeDifference $rel9 (Get-Tree $app) 'version.txt'))

# ---------------- downloads and releases that are not all right
$app = "$W\misc\PostInstall"; New-Copy $app; $before = Get-Tree $app; $n = $script:Downloads
$script:IsDryRun = $true; $r = Start-Copy $app; $script:IsDryRun = $false
Ok 'dry run: only says it' (-not $r -and $script:Downloads -eq $n -and (Get-Log) -match 'would update FoxOS Post-Install 1\.3\.1 -> v9\.9\.9')
$script:Digest = 'sha256:' + '0' * 64; $r = Start-Copy $app
Ok 'damaged download: refused' (-not $r -and (Get-Log) -match "doesn't match the release's SHA-256")
$n = $script:Downloads
foreach ($d in 'none', 'sha256:', "sha256:$('0' * 63)", "sha512:$('0' * 128)", ('0' * 64)) {
    $script:Digest = $d; $r = Start-Copy $app
    Ok "GitHub gives '$d' instead of a SHA-256: not even downloaded, runs this version" (-not $r -and $script:Downloads -eq $n -and (Get-Log) -match "GitHub gives no SHA-256 for the new version, so the download can't be checked")
}
$script:Digest = ''
# The API refuses: the release's page names the SHA-256 too.
$api = ${function:Get-WebJson}
function Get-WebJson { param($Url, $Headers, $TimeoutSec) throw '(403) rate limit exceeded' }
function Get-RedirectTarget { param($Url) return "https://github.com/x/y/releases/tag/$script:Tag" }
function Get-WebText { param($Url, $Headers, $TimeoutSec) return "<ul><li class=""Box-row""><a href=""/x/y/releases/download/$script:Tag/$($cfg.Asset)"">$($cfg.Asset)</a> $script:OnPage</li></ul>" }
$script:OnPage = ''; $r = Start-Copy $app; Ok 'the page names none: refused' (-not $r -and (Get-Log) -match 'GitHub gives no SHA-256')
$script:OnPage = 'sha256:' + '1' * 64; $r = Start-Copy $app; Ok 'the page names another one: refused' (-not $r -and (Get-Log) -match "doesn't match the release's SHA-256")
Ok '... all of this has changed nothing' (Test-SameTree $before (Get-Tree $app))
$script:OnPage = 'sha256:' + (Get-FileHash -LiteralPath $script:Zip).Hash.ToLower(); $second = "$W\page\PostInstall"; New-Copy $second
Ok 'the page names the right one: updated' ((Start-Copy $second) -and (Get-Version $second) -eq '9.9.9'); Clear-Kept
Set-Item function:Get-WebJson $api
$z = [IO.Compression.ZipFile]::Open("$W\wrong.zip", 'Create'); [void]$z.CreateEntry('something/else.txt'); $z.Dispose()
$script:Zip = "$W\wrong.zip"; $r = Start-Copy $app; $script:Zip = "$W\v9.zip"
Ok 'a zip without the app: refused' (-not $r -and (Get-Log) -match 'has no PostInstall')
function Get-LatestRelease { param($Config) throw 'no answer' }
$r = Start-Copy $app
. "$script:AppDir\lib\Setup.ps1"
Ok 'GitHub does not answer: runs this version' ($r -is [bool] -and -not $r -and (Get-Log) -match "Couldn't check for a newer version: no answer")
Ok '... and nothing was changed by any of these' ((Test-SameTree $before (Get-Tree $app)) -and -not (Test-Path -LiteralPath "$kept\new"))
$broken = @(
    @('Setup.ps1 without its last bracket', { param($f, $t) if ($f -eq 'lib\Setup.ps1') { $t.TrimEnd().TrimEnd('}') } else { $t } }, @{}, 'Setup\.ps1 in the new version has an error in line \d+'),
    @('settings.json with a comma missing', { param($f, $t) if ($f -eq 'config\settings.json') { ([regex]'"Theme": "Dark",').Replace($t, '"Theme": "Dark"', 1) } else { $t } }, @{}, 'settings\.json in the new version is not valid JSON'),
    @('empty app list', { param($f, $t) if ($f -eq 'config\apps.json') { '' } else { $t } }, @{}, 'apps\.json in the new version is not valid JSON: it is empty'),
    @('blank file', $null, @{ 'config\extra.json' = "  `r`n " }, 'extra\.json in the new version is not valid JSON'),
    @('cut-off file', $null, @{ 'config\extra.json' = '{ "a": ' }, 'extra\.json in the new version is not valid JSON'))
foreach ($b in $broken) {
    New-ReleaseZip "$W\broken.zip" '1.3.1' $b[1] $b[2]; $script:Zip = "$W\broken.zip"
    $r = Start-Copy $app; $script:Zip = "$W\v9.zip"
    Ok "broken release, $($b[0]): refused, folder unchanged" ($r -is [bool] -and -not $r -and (Get-Log) -match $b[3] -and (Test-SameTree $before (Get-Tree $app)))
}
foreach ($text in '[]', '{}', '0', 'null') {
    New-ReleaseZip "$W\odd.zip" '1.3.1' $null @{ 'config\extra.json' = $text }; $script:Zip = "$W\odd.zip"; Set-Content -LiteralPath "$app\version.txt" -Value '1.3.1' -Encoding ASCII
    Ok "a config file that holds just $text is fine" (Start-Copy $app); $script:Zip = "$W\v9.zip"
}

# ---------------- the customer's own files in the way, and what is kept
Clear-Kept
$app = "$W\clash\PostInstall"; New-Copy $app; [void][IO.Directory]::CreateDirectory("$app\lib\New.ps1"); Set-Content -LiteralPath "$app\lib\New.ps1\precious.txt" -Value 'mine'; $before = Get-Tree $app
Ok 'a folder where the release has a file: untouched' (-not (Start-Copy $app) -and (Test-SameTree $before (Get-Tree $app)) -and (Get-Log) -match 'that is a folder here')
$app = "$W\clash2\PostInstall"; New-Copy $app; Set-Content -LiteralPath "$app\data" -Value 'a file'; $before = Get-Tree $app
Ok 'a file where the release has a folder: untouched' (-not (Start-Copy $app) -and (Test-SameTree $before (Get-Tree $app)))
function Find-Kept { param([string]$Text) return @(Get-ChildItem -LiteralPath $kept -Recurse -Filter apps.json | Where-Object { (Get-Content -LiteralPath $_.FullName -Raw) -match $Text }).Count }
foreach ($c in 'A', 'B') { $app = "$W\copy$c\PostInstall"; New-Copy $app; Add-Content -LiteralPath "$app\config\apps.json" -Value "MINE-$c" -Encoding ASCII; [void](Start-Copy $app) }
Ok 'two copies: both changed app lists are kept' ((Find-Kept 'MINE-A') -eq 1 -and (Find-Kept 'MINE-B') -eq 1)
Set-Content -LiteralPath "$app\version.txt" -Value 'updating'
Ok 'repairing a cut-off update does not lose one' ((Start-Copy $app) -and (Find-Kept 'MINE-B') -eq 1)
Ok 'a kept version never updates itself, but can still be started' (-not (Test-UpdatableInstall -AppDir (Get-Kept)) -and -not (Test-UpdatableInstall -AppDir "$(Get-Kept)\") -and (Test-UpdatableInstall -AppDir "$W\work\Updates\PostInstall") -and (Test-Path -LiteralPath "$(Get-Kept)\PostInstall.ps1"))
foreach ($i in 1..4) { Set-Content -LiteralPath "$app\version.txt" -Value "1.3.$i"; [void](Start-Copy $app) }
$names = @(Get-ChildItem -LiteralPath $kept | Sort-Object Name | ForEach-Object Name)
Is 'the last five are kept' (@($names | ForEach-Object { ($_ -split '_')[-1] }) -join ' ') '0.0.0 1.3.1 1.3.2 1.3.3 1.3.4'
Clear-Kept; foreach ($i in 1..5) { [void][IO.Directory]::CreateDirectory("$kept\2099010${i}_000000_000_1.0.0") }
$app = "$W\clock\PostInstall"; New-Copy $app; [void](Start-Copy $app); $names = @(Get-ChildItem -LiteralPath $kept | ForEach-Object Name)
Ok 'clock set back: the files of this update are among them' ($names.Count -eq 5 -and @($names -like '*_1.3.1').Count -eq 1)

# ---------------- the app directly on a USB stick
Clear-Kept
$letter = 'Q', 'R', 'V', 'Y' | Where-Object { -not (Test-Path -LiteralPath "${_}:\") } | Select-Object -First 1
New-Copy "$W\stick"; Set-Content -LiteralPath "$W\stick\holiday\film.mkv" -Value 'film'
& subst.exe "${letter}:" "$W\stick"
try {
    $r = Start-Copy "${letter}:\"
    Ok 'a whole drive as folder: updated, other files neither touched nor copied' ($r -and (Get-Version "$W\stick") -eq '9.9.9' -and (Test-Path -LiteralPath "$W\stick\holiday\film.mkv") -and -not (Test-Path -LiteralPath "$(Get-Kept)\holiday"))
} finally { & subst.exe "${letter}:" /D }

Get-Job | Remove-Job -Force
Complete-Tests
