# The real download code against a small web server on this PC. The other tests replace these functions, but if they broke, no copy
# out there could ever fetch another update.
. "$PSScriptRoot\lib\TestHelpers.ps1" -Name 'download'
$W = $script:Tmp

# ---------------- the server
$probe = New-Object Net.Sockets.TcpListener([Net.IPAddress]::Loopback, 0); $probe.Start(); $port = $probe.LocalEndpoint.Port; $probe.Stop()
$site = "http://localhost:$port"
$data = New-Object byte[] 3000000; (New-Object Random(7)).NextBytes($data)
$seen = [Collections.ArrayList]::Synchronized((New-Object Collections.ArrayList))
$listener = New-Object Net.HttpListener; $listener.Prefixes.Add("$site/"); $listener.Start()
$server = [powershell]::Create()
[void]$server.AddScript({
        param($Listener, [byte[]]$Data, $Seen)
        while ($Listener.IsListening) {
            try { $c = $Listener.GetContext() } catch { break }
            $q = $c.Request; $r = $c.Response; $range = [string]$q.Headers['Range']
            [void]$Seen.Add("$($q.Url.AbsolutePath) $range|$($q.UserAgent)")
            try {
                $r.ContentType = 'application/octet-stream'
                switch ($q.Url.AbsolutePath) {
                    '/api' { $r.ContentType = 'application/json'; $b = [Text.Encoding]::UTF8.GetBytes('{ "tag_name": "v9.9.9", "name": "Gr' + [char]0xFC + [char]0xDF + 'e" }') }
                    '/page' { $r.ContentType = 'text/html; charset=utf-8'; $b = [Text.Encoding]::UTF8.GetBytes('<html>please log in</html>') }
                    '/cut.zip' { $r.ContentLength64 = $Data.Length; $r.OutputStream.Write($Data, 0, 1000000); $r.OutputStream.Flush(); Start-Sleep -Milliseconds 300; $r.Abort(); continue }
                    '/file.zip' {
                        $b = $Data
                        if ($range -match '^bytes=(\d+)-$') {
                            $from = [int]$Matches[1]
                            if ($from -ge $Data.Length) { $r.StatusCode = 416; $b = New-Object byte[] 0 }
                            else { $r.StatusCode = 206; $r.Headers['Content-Range'] = "bytes $from-$($Data.Length - 1)/$($Data.Length)"; $b = New-Object byte[] ($Data.Length - $from); [Array]::Copy($Data, $from, $b, 0, $b.Length) }
                        }
                    }
                    '/busy.zip' { $r.StatusCode = 503; $b = New-Object byte[] 0 }
                    '/moved.zip' { $r.Redirect('/file.zip'); $b = New-Object byte[] 0 }
                    default { $r.StatusCode = 404; $b = New-Object byte[] 0 }
                }
                $r.ContentLength64 = $b.Length; if ($q.HttpMethod -ne 'HEAD') { $r.OutputStream.Write($b, 0, $b.Length) }; $r.Close()
            } catch { try { $r.Abort() } catch {} }
        }
    }).AddArgument($listener).AddArgument($data).AddArgument($seen)
$run = $server.BeginInvoke()

