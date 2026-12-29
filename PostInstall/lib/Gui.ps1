# WinForms GUI: the selection window shown before anything is installed, and the checklist shown at the end.
# Two themes: Dark (black, the default - see "Theme" in config\settings.json) and Light.
# Windows PowerShell 5.1 compatible. Keep this file ASCII-only.

Add-Type -AssemblyName System.Windows.Forms
Add-Type -AssemblyName System.Drawing

$script:UiScale = 1.0
$script:ThemeName = 'Dark'
$script:AppIconPath = Join-Path (Split-Path $PSScriptRoot -Parent) 'FoxOS.ico'

# Colors of each theme as "R,G,B". Get-UiColor <role> returns them.
$script:Palettes = @{
    Dark  = @{
        Back = '18,18,20'; Surface = '28,28,31'; Input = '38,38,42'; Button = '44,44,49'; ButtonHover = '60,60,66'; Border = '66,66,72'
        Fore = '232,232,234'; Dim = '150,150,158'; Good = '105,200,120'; Warn = '240,168,70'; Bad = '240,100,90'
        Header = '8,8,9'; HeaderFore = '255,255,255'; HeaderDim = '175,175,182'; TabHover = '32,32,35'
    }
    Light = @{
        Back = '240,240,240'; Surface = '250,250,250'; Input = '255,255,255'; Button = '225,225,225'; ButtonHover = '229,241,251'; Border = '190,190,190'
        Fore = '0,0,0'; Dim = '105,105,105'; Good = '0,100,0'; Warn = '200,105,0'; Bad = '178,34,34'
        Header = '32,34,40'; HeaderFore = '255,255,255'; HeaderDim = '220,220,220'; TabHover = '50,53,62'
    }
}

# Window icon: the FoxOS logo (FoxOS.ico next to PostInstall.ps1), else the Windows Installer icon.
function Set-UiIcon {
    param($Form)
    try {
        if (Test-Path -LiteralPath $script:AppIconPath) { $Form.Icon = New-Object Drawing.Icon($script:AppIconPath) }
        else { $Form.Icon = [Drawing.Icon]::ExtractAssociatedIcon("$env:windir\System32\msiexec.exe") }
    } catch {}
}

function Get-UiColor {
    param([Parameter(Mandatory)][string]$Role)
    $p = $script:Palettes[$script:ThemeName][$Role].Split(',')
    return [Drawing.Color]::FromArgb(255, [int]$p[0], [int]$p[1], [int]$p[2])
}

function Test-DarkUi { return $script:ThemeName -eq 'Dark' }

function Initialize-Gui {
    param([string]$Theme = 'Dark')
    $script:ThemeName = if ($Theme -eq 'Light') { 'Light' } else { 'Dark' }
    try {
        if (-not ('PostInstall.Native' -as [type])) {
            Add-Type -Namespace PostInstall -Name Native -MemberDefinition @'
[DllImport("user32.dll")] public static extern bool SetProcessDPIAware();
[DllImport("user32.dll")] public static extern IntPtr SendMessage(IntPtr hWnd, int msg, IntPtr wParam, IntPtr lParam);
[DllImport("dwmapi.dll")] public static extern int DwmSetWindowAttribute(IntPtr hwnd, int attr, ref int value, int size);
[DllImport("uxtheme.dll", CharSet = CharSet.Unicode)] public static extern int SetWindowTheme(IntPtr hWnd, string appName, string idList);
'@
        }
        [void][PostInstall.Native]::SetProcessDPIAware()
    } catch {}
    [Windows.Forms.Application]::EnableVisualStyles()
    $g = [Drawing.Graphics]::FromHwnd([IntPtr]::Zero)
    $script:UiScale = $g.DpiX / 96.0
    $g.Dispose()
}

function S { param([double]$Px) return [int][math]::Round($Px * $script:UiScale) }

$script:FontUi    = New-Object Drawing.Font('Segoe UI', 9)
$script:FontBold  = New-Object Drawing.Font('Segoe UI', 9, [Drawing.FontStyle]::Bold)
$script:FontTitle = New-Object Drawing.Font('Segoe UI Semibold', 14)
$script:FontSmall = New-Object Drawing.Font('Segoe UI', 8.25)
$script:Accent    = [Drawing.Color]::FromArgb(255, 234, 108, 32)   # fox orange
$script:AccentHot = [Drawing.Color]::FromArgb(255, 246, 132, 60)

# ---------------------------------------------------------------- theme helpers

# Dark mode for what WinForms can't color: the title bar (Windows 10 2004+ / 11), scroll bars and list headers.
function Set-DarkNative {
    param([Parameter(Mandatory)][Windows.Forms.Control]$Control)
    if (-not (Test-DarkUi) -or -not ('PostInstall.Native' -as [type])) { return }
    $apply = {
        param($s, $e)
        try {
            if ($s -is [Windows.Forms.Form]) {
                $on = 1
                if ([PostInstall.Native]::DwmSetWindowAttribute($s.Handle, 20, [ref]$on, 4) -ne 0) {
                    [void][PostInstall.Native]::DwmSetWindowAttribute($s.Handle, 19, [ref]$on, 4)   # Windows 10 before 2004
                }
            } else {
                [void][PostInstall.Native]::SetWindowTheme($s.Handle, 'DarkMode_Explorer', [NullString]::Value)
                if ($s -is [Windows.Forms.ListView]) {
                    $hdr = [PostInstall.Native]::SendMessage($s.Handle, 0x101F, [IntPtr]::Zero, [IntPtr]::Zero)   # LVM_GETHEADER
                    if ($hdr -ne [IntPtr]::Zero) { [void][PostInstall.Native]::SetWindowTheme($hdr, 'DarkMode_ItemsView', [NullString]::Value) }
                }
            }
        } catch {}
    }
    if ($Control.IsHandleCreated) { & $apply $Control $null } else { $Control.Add_HandleCreated($apply) }
}

# Size of a window (in unscaled pixels), but never larger than what the taskbar leaves free: a new PC without a graphics
# driver can run at 1024x768, and laptops often scale everything to 150%.
$script:UiRoom = $null   # tests set another screen size here
function Set-UiSize {
    param([Parameter(Mandatory)][Windows.Forms.Form]$Form, [Parameter(Mandatory)][int]$Width, [Parameter(Mandatory)][int]$Height, [int]$MinWidth, [int]$MinHeight)
    $room = if ($script:UiRoom) { $script:UiRoom } else { [Windows.Forms.Screen]::PrimaryScreen.WorkingArea.Size }
    if ($MinWidth) { $Form.MinimumSize = New-Object Drawing.Size([math]::Min((S $MinWidth), $room.Width), [math]::Min((S $MinHeight), $room.Height)) }
    $Form.Size = New-Object Drawing.Size([math]::Min((S $Width), $room.Width), [math]::Min((S $Height), $room.Height))
}

function Set-UiWindow {
    param([Parameter(Mandatory)][Windows.Forms.Form]$Form)
    if (Test-DarkUi) {
        $Form.BackColor = Get-UiColor 'Back'
        $Form.ForeColor = Get-UiColor 'Fore'
    }
    Set-DarkNative $Form
}

# ListView headers can't be colored, so in the dark theme they are drawn here; rows are drawn by Windows.
function Set-UiListView {
    param([Parameter(Mandatory)][Windows.Forms.ListView]$ListView)
    if (-not (Test-DarkUi)) { return }
    $ListView.BackColor = Get-UiColor 'Surface'
    $ListView.ForeColor = Get-UiColor 'Fore'
    $ListView.GridLines = $false
    $ListView.BorderStyle = 'FixedSingle'
    $ListView.OwnerDraw = $true
    $ListView.Add_DrawColumnHeader({
        param($s, $e)
        $bg = New-Object Drawing.SolidBrush (Get-UiColor 'Input')
        $pen = New-Object Drawing.Pen (Get-UiColor 'Border')
        $b = $e.Bounds
        $e.Graphics.FillRectangle($bg, $b)
        $e.Graphics.DrawLine($pen, $b.Right - 1, $b.Top + 4, $b.Right - 1, $b.Bottom - 5)
        $e.Graphics.DrawLine($pen, $b.Left, $b.Bottom - 1, $b.Right, $b.Bottom - 1)
        $textRect = New-Object Drawing.Rectangle(($b.X + (S 6)), $b.Y, [math]::Max(0, $b.Width - (S 10)), $b.Height)
        [Windows.Forms.TextRenderer]::DrawText($e.Graphics, $e.Header.Text, $s.Font, $textRect, (Get-UiColor 'Fore'),
            [Windows.Forms.TextFormatFlags]'Left, VerticalCenter, EndEllipsis, SingleLine, NoPrefix')
        $bg.Dispose(); $pen.Dispose()
    })
    $ListView.Add_DrawItem({ param($s, $e) $e.DrawDefault = $true })
    $ListView.Add_DrawSubItem({ param($s, $e) $e.DrawDefault = $true })
    Set-DarkNative $ListView
}

function Set-UiCombo {
    param([Parameter(Mandatory)][Windows.Forms.ComboBox]$Combo)
    if (-not (Test-DarkUi)) { return }
    $Combo.FlatStyle = 'Flat'
    $Combo.BackColor = Get-UiColor 'Input'
    $Combo.ForeColor = Get-UiColor 'Fore'
}

function Set-AccentButton {
    param([Parameter(Mandatory)][Windows.Forms.Button]$Button)
    $Button.FlatStyle = 'Flat'
    $Button.BackColor = $script:Accent
    $Button.ForeColor = [Drawing.Color]::White
    $Button.Font = $script:FontBold
    $Button.FlatAppearance.BorderColor = $script:Accent
    $Button.FlatAppearance.MouseOverBackColor = $script:AccentHot
}

