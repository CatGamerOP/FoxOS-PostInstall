# Windows never get larger than the screen, whatever its size and scaling. No window is shown.
. "$PSScriptRoot\lib\TestHelpers.ps1" -Name 'window'
foreach ($c in @('1024x768, new PC without a graphics driver', 1024, 720, 1.0), @('1366x768 laptop', 1366, 728, 1.0), @('1920x1080', 1920, 1032, 1.0), @('1920x1080 at 150%', 1920, 1008, 1.5), @('1920x1200 at 175%', 1920, 1116, 1.75), @('2560x1440', 2560, 1392, 1.0), @('800x600', 800, 552, 1.0)) {
    $script:UiRoom = New-Object Drawing.Size($c[1], $c[2]); $script:UiScale = $c[3]
    foreach ($w in @('main window', 1010, 760, 820, 600), @('end window', 940, 720, 0, 0), @('How window', 700, 640, 0, 0)) {
        $f = New-Object Windows.Forms.Form
        Set-UiSize $f -Width $w[1] -Height $w[2] -MinWidth $w[3] -MinHeight $w[4]
        Ok "$($c[0]): the $($w[0]) fits ($($f.Width)x$($f.Height))" ($f.Width -le $c[1] -and $f.Height -le $c[2])
        $f.Dispose()
    }
}
$script:UiRoom = New-Object Drawing.Size(2560, 1392); $script:UiScale = 1.0
$f = New-Object Windows.Forms.Form; Set-UiSize $f -Width 1010 -Height 760 -MinWidth 820 -MinHeight 600; Is 'as large as planned where there is room' "$($f.Width)x$($f.Height)" '1010x760'; $f.Dispose()

# ---------------- autostart entries (only read here)
$list = @(Get-AutostartEntries)
Ok "autostart entries are read ($($list.Count))" (@($list | Where-Object { -not $_.Id -or -not $_.Switch }).Count -eq 0)
$notepad = "$env:windir\System32\notepad.exe"   # its product name, "Microsoft Windows Operating System", is too long to be a name
Is 'name of a program' (Get-AutostartTitle ([pscustomobject]@{ Name = 'x'; Command = '"' + $notepad + '" /a' })) (Get-Item -LiteralPath $notepad).VersionInfo.FileDescription
Is 'unknown program: the name of the entry' (Get-AutostartTitle ([pscustomobject]@{ Name = 'EADM'; Command = '"C:\nowhere\x.exe" -silent' })) 'EADM'

Complete-Tests
