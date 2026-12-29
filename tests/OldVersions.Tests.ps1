# Every version that updates itself (1.2.0 and newer) takes a release made from this working copy: installed, in any folder (from
# 1.3.1 on), and after an update that was cut off (window closed, power lost) after any of its files, on the way forward or while
# the old files were being put back. The old versions come from the release tags. -Version: which one, such as v1.3.0.
param([Parameter(Mandatory)][string]$Version)
. "$PSScriptRoot\lib\TestHelpers.ps1" -Name "old $Version" -NoApp
. "$PSScriptRoot\lib\FakeRelease.ps1"
$W = $script:Tmp
& git.exe -C $script:Repo archive --format=zip --prefix=PostInstall/ -o "$W\old.zip" "${Version}:PostInstall"
if ($LASTEXITCODE) { Ok "git has the tag $Version" $false; Complete-Tests }
New-ReleaseZip "$W\new.zip" '9.9.9'
foreach ($z in 'old', 'new') { [IO.Compression.ZipFile]::ExtractToDirectory("$W\$z.zip", "$W\$z") }
$old = "$W\old\PostInstall"; $new = "$W\new\PostInstall"; $want = Get-Tree $new
$env:ProgramFiles = "$W\PF"; $env:ProgramW6432 = "$W\PF"; $env:ProgramData = "$W\PD"
[void][IO.Directory]::CreateDirectory("$W\PF")

# What the old versions ask for, made up. Their lock against two updates at once gets another name, so that tests can run side by side.
Set-Content -LiteralPath "$W\fakes.ps1" -Encoding ASCII -Value @"
function New-Object { param([string]`$TypeName, `$ArgumentList) if (`$TypeName -eq 'Threading.Mutex') { `$ArgumentList = `$false, 'Local\FoxOS-test-$PID' }; return , (Microsoft.PowerShell.Utility\New-Object -TypeName `$TypeName -ArgumentList `$ArgumentList) }
function Reset-WindowsVariables { }   # (the real one would lead the new version out of this test's folder)
function Test-IsAdmin { return `$true }
function Test-Internet { return `$true }
function Get-WebJson { param(`$Url, `$Headers, `$TimeoutSec) return [pscustomobject]@{ tag_name = 'v9.9.9'; assets = @([pscustomobject]@{ name = 'FoxOS-PostInstall.zip'; digest = 'sha256:$((Get-FileHash -LiteralPath "$W\new.zip").Hash.ToLower())'; browser_download_url = 'https://example.com/x.zip' }) } }
function Save-WebFile { param(`$Url, `$Destination, `$Headers) Copy-Item -LiteralPath '$W\new.zip' -Destination `$Destination; return `$Destination }
"@
# Starts the copy in -Dir: its own main script up to the end of the update, with the above and without really starting the new version.
function Start-Copy {
    param([string]$Dir)
    $t = [IO.File]::ReadAllText("$Dir\PostInstall.ps1")
    $m = [regex]::Match($t, "(?m)^foreach \(\`$lib in 'Common'.*$"); $t = $t.Insert($m.Index + $m.Length, "`r`n. '$W\fakes.ps1'")
    $run = '& (Join-Path $PSHOME ''powershell.exe'') @fwd'
    if (-not $m.Success -or -not $t.Contains($run)) { throw "PostInstall.ps1 of $Version looks different than this test expects" }
    $t = $t.Substring(0, $t.IndexOf("Write-Log 'Detecting hardware...'")).Replace($run, "Write-Output 'NEW VERSION'") + "`r`nWrite-Output 'THIS VERSION'"
    [IO.File]::WriteAllText("$Dir\_start.ps1", $t)
    $ErrorActionPreference = 'Continue'
    $out = @(& "$Dir\_start.ps1" 6>$null 2>$null)
    Remove-Item -LiteralPath "$Dir\_start.ps1" -Force
    return ($out -join ',')
}

# What this version hands over when it starts the new one: a parameter the new one doesn't know would keep it from opening.
$t = [IO.File]::ReadAllText("$old\PostInstall.ps1"); $i = $t.IndexOf("`$fwd = @("); $from = $t.Substring($i, $t.IndexOf("@fwd`r`n", $i) - $i)
$from = $from.Substring($from.IndexOf("'-File'") + 7)
$gives = @([regex]::Matches($from, "'-(\w+)'") | ForEach-Object { $_.Groups[1].Value })
$takes = @([Management.Automation.Language.Parser]::ParseFile("$new\PostInstall.ps1", [ref]$null, [ref]$null).ParamBlock.Parameters | ForEach-Object { $_.Name.VariablePath.UserPath })
Ok "$Version starts the new version with parameters it knows ($($gives -join ', '))" ($gives.Count -ge 5 -and $gives -contains 'NoUpdate' -and -not @($gives | Where-Object { $takes -notcontains $_ }))

$kinds = @(, @('installed', "$W\PF\FoxOS Post-Install"))
if ([version]$Version.TrimStart('v') -ge [version]'1.3.1') { $kinds += , @('in a folder', "$W\Desktop\PostInstall") }
foreach ($k in $kinds) {
    [void][IO.Directory]::CreateDirectory($k[1]); Get-ChildItem -LiteralPath $old | Copy-Item -Destination $k[1] -Recurse
    Set-Content -LiteralPath "$($k[1])\my notes.txt" -Value 'mine'
    Is "$Version $($k[0]): updates itself and starts the new version" (Start-Copy $k[1]) 'NEW VERSION'
    $now = Get-Tree $k[1]
    Ok "$Version $($k[0]): every file is the new one, others stay, nothing is left next to it" (-not (Get-TreeDifference $want $now) -and $now.Count -eq $want.Count + 1 -and @(Get-ChildItem -LiteralPath (Split-Path $k[1]) -Force).Count -eq 1)
    Is "$Version $($k[0]): the next start is up to date" (Start-Copy $k[1]) 'THIS VERSION'
}

# Cut off after each file. 1.3.1 and newer write "updating" into version.txt first, older ones delete it.
$app = $kinds[0][1]
$files = @(Get-ChildItem -LiteralPath $new -Recurse -File -Force | ForEach-Object { $_.FullName.Substring($new.Length + 1) } | Where-Object { $_ -ne 'version.txt' })   # in the order they are copied
$marker = [version]$Version.TrimStart('v') -ge [version]'1.3.1'
$bad = foreach ($way in 'forward', 'back') {
    foreach ($k in 0..$files.Count) {
        Remove-Item -LiteralPath $app -Recurse -Force
        $from, $to = if ($way -eq 'forward') { $old, $new } else { $new, $old }
        Copy-Item -LiteralPath $from -Destination $app -Recurse -Force
        foreach ($f in $files | Select-Object -First $k) {
            if (Test-Path -LiteralPath "$to\$f") { [void][IO.Directory]::CreateDirectory((Split-Path "$app\$f")); Copy-Item -LiteralPath "$to\$f" -Destination "$app\$f" -Force }
        }
        Remove-Item -LiteralPath "$app\version.txt" -Force
        if ($marker) { Set-Content -LiteralPath "$app\version.txt" -Value 'updating' }
        $said = Start-Copy $app
        if ($said -ne 'NEW VERSION' -or (Get-TreeDifference $want (Get-Tree $app))) { "$way after $k files: $said" }
    }
}
Is "$Version cut off after each of $($files.Count) files, both ways: the next start repairs it" (@($bad) -join "`n") ''
Is 'everything stayed in the folder of this test' "$env:ProgramFiles $env:ProgramData" "$W\PF $W\PD"
Complete-Tests
