<#
.SYNOPSIS
    Runs all tests, several at once: about half a minute. Nothing is installed and nothing outside TEMP is written.

.PARAMETER Only
    Just the tests whose name matches this, such as Update or 'Drivers|Catalog'.

.PARAMETER Culture
    Region settings to run them with, such as tr-TR or de-DE (default: those of this PC).

.PARAMETER AtOnce
    How many run at the same time.

.EXAMPLE
    powershell -ExecutionPolicy Bypass -File tests\Run-Tests.ps1
#>
param([string]$Only = '', [string]$Culture = '', [int]$AtOnce = [math]::Max(2, [math]::Min(8, [Environment]::ProcessorCount - 2)))
$repo = Split-Path $PSScriptRoot -Parent
$env:FOXOS_TEST_CULTURE = $Culture   # read by lib\TestHelpers.ps1
$todo = New-Object Collections.Generic.Queue[object]
foreach ($f in Get-ChildItem -LiteralPath $PSScriptRoot -Filter *.Tests.ps1 | Sort-Object Name) {
    $name = $f.Name -replace '\.Tests\.ps1$'
    if ($name -ne 'OldVersions') { $todo.Enqueue([pscustomobject]@{ Name = $name; File = $f.FullName; Args = '' }); continue }
    # One run for each published version that updates itself.
    $tags = @(& git.exe -C $repo tag --list 'v*' 2>$null | Where-Object { $_ -match '^v\d+\.\d+\.\d+$' -and [version]$_.Substring(1) -ge [version]'1.2.0' })
    if (-not $tags) { Write-Host 'OldVersions   skipped: no release tags here (needs a git checkout with its tags)' -ForegroundColor Yellow }
    foreach ($t in $tags) { $todo.Enqueue([pscustomobject]@{ Name = "OldVersions $t"; File = $f.FullName; Args = "-Version $t" }) }
}
$logs = Join-Path ([IO.Path]::GetTempPath()) "foxos-tests\logs-$PID"
[void][IO.Directory]::CreateDirectory($logs)
$running = New-Object Collections.Generic.List[object]; $failed = New-Object Collections.Generic.List[string]; $checks = 0; $count = 0
$sw = [Diagnostics.Stopwatch]::StartNew()
while ($todo.Count -or $running.Count) {
    while ($todo.Count -and $running.Count -lt $AtOnce) {
        $t = $todo.Dequeue(); if ($Only -and $t.Name -notmatch $Only) { continue }
        $log = Join-Path $logs "$($t.Name).txt"
        $p = Start-Process powershell.exe -PassThru -WindowStyle Hidden -RedirectStandardOutput $log -RedirectStandardError "$log.err" -ArgumentList "-NoProfile -ExecutionPolicy Bypass -File `"$($t.File)`" $($t.Args)"
        $null = $p.Handle   # keeps the exit code readable
        $running.Add([pscustomobject]@{ Name = $t.Name; Process = $p; Log = $log; Clock = [Diagnostics.Stopwatch]::StartNew() })
    }
    Start-Sleep -Milliseconds 200
    foreach ($r in @($running | Where-Object { $_.Process.HasExited -or $_.Clock.Elapsed.TotalMinutes -gt 5 })) {
        [void]$running.Remove($r); $count++
        $late = -not $r.Process.HasExited
        if ($late) { & taskkill.exe /PID $r.Process.Id /T /F 2>&1 | Out-Null }
        $out = @(Get-Content -LiteralPath $r.Log -ErrorAction SilentlyContinue)
        # Its last line is "12 ok, 0 failed"; without it the test broke off. An error nobody expected counts too.
        $sum = [regex]::Match("$($out | Select-Object -Last 1)", '^(\d+) ok, (\d+) failed$')
        $err = "$(Get-Content -LiteralPath "$($r.Log).err" -Raw -ErrorAction SilentlyContinue)".Trim()
        $good = -not $late -and $sum.Success -and $sum.Groups[2].Value -eq '0' -and -not $err -and $r.Process.ExitCode -eq 0
        if ($sum.Success) { $checks += [int]$sum.Groups[1].Value }
        Write-Host ('{0,-20} {1,-22} {2,3} s' -f $r.Name, $(if ($late) { 'stopped after 5 minutes' } elseif ($sum.Success) { $sum.Value } else { 'broke off' }), [int]$r.Clock.Elapsed.TotalSeconds) -ForegroundColor $(if ($good) { 'Green' } else { 'Red' })
        if (-not $good) { $failed.Add($r.Name); $out | Select-Object -Last 40 | ForEach-Object { Write-Host "    $_" }; if ($err) { Write-Host "    $err" } }
    }
}
Remove-Item -LiteralPath $logs -Recurse -Force -ErrorAction SilentlyContinue
Write-Host ''
if (-not $count) { Write-Host 'No test has that name.' -ForegroundColor Red; exit 1 }
if ($failed.Count) { Write-Host "$($failed.Count) of $count tests failed: $($failed -join ', ')" -ForegroundColor Red; exit 1 }
Write-Host "All $count tests passed ($checks checks, $([int]$sw.Elapsed.TotalSeconds) s$(if ($Culture) { ", region $Culture" }))." -ForegroundColor Green
exit 0
