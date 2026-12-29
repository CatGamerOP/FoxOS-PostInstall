# What may run with administrator rights. This app has all rights on the PC, and everything it starts gets them too. So a
# program, installer or script is only started when it is certain whose it is: it has its maker's digital signature, or its
# SHA-256 is the one GitHub, winget or one of FoxOS' own lists (config) gives for it, or only administrators can change it.
# Loaded by Common.ps1. Windows PowerShell 5.1 compatible. Keep this file ASCII-only.

# ---------------------------------------------------------------- files

# Who signed a file. Valid: Windows trusts the signature, and the file hasn't been changed since. By: the name in it.
function Get-FileSigner {
    param([Parameter(Mandatory)][string]$Path)
    $sig = Get-AuthenticodeSignature -LiteralPath $Path
    $by = if ($sig.SignerCertificate) { $sig.SignerCertificate.GetNameInfo('SimpleName', $false) } else { '' }
    return [pscustomobject]@{ Valid = [string]$sig.Status -eq 'Valid'; By = $by; Status = [string]$sig.Status }
}

# Throws unless the file has a valid digital signature of its maker. -Signer: a regex for the name in it; without it any maker
# that Windows trusts will do. A downloaded file that fails is deleted, one of the customer's own (-Keep) isn't.
function Assert-FileSignedBy {
    param([Parameter(Mandatory)][string]$Path, [string]$Signer, [switch]$Keep)
    $s = Get-FileSigner -Path $Path
    if ($s.Valid -and $s.By -match $Signer) { Write-Log "Signature OK ($($s.By))"; return }
    if (-not $Keep) { Remove-Item -LiteralPath $Path, "$Path.sha256" -Force -ErrorAction SilentlyContinue }
    $why = if ($s.Valid) { "it is signed by $($s.By), not by its maker" } elseif ($s.Status -eq 'NotSigned') { 'it has no digital signature' } else { "its digital signature isn't valid ($($s.Status))" }
    throw "$(Split-Path $Path -Leaf) was not started: $why"
}

# Is an app package (.appx) really this app? Its name and its publisher have to fit. (Windows only installs a package whose signature
# is its publisher's, so these can't be made up.)
function Test-AppxIdentity {
    param([Parameter(Mandatory)][string]$Path, [Parameter(Mandatory)][string]$Name, [Parameter(Mandatory)][string]$Publisher)
    Add-Type -AssemblyName System.IO.Compression.FileSystem
    try {
        $zip = [IO.Compression.ZipFile]::OpenRead($Path)
        try {
            $r = New-Object IO.StreamReader($zip.GetEntry('AppxManifest.xml').Open())
            $id = ([xml]$r.ReadToEnd()).Package.Identity
            $r.Dispose()
        } finally { $zip.Dispose() }
        return $id.Name -eq $Name -and $id.Publisher -eq $Publisher
    } catch { return $false }
}

# The SHA-256 in what GitHub calls a digest ("sha256:ab12..."), '' when there is none or it is something else.
function Get-DigestSha256 {
    param([string]$Digest)
    return [regex]::Match($Digest, '^sha256:([0-9a-fA-F]{64})$').Groups[1].Value
}

# Throws unless the downloaded file is the one -From (GitHub, the FoxOS list...) gives this SHA-256 for. Otherwise it is deleted.
function Assert-FileHash {
    param([Parameter(Mandatory)][string]$Path, [string]$Sha256, [string]$From = 'its publisher')
    $hash = (Get-FileHash -LiteralPath $Path -Algorithm SHA256).Hash
    if ($Sha256 -match '^[0-9a-fA-F]{64}$' -and $hash -eq $Sha256) { Write-Log "SHA-256 OK, the same as $From gives: $hash"; return }
    Remove-Item -LiteralPath $Path, "$Path.sha256" -Force -ErrorAction SilentlyContinue
    throw "$(Split-Path $Path -Leaf) was not started: it isn't the file $From names (SHA-256 $hash)"
}

# ---------------------------------------------------------------- folders

# Does every program of the signed-in account have administrator rights already? So it is with Windows' built-in Administrator
# account, which FoxOS signs in with, and where User Account Control is off. A file such a program has changed can't get it
# any more rights. With every other account, programs run without them, and what they can write to isn't to be trusted.
function Test-AlwaysAdmin {
    $me = [Security.Principal.WindowsIdentity]::GetCurrent().User.Value
    if ((Get-ConsoleUserSid) -ne $me) { return $false }   # elevated with another account's password, or nobody knows who is signed in
    $uac = Get-ItemProperty -LiteralPath 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Policies\System' -ErrorAction SilentlyContinue
    return [bool]($uac.EnableLUA -eq 0 -or ($me -like 'S-1-5-21-*-500' -and $uac.FilterAdministratorToken -ne 1))
}

