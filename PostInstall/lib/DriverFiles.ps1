# What a driver package is for: the hardware IDs in its .inf files, read by Windows' own reader - from a zip on a website without
# downloading it, or from an unpacked folder. Loaded by Drivers.ps1.
# Windows PowerShell 5.1 compatible. Keep this file ASCII-only.

# ---------------------------------------------------------------- hardware IDs inside driver packages
# A driver fits a device when one of the package's .inf files lists one of the device's hardware IDs
# (that is how Windows itself picks drivers). Packages are zips on the vendor CDN: we read only the
# zip's directory and the .inf files with HTTP range requests, not the whole download.

$script:MaxInfBytes = 4MB
$script:MaxInfFiles = 120
$script:HwIdCacheVersion = 7   # goes up when more or other things are read, so that kept lists are read again
# Intel Wi-Fi chips the current Intel package no longer supports (7260, 3160, 7265, 3165, 3168, 8260, 8265).
$script:IntelLegacyWifiRx = 'PCI\\VEN_8086&DEV_(08B[1-4]|095[AB]|316[56]|24F[3-6]|24FB|24FD)'

# Reads bytes From..To of a file over HTTP (From < 0: the last -From bytes). Refuses servers that ignore ranges.
function Get-HttpRange {
    param([Parameter(Mandatory)][string]$Url, [long]$From, [long]$To = -1, [hashtable]$Headers = @{})
    $req = [Net.HttpWebRequest]::Create($Url)
    $req.UserAgent = $script:UA
    $req.Timeout = 20000
    $req.ReadWriteTimeout = 30000
    foreach ($k in $Headers.Keys) {
        switch ($k) { 'Referer' { $req.Referer = $Headers[$k] } 'Accept' { $req.Accept = $Headers[$k] } default { $req.Headers[$k] = $Headers[$k] } }
    }
    if ($From -lt 0) { $req.AddRange([long]$From) } else { $req.AddRange([long]$From, [long]$To) }
    $resp = $req.GetResponse()
    try {
        if ([int]$resp.StatusCode -ne 206 -or $resp.Headers['Content-Range'] -notmatch 'bytes (\d+)-(\d+)/(\d+)') {
            $req.Abort()
            throw 'the download server does not allow partial reads'
        }
        $start = [long]$Matches[1]; $total = [long]$Matches[3]
        $ms = New-Object IO.MemoryStream
        $resp.GetResponseStream().CopyTo($ms)
        return [pscustomobject]@{ Bytes = $ms.ToArray(); Start = $start; Total = $total }
    } finally { $resp.Close() }
}

function Copy-ByteRange {
    param([byte[]]$Source, [long]$Offset, [long]$Count)
    $b = New-Object byte[] $Count
    [Array]::Copy($Source, $Offset, $b, 0, $Count)
    return , $b
}

