# Common helpers: logging, downloads, process launching, winget.
# Windows PowerShell 5.1 compatible. Keep this file ASCII-only.

# The same rules for dates, numbers and letters whatever region Windows is set to. Otherwise dates get other years with a
# Thai, Saudi or Persian calendar, and with Turkish rules i and I are different letters, so [A-Z] doesn't match INTC1085.
# Has to stay above everything else: patterns keep the rules that were set when they were first used.
[Threading.Thread]::CurrentThread.CurrentCulture = [Globalization.CultureInfo]::InvariantCulture
[Globalization.CultureInfo]::DefaultThreadCurrentCulture = [Globalization.CultureInfo]::InvariantCulture

$script:Results   = New-Object System.Collections.Generic.List[object]
$script:Manual    = New-Object System.Collections.Generic.List[object]
$script:UA        = 'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/140.0.0.0 Safari/537.36'
$script:IsDryRun    = $false
$script:LogFile   = $null
$script:WorkRoot  = $null
$script:RebootNeeded = $false

# ---------------------------------------------------------------- environment

function Test-IsAdmin {
    $id = [Security.Principal.WindowsIdentity]::GetCurrent()
    return ([Security.Principal.WindowsPrincipal]$id).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
}

function Initialize-Environment {
    param([Parameter(Mandatory)][string]$WorkRoot)
    $script:WorkRoot = $WorkRoot
    try { [Net.ServicePointManager]::SecurityProtocol = [Net.ServicePointManager]::SecurityProtocol -bor [Net.SecurityProtocolType]::Tls12 } catch {}
    try { [Net.ServicePointManager]::SecurityProtocol = [Net.ServicePointManager]::SecurityProtocol -bor [Net.SecurityProtocolType]'Tls13' } catch {}
    $global:ProgressPreference = 'SilentlyContinue'
    foreach ($d in 'Downloads', 'Extract', 'Logs') {
        New-Item -ItemType Directory -Force -Path (Join-Path $WorkRoot $d) | Out-Null
    }
    $script:LogFile = Join-Path $WorkRoot ('Logs\PostInstall_{0}.log' -f (Get-Date -Format 'yyyyMMdd_HHmmss'))
}

function Read-JsonFile {
    param([Parameter(Mandatory)][string]$Path)
    return (Get-Content -LiteralPath $Path -Raw -Encoding UTF8 | ConvertFrom-Json)
}

function Test-Internet {
    try {
        $r = Invoke-WebRequest -Uri 'http://www.msftconnecttest.com/connecttest.txt' -UseBasicParsing -TimeoutSec 8
        return ($r.Content -match 'Microsoft Connect Test')
    } catch {
        try { $null = Invoke-WebRequest -Uri 'https://www.google.com/generate_204' -UseBasicParsing -TimeoutSec 8; return $true } catch { return $false }
    }
}

# A new network driver restarts the adapter, and Wi-Fi takes a moment to reconnect: waits until the internet is back.
function Wait-Internet {
    param([int]$Seconds = 60)
    $until = (Get-Date).AddSeconds($Seconds)
    $waiting = $false
    while (-not (Test-Internet)) {
        if ((Get-Date) -ge $until) {
            Write-Log "Still no internet connection after $Seconds seconds - downloads may fail from here on." 'Warn'
            return
        }
        if (-not $waiting) { Write-Log "Waiting for the internet connection to come back (up to $Seconds seconds)..."; $waiting = $true }
        Start-Sleep -Seconds 3
    }
    if ($waiting) { Write-Log 'The internet connection is back.' 'Ok' }
}

# ---------------------------------------------------------------- logging

function Write-Log {
    param(
        [Parameter(Position = 0)][string]$Message = '',
        [Parameter(Position = 1)][ValidateSet('Info', 'Step', 'Ok', 'Warn', 'Error', 'Dry', 'Title')][string]$Level = 'Info'
    )
    $ts = Get-Date -Format 'HH:mm:ss'
    $map = @{
        Info  = @('   ', 'Gray')
        Step  = @('==>', 'Cyan')
        Ok    = @('[+]', 'Green')
        Warn  = @('[!]', 'Yellow')
        Error = @('[x]', 'Red')
        Dry   = @('[~]', 'Magenta')
        Title = @('###', 'White')
    }
    $prefix, $color = $map[$Level]
    $line = "[$ts] $prefix $Message"
    if ($Level -eq 'Title') { Write-Host ''; Write-Host $line -ForegroundColor $color -BackgroundColor DarkBlue }
    else { Write-Host $line -ForegroundColor $color }
    if ($script:LogFile) { try { Add-Content -LiteralPath $script:LogFile -Value $line -Encoding UTF8 } catch {} }
}