# Whose files count as an administrator's: Administrators, SYSTEM, TrustedInstaller, and an account that is always one.
function Get-AdminSids {
    return @('S-1-5-32-544', 'S-1-5-18', 'S-1-5-80-956008885-3418522649-1831038044-1853292631-2271478464') +
        @(if (Test-AlwaysAdmin) { [Security.Principal.WindowsIdentity]::GetCurrent().User.Value })
}

# Can only administrators change this folder: is it theirs, not a link to somewhere else, and may nobody else write to it?
function Test-AdminOnlyFolder {
    param([Parameter(Mandatory)][string]$Path)
    if ([IO.File]::GetAttributes($Path) -band [IO.FileAttributes]::ReparsePoint) { return $false }
    $admins = Get-AdminSids
    $acl = [IO.Directory]::GetAccessControl($Path)
    if ($admins -notcontains $acl.GetOwner([Security.Principal.SecurityIdentifier]).Value) { return $false }
    $write = 0x50000000 -bor [int][Security.AccessControl.FileSystemRights]'WriteData, AppendData, WriteExtendedAttributes, WriteAttributes, DeleteSubdirectoriesAndFiles, Delete, ChangePermissions, TakeOwnership'
    foreach ($r in $acl.GetAccessRules($true, $true, [Security.Principal.SecurityIdentifier])) {
        # S-1-3-0: whoever makes something in it gets rights to that, and only administrators can make something.
        if ([string]$r.AccessControlType -eq 'Allow' -and $admins -notcontains $r.IdentityReference.Value -and $r.IdentityReference.Value -ne 'S-1-3-0' -and ([int]$r.FileSystemRights -band $write)) { return $false }
    }
    return $true
}