# Saves what the window looks like on screen (for -SnapshotDir).
function Save-UiSnapshot {
    param([Parameter(Mandatory)][Windows.Forms.Form]$Form, [Parameter(Mandatory)][string]$Path)
    [void][IO.Directory]::CreateDirectory((Split-Path $Path -Parent))
    $Form.Refresh()
    [Windows.Forms.Application]::DoEvents()
    Start-Sleep -Milliseconds 400
    [Windows.Forms.Application]::DoEvents()
    $b = $Form.Bounds
    $bmp = New-Object Drawing.Bitmap($b.Width, $b.Height)
    $g = [Drawing.Graphics]::FromImage($bmp)
    try { $g.CopyFromScreen($b.Location, [Drawing.Point]::Empty, $b.Size) }
    catch { $Form.DrawToBitmap($bmp, (New-Object Drawing.Rectangle(0, 0, $b.Width, $b.Height))) }
    $g.Dispose()
    $bmp.Save($Path, [Drawing.Imaging.ImageFormat]::Png)
    $bmp.Dispose()
}

# ---------------------------------------------------------------- controls

function New-Label {
    param([string]$Text, $Font = $script:FontUi, [Drawing.Color]$Color = [Drawing.Color]::Empty, [int]$MaxWidth = 0)
    $l = New-Object Windows.Forms.Label
    $l.UseMnemonic = $false   # show '&' literally
    $l.Text = $Text
    $l.Font = $Font
    $l.AutoSize = $true
    if ($MaxWidth -gt 0) { $l.MaximumSize = New-Object Drawing.Size($MaxWidth, 0) }
    if ($Color -ne [Drawing.Color]::Empty) { $l.ForeColor = $Color }
    $l.Margin = New-Object Windows.Forms.Padding((S 3), (S 4), (S 3), (S 4))
    return $l
}

function New-CheckBox {
    param([string]$Text, [bool]$Checked = $false, $Tag = $null, [int]$MaxWidth = 0)
    $c = New-Object Windows.Forms.CheckBox
    $c.UseMnemonic = $false
    $c.Text = $Text
    $c.Checked = $Checked
    $c.Tag = $Tag
    $c.AutoSize = $true
    $c.Font = $script:FontUi
    $c.Margin = New-Object Windows.Forms.Padding((S 3), (S 3), (S 3), (S 3))
    if ($MaxWidth -gt 0) {
        $one = $c.GetPreferredSize([Drawing.Size]::Empty)
        if ($one.Width -gt $MaxWidth) {
            # An auto-sized check box cuts a long label off instead of wrapping it, so size it for the wrapped text.
            $glyph = $one.Width - [Windows.Forms.TextRenderer]::MeasureText($Text, $c.Font, [Drawing.Size]::Empty, [Windows.Forms.TextFormatFlags]::NoPrefix).Width
            $wrapAt = New-Object Drawing.Size([math]::Max(($MaxWidth - $glyph), (S 60)), 0)
            $textH = [Windows.Forms.TextRenderer]::MeasureText($Text, $c.Font, $wrapAt, [Windows.Forms.TextFormatFlags]'WordBreak, NoPrefix').Height
            $c.AutoSize = $false
            $c.Size = New-Object Drawing.Size($MaxWidth, ($textH + $one.Height - $c.Font.Height))
            $c.CheckAlign = 'TopLeft'
            $c.TextAlign = 'TopLeft'
        } else {
            $c.MaximumSize = New-Object Drawing.Size($MaxWidth, 0)   # (on a fixed size, a 0 height here would squash it to 0)
        }
    }
    return $c
}

function New-RadioButton {
    param([string]$Text)
    $r = New-Object Windows.Forms.RadioButton
    $r.UseMnemonic = $false
    $r.Text = $Text
    $r.AutoSize = $true
    $r.Font = $script:FontUi
    $r.Margin = New-Object Windows.Forms.Padding((S 3))
    return $r
}

function New-Button {
    param([string]$Text, [int]$Width = 150, [switch]$Accent)
    $b = New-Object Windows.Forms.Button
    $b.UseMnemonic = $false
    $b.Text = $Text
    $b.Font = $script:FontUi
    $b.Size = New-Object Drawing.Size((S $Width), (S 30))
    $b.Margin = New-Object Windows.Forms.Padding((S 3), (S 3), (S 6), (S 3))
    if ($Accent) { Set-AccentButton $b }
    elseif (Test-DarkUi) {
        $b.FlatStyle = 'Flat'
        $b.BackColor = Get-UiColor 'Button'
        $b.ForeColor = Get-UiColor 'Fore'
        $b.FlatAppearance.BorderColor = Get-UiColor 'Border'
        $b.FlatAppearance.MouseOverBackColor = Get-UiColor 'ButtonHover'
    }
    return $b
}

# "made by" credit and clickable links (Discord, Patreon, YouTube...) from "Credits" in config\settings.json.
function New-CreditBar {
    param($Credits, [switch]$WithName, [Drawing.Color]$NameColor = [Drawing.Color]::Empty)
    $flow = New-Object Windows.Forms.FlowLayoutPanel
    $flow.AutoSize = $true
    $flow.AutoSizeMode = 'GrowAndShrink'
    $flow.WrapContents = $false
    $flow.BackColor = [Drawing.Color]::Transparent
    $flow.Margin = New-Object Windows.Forms.Padding(0)
    if (-not $Credits) { return $flow }
    if ($WithName -and $Credits.MadeBy) {
        $by = New-Label -Text "Made by $($Credits.MadeBy)" -Font $script:FontBold -Color $(if ($NameColor -ne [Drawing.Color]::Empty) { $NameColor } else { Get-UiColor 'Fore' })
        $by.Margin = New-Object Windows.Forms.Padding((S 3), (S 4), (S 10), (S 4))
        $flow.Controls.Add($by)
    }
    foreach ($link in @($Credits.Links)) {
        if (-not $link -or -not $link.Url) { continue }
        $ll = New-Object Windows.Forms.LinkLabel
        $ll.UseMnemonic = $false
        $ll.Text = $link.Name
        $ll.Tag = $link.Url
        $ll.AutoSize = $true
        $ll.Font = $script:FontUi
        $ll.LinkBehavior = 'HoverUnderline'
        $ll.LinkColor = $script:Accent
        $ll.VisitedLinkColor = $script:Accent
        $ll.ActiveLinkColor = $script:AccentHot
        $ll.Margin = New-Object Windows.Forms.Padding((S 5), (S 4), (S 5), (S 4))
        $ll.Add_LinkClicked({ if ($this.Tag) { try { Open-ForUser $this.Tag } catch {} } })
        $flow.Controls.Add($ll)
    }
    return $flow
}

function New-Flow {
    param([string]$Direction = 'TopDown', [bool]$Wrap = $false)
    $f = New-Object Windows.Forms.FlowLayoutPanel
    $f.FlowDirection = $Direction
    $f.WrapContents = $Wrap
    $f.AutoSize = $true
    $f.AutoSizeMode = 'GrowAndShrink'
    $f.Margin = New-Object Windows.Forms.Padding(0)
    return $f
}

# A titled box. Returns @(box, inner flow panel to add controls to).
# Dark theme: a bordered card (a GroupBox would draw a light frame).
function New-Group {
    param([string]$Text, [int]$Width)
    $inner = New-Flow
    $inner.MaximumSize = New-Object Drawing.Size((S ($Width - 24)), 0)
    $inner.Font = $script:FontUi
    if (Test-DarkUi) {
        $g = New-Object Windows.Forms.Panel
        $g.AutoSize = $true
        $g.AutoSizeMode = 'GrowAndShrink'
        $g.MinimumSize = New-Object Drawing.Size((S $Width), 0)
        $g.MaximumSize = New-Object Drawing.Size((S $Width), 0)
        $g.Padding = New-Object Windows.Forms.Padding(0, 0, 0, (S 8))
        $g.Margin = New-Object Windows.Forms.Padding((S 6))
        $g.BackColor = Get-UiColor 'Surface'
        $title = New-Label -Text $Text -Font $script:FontBold
        $title.Location = New-Object Drawing.Point((S 8), (S 7))
        $inner.Location = New-Object Drawing.Point((S 10), (S 30))
        $g.Controls.AddRange(@($title, $inner))
        $g.Add_Paint({
            param($s, $e)
            $pen = New-Object Drawing.Pen (Get-UiColor 'Border')
            $e.Graphics.DrawRectangle($pen, 0, 0, $s.Width - 1, $s.Height - 1)
            $pen.Dispose()
        })
        $g.Add_Resize({ param($s, $e) $s.Invalidate() })
    } else {
        $g = New-Object Windows.Forms.GroupBox
        $g.Text = $Text -replace '&', '&&'   # GroupBox has no UseMnemonic switch
        $g.Font = $script:FontBold
        $g.AutoSize = $true
        $g.AutoSizeMode = 'GrowAndShrink'
        $g.MinimumSize = New-Object Drawing.Size((S $Width), 0)
        $g.MaximumSize = New-Object Drawing.Size((S $Width), 0)
        $g.Padding = New-Object Windows.Forms.Padding((S 8), (S 6), (S 8), (S 6))
        $g.Margin = New-Object Windows.Forms.Padding((S 6))
        $inner.Location = New-Object Drawing.Point((S 10), (S 24))
        $g.Controls.Add($inner)
    }
    return @($g, $inner)
}

