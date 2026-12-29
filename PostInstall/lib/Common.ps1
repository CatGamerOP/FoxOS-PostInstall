# Common helpers: logging, downloads, process launching, winget.
# Windows PowerShell 5.1 compatible. Keep this file ASCII-only.

# The same rules for dates, numbers and letters whatever region Windows is set to. Otherwise dates get other years with a
# Thai, Saudi or Persian calendar, and with Turkish rules i and I are different letters, so [A-Z] doesn't match INTC1085.
# Has to stay above everything else: patterns keep the rules that were set when they were first used.
[Threading.Thread]::CurrentThread.CurrentCulture = [Globalization.CultureInfo]::InvariantCulture
[Globalization.CultureInfo]::DefaultThreadCurrentCulture = [Globalization.CultureInfo]::InvariantCulture

$script:Results   = New-Object System.Collections.Generic.List[object]
$script:Manual    = New-Object System.Collections.Generic.List[object]
$script:Cleared   = New-Object System.Collections.Generic.List[string]   # see Clear-TaskResult
$script:NotThereYet = New-Object System.Collections.Generic.List[object]   # see Update-LateApps
$script:StillRunning = New-Object System.Collections.Generic.List[object]   # see Get-OpenInstallers
$script:UA        = 'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/140.0.0.0 Safari/537.36'
$script:IsDryRun    = $false
$script:LogFile   = $null
$script:WorkRoot  = $null
$script:RebootNeeded = $false

. (Join-Path $PSScriptRoot 'Trust.ps1')   # what may run with administrator rights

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
        [string]$Detail = '',
        [string]$Url = ''   # where the customer gets it by hand, for the checklist when it failed
    )
    # Tab: where its box is in the setup window ($script:Tab is set by the part of the run that is on).
    if ($script:IsDryRun -and $Status -eq 'OK' -and $Detail -notmatch 'dry run') {
        $Detail = if ($Detail) { "$Detail - dry run" } else { 'dry run' }
    }
    $script:Results.Add([pscustomobject]@{ Task = $Task; Status = $Status; Detail = $Detail; Url = $Url; Tab = [string]$script:Tab })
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
        [string]$Details = '',  # shown by the checklist's "How" button
        [string]$Task = ''      # the Add-Result task this step is about: that one gets no second step
    )
    if ($script:Manual | Where-Object { $_.Title -eq $Title }) { return }
    $script:Manual.Add([pscustomobject]@{ Title = $Title; Url = $Url; Note = $Note; Details = $Details; Task = $Task })
}

# Takes back what Add-Result and Add-ManualStep said about a task, because another way worked. (In the log it stays.)
function Clear-TaskResult {
    param([Parameter(Mandatory)][string]$Task)
    $script:Cleared.Add($Task)
    foreach ($list in $script:Results, $script:Manual) {
        for ($i = $list.Count - 1; $i -ge 0; $i--) { if ($list[$i].Task -eq $Task) { $list.RemoveAt($i) } }
    }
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
    $refused = 0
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
                if ([int]$r.StatusCode -in 401, 403, 429 -or [int]$r.StatusCode -ge 500) { $refused = [int]$r.StatusCode }
                if ($r.IsSuccessStatusCode -and [string]$r.Content.Headers.ContentType -notlike 'text/html*') { $found.Add($part[$k]) }
                $r.Dispose()
            }
            if (-not $answers) { throw $problem }   # unreachable: don't wait for the rest too
        }
    } finally { $client.Dispose() }
    if (-not $found.Count -and $refused) { throw "$(([uri]$Urls[0]).Host) refuses to answer right now ($refused)" }
    return $found.ToArray()
}

function Get-SafeFileName {
    param([Parameter(Mandatory)][string]$Name)
    $n = [Uri]::UnescapeDataString($Name) -replace '[\\/:*?"<>|]', '_' -replace '\s+', '_'
    if ($n.Length -gt 120) { $n = $n.Substring($n.Length - 120) }
    return $n
}

