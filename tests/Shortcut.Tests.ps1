# The Desktop shortcut: what it starts, and that it says nothing about the PC it was made on (the one of a FoxOS image goes to everybody).
. "$PSScriptRoot\lib\TestHelpers.ps1" -Name 'shortcut'
$W = $script:Tmp; $dir = 'C:\Program Files\FoxOS Post-Install'
$ws = New-Object -ComObject WScript.Shell
function Get-Says { param($File) $s = $ws.CreateShortcut($File); return "$($s.TargetPath) | $($s.Arguments) | $($s.WorkingDirectory) | $($s.IconLocation) | $($s.Description) | $($s.WindowStyle) | $($s.Hotkey)" }
function Get-Hash { param($File) return (Get-FileHash -LiteralPath $File).Hash }
# The parts of a shortcut that tell where it was made, by Microsoft's description of the file.
function Get-Traces {
    param($File)
    $b = [IO.File]::ReadAllBytes($File); $f = [BitConverter]::ToInt32($b, 20); $at = 76
    if ($f -band 1) { $at += 2 + [BitConverter]::ToUInt16($b, $at) }
    if ($f -band 2) { 'link info'; $at += [BitConverter]::ToInt32($b, $at) }
    foreach ($bit in 4, 8, 16, 32, 64) { if ($f -band $bit) { if ($bit -eq 8) { 'way to the target' }; $at += 2 + 2 * [BitConverter]::ToUInt16($b, $at) } }
    while (($n = [BitConverter]::ToInt32($b, $at)) -ge 4) { switch ('{0:X8}' -f [BitConverter]::ToInt32($b, $at + 4)) { 'A0000003' { 'tracker' } 'A0000009' { 'property store' } }; $at += $n }
    if ($at + 4 -ne $b.Length) { 'something behind the end' }
    foreach ($e in 'Unicode', 'ASCII') { if ([Text.Encoding]::$e.GetString($b).Contains([Security.Principal.WindowsIdentity]::GetCurrent().User.Value)) { "the account's ID" } }
}