# A page with a scrolling column of controls. Returns @(page, flow panel to add controls to).
function New-ScrollPage {
    $page = New-Object Windows.Forms.Panel
    $page.Padding = New-Object Windows.Forms.Padding((S 8))
    $flow = New-Object Windows.Forms.FlowLayoutPanel
    $flow.Dock = 'Fill'
    $flow.AutoScroll = $true
    $flow.FlowDirection = 'TopDown'
    $flow.WrapContents = $false
    Set-DarkNative $flow
    $page.Controls.Add($flow)
    return @($page, $flow)
}

# ---------------------------------------------------------------- waiting for the customer

# A small window on top of everything for something only the customer can do. A question in the console would go unnoticed
# behind other windows, so it's asked here, and the run goes on by itself after -Minutes. Returns $true for the first button;
# -OkWhenOver: also when nobody has answered in time.
function Show-WaitWindow {
    param([Parameter(Mandatory)][string]$Title, [Parameter(Mandatory)][string]$Text, [string]$Ok = 'Done', [string]$Skip = 'Skip', [double]$Minutes = 15, [switch]$OkWhenOver, [string]$Countdown = 'Goes on by itself in')
    Write-Log "Waiting for you ($Title): see the small window on top - it goes on by itself after $Minutes minute$(if ($Minutes -ne 1) { 's' })." 'Warn'
    $state = @{ Ok = $false; Clock = [Diagnostics.Stopwatch]::StartNew() }
    $w = New-Object Windows.Forms.Form
    $w.Text = "FoxOS Post-Install - $Title"
    $w.Font = $script:FontUi
    $w.AutoScaleMode = 'None'
    $w.FormBorderStyle = 'FixedDialog'
    $w.MaximizeBox = $false
    $w.MinimizeBox = $false
    $w.StartPosition = 'CenterScreen'
    $w.TopMost = $true
    $w.AutoSize = $true
    $w.AutoSizeMode = 'GrowAndShrink'
    Set-UiIcon $w
    Set-UiWindow $w
    $flow = New-Flow
    $flow.Padding = New-Object Windows.Forms.Padding((S 14))
    $flow.Controls.Add((New-Label -Text $Text -MaxWidth (S 500)))
    $left = New-Label -Text ' ' -Color (Get-UiColor 'Dim')
    $flow.Controls.Add($left)
    $bar = New-Flow -Direction 'LeftToRight'
    $bar.Margin = New-Object Windows.Forms.Padding(0, (S 8), 0, 0)
    $bOk = New-Button -Text $Ok -Width 150 -Accent
    $bOk.Add_Click({ $state.Ok = $true; $w.Close() })
    $bSkip = New-Button -Text $Skip -Width 150
    $bSkip.Add_Click({ $w.Close() })
    $bar.Controls.AddRange(@($bOk, $bSkip))
    $flow.Controls.Add($bar)
    $w.Controls.Add($flow)
    $timer = New-Object Windows.Forms.Timer
    $timer.Interval = 500
    $tick = {
        $rest = [TimeSpan]::FromMinutes($Minutes) - $state.Clock.Elapsed
        if ($rest.TotalSeconds -le 0) { $timer.Stop(); if ($OkWhenOver) { $state.Ok = $true }; $w.Close() } else { $left.Text = '{0} {1}:{2:00}' -f $Countdown, [int][math]::Floor($rest.TotalMinutes), $rest.Seconds }
    }
    $timer.Add_Tick($tick)
    $w.Add_Shown({ & $tick; $timer.Start(); $w.Activate() })
    try { [void]$w.ShowDialog() } finally { $timer.Dispose(); $w.Dispose() }
    return [bool]$state.Ok
}

# ---------------------------------------------------------------- selection window

# Why an app with "TickIf" got ticked, by the hardware flag it names: the text, and the hardware field listing what was found.
$script:TickIfReasons = @{
    HasLogitechGMouse = @{ Text = 'a Logitech G mouse it supports is plugged in'; Found = 'LogitechGMice' }
    HasSamsungSsd     = @{ Text = 'this PC has a Samsung SSD'; Found = 'SamsungSsds' }
}

# Ticked at the start and by "Defaults": Default apps, and TickIf apps when that hardware flag is set
# and their NotWith app isn't installed. Apps that are already installed never are.
function Test-AppPreTicked {
    param($App, $Hw, [string[]]$InstalledApps = @())
    if ($InstalledApps -contains $App.Name) { return $false }
    if ($App.Default) { return $true }
    if ($App.TickIf -and $Hw -and [bool]$Hw.($App.TickIf)) {
        return -not ($App.NotWith -and $InstalledApps -contains $App.NotWith)
    }
    return $false
}