# A file downloaded earlier, when it still is what was downloaded then: its SHA-256 lies next to it (<file>.sha256). One that has
# changed since, or that nobody knows where it came from, is deleted. -Sha256: what the file has to be, when that is known: its
# publisher may have a newer one under the same name by now. Returns its path, or $null when it has to be downloaded.
function Get-EarlierDownload {
    param([Parameter(Mandatory)][string]$Path, [string]$Sha256)
    if (-not (Test-Path -LiteralPath $Path)) { return $null }
    $was = if ($Sha256) { $Sha256 } else { "$(Get-Content -LiteralPath "$Path.sha256" -Raw -ErrorAction SilentlyContinue)".Trim() }
    if ($was -and $was -eq (Get-FileHash -LiteralPath $Path -Algorithm SHA256).Hash) { Write-Log "Using cached download: $Path"; return $Path }
    Write-Log "$(Split-Path $Path -Leaf) from an earlier run isn't the file that is needed now - it is downloaded again."
    if (-not $script:IsDryRun) { Remove-Item -LiteralPath $Path, "$Path.sha256" -Force -ErrorAction SilentlyContinue }
    return $null
}

# Downloads a file with a simple console progress line. Returns the local path.
# A broken download is kept as <file>.part and resumed on the next try when the server allows it. -Sha256: see Get-EarlierDownload.
function Save-WebFile {
    param(
        [Parameter(Mandatory)][string]$Url,
        [Parameter(Mandatory)][string]$Destination,
        [hashtable]$Headers = @{},
        [switch]$AllowHtml,
        [string]$Sha256
    )
    if (Get-EarlierDownload -Path $Destination -Sha256 $Sha256) { return $Destination }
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
    Set-Content -LiteralPath "$Destination.sha256" -Value (Get-FileHash -LiteralPath $tmp -Algorithm SHA256).Hash -Encoding ASCII
    Move-Item -LiteralPath $tmp -Destination $Destination -Force
    return $Destination
}

# ---------------------------------------------------------------- processes