function Same { param($File) return (Test-Path -LiteralPath $File) -and [Convert]::ToBase64String([Security.Cryptography.SHA256]::Create().ComputeHash([IO.File]::ReadAllBytes($File))) -eq [Convert]::ToBase64String([Security.Cryptography.SHA256]::Create().ComputeHash($data)) }
function Fetch { param($Path, $File) try { return [string](Save-WebFile -Url "$site$Path" -Destination $File 6>$null) } catch { return "threw: $($_.Exception.Message)" } }
try {
    $j = Get-WebJson -Url "$site/api"
    Is 'an answer in JSON, umlauts included' "$($j.tag_name) $($j.name)" "v9.9.9 Gr$([char]0xFC)$([char]0xDF)e"
    $f = "$W\deep\down\a.zip"
    Is 'a file: its path comes back' (Fetch '/file.zip' $f) $f
    Ok '... every byte is right, and only its SHA-256 lies next to it' ((Same $f) -and (@(Get-ChildItem -LiteralPath (Split-Path $f) | Sort-Object Name | ForEach-Object Name) -join ' ') -eq 'a.zip a.zip.sha256' -and (Get-Content -LiteralPath "$f.sha256") -eq (Get-FileHash -LiteralPath $f).Hash)
    Ok 'servers see a browser, not PowerShell' ($seen[0] -match '\|Mozilla/5\.0 .*Chrome/')
    $n = $seen.Count; [void](Fetch '/file.zip' $f); Is 'a file that is there already is not fetched again' $seen.Count $n
    $b = [IO.File]::ReadAllBytes($f); $b[1000] = $b[1000] -bxor 1; [IO.File]::WriteAllBytes($f, $b); [void](Fetch '/file.zip' $f)
    Ok 'one that has changed since is fetched again' ($seen.Count -eq $n + 1 -and (Same $f))
    Remove-Item -LiteralPath "$f.sha256"; [void](Fetch '/file.zip' $f); Ok 'so is one nobody knows the SHA-256 of' ($seen.Count -eq $n + 2 -and (Same $f))
    [IO.File]::WriteAllText($f, 'something else'); $asked = $seen.Count; $script:IsDryRun = $true; [void](Fetch '/file.zip' $f); $script:IsDryRun = $false; $asked = $seen.Count - $asked
    $script:IsDryRun = $false; $right = [BitConverter]::ToString([Security.Cryptography.SHA256]::Create().ComputeHash($data)).Replace('-', ''); $c = $seen.Count
    $g = "$W\known.zip"; [IO.File]::WriteAllBytes($g, $data); [void](Save-WebFile -Url "$site/file.zip" -Destination $g -Sha256 $right 6>$null); Ok 'one that is what its publisher names is used, whoever downloaded it' ($seen.Count -eq $c)
    [IO.File]::WriteAllText($g, 'last month'); Set-Content -LiteralPath "$g.sha256" -Value (Get-FileHash -LiteralPath $g).Hash; [void](Save-WebFile -Url "$site/file.zip" -Destination $g -Sha256 $right 6>$null); Ok 'an older one under the same name is fetched again' ($seen.Count -eq $c + 1 -and (Same $g))
    Ok 'a dry run leaves it as it is' ($asked -eq 0 -and [IO.File]::ReadAllText($f) -eq 'something else')
    Ok 'an address that leads somewhere else' ((Fetch '/moved.zip' "$W\b.zip") -and (Same "$W\b.zip"))
    $r = Fetch '/cut.zip' "$W\c.zip"
    Ok 'cut off in the middle: an error, no file that looks complete' ($r -like 'threw: *' -and -not (Test-Path -LiteralPath "$W\c.zip") -and (Get-Item -LiteralPath "$W\c.zip.part").Length -gt 0)
    $have = (Get-Item -LiteralPath "$W\c.zip.part").Length; [void](Fetch '/file.zip' "$W\c.zip")
    Ok '... the next try goes on where it stopped' ((Same "$W\c.zip") -and @($seen -like "/file.zip bytes=$have-|*").Count -eq 1)
    [IO.File]::WriteAllBytes("$W\d.zip.part", (New-Object byte[] 4000000)); $r = Fetch '/file.zip' "$W\d.zip"
    Ok 'a leftover that does not fit is thrown away' ($r -like 'threw: *' -and -not (Test-Path -LiteralPath "$W\d.zip.part") -and (Fetch '/file.zip' "$W\d.zip") -and (Same "$W\d.zip"))
    $r = Fetch '/page' "$W\e.zip"; Ok 'a web page instead of a file' ($r -like 'threw: *web page*' -and -not (Test-Path -LiteralPath "$W\e.zip"))
    Is 'which of these files exist' ((Get-ExistingWebFiles -Urls "$site/nothing", "$site/file.zip", "$site/page", "$site/busy.zip") -join ' ') "$site/file.zip"
    Is 'none of them' (@(Get-ExistingWebFiles -Urls "$site/nothing", "$site/page").Count) 0
    Is 'a server that refuses is not one without the file' $(try { Get-ExistingWebFiles -Urls "$site/nothing", "$site/busy.zip" } catch { $_.Exception.Message }) 'localhost refuses to answer right now (503)'
    $r = Fetch '/nothing' "$W\f.zip"; Ok 'not there' ($r -like 'threw: *404*' -and -not (Test-Path -LiteralPath "$W\f.zip"))
} catch { Ok "the download code broke off: $_" $false } finally { $listener.Stop(); $listener.Close(); $server.Dispose() }

# ---------------- is there an internet connection?
function Invoke-WebRequest { param($Uri, [switch]$UseBasicParsing, $TimeoutSec) $a = $script:Web | Where-Object { $Uri -match $_[0] } | Select-Object -First 1; if (-not $a) { throw 'no connection' }; return [pscustomobject]@{ Content = $a[1] } }
$script:Web = @(, @('msftconnecttest', 'Microsoft Connect Test')); Is 'internet: yes' (Test-Internet) $true
$script:Web = @(, @('google', '')); Is 'internet: Microsoft blocked, Google answers' (Test-Internet) $true
$script:Web = @(, @('msftconnecttest', '<html>hotel login</html>')); Is 'internet: a login page' (Test-Internet) $false
$script:Web = @(); Is 'internet: no' (Test-Internet) $false

Complete-Tests