# Lists the .inf files in a remote zip: name, compression, sizes and where their data starts.
function Read-RemoteZipInfList {
    param([Parameter(Mandatory)][string]$Url, [hashtable]$Headers = @{})
    $tail = Get-HttpRange -Url $Url -From (-65600) -Headers $Headers
    $b = $tail.Bytes
    $eocd = -1
    for ($i = $b.Length - 22; $i -ge 0; $i--) {
        if ($b[$i] -eq 0x50 -and $b[$i + 1] -eq 0x4B -and $b[$i + 2] -eq 5 -and $b[$i + 3] -eq 6) { $eocd = $i; break }
    }
    if ($eocd -lt 0) { throw 'the package is not a zip file' }
    $cdSize = [long][BitConverter]::ToUInt32($b, $eocd + 12)
    $cdOff = [long][BitConverter]::ToUInt32($b, $eocd + 16)
    if ($cdOff -eq [uint32]::MaxValue -or $cdSize -eq [uint32]::MaxValue) {
        # Zip64: the real values are in the zip64 end record, found through the locator just before.
        $loc = $eocd - 20
        if ($loc -lt 0 -or [BitConverter]::ToUInt32($b, $loc) -ne 0x07064b50) { throw 'damaged zip64 directory' }
        $z64 = [BitConverter]::ToInt64($b, $loc + 8)
        if ($z64 -ge $tail.Start) { $zb = $b; $p = [int]($z64 - $tail.Start) }
        else { $zb = (Get-HttpRange -Url $Url -From $z64 -To ($z64 + 55) -Headers $Headers).Bytes; $p = 0 }
        if ([BitConverter]::ToUInt32($zb, $p) -ne 0x06064b50) { throw 'damaged zip64 directory' }
        $cdSize = [BitConverter]::ToInt64($zb, $p + 40)
        $cdOff = [BitConverter]::ToInt64($zb, $p + 48)
    }
    if ($cdSize -le 0 -or $cdSize -gt 16MB) { throw "unexpected zip directory size ($cdSize bytes)" }
    if ($cdOff -ge $tail.Start -and ($cdOff + $cdSize) -le ($tail.Start + $b.Length)) { $cd = Copy-ByteRange $b ($cdOff - $tail.Start) $cdSize }
    else { $cd = (Get-HttpRange -Url $Url -From $cdOff -To ($cdOff + $cdSize - 1) -Headers $Headers).Bytes }

    $max = [uint32]::MaxValue
    $list = New-Object System.Collections.Generic.List[object]
    $p = 0
    while ($p + 46 -le $cd.Length -and [BitConverter]::ToUInt32($cd, $p) -eq 0x02014b50) {
        $nlen = [BitConverter]::ToUInt16($cd, $p + 28)
        $xlen = [BitConverter]::ToUInt16($cd, $p + 30)
        $clen = [BitConverter]::ToUInt16($cd, $p + 32)
        $name = [Text.Encoding]::UTF8.GetString($cd, $p + 46, $nlen)
        if ($name -match '\.inf$' -and $name -notmatch '(^|/)autorun\.inf$') {
            $method = [BitConverter]::ToUInt16($cd, $p + 10)
            $csize = [long][BitConverter]::ToUInt32($cd, $p + 20)
            $usize = [long][BitConverter]::ToUInt32($cd, $p + 24)
            $off = [long][BitConverter]::ToUInt32($cd, $p + 42)
            if ($usize -eq $max -or $csize -eq $max -or $off -eq $max) {
                $x = $p + 46 + $nlen; $xe = $x + $xlen
                while ($x + 4 -le $xe) {
                    $xid = [BitConverter]::ToUInt16($cd, $x); $xsz = [BitConverter]::ToUInt16($cd, $x + 2)
                    if ($xid -eq 1) {
                        $q = $x + 4
                        if ($usize -eq $max) { $usize = [BitConverter]::ToInt64($cd, $q); $q += 8 }
                        if ($csize -eq $max) { $csize = [BitConverter]::ToInt64($cd, $q); $q += 8 }
                        if ($off -eq $max) { $off = [BitConverter]::ToInt64($cd, $q) }
                        break
                    }
                    $x += 4 + $xsz
                }
            }
            if ($method -in 0, 8 -and $usize -le $script:MaxInfBytes) {
                $list.Add([pscustomobject]@{ Name = $name; Method = $method; CSize = $csize; Offset = $off; NameLen = $nlen; ExtraLen = $xlen })
            }
        }
        $p += 46 + $nlen + $xlen + $clen
    }
    return [pscustomobject]@{ Total = $tail.Total; Infs = @($list | Sort-Object Offset | Select-Object -First $script:MaxInfFiles) }
}

function Expand-DeflateBytes {
    param([byte[]]$Raw)
    $src = New-Object IO.MemoryStream (, $Raw)
    $ds = New-Object IO.Compression.DeflateStream($src, [IO.Compression.CompressionMode]::Decompress)
    $out = New-Object IO.MemoryStream
    try { $ds.CopyTo($out) } finally { $ds.Dispose() }
    return , $out.ToArray()
}