function Show-PostInstallGui {
    param(
        [Parameter(Mandatory)]$Hw,
        [Parameter(Mandatory)]$Catalog,
        [Parameter(Mandatory)]$Apps,
        [Parameter(Mandatory)]$Settings,
        $DetectedTimeZone,
        [bool]$Online = $true,
        $NvidiaDrivers = @(),   # Get-NvidiaDriveDrivers: the FoxOS drivers on Google Drive that support this card
        [int]$NvidiaUnfit = 0,  # how many there are that don't
        $NvidiaUnknown = @(),   # those that do, but whose SHA-256 isn't known: the app doesn't start them
        [switch]$NvidiaListFailed,  # the folder couldn't be read, so nobody knows what is in it
        $NvidiaOfficial = $null,  # Get-NvidiaCardDriver: NVIDIA's own newest driver for this card
        [string[]]$InstalledApps = @(),   # Get-InstalledApps: shown as installed and left unticked
        $RgbInstalled = $null,  # Get-RgbToolsInstalled: step 9 is left unticked when OpenRGB and PawnIO both are (and OpenRGB's service is off)
        [switch]$DriversOnly,   # "Only install drivers" is ticked when the window opens
        [string]$SnapshotDir    # save a picture of every tab and close without a choice, instead of waiting for the user
    )
    $wide = 940   # usable content width in unscaled pixels
    $state = @{ Result = $null; Page = 0 }

    $form = New-Object Windows.Forms.Form
    $form.Text = $Settings.Title
    $form.Font = $script:FontUi
    $form.AutoScaleMode = 'None'
    Set-UiSize $form -Width 1010 -Height 760 -MinWidth 820 -MinHeight 600
    $form.StartPosition = 'CenterScreen'
    Set-UiIcon $form
    Set-UiWindow $form

    # Header
    $header = New-Object Windows.Forms.Panel
    $header.Dock = 'Top'
    $header.Height = S 72
    $header.BackColor = Get-UiColor 'Header'
    $t = New-Label -Text $Settings.Title -Font $script:FontTitle -Color (Get-UiColor 'HeaderFore')
    $t.Location = New-Object Drawing.Point((S 14), (S 8))
    $gpuText = (@($Hw.Gpus | ForEach-Object Name) -join ', ')
    if (-not $gpuText) { $gpuText = 'no GPU detected' }
    $sub = New-Label -Text ("{0} {1}   |   {2}   |   {3}" -f $Hw.BoardManufacturer, $Hw.BoardProduct, $Hw.CpuName, $gpuText) -Color (Get-UiColor 'HeaderDim')
    $sub.Location = New-Object Drawing.Point((S 16), (S 42))
    $header.Controls.AddRange(@($t, $sub))
    if ($Settings.Credits) {
        if ($Settings.Credits.MadeBy) {
            $by = New-Label -Text "made by $($Settings.Credits.MadeBy)" -Font $script:FontBold -Color $script:Accent
            $by.Location = New-Object Drawing.Point(($t.Left + $t.PreferredWidth + (S 6)), (S 17))
            $header.Controls.Add($by)
        }
        $links = New-CreditBar -Credits $Settings.Credits
        $header.Controls.Add($links)
        $placeLinks = { $links.Location = New-Object Drawing.Point(($header.ClientSize.Width - $links.PreferredSize.Width - (S 10)), (S 12)) }
        $header.Add_Resize($placeLinks)
        & $placeLinks
    }

    # Footer
    $footer = New-Object Windows.Forms.Panel
    $footer.Dock = 'Bottom'
    $footer.Height = S 52
    if (Test-DarkUi) {
        $footer.BackColor = Get-UiColor 'Surface'
        $footer.Add_Paint({ param($s, $e) $pen = New-Object Drawing.Pen (Get-UiColor 'Border'); $e.Graphics.DrawLine($pen, 0, 0, $s.Width, 0); $pen.Dispose() })
    }
    $start = New-Button -Text 'Start' -Width 130 -Accent
    $cancel = New-Button -Text 'Cancel' -Width 100
    $start.Anchor = 'Right,Top'
    $cancel.Anchor = 'Right,Top'
    $footer.Controls.AddRange(@($start, $cancel))
    $noteText = {
        param([bool]$Only)
        if ($script:IsDryRun) { 'DRY RUN: nothing will be downloaded or installed.' } elseif (-not $Online) { 'No internet connection: only offline steps will work.' }
        else { "$(if ($Only) { 'Only drivers: nothing else is installed or changed.' } else { 'Nothing is installed until you press Start.' }) Progress is in the black window$(if ($Hw.HasNvidia) { ', and the NVIDIA installer needs your clicks' })." }
    }
    $noteLbl = New-Label -Text (& $noteText $false) -Color $(if ($script:IsDryRun -or -not $Online) { Get-UiColor 'Bad' } else { Get-UiColor 'Dim' })
    $noteLbl.Location = New-Object Drawing.Point((S 12), (S 16))
    $footer.Controls.Add($noteLbl)
    $placeButtons = {
        $start.Location = New-Object Drawing.Point(($footer.ClientSize.Width - $start.Width - (S 14)), (S 10))
        $cancel.Location = New-Object Drawing.Point(($start.Left - $cancel.Width - (S 8)), (S 10))
    }
    $footer.Add_Resize($placeButtons)

    # ---------------- Drivers tab
    $drvPage = New-Object Windows.Forms.Panel
    $drvPage.Padding = New-Object Windows.Forms.Padding((S 8))
    $drvLayout = New-Object Windows.Forms.TableLayoutPanel
    $drvLayout.Dock = 'Fill'
    $drvLayout.ColumnCount = 1
    $drvLayout.RowCount = 4
    [void]$drvLayout.RowStyles.Add((New-Object Windows.Forms.RowStyle('AutoSize')))
    [void]$drvLayout.RowStyles.Add((New-Object Windows.Forms.RowStyle('AutoSize')))
    [void]$drvLayout.RowStyles.Add((New-Object Windows.Forms.RowStyle('Percent', 100)))
    [void]$drvLayout.RowStyles.Add((New-Object Windows.Forms.RowStyle('AutoSize')))

    $boardLine = "Motherboard: {0} {1} (BIOS {2})    CPU: {3}" -f $Hw.BoardManufacturer, $Hw.BoardProduct, $Hw.BiosVersion, $Hw.CpuName
    $drvInfo = New-Label -Text ($boardLine + "`r`n" + $Catalog.Status.Message) -MaxWidth (S $wide) -Color $(if ($Catalog.Status.Ok) { Get-UiColor 'Good' } else { Get-UiColor 'Warn' })
    $drvLayout.Controls.Add($drvInfo, 0, 0)

    $missingText = "Listed: drivers made for a device in this PC (matched by hardware ID) that are newer than the installed one. Not ticked: graphics drivers (unless Intel graphics is all this PC has), sound on Windows' own driver, updates for storage controllers, mice, headsets and sound add-ons, and packages that would also change such a device."
    if ($Hw.MissingDevices.Count) {
        $missingText += "`r`nDevices without a working driver: " + ((@($Hw.MissingDevices | ForEach-Object { "$($_.Name) [$($_.Category)]" }) | Select-Object -Unique) -join ', ')
    }
    if ($Catalog.Status.UpToDate.Count) {
        $utd = @($Catalog.Status.UpToDate)
        $missingText += "`r`nAlready up to date: " + (@($utd | Select-Object -First 8) -join ', ') + $(if ($utd.Count -gt 8) { " and $($utd.Count - 8) more" } else { '' })
    }
    if ($Catalog.Status.Uncovered.Count) {
        $missingText += "`r`nNo driver here fits: " + ($Catalog.Status.Uncovered -join ', ') + ' - check the support page.'
    }
    if ($Catalog.Status.Monitors.Count) {
        $missingText += "`r`nNo driver with a color profile found for your monitor. It works without. If you want one, look here: $(@($Catalog.Status.Monitors | ForEach-Object { "$($_.Name) - $($_.Url)" }) -join ', ')"
    }
    foreach ($m in $Catalog.Status.MonitorsFine) { $missingText += "`r`nNothing to install for your monitor: $m." }
    if ($Hw.SwitchedOff) {
        $missingText += "`r`nNot looked at, because they are switched off in Device Manager: " + (@($Hw.SwitchedOff | Select-Object -First 8) -join ', ') + $(if (@($Hw.SwitchedOff).Count -gt 8) { " and $(@($Hw.SwitchedOff).Count - 8) more" } else { '' })
    }
    if ($Catalog.Status.MonitorListDown) { $missingText += "`r`nThe list of monitor drivers couldn't be read. Start FoxOS Post-Install again later for your monitor's color profile." }
    $drvLayout.Controls.Add((New-Label -Text $missingText -MaxWidth (S $wide) -Color $(if ($Catalog.Status.Uncovered.Count) { Get-UiColor 'Bad' } else { Get-UiColor 'Dim' })), 0, 1)

    $lv = New-Object Windows.Forms.ListView
    $lv.Dock = 'Fill'
    $lv.View = 'Details'
    $lv.CheckBoxes = $true
    $lv.FullRowSelect = $true
    $lv.GridLines = $true
    $lv.HideSelection = $true
    foreach ($col in @(@('Category', 82), @('Driver', 222), @('New version', 100), @('Installed', 116), @('Date', 82), @('Source', 80), @('Match', 88), @('For device', 330))) {
        [void]$lv.Columns.Add($col[0], (S $col[1]))
    }
    $lv.ShowItemToolTips = $true
    Set-UiListView $lv
    foreach ($d in $Catalog.Items) {
        $it = New-Object Windows.Forms.ListViewItem($d.Category)
        [void]$it.SubItems.Add($d.Title)
        [void]$it.SubItems.Add($d.Version)
        [void]$it.SubItems.Add($d.Installed)
        [void]$it.SubItems.Add($(if ($d.Date) { $d.Date.ToString('yyyy-MM-dd') } else { '' }))
        [void]$it.SubItems.Add($(if ($d.Source -eq 'catalog') { 'MS Catalog' } else { $d.Source }))
        [void]$it.SubItems.Add($d.Match)
        [void]$it.SubItems.Add($d.Reason)
        $it.ToolTipText = $(if ($d.Devices.Count) { 'Fits: ' + ($d.Devices -join "`r`n      ") } else { $d.Reason }) + $(if ($d.AlsoChanges.Count) { "`r`nWindows would also give it to: " + ($d.AlsoChanges -join ', ') }) + $(if ($d.Source -eq 'catalog') { "`r`nFrom the Microsoft Update Catalog, $($d.Size)" } else { '' })
        $it.Tag = $d
        $it.Checked = [bool]$d.Recommended
        if ($d.Recommended) { $it.Font = $script:FontBold }
        [void]$lv.Items.Add($it)
    }
    $drvLayout.Controls.Add($lv, 0, 2)

    $drvButtons = New-Flow -Direction 'LeftToRight' -Wrap $true
    $bRec = New-Button -Text 'Select recommended' -Width 150
    $bRec.Add_Click({ foreach ($i in $lv.Items) { $i.Checked = [bool]$i.Tag.Recommended } })
    $bNone = New-Button -Text 'Select none' -Width 110
    $bNone.Add_Click({ foreach ($i in $lv.Items) { $i.Checked = $false } })
    $bSupport = New-Button -Text 'Open support page' -Width 150
    $bSupport.Tag = $Catalog.Status.SupportUrl
    $bSupport.Add_Click({ if ($this.Tag) { try { Open-ForUser $this.Tag } catch {} } })
    $cbSilent = New-CheckBox -Text 'Install silently where possible' -Checked $true
    $cbSilent.Margin = New-Object Windows.Forms.Padding((S 12), (S 8), (S 3), (S 3))
    $cbSupport = New-CheckBox -Text 'Open the support page at the end' -Checked (-not $Catalog.Status.Ok)
    $cbSupport.Margin = $cbSilent.Margin
    $cbRescan = New-CheckBox -Text 'Afterwards scan for new devices and install their drivers too (until no new ones turn up)' -Checked $Online
    $tip = New-Object Windows.Forms.ToolTip
    $tip.SetToolTip($cbRescan, "Some devices only show up once another one has its driver: Intel's ME driver adds two or three software devices.")
    $drvButtons.MaximumSize = New-Object Drawing.Size((S $wide), 0)
    $drvButtons.Controls.AddRange(@($bRec, $bNone, $bSupport, $cbSilent, $cbSupport, $cbRescan))
    $drvLayout.Controls.Add($drvButtons, 0, 3)
    $drvPage.Controls.Add($drvLayout)

    # ---------------- Browser tab
    $brPage, $brFlow = New-ScrollPage
    $brFlow.Controls.Add((New-Label -Text 'Guide step 3 - install a browser. Chrome and Brave use the installers from the Desktop\Browsers folder; the others come from winget.' -MaxWidth (S $wide)))
    $brChecks = @()
    foreach ($b in $Settings.Browsers) {
        $installed = Test-AnyPath $b.DetectPaths
        $src = if ($b.LocalFilter -and -not $b.PreferWinget -and (Find-DesktopFile -Folder 'Browsers' -Filter $b.LocalFilter)) { 'Browsers folder' } else { 'winget' }
        $txt = "{0}   ({1})" -f $b.Name, $(if ($installed) { 'already installed' } else { $src })
        $c = New-CheckBox -Text $txt -Checked $false -Tag $b.Key
        $c.Margin = New-Object Windows.Forms.Padding((S 16), (S 4), (S 3), (S 4))
        $brChecks += $c
        $brFlow.Controls.Add($c)
    }
    $brFlow.Controls.Add((New-Label -Text ' '))
    $cbBrTweaks = New-CheckBox -Text 'Also run the FoxOS browser tweaks from 2. Tweaking\Tweaks\Network\Browsers Tweaks for the browsers selected above' -Checked $true -MaxWidth (S $wide)
    $brFlow.Controls.Add($cbBrTweaks)
    $brFlow.Controls.Add((New-Label -Text ("Chrome: privacy/AI policies + hardening, removes old Google services.`r`n" +
                "Brave: turns off Rewards, Wallet, VPN, News and Leo AI, removes its services.`r`n" +
                "Firefox: telemetry policy, removes the crash reporter and maintenance service.`r`n" +
                "Chrome and Brave still update themselves, Firefox does while it is open.") -Color (Get-UiColor 'Dim') -MaxWidth (S $wide)))

    # ---------------- GPU tab
    $gpuPage, $gpuFlow = New-ScrollPage
    foreach ($g in $Hw.Gpus) {
        $ver = if ($g.Vendor -eq 'NVIDIA') { ConvertTo-NvidiaVersion $g.DriverVersion } else { '' }
        if (-not $ver) { $ver = $g.DriverVersion }
        $gpuFlow.Controls.Add((New-Label -Text ("{0}: {1}" -f $g.Name, $(if ($g.HasVendorDriver) { "driver $ver installed" } else { 'no vendor driver installed yet' })) -Font $script:FontBold))
    }
    $nv = @{}
    $nvList = @($NvidiaDrivers | Where-Object { $_ })
    $cbAmdPage = $null
    if ($Hw.HasNvidia) {
        $nvGpu = $Hw.Gpus | Where-Object { $_.Vendor -eq 'NVIDIA' -and $_.HasVendorDriver } | Select-Object -First 1
        $nvInstalled = if ($nvGpu) { ConvertTo-NvidiaVersion $nvGpu.DriverVersion } else { '' }

        $grp, $in = New-Group -Text 'NVIDIA driver (guide step 4)' -Width ($wide - 20)
        $nv.Drive = New-RadioButton -Text 'FoxOS stripped driver from Google Drive - downloads it (about 1 GB) and opens its installer'
        $nv.DriveList = New-Object Windows.Forms.ComboBox
        $nv.DriveList.DropDownStyle = 'DropDownList'
        $nv.DriveList.Width = S 440
        $nv.DriveList.Font = $script:FontUi
        $nv.DriveList.Margin = New-Object Windows.Forms.Padding((S 24), 0, (S 3), (S 6))
        if ($nvList.Count) { foreach ($d in $nvList) { [void]$nv.DriveList.Items.Add($d.Label) } }
        elseif (@($NvidiaUnknown).Count) { [void]$nv.DriveList.Items.Add('Not on the list of checked drivers yet - the folder opens in your browser') }
        elseif ($NvidiaUnfit) { [void]$nv.DriveList.Items.Add('None of the FoxOS drivers supports this card') }
        else { [void]$nv.DriveList.Items.Add("Couldn't list the folder - it opens in your browser instead") }
        $nv.DriveList.SelectedIndex = 0
        Set-UiCombo $nv.DriveList
        $choice = Get-NvidiaChoice -Drivers $nvList -Unfit $(if (@($NvidiaUnknown).Count) { 0 } else { $NvidiaUnfit }) -ListFailed:($NvidiaListFailed -or @($NvidiaUnknown).Count) -Official $NvidiaOfficial -Installed $nvInstalled -DriverOk ([bool]$Hw.NvidiaDriverOk)
        $nv.Drive.Enabled = $choice.Drive
        $nv.Official = if ($choice.Official) { New-RadioButton -Text "NVIDIA's own driver $($NvidiaOfficial.Version), the newest one for this card - downloads it and opens its installer" } else { $null }
        $nv.NVCleanstall = New-RadioButton -Text 'NVCleanstall (from the Desktop, or installed with winget) - builds the newest driver without the NVIDIA App'
        $nv.Skip = New-RadioButton -Text "Don't install a driver now"
        $in.Controls.AddRange(@(@($nv.Drive, $nv.DriveList, $nv.Official, $nv.NVCleanstall, $nv.Skip) | Where-Object { $_ }))

        $nv[$choice.Pick].Checked = $true
        $nv.DriveList.Enabled = $nv.Drive.Checked -and $nvList.Count -gt 0
        $nv.Drive.Add_CheckedChanged({ $nv.DriveList.Enabled = $nv.Drive.Checked -and $nvList.Count -gt 0 })
        $byHand = @($NvidiaUnknown | ForEach-Object { $_.Label -replace '\s+\(.*$' }) -join ', '
        $nvNote = $choice.Note + $(if ($byHand) { " In the FoxOS folder on Google Drive, to install by hand: $byHand." }) + ' In the installer, leave "NVIDIA App" unticked unless you clip with it: the driver alone gives better latency.'
        $in.Controls.Add((New-Label -Text $nvNote -Color (Get-UiColor 'Dim') -MaxWidth (S ($wide - 50))))
        $gpuFlow.Controls.Add($grp)

        $grp2, $in2 = New-Group -Text 'After the driver is installed' -Width ($wide - 20)
        $nvcpInstalled = @(Get-StoreApps -Name 'NVIDIACorp.NVIDIAControlPanel').Count -gt 0
        $nv.Cp = New-CheckBox -Text ('Install NVIDIA Control Panel (Tweaking folder, else Microsoft Store) and enable its service' + $(if ($nvcpInstalled) { ' (already installed)' } else { '' })) -Checked (-not $nvcpInstalled)
        $nv.Profile = New-CheckBox -Text 'Import the "FoxOS Main" profile with NVIDIA Profile Inspector (the 3D settings of guide step 4.1)' -Checked $true
        $nv.App = New-CheckBox -Text 'Install the NVIDIA App (only if you clip/record with it - it adds background load)' -Checked $false
        $in2.Controls.AddRange(@($nv.Cp, $nv.Profile, $nv.App))
        $nv.After = $grp2
        $nv.LeftOut = New-Label -Text 'Only drivers: the NVIDIA Control Panel, the FoxOS profile and the NVIDIA App are left out. Untick "Only install drivers" at the top to get them too.' -Color (Get-UiColor 'Dim') -MaxWidth (S ($wide - 20))
        $nv.LeftOut.Visible = $false
        $gpuFlow.Controls.AddRange(@($grp2, $nv.LeftOut))
    }
    if ($Hw.HasAmdGpu) {
        $cbAmdPage = New-CheckBox -Text 'Open the AMD Adrenalin driver download page at the end' -Checked (-not ($Hw.Gpus | Where-Object { $_.Vendor -eq 'AMD' -and $_.HasVendorDriver }))
        $gpuFlow.Controls.Add($cbAmdPage)
    }
    if (-not $Hw.HasNvidia -and -not $Hw.HasAmdGpu) {
        $has = @($Catalog.Items | Where-Object Category -eq 'Graphics').Count
        $gpuFlow.Controls.Add((New-Label -Text ('No NVIDIA or AMD graphics card detected - nothing to do here.' + $(if ($has) { ' The driver for your graphics is on the Drivers tab.' })) -Color (Get-UiColor 'Dim')))
    }

    # ---------------- Apps tab
    $appPage = New-Object Windows.Forms.Panel
    $appPage.Padding = New-Object Windows.Forms.Padding((S 8))
    $appTop = New-Flow -Direction 'LeftToRight' -Wrap $true
    $appTop.Dock = 'Top'
    $appTop.Controls.Add((New-Label -Text 'Guide step 7 - tick the apps you use. They install silently; log into them afterwards. * = opens the download page instead. Apps that are already installed are marked and left unticked.' -MaxWidth (S 640)))
    $bDef = New-Button -Text 'Defaults' -Width 90
    $bClr = New-Button -Text 'Clear all' -Width 90
    $appTop.Controls.AddRange(@($bDef, $bClr))
    $appFlow = New-Object Windows.Forms.FlowLayoutPanel
    $appFlow.Dock = 'Fill'
    $appFlow.AutoScroll = $true
    $appFlow.WrapContents = $true
    Set-DarkNative $appFlow
    $appChecks = New-Object System.Collections.Generic.List[object]
    $colW = 296
    foreach ($grpName in ($Apps | ForEach-Object Category | Select-Object -Unique)) {
        $grp, $in = New-Group -Text $grpName -Width $colW
        foreach ($a in ($Apps | Where-Object Category -eq $grpName)) {
            $have = $InstalledApps -contains $a.Name
            $label = if ($a.Id -or $a.GitHub -or $a.Download) { $a.Name } else { "$($a.Name) *" }
            if ($a.Clicks) { $label += ' (needs your clicks)' }
            if ($have) { $label += ' (installed)' }
            $c = New-CheckBox -Text $label -Checked (Test-AppPreTicked -App $a -Hw $Hw -InstalledApps $InstalledApps) -Tag $a -MaxWidth (S ($colW - 30))
            if ($have) { $c.ForeColor = Get-UiColor 'Dim' }
            $tipText = if ($a.Id) { "winget: $($a.Id)" } elseif ($a.GitHub) { "Latest release from github.com/$($a.GitHub)" } elseif ($a.Download) { "Latest version from $(([uri]($a.Download -replace '[{}]')).Host)" } else { "Opens $($a.Url)" }
            if ($have) {
                $ifTicked = if ($a.Id) { ' If ticked, winget skips it when it recognises it, otherwise it installs a second copy.' }
                            elseif ($a.GitHub -or $a.Download) { ' If ticked, it is skipped.' }
                $tipText = "Already installed - leave it unticked.$ifTicked`r`n$tipText"
            }
            elseif ($a.TickIf -and [bool]$Hw.($a.TickIf)) {
                $r = $script:TickIfReasons[$a.TickIf]
                $why = if ($r) { $r.Text } else { "this PC has $($a.TickIf -replace '^Has')" }
                if ($r -and $r.Found -and @($Hw.($r.Found)).Count) { $why += ' (' + (@($Hw.($r.Found)) -join ', ') + ')' }
                $tipText = if ($c.Checked) { "Ticked because $why.`r`n$tipText" } else { "Not ticked although ${why}: $($a.NotWith) is installed.`r`n$tipText" }
            }
            if ($a.Note) { $tipText += "`r`n$($a.Note)" }
            $tip.SetToolTip($c, $tipText)
            $in.Controls.Add($c)
            $appChecks.Add($c)
        }
        $appFlow.Controls.Add($grp)
    }
    $bDef.Add_Click({ foreach ($c in $appChecks) { $c.Checked = Test-AppPreTicked -App $c.Tag -Hw $Hw -InstalledApps $InstalledApps } })
    $bClr.Add_Click({ foreach ($c in $appChecks) { $c.Checked = $false } })
    $appPage.Controls.Add($appFlow)
    $appPage.Controls.Add($appTop)

    # ---------------- System & Tweaks tab
    $sysPage, $sysFlow = New-ScrollPage
    $grpTz, $inTz = New-Group -Text 'Time zone (guide step 6)' -Width ($wide - 20)
    $zones = [TimeZoneInfo]::GetSystemTimeZones()
    $cbo = New-Object Windows.Forms.ComboBox
    $cbo.DropDownStyle = 'DropDownList'
    $cbo.Width = S 560
    $cbo.Font = $script:FontUi
    foreach ($z in $zones) { [void]$cbo.Items.Add($z.DisplayName) }
    $current = [TimeZoneInfo]::Local.Id
    $wantId = if ($DetectedTimeZone) { $DetectedTimeZone.WindowsId } else { $current }
    $idx = 0
    for ($i = 0; $i -lt $zones.Count; $i++) { if ($zones[$i].Id -eq $wantId) { $idx = $i } }
    $cbo.SelectedIndex = $idx
    Set-UiCombo $cbo
    $inTz.Controls.Add($cbo)
    $tzNote = if ($DetectedTimeZone) {
        if ($DetectedTimeZone.WindowsId -eq $current) { "Your internet connection is in $($DetectedTimeZone.Iana) - the time zone is already correct." }
        else { "Detected from your internet connection: $($DetectedTimeZone.Iana). Currently set: $current." }
    } else { "Couldn't detect the time zone automatically. Currently set: $current." }
    $inTz.Controls.Add((New-Label -Text $tzNote -Color (Get-UiColor 'Dim')))
    $cbSync = New-CheckBox -Text 'Sync the clock with the internet time server now' -Checked $true
    $inTz.Controls.Add($cbSync)
    $sysFlow.Controls.Add($grpTz)

    $grpRgb, $inRgb = New-Group -Text 'RGB (guide step 9)' -Width ($wide - 20)
    $rgbBoth = [bool]($RgbInstalled -and $RgbInstalled.OpenRgb -and $RgbInstalled.PawnIo)
    $rgbSvcOn = [bool]($RgbInstalled -and $RgbInstalled.OpenRgbServiceOn)
    $rgbText = 'Install OpenRGB (without its background service) and PawnIO'
    $rgbTip = 'OpenRGB is installed without the Windows service that would run it in the background all the time; if that service exists, it is stopped and disabled. Open OpenRGB as administrator for RAM and motherboard RGB.'
    if ($rgbBoth -and $rgbSvcOn) {
        $rgbText += ' (both installed - turns off the OpenRGB service)'
        $rgbTip = 'OpenRGB and PawnIO are already installed and are skipped, but OpenRGB''s background service is on. Ticked, so it gets stopped and disabled.'
    } elseif ($rgbBoth) {
        $rgbText += ' (both installed)'
        $rgbTip = 'OpenRGB and PawnIO are already installed and OpenRGB''s background service is off, so this is left unticked. If ticked, both are skipped anyway.'
    } elseif ($RgbInstalled -and $RgbInstalled.OpenRgb) {
        $rgbText += ' (OpenRGB installed)'
        $rgbTip = 'OpenRGB is already installed and is skipped - only PawnIO gets installed. OpenRGB''s background service is stopped and disabled if it is on.'
    } elseif ($RgbInstalled -and $RgbInstalled.PawnIo) {
        $rgbText += ' (PawnIO installed)'
        $rgbTip = 'PawnIO is already installed and is skipped - only OpenRGB gets installed, without its background service.'
    }
    $rgbTick = (-not $rgbBoth) -or $rgbSvcOn
    $cbRgb = New-CheckBox -Text $rgbText -Checked $rgbTick
    if (-not $rgbTick) { $cbRgb.ForeColor = Get-UiColor 'Dim' }
    if ($rgbTip) { $tip.SetToolTip($cbRgb, $rgbTip) }
    $inRgb.Controls.Add($cbRgb)
    $sysFlow.Controls.Add($grpRgb)

    $grpWin, $inWin = New-Group -Text 'Windows (guide steps 10 and 11)' -Width ($wide - 20)
    $storeOff = Get-StoreProblem
    $cbStore = New-CheckBox -Text "Update the Microsoft Store apps and open Library > Updates$(if ($storeOff) { ' (the Store is switched off on this PC)' })" -Checked ($Online -and -not $storeOff)
    $cbIndex = New-CheckBox -Text ("Turn off content indexing on {0} for every folder and file (takes a few minutes)" -f $env:SystemDrive) -Checked $true
    $inWin.Controls.AddRange(@($cbStore, $cbIndex))
    $sysFlow.Controls.Add($grpWin)

    $grpTw, $inTw = New-Group -Text 'App tweaks (guide steps 8 and 12)' -Width ($wide - 20)
    # Ticked for apps that get installed now; one that was there before may be in use, and its script closes it.
    $cbDisc = New-CheckBox -Text 'Run the Discord debloat script (closes Discord; run it again after Discord updates)' -Checked ($InstalledApps -notcontains 'Discord')
    $cbOverlay = New-CheckBox -Text 'Remove the Discord overlay too, and with it the "Playing ..." in your status' -Checked $false
    $cbOverlay.Margin = New-Object Windows.Forms.Padding((S 24), (S 3), (S 3), (S 3))
    $cbOverlay.Enabled = $cbDisc.Checked
    $cbDisc.Add_CheckedChanged({ $cbOverlay.Enabled = $cbDisc.Checked })
    $cbSpot = New-CheckBox -Text 'Run the Spotify debloat script (keeps only the English language pack)' -Checked ($InstalledApps -notcontains 'Spotify')
    $cbAb = New-CheckBox -Text 'Apply the guide settings to MSI Afterburner (no autostart, voltage control unlocked, never check for updates)' -Checked $true
    $cbExit = New-CheckBox -Text 'ExitLag: disable its ExitLagPmService service (if ExitLag is installed)' -Checked $true
    $cbAuto = New-CheckBox -Text "Don't let the apps installed now start with Windows (mouse, keyboard and RGB software still does)" -Checked $true
    $tip.SetToolTip($cbAuto, "Fewer programs in the background. You can still open them any time.`r`nTo turn one on again: Task Manager > Startup apps.")
    $inTw.Controls.AddRange(@($cbDisc, $cbOverlay, $cbSpot, $cbAb, $cbExit, $cbAuto))
    $inTw.Controls.Add((New-Label -Text 'The settings you change by hand in Discord, Spotify, Steam, Epic, OBS, ExitLag and your browser are in the checklist at the end (How button).' -Color (Get-UiColor 'Dim') -MaxWidth (S ($wide - 60))))
    $sysFlow.Controls.Add($grpTw)

    $grpEnd, $inEnd = New-Group -Text 'When finished' -Width ($wide - 20)
    $cbGuide = New-CheckBox -Text 'Add the settings you change by hand to the checklist at the end (logins and failed items are always on it)' -Checked $true
    $cbReboot = New-CheckBox -Text 'Restart the PC automatically when everything is done' -Checked $false
    $inEnd.Controls.AddRange(@($cbGuide, $cbReboot))
    $sysFlow.Controls.Add($grpEnd)

    # ---------------- tab bar (instead of a TabControl, whose tab strip can't be colored)
    $pageList = @(@('Drivers', $drvPage), @('Browser', $brPage), @('GPU', $gpuPage), @('Apps', $appPage), @('System & Tweaks', $sysPage))
    $tabBar = New-Object Windows.Forms.Panel
    $tabBar.Dock = 'Top'
    $tabBar.Height = S 36
    $tabBar.BackColor = Get-UiColor 'Header'
    $tabRow = New-Object Windows.Forms.FlowLayoutPanel
    $tabRow.Dock = 'Fill'
    $tabRow.WrapContents = $false
    $tabRow.Padding = New-Object Windows.Forms.Padding((S 10), (S 2), 0, 0)
    $cbOnly = New-CheckBox -Text 'Only install drivers'
    $cbOnly.Dock = 'Right'
    $cbOnly.ForeColor = Get-UiColor 'HeaderFore'
    $cbOnly.Padding = New-Object Windows.Forms.Padding(0, (S 3), (S 14), 0)
    $tip.SetToolTip($cbOnly, "Installs what is ticked on the Drivers tab and the driver picked on the GPU tab.`r`nNo apps, browsers, tweaks or settings: nothing else on this PC is changed.")
    $tabBar.Controls.AddRange(@($tabRow, $cbOnly))
    $pageHost = New-Object Windows.Forms.Panel
    $pageHost.Dock = 'Fill'
    $tabButtons = New-Object System.Collections.Generic.List[object]
    $selectPage = {
        param([int]$Index)
        for ($i = 0; $i -lt $pageList.Count; $i++) {
            $on = $i -eq $Index
            $b = $tabButtons[$i]
            $b.BackColor = if ($on) { Get-UiColor 'Back' } else { Get-UiColor 'Header' }
            $b.ForeColor = if ($on) { Get-UiColor 'Fore' } else { Get-UiColor 'HeaderDim' }
            $b.FlatAppearance.MouseOverBackColor = if ($on) { Get-UiColor 'Back' } else { Get-UiColor 'TabHover' }
            $b.FlatAppearance.MouseDownBackColor = $b.FlatAppearance.MouseOverBackColor
            $b.Font = if ($on) { $script:FontBold } else { $script:FontUi }
        }
        for ($i = 0; $i -lt $pageList.Count; $i++) { $pageList[$i][1].Visible = ($i -eq $Index) }
        $state.Page = $Index
    }
    for ($i = 0; $i -lt $pageList.Count; $i++) {
        $b = New-Object Windows.Forms.Button
        $b.UseMnemonic = $false
        $b.Text = $pageList[$i][0]
        $b.FlatStyle = 'Flat'
        $b.FlatAppearance.BorderSize = 0
        $b.Size = New-Object Drawing.Size(([Windows.Forms.TextRenderer]::MeasureText($b.Text, $script:FontBold).Width + (S 30)), (S 34))
        $b.Margin = New-Object Windows.Forms.Padding(0, 0, (S 2), 0)
        $b.Cursor = [Windows.Forms.Cursors]::Hand
        $b.Tag = $i
        $b.Add_Click({ & $selectPage ([int]$this.Tag) })
        $tabButtons.Add($b)
        $tabRow.Controls.Add($b)
        $page = $pageList[$i][1]
        $page.Dock = 'Fill'
        $pageHost.Controls.Add($page)
    }
    & $selectPage 0
    # "Only install drivers" puts everything else away; Start leaves it out (Select-DriverChoices).
    $driverPages = 'Drivers', 'GPU'
    $setMode = {
        $only = $cbOnly.Checked
        for ($i = 0; $i -lt $pageList.Count; $i++) { if ($driverPages -notcontains $pageList[$i][0]) { $tabButtons[$i].Visible = -not $only } }
        if ($nv.After) { $nv.After.Visible = -not $only; $nv.LeftOut.Visible = $only }
        $start.Text = if ($only) { 'Install drivers' } else { 'Start' }
        $noteLbl.Text = & $noteText $only
        if ($only -and $driverPages -notcontains $pageList[$state.Page][0]) { & $selectPage 0 }
    }
    $cbOnly.Add_CheckedChanged($setMode)
    $cbOnly.Checked = [bool]$DriversOnly

    # Docking runs from the last added control: header on top, then the tab bar, the footer, and the page area.
    $form.Controls.Add($pageHost)
    $form.Controls.Add($footer)
    $form.Controls.Add($tabBar)
    $form.Controls.Add($header)
    $form.AcceptButton = $start
    $form.CancelButton = $cancel
    $form.Add_Shown({
        & $placeButtons
        $form.Activate()
        if ($SnapshotDir) {
            $form.TopMost = $true
            foreach ($only in $false, $true) {
                $cbOnly.Checked = $only
                for ($i = 0; $i -lt $pageList.Count; $i++) {
                    if ($only -and $driverPages -notcontains $pageList[$i][0]) { continue }
                    & $selectPage $i
                    Save-UiSnapshot -Form $form -Path (Join-Path $SnapshotDir ('{0}{1}.png' -f $(if ($only) { 'only-drivers' } else { 'tab' }), $i))
                }
            }
            $cancel.PerformClick()
        }
    })

    $cancel.Add_Click({ $form.DialogResult = 'Cancel'; $form.Close() })
    $start.Add_Click({
        # A package that Windows would also give to a device it isn't offered for: named once more before it is approved.
        $also = @($lv.Items | Where-Object { $_.Checked -and $_.Tag.AlsoChanges.Count } | ForEach-Object { "$($_.Tag.Title) $($_.Tag.Version)`r`n     also changes: $($_.Tag.AlsoChanges -join ', ')" })
        if ($also -and [Windows.Forms.MessageBox]::Show($form, "These drivers would also change other devices of this PC that work now:`r`n`r`n$($also -join "`r`n")`r`n`r`nIf Windows starts from one of them, a driver that doesn't fit could keep it from starting. Install them anyway?", $Settings.Title, 'YesNo', 'Warning', 'Button2') -ne 'Yes') { & $selectPage 0; return }
        $useDrive = [bool]($Hw.HasNvidia -and $nv.Drive.Checked)
        $driveFile = if ($useDrive -and $nvList.Count) { $nvList[$nv.DriveList.SelectedIndex] } else { $null }
        $state.Result = [pscustomobject]@{
            Drivers         = @($lv.Items | Where-Object Checked | ForEach-Object { $_.Tag.Url })
            DriversAlsoChange = @($lv.Items | Where-Object Checked | ForEach-Object { Get-DevicesToApprove -Item $_.Tag })   # agreed to just now
            DriversSilent   = $cbSilent.Checked
            RescanDevices   = $cbRescan.Checked
            OpenSupportPage = $cbSupport.Checked
            Browsers        = @($brChecks | Where-Object Checked | ForEach-Object Tag)
            BrowserTweaks   = $cbBrTweaks.Checked
            Nvidia          = [pscustomobject]@{
                DriverMethod  = if (-not $Hw.HasNvidia) { 'Skip' } elseif ($nv.Official -and $nv.Official.Checked) { 'Official' } elseif ($useDrive) { 'Drive' } elseif ($nv.NVCleanstall.Checked) { 'NVCleanstall' } else { 'Skip' }
                DriveFileId   = if ($driveFile) { $driveFile.Id } else { '' }
                DriveFileName = if ($driveFile) { $driveFile.Name } else { '' }
                OfficialVersion = if ($NvidiaOfficial) { $NvidiaOfficial.Version } else { '' }
                OfficialUrl   = if ($NvidiaOfficial) { $NvidiaOfficial.Url } else { '' }
                ControlPanel  = [bool]($Hw.HasNvidia -and $nv.Cp.Checked)
                Profile       = [bool]($Hw.HasNvidia -and $nv.Profile.Checked)
                App           = [bool]($Hw.HasNvidia -and $nv.App.Checked)
            }
            AmdDriverPage   = [bool]($cbAmdPage -and $cbAmdPage.Checked)
            Apps            = @($appChecks | Where-Object Checked | ForEach-Object { $_.Tag.Name })
            TimeZoneId      = $zones[$cbo.SelectedIndex].Id
            SyncClock       = $cbSync.Checked
            Rgb             = $cbRgb.Checked
            DiscordDebloat  = $cbDisc.Checked
            DiscordOverlay  = $cbDisc.Checked -and $cbOverlay.Checked
            SpotifyDebloat  = $cbSpot.Checked
            AfterburnerSettings = $cbAb.Checked
            ExitLagService  = $cbExit.Checked
            NoAutostart     = $cbAuto.Checked
            StoreUpdates    = $cbStore.Checked
            DisableIndexing = $cbIndex.Checked
            ShowChecklist   = $cbGuide.Checked
            Reboot          = $cbReboot.Checked
            DriversOnly     = $cbOnly.Checked
        }
        if ($cbOnly.Checked) { $state.Result = Select-DriverChoices -Choices $state.Result }
        $form.DialogResult = 'OK'
        $form.Close()
    })

    [void]$form.ShowDialog()
    $form.Dispose()
    return $state.Result
}

