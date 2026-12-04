# WinForms GUI: the selection window shown before anything is installed, and the checklist shown at the end.
# Windows PowerShell 5.1 compatible. Keep this file ASCII-only.

Add-Type -AssemblyName System.Windows.Forms
Add-Type -AssemblyName System.Drawing

$script:UiScale = 1.0

function Initialize-Gui {
    try {
        if (-not ('PostInstall.Dpi' -as [type])) {
            Add-Type -Namespace PostInstall -Name Dpi -MemberDefinition '[DllImport("user32.dll")] public static extern bool SetProcessDPIAware();'
        }
        [void][PostInstall.Dpi]::SetProcessDPIAware()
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
$script:HeaderBg  = [Drawing.Color]::FromArgb(255, 32, 34, 40)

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
    if ($MaxWidth -gt 0) { $c.MaximumSize = New-Object Drawing.Size($MaxWidth, 0) }
    $c.Font = $script:FontUi
    $c.Margin = New-Object Windows.Forms.Padding((S 3), (S 3), (S 3), (S 3))
    return $c
}

function New-Button {
    param([string]$Text, [int]$Width = 150)
    $b = New-Object Windows.Forms.Button
    $b.Text = $Text
    $b.Font = $script:FontUi
    $b.Size = New-Object Drawing.Size((S $Width), (S 30))
    $b.Margin = New-Object Windows.Forms.Padding((S 3), (S 3), (S 6), (S 3))
    return $b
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

function New-Group {
    param([string]$Text, [int]$Width)
    $g = New-Object Windows.Forms.GroupBox
    $g.Text = $Text -replace '&', '&&'   # GroupBox has no UseMnemonic switch
    $g.Font = $script:FontBold
    $g.AutoSize = $true
    $g.AutoSizeMode = 'GrowAndShrink'
    $g.MinimumSize = New-Object Drawing.Size((S $Width), 0)
    $g.MaximumSize = New-Object Drawing.Size((S $Width), 0)
    $g.Padding = New-Object Windows.Forms.Padding((S 8), (S 6), (S 8), (S 6))
    $g.Margin = New-Object Windows.Forms.Padding((S 6))
    $inner = New-Flow
    $inner.Location = New-Object Drawing.Point((S 10), (S 24))
    $inner.MaximumSize = New-Object Drawing.Size((S ($Width - 24)), 0)
    $inner.Font = $script:FontUi
    $g.Controls.Add($inner)
    return @($g, $inner)
}

function New-ScrollPage {
    param([string]$Title)
    $page = New-Object Windows.Forms.TabPage
    $page.Text = $Title
    $page.Font = $script:FontUi
    $page.Padding = New-Object Windows.Forms.Padding((S 8))
    $page.UseVisualStyleBackColor = $true
    $flow = New-Object Windows.Forms.FlowLayoutPanel
    $flow.Dock = 'Fill'
    $flow.AutoScroll = $true
    $flow.FlowDirection = 'TopDown'
    $flow.WrapContents = $false
    $page.Controls.Add($flow)
    return @($page, $flow)
}

# ---------------------------------------------------------------- selection window

function Show-PostInstallGui {
    param(
        [Parameter(Mandatory)]$Hw,
        [Parameter(Mandatory)]$Catalog,
        [Parameter(Mandatory)]$Apps,
        [Parameter(Mandatory)]$Settings,
        $DetectedTimeZone,
        [bool]$Online = $true,
        [string]$SnapshotDir   # testing aid: save a PNG of every tab and close instead of waiting for the user
    )
    $wide = 940   # usable content width in unscaled pixels

    $form = New-Object Windows.Forms.Form
    $form.Text = $Settings.Title
    $form.Font = $script:FontUi
    $form.AutoScaleMode = 'None'
    $form.Size = New-Object Drawing.Size((S 1010), (S 760))
    $form.MinimumSize = New-Object Drawing.Size((S 820), (S 600))
    $form.StartPosition = 'CenterScreen'
    try { $form.Icon = [Drawing.Icon]::ExtractAssociatedIcon("$env:windir\System32\msiexec.exe") } catch {}

    # Header
    $header = New-Object Windows.Forms.Panel
    $header.Dock = 'Top'
    $header.Height = S 72
    $header.BackColor = $script:HeaderBg
    $t = New-Label -Text $Settings.Title -Font $script:FontTitle -Color ([Drawing.Color]::White)
    $t.Location = New-Object Drawing.Point((S 14), (S 8))
    $gpuText = (@($Hw.Gpus | ForEach-Object Name) -join ', ')
    if (-not $gpuText) { $gpuText = 'no GPU detected' }
    $sub = New-Label -Text ("{0} {1}   |   {2}   |   {3}" -f $Hw.BoardManufacturer, $Hw.BoardProduct, $Hw.CpuName, $gpuText) -Color ([Drawing.Color]::Gainsboro)
    $sub.Location = New-Object Drawing.Point((S 16), (S 42))
    $header.Controls.AddRange(@($t, $sub))

    # Footer
    $footer = New-Object Windows.Forms.Panel
    $footer.Dock = 'Bottom'
    $footer.Height = S 52
    $start = New-Button -Text 'Start' -Width 130
    $start.BackColor = $script:Accent
    $start.ForeColor = [Drawing.Color]::White
    $start.FlatStyle = 'Flat'
    $start.Font = $script:FontBold
    $cancel = New-Button -Text 'Cancel' -Width 100
    $start.Anchor = 'Right,Top'
    $cancel.Anchor = 'Right,Top'
    $footer.Controls.AddRange(@($start, $cancel))
    $note = if ($script:IsDryRun) { 'DRY RUN: nothing will be downloaded or installed.' } elseif (-not $Online) { 'No internet connection: only offline steps will work.' } else { 'Nothing is installed until you press Start. Progress is shown in the console window.' }
    $noteLbl = New-Label -Text $note -Color $(if ($script:IsDryRun -or -not $Online) { [Drawing.Color]::Firebrick } else { [Drawing.Color]::DimGray })
    $noteLbl.Location = New-Object Drawing.Point((S 12), (S 16))
    $footer.Controls.Add($noteLbl)
    $placeButtons = {
        $start.Location = New-Object Drawing.Point(($footer.ClientSize.Width - $start.Width - (S 14)), (S 10))
        $cancel.Location = New-Object Drawing.Point(($start.Left - $cancel.Width - (S 8)), (S 10))
    }
    $footer.Add_Resize($placeButtons)

    $tabs = New-Object Windows.Forms.TabControl
    $tabs.Dock = 'Fill'
    $tabs.Font = $script:FontUi
    $tabs.Padding = New-Object Drawing.Point((S 14), (S 5))

    # ---------------- Drivers tab
    $drvPage = New-Object Windows.Forms.TabPage
    $drvPage.Text = 'Drivers'
    $drvPage.Padding = New-Object Windows.Forms.Padding((S 8))
    $drvPage.UseVisualStyleBackColor = $true
    $drvLayout = New-Object Windows.Forms.TableLayoutPanel
    $drvLayout.Dock = 'Fill'
    $drvLayout.ColumnCount = 1
    $drvLayout.RowCount = 4
    [void]$drvLayout.RowStyles.Add((New-Object Windows.Forms.RowStyle('AutoSize')))
    [void]$drvLayout.RowStyles.Add((New-Object Windows.Forms.RowStyle('AutoSize')))
    [void]$drvLayout.RowStyles.Add((New-Object Windows.Forms.RowStyle('Percent', 100)))
    [void]$drvLayout.RowStyles.Add((New-Object Windows.Forms.RowStyle('AutoSize')))

    $boardLine = "Motherboard: {0} {1} (BIOS {2})    CPU: {3}" -f $Hw.BoardManufacturer, $Hw.BoardProduct, $Hw.BiosVersion, $Hw.CpuName
    $drvInfo = New-Label -Text ($boardLine + "`r`n" + $Catalog.Status.Message) -MaxWidth (S $wide) -Color $(if ($Catalog.Status.Ok) { [Drawing.Color]::DarkGreen } else { [Drawing.Color]::DarkOrange })
    $drvLayout.Controls.Add($drvInfo, 0, 0)

    $missingText = 'Only drivers made for a device in this PC (matched by hardware ID) and newer than the installed version are listed. Ticked: devices with no driver, an older version, or (network, Wi-Fi, Bluetooth) only the generic Windows driver.'
    if ($Hw.MissingDevices.Count) {
        $missingText += "`r`nDevices without a working driver: " + ((@($Hw.MissingDevices | ForEach-Object { "$($_.Name) [$($_.Category)]" }) | Select-Object -Unique) -join ', ')
    }
    if ($Catalog.Status.UpToDate.Count) {
        $missingText += "`r`nAlready up to date: " + ($Catalog.Status.UpToDate -join ', ')
    }
    if ($Catalog.Status.Uncovered.Count) {
        $missingText += "`r`nNo driver here fits: " + ($Catalog.Status.Uncovered -join ', ') + ' - check the support page.'
    }
    $drvLayout.Controls.Add((New-Label -Text $missingText -MaxWidth (S $wide) -Color $(if ($Catalog.Status.Uncovered.Count) { [Drawing.Color]::Firebrick } else { [Drawing.Color]::DimGray })), 0, 1)

    $lv = New-Object Windows.Forms.ListView
    $lv.Dock = 'Fill'
    $lv.View = 'Details'
    $lv.CheckBoxes = $true
    $lv.FullRowSelect = $true
    $lv.GridLines = $true
    $lv.HideSelection = $true
    foreach ($col in @(@('Category', 70), @('Driver', 230), @('New version', 110), @('Installed', 110), @('Date', 76), @('Source', 70), @('Match', 80), @('For device', 290))) {
        [void]$lv.Columns.Add($col[0], (S $col[1]))
    }
    $lv.ShowItemToolTips = $true
    foreach ($d in $Catalog.Items) {
        $it = New-Object Windows.Forms.ListViewItem($d.Category)
        [void]$it.SubItems.Add($d.Title)
        [void]$it.SubItems.Add($d.Version)
        [void]$it.SubItems.Add($d.Installed)
        [void]$it.SubItems.Add($(if ($d.Date) { $d.Date.ToString('yyyy-MM-dd') } else { '' }))
        [void]$it.SubItems.Add($d.Source)
        [void]$it.SubItems.Add($d.Match)
        [void]$it.SubItems.Add($d.Reason)
        $it.ToolTipText = $(if ($d.Devices.Count) { 'Fits: ' + ($d.Devices -join "`r`n      ") } else { $d.Reason })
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
    $bSupport.Add_Click({ if ($this.Tag) { Start-Process $this.Tag } })
    $cbSilent = New-CheckBox -Text 'Install silently where possible' -Checked $true
    $cbSilent.Margin = New-Object Windows.Forms.Padding((S 12), (S 8), (S 3), (S 3))
    $cbSupport = New-CheckBox -Text 'Open the support page at the end' -Checked (-not $Catalog.Status.Ok)
    $cbSupport.Margin = $cbSilent.Margin
    $drvButtons.Controls.AddRange(@($bRec, $bNone, $bSupport, $cbSilent, $cbSupport))
    $drvLayout.Controls.Add($drvButtons, 0, 3)
    $drvPage.Controls.Add($drvLayout)

    # ---------------- Browser tab
    $brPage, $brFlow = New-ScrollPage -Title 'Browser'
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
    $brFlow.Controls.Add((New-Label -Text ("Chrome: privacy/AI policies + hardening, removes the Google updater services.`r`n" +
                "Brave: removes the updater services, turns off Rewards, Wallet, VPN, News and Leo AI.`r`n" +
                "Firefox: telemetry policy, removes the crash reporter and maintenance service.`r`n" +
                "Removing the updater services stops automatic browser updates.") -Color ([Drawing.Color]::DimGray) -MaxWidth (S $wide)))

    # ---------------- GPU tab
    $gpuPage, $gpuFlow = New-ScrollPage -Title 'GPU'
    foreach ($g in $Hw.Gpus) {
        $gpuFlow.Controls.Add((New-Label -Text ("{0}: {1}" -f $g.Name, $(if ($g.HasVendorDriver) { "driver $($g.DriverVersion) installed" } else { 'no vendor driver installed yet' })) -Font $script:FontBold))
    }
    $nv = @{}
    $cbAmdPage = $null
    if ($Hw.HasNvidia) {
        $grp, $in = New-Group -Text 'NVIDIA driver (guide step 4)' -Width ($wide - 20)
        $nv.NVCleanstall = New-Object Windows.Forms.RadioButton
        $nv.NVCleanstall.Text = 'NVCleanstall from the Desktop - driver only, without the NVIDIA App (best latency)'
        $nv.Guide = New-Object Windows.Forms.RadioButton
        $nv.Guide.Text = 'FoxOS driver from the Discord channel - opens the channel and waits while you install it'
        $nv.Skip = New-Object Windows.Forms.RadioButton
        $nv.Skip.Text = "Don't install a driver now"
        foreach ($r in $nv.NVCleanstall, $nv.Guide, $nv.Skip) { $r.AutoSize = $true; $r.Font = $script:FontUi; $r.Margin = New-Object Windows.Forms.Padding((S 3)); $in.Controls.Add($r) }
        if ($Hw.NvidiaDriverOk) { $nv.Skip.Checked = $true } else { $nv.NVCleanstall.Checked = $true }
        $gpuFlow.Controls.Add($grp)

        $grp2, $in2 = New-Group -Text 'After the driver is installed' -Width ($wide - 20)
        $nvcpInstalled = [bool](Get-AppxPackage -Name 'NVIDIACorp.NVIDIAControlPanel' -ErrorAction SilentlyContinue)
        $nv.Cp = New-CheckBox -Text ('Install NVIDIA Control Panel from the Tweaking folder and enable its service' + $(if ($nvcpInstalled) { ' (already installed)' } else { '' })) -Checked (-not $nvcpInstalled)
        $nv.Profile = New-CheckBox -Text 'Import the "FoxOS Main" profile with NVIDIA Profile Inspector' -Checked $true
        $nv.App = New-CheckBox -Text 'Install the NVIDIA App (only if you clip/record with it - it adds background load)' -Checked $false
        $in2.Controls.AddRange(@($nv.Cp, $nv.Profile, $nv.App))
        $in2.Controls.Add((New-Label -Text 'NVIDIA Control Panel settings (guide step 4.1) are listed in the checklist at the end.' -Color ([Drawing.Color]::DimGray)))
        $gpuFlow.Controls.Add($grp2)
    }
    if ($Hw.HasAmdGpu) {
        $cbAmdPage = New-CheckBox -Text 'Open the AMD Adrenalin driver download page at the end' -Checked (-not ($Hw.Gpus | Where-Object { $_.Vendor -eq 'AMD' -and $_.HasVendorDriver }))
        $gpuFlow.Controls.Add($cbAmdPage)
    }
    if (-not $Hw.HasNvidia -and -not $Hw.HasAmdGpu) {
        $gpuFlow.Controls.Add((New-Label -Text 'No NVIDIA or AMD graphics card detected - nothing to do here.' -Color ([Drawing.Color]::DimGray)))
    }

    # ---------------- Apps tab
    $appPage = New-Object Windows.Forms.TabPage
    $appPage.Text = 'Apps'
    $appPage.Padding = New-Object Windows.Forms.Padding((S 8))
    $appPage.UseVisualStyleBackColor = $true
    $appTop = New-Flow -Direction 'LeftToRight' -Wrap $true
    $appTop.Dock = 'Top'
    $appTop.Controls.Add((New-Label -Text 'Guide step 7 - tick the apps you use. They install silently with winget; log into them afterwards. * = opens the download page instead.' -MaxWidth (S 640)))
    $bDef = New-Button -Text 'Defaults' -Width 90
    $bClr = New-Button -Text 'Clear all' -Width 90
    $appTop.Controls.AddRange(@($bDef, $bClr))
    $appFlow = New-Object Windows.Forms.FlowLayoutPanel
    $appFlow.Dock = 'Fill'
    $appFlow.AutoScroll = $true
    $appFlow.WrapContents = $true
    $tip = New-Object Windows.Forms.ToolTip
    $appChecks = New-Object System.Collections.Generic.List[object]
    $colW = 296
    foreach ($grpName in ($Apps | ForEach-Object Category | Select-Object -Unique)) {
        $grp, $in = New-Group -Text $grpName -Width $colW
        foreach ($a in ($Apps | Where-Object Category -eq $grpName)) {
            $label = if ($a.Id) { $a.Name } else { "$($a.Name) *" }
            $c = New-CheckBox -Text $label -Checked ([bool]$a.Default) -Tag $a -MaxWidth (S ($colW - 30))
            $tipText = if ($a.Id) { "winget: $($a.Id)" } else { "Opens $($a.Url)" }
            if ($a.Note) { $tipText += "`r`n$($a.Note)" }
            $tip.SetToolTip($c, $tipText)
            $in.Controls.Add($c)
            $appChecks.Add($c)
        }
        $appFlow.Controls.Add($grp)
    }
    $bDef.Add_Click({ foreach ($c in $appChecks) { $c.Checked = [bool]$c.Tag.Default } })
    $bClr.Add_Click({ foreach ($c in $appChecks) { $c.Checked = $false } })
    $appPage.Controls.Add($appFlow)
    $appPage.Controls.Add($appTop)

    # ---------------- System & Tweaks tab
    $sysPage, $sysFlow = New-ScrollPage -Title 'System & Tweaks'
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
    $inTz.Controls.Add($cbo)
    $tzNote = if ($DetectedTimeZone) {
        if ($DetectedTimeZone.WindowsId -eq $current) { "Your internet connection is in $($DetectedTimeZone.Iana) - the time zone is already correct." }
        else { "Detected from your internet connection: $($DetectedTimeZone.Iana). Currently set: $current." }
    } else { "Couldn't detect the time zone automatically. Currently set: $current." }
    $inTz.Controls.Add((New-Label -Text $tzNote -Color ([Drawing.Color]::DimGray)))
    $cbSync = New-CheckBox -Text 'Sync the clock with the internet time server now' -Checked $true
    $inTz.Controls.Add($cbSync)
    $sysFlow.Controls.Add($grpTz)

    $grpRgb, $inRgb = New-Group -Text 'RGB (guide step 9)' -Width ($wide - 20)
    $cbRgb = New-CheckBox -Text 'Install OpenRGB (latest release from openrgb.org) and PawnIO' -Checked $true
    $inRgb.Controls.Add($cbRgb)
    $sysFlow.Controls.Add($grpRgb)

    $grpTw, $inTw = New-Group -Text 'App tweaks (guide step 12)' -Width ($wide - 20)
    $cbDisc = New-CheckBox -Text 'Run the Discord debloat script after installing (closes Discord, asks whether to remove the overlay)' -Checked $true
    $cbSpot = New-CheckBox -Text 'Run the Spotify debloat script after installing (keeps only the English language pack)' -Checked $true
    $inTw.Controls.AddRange(@($cbDisc, $cbSpot))
    $sysFlow.Controls.Add($grpTw)

    $grpEnd, $inEnd = New-Group -Text 'When finished' -Width ($wide - 20)
    $cbGuide = New-CheckBox -Text 'Show a checklist of the remaining guide steps (Discord channels, logins, failed items)' -Checked $true
    $cbReboot = New-CheckBox -Text 'Restart the PC automatically when everything is done' -Checked $false
    $inEnd.Controls.AddRange(@($cbGuide, $cbReboot))
    $sysFlow.Controls.Add($grpEnd)

    foreach ($p in $drvPage, $brPage, $gpuPage, $appPage, $sysPage) { [void]$tabs.TabPages.Add($p) }

    $form.Controls.Add($tabs)
    $form.Controls.Add($footer)
    $form.Controls.Add($header)
    $form.AcceptButton = $start
    $form.CancelButton = $cancel
    $form.Add_Shown({
        & $placeButtons
        $form.Activate()
        if ($SnapshotDir) {
            for ($i = 0; $i -lt $tabs.TabPages.Count; $i++) {
                $tabs.SelectedIndex = $i
                [Windows.Forms.Application]::DoEvents()
                $bmp = New-Object Drawing.Bitmap($form.Width, $form.Height)
                $form.DrawToBitmap($bmp, (New-Object Drawing.Rectangle(0, 0, $form.Width, $form.Height)))
                $bmp.Save((Join-Path $SnapshotDir ('tab{0}.png' -f $i)), [Drawing.Imaging.ImageFormat]::Png)
                $bmp.Dispose()
            }
            $start.PerformClick()
        }
    })

    $state = @{ Result = $null }
    $cancel.Add_Click({ $form.DialogResult = 'Cancel'; $form.Close() })
    $start.Add_Click({
        $state.Result = [pscustomobject]@{
            Drivers         = @($lv.Items | Where-Object Checked | ForEach-Object { $_.Tag.Url })
            DriversSilent   = $cbSilent.Checked
            OpenSupportPage = $cbSupport.Checked
            Browsers        = @($brChecks | Where-Object Checked | ForEach-Object Tag)
            BrowserTweaks   = $cbBrTweaks.Checked
            Nvidia          = [pscustomobject]@{
                DriverMethod = if (-not $Hw.HasNvidia) { 'Skip' } elseif ($nv.NVCleanstall.Checked) { 'NVCleanstall' } elseif ($nv.Guide.Checked) { 'Guide' } else { 'Skip' }
                ControlPanel = [bool]($Hw.HasNvidia -and $nv.Cp.Checked)
                Profile      = [bool]($Hw.HasNvidia -and $nv.Profile.Checked)
                App          = [bool]($Hw.HasNvidia -and $nv.App.Checked)
            }
            AmdDriverPage   = [bool]($cbAmdPage -and $cbAmdPage.Checked)
            Apps            = @($appChecks | Where-Object Checked | ForEach-Object { $_.Tag.Name })
            TimeZoneId      = $zones[$cbo.SelectedIndex].Id
            SyncClock       = $cbSync.Checked
            Rgb             = $cbRgb.Checked
            DiscordDebloat  = $cbDisc.Checked
            SpotifyDebloat  = $cbSpot.Checked
            ShowChecklist   = $cbGuide.Checked
            Reboot          = $cbReboot.Checked
        }
        $form.DialogResult = 'OK'
        $form.Close()
    })

    [void]$form.ShowDialog()
    $form.Dispose()
    return $state.Result
}

# ---------------------------------------------------------------- finish window

function Show-FinishWindow {
    param(
        [Parameter(Mandatory)]$Results,
        $ManualSteps = @(),
        [bool]$RebootNeeded = $false,
        [string]$Title = 'Post-Install',
        [string]$LogFile,
        [string]$SnapshotDir   # testing aid: save a PNG and close
    )
    $failed = @($Results | Where-Object Status -eq 'Failed').Count

    $form = New-Object Windows.Forms.Form
    $form.Text = "$Title - finished"
    $form.Font = $script:FontUi
    $form.AutoScaleMode = 'None'
    $form.Size = New-Object Drawing.Size((S 940), (S 720))
    $form.StartPosition = 'CenterScreen'
    $form.TopMost = $true

    $layout = New-Object Windows.Forms.TableLayoutPanel
    $layout.Dock = 'Fill'
    $layout.Padding = New-Object Windows.Forms.Padding((S 10))
    $layout.ColumnCount = 1
    $layout.RowCount = 5
    foreach ($rs in @('AutoSize', 'Percent', 'AutoSize', 'Percent', 'AutoSize')) {
        $style = if ($rs -eq 'Percent') { New-Object Windows.Forms.RowStyle('Percent', 50) } else { New-Object Windows.Forms.RowStyle('AutoSize') }
        [void]$layout.RowStyles.Add($style)
    }

    $headline = if ($failed) { "Finished - $failed item(s) need attention (red rows)." } else { 'Finished - everything selected was processed.' }
    if ($RebootNeeded) { $headline += '  A restart is needed to finish driver installs.' }
    $layout.Controls.Add((New-Label -Text $headline -Font $script:FontTitle -Color $(if ($failed) { [Drawing.Color]::Firebrick } else { [Drawing.Color]::DarkGreen })), 0, 0)

    $lv = New-Object Windows.Forms.ListView
    $lv.Dock = 'Fill'
    $lv.View = 'Details'
    $lv.FullRowSelect = $true
    $lv.GridLines = $true
    foreach ($col in @(@('Status', 80), @('Task', 380), @('Details', 400))) { [void]$lv.Columns.Add($col[0], (S $col[1])) }
    foreach ($r in $Results) {
        $it = New-Object Windows.Forms.ListViewItem($r.Status)
        [void]$it.SubItems.Add($r.Task)
        [void]$it.SubItems.Add($r.Detail)
        switch ($r.Status) {
            'Failed' { $it.ForeColor = [Drawing.Color]::Firebrick }
            'Manual' { $it.ForeColor = [Drawing.Color]::DarkOrange }
            'OK'     { $it.ForeColor = [Drawing.Color]::DarkGreen }
            default  { $it.ForeColor = [Drawing.Color]::DimGray }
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
    foreach ($m in $ManualSteps) {
        $row = New-Flow -Direction 'LeftToRight'
        $btn = New-Button -Text 'Open' -Width 70
        $btn.Tag = $m.Url
        $btn.Enabled = [bool]$m.Url
        $btn.Add_Click({ if ($this.Tag) { Start-Process $this.Tag } })
        $text = $m.Title
        if ($m.Note) { $text += "  ($($m.Note))" }
        $cb = New-CheckBox -Text $text -MaxWidth (S 780)
        $cb.Margin = New-Object Windows.Forms.Padding((S 3), (S 9), (S 3), (S 3))
        $row.Controls.AddRange(@($btn, $cb))
        $steps.Controls.Add($row)
    }
    if (-not $ManualSteps.Count) { $steps.Controls.Add((New-Label -Text 'Nothing left to do.')) }
    $layout.Controls.Add($steps, 0, 3)

    $buttons = New-Flow -Direction 'RightToLeft'
    $buttons.Dock = 'Fill'
    $state = @{ Action = 'Close' }
    $bClose = New-Button -Text 'Close' -Width 100
    $bClose.Add_Click({ $form.Close() })
    $bRestart = New-Button -Text 'Restart now' -Width 120
    if ($RebootNeeded) { $bRestart.BackColor = $script:Accent; $bRestart.ForeColor = [Drawing.Color]::White; $bRestart.FlatStyle = 'Flat' }
    $bRestart.Add_Click({ $state.Action = 'Restart'; $form.Close() })
    $bLog = New-Button -Text 'Open log' -Width 100
    $bLog.Tag = $LogFile
    $bLog.Add_Click({ if ($this.Tag -and (Test-Path -LiteralPath $this.Tag)) { Start-Process notepad.exe -ArgumentList ('"{0}"' -f $this.Tag) } })
    $buttons.Controls.AddRange(@($bClose, $bRestart, $bLog))
    $layout.Controls.Add($buttons, 0, 4)

    $form.Controls.Add($layout)
    $form.Add_Shown({
        $form.Activate()
        $form.TopMost = $false
        if ($SnapshotDir) {
            [Windows.Forms.Application]::DoEvents()
            $bmp = New-Object Drawing.Bitmap($form.Width, $form.Height)
            $form.DrawToBitmap($bmp, (New-Object Drawing.Rectangle(0, 0, $form.Width, $form.Height)))
            $bmp.Save((Join-Path $SnapshotDir 'finish.png'), [Drawing.Imaging.ImageFormat]::Png)
            $bmp.Dispose()
            $form.Close()
        }
    })
    [void]$form.ShowDialog()
    $form.Dispose()
    return $state.Action
}