# Loads the reader below. Before it is used in several threads at once, it has to be there already.
function Initialize-InfReader {
    if ('PostInstall.Inf' -as [type]) { return }
    Add-Type -TypeDefinition @'
using System; using System.Collections.Generic; using System.Runtime.InteropServices; using System.Text;
namespace PostInstall {
    // An .inf as Windows' own setup code reads it: the devices in its [Manufacturer] and models sections for this processor and
    // this version of Windows, with every %NAME% filled in and without comments.
    public sealed class Inf {
        public string Class = "", ClassGuid = "", Provider = "", Version = "", Date = "";
        public HashSet<string> Ids = new HashSet<string>(StringComparer.OrdinalIgnoreCase);

        [StructLayout(LayoutKind.Sequential)] struct Line { public IntPtr Inf, CurrentInf; public uint Section, Number; }
        [DllImport("setupapi.dll", CharSet = CharSet.Unicode)] static extern IntPtr SetupOpenInfFileW(string file, string cls, uint style, out uint errorLine);
        [DllImport("setupapi.dll")] static extern void SetupCloseInfFile(IntPtr inf);
        [DllImport("setupapi.dll", CharSet = CharSet.Unicode)] static extern bool SetupFindFirstLineW(IntPtr inf, string section, string key, out Line line);
        [DllImport("setupapi.dll")] static extern bool SetupFindNextLine(ref Line line, out Line next);
        [DllImport("setupapi.dll")] static extern uint SetupGetFieldCount(ref Line line);
        [DllImport("setupapi.dll", CharSet = CharSet.Unicode)] static extern bool SetupGetStringFieldW(ref Line line, uint field, StringBuilder text, uint size, out uint need);
        [DllImport("setupapi.dll", CharSet = CharSet.Unicode)] static extern bool SetupDiGetActualModelsSectionW(ref Line line, IntPtr platform, StringBuilder text, uint size, out uint need, IntPtr reserved);

        static string Field(ref Line line, uint field) {
            uint need;
            var text = new StringBuilder(1024);
            if (SetupGetStringFieldW(ref line, field, text, 1024, out need)) return text.ToString().Trim();
            if (need <= 1024) return "";
            text = new StringBuilder((int)need);
            return SetupGetStringFieldW(ref line, field, text, need, out need) ? text.ToString().Trim() : "";
        }
        static string Value(IntPtr inf, string key, uint field) { Line line; return SetupFindFirstLineW(inf, "Version", key, out line) ? Field(ref line, field) : ""; }

        // null: Windows can't read this file.
        public static Inf Read(string path) {
            uint errorLine;
            IntPtr inf = SetupOpenInfFileW(path, null, 2, out errorLine);
            if (inf == new IntPtr(-1)) return null;
            try {
                var r = new Inf { Class = Value(inf, "Class", 1), ClassGuid = Value(inf, "ClassGuid", 1), Provider = Value(inf, "Provider", 1), Date = Value(inf, "DriverVer", 1), Version = Value(inf, "DriverVer", 2) };
                Line maker, model, next;
                for (bool more = SetupFindFirstLineW(inf, "Manufacturer", null, out maker); more; maker = next) {
                    uint need;
                    var section = new StringBuilder(256);
                    if (SetupDiGetActualModelsSectionW(ref maker, IntPtr.Zero, section, 256, out need, IntPtr.Zero)) {
                        for (bool on = SetupFindFirstLineW(inf, section.ToString(), null, out model); on; model = next) {
                            uint count = SetupGetFieldCount(ref model);
                            for (uint i = 2; i <= count; i++) {   // 1 is what to install
                                string id = Field(ref model, i).ToUpperInvariant();
                                if (id.Length > 0) r.Ids.Add(id[0] == '*' ? "ACPI\\" + id.Substring(1) : id);
                            }
                            on = SetupFindNextLine(ref model, out next);
                        }
                    }
                    more = SetupFindNextLine(ref maker, out next);
                }
                return r;
            } finally { SetupCloseInfFile(inf); }
        }
    }
}
'@
}

