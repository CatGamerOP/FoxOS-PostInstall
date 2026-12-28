# Installs driver packages, checks what every device uses afterwards, and scans again for devices that only show up once their parent
# has a driver. Loaded by Drivers.ps1.
# Windows PowerShell 5.1 compatible. Keep this file ASCII-only.

# ---------------------------------------------------------------- install

function Expand-DriverArchive {
    param([Parameter(Mandatory)][string]$Zip)
    $name = [IO.Path]::GetFileNameWithoutExtension($Zip) -replace '[^\w.\-]', '_'
    $dest = Join-Path $script:WorkRoot "Extract\$name"
    if (Test-Path -LiteralPath $dest) { Remove-Item -LiteralPath $dest -Recurse -Force -ErrorAction SilentlyContinue }
    if ([IO.Path]::GetExtension($Zip) -eq '.cab') {
        # Windows Update catalog drivers come as .cab files.
        New-Item -ItemType Directory -Force -Path $dest | Out-Null
        & "$env:windir\System32\expand.exe" $Zip '-F:*' $dest | Out-Null
        if ($LASTEXITCODE -ne 0) { throw "expand.exe could not unpack $Zip (exit code $LASTEXITCODE)" }
        return $dest
    }
    Expand-ZipFile -Zip $Zip -Destination $dest
    return $dest
}

# .NET is strict about zips (Acer's have a folder with data in it); Windows' own tar.exe isn't.
function Expand-ZipFile {
    param([Parameter(Mandatory)][string]$Zip, [Parameter(Mandatory)][string]$Destination)
    Add-Type -AssemblyName System.IO.Compression.FileSystem
    try { [IO.Compression.ZipFile]::ExtractToDirectory($Zip, $Destination) }
    catch {
        if (Test-Path -LiteralPath $Destination) { Remove-Item -LiteralPath $Destination -Recurse -Force }
        [void][IO.Directory]::CreateDirectory($Destination)
        if ((Invoke-Program -FilePath "$env:windir\System32\tar.exe" -Arguments ('-xf "{0}" -C "{1}"' -f $Zip, $Destination) -Hidden -TimeoutMinutes 5) -ne 0) { throw }
    }
}

# Self-extracting installers (Realtek's Install_PCIE_Win11_*.exe is a 7-Zip archive around Setup.exe and
# the WIN11\64 .inf files) are unpacked without running them: Windows' own tar.exe (bsdtar reads 7z on
# Windows 11), else 7-Zip if installed. Returns the folder when it holds .inf files, otherwise $null.
function Expand-SelfExtractingExe {
    param([Parameter(Mandatory)][string]$Exe, [Parameter(Mandatory)][string]$Destination)
    $tools = New-Object System.Collections.Generic.List[object]
    $tar = Join-Path $env:windir 'System32\tar.exe'
    if (Test-Path -LiteralPath $tar) { $tools.Add(@($tar, ('-xf "{0}" -C "{1}"' -f $Exe, $Destination))) }
    foreach ($z in @("$env:ProgramFiles\7-Zip\7z.exe", "${env:ProgramFiles(x86)}\7-Zip\7z.exe")) {
        if (Test-Path -LiteralPath $z) { $tools.Add(@($z, ('x -y -px "-o{1}" "{0}"' -f $Exe, $Destination))); break }   # (-px: some password, or it waits for one where nobody sees it)
    }
    foreach ($t in $tools) {
        if (Test-Path -LiteralPath $Destination) { Remove-Item -LiteralPath $Destination -Recurse -Force -ErrorAction SilentlyContinue }
        New-Item -ItemType Directory -Force -Path $Destination | Out-Null
        $code = Invoke-Program -FilePath $t[0] -Arguments $t[1] -Hidden -TimeoutMinutes 5
        if ($code -eq 0 -and (Get-ChildItem -LiteralPath $Destination -Recurse -File -Filter *.inf -ErrorAction SilentlyContinue)) {
            Write-Log "Unpacked $([IO.Path]::GetFileName($Exe)) with $([IO.Path]::GetFileName($t[0]))"
            return $Destination
        }
    }
    if (Test-Path -LiteralPath $Destination) { Remove-Item -LiteralPath $Destination -Recurse -Force -ErrorAction SilentlyContinue }
    if (Expand-EggArchive -Path $Exe -Destination $Destination) { Write-Log "Unpacked $([IO.Path]::GetFileName($Exe))"; return $Destination }
    return $null
}

# Samsung packs its monitor drivers with ALZip: an .egg archive at the end of the .exe, which neither tar.exe nor 7-Zip can read. Every file
# in it has a header, whose fields hold its name, and then its data in blocks (Deflate, or as it is). Only the files a monitor's driver
# consists of are taken out. $true when there is an .inf among them.
function Expand-EggArchive {
    param([Parameter(Mandatory)][string]$Path, [Parameter(Mandatory)][string]$Destination)
    $b = [IO.File]::ReadAllBytes($Path)
    $text = [Text.Encoding]::GetEncoding(28591).GetString($b)   # one character for each byte: IndexOf is quick, a loop over the bytes isn't
    $mark = -join [char[]](0xE3, 0x90, 0x85, 0x0A); $found = $false
    for ($at = $text.IndexOf($mark, [StringComparison]::Ordinal); $at -ge 0; $at = $text.IndexOf($mark, $at + 4, [StringComparison]::Ordinal)) {
        try {
            $p = $at + 16; $name = ''   # behind the mark: the number and the length of the file
            while (($field = [BitConverter]::ToUInt32($b, $p)) -ne 0x08E28222) {
                $wide = $b[$p + 4] -band 1; $size = if ($wide) { [long][BitConverter]::ToUInt32($b, $p + 5) } else { [long][BitConverter]::ToUInt16($b, $p + 5) }
                $p += $(if ($wide) { 9 } else { 7 })
                if ($field -eq 0x0A8591AC) { $name = [IO.Path]::GetFileName([Text.Encoding]::UTF8.GetString($b, $p, $size)) }
                $p += $size
            }
            $p += 4
            if ($name -notmatch '\.(inf|cat|icm|icc)$') { continue }
            $out = New-Object IO.MemoryStream
            while ([BitConverter]::ToUInt32($b, $p) -eq 0x02B50C13) {
                $method = $b[$p + 4]; $size = [long][BitConverter]::ToUInt32($b, $p + 10); $raw = Copy-ByteRange $b ($p + 22) $size
                if ($method -notin 0, 1) { throw "packed in a way ($method) that isn't known here" }
                $data = $(if ($method) { Expand-DeflateBytes $raw } else { $raw })
                $out.Write($data, 0, $data.Length); $p += 22 + $size
            }
            [void][IO.Directory]::CreateDirectory($Destination)
            [IO.File]::WriteAllBytes((Join-Path $Destination $name), $out.ToArray()); $found = $found -or $name -like '*.inf'
        } catch { Write-Log "A file in $([IO.Path]::GetFileName($Path)) couldn't be unpacked: $($_.Exception.Message)" 'Warn' }
    }
    return $found
}