# Makes the work folder one that only administrators can change: what this app downloads and unpacks there it starts with all
# rights. (Windows lets every user add files to a new folder in ProgramData.) What lay in a folder that wasn't protected can't be
# told from something another user has put there: downloads and unpacked packages are dropped and fetched again when needed, logs
# and kept versions stay. -OnlyNew (dry run): leaves a folder that is there already as it is. Returns a sentence for the log, or ''.
function Protect-WorkFolder {
    param([Parameter(Mandatory)][string]$Path, [switch]$OnlyNew)
    if (-not ([Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)) { return '' }
    $there = Test-Path -LiteralPath $Path
    if ($there -and ($OnlyNew -or (Test-AdminOnlyFolder -Path $Path))) { return '' }
    $acl = New-Object Security.AccessControl.DirectorySecurity
    $acl.SetOwner((New-Object Security.Principal.SecurityIdentifier('S-1-5-32-544')))
    $acl.SetAccessRuleProtection($true, $false)
    foreach ($r in @('S-1-5-32-544', 'FullControl'), @('S-1-5-18', 'FullControl'), @('S-1-5-32-545', 'ReadAndExecute')) {   # Administrators, SYSTEM, Users
        $acl.AddAccessRule((New-Object Security.AccessControl.FileSystemAccessRule((New-Object Security.Principal.SecurityIdentifier($r[0])), $r[1], 'ContainerInherit, ObjectInherit', 'None', 'Allow')))
    }
    if ($there -and ([IO.File]::GetAttributes($Path) -band [IO.FileAttributes]::ReparsePoint)) { [IO.Directory]::Delete($Path); $there = $false }   # only the link
    if (-not $there) { [void][IO.Directory]::CreateDirectory($Path, $acl); return '' }
    try { [IO.Directory]::SetAccessControl($Path, $acl) }
    catch {
        # Made by someone who keeps administrators out: taken over first.
        & "$env:windir\System32\icacls.exe" $Path /setowner '*S-1-5-32-544' /Q 2>&1 | Out-Null
        [IO.Directory]::SetAccessControl($Path, $acl)
    }
    $admins = Get-AdminSids
    $busy = @(foreach ($d in Get-ChildItem -LiteralPath $Path -Directory -Force) {
            $mine = -not ($d.Attributes -band [IO.FileAttributes]::ReparsePoint) -and $admins -contains $d.GetAccessControl().GetOwner([Security.Principal.SecurityIdentifier]).Value
            if ($mine -and $d.Name -in 'Logs', 'Update') { continue }
            try { Remove-Item -LiteralPath $d.FullName -Recurse -Force -ErrorAction Stop } catch { $d.Name }   # another window may be using it
        })
    return "The work folder can only be changed by administrators from now on. Earlier downloads in it are fetched again when needed.$(if ($busy) { " (Still in use, so not removed: $($busy -join ', '))" })"
}

# Gives Windows' variables for its folders and its command interpreter the values Windows itself has for them. The account can have its own ones,
# and those count more, even in a process with administrator rights: on a normal account any program could name a folder of its own there, and
# this app would keep its downloads in it and start programs from it. (windir, SystemRoot and SystemDrive can't be changed like that.)
function Reset-WindowsVariables {
    $dirs = 'HKEY_LOCAL_MACHINE\SOFTWARE\Microsoft\Windows\CurrentVersion'
    $all = 'HKEY_LOCAL_MACHINE\SOFTWARE\Microsoft\Windows NT\CurrentVersion\ProfileList'
    foreach ($v in @('ProgramFiles', $dirs, 'ProgramFilesDir'), @('ProgramFiles(x86)', $dirs, 'ProgramFilesDir (x86)'), @('ProgramW6432', $dirs, 'ProgramW6432Dir'),
        @('CommonProgramFiles', $dirs, 'CommonFilesDir'), @('CommonProgramFiles(x86)', $dirs, 'CommonFilesDir (x86)'), @('CommonProgramW6432', $dirs, 'CommonW6432Dir'),
        @('ProgramData', $all, 'ProgramData'), @('ALLUSERSPROFILE', $all, 'ProgramData'), @('PUBLIC', $all, 'Public')) {
        $real = [string][Microsoft.Win32.Registry]::GetValue($v[1], $v[2], '')
        if ($real) { [Environment]::SetEnvironmentVariable($v[0], $real) }
    }
    [Environment]::SetEnvironmentVariable('ComSpec', "$([Environment]::SystemDirectory)\cmd.exe")
}

# ---------------------------------------------------------------- scripts and tools in the Desktop folders

# An installer in a folder that every program of the account can write to (the Desktop), to be checked and started: on a normal account a copy in
# the work folder. There nobody can exchange it after the check, or put a file next to it that it would load. Where every program is an
# administrator anyway (FoxOS), and for a program in Program Files, that is the file itself.
function Get-SafeCopy {
    param([Parameter(Mandatory)][string]$Path)
    $full = [IO.Path]::GetFullPath($Path)   # (C:\Program Files\..\somewhere isn't in Program Files)
    $safe = @($env:ProgramFiles, ${env:ProgramFiles(x86)} | Where-Object { $_ -and $full.StartsWith("$_\", [StringComparison]::OrdinalIgnoreCase) }).Count
    if ($safe -or $script:IsDryRun -or (Test-AlwaysAdmin)) { return $Path }
    $copy = Join-Path $script:WorkRoot "Desktop\$([IO.Path]::GetFileName($full))"
    [void][IO.Directory]::CreateDirectory((Split-Path $copy -Parent))
    # The same one is there from an earlier run, and may still be open: used again.
    if (-not (Test-Path -LiteralPath $copy) -or (Get-FileHash -LiteralPath $copy -Algorithm SHA256).Hash -ne (Get-FileHash -LiteralPath $full -Algorithm SHA256).Hash) {
        Copy-Item -LiteralPath $full -Destination $copy -Force -ErrorAction Stop
    }
    return $copy
}

# The file to run for a script or unsigned tool in the FoxOS folders on the Desktop, or an error that says why not. Where every
# program is an administrator anyway (FoxOS), that is the file itself. Everywhere else any program could have changed it to get
# these rights, so it has to be one of FoxOS' own (config\desktop-files.json has their SHA-256), and what runs is a copy in the
# work folder, where nobody can change it in between. -With: files next to it that it reads when it starts.
function Get-DesktopFileToRun {
    param([Parameter(Mandatory)][string]$Path, [string[]]$With = @())
    if (Test-AlwaysAdmin) { return $Path }
    $known = Read-JsonFile (Join-Path (Split-Path $PSScriptRoot -Parent) 'config\desktop-files.json')
    foreach ($file in @($Path) + @($With | Where-Object { $_ } | ForEach-Object { Join-Path (Split-Path $Path -Parent) $_ } | Where-Object { Test-Path -LiteralPath $_ })) {
        $root = Get-DesktopRoots | Where-Object { $file.StartsWith($_.TrimEnd('\') + '\', [StringComparison]::OrdinalIgnoreCase) } | Select-Object -First 1
        if (-not $root) { throw "$(Split-Path $file -Leaf) isn't in the FoxOS Desktop folders, so FoxOS Post-Install doesn't start it as administrator" }
        $rel = $file.Substring($root.TrimEnd('\').Length + 1)
        $use = $file
        if (-not $script:IsDryRun) {
            $use = Join-Path $script:WorkRoot "Desktop\$rel"
            [void][IO.Directory]::CreateDirectory((Split-Path $use -Parent))
            Copy-Item -LiteralPath $file -Destination $use -Force -ErrorAction Stop
        }
        if (@($known.$rel) -notcontains (Get-FileHash -LiteralPath $use -Algorithm SHA256).Hash) {
            if ($use -ne $file) { Remove-Item -LiteralPath $use -Force -ErrorAction SilentlyContinue }
            throw "$(Split-Path $file -Leaf) isn't one of the files FoxOS Post-Install knows, so it doesn't start it as administrator"
        }
        if ($file -eq $Path) { $run = $use }
    }
    return $run
}