# ---------------------------------------------------------------- finish window

# Read-only text window for the "How" button of a checklist item (settings to change by hand).
function Show-TextWindow {
    param([string]$Title, [string]$Text)
    $w = New-Object Windows.Forms.Form
    $w.Text = $Title
    $w.Font = $script:FontUi
    $w.AutoScaleMode = 'None'
    Set-UiSize $w -Width 700 -Height 640
    $w.StartPosition = 'CenterParent'
    $w.ShowInTaskbar = $false
    $w.MinimizeBox = $false
    Set-UiWindow $w
    $box = New-Object Windows.Forms.TextBox
    $box.Multiline = $true
    $box.ReadOnly = $true
    $box.ScrollBars = 'Vertical'
    $box.WordWrap = $true
    $box.Dock = 'Fill'
    $box.BorderStyle = 'None'
    $box.Font = New-Object Drawing.Font('Segoe UI', 10)
    $box.Text = ($Text -replace "`r?`n", "`r`n")
    $box.BackColor = Get-UiColor 'Surface'
    $box.ForeColor = Get-UiColor 'Fore'
    $pad = New-Object Windows.Forms.Panel
    $pad.Dock = 'Fill'
    $pad.Padding = New-Object Windows.Forms.Padding((S 12))
    $pad.BackColor = Get-UiColor 'Surface'
    $pad.Controls.Add($box)
    $bar = New-Flow -Direction 'RightToLeft'
    $bar.Dock = 'Bottom'
    $bar.AutoSize = $true
    $bar.Padding = New-Object Windows.Forms.Padding((S 6))
    $ok = New-Button -Text 'Close' -Width 100 -Accent
    $ok.Add_Click({ $w.Close() })
    $bar.Controls.Add($ok)
    $w.Controls.Add($pad)
    $w.Controls.Add($bar)
    $w.AcceptButton = $ok
    $w.CancelButton = $ok
    $w.Add_Shown({ Set-DarkNative $box; $box.SelectionLength = 0; $ok.Focus() })
    [void]$w.ShowDialog()
    $w.Dispose()
}