function Add-Result {
    param(
        [Parameter(Mandatory)][string]$Task,
        [Parameter(Mandatory)][ValidateSet('OK', 'Skipped', 'Failed', 'Manual')][string]$Status,
        [string]$Detail = ''
    )
    if ($script:IsDryRun -and $Status -eq 'OK' -and $Detail -notmatch 'dry run') {
        $Detail = if ($Detail) { "$Detail - dry run" } else { 'dry run' }
    }
    $script:Results.Add([pscustomobject]@{ Task = $Task; Status = $Status; Detail = $Detail })
    $lvl = switch ($Status) { 'OK' { 'Ok' } 'Skipped' { 'Info' } 'Failed' { 'Error' } 'Manual' { 'Warn' } }
    $msg = "$Task - $Status"
    if ($Detail) { $msg += " ($Detail)" }
    Write-Log $msg $lvl
}

# A manual follow-up the user should do at the end (shown in the final checklist window).
function Add-ManualStep {
    param(
        [Parameter(Mandatory)][string]$Title,
        [string]$Url = '',
        [string]$Note = '',
        [string]$Details = ''   # shown by the checklist's "How" button
    )
    if ($script:Manual | Where-Object { $_.Title -eq $Title }) { return }
    $script:Manual.Add([pscustomobject]@{ Title = $Title; Url = $Url; Note = $Note; Details = $Details })
}

# ---------------------------------------------------------------- web

function Get-WebText {
    param([Parameter(Mandatory)][string]$Url, [hashtable]$Headers = @{}, [int]$TimeoutSec = 30)
    $h = @{ 'Accept-Language' = 'en-US,en;q=0.9' }
    foreach ($k in $Headers.Keys) { $h[$k] = $Headers[$k] }
    $r = Invoke-WebRequest -Uri $Url -UserAgent $script:UA -Headers $h -UseBasicParsing -TimeoutSec $TimeoutSec
    # PS 5.1 guesses the charset wrong when the server omits it; decode the raw bytes as UTF-8.
    return [Text.Encoding]::UTF8.GetString($r.RawContentStream.ToArray())
}

function Get-WebJson {
    param([Parameter(Mandatory)][string]$Url, [hashtable]$Headers = @{}, [int]$TimeoutSec = 30)
    $h = @{ 'Accept' = 'application/json, text/plain, */*' }
    foreach ($k in $Headers.Keys) { $h[$k] = $Headers[$k] }
    return (Get-WebText -Url $Url -Headers $h -TimeoutSec $TimeoutSec | ConvertFrom-Json)
}

# Reads several pages side by side (four at a time). Returns a hashtable url -> @{ Text; Error }.
function Get-WebTexts {
    param([Parameter(Mandatory)][string[]]$Urls, [int]$AtOnce = 4, [int]$TimeoutSec = 45)
    $out = @{}
    $todo = @($Urls | Select-Object -Unique)
    Add-Type -AssemblyName System.Net.Http
    if ([Net.ServicePointManager]::DefaultConnectionLimit -lt 12) { [Net.ServicePointManager]::DefaultConnectionLimit = 12 }   # .NET allows 2 per host by default
    $client = New-Object Net.Http.HttpClient
    try {
        $client.Timeout = [TimeSpan]::FromSeconds($TimeoutSec)
        [void]$client.DefaultRequestHeaders.TryAddWithoutValidation('User-Agent', $script:UA)
        [void]$client.DefaultRequestHeaders.TryAddWithoutValidation('Accept-Language', 'en-US,en;q=0.9')
        for ($i = 0; $i -lt $todo.Count; $i += $AtOnce) {
            $part = @($todo | Select-Object -Skip $i -First $AtOnce)
            $tasks = @($part | ForEach-Object { $client.GetByteArrayAsync($_) })
            try { [Threading.Tasks.Task]::WaitAll([Threading.Tasks.Task[]]$tasks) } catch {}   # each task keeps its own error
            for ($k = 0; $k -lt $part.Count; $k++) {
                if ($tasks[$k].Status -eq 'RanToCompletion') { $out[$part[$k]] = @{ Text = [Text.Encoding]::UTF8.GetString($tasks[$k].Result); Error = '' } }
                else {
                    $e = $tasks[$k].Exception
                    while ($e -and $e.InnerException) { $e = $e.InnerException }
                    $out[$part[$k]] = @{ Text = ''; Error = $(if ($e) { $e.Message } else { "no answer within $TimeoutSec s" }) }
                }
            }
        }
    } finally { $client.Dispose() }
    return $out
}