# What an .inf file says: Ids of the devices it is for (upper case, *X is ACPI\X), Version, Date, Provider and Kind: 'Driver', or
# 'Extension' and 'Component' (SWC\...), which only add to another driver. $null when Windows can't read the file.
function Read-Inf {
    param([Parameter(Mandatory)][string]$Path)
    Initialize-InfReader
    $r = [PostInstall.Inf]::Read($Path)
    if (-not $r) { return $null }
    $kind = switch -Regex ("$($r.Class) $($r.ClassGuid)") { 'SoftwareComponent|5c4c3332-344d-483c-8739-259e934c9cc8' { 'Component'; break } '^Extension|e2f84ce7-8efa-411c-aa69-97454ca4cb57' { 'Extension'; break } default { 'Driver' } }
    $m = [regex]::Match($r.Date, '^(\d{1,2})[/-](\d{1,2})[/-](\d{4})$')   # always month/day/year
    $date = $null; if ($m.Success) { try { $date = New-Object datetime ([int]$m.Groups[3].Value), ([int]$m.Groups[1].Value), ([int]$m.Groups[2].Value) } catch {} }
    return [pscustomobject]@{ Path = $Path; Kind = $kind; Provider = $r.Provider; Version = [regex]::Match($r.Version, '^[\d.]+').Value; Date = $date; Ids = $r.Ids }
}

# The same for an .inf that isn't on the disk.
function Read-InfBytes {
    param([Parameter(Mandatory)][byte[]]$Bytes)
    $file = Join-Path ([IO.Path]::GetTempPath()) "foxos-$([guid]::NewGuid().ToString('N')).inf"
    try { [IO.File]::WriteAllBytes($file, $Bytes); return (Read-Inf -Path $file) } finally { [IO.File]::Delete($file) }
}

# Downloads just the listed .inf files of a remote zip (neighbours are fetched together): Name and Bytes.
function Get-RemoteZipInfs {
    param([Parameter(Mandatory)][string]$Url, [hashtable]$Headers = @{}, $Entries, [long]$Total)
    $groups = New-Object System.Collections.Generic.List[object]
    $cur = $null
    foreach ($e in $Entries) {
        $end = [math]::Min($Total - 1, $e.Offset + 30 + $e.NameLen + $e.ExtraLen + $e.CSize + 1024)
        if ($cur -and ($e.Offset - $cur.End) -lt 256KB -and ($end - $cur.Start) -lt 8MB) {
            $cur.End = [math]::Max($cur.End, $end); $cur.Entries.Add($e)
        } else {
            $cur = [pscustomobject]@{ Start = $e.Offset; End = $end; Entries = (New-Object System.Collections.Generic.List[object]) }
            $cur.Entries.Add($e); $groups.Add($cur)
        }
    }
    foreach ($g in $groups) {
        $r = Get-HttpRange -Url $Url -From $g.Start -To $g.End -Headers $Headers
        $buf = $r.Bytes
        foreach ($e in $g.Entries) {
            $p = [long]($e.Offset - $r.Start)
            if ($p + 30 -gt $buf.Length -or [BitConverter]::ToUInt32($buf, $p) -ne 0x04034b50) { continue }
            $ds = $p + 30 + [BitConverter]::ToUInt16($buf, $p + 26) + [BitConverter]::ToUInt16($buf, $p + 28)
            if ($ds + $e.CSize -le $buf.Length) { $raw = Copy-ByteRange $buf $ds $e.CSize }
            else { $abs = $r.Start + $ds; $raw = (Get-HttpRange -Url $Url -From $abs -To ($abs + $e.CSize - 1) -Headers $Headers).Bytes }
            $data = $null
            if ($e.Method -eq 8) { $data = Expand-DeflateBytes $raw } else { $data = $raw }
            [pscustomobject]@{ Name = $e.Name; Bytes = $data }
        }
    }
}