# ---------------- the app's own shortcut
$clean = ${function:Remove-ShortcutTraces}
function Remove-ShortcutTraces { param($Path) }
New-AppShortcut -Path "$W\windows.lnk" -AppDir $dir
Set-Item function:Remove-ShortcutTraces $clean
Ok "Windows itself notes the PC in it ($((Get-Traces "$W\windows.lnk") -join ', '))" ((Get-Traces "$W\windows.lnk") -contains 'tracker')
New-AppShortcut -Path "$W\new\app.lnk" -AppDir $dir -ForImage
Is 'nothing of that is left' (@(Get-Traces "$W\new\app.lnk") -join ', ') ''
Is 'it starts the same as before' (Get-Says "$W\new\app.lnk") (Get-Says "$W\windows.lnk")
Ok '... the app, as administrator' ((Get-Says "$W\new\app.lnk") -like "*\powershell.exe | *-File `"$dir\PostInstall.ps1`" | $dir | $dir\FoxOS.ico,0 | *" -and ([IO.File]::ReadAllBytes("$W\new\app.lnk")[0x15] -band 0x20))
$h = Get-Hash "$W\new\app.lnk"; Remove-ShortcutTraces "$W\new\app.lnk"; Is 'a second time changes nothing' (Get-Hash "$W\new\app.lnk") $h
$s = $ws.CreateShortcut("$W\new\app.lnk"); $s.TargetPath = "$env:windir\notepad.exe"; $s.Save()   # (only with another target it would)
Ok 'Windows does not note the drive and the PC again when it saves it' (-not (@(Get-Traces "$W\new\app.lnk") -match 'link info|tracker'))

# ---------------- other shortcuts: with a key, minimized, to a folder, to a file next to it, without arguments
[void][IO.Directory]::CreateDirectory("$W\some folder"); Set-Content -LiteralPath "$W\some folder\a.txt" -Value 'x'
foreach ($c in @('key and window', @{ TargetPath = "$env:windir\notepad.exe"; Arguments = '"C:\a b.txt"'; Hotkey = 'CTRL+ALT+K'; WindowStyle = 7 }), @('folder', @{ TargetPath = "$W\some folder" }), @('file nearby', @{ TargetPath = "$W\some folder\a.txt"; Description = [string][char]0x0416 + 'x' })) {
    $s = $ws.CreateShortcut("$W\other.lnk"); foreach ($k in $c[1].Keys) { $s.$k = $c[1][$k] }; $s.Save()
    $says = Get-Says "$W\other.lnk"; Remove-ShortcutTraces "$W\other.lnk"
    Is "$($c[0]): says the same" (Get-Says "$W\other.lnk") $says; Is "$($c[0]): no traces" (@(Get-Traces "$W\other.lnk") -join ', ') ''
    Remove-Item -LiteralPath "$W\other.lnk"
}

# ---------------- what isn't a whole shortcut is left alone, whatever the caller has set
$ErrorActionPreference = 'Continue'; $all = [IO.File]::ReadAllBytes("$W\windows.lnk"); $f = "$W\bad.lnk"
function Test-Refused { param([byte[]]$Bytes) [IO.File]::WriteAllBytes($f, $Bytes); $clean = $out = $keep = [byte[]](1, 2, 3); $was = Get-Hash $f; $no = $false; try { Remove-ShortcutTraces $f } catch { $no = $true }; return $no -and (Get-Hash $f) -eq $was }
$lengths = @(0, 1, 19, 20, 75, 76, 77, 78, 79, 80) + @(1..60 | ForEach-Object { [int]($all.Length * $_ / 61) }) + @(($all.Length - 4)..($all.Length - 1))
Is "cut off: refused and unchanged ($($lengths.Count) lengths)" (@($lengths | Where-Object { -not (Test-Refused @($all | Select-Object -First $_)) }) -join ' ') ''
Ok 'something behind its end' (Test-Refused ($all + [byte[]](1, 2)))
# Without a try around the call an error in the middle must end it just the same: neither go on for ever nor write what the caller has in variables.
foreach ($n in 300, 1000) {
    [IO.File]::WriteAllBytes($f, @($all | Select-Object -First $n)); $was = Get-Hash $f; $ps = [powershell]::Create()
    [void]$ps.AddScript("`$ErrorActionPreference = 'Continue'; function Remove-ShortcutTraces { $clean }; `$b = `$clean = `$out = `$keep = [byte[]](1, 2, 3); Remove-ShortcutTraces '$f'")
    $ended = $ps.BeginInvoke().AsyncWaitHandle.WaitOne(10000); if (-not $ended) { [void]$ps.BeginStop($null, $null) }
    Ok "cut off at $n, called without try: it ends, and the file is unchanged" ($ended -and (Get-Hash $f) -eq $was)
}
Ok 'another kind of file' (Test-Refused ([Text.Encoding]::ASCII.GetBytes('x' * 500)))
$b = [byte[]]$all.Clone(); $b[20] = $b[20] -band 0x7F; Ok 'texts that are not Unicode' (Test-Refused $b)
$at = 78 + [BitConverter]::ToUInt16($all, 76)   # where the link info starts
foreach ($n in 0, 27, -1, [int]::MaxValue) { $b = [byte[]]$all.Clone(); [BitConverter]::GetBytes([int]$n).CopyTo($b, $at); Ok "a link info of $n bytes" (Test-Refused $b) }
[IO.File]::WriteAllBytes($f, $all); [IO.File]::SetAttributes($f, 'ReadOnly'); $was = Get-Hash $f; $no = $false; try { Remove-ShortcutTraces $f } catch { $no = $true }
Ok 'write-protected: an error, unchanged' ($no -and (Get-Hash $f) -eq $was); [IO.File]::SetAttributes($f, 'Normal')
$no = $false; try { Remove-ShortcutTraces "$W\not there.lnk" } catch { $no = $true }; Ok 'not there: an error' $no

# ---------------- should Windows ever write shortcuts this app doesn't understand
function Remove-ShortcutTraces { param($Path) throw 'is damaged' }
$said = ''; try { New-AppShortcut -Path "$W\image.lnk" -AppDir $dir -ForImage } catch { $said = "$_" }
Is 'for an image: an error, and no shortcut that names this PC' "$said $(Test-Path -LiteralPath "$W\image.lnk")" 'is damaged False'
New-AppShortcut -Path "$W\pc.lnk" -AppDir $dir; Is 'on a PC of its own: the shortcut as Windows makes it' (Get-Says "$W\pc.lnk") (Get-Says "$W\windows.lnk")
# Which of the two it is, Install-PostInstallApp tells by the folders.
function New-AppShortcut { param($Path, $AppDir, [switch]$ForImage) $script:Image = [bool]$ForImage }
$to = "$W\there\FoxOS Post-Install"
Install-PostInstallApp -SourceDir $script:AppDir -TargetDir $to -FinalDir $dir -ShortcutPath 'x'; Is 'copied to an image' $script:Image $true
Install-PostInstallApp -SourceDir $script:AppDir -TargetDir $to -FinalDir "$to\" -ShortcutPath 'x'; Is 'installed on this PC' $script:Image $false

[void][Runtime.InteropServices.Marshal]::ReleaseComObject($ws)
Complete-Tests