# The folders whose .inf files are for this PC: not the Windows PE / WDS copies, not another processor's
# (32-bit, ARM64) when this one's or unmarked ones are there, and only this Windows version's folder when the
# package has one per version (Realtek: WIN11\64, not WIN11\WinPE). Returns full folder paths.
function Select-DriverInfFolders {
    param([Parameter(Mandatory)][string]$Root)
    $infs = @(Get-ChildItem -LiteralPath $Root -Recurse -File -Filter *.inf -ErrorAction SilentlyContinue | Where-Object { $_.Name -ne 'autorun.inf' })
    $rel = { param($f) '\' + $f.DirectoryName.Substring($Root.TrimEnd('\').Length).Trim('\') + '\' }
    $keep = @($infs | Where-Object { (& $rel $_) -notmatch '(?i)\\(WinPE|WDS)[^\\]*\\|\\PE\\' })
    # Processor in the folder names (x86, Win10_32, Win10X86, 32bit / ARM64 / x64, amd64, Win64...), deepest wins.
    $mine = if ("$env:PROCESSOR_ARCHITEW6432$env:PROCESSOR_ARCHITECTURE" -match 'ARM64') { 'arm' } else { '64' }
    $arch = { param($f)
        $t = ''
        foreach ($seg in ((& $rel $f).Trim('\') -split '\\')) {
            if ($seg -match '(?i)arm64|aarch64|(^|[^a-z])arm($|[^a-z])') { $t = 'arm' }
            elseif ($seg -match '(?i)x86|i386|32[ _-]?bit|(^|[^\d])32($|[^\d])') { $t = '32' }
            elseif ($seg -match '(?i)x64|amd64|64[ _-]?bit|(^|[^\d])64($|[^\d])') { $t = '64' }
        }
        $t }
    $ours = @($keep | Where-Object { $a = & $arch $_; -not $a -or $a -eq $mine })
    if ($ours) { $keep = $ours }
    # Folders named for a Windows version (WIN11, Win10_64, Win11X64, Windows 8.1...; not Win32 / Win64), deepest
    # wins: when this version has one, drop the other versions' and keep folders without a version in their name.
    $os = if ([Environment]::OSVersion.Version.Build -ge 22000) { '11' } else { '10' }
    $label = { param($f)
        $m = @([regex]::Matches((& $rel $f), '(?i)\\(?:Win|Windows)[ _-]?(7|8\.1|8|1\d)(?![\d.])'))
        if ($m.Count) { $m[$m.Count - 1].Groups[1].Value } else { '' } }
    if (@($keep | Where-Object { (& $label $_) -eq $os }).Count) {
        $keep = @($keep | Where-Object { $l = & $label $_; -not $l -or $l -eq $os })
    }
    return @($keep | ForEach-Object { $_.DirectoryName } | Select-Object -Unique)
}

# (Windows PowerShell 5.1 ignores -Include together with -LiteralPath, so files are always picked with Where-Object.)
function Find-KnownInstaller {
    param([Parameter(Mandatory)][string]$Folder)
    $exes = @(Get-ChildItem -LiteralPath $Folder -Recurse -File -ErrorAction SilentlyContinue | Where-Object Extension -eq '.exe')
    foreach ($k in $script:KnownInstallers) {
        $hit = $exes | Where-Object { $_.Name -match $k.Pattern } | Sort-Object { $_.FullName.Length } | Select-Object -First 1
        if ($hit) { return [pscustomobject]@{ Path = $hit.FullName; Args = $k.Args; Signer = $k.Signer } }
    }
    return $null
}

# The entry of $script:KnownInstallers for a file, $null when it isn't one of them.
function Get-KnownInstaller {
    param([string]$FileName)
    foreach ($k in $script:KnownInstallers) { if ($FileName -match $k.Pattern) { return $k } }
    return $null
}

# The installer of a package that has none we know: the only one, else the only one that lies highest up, else the Setup.exe there.
# Returns Path and Names: with several that could be meant Path is '', and the customer has to choose. $null: there is none.
function Find-PackageSetup {
    param([Parameter(Mandatory)][string]$Folder)
    $all = @(Get-ChildItem -LiteralPath $Folder -Recurse -File -ErrorAction Stop | Where-Object { $_.Name -match '^(Setup|Install).*\.exe$' -or $_.Extension -eq '.msi' })
    if (-not $all) { return $null }
    $depth = { param($File) $File.FullName.Split('\').Count }
    $top = ($all | ForEach-Object { & $depth $_ } | Measure-Object -Minimum).Minimum
    $best = @($all | Where-Object { (& $depth $_) -eq $top })
    if ($best.Count -gt 1 -and @($best | Where-Object Name -eq 'Setup.exe').Count -eq 1) { $best = @($best | Where-Object Name -eq 'Setup.exe') }
    return [pscustomobject]@{ Path = $(if ($best.Count -eq 1) { $best[0].FullName } else { '' }); Names = @($best | ForEach-Object Name) }
}

# pnputil /add-driver /install for the .inf files of each folder (Select-DriverInfFolders), one result. -Skip: files to leave out.
function Install-InfFolders {
    param([Parameter(Mandatory)][string[]]$Folders, [Parameter(Mandatory)][string]$Name, [string[]]$Skip = @())
    $what = foreach ($f in $Folders) {
        $files = @(Get-ChildItem -LiteralPath $f -File -Filter *.inf -ErrorAction SilentlyContinue | Where-Object Extension -eq '.inf' | ForEach-Object FullName)
        $use = @($files | Where-Object { $Skip -notcontains $_ -and (Split-Path $_ -Leaf) -ne 'autorun.inf' })   # (no driver: with it pnputil says it has failed)
        if ($use.Count -eq $files.Count) { "$f\*.inf" } else { $use }
    }
    $codes = @(foreach ($w in $what) {
            Invoke-Program -FilePath "$env:windir\System32\pnputil.exe" -Arguments ('/add-driver "{0}" /install' -f $w) -Hidden -TimeoutMinutes 15
        })
    # $null = pnputil still running after the timeout.
    $bad = @($codes | Where-Object { $null -eq $_ -or $_ -notin 0, 3010, 259 })
    $why = if (-not $bad.Count) { '' } elseif ($null -eq $bad[0]) { 'pnputil still running after 15 min' } else { "pnputil exit code $($bad[0])" }
    $note = if ($bad.Count -and $bad.Count -lt $codes.Count) { "; $why for $($bad.Count) of $($codes.Count) parts" } else { '' }
    if (-not $codes.Count) { Add-Result -Task $Name -Status Failed -Detail 'nothing in the package is for the device it was picked for' }
    elseif ($bad.Count -eq $codes.Count) { Add-Result -Task $Name -Status Failed -Detail $why }
    elseif ($codes -contains 3010) { $script:RebootNeeded = $true; Add-Result -Task $Name -Status OK -Detail "installed, reboot required$note" }
    elseif ($codes -contains 0) { Add-Result -Task $Name -Status OK -Detail "installed with pnputil$note" }
    else { Add-Result -Task $Name -Status OK -Detail "added to driver store (no device needed an update)$note" }
}

function Complete-InstallerResult {
    param([string]$Name, $Code, [switch]$Interactive, [string]$Url)
    if ($null -eq $Code) { Add-Result -Task $Name -Status Manual -Detail 'its installer is still open - finish it' -Url $Url; return }
    switch ($Code) {
        0       { Add-Result -Task $Name -Status OK -Detail $(if ($Interactive) { 'installer finished' } else { '' }) }
        { $_ -in 3010, 1641 } { $script:RebootNeeded = $true; Add-Result -Task $Name -Status OK -Detail 'reboot required' }
        default { Add-Result -Task $Name -Status Failed -Detail (Get-InstallerErrorText -Code $Code) -Url $Url }
    }
}

function New-InfPlan {
    param([string]$Root, [string[]]$Folders)
    $n = @($Folders | ForEach-Object { Get-ChildItem -LiteralPath $_ -File -Filter *.inf -ErrorAction SilentlyContinue }).Count
    $where = ($Folders | ForEach-Object { $r = $_.Substring($Root.TrimEnd('\').Length).Trim('\'); if ($r) { $r } else { '.' } }) -join ', '
    return [pscustomobject]@{ Kind = 'Inf'; Path = ''; Args = "$n .inf file(s) in $where"; Folder = $Root; Folders = $Folders }
}

# Decides how a downloaded driver package gets installed. Extracts zips and, for network / audio / ... drivers,
# self-extracting installers (with tar.exe or 7-Zip); runs no installer.
# Returns Kind = Exe | Msi | Inf | Interactive | Choose | None, plus Path/Args/Signer (Exe, Msi, Interactive) or Folders (Inf). Choose: there
# are several installers (Args) in Folder, and only the customer can say which one is meant.
function Get-DriverInstallPlan {
    param([Parameter(Mandatory)][string]$File, [string]$Category, [switch]$Silent, [switch]$PreferInf)
    $ext = [IO.Path]::GetExtension($File).ToLowerInvariant()
    switch ($ext) {
        '.exe' {
            $k = Get-KnownInstaller -FileName ([IO.Path]::GetFileName($File))
            if ($k) { return [pscustomobject]@{ Kind = 'Exe'; Path = $File; Args = $(if ($Silent) { $k.Args } else { '' }); Signer = $k.Signer; Folder = '' } }
            # Network, audio... drivers: the .inf files inside a self-extracting installer, without its setup program.
            if ($script:PreferInfCategories -contains $Category) {
                $name = [IO.Path]::GetFileNameWithoutExtension($File) -replace '[^\w.\-]', '_'
                $dir = Expand-SelfExtractingExe -Exe $File -Destination (Join-Path $script:WorkRoot "Extract\$name")
                if ($dir) {
                    $folders = @(Select-DriverInfFolders -Root $dir)
                    if ($folders) { return (New-InfPlan -Root $dir -Folders $folders) }
                }
            }
            return [pscustomobject]@{ Kind = 'Interactive'; Path = $File; Args = ''; Folder = '' }
        }
        '.msi' { return [pscustomobject]@{ Kind = 'Msi'; Path = $File; Args = $(if ($Silent) { '/qn /norestart' } else { '/norestart' }); Folder = '' } }
        '.zip' { }
        '.cab' { }
        { $_ -in '.7z', '.rar' } {
            $dir = Expand-SelfExtractingExe -Exe $File -Destination (Join-Path $script:WorkRoot "Extract\$([IO.Path]::GetFileNameWithoutExtension($File) -replace '[^\w.\-]', '_')")
            $folders = @(if ($dir) { Select-DriverInfFolders -Root $dir })
            if ($folders) { return (New-InfPlan -Root $dir -Folders $folders) }
            return [pscustomobject]@{ Kind = 'None'; Path = $File; Args = "couldn't take a driver out of $([IO.Path]::GetFileName($File))"; Folder = '' }
        }
        default { return [pscustomobject]@{ Kind = 'None'; Path = $File; Args = "don't know how to install $ext files"; Folder = '' } }
    }

    $dir = Expand-DriverArchive -Zip $File
    $known = Find-KnownInstaller -Folder $dir
    $folders = @(Select-DriverInfFolders -Root $dir)
    # A zip with only a self-extracting installer inside (Realtek's network drivers) or, for a monitor, another archive (ASUS): unpack that too.
    if (-not $folders -and -not $known -and $script:PreferInfCategories -contains $Category) {
        $inner = @(Get-ChildItem -LiteralPath $dir -Recurse -File -ErrorAction SilentlyContinue | Where-Object { $_.Extension -eq '.exe' -or ($Category -eq 'Monitor' -and $_.Extension -in '.zip', '.7z', '.rar') } | Sort-Object Length -Descending | Select-Object -First 3)
        foreach ($e in $inner) {
            $to = Join-Path $e.DirectoryName ($e.BaseName + '_unpacked')
            $sub = if ($e.Extension -eq '.zip') { try { Expand-ZipFile -Zip $e.FullName -Destination $to; $to } catch { Write-Log "$($e.Name) in the package couldn't be unpacked: $($_.Exception.Message)" 'Warn' } } else { Expand-SelfExtractingExe -Exe $e.FullName -Destination $to }
            if ($sub) { $folders = @(Select-DriverInfFolders -Root $sub); if ($folders) { $dir = $sub; break } }
        }
    }

    if ($folders -and ($PreferInf -or $script:PreferInfCategories -contains $Category -or -not $known)) {
        return (New-InfPlan -Root $dir -Folders $folders)
    }
    if ($known) {
        return [pscustomobject]@{ Kind = 'Exe'; Path = $known.Path; Args = $(if ($Silent) { $known.Args } else { '' }); Signer = $known.Signer; Folder = $dir }
    }
    $setup = Find-PackageSetup -Folder $dir
    if (-not $setup) { return [pscustomobject]@{ Kind = 'None'; Path = ''; Args = "no installer or .inf found in $dir"; Folder = $dir } }
    if (-not $setup.Path) { return [pscustomobject]@{ Kind = 'Choose'; Path = ''; Args = ($setup.Names -join ', '); Folder = $dir } }
    if ($setup.Path -like '*.msi') { return [pscustomobject]@{ Kind = 'Msi'; Path = $setup.Path; Args = '/norestart'; Folder = $dir } }
    return [pscustomobject]@{ Kind = 'Interactive'; Path = $setup.Path; Args = ''; Folder = $dir }
}

# Driver version a device uses right now ('' if it has none; Windows' placeholder for software components counts as none).
function Get-DeviceDriverVersion {
    param([string]$PnpId)
    $drv = Get-DeviceDriver $PnpId
    if (-not $drv -or $drv.InfName -eq $script:PlaceholderInf) { return '' }
    return $drv.DriverVersion
}

# Does at least one device the driver was offered for still need it? A package installed a moment ago (the chipset
# software, say) can have brought the same or a newer one. One that reports an error with it isn't done.
function Test-DriverStillNeeded {
    param([Parameter(Mandatory)]$Item)
    if (-not @($Item.Targets).Count) { return $true }
    foreach ($t in @($Item.Targets)) {
        $now = Get-DeviceDriverVersion $t.PnpId
        if (-not $now -or $now -eq $t.Version -or (Get-DeviceProblem $t.PnpId) -notin $null, 0, 14) { return $true }
        $dev = [pscustomobject]@{ PnpId = $t.PnpId; Category = $(if ($t.Category) { $t.Category } else { $Item.Category }); DriverVersion = $now; DriverDate = $null }
        if (Test-NewerDriver -Version $(if ($t.Wanted) { $t.Wanted } else { $Item.Version }) -Device $dev) { return $true }
    }
    return $false
}

# Windows' error code of a device (0 = it works, 14 = after a restart), $null when it isn't there or can't be asked.
function Get-DeviceProblem {
    param([string]$PnpId)
    $d = Get-CimInstance Win32_PnPEntity -Filter ("PNPDeviceID='{0}'" -f ($PnpId -replace '\\', '\\' -replace "'", "\'")) -Property ConfigManagerErrorCode -ErrorAction SilentlyContinue | Select-Object -First 1
    return $(if ($d) { [int]$d.ConfigManagerErrorCode } else { $null })
}

# What has become of one device a driver was installed for. Kind: 'done' (it uses the package's driver and works), 'kept' (the package has
# nothing newer for it) or 'left': Text says what is wrong, Why the reason, Reason which steps help (Get-DriverSteps). Restart: Windows
# says that the device works after one. On the target, from Install-DriverItem: Held and HeldIn (its file was left out because of these
# devices, the folder of that file), Unlisted (none of the files is for it), Same (none of them is newer than what it has).
function Get-TargetOutcome {
    param([Parameter(Mandatory)]$Target, [string]$PackageVersion)
    $row = [pscustomobject]@{ Name = $Target.Name; PnpId = $Target.PnpId; Kind = 'left'; Text = ''; Why = ''; Reason = 'unused'; Now = ''; Wanted = ''; Changed = $false; Folder = "$($Target.HeldIn)"; Restart = $false }
    $now = [string](Get-DeviceDriverVersion $Target.PnpId)
    if ($Target.Held) {   # (another file of the package can have brought it something in between)
        $row.Text = $(if ($now -and $now -ne [string]$Target.Version) { "$($Target.Name) has $now now, its newer one was left out" } else { "$($Target.Name) was left out" })
        $row.Why = "its file would also change $(@($Target.Held) -join ', ')"; $row.Reason = 'held'; $row.Changed = $now -ne [string]$Target.Version; return $row
    }
    $code = Get-DeviceProblem $Target.PnpId
    $had = [string]$Target.Version
    $was = if ($had) { $had } else { 'no driver' }
    $sure = [bool]$Target.Wanted   # else only the number of the package is known, and its drivers can have others
    $wanted = if ($sure) { [string]$Target.Wanted } else { $PackageVersion }
    $row.Now = $now; $row.Wanted = $wanted; $row.Restart = $code -eq 14; $row.Changed = $now -ne $had
    if ($Target.Unlisted -and -not $row.Changed) { $row.Reason = 'unlisted' }
    if (-not $now) { $row.Text = "$($Target.Name) still has no driver"; $row.Why = $(if ($Target.Unlisted) { "the package isn't made for it after all" } else { "Windows didn't install it" }); return $row }

    # (Windows writes 1126.031.20.0603 as 1126.31.20.603.)
    $right = $wanted -and (Compare-DriverVersion $now $wanted) -eq 0
    # A newer one than the package has is fine too: Test-DriverStillNeeded doesn't even start the installation then.
    $newer = $sure -and -not $right -and (Test-NewerDriver -Version $now -Device ([pscustomobject]@{ PnpId = $Target.PnpId; Category = $Target.Category; DriverVersion = $wanted; DriverDate = $null }))
    # A package can hold several for a device, and Windows picks. Only a change to one of them counts: that it had an older one of them
    # before says nothing.
    $other = @($Target.Versions | Where-Object { $_ -and (Compare-DriverVersion $now $_) -eq 0 }).Count -gt 0
    if ($code -and $code -ne 14) {
        if ($row.Changed -or $right) { $row.Reason = 'broken' }
        if ($row.Changed) { $row.Text = "$($Target.Name) has $now now but doesn't work (code $code)"; $row.Why = 'the driver may be the wrong one for it' }
        else { $row.Text = "$($Target.Name) still has $now"; $row.Why = "it doesn't work with it (code $code)" }
    } elseif (-not $row.Changed) {
        # Fine when the package holds nothing newer (the number of Windows' own driver says nothing about that); else the change that was
        # asked for did not happen.
        if ($right -or $Target.Same -or ($Target.State -eq 'Vendor' -and $wanted -and (Test-SameDriverLine $wanted $now) -and (Compare-DriverVersion $wanted $now) -le 0)) { $row.Kind = 'kept' }
        elseif ($Target.State -eq 'Vendor' -and -not $sure) { $row.Kind = 'kept'; $row.Text = "the installer is done, $($Target.Name) keeps $now ($wanted is the number of the package, its driver can have another)" }
        else { $row.Text = "$($Target.Name) still has $now"; $row.Why = $(if ($Target.Unlisted) { "the package isn't made for it after all" } elseif ($Target.State -eq 'Vendor') { 'Windows prefers the installed one' } else { 'Windows kept its driver' }) }
    } elseif ($had -and $Target.State -ne 'Generic' -and (Test-SameDriverLine $now $had) -and (Compare-DriverVersion $now $had) -lt 0) {
        # Never what was asked for, also when the package has that older one for exactly this card.
        $row.Reason = 'back'; $row.Text = "$($Target.Name) went back from $was to $now"; $row.Why = $(if ($right -or $other) { 'the package has that older one for it, and Windows took it' } elseif ($wanted) { "that isn't the $wanted of the package" } else { 'the package may hold an older one' })
    } elseif ($right -or $other -or $newer -or -not $sure) {
        # (Windows' own driver for monitors has the number of Windows: "10.0.26100.1 -> 1.0.0.0" would look like a step back.)
        $color = if ($Target.Category -eq 'Monitor') { Get-MonitorColorText $Target.PnpId } else { '' }
        $row.Kind = 'done'; $row.Text = "$($Target.Name): $(if ($Target.Category -eq 'Monitor' -and $Target.State -eq 'Generic') { "driver $now" } else { "$was -> $now" })$(if ($newer -and -not $other) { " (newer than the $wanted of the package)" })$(if ($color) { ", $color" })"
    } else {
        $row.Reason = 'other'; $row.Text = "$($Target.Name) has $now now, not the $wanted of the package"; $row.Why = 'Windows took another driver for it'
    }
    return $row
}

# What the customer can do about the devices that are left (rows of Get-TargetOutcome), for the checklist: Title and Details.
function Get-DriverSteps {
    param([Parameter(Mandatory)]$Rows, [Parameter(Mandatory)]$Item, [switch]$RebootPending)
    $names = { param($List) @($List | ForEach-Object Name | Select-Object -Unique) -join ', ' }
    $unused = @($Rows | Where-Object Reason -in 'unused', 'other'); $broken = @($Rows | Where-Object Reason -eq 'broken'); $held = @($Rows | Where-Object Reason -eq 'held'); $unlisted = @($Rows | Where-Object Reason -eq 'unlisted'); $back = @($Rows | Where-Object Reason -eq 'back')
    $page = "the support page of your motherboard or PC$(if ($script:DriverSupportUrl) { ": $script:DriverSupportUrl" })"
    # Before the restart that an installer has asked for, nobody knows why a device still has its old driver.
    $text = @(@($Rows | ForEach-Object { if ($RebootPending -and $_.Reason -eq 'unused') { "$($_.Text)." } else { "$($_.Text): $($_.Why)." } }) -join "`n")
    if ($RebootPending -and ($unused -or $broken -or $back)) { $text += 'Restart the PC first, that may be all it takes. Then start FoxOS Post-Install again: a device that still needs its driver is on the Drivers tab.' }
    if ($held) {
        $folders = @($held | ForEach-Object Folder | Select-Object -Unique)
        $text += "The file for $(& $names $held) also fits other devices of this PC, and Windows would change those too. To install it only for $($held[0].Name):`n" +
            "1. Open Device Manager and double-click $($held[0].Name).`n" +
            "2. Driver tab > Update Driver > Browse my computer for drivers.`n" +
            "3. Paste this folder and click Next: $($folders[0])`n" +
            $(if ($folders.Count -gt 1) { "The others the same way: $(@($held | Where-Object Folder -ne $folders[0] | ForEach-Object { "$($_.Name) from $($_.Folder)" }) -join ', ').`n" }) +
            "If the others may change too: start FoxOS Post-Install again, tick this driver and theirs on the Drivers tab, and say yes if it asks."
    }
    if ($broken) {
        $text += "Windows uses the driver for $(& $names $broken), but reports an error. $(if (-not $RebootPending) { 'Restart the PC. ' })If it still doesn't work then, " + $(
            $b = @($broken | Where-Object Changed)
            if ($b) { "open Device Manager, double-click $($b[0].Name) and choose Driver tab > Roll Back Driver: that brings back the driver it had before, if there was one. Or " }) + "take the driver from $page"
    }
    if ($back) { $text += "To bring back the newer driver of $(& $names $back): open Device Manager, double-click $($back[0].Name) and choose Driver tab > Roll Back Driver." }
    if ($unlisted) { $text += "For $(& $names $unlisted) there is nothing in this package. If it needs a driver, take it from $page" }
    if ($unused) {
        $l = $unused[0]
        $text += $(if ($RebootPending) { "If $(& $names $unused) still has the old one after the restart:`n" } else { "Windows has the driver$(if ($l.Wanted) { " ($($l.Wanted))" }) but doesn't use it for $(& $names $unused). To look at it yourself:`n" }) +
            "1. Open Device Manager and double-click $($l.Name).`n" +
            "2. Driver tab > Update Driver > Browse my computer for drivers > Let me pick from a list of available drivers.`n" +
            "3. Leave 'Show compatible hardware' ticked, pick the $($l.Wanted) entry and click Next.`n" +
            "If it isn't in that list, it isn't made for this device: take the driver from $page"
    }
    $title = if ($RebootPending -and ($unused -or $broken -or $back)) { "Restart the PC, then check $(& $names @($unused + $broken + $back))" }
        elseif ($unused) { "Pick the driver by hand: $($Item.Title)" }
        elseif ($back) { "Bring back the newer driver of $(& $names $back)" }
        elseif ($broken) { "Look after $(& $names $broken): it reports an error with its driver" }
        elseif ($held) { "Install $($Item.Title) only for $(& $names $held)" }
        else { "Look for a driver for $(& $names $unlisted)" }
    return [pscustomobject]@{ Title = $title; Details = $text -join "`n`n" }
}

# After an installer reported success: did every device the driver was offered for get it, and does it work? Windows keeps the
# current driver when it ranks it higher (made for the exact card, or newer). Returns @{ Status; Detail; Title; Manual; Left } for the
# result: OK (every device has the package's driver and works, some perhaps after a restart), Skipped (nothing newer in the
# package), Manual (some have it, or it takes a restart to know) or Failed (none). Left: the devices that aren't done, one by one: a
# restart that another device needs doesn't settle them. Title and Manual: the step for the checklist.
# -RebootPending: the installer asked for a restart. -NotRun: there was nothing to install, so there is nothing to wait for either.
function Get-DriverInstallCheck {
    param([Parameter(Mandatory)]$Item, [switch]$RebootPending, [switch]$NotRun)
    # A device can take a moment to start with its new driver.
    for ($try = 1; $try -le 4; $try++) {
        if (-not $NotRun) { Start-Sleep -Seconds 2 }
        $rows = @(foreach ($t in @($Item.Targets)) { Get-TargetOutcome -Target $t -PackageVersion $Item.Version })
        if ($NotRun -or -not @($rows | Where-Object { $_.Kind -eq 'left' -and $_.Reason -notin 'held', 'unlisted' }).Count) { break }
    }
    if (@($rows | Where-Object Restart).Count) { $RebootPending = $true; $script:RebootNeeded = $true }
    $done = @($rows | Where-Object Kind -eq 'done'); $kept = @($rows | Where-Object Kind -eq 'kept'); $left = @($rows | Where-Object Kind -eq 'left')
    $more = { param($List) if ($List.Count -gt 1) { " (+$($List.Count - 1) more)" } else { '' } }
    $names = { param($List) @($List | ForEach-Object Name | Select-Object -Unique) -join ', ' }
    if (-not $left) {
        if (-not $done) { return @{ Status = 'Skipped'; Detail = $(if ($kept[0].Text) { $kept[0].Text } else { "nothing newer in the package - $($kept[0].Name) keeps $($kept[0].Now)$(& $more $kept)" }); Left = @() } }
        return @{ Status = 'OK'; Detail = "$($done[0].Text)$(& $more $done)$(if ($kept) { "; unchanged: $(& $names $kept)" })$(if ($RebootPending) { '; restart the PC to finish' })"; Left = @() }
    }
    $steps = Get-DriverSteps -Rows $left -Item $Item -RebootPending:$RebootPending
    $what = @($left | ForEach-Object Text) -join ', '
    $why = if ($left.Count -eq 1) { "$what - $($left[0].Why)" } else { @($left | ForEach-Object { "$($_.Text) ($($_.Why))" }) -join ', ' }
    $status = 'Manual'
    if ($RebootPending -and @($left | Where-Object Reason -in 'unused', 'other', 'broken', 'back').Count) { $detail = "restart the PC first - so far $what$(if ($done) { "; already done: $(& $names $done)" })" }
    elseif ($done) { $detail = "only $($done.Count) of $($rows.Count) devices have it: $($done[0].Text)$(& $more $done); $what" }
    elseif (-not @($left | Where-Object { $_.Reason -ne 'held' -or $_.Changed }).Count) { $detail = "not installed, because it would also change $(@($Item.Targets | ForEach-Object Held | Where-Object { $_ } | Select-Object -Unique) -join ', ')" }
    elseif (-not @($left | Where-Object Reason -notin 'held', 'unlisted').Count) { $detail = $why; if (-not @($left | Where-Object Reason -eq 'held').Count) { $status = 'Failed' } }
    else {
        $detail = "$(if (-not $NotRun) { 'the installer finished, but ' })$why"
        if (-not @($left | Where-Object Reason -eq 'other').Count) { $status = 'Failed' }   # (another version than asked for is still a change)
    }
    return @{ Status = $status; Detail = $detail; Title = $steps.Title; Manual = $steps.Details; Left = $left }
}

# Packages whose installation went well, by address: saved choices that name one again aren't a mistake then (Get-UnmatchedChoices).
function Get-InstalledPackages { return @(Get-Content -LiteralPath (Join-Path $script:WorkRoot 'Cache\installed-drivers.txt') -Encoding UTF8 -ErrorAction SilentlyContinue) }
function Add-InstalledPackage {
    param([Parameter(Mandatory)][string]$Url)
    if ((Get-InstalledPackages) -contains $Url) { return }
    try {
        [void][IO.Directory]::CreateDirectory((Join-Path $script:WorkRoot 'Cache'))
        Add-Content -LiteralPath (Join-Path $script:WorkRoot 'Cache\installed-drivers.txt') -Value $Url -Encoding UTF8 -ErrorAction Stop
    } catch { Write-Log "Couldn't note the installed package: $($_.Exception.Message)" 'Warn' }
}

function Install-DriverItem {
    param([Parameter(Mandatory)]$Item, [switch]$Silent)
    $name = "Driver: $($Item.Title)"
    if ($Item.Version -and $Item.Title -notmatch [regex]::Escape($Item.Version)) { $name += " $($Item.Version)" }
    Write-Log $name 'Step'
    $wasOnline = $Item.Category -in 'LAN', 'WLAN' -and -not $script:IsDryRun -and (Test-Internet)

    try {
        if (-not $script:IsDryRun -and -not (Test-DriverStillNeeded -Item $Item)) {
            Add-Result -Task $name -Status Skipped -Detail 'the driver before it already brought this version or a newer one'
            Add-InstalledPackage -Url $Item.Url
            return
        }
        if ($Item.Source -eq 'Desktop') {
            $file = $Item.Url
        } else {
            $fileName = if ($Item.Monitors) { Get-MonitorFileName $Item.Url } else { Get-SafeFileName -Name ([IO.Path]::GetFileName(([Uri]$Item.Url).AbsolutePath)) }
            $file = Save-WebFile -Url $Item.Url -Destination (Join-Path $script:WorkRoot "Downloads\Drivers\$fileName") -Headers $Item.Headers
        }
        # Also when the package was downloaded before: a dry run unpacks nothing.
        if ($script:IsDryRun) {
            Write-Log "would install $file (category $($Item.Category), silent=$Silent)" 'Dry'
            Add-Result -Task $name -Status OK
            return
        }

        $plan = Get-DriverInstallPlan -File $file -Category $Item.Category -Silent:$Silent -PreferInf:($Item.Source -eq 'catalog')
        if ($Item.Category -eq 'Monitor' -and $plan.Kind -ne 'Inf') { throw 'no driver could be taken out of its package' }   # an installer in it isn't started
        # What the package really holds for this Windows, whatever its page says. (An installer: from the files next to it.)
        $infs = @(if (-not @($Item.Targets).Count) { } elseif ($plan.Kind -eq 'Inf') { Read-InfFolders -Folders $plan.Folders }
            elseif ($plan.Folder) { Read-InfFolders -Folders @(Select-DriverInfFolders -Root $plan.Folder) })
        Set-WantedVersions -Item $Item -Infs $infs
        # Drivers without an installer are checked by Windows (it only takes signed ones), installers here.
        if ($plan.Kind -in 'Exe', 'Msi', 'Interactive') { Assert-FileSignedBy -Path $plan.Path -Signer $plan.Signer -Keep:($plan.Path -ne $file -or $Item.Source -eq 'Desktop') }
        $resultsBefore = $script:Results.Count
        $nothing = $false   # none of its files is to be installed
        $colorOnly = ''     # a monitor's package of which only the color profile can be used: why
        switch ($plan.Kind) {
            'Inf' {
                $targets = @($Item.Targets); $out = @()
                $unlisted = @(if ($targets) { Get-UnlistedTargets -Infs $infs -Targets $targets })
                if ($unlisted.Count -and $unlisted.Count -eq $targets.Count) {
                    $u = $unlisted[0]
                    Add-Result -Task $name -Status Failed -Detail "the package's .inf files don't list $($u.Name) ($(@($u.Ids)[0])) - not installed"
                    if ($Item.Category -eq 'WLAN' -and $Item.ChipVendor -eq 'Intel') {
                        Add-ManualStep -Title 'Install the Intel Wi-Fi driver from intel.com' -Task $name -Url $script:IntelWifiDownloadUrl -Note "the package found for it doesn't list $($u.Name)"
                    }
                    break
                }
                if ($targets) {
                    # Windows gives a file to every device it lists: what nobody was asked about stays out, and so does what is no newer driver.
                    $devices = @(Get-DeviceInventory)
                    foreach ($t in $targets) {
                        $mine = @(Get-InfsFor -Target $t -Infs $infs)
                        $same = $mine.Count -and -not (Test-BringsNewer -Infs $mine -Device ($devices | Where-Object PnpId -eq $t.PnpId | Select-Object -First 1))
                        $t | Add-Member -NotePropertyMembers @{ Unlisted = $unlisted -contains $t; Same = $same; Held = @(); HeldIn = '' } -Force
                    }
                    $unasked = @(if ($Item.Category -ne 'Monitor') { Get-UnaskedInfs -Item $Item -Infs $infs -Devices $devices })   # (monitors: see below)
                    foreach ($u in $unasked) { Write-Log "Leaving out $([IO.Path]::GetFileName($u.Path)): it would also change $($u.Devices -join ', '), which this driver wasn't picked for." }
                    $out = @($unasked | ForEach-Object Path)
                    foreach ($t in $targets) {
                        # What it should get: the file Windows would take for it, or the next one when that is out and the next one is as new.
                        $mine = @(Get-InfsFor -Target $t -Infs $infs); if (-not $mine) { continue }
                        $best = $mine[0]; $next = $mine | Where-Object { $out -notcontains $_.Path } | Select-Object -First 1
                        if ($out -contains $best.Path -and $next -and (Compare-DriverVersion $next.Version $best.Version) -ge 0) { $best = $next }
                        if ($best.Version) { $t | Add-Member -NotePropertyMembers @{ Wanted = $best.Version; Versions = @($mine | ForEach-Object Version | Where-Object { $_ } | Select-Object -Unique) } -Force }
                        if ($t.Same -or $out -notcontains $best.Path) { continue }
                        # It goes without, unless Windows would have kept the installed driver anyway.
                        $has = $devices | Where-Object PnpId -eq $t.PnpId | Select-Object -First 1
                        if ($has.State -eq 'Vendor' -and $has.DriverDate -and $best.Date -and -not (Test-WindowsPrefers -Version $best.Version -Date $best.Date -Device $has -Ids $best.Ids)) { continue }
                        $t.Held = @($unasked | Where-Object Path -eq $best.Path | ForEach-Object Devices); $t.HeldIn = Split-Path $best.Path -Parent
                    }
                    if (@($targets | Where-Object Held)) { Add-HwIdCache -Url $Item.Url -Infs $infs }   # the next start goes by them, names those devices and asks
                    # An older file for a device that goes without: only when it has no maker's driver yet, that beats none. And no file just for
                    # devices it has nothing newer for.
                    $go = @($targets | Where-Object { -not $_.Same -and -not ($_.Held -and $_.State -eq 'Vendor') })
                    $out += @($infs | Where-Object { $i = $_; $out -notcontains $i.Path -and @($targets | Where-Object { Test-InfDrives -Inf $i -Device $_ }).Count -and -not @($go | Where-Object { Test-InfDrives -Inf $i -Device $_ }).Count } | ForEach-Object Path)
                    $use = @($infs | Where-Object { $out -notcontains $_.Path })
                    $nothing = -not @($use | Where-Object { $i = $_; @($go | Where-Object { Test-InfDrives -Inf $i -Device $_ }).Count }).Count
                    if ($nothing) { Write-Log 'Nothing in it is to be installed.'; break }   # why: the check below says it for each device
                    if ($Item.Category -eq 'Monitor') {
                        # Only the files for these monitors, and only when they are drivers and nothing else.
                        $use = @(Select-MonitorInfs -Item $Item -Infs $use)
                        if (-not $use) { throw "the maker has changed the package: the file for this monitor isn't in it any more" }
                        $plan = New-InfPlan -Root $plan.Folder -Folders @($use | ForEach-Object { Split-Path $_.Path -Parent } | Select-Object -Unique)
                        $out = @(Get-ChildItem -LiteralPath $plan.Folders -File -Filter *.inf | ForEach-Object FullName | Where-Object { @($use | ForEach-Object Path) -notcontains $_ })
                        $colorOnly = [string]($use | ForEach-Object { Get-MonitorInfProblem $_.Path } | Where-Object { $_ } | Select-Object -First 1)
                        if ($Item.Monitors) {
                            if (-not $colorOnly -and -not @($Item.Monitors.Values | Where-Object Driver).Count) { $colorOnly = "Windows doesn't accept its driver" }   # (looked at when the list was made)
                            # Windows gives a driver to every monitor with its ID, also to one that is another model.
                            $twin = $devices | Where-Object { $d = $_; $d.Category -eq 'Monitor' -and @($use | Where-Object { (Test-InfDrives -Inf $_ -Device $d) -and "$($Item.Peers[$d.PnpId].Url) $($Item.Peers[$d.PnpId].Inf)" -ne "$($Item.Url) $(Split-Path $_.Path -Leaf)" }).Count } | Select-Object -First 1
                            if (-not $colorOnly -and $twin) { $colorOnly = "Windows would give its driver to another model as well ($($twin.Name))" }
                        }
                        $icms = @($use | ForEach-Object { Get-InfProfileFiles $_.Path }); $taken = $icms | Where-Object { Test-ProfileNameTaken $_ -Also $icms } | Select-Object -First 1
                        if (-not $colorOnly -and $taken) { $colorOnly = "its driver would replace another color profile that is called $(Split-Path $taken -Leaf) too" }
                        if ($colorOnly) { break }
                    }
                }
                Write-Log "Installing the .inf files with pnputil: $($plan.Args)"
                Install-InfFolders -Folders $plan.Folders -Name $name -Skip $out
                if ($Item.Category -eq 'Monitor' -and $script:Results[$script:Results.Count - 1].Status -eq 'Failed') { $colorOnly = "Windows refused its driver ($($script:Results[$script:Results.Count - 1].Detail))"; $script:Results.RemoveAt($script:Results.Count - 1) }
            }
            'Exe' {
                $code = Invoke-Program -FilePath $plan.Path -Arguments $plan.Args -TimeoutMinutes 20
                # An unknown exit code is not always a failure: if Programs and Features now shows this
                # version (or newer), the install worked.
                $prog = (Get-KnownInstaller -FileName ([IO.Path]::GetFileName($plan.Path))).Program
                $now = ''
                if ($null -ne $code -and $code -notin 0, 3010, 1641 -and $prog -and $Item.Version) { $now = Get-InstalledProgramVersion -NamePattern $prog }
                if ($now -and (ConvertTo-SortableVersion $now) -ge (ConvertTo-SortableVersion $Item.Version)) {
                    Write-Log "The installer returned exit code $code, but version $now is installed now - counted as done." 'Info'
                    Add-Result -Task $name -Status OK -Detail "version $now installed (installer exit code $code)"
                } else {
                    Complete-InstallerResult -Name $name -Code $code -Interactive:(-not $plan.Args)
                }
            }
            'Msi' {
                Complete-InstallerResult -Name $name -Code (Invoke-Program -FilePath "$env:windir\System32\msiexec.exe" -Arguments ('/i "{0}" {1}' -f $plan.Path, $plan.Args) -TimeoutMinutes 20)
            }
            'Interactive' {
                Write-Log "No silent install method known for $([IO.Path]::GetFileName($plan.Path)) - opening the installer, please click through it." 'Warn'
                Complete-InstallerResult -Name $name -Code (Invoke-Program -FilePath $plan.Path -TimeoutMinutes 30) -Interactive
            }
            'Choose' {
                Add-Result -Task $name -Status Manual -Detail "the package has several installers: $($plan.Args)"
                Add-ManualStep -Title "Start the right installer for $($Item.Title)" -Task $name -Url $plan.Folder -Note "the folder has $($plan.Args)"
            }
            default {
                Add-Result -Task $name -Status Failed -Detail $plan.Args
            }
        }
        if ($colorOnly) { Install-MonitorProfile -Item $Item -Name $name -Infs $use -Why $colorOnly }
        $last = $script:Results.Count - 1
        $check = $null
        if ($colorOnly) { }   # (the driver is the same as before)
        elseif ($nothing -or ($last -ge $resultsBefore -and $script:Results[$last].Status -eq 'OK' -and @($Item.Targets).Count)) {
            $pending = -not $nothing -and $script:Results[$last].Detail -match 'reboot'
            if (-not $nothing) { Write-Log 'Checking which driver the device uses now...'; $script:Results.RemoveAt($last) }
            $check = Get-DriverInstallCheck -Item $Item -RebootPending:$pending -NotRun:$nothing
            Add-Result -Task $name -Status $check.Status -Detail $check.Detail
            $last = $script:Results.Count - 1
            if ($check.Manual) { Add-ManualStep -Title $check.Title -Task $name -Url 'devmgmt.msc' -Details $check.Manual }
            foreach ($x in $check.Left) { $script:DeviceNotes[$x.PnpId] = $(if ($x.Reason -eq 'held') { "a driver was found, but $($x.Why)" } else { "installing $($Item.Title) $($Item.Version) didn't work$(if ($script:RebootNeeded) { ' yet - restart first' })" }) }
        }
        if ($script:Results[$last].Status -in 'OK', 'Skipped') { Add-InstalledPackage -Url $Item.Url }
        if ($script:Results[$last].Status -eq 'Failed') {
            if ($Item.Source -eq 'amd.com') { $script:Results[$last].Url = $script:AmdChipsetPage }
            if (-not $check) { foreach ($x in @($Item.Targets)) { $script:DeviceNotes[$x.PnpId] = "installing $($Item.Title) $($Item.Version) didn't work" } }   # else noted for each above
        }
    } catch {
        Add-Result -Task $name -Status Failed -Detail $_.Exception.Message
        foreach ($x in @($Item.Targets)) { $script:DeviceNotes[$x.PnpId] = "installing $($Item.Title) $($Item.Version) didn't work" }
    }
    # Where to get it by hand: from the monitor's maker, not the board's.
    $last = $script:Results[$script:Results.Count - 1]; $of = $Item.Targets | Select-Object -First 1
    if ($Item.Category -eq 'Monitor' -and $last.Status -eq 'Failed' -and $of -and $script:MonitorMakers) { $last.Url = [string]$script:MonitorMakers.((Get-MonitorId $of).Substring(0, 3)).Url }
    if ($wasOnline) { Wait-Internet }   # the next download needs it
}

# ---------------------------------------------------------------- devices that turn up afterwards

$script:DeviceNotes = @{}   # device path -> why it still has no driver, for the checklist

# Asks Windows to look for new devices and waits until it is done setting them up.
function Invoke-DeviceScan {
    [void](Invoke-Program -FilePath "$env:windir\System32\pnputil.exe" -Arguments '/scan-devices' -Hidden -TimeoutMinutes 5)
    $last = ''
    for ($i = 0; $i -lt 12; $i++) {
        Start-Sleep -Seconds 3
        $now = @(Get-PnpDevice -PresentOnly -ErrorAction SilentlyContinue | ForEach-Object { "$($_.InstanceId) $($_.Status)" } | Sort-Object) -join '|'
        if ($now -eq $last) { return }
        $last = $now
    }
}

# A driver can bring new devices along that need drivers of their own: Intel's ME driver adds two or three software
# components, an I2C driver the touchpad behind it. Scans and installs until nothing new turns up. -Known: devices from
# before that the window already listed (what to do with those was the user's choice, so a package that would change one of them
# too is left to the user).
# -Category: only devices of this kind (after the graphics driver: monitors). -Monitors: see Get-MonitorDriverItems.
function Install-NewDeviceDrivers {
    param([Parameter(Mandatory)]$Hw, [string[]]$Known = @(), [Parameter(Mandatory)]$Monitors, [string]$Category, [switch]$Silent)
    if ($script:IsDryRun) { Write-Log 'would scan for new devices and install their drivers too, until no new ones turn up' 'Dry'; return }
    $build = [int](($Hw.OsBuild -split '\.')[0])
    $seen = New-Object 'System.Collections.Generic.HashSet[string]' ([StringComparer]::OrdinalIgnoreCase)
    foreach ($k in $Known) { if ($k) { [void]$seen.Add($k) } }
    $script:CatalogSearches = 0
    $script:CatalogDown = ''; $script:CatalogFails = 0; $script:CatalogUnread = @{}   # it gets another chance
    $waited = $false
    for ($round = 1; $round -le 8; $round++) {
        Write-Log 'Scanning for new devices...' 'Step'
        Invoke-DeviceScan
        $all = @(Get-DeviceInventory)
        $new = @($all | Where-Object { -not $seen.Contains($_.PnpId) })
        foreach ($d in $new) { [void]$seen.Add($d.PnpId) }
        $new = @($new | Where-Object { (Test-CatalogDevice $_) -and (-not $Category -or $_.Category -eq $Category) })
        if (-not $new) { Write-Log 'No new devices that need a driver.' 'Ok'; return }
        foreach ($d in $new) { Write-Log ('  [{0}] {1} - {2} ({3})' -f $d.Category, $d.Name, @(Get-DeviceSearchIds $d)[0], (Get-DeviceStateText $d)) }
        $screens = @(Get-MonitorDriverItems -Devices $new -Cfg $Monitors)   # (before the catalog: it says which monitors need nothing)
        # A busy catalog is waited for once, for what is left of its break.
        for ($try = 1; $try -le 2; $try++) {
            $rest = if ($script:CatalogBusy) { [int][math]::Ceiling(200 - $script:CatalogBusy.Elapsed.TotalSeconds) } else { 0 }
            if ($rest -gt 0 -and -not $waited) {
                $waited = $true
                Write-Log "The Update Catalog asked for a break of a few minutes - asking again in $rest seconds..." 'Warn'
                Start-Sleep -Seconds $rest
                $rest = 0
            }
            if ($rest -le 0) { $script:CatalogBusy = $null }
            $look = Get-CatalogDriverItems -Devices $new -Build $build
            if (-not $script:CatalogBusy -or $waited) { break }
        }
        foreach ($d in $new) { $script:DeviceNotes.Remove($d.PnpId) }
        $why = if ($script:CatalogBusy) { 'the Update Catalog is busy' } else { "Update Catalog: $($look.Why)" }
        foreach ($d in $look.Unchecked) { $script:DeviceNotes[$d.PnpId] = "couldn't be looked up ($why)" }
        $pc = $Hw.PSObject.Copy()
        $pc.Devices = $all
        $found = @(Select-MatchingDrivers -Items (@($look.Items) + $screens) -Hw $pc -Only @($new | ForEach-Object PnpId))
        foreach ($it in $found | Where-Object { $_.AlsoChanges }) {
            foreach ($t in $it.Targets) { $script:DeviceNotes[$t.PnpId] = "a driver was found, but it would also change $($it.AlsoChanges -join ', '): start FoxOS Post-Install again and tick it on the Drivers tab if you want that" }
        }
        $todo = @($found | Where-Object Recommended | Sort-Object @{ e = { [array]::IndexOf($script:DriverCategoryOrder, $_.Category) } })
        if (-not $todo) { if (-not $look.Unchecked) { Write-Log 'Nothing to install for them.' }; continue }
        foreach ($it in $todo) { Install-DriverItem -Item $it -Silent:$Silent }
    }
}

# Checklist entry for the devices that still have no driver at the end: hardware IDs to search for and why. -Declined: device
# paths whose driver was in the list but not ticked - the user's choice, so they are only named in the log.
function Add-MissingDeviceStep {
    param([string[]]$Declined = @(), [string]$SupportUrl)
    $left = @(Get-DeviceInventory | Where-Object { $_.State -eq 'Missing' -and -not ($_.Category -eq 'Graphics' -and $_.Vendor -in 'NVIDIA', 'AMD') })
    if (-not $left) { return }
    $note = { param($d)
        if ($Declined -contains $d.PnpId) { "its driver wasn't ticked" }
        elseif ($script:DeviceNotes[$d.PnpId]) { $script:DeviceNotes[$d.PnpId] }
        elseif ($d.DriverVersion -and $d.DriverProvider -notmatch '^Microsoft') { "has driver $($d.DriverVersion) but doesn't work (code $($d.ErrorCode))$(if ($script:RebootNeeded) { ' - restart first' })" }
        else { 'no driver found' } }
    $row = { param($d) "$($d.Name) [$($d.Category)] $(@(@(Get-DeviceSearchIds $d) + @($d.Ids))[0]) - $(& $note $d)" }
    Write-Log "$($left.Count) device(s) without a working driver:" 'Warn'
    foreach ($d in $left) { Write-Log "  $(& $row $d)" 'Warn' }
    $left = @($left | Where-Object { $Declined -notcontains $_.PnpId })
    if (-not $left) { return }
    $retry = @($left | Where-Object { "$($script:DeviceNotes[$_.PnpId])" -like "couldn't be looked up*" })
    $me = @($left | Where-Object { $_.Category -eq 'ME' -and $retry -notcontains $_ })
    if ($me) { Add-ManualStep -Title 'Install the Intel Management Engine driver from intel.com' -Url $script:IntelMeDownloadUrl -Note "$(& $note $me[0]); the download is 1.2 GB" }
    $url = if ($SupportUrl) { $SupportUrl } else { "$script:CatalogBase/Search.aspx?q=" + [uri]::EscapeDataString("$(@(@(Get-DeviceSearchIds $left[0]) + @($left[0].Ids))[0])") }
    $more = if ($retry) { "`n`nFor those that couldn't be looked up, just start FoxOS Post-Install again in a few minutes." } else { '' }
    Add-Result -Task 'Devices without a driver' -Status Manual -Detail (@($left | ForEach-Object Name | Select-Object -Unique) -join ', ')
    Add-ManualStep -Title "$($left.Count) device(s) still have no working driver" -Task 'Devices without a driver' -Url $url -Note 'How lists their hardware IDs' -Details (
        (@($left | ForEach-Object { "- $(& $row $_)" }) -join "`n") + $more +
        "`n`nOtherwise look on your motherboard's or PC's support page, or search for an ID on $script:CatalogBase (click a result, then Download).")
}