# The IDs of the devices in the text of an .inf file.
function Get-InfHardwareIds {
    param([string]$Text)
    $utf16 = New-Object Text.UnicodeEncoding($false, $true)
    $inf = Read-InfBytes -Bytes ([byte[]]($utf16.GetPreamble() + $utf16.GetBytes($Text)))
    return , @(if ($inf) { $inf.Ids })
}

# An .inf file as it is kept in the cache. (The date as text that doesn't depend on the region of the PC.)
function ConvertTo-InfEntry {
    param([Parameter(Mandatory)]$Inf, [string]$Name)
    return [pscustomobject]@{ Name = $Name; Ver = $Inf.Version; Date = $(if ($Inf.Date) { $Inf.Date.ToString('yyyy-MM-dd', [Globalization.CultureInfo]::InvariantCulture) } else { '' }); Ids = @($Inf.Ids) }
}

# What a remote driver zip is for: @{ Infs = @( @{ Name; Ver; Date; Ids } ); InfFiles }.
function Read-PackageHardwareIds {
    param([Parameter(Mandatory)][string]$Url, [hashtable]$Headers = @{})
    $zip = Read-RemoteZipInfList -Url $Url -Headers $Headers
    $infs = New-Object System.Collections.Generic.List[object]
    if ($zip.Infs.Count) {
        foreach ($f in (Get-RemoteZipInfs -Url $Url -Headers $Headers -Entries $zip.Infs -Total $zip.Total)) {
            $inf = Read-InfBytes -Bytes $f.Bytes
            if ($inf -and $inf.Kind -eq 'Driver' -and $inf.Ids.Count) { $infs.Add((ConvertTo-InfEntry -Inf $inf -Name $f.Name)) }
        }
    }
    return [pscustomobject]@{ Infs = $infs.ToArray(); InfFiles = $zip.Infs.Count; Read = (Get-Date).ToString('s') }
}

function Get-HwIdCachePath { return (Join-Path $script:WorkRoot "Cache\driver-hardware-ids-v$($script:HwIdCacheVersion).json") }

function Read-HwIdCache {
    $h = @{}
    $p = Get-HwIdCachePath
    if (Test-Path -LiteralPath $p) {
        try { foreach ($prop in (Read-JsonFile $p).PSObject.Properties) { $h[$prop.Name] = $prop.Value } } catch {}
    }
    return $h
}

function Save-HwIdCache {
    param([hashtable]$Cache)
    try {
        $p = Get-HwIdCachePath
        New-Item -ItemType Directory -Force -Path ([IO.Path]::GetDirectoryName($p)) | Out-Null
        $Cache | ConvertTo-Json -Depth 6 -Compress | Set-Content -LiteralPath $p -Encoding UTF8
    } catch { Write-Log "Couldn't save the hardware ID cache: $($_.Exception.Message)" 'Warn' }
}

# Keeps what the .inf files of an unpacked package list, for the next start (Select-MatchingDrivers): its page can say less.
function Add-HwIdCache {
    param([Parameter(Mandatory)][string]$Url, $Infs)
    $cache = Read-HwIdCache
    $cache[$Url] = [pscustomobject]@{ Infs = @($Infs | Where-Object { $_.Kind -eq 'Driver' -and $_.Ids.Count } | ForEach-Object { ConvertTo-InfEntry -Inf $_ -Name ([IO.Path]::GetFileName($_.Path)) }); InfFiles = @($Infs).Count; Read = (Get-Date).ToString('s') }
    Save-HwIdCache $cache
}