function Show-FinishWindow {
    param(
        [Parameter(Mandatory)]$Results,
        $ManualSteps = @(),
        [bool]$RebootNeeded = $false,
        [string]$Title = 'Post-Install',
        [string]$LogFile,
        $Credits,              # "Credits" from config\settings.json
        [string]$Report,       # Get-SupportReport: what "Copy report" copies
        [string]$StepsFile,    # Save-StepsPage: the same list as a page on the Desktop
        [string]$SnapshotDir   # save a picture and close, instead of waiting for the user
    )
    $failed = @($Results | Where-Object Status -eq 'Failed').Count

    $form = New-Object Windows.Forms.Form
    $form.Text = "$Title - finished"
    $form.Font = $script:FontUi
    $form.AutoScaleMode = 'None'
    Set-UiSize $form -Width 940 -Height 720
    $form.StartPosition = 'CenterScreen'
    $form.TopMost = $true
    Set-UiIcon $form
    Set-UiWindow $form

    $layout = New-Object Windows.Forms.TableLayoutPanel
    $layout.Dock = 'Fill'
    $layout.Padding = New-Object Windows.Forms.Padding((S 10))
    $layout.ColumnCount = 1
    $layout.RowCount = 7
    foreach ($rs in @('AutoSize', 'Percent', 'AutoSize', 'Percent', 'AutoSize', 'AutoSize', 'AutoSize')) {
        $style = if ($rs -eq 'Percent') { New-Object Windows.Forms.RowStyle('Percent', 50) } else { New-Object Windows.Forms.RowStyle('AutoSize') }
        [void]$layout.RowStyles.Add($style)
    }

    $manual = @($Results | Where-Object Status -eq 'Manual').Count
    $headline = if ($failed) { "Finished - $failed item(s) didn't work (red rows)." + $(if ($ManualSteps.Count) { ' See the steps below.' }) }
                elseif ($manual) { "Finished - $manual item(s) still need you (orange rows)." }
                else { 'Finished - everything selected was processed.' }
    if ($RebootNeeded) { $headline += '  A restart is needed to finish driver installs.' }
    $layout.Controls.Add((New-Label -Text $headline -Font $script:FontTitle -MaxWidth ($form.ClientSize.Width - (S 40)) -Color $(if ($failed) { Get-UiColor 'Bad' } else { Get-UiColor 'Good' })), 0, 0)

    $lv = New-Object Windows.Forms.ListView
    $lv.Dock = 'Fill'
    $lv.View = 'Details'
    $lv.FullRowSelect = $true
    $lv.GridLines = $true
    foreach ($col in @(@('Status', 80), @('Task', 380), @('Details', 400))) { [void]$lv.Columns.Add($col[0], (S $col[1])) }
    Set-UiListView $lv
    foreach ($r in $Results) {
        $it = New-Object Windows.Forms.ListViewItem($r.Status)
        [void]$it.SubItems.Add($r.Task)
        [void]$it.SubItems.Add($r.Detail)
        $it.ForeColor = switch ($r.Status) {
            'Failed' { Get-UiColor 'Bad' }
            'Manual' { Get-UiColor 'Warn' }
            'OK'     { Get-UiColor 'Good' }
            default  { Get-UiColor 'Dim' }
        }
        [void]$lv.Items.Add($it)
    }
    $layout.Controls.Add($lv, 0, 1)

    $layout.Controls.Add((New-Label -Text 'Remaining steps - tick them off as you go:' -Font $script:FontBold), 0, 2)
    $steps = New-Object Windows.Forms.FlowLayoutPanel
    $steps.Dock = 'Fill'
    $steps.AutoScroll = $true
    $steps.FlowDirection = 'TopDown'
    $steps.WrapContents = $false
    $steps.BorderStyle = 'FixedSingle'
    if (Test-DarkUi) { $steps.BackColor = Get-UiColor 'Surface' }
    Set-DarkNative $steps
    foreach ($m in $ManualSteps) {
        $row = New-Flow -Direction 'LeftToRight'
        $btn = New-Button -Text 'Open' -Width 70
        $btn.Tag = $m.Url
        $btn.Enabled = [bool]$m.Url
        $btn.Add_Click({ if ($this.Tag) { try { Open-ForUser $this.Tag } catch {} } })
        $how = New-Button -Text 'How' -Width 60
        $how.Tag = @{ Title = $m.Title; Text = $m.Details }
        $how.Enabled = [bool]$m.Details
        $how.Add_Click({ if ($this.Tag.Text) { Show-TextWindow -Title $this.Tag.Title -Text $this.Tag.Text } })
        $text = $m.Title
        if ($m.Note) { $text += "  ($($m.Note))" }
        $cb = New-CheckBox -Text $text -MaxWidth (S 720)
        $cb.Margin = New-Object Windows.Forms.Padding((S 3), (S 9), (S 3), (S 3))
        $row.Controls.AddRange(@($btn, $how, $cb))
        $steps.Controls.Add($row)
    }
    if (-not $ManualSteps.Count) { $steps.Controls.Add((New-Label -Text 'Nothing left to do.')) }
    $layout.Controls.Add($steps, 0, 3)
    if ($StepsFile) {
        $saved = New-Object Windows.Forms.LinkLabel
        $saved.UseMnemonic = $false
        $saved.AutoSize = $true
        $saved.Font = $script:FontUi
        $saved.Text = "This list is saved on your Desktop too, also for after a restart: $([IO.Path]::GetFileName($StepsFile))"
        $saved.LinkArea = New-Object Windows.Forms.LinkArea(($saved.Text.Length - [IO.Path]::GetFileName($StepsFile).Length), [IO.Path]::GetFileName($StepsFile).Length)
        $saved.LinkColor = $script:Accent
        $saved.ActiveLinkColor = $script:AccentHot
        $saved.VisitedLinkColor = $script:Accent
        $saved.Margin = New-Object Windows.Forms.Padding((S 3), (S 6), (S 3), (S 2))
        $saved.Tag = $StepsFile
        $saved.Add_LinkClicked({ try { Open-ForUser $this.Tag } catch {} })
        $layout.Controls.Add($saved, 0, 4)
    }

    $buttons = New-Flow -Direction 'RightToLeft'
    $buttons.Dock = 'Fill'
    $state = @{ Action = 'Close' }
    $bClose = New-Button -Text 'Close' -Width 100
    $bClose.Add_Click({ $form.Close() })
    $bRestart = New-Button -Text 'Restart now' -Width 120 -Accent:$RebootNeeded
    $bRestart.Add_Click({ $state.Action = 'Restart'; $form.Close() })
    $bLog = New-Button -Text 'Open log' -Width 100
    $bLog.Tag = $LogFile
    $bLog.Add_Click({ if ($this.Tag -and (Test-Path -LiteralPath $this.Tag)) { if (Test-AlwaysAdmin) { Start-Process notepad.exe -ArgumentList ('"{0}"' -f $this.Tag) } else { Open-ForUser $this.Tag } } })
    $bReport = New-Button -Text 'Copy report' -Width 120
    $bReport.Tag = $Report
    $bReport.Enabled = [bool]$Report
    $bReport.Add_Click({ try { [Windows.Forms.Clipboard]::SetText($this.Tag); $this.Text = 'Copied' } catch { $this.Text = 'Try again' } })
    $tipR = New-Object Windows.Forms.ToolTip
    $tipR.SetToolTip($bReport, "Your PC's parts and what happened, short enough for one Discord message. Nothing personal in it.")
    $buttons.Controls.AddRange(@($bClose, $bRestart, $bLog, $bReport))
    $layout.Controls.Add($buttons, 0, 5)
    if ($Credits) { $layout.Controls.Add((New-CreditBar -Credits $Credits -WithName -NameColor $script:Accent), 0, 6) }

    $form.Controls.Add($layout)
    $form.Add_Shown({
        $form.Activate()
        $form.TopMost = $false
        if ($SnapshotDir) {
            $form.TopMost = $true
            Save-UiSnapshot -Form $form -Path (Join-Path $SnapshotDir 'finish.png')
            $form.Close()
        }
    })
    [void]$form.ShowDialog()
    $form.Dispose()
    return $state.Action
}