# Which of these files are on their server, asked without downloading them (HEAD requests, eight at a time).
# Returns their URLs. Throws when the server didn't answer a single request.
function Get-ExistingWebFiles {
    param([Parameter(Mandatory)][string[]]$Urls, [int]$AtOnce = 8, [int]$TimeoutSec = 20)
    Add-Type -AssemblyName System.Net.Http
    if ([Net.ServicePointManager]::DefaultConnectionLimit -lt 12) { [Net.ServicePointManager]::DefaultConnectionLimit = 12 }
    $client = New-Object Net.Http.HttpClient
    $found = New-Object System.Collections.Generic.List[string]
    $answers = 0
    $problem = 'no answer'
    try {
        $client.Timeout = [TimeSpan]::FromSeconds($TimeoutSec)
        [void]$client.DefaultRequestHeaders.TryAddWithoutValidation('User-Agent', $script:UA)
        for ($i = 0; $i -lt $Urls.Count; $i += $AtOnce) {
            $part = @($Urls | Select-Object -Skip $i -First $AtOnce)
            $tasks = @($part | ForEach-Object { $client.SendAsync((New-Object Net.Http.HttpRequestMessage([Net.Http.HttpMethod]::Head, $_))) })
            try { [Threading.Tasks.Task]::WaitAll([Threading.Tasks.Task[]]$tasks) } catch {}   # each task keeps its own error
            for ($k = 0; $k -lt $part.Count; $k++) {
                if ($tasks[$k].Status -ne 'RanToCompletion') {
                    $e = $tasks[$k].Exception
                    while ($e -and $e.InnerException) { $e = $e.InnerException }
                    $problem = if ($e) { $e.Message } else { "no answer within $TimeoutSec s" }
                    continue
                }
                $r = $tasks[$k].Result
                $answers++
                if ($r.IsSuccessStatusCode -and [string]$r.Content.Headers.ContentType -notlike 'text/html*') { $found.Add($part[$k]) }
                $r.Dispose()
            }
            if (-not $answers) { throw $problem }   # unreachable: don't wait for the rest too
        }
    } finally { $client.Dispose() }
    return $found.ToArray()
}

function Get-SafeFileName {
    param([Parameter(Mandatory)][string]$Name)
    $n = [Uri]::UnescapeDataString($Name) -replace '[\\/:*?"<>|]', '_' -replace '\s+', '_'
    if ($n.Length -gt 120) { $n = $n.Substring($n.Length - 120) }
    return $n
}