# Reads several packages at once (4 at a time). Returns a hashtable Url -> @{ Ok; Entry; Error }.
function Read-PackageHardwareIdsParallel {
    param([object[]]$Items)
    $results = @{}
    if (-not $Items) { return $results }
    # .NET allows only 2 connections per host by default; the readers all talk to the same CDN.
    if ([Net.ServicePointManager]::DefaultConnectionLimit -lt 12) { [Net.ServicePointManager]::DefaultConnectionLimit = 12 }
    Initialize-InfReader
    $task = {
        param($LibDir, $Url, $Headers)
        foreach ($f in 'Common', 'Hardware', 'Drivers') { . (Join-Path $LibDir "$f.ps1") }
        try { [pscustomobject]@{ Ok = $true; Entry = (Read-PackageHardwareIds -Url $Url -Headers $Headers); Error = '' } }
        catch { [pscustomobject]@{ Ok = $false; Entry = $null; Error = $_.Exception.Message } }
    }
    $pool = [runspacefactory]::CreateRunspacePool(1, 4)
    $pool.Open()
    try {
        $jobs = foreach ($it in $Items) {
            $ps = [powershell]::Create()
            $ps.RunspacePool = $pool
            [void]$ps.AddScript($task.ToString()).AddArgument($script:DriversLibDir).AddArgument($it.Url).AddArgument($it.Headers)
            [pscustomobject]@{ Ps = $ps; Handle = $ps.BeginInvoke(); Url = $it.Url }
        }
        $deadline = (Get-Date).AddMinutes(3)
        foreach ($j in $jobs) {
            try {
                $left = [math]::Max(1000, ($deadline - (Get-Date)).TotalMilliseconds)
                if ($j.Handle.AsyncWaitHandle.WaitOne([int]$left)) {
                    $r = @($j.Ps.EndInvoke($j.Handle)) | Select-Object -Last 1
                    $results[$j.Url] = if ($r) { $r } else { [pscustomobject]@{ Ok = $false; Entry = $null; Error = 'no result' } }
                } else {
                    $j.Ps.Stop()
                    $results[$j.Url] = [pscustomobject]@{ Ok = $false; Entry = $null; Error = 'timed out' }
                }
            } catch {
                $results[$j.Url] = [pscustomobject]@{ Ok = $false; Entry = $null; Error = $_.Exception.Message }
            } finally { $j.Ps.Dispose() }
        }
    } finally { $pool.Close(); $pool.Dispose() }
    return $results
}

# Returns @{ Ok; Infs } for a driver item from the cache filled by Read-PackageHardwareIdsParallel and Add-HwIdCache: its drivers as
# Read-Inf returns them. Ok = $false when the package could not be read.
function Get-PackageHardwareIds {
    param([Parameter(Mandatory)]$Item, [Parameter(Mandatory)][hashtable]$Cache)
    $entry = $Cache[$Item.Url]
    if (-not $entry) { return [pscustomobject]@{ Ok = $false; Infs = @() } }
    $infs = foreach ($inf in @($entry.Infs)) {
        if (-not $inf -or -not $inf.Ids) { continue }
        $m = [regex]::Match("$($inf.Date)", '^(\d{4})-(\d\d)-(\d\d)$')
        [pscustomobject]@{ Path = $inf.Name; Kind = 'Driver'; Version = [string]$inf.Ver; Date = $(if ($m.Success) { New-Object datetime ([int]$m.Groups[1].Value), ([int]$m.Groups[2].Value), ([int]$m.Groups[3].Value) }); Ids = [Collections.Generic.HashSet[string]]::new([string[]]@($inf.Ids)) }
    }
    return [pscustomobject]@{ Ok = $true; Infs = @($infs) }
}

# ---------------------------------------------------------------- unpacked packages