# Starts a program and waits. Returns the exit code, or $null if it is still running after the timeout.
function Invoke-Program {
    param(
        [Parameter(Mandatory)][string]$FilePath,
        [string]$Arguments = '',
        [double]$TimeoutMinutes = 20,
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
    if (-not $p.WaitForExit([int]($TimeoutMinutes * 60000))) {
        Write-Log "Still running after $TimeoutMinutes min - continuing without waiting." 'Warn'
        $script:StillRunning.Add([pscustomobject]@{ Name = [IO.Path]::GetFileName($FilePath); Process = $p })
        return $null
    }
    return $p.ExitCode
}

# What may still be installing something: programs this run has stopped waiting for, apps whose installer has a window open, and
# Windows Installer (it holds this lock while it works).
function Get-OpenInstallers {
    foreach ($p in $script:StillRunning) { if (-not $p.Process.HasExited) { $p.Name } }
    foreach ($a in $script:NotThereYet) { $a.Name }
    $lock = $null
    try {
        $lock = [Threading.Mutex]::OpenExisting('Global\_MSIExecute')
        if ($lock.WaitOne(0)) { $lock.ReleaseMutex() } else { 'Windows Installer' }
    } catch [Threading.AbandonedMutexException] { $lock.ReleaseMutex() } catch { } finally { if ($lock) { $lock.Dispose() } }
}

# Runs a .bat/.cmd/.reg/.ps1 from the Desktop folders and waits. Returns $true or $false by its exit code, $null when it is still
# running after the time limit.
# -Answer: for a .bat that asks something or ends with "pause". It runs without a window and gets this as its input ('' = no
# input at all), so that nothing waits unseen. It then often ends with an error although all went well ("timeout" needs a
# keyboard), so whoever calls this has to look at what the script has changed: see Invoke-TweakScript.
function Invoke-DesktopScript {
    param([Parameter(Mandatory)][string]$Path, [string]$Answer, [double]$TimeoutMinutes = 20)
    if (-not (Test-Path -LiteralPath $Path)) { Write-Log "Not found: $Path" 'Warn'; return $false }
    $cmd = "$env:windir\System32\cmd.exe"
    if ($PSBoundParameters.ContainsKey('Answer')) {
        $line = if ($Answer) { '/c "echo {0}| "{1}""' -f $Answer, $Path } else { '/c ""{0}" < nul"' -f $Path }
        $code = Invoke-Program -FilePath $cmd -Arguments $line -Hidden -TimeoutMinutes $TimeoutMinutes
        return $(if ($null -eq $code) { $null } else { $code -eq 0 })
    }
    $ext = [IO.Path]::GetExtension($Path).ToLowerInvariant()
    switch ($ext) {
        '.reg' { $code = Invoke-Program -FilePath "$env:windir\System32\reg.exe" -Arguments ('import "{0}"' -f $Path) -Hidden }
        '.ps1' { $code = Invoke-Program -FilePath "$PSHOME\powershell.exe" -Arguments ('-NoProfile -ExecutionPolicy Bypass -File "{0}"' -f $Path) -TimeoutMinutes $TimeoutMinutes }
        default { $code = Invoke-Program -FilePath $cmd -Arguments ('/c ""{0}""' -f $Path) -TimeoutMinutes $TimeoutMinutes }
    }
    return $(if ($null -eq $code) { $null } else { $code -eq 0 })
}

# The window of a program that process -Id has started (an installer, say), if one is open: brought to the front. Returns its title.
function Show-ChildWindow {
    param([Parameter(Mandatory)][int]$Id)
    $all = @(Get-CimInstance Win32_Process -Property ProcessId, ParentProcessId -ErrorAction SilentlyContinue)
    $ids = New-Object System.Collections.Generic.List[int]
    $ids.Add($Id)
    for ($i = 0; $i -lt $ids.Count; $i++) {
        foreach ($p in $all) { if ([int]$p.ParentProcessId -eq $ids[$i] -and -not $ids.Contains([int]$p.ProcessId)) { $ids.Add([int]$p.ProcessId) } }
    }
    $w = Get-Process -ErrorAction SilentlyContinue | Where-Object { $_.Id -ne $Id -and $ids.Contains($_.Id) -and $_.MainWindowTitle } | Select-Object -First 1
    if (-not $w) { return '' }
    try { [void](New-Object -ComObject WScript.Shell).AppActivate($w.Id) } catch {}
    return [string]$w.MainWindowTitle
}

# Runs a command line as the signed-in user with that user's normal rights, for apps that install into the user's own
# profile (Spotify). Uses a one-shot scheduled task. Returns the exit code, or $null if it is still running after the
# timeout; throws when Windows doesn't start the task.
# FoxOS signs in with the built-in Administrator account, which has no "normal" rights: there the command still runs as
# administrator, and winget still refuses packages that don't allow that (0x8A150056, e.g. Spotify.Spotify).
# -NoWait: only start it (a program that stays open), without its output.
function Invoke-AsLoggedOnUser {
    param([Parameter(Mandatory)][string]$CommandLine, [double]$TimeoutMinutes = 30, [switch]$NoWait)
    if ($script:IsDryRun) { Write-Log "would run (as the signed-in user): $CommandLine" 'Dry'; return 0 }
    $user = (Get-CimInstance Win32_ComputerSystem).UserName
    if (-not $user) { $user = "$env:USERDOMAIN\$env:USERNAME" }
    $name = 'PostInstall_AsUser_' + [guid]::NewGuid().ToString('N').Substring(0, 8)
    $log = Join-Path $env:PUBLIC "$name.log"
    Write-Log "Running as ${user}: $CommandLine"
    # /s /c "...": cmd removes just the outer quotes, so the command line can hold quoted paths.
    $action = New-ScheduledTaskAction -Execute "$env:windir\System32\cmd.exe" -Argument $(if ($NoWait) { '/s /c "start "" {0}"' -f $CommandLine } else { '/s /c "{0} > "{1}" 2>&1"' -f $CommandLine, $log })
    $principal = New-ScheduledTaskPrincipal -UserId $user -LogonType Interactive -RunLevel Limited
    # Windows would stop the installer at the time limit, so that is far above the time this function waits.
    $settings = New-ScheduledTaskSettingsSet -AllowStartIfOnBatteries -DontStopIfGoingOnBatteries -ExecutionTimeLimit (New-TimeSpan -Hours 3)
    Register-ScheduledTask -TaskName $name -Action $action -Principal $principal -Settings $settings -Force -ErrorAction Stop | Out-Null
    try {
        Start-ScheduledTask -TaskName $name -ErrorAction Stop
        $deadline = (Get-Date).AddMinutes($TimeoutMinutes)
        Start-Sleep -Seconds 3
        if ($NoWait) { return 0 }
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

# Opens a web page, a folder or a file with the program this account has for it. Started from here, that program would get administrator rights, and
# on a normal account any program can change which one it is. So there Windows Explorer opens it, as if the customer had clicked on it.
function Open-ForUser {
    param([Parameter(Mandatory)][string]$What)
    if (Test-AlwaysAdmin) { Start-Process $What } else { Start-Process -FilePath "$env:windir\explorer.exe" -ArgumentList ('"{0}"' -f $What) }
}

function Open-Url {
    param([Parameter(Mandatory)][string]$Url)
    if ($script:IsDryRun) { Write-Log "would open $Url" 'Dry'; return }
    try { Open-ForUser $Url } catch { Write-Log "Could not open $Url : $($_.Exception.Message)" 'Warn' }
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

# FoxOS keeps the folders a second time: in C:\Users\Default\Desktop, which every new user's Desktop is made from. PostInstall.ps1 puts
# that folder in here, and what somebody has deleted from the Desktop folder ("2. Tweaking", say) is then taken from there.
$script:DesktopSpare = ''
function Get-DesktopRoots { return @($script:DesktopDir, $script:DesktopSpare | Where-Object { $_ } | Select-Object -Unique) }

# Returns the first file under <DesktopRoot>\<Folder> matching -Filter (wildcards allowed in Filter only).
function Find-DesktopFile {
    param([string]$Folder = '', [Parameter(Mandatory)][string]$Filter, [switch]$Recurse)
    foreach ($root in Get-DesktopRoots) {
        $dir = if ($Folder) { Join-Path $root $Folder } else { $root }
        if (-not (Test-Path -LiteralPath $dir)) { continue }
        $f = Get-ChildItem -LiteralPath $dir -Filter $Filter -File -Recurse:$Recurse -ErrorAction SilentlyContinue |
            Sort-Object LastWriteTime -Descending | Select-Object -First 1
        if ($f) { return $f.FullName }
    }
    return $null
}

# ---------------------------------------------------------------- Store apps

# Windows services that "tweaked" Windows often have switched off, by what doesn't work without them.
# Without the first two Windows can neither install nor list Store apps. winget is one itself: it can't install anything then.
$script:AppServices = 'AppXSvc', 'StateRepository'
# Without one of these the Microsoft Store can't install anything (measured one by one on Windows 11, build 26300): winget gives an error,
# or waits for it forever (ClipSVC). They are not switched on for a moment either: Windows then turns Windows Update on again by itself,
# which the owner may have switched off on purpose.
$script:StoreServices = 'ClipSVC', 'InstallService', 'LicenseManager', 'StorSvc', 'DoSvc'
$script:AppServiceState = $null   # what Get-AppServiceState found, once per run

# Which of these services are switched off? (4: disabled)
function Get-OffServices {
    param([Parameter(Mandatory)][string[]]$Names)
    return @($Names | Where-Object { (Get-ItemProperty -LiteralPath "HKLM:\SYSTEM\CurrentControlSet\Services\$_" -ErrorAction SilentlyContinue).Start -eq 4 })
}

# "the Windows service Windows Update (wuauserv) is switched off": with the names that Windows' list of services shows.
function Get-OffText {
    param([Parameter(Mandatory)][string[]]$Names)
    $all = @(foreach ($n in $Names) {
            $title = [string](Get-Service -Name $n -ErrorAction SilentlyContinue).DisplayName
            if (-not $title) { $n } elseif ($title -match [regex]::Escape($n)) { $title } else { "$title ($n)" }
        })
    return $(if ($all.Count -eq 1) { "the Windows service $($all[0]) is switched off" } else { "these Windows services are switched off: $($all -join ', ')" })
}

# Can Windows install and list Store apps, and with that: does winget work? Problem: '' or why not. Off: which of the services are switched
# off. None of them although there is a problem: they are on again, but that only counts after a restart. Some without a problem: a tweak
# has only just been run, and the service still works until it stops by itself or the PC restarts.
function Get-AppServiceState {
    if ($script:AppServiceState) { return $script:AppServiceState }
    $state = [pscustomobject]@{ Problem = ''; Off = @(Get-OffServices $script:AppServices) }
    # -ErrorAction SilentlyContinue doesn't help here: with the service off the command stops with an error whatever it is told.
    try { [void](Get-AppxPackage -Name 'Microsoft.WindowsStore' -ErrorAction Stop) }
    catch {
        if ($state.Off) { $state.Problem = Get-OffText $state.Off }
        elseif ('{0:X8}' -f $_.Exception.HResult -in '80070422', '8007042C') {   # "the service is disabled", "a service it depends on can't start"
            $state.Problem = 'a Windows service for apps (AppXSVC) only starts again after a restart of the PC'
        }
    }
    $script:AppServiceState = $state
    return $state
}

# Can the Microsoft Store install apps? '' or why not.
function Get-StoreProblem {
    $problem = (Get-AppServiceState).Problem
    if ($problem) { return $problem }
    $off = @(Get-OffServices $script:StoreServices)
    return $(if ($off) { Get-OffText $off } else { '' })
}

# Switches services on again (3: Windows starts them when it needs them). It takes a restart: Windows lets no administrator change these
# while it runs, so they are changed in the registry, where it only looks when it starts. Throws when that didn't work.
function Enable-OffServices {
    param([Parameter(Mandatory)][string[]]$Names)
    foreach ($n in $Names) {
        Set-ItemProperty -LiteralPath "HKLM:\SYSTEM\CurrentControlSet\Services\$n" -Name 'Start' -Value 3 -Type DWord -ErrorAction Stop
        if (Get-OffServices $n) { throw "$n is still switched off" }
        Write-Log "The Windows service $n is on again after the restart" 'Ok'
    }
}

# The names of the Store apps this Windows account has. When Windows can't list them, from its registry: the same apps are in there,
# but also what updates and removals have left behind, so only those whose folder is still there count. (Only the names, and only to
# recognize an app: every program of the account can write there, so nothing may be started from a folder that is named there.)
function Get-StoreApps {
    param([string]$Name = '*')
    if (-not (Get-AppServiceState).Problem) {
        try { return @(Get-AppxPackage -Name $Name -ErrorAction Stop | ForEach-Object { [string]$_.Name }) }
        catch { }   # broken in another way: the registry may still know them
    }
    $list = 'HKCU:\Software\Classes\Local Settings\Software\Microsoft\Windows\CurrentVersion\AppModel\Repository\Packages'
    return @(foreach ($k in @(Get-ChildItem -LiteralPath $list -ErrorAction SilentlyContinue)) {
            $n = ($k.PSChildName -split '_')[0]   # Microsoft.DesktopAppInstaller_1.29.380.0_x64__8wekyb3d8bbwe
            $folder = [string]$k.GetValue('PackageRootFolder')
            if ($n -like $Name -and $folder -and (Test-Path -LiteralPath $folder)) { $n }
        })
}

# ---------------------------------------------------------------- winget

$script:WingetExe = $null

# On a normal account, winget is only started from the folder of its package, which nobody but Windows can change. The winget.exe that the search path
# finds lies in the account's own AppData folder: any program could put another one there, which would get administrator rights from this app.
# Where every program has those anyway (FoxOS), that one is as good as any. (Windows is asked for the folder each time, in 10 ms: the Store
# likes to update winget soon after Windows was installed, so in the middle of a run, and then the folder is another one.)
function Get-WingetPath {
    $always = Test-AlwaysAdmin
    if ($always) {
        if ($script:WingetExe -and (Test-Path -LiteralPath $script:WingetExe)) { return $script:WingetExe }
        $c = Get-Command winget.exe -ErrorAction SilentlyContinue
        if ($c) { $script:WingetExe = $c.Source; return $script:WingetExe }
        $alias = Join-Path $env:LOCALAPPDATA 'Microsoft\WindowsApps\winget.exe'
        if (Test-Path -LiteralPath $alias) { $script:WingetExe = $alias; return $alias }
    }
    $pkg = try { Get-AppxPackage -Name 'Microsoft.DesktopAppInstaller' -ErrorAction Stop | Sort-Object { [version]$_.Version } -Descending | Select-Object -First 1 } catch { $null }
    if ($pkg -and $pkg.InstallLocation) {
        $exe = Join-Path $pkg.InstallLocation 'winget.exe'
        if ((Test-Path -LiteralPath $exe) -and ($always -or (Test-AdminOnlyFolder -Path $pkg.InstallLocation))) { if ($always) { $script:WingetExe = $exe }; return $exe }
    }
    return $null
}

# Makes sure winget exists and can work. Tries re-registering App Installer first, then installs it from GitHub.
function Initialize-Winget {
    if ((Get-AppServiceState).Problem) { return $false }   # it may be there, but it couldn't install anything
    if (Get-WingetPath) { return $true }
    if ($script:IsDryRun) { Write-Log "winget not found - would register Windows' App Installer, or install it from GitHub" 'Dry'; return $true }
    Write-Log 'winget not found - trying to register App Installer...' 'Warn'
    try { Add-AppxPackage -RegisterByFamilyName -MainPackage Microsoft.DesktopAppInstaller_8wekyb3d8bbwe -ErrorAction Stop } catch {}
    if (Get-WingetPath) { return $true }

    Write-Log 'Installing winget (App Installer) from github.com/microsoft/winget-cli ...'
    try {
        $rel = Get-GitHubRelease -Repo 'microsoft/winget-cli'
        $dl = Join-Path $script:WorkRoot 'Downloads\winget'
        # What it needs comes first, then App Installer itself.
        foreach ($name in 'DesktopAppInstaller_Dependencies.zip', '*.msixbundle') {
            $asset = @($rel.assets | Where-Object { $_.name -like $name })[0]
            if (-not $asset) { if ($name -like '*.zip') { continue } else { throw "release $($rel.tag_name) has no $name" } }
            $sha = Get-DigestSha256 $asset.digest
            if (-not $sha) { throw "GitHub gives no SHA-256 for $($asset.name), so the download can't be checked" }
            $file = Save-WebFile -Url $asset.browser_download_url -Destination (Join-Path $dl $asset.name) -Sha256 $sha
            Assert-FileHash -Path $file -Sha256 $sha -From 'GitHub'
            if ($name -notlike '*.zip') {
                Assert-FileSignedBy -Path $file -Signer '^Microsoft Corporation$'
                Add-AppxPackage -Path $file -ErrorAction Stop
                continue
            }
            $depDir = Join-Path $dl 'deps'
            if (Test-Path -LiteralPath $depDir) { Remove-Item -LiteralPath $depDir -Recurse -Force }
            Expand-Archive -LiteralPath $file -DestinationPath $depDir -Force
            $arch = if ([Environment]::Is64BitOperatingSystem) { 'x64' } else { 'x86' }
            foreach ($p in Get-ChildItem -LiteralPath $depDir -Recurse -File | Where-Object { $_.Extension -in '.appx', '.msix' -and $_.FullName -match "\\$arch\\" }) {
                try { Assert-FileSignedBy -Path $p.FullName -Signer '^Microsoft '; Add-AppxPackage -Path $p.FullName -ErrorAction Stop } catch { Write-Log "Dependency $($p.Name): $($_.Exception.Message)" 'Warn' }
            }
        }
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

# winget's exit codes in plain words, with what to do about it. For all others winget explains itself.
$script:WingetErrorText = @{
    '80070422' = 'a Windows service it needs is switched off'
    '80073CFC' = "Windows couldn't start winget - a Windows service it needs may be switched off"
    '8A150006' = "its installer didn't start - restart the PC and try again"
    '8A150008' = "the download didn't work - check the internet connection and try again"
    '8A15000F' = "winget couldn't load its list of apps - restart the PC and try again"
    '8A150010' = 'there is no version of it for this PC'
    '8A150011' = "its maker has just changed the file and winget doesn't know the new one yet - try again in a day or two"
    '8A150014' = "winget doesn't have this app any more"
    '8A150045' = "winget couldn't load its list of apps - check the internet connection and try again"
    '8A150056' = 'its installer refuses to run as administrator'
    '8A15005F' = 'winget has to be told an install folder for it'
    '8A15007D' = "winget doesn't install it with administrator rights any more (since version 1.30) - get it from its website"
    '8A150101' = 'it is running - close it and try again'
    '8A150102' = 'another installation was still running - try again in a few minutes'
    '8A150103' = 'some of its files are in use - close it and try again'
    '8A150105' = 'the drive is full'
    '8A150107' = 'there was no internet connection'
    '8A15010A' = 'the PC has to be restarted first'
    '8A15010C' = 'the installation was cancelled'
    '80190193' = 'its download server refused'
    '80190194' = "its download isn't online any more"
    '80072EE2' = "the download server didn't answer in time - try again"
    '80072EE7' = "the download server wasn't found - check the internet connection"
    '80072EFD' = "the download server can't be reached - check the internet connection"
}

function Get-WingetErrorText {
    param([Parameter(Mandatory)][int]$Code)
    $hex = '{0:X8}' -f $Code
    $text = $script:WingetErrorText[$hex]
    if (-not $text) {
        try {
            $said = @(& (Get-WingetPath) error "0x$hex" 2>$null | ForEach-Object { "$_".Trim() } | Where-Object { $_ })
            if ($said.Count -gt 1 -and $said[0] -match '^0x') { $text = $said[$said.Count - 1].TrimEnd('.') }
        } catch {}
    }
    return $(if ($text) { "$text (winget 0x$hex)" } else { "winget 0x$hex" })
}

# Windows Installer's exit codes in plain words; other installers' numbers can mean anything.
function Get-InstallerErrorText {
    param([Parameter(Mandatory)][int]$Code)
    $text = switch ($Code) {
        1602 { 'it was cancelled' }
        1603 { 'its installer reported an error - restart the PC and try again' }
        1618 { 'another installation was still running - try again in a few minutes' }
        1633 { "it isn't made for this PC" }
        1638 { 'another version of it is already installed' }
    }
    return $(if ($text) { "$text (installer exit code $Code)" } else { "installer exit code $Code" })
}

# Installs one package. Returns $true on success (or already installed).
# -Custom: extra installer arguments added to winget's own (winget --custom), e.g. MSI properties.
# -Location: install folder, for packages that insist on being told one (Battle.net).
# -App: the entry of apps.json. winget calls it a success as soon as an installer ends, even when that only opened a window that
# waits for clicks (Razer), so for these the app has to be there afterwards.
# An installer that is still not done after -TimeoutMinutes is stopped: winget installs one at a time, so the rest would wait for it.
function Install-WingetPackage {
    param(
        [Parameter(Mandatory)][string]$Id,
        [string]$Name = $Id,
        [string]$Source = 'winget',
        [string]$Scope,
        [string]$Custom,
        [string]$Location,
        $App,
        [double]$TimeoutMinutes = 30
    )
    $url = if ($App) { [string]$App.Url } else { '' }
    # Not even tried when winget can't work, or when it would wait forever for the Store's license service. (From the Microsoft Store, IDs
    # with a 9 are Store apps, the others ordinary installers.)
    $storeApp = $Source -eq 'msstore' -and $Id -like '9*'
    $problem = if ($storeApp -and @(Get-OffServices 'ClipSVC').Count) { Get-StoreProblem } else { (Get-AppServiceState).Problem }
    if ($problem) {
        if ($App -and @(Get-InstalledApps -Apps @($App)).Count) { Add-Result -Task $Name -Status Skipped -Detail 'already installed'; return $true }
        Add-Result -Task $Name -Status Failed -Detail "winget can't install it: $problem" -Url $url
        return $false
    }
    $w = Get-WingetPath
    if (-not $w -and -not $script:IsDryRun) { Add-Result -Task $Name -Status Failed -Detail 'winget is not available' -Url $url; return $false }   # (a dry run would have installed it: Initialize-Winget)
    # An app that has to have a certain version (MinVersion) isn't there yet when it is older: winget updates it then.
    $min = [string]$App.MinVersion
    $have = Test-WingetInstalled -Id $Id
    if ($(if ($min) { @(Get-InstalledApps -Apps @($App)).Count } else { $have })) { Add-Result -Task $Name -Status Skipped -Detail 'already installed'; return $true }

    $wargs = @('install', '--id', $Id, '--exact', '--source', $Source,
        '--accept-package-agreements', '--accept-source-agreements', '--disable-interactivity')
    if ($Source -eq 'winget') { $wargs += '--silent' }
    if ($Scope) { $wargs += @('--scope', $Scope) }
    if ($Location) { $wargs += @('--location', ('"{0}"' -f [Environment]::ExpandEnvironmentVariables($Location))) }
    if ($Custom) { $wargs += @('--custom', $(if ($Custom -match '\s') { '"' + $Custom + '"' } else { $Custom })) }

    Write-Log "Installing $Name ($Id)" 'Step'
    if ($script:IsDryRun) { Write-Log "would run: winget $($wargs -join ' ')" 'Dry'; Add-Result -Task $Name -Status OK -Detail 'dry run'; return $true }

    $p = Start-Process -FilePath $w -ArgumentList $wargs -NoNewWindow -PassThru
    $null = $p.Handle
    $sw = [Diagnostics.Stopwatch]::StartNew()
    $told = $false
    while (-not $p.WaitForExit(3000)) {
        if (-not $told -and $sw.Elapsed.TotalSeconds -ge 90) {
            $told = $true
            $title = Show-ChildWindow -Id $p.Id
            if ($title) { Write-Log "$Name has a window open ('$title'): if it asks something, please answer it." 'Warn' }
        }
        if ($sw.Elapsed.TotalMinutes -ge $TimeoutMinutes) {
            & "$env:windir\System32\taskkill.exe" /PID $p.Id /T /F 2>&1 | Out-Null
            Add-Result -Task $Name -Status Failed -Detail "stopped after $TimeoutMinutes minutes: its installer was waiting for something, or the download was too slow" -Url $url
            return $false
        }
    }
    $code = $p.ExitCode

    if ($code -eq 0 -and $App -and -not (Confirm-AppInstalled -App $App)) {
        $script:NotThereYet.Add($App)
        $why = if ($App.Clicks) { 'its installer is open now and needs your clicks' } else { "winget is done, but $Name isn't among the installed apps - look for an installer window that is still open" }
        Add-Result -Task $Name -Status Manual -Detail $why -Url $url
        Add-ManualStep -Title "Finish installing $Name" -Task $Name -Url $url -Note $(if ($App.Clicks) { 'click through its installer; if you closed it, get it here' } else { $why })
        return $false
    }
    if ($code -eq 0) { Add-Result -Task $Name -Status OK; return $true }
    if ($min -and $have -and $script:WingetAlreadyInstalled -contains $code) { Add-Result -Task $Name -Status Failed -Detail "an older version is installed and winget has nothing newer: version $min or later is needed" -Url $url; return $false }
    if ($script:WingetAlreadyInstalled -contains $code) { Add-Result -Task $Name -Status Skipped -Detail 'already installed'; return $true }
    if ($script:WingetRebootCodes -contains $code) { $script:RebootNeeded = $true; Add-Result -Task $Name -Status OK -Detail 'reboot required'; return $true }
    $off = if ($storeApp) { Get-StoreProblem } else { '' }
    Add-Result -Task $Name -Status Failed -Detail $(if ($off) { "winget can't install it: $off" } else { Get-WingetErrorText -Code $code }) -Url $url
    return $false
}