# Downloads a file with a simple console progress line. Returns the local path.
# A broken download is kept as <file>.part and resumed on the next try when the server allows it.
function Save-WebFile {
    param(
        [Parameter(Mandatory)][string]$Url,
        [Parameter(Mandatory)][string]$Destination,
        [hashtable]$Headers = @{},
        [switch]$AllowHtml
    )
    if ((Test-Path -LiteralPath $Destination) -and (Get-Item -LiteralPath $Destination).Length -gt 0) {
        Write-Log "Using cached download: $Destination"
        return $Destination
    }
    if ($script:IsDryRun) { Write-Log "would download $Url" 'Dry'; return $Destination }

    New-Item -ItemType Directory -Force -Path (Split-Path $Destination -Parent) | Out-Null
    $tmp = "$Destination.part"
    $have = if (Test-Path -LiteralPath $tmp) { [long](Get-Item -LiteralPath $tmp).Length } else { 0L }
    Write-Log "Downloading $Url"
    $req = [Net.HttpWebRequest]::Create($Url)
    $req.UserAgent = $script:UA
    $req.AllowAutoRedirect = $true
    $req.Timeout = 60000
    $req.ReadWriteTimeout = 300000
    if ($have -gt 0) { $req.AddRange([long]$have) }
    foreach ($k in $Headers.Keys) {
        switch ($k) {
            'Referer' { $req.Referer = $Headers[$k] }
            'Accept'  { $req.Accept = $Headers[$k] }
            default   { $req.Headers[$k] = $Headers[$k] }
        }
    }
    $resp = $null; $in = $null; $out = $null
    try {
        try { $resp = $req.GetResponse() }
        catch [Net.WebException] {
            # 416: the leftover .part doesn't fit the file any more - start over next time.
            if ($have -gt 0 -and $_.Exception.Response -and [int]$_.Exception.Response.StatusCode -eq 416) { Remove-Item -LiteralPath $tmp -Force -ErrorAction SilentlyContinue }
            throw
        }
        if (-not $AllowHtml -and $resp.ContentType -like 'text/html*') {
            throw "Server returned a web page instead of a file (the site may require a browser)."
        }
        $resume = $have -gt 0 -and [int]$resp.StatusCode -eq 206
        if ($resume) { Write-Log ('Resuming the earlier download at {0:N1} MB' -f ($have / 1MB)) } else { $have = 0L }
        $total = if ($resp.ContentLength -ge 0) { $have + $resp.ContentLength } else { -1L }
        $in = $resp.GetResponseStream()
        $out = if ($resume) { [IO.File]::Open($tmp, [IO.FileMode]::Append, [IO.FileAccess]::Write) } else { [IO.File]::Create($tmp) }
        $buf = New-Object byte[] (1024 * 1024)
        $done = $have
        $sw = [Diagnostics.Stopwatch]::StartNew()
        while (($n = $in.Read($buf, 0, $buf.Length)) -gt 0) {
            $out.Write($buf, 0, $n)
            $done += $n
            if ($sw.ElapsedMilliseconds -ge 700) {
                if ($total -gt 0) { Write-Host -NoNewline ("`r      {0,3}%  {1:N1} / {2:N1} MB   " -f [int](100 * $done / $total), ($done / 1MB), ($total / 1MB)) }
                else { Write-Host -NoNewline ("`r      {0:N1} MB   " -f ($done / 1MB)) }
                $sw.Restart()
            }
        }
        Write-Host ("`r      done  {0:N1} MB                    " -f ($done / 1MB))
        if ($total -gt 0 -and $done -lt $total) {
            throw ('The download stopped at {0:N1} of {1:N1} MB. Run it again to continue where it stopped.' -f ($done / 1MB), ($total / 1MB))
        }
    } finally {
        if ($out) { $out.Close() }
        if ($in) { $in.Close() }
        if ($resp) { $resp.Close() }
    }
    Move-Item -LiteralPath $tmp -Destination $Destination -Force
    return $Destination
}

# ---------------------------------------------------------------- processes