# The finish window with made-up results: one of each kind (for -SnapshotDir).
function Show-SampleFinishWindow {
    param([Parameter(Mandatory)]$Settings, [string]$LogFile, [Parameter(Mandatory)][string]$SnapshotDir)
    $results = foreach ($r in @('Time zone', 'OK', 'W. Europe Standard Time'), @('Driver: Realtek Audio 6.0.9889.1', 'OK', 'Realtek High Definition Audio: 6.0.9700.1 -> 6.0.9889.1'), @('Steam', 'OK', ''),
        @('7-Zip', 'Skipped', 'already installed'), @('Razer Synapse 4', 'Manual', 'its installer is open now and needs your clicks'), @('Battle.net', 'Failed', 'its download server refused (winget 0x80190193)')) {
        [pscustomobject]@{ Task = $r[0]; Status = $r[1]; Detail = $r[2]; Url = ''; Tab = 'Apps' }
    }
    $steps = foreach ($s in @("Battle.net didn't work", 'its download server refused (winget 0x80190193)', 'https://download.battle.net/en-us/desktop', 'What went wrong: this is only a sample.'),
        @('Finish installing Razer Synapse 4', 'click through its installer; if you closed it, get it here', 'https://www.razer.com/synapse-4', ''), @('Steam: log in', '', '', '')) {
        [pscustomobject]@{ Title = $s[0]; Note = $s[1]; Url = $s[2]; Details = $s[3] }
    }
    [void](Show-FinishWindow -Results @($results) -ManualSteps @($steps) -RebootNeeded $true -Title $Settings.Title -LogFile $LogFile -Credits $Settings.Credits -Report 'a sample' -StepsFile "$env:USERPROFILE\Desktop\$script:StepsFileName" -SnapshotDir $SnapshotDir)
}