# The .inf files in some folders, as Read-Inf reads them.
function Read-InfFolders {
    param([Parameter(Mandatory)][AllowEmptyCollection()][string[]]$Folders)
    foreach ($f in $Folders) {
        foreach ($i in Get-ChildItem -LiteralPath $f -File -Filter *.inf -ErrorAction SilentlyContinue | Where-Object Extension -eq '.inf') {
            $r = Read-Inf -Path $i.FullName
            if ($r) { $r }
        }
    }
}

# Does an .inf list this device by one of its hardware IDs, whatever kind of .inf it is?
function Test-InfLists {
    param([Parameter(Mandatory)]$Inf, $Device)
    foreach ($i in @($Device.Ids)) { if ($i -and $Inf.Ids.Contains((ConvertTo-MatchId $i))) { return $true } }
    return $false
}

# Does it drive the device? A software component's .inf drives only that component (SWC\...), an extension none.
function Test-InfDrives {
    param([Parameter(Mandatory)]$Inf, $Device)
    if ($Inf.Kind -eq 'Extension') { return $false }
    foreach ($i in @($Device.Ids)) { if ($i -and ($Inf.Kind -eq 'Driver' -or $i -like 'SWC\*') -and $Inf.Ids.Contains((ConvertTo-MatchId $i))) { return $true } }
    return $false
}

# The devices in -Targets that no .inf file in -Folders lists (by any of their hardware IDs). Catalog packages
# are offered by chip, but an .inf lists card models (SUBSYS); pnputil would only add it to the driver store.
function Get-UnlistedTargets {
    param([string[]]$Folders, $Targets, $Infs = @(Read-InfFolders -Folders $Folders))
    # Targets without IDs can't be checked: counted as listed.
    return @(@($Targets) | Where-Object {
            $t = $_
            @($t.Ids | Where-Object { $_ }).Count -and -not @($Infs | Where-Object { Test-InfDrives -Inf $_ -Device $t }).Count
        })
}

# Would an .inf change a device it isn't installed for, without anybody having been asked (Test-UnaskedChange)? An extension adds to
# the driver a device has, so there is no version to compare.
function Test-InfChanges {
    param([Parameter(Mandatory)]$Inf, [Parameter(Mandatory)]$Device, [Parameter(Mandatory)]$Item)
    $settled = @($Item.Settled) -contains $Device.PnpId
    if ($Inf.Kind -eq 'Extension') { return [bool]($settled -or ($Device.State -ne 'Missing' -and $Device.Category -in $script:AskFirst)) }
    return (Test-UnaskedChange -Settled:$settled -Cand ([pscustomobject]@{ Item = $Item; Device = $Device; Ver = $Inf.Version; Exact = [bool]$Inf.Version; Date = $Inf.Date; Ids = $Inf.Ids }))
}