# Starts a program and waits. Returns the exit code, or $null if it is still running after the timeout.
function Invoke-Program {
    param(
        [Parameter(Mandatory)][string]$FilePath,
        [string]$Arguments = '',
        [int]$TimeoutMinutes = 20,
        [switch]$Hidden,
        [string]$WorkingDirectory
    )
    if ($script:IsDryRun) { Write-Log "would run: `"$FilePath`" $Arguments" 'Dry'; return 0 }
    $sp = @{ FilePath = $FilePath; PassThru = $true }
    if ($Arguments) { $sp.ArgumentList = $Arguments }
    if ($Hidden) { $sp.WindowStyle = 'Hidden' }
    if ($WorkingDirectory) { $sp.WorkingDirectory = $WorkingDirectory }
    elseif (Test-Path -LiteralPath $FilePath) { $sp.WorkingDirectory = [IO.Path]::GetDirectoryName($FilePath) }
    Write-Log "Running: `"$FilePath`" $Arguments"
    $p = Start-Process @sp
    $null = $p.Handle  # makes ExitCode available after exit in Windows PowerShell
    if (-not $p.WaitForExit($TimeoutMinutes * 60 * 1000)) {
        Write-Log "Still running after $TimeoutMinutes min - continuing without waiting." 'Warn'
        return $null
    }
    return $p.ExitCode
}

# Runs a .bat/.cmd/.reg/.ps1 from the Desktop folders in its own visible window and waits.
function Invoke-DesktopScript {
    param([Parameter(Mandatory)][string]$Path)
    if (-not (Test-Path -LiteralPath $Path)) { Write-Log "Not found: $Path" 'Warn'; return $false }
    $ext = [IO.Path]::GetExtension($Path).ToLowerInvariant()
    switch ($ext) {
        '.reg' { $code = Invoke-Program -FilePath "$env:windir\System32\reg.exe" -Arguments ('import "{0}"' -f $Path) -Hidden }
        '.ps1' { $code = Invoke-Program -FilePath 'powershell.exe' -Arguments ('-NoProfile -ExecutionPolicy Bypass -File "{0}"' -f $Path) }
        default { $code = Invoke-Program -FilePath "$env:windir\System32\cmd.exe" -Arguments ('/c ""{0}""' -f $Path) }
    }
    return ($code -eq 0 -or $null -eq $code)
}

# Runs a command line as the signed-in user with that user's normal rights, for apps that install into the user's own
# profile (Spotify). Uses a one-shot scheduled task. Returns the exit code, or $null if it is still running after the
# timeout; throws when Windows doesn't start the task.
# FoxOS signs in with the built-in Administrator account, which has no "normal" rights: there the command still runs as
# administrator, and winget still refuses packages that don't allow that (0x8A150056, e.g. Spotify.Spotify).
function Invoke-AsLoggedOnUser {
    param([Parameter(Mandatory)][string]$CommandLine, [int]$TimeoutMinutes = 30)
    if ($script:IsDryRun) { Write-Log "would run (as the signed-in user): $CommandLine" 'Dry'; return 0 }
    $user = (Get-CimInstance Win32_ComputerSystem).UserName
    if (-not $user) { $user = "$env:USERDOMAIN\$env:USERNAME" }
    $name = 'PostInstall_AsUser_' + [guid]::NewGuid().ToString('N').Substring(0, 8)
    $log = Join-Path $env:PUBLIC "$name.log"
    Write-Log "Running as ${user}: $CommandLine"
    # /s /c "...": cmd removes just the outer quotes, so the command line can hold quoted paths.
    $action = New-ScheduledTaskAction -Execute "$env:windir\System32\cmd.exe" -Argument ('/s /c "{0} > "{1}" 2>&1"' -f $CommandLine, $log)
    $principal = New-ScheduledTaskPrincipal -UserId $user -LogonType Interactive -RunLevel Limited
    # Windows would stop the installer at the time limit, so that is far above the time this function waits.
    $settings = New-ScheduledTaskSettingsSet -AllowStartIfOnBatteries -DontStopIfGoingOnBatteries -ExecutionTimeLimit (New-TimeSpan -Hours 3)
    Register-ScheduledTask -TaskName $name -Action $action -Principal $principal -Settings $settings -Force -ErrorAction Stop | Out-Null
    try {
        Start-ScheduledTask -TaskName $name -ErrorAction Stop
        $deadline = (Get-Date).AddMinutes($TimeoutMinutes)
        Start-Sleep -Seconds 3
        while ((Get-ScheduledTask -TaskName $name).State -eq 'Running' -and (Get-Date) -lt $deadline) { Start-Sleep -Seconds 2 }
        $code = (Get-ScheduledTaskInfo -TaskName $name -ErrorAction Stop).LastTaskResult
        if (Test-Path -LiteralPath $log) {
            Get-Content -LiteralPath $log -ErrorAction SilentlyContinue |
                Where-Object { $_ -match '\w' -and $_ -notmatch '^[\s\-\\|/]+$' } |
                Select-Object -Last 5 | ForEach-Object { Write-Log "  $_" }
            Remove-Item -LiteralPath $log -Force -ErrorAction SilentlyContinue
        }
        if ($code -eq 267009) { return $null }   # 0x41301: the task is still running
        return $code
    } finally {
        Unregister-ScheduledTask -TaskName $name -Confirm:$false -ErrorAction SilentlyContinue
    }
}

function Open-Url {
    param([Parameter(Mandatory)][string]$Url)
    if ($script:IsDryRun) { Write-Log "would open $Url" 'Dry'; return }
    try { Start-Process $Url } catch { Write-Log "Could not open $Url : $($_.Exception.Message)" 'Warn' }
}

# ---------------------------------------------------------------- desktop folder

# SID of the user signed in at the console, '' when unknown. When a standard user elevates with another admin
# account, this process's own profile (HKCU, Desktop) is that admin's.
function Get-ConsoleUserSid {
    try {
        $user = (Get-CimInstance Win32_ComputerSystem -ErrorAction Stop).UserName
        if (-not $user) { return '' }
        return (New-Object Security.Principal.NTAccount($user)).Translate([Security.Principal.SecurityIdentifier]).Value
    } catch { return '' }
}

# Desktop of the user signed in at the console, '' when unknown.
function Get-ConsoleUserDesktop {
    try {
        $sid = Get-ConsoleUserSid
        if (-not $sid) { return '' }
        $profileDir = [string](Get-ItemProperty -LiteralPath "HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion\ProfileList\$sid" -ErrorAction Stop).ProfileImagePath
        if (-not $profileDir) { return '' }
        # Their own Desktop setting (it can be moved); unexpanded, since %USERPROFILE% here is this process's.
        $key = Get-Item -LiteralPath "Registry::HKEY_USERS\$sid\Software\Microsoft\Windows\CurrentVersion\Explorer\User Shell Folders" -ErrorAction SilentlyContinue
        $raw = if ($key) { [string]$key.GetValue('Desktop', '', 'DoNotExpandEnvironmentNames') } else { '' }
        if ($raw) { return [Environment]::ExpandEnvironmentVariables(($raw -ireplace '%USERPROFILE%', $profileDir)) }
        return (Join-Path $profileDir 'Desktop')
    } catch { return '' }
}

# Finds the FoxOS desktop folder (the one that holds Browsers, 1. Drivers, 2. Tweaking ...).
function Resolve-DesktopRoot {
    param([string]$ScriptRoot, [string]$Override)
    $candidates = @(
        $Override,
        (Split-Path $ScriptRoot -Parent),
        $ScriptRoot,
        [Environment]::GetFolderPath('Desktop'),
        (Get-ConsoleUserDesktop),
        (Join-Path $env:PUBLIC 'Desktop'),
        (Join-Path $env:SystemDrive 'Users\Default\Desktop')
    ) | Where-Object { $_ }
    foreach ($c in $candidates) {
        foreach ($marker in 'Browsers', '1. Drivers', '2. Tweaking') {
            if (Test-Path -LiteralPath (Join-Path $c $marker)) { return $c }
        }
    }
    return [Environment]::GetFolderPath('Desktop')
}

# Returns the first file under <DesktopRoot>\<Folder> matching -Filter (wildcards allowed in Filter only).
function Find-DesktopFile {
    param([string]$Folder = '', [Parameter(Mandatory)][string]$Filter, [switch]$Recurse)
    $dir = if ($Folder) { Join-Path $script:DesktopDir $Folder } else { $script:DesktopDir }
    if (-not (Test-Path -LiteralPath $dir)) { return $null }
    $f = Get-ChildItem -LiteralPath $dir -Filter $Filter -File -Recurse:$Recurse -ErrorAction SilentlyContinue |
        Sort-Object LastWriteTime -Descending | Select-Object -First 1
    if ($f) { return $f.FullName }
    return $null
}

# ---------------------------------------------------------------- winget

$script:WingetExe = $null

function Get-WingetPath {
    if ($script:WingetExe -and (Test-Path -LiteralPath $script:WingetExe)) { return $script:WingetExe }
    $c = Get-Command winget.exe -ErrorAction SilentlyContinue
    if ($c) { $script:WingetExe = $c.Source; return $script:WingetExe }
    $alias = Join-Path $env:LOCALAPPDATA 'Microsoft\WindowsApps\winget.exe'
    if (Test-Path -LiteralPath $alias) { $script:WingetExe = $alias; return $alias }
    $pkg = Get-AppxPackage -Name Microsoft.DesktopAppInstaller -ErrorAction SilentlyContinue | Sort-Object Version -Descending | Select-Object -First 1
    if ($pkg) {
        $exe = Join-Path $pkg.InstallLocation 'winget.exe'
        if (Test-Path -LiteralPath $exe) { $script:WingetExe = $exe; return $exe }
    }
    return $null
}

# Makes sure winget exists. Tries re-registering App Installer first, then installs it from GitHub.
function Initialize-Winget {
    if (Get-WingetPath) { return $true }
    Write-Log 'winget not found - trying to register App Installer...' 'Warn'
    try { Add-AppxPackage -RegisterByFamilyName -MainPackage Microsoft.DesktopAppInstaller_8wekyb3d8bbwe -ErrorAction Stop } catch {}
    if (Get-WingetPath) { return $true }
    if ($script:IsDryRun) { Write-Log 'would download and install winget from GitHub' 'Dry'; return $true }

    Write-Log 'Installing winget (App Installer) from github.com/microsoft/winget-cli ...'
    try {
        $rel = Get-WebJson -Url 'https://api.github.com/repos/microsoft/winget-cli/releases/latest'
        $bundle = $rel.assets | Where-Object { $_.name -like '*.msixbundle' } | Select-Object -First 1
        $deps = $rel.assets | Where-Object { $_.name -eq 'DesktopAppInstaller_Dependencies.zip' } | Select-Object -First 1
        $dl = Join-Path $script:WorkRoot 'Downloads\winget'
        New-Item -ItemType Directory -Force -Path $dl | Out-Null
        if ($deps) {
            $zip = Save-WebFile -Url $deps.browser_download_url -Destination (Join-Path $dl $deps.name)
            $depDir = Join-Path $dl 'deps'
            Expand-Archive -LiteralPath $zip -DestinationPath $depDir -Force
            $arch = if ([Environment]::Is64BitOperatingSystem) { 'x64' } else { 'x86' }
            Get-ChildItem -LiteralPath $depDir -Recurse -Include *.appx, *.msix |
                Where-Object { $_.FullName -match "\\$arch\\" } |
                ForEach-Object { try { Add-AppxPackage -Path $_.FullName -ErrorAction Stop } catch { Write-Log "Dependency $($_.Name): $($_.Exception.Message)" 'Warn' } }
        }
        $b = Save-WebFile -Url $bundle.browser_download_url -Destination (Join-Path $dl $bundle.name)
        Add-AppxPackage -Path $b -ErrorAction Stop
    } catch {
        Write-Log "winget install failed: $($_.Exception.Message)" 'Error'
    }
    $script:WingetExe = $null
    return [bool](Get-WingetPath)
}

# Exit codes winget returns that mean "nothing to do".
$script:WingetAlreadyInstalled = @(-1978335135, -1978335189, -1978334963)  # 0x8A150061, 0x8A15002B, 0x8A15010D
$script:WingetRebootCodes = @(-1978334967, 3010, 1641)                     # 0x8A150109, MSI reboot codes

function Test-WingetInstalled {
    param([Parameter(Mandatory)][string]$Id)
    $w = Get-WingetPath
    if (-not $w) { return $false }
    & $w list --id $Id --exact --accept-source-agreements --disable-interactivity 2>&1 | Out-Null
    return ($LASTEXITCODE -eq 0)
}

# Installs one package. Returns $true on success (or already installed).
# -Custom: extra installer arguments added to winget's own (winget --custom), e.g. MSI properties.
function Install-WingetPackage {
    param(
        [Parameter(Mandatory)][string]$Id,
        [string]$Name = $Id,
        [string]$Source = 'winget',
        [string]$Scope,
        [string]$Custom
    )
    $w = Get-WingetPath
    if (-not $w) { Add-Result -Task $Name -Status Failed -Detail 'winget is not available'; return $false }
    if (Test-WingetInstalled -Id $Id) { Add-Result -Task $Name -Status Skipped -Detail 'already installed'; return $true }

    $wargs = @('install', '--id', $Id, '--exact', '--source', $Source,
        '--accept-package-agreements', '--accept-source-agreements', '--disable-interactivity')
    if ($Source -eq 'winget') { $wargs += '--silent' }
    if ($Scope) { $wargs += @('--scope', $Scope) }
    if ($Custom) { $wargs += @('--custom', $(if ($Custom -match '\s') { '"' + $Custom + '"' } else { $Custom })) }

    Write-Log "Installing $Name ($Id)" 'Step'
    if ($script:IsDryRun) { Write-Log "would run: winget $($wargs -join ' ')" 'Dry'; Add-Result -Task $Name -Status OK -Detail 'dry run'; return $true }

    $p = Start-Process -FilePath $w -ArgumentList $wargs -NoNewWindow -PassThru
    $null = $p.Handle
    $p.WaitForExit()
    $code = $p.ExitCode

    if ($code -eq 0) { Add-Result -Task $Name -Status OK; return $true }
    if ($script:WingetAlreadyInstalled -contains $code) { Add-Result -Task $Name -Status Skipped -Detail 'already installed'; return $true }
    if ($script:WingetRebootCodes -contains $code) { $script:RebootNeeded = $true; Add-Result -Task $Name -Status OK -Detail 'reboot required'; return $true }
    Add-Result -Task $Name -Status Failed -Detail ('winget exit code 0x{0:X8}' -f $code)
    return $false
}