# The .inf files of a package that may not be installed, because Windows would change devices with them that nobody has picked it for:
# - those that are only for such devices,
# - those that are for a picked device too, when the other one isn't changed without asking (a storage controller that works, say).
#   For names the devices (PnpId) that go without their driver because of that.
# - those that would take a picked device back to an older version. Picked isn't a target the package has nothing newer for (Same).
# Fine is what the customer has agreed to: the item's Targets, and AlsoIds, which the question before Start has named. (Files for
# devices this PC doesn't have do nothing. What drives software components, such as sound effects, belongs to the drivers next to it
# and has to stay together with them.) -Devices: all that are there.
function Get-UnaskedInfs {
    param([Parameter(Mandatory)]$Item, $Infs, $Devices)
    if (-not @($Item.Targets).Count) { return }
    $targets = @($Item.Targets | Where-Object { -not $_.Same })
    $picked = @($targets | ForEach-Object PnpId)
    $rest = @($Devices | Where-Object { $picked -notcontains $_.PnpId -and -not @($_.Ids | Where-Object { $_ -like 'SWC\*' }).Count })
    $mine = @($Devices | Where-Object { $picked -contains $_.PnpId -and $_.State -eq 'Vendor' -and @($Item.AlsoIds) -notcontains $_.PnpId })
    # (Most files are for no device of this PC: those are out with one look, a board's sound package has hundreds.)
    $there = New-Object 'System.Collections.Generic.HashSet[string]'
    foreach ($d in $rest + $mine) { foreach ($id in @($d.Ids)) { if ($id) { [void]$there.Add((ConvertTo-MatchId $id)) } } }
    foreach ($i in $Infs | Where-Object { $_.Kind -ne 'Component' -and $_.Ids.Overlaps($there) }) {
        $others = @($rest | Where-Object { Test-InfLists -Inf $i -Device $_ })
        $for = @($targets | Where-Object { Test-InfLists -Inf $i -Device $_ })
        if ($for) { $others = @($others | Where-Object { @($Item.AlsoIds) -notcontains $_.PnpId -and (Test-InfChanges -Inf $i -Device $_ -Item $Item) }) }
        $back = @($mine | Where-Object { (Test-InfDrives -Inf $i -Device $_) -and (Test-StepBack -Inf $i -Device $_) })
        $others += $back; $for = @($for | Where-Object { @($back | ForEach-Object PnpId) -notcontains $_.PnpId })
        if (-not $others) { continue }
        [pscustomobject]@{
            Path = $i.Path; For = @($for | ForEach-Object PnpId)
            Devices = @($others | ForEach-Object { "$($_.Name)$(if ($_.DriverVersion) { " (now $($_.DriverVersion))" })" } | Select-Object -Unique)
            Others = @($others | ForEach-Object PnpId)
        }
    }
}

# Would Windows go back to an older version of a device's driver with this .inf, because of its date or because it is made more exactly for it?
function Test-StepBack {
    param([Parameter(Mandatory)]$Inf, [Parameter(Mandatory)]$Device)
    return ($Device.State -eq 'Vendor' -and $Inf.Version -and (Test-SameDriverLine $Inf.Version $Device.DriverVersion) -and (Compare-DriverVersion $Inf.Version $Device.DriverVersion) -lt 0 -and
        (Test-WindowsPrefers -Version $Inf.Version -Date $Inf.Date -Device $Device -Ids $Inf.Ids))
}

# Has one of these .inf files a newer driver for a device than it uses right now (-Device)? Only the number counts: when Windows keeps the
# installed one all the same, because of its date, the result has to say so.
function Test-BringsNewer {
    param($Infs, $Device)
    if (-not $Device -or $Device.State -ne 'Vendor') { return $true }
    $undated = $Device.PSObject.Copy(); $undated.DriverDate = $null
    return [bool]@($Infs | Where-Object { -not $_.Version -or (Test-NewerDriver -Version $_.Version -Device $undated) -or (Test-NewerDriver -Version $_.Version -Date $_.Date -Device $Device) }).Count
}

# The .inf files that drive a device, the one Windows would take first: made more exactly for it, then newer by date, then by version.
function Get-InfsFor {
    param([Parameter(Mandatory)]$Target, $Infs)
    return @($Infs | Where-Object { Test-InfDrives -Inf $_ -Device $Target } | Sort-Object @{ e = { Get-MatchRank -Device $Target -DriverIds $_.Ids } },
            @{ e = { if ($_.Date) { $_.Date } else { [datetime]::MinValue } }; Descending = $true }, @{ e = { ConvertTo-SortableVersion $_.Version }; Descending = $true })
}

# Which version does the package really have for each of the item's devices? Its page can say another one, and a board's package can
# hold several. Wanted: the one that Windows should pick; Versions: all of them.
function Set-WantedVersions {
    param([Parameter(Mandatory)]$Item, $Infs)
    foreach ($t in @($Item.Targets)) {
        $has = @(Get-InfsFor -Target $t -Infs $Infs | Where-Object Version)
        if ($has) { $t | Add-Member -NotePropertyMembers @{ Wanted = $has[0].Version; Versions = @($has | ForEach-Object Version | Select-Object -Unique) } -Force }
    }
}
