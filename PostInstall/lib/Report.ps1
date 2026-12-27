# What is left when a run is done: steps for everything that failed, a short report the customer can send, and the whole
# checklist as a web page on the Desktop, so that it survives a restart.
# Windows PowerShell 5.1 compatible. Keep this file ASCII-only.

$script:StepsFileName = 'FoxOS - what is left.html'

# Checklist entries for what failed or still waits for the customer, unless there is one for it already.
function Get-ResultSteps {
    param([Parameter(Mandatory)][AllowEmptyCollection()]$Results, $ManualSteps = @(), [string]$SupportUrl, [string]$HelpUrl)
    foreach ($r in $Results) {
        if ($r.Status -notin 'Failed', 'Manual') { continue }
        $name = ($r.Task -replace '^Driver: ', '' -replace '\s*\(.*$', '').Trim()
        if (@($ManualSteps | Where-Object { $_.Title -like "*$([Management.Automation.WildcardPattern]::Escape($name))*" }).Count) { continue }
        if ($r.Status -eq 'Manual') { [pscustomobject]@{ Title = "$($r.Task): $($r.Detail)"; Url = $r.Url; Note = ''; Details = '' }; continue }
        $isDriver = $r.Task -like 'Driver: *'
        $url = if ($r.Url) { [string]$r.Url } elseif ($isDriver) { $SupportUrl } else { '' }
        $what = if ($isDriver) { 'the driver' } else { '"' + $name + '"' }
        $how = @("What went wrong: $($r.Detail)", '', "1. Open FoxOS Post-Install again, tick $what once more and press Start. Everything else can stay unticked.")
        if ($url) { $how += "2. If it doesn't work again, get it by hand: $url" }
        $how += "$(if ($url) { 3 } else { 2 }). If you're stuck, click 'Copy report' and send it in the FoxOS Discord: $HelpUrl"
        [pscustomobject]@{ Title = "$($r.Task) didn't work"; Url = $url; Note = $r.Detail; Details = ($how -join "`n") }
    }
}

# Texts for others: without the name of the customer's Windows account, which is part of many paths.
function Hide-UserName {
    param([string]$Text)
    foreach ($p in @($env:USERPROFILE, $env:PUBLIC) | Where-Object { $_ }) { $Text = $Text -replace [regex]::Escape($p), '%USERPROFILE%' }
    # Names can hold spaces: up to the next backslash, or to the next space when none follows.
    return ($Text -replace '(?i)([A-Z]:\\Users\\)(?:[^\\"''<>|:*?\r\n]+(?=\\)|[^\\\s"'']+)', '$1...')
}

# What the owner needs to help: PC, version, what failed and the last warnings. Fits into one Discord message (2000 characters).
function Get-SupportReport {
    param([Parameter(Mandatory)]$Hw, [Parameter(Mandatory)][AllowEmptyCollection()]$Results, [string]$Version, [timespan]$Elapsed, [string]$LogFile, [int]$MaxLength = 1900)
    $gpu = (@($Hw.Gpus | ForEach-Object {
                $v = if ($_.Vendor -eq 'NVIDIA') { ConvertTo-NvidiaVersion $_.DriverVersion } else { '' }
                "$($_.Name)$(if ($_.HasVendorDriver) { ", driver $(if ($v) { $v } else { $_.DriverVersion })" } else { ', no driver at the start' })" }) -join ' + ')
    $lines = New-Object System.Collections.Generic.List[string]
    $lines.Add("FoxOS Post-Install $Version, $(Get-Date -Format 'yyyy-MM-dd HH:mm'), took $([int][math]::Ceiling($Elapsed.TotalMinutes)) min")
    $lines.Add("$($Hw.BoardManufacturer) $($Hw.BoardProduct) (BIOS $($Hw.BiosVersion)) | $($Hw.CpuName) | $gpu | $($Hw.RamGB) GB RAM | Windows $($Hw.OsBuild)")
    foreach ($kind in @('Failed', "Didn't work"), @('Manual', 'Left for the customer')) {
        $these = @($Results | Where-Object Status -eq $kind[0])
        if (-not $these) { continue }
        $lines.Add("$($kind[1]):")
        foreach ($r in $these) { $lines.Add("- $($r.Task): $($r.Detail)") }
    }
    $lines.Add("$(@($Results | Where-Object Status -eq 'OK').Count) steps OK, $(@($Results | Where-Object Status -eq 'Skipped').Count) skipped")
    # Warnings from the log that aren't in the list above.
    $seen = @($Results | ForEach-Object { [string]$_.Task })
    $warn = @()
    if ($LogFile -and (Test-Path -LiteralPath $LogFile)) {
        $warn = @(Get-Content -LiteralPath $LogFile -Encoding UTF8 | Where-Object { $_ -match '^\[[\d:]+\] \[[!x]\] (.+)$' } | ForEach-Object { $_ -replace '^\[[\d:]+\] \[[!x]\] ', '' } |
                Where-Object { $l = $_; -not @($seen | Where-Object { $l.StartsWith($_) -or $l -like "Failed *" -or $l -like "Manual *" }).Count } | Select-Object -Unique | Select-Object -Last 8)
    }
    if ($warn) { $lines.Add('Warnings:'); foreach ($w in $warn) { $lines.Add("- $w") } }
    $text = Hide-UserName ($lines -join "`r`n")
    if ($text.Length -gt $MaxLength) { $text = $text.Substring(0, $MaxLength - 25).TrimEnd() + "`r`n... (more in the log)" }
    return $text
}

function ConvertTo-HtmlText { param([string]$Text) return [Net.WebUtility]::HtmlEncode($Text) }

# The checklist as one web page that needs nothing else: with links, the settings behind "How" to fold out, boxes that stay
# ticked, and the report to copy.
function ConvertTo-StepsPage {
    param([Parameter(Mandatory)][AllowEmptyCollection()]$Steps, [Parameter(Mandatory)][AllowEmptyCollection()]$Results, [string]$Report, [string]$Version, [string]$HelpUrl, [string]$LogFile)
    $b = New-Object Text.StringBuilder
    [void]$b.Append(@'
<!DOCTYPE html>
<html lang="en"><head><meta charset="utf-8"><meta name="viewport" content="width=device-width, initial-scale=1">
<title>FoxOS - what is left</title>
<style>
:root{color-scheme:dark}
body{background:#121214;color:#e8e8ea;font:15px/1.5 "Segoe UI",sans-serif;margin:0;padding:28px 16px}
main{max-width:860px;margin:auto}
h1{font-size:24px;margin:0 0 4px}h2{font-size:17px;margin:30px 0 10px}
.dim{color:#a0a0a8}.bad{color:#f0645a}
ul{list-style:none;margin:0;padding:0}
li{background:#1c1c1f;border:1px solid #42424a;border-radius:8px;margin:8px 0;padding:10px 14px}
li.done{opacity:.45}
label{cursor:pointer}
input[type=checkbox]{width:17px;height:17px;margin:0 8px 0 0;vertical-align:-3px;accent-color:#ea6c20}
a{color:#f6843c}
a.go,button{display:inline-block;background:#2c2c31;color:#e8e8ea;border:1px solid #42424a;border-radius:6px;padding:4px 12px;margin:8px 8px 0 0;font:inherit;text-decoration:none;cursor:pointer}
button.main{background:#ea6c20;border-color:#ea6c20;color:#fff;font-weight:600}
summary{cursor:pointer;color:#f6843c;margin-top:8px}
pre{white-space:pre-wrap;overflow-wrap:anywhere;font:14px/1.5 "Segoe UI",sans-serif;margin:8px 0 2px}
pre.report{font-family:Consolas,monospace;font-size:13px;background:#1c1c1f;border:1px solid #42424a;border-radius:8px;padding:12px}
code{background:#2c2c31;border-radius:4px;padding:1px 6px;overflow-wrap:anywhere}
</style></head><body><main>
'@)
    [void]$b.Append("<h1>What is left to do</h1><div class=""dim"">FoxOS Post-Install $(ConvertTo-HtmlText $Version), $(Get-Date -Format 'yyyy-MM-dd HH:mm'). Tick off what you have done: the ticks stay when you close this page.</div>`n")
    [void]$b.Append("<h2>Your steps</h2>`n<ul>`n")
    $n = 0
    foreach ($s in $Steps) {
        $n++
        $bad = $s.Title -like "*didn't work"
        [void]$b.Append("<li><label$(if ($bad) { ' class="bad"' })><input type=""checkbox"" data-step=""$(ConvertTo-HtmlText $s.Title)"">$(ConvertTo-HtmlText $s.Title)</label>")
        if ($s.Note) { [void]$b.Append(" <span class=""dim"">($(ConvertTo-HtmlText $s.Note))</span>") }
        $url = [string]$s.Url
        if ($url -match '^(https?://|ms-)') { [void]$b.Append("<div><a class=""go"" href=""$(ConvertTo-HtmlText $url)"" target=""_blank"" rel=""noopener"">Open</a></div>") }
        elseif ($url) { [void]$b.Append("<div class=""dim"">To open it, press Win + R and paste <code>$(ConvertTo-HtmlText $url)</code></div>") }
        if ($s.Details) { [void]$b.Append("<details$(if ($bad) { ' open' })><summary>How</summary><pre>$(ConvertTo-HtmlText $s.Details)</pre></details>") }
        [void]$b.Append("</li>`n")
    }
    if (-not $n) { [void]$b.Append('<li>Nothing. Have fun!</li>') }
    $where = if ($HelpUrl) { ' in the <a href="' + (ConvertTo-HtmlText $HelpUrl) + '" target="_blank" rel="noopener">FoxOS Discord</a>' } else { '' }
    [void]$b.Append("</ul>`n<h2>Need help?</h2><div>Send this report$where. It holds your PC's parts and what happened, nothing personal.</div>`n")
    [void]$b.Append("<button class=""main"" id=""copy"">Copy report</button>`n<pre class=""report"" id=""report"">$(ConvertTo-HtmlText $Report)</pre>`n")
    if ($LogFile) { [void]$b.Append("<div class=""dim"">The complete log: <code>$(ConvertTo-HtmlText $LogFile)</code></div>`n") }
    [void]$b.Append("<h2>What was done</h2><details><summary>Show all $(($Results | Measure-Object).Count) results</summary><pre>")
    foreach ($r in $Results) { [void]$b.Append((ConvertTo-HtmlText ('{0,-8} {1}{2}' -f $r.Status, $r.Task, $(if ($r.Detail) { " - $($r.Detail)" } else { '' }))) + "`n") }
    [void]$b.Append(@'
</pre></details>
</main><script>
(function(){
  var key='foxos-steps:'+location.pathname, done={};
  try{done=JSON.parse(localStorage.getItem(key))||{}}catch(e){}
  document.querySelectorAll('input[data-step]').forEach(function(c){
    var li=c.closest('li'), id=c.getAttribute('data-step');
    c.checked=!!done[id]; li.classList.toggle('done',c.checked);
    c.addEventListener('change',function(){
      li.classList.toggle('done',c.checked);
      if(c.checked)done[id]=1;else delete done[id];
      try{localStorage.setItem(key,JSON.stringify(done))}catch(e){}
    });
  });
  var b=document.getElementById('copy');
  b.addEventListener('click',function(){
    var s=getSelection(), r=document.createRange();
    r.selectNodeContents(document.getElementById('report')); s.removeAllRanges(); s.addRange(r);
    var ok=false; try{ok=document.execCommand('copy')}catch(e){}
    b.textContent=ok?'Copied':'Press Ctrl+C now';
    setTimeout(function(){b.textContent='Copy report'},2500);
  });
})();
</script></body></html>
'@)
    return $b.ToString()
}

# Writes the page to the Desktop of whoever is signed in. Returns its path, '' when that didn't work.
function Save-StepsPage {
    param([Parameter(Mandatory)][string]$Html, [string]$Folder)
    if ($script:IsDryRun) { Write-Log "would save the checklist on the Desktop as ""$script:StepsFileName""" 'Dry'; return '' }
    foreach ($dir in @($Folder, (Get-ConsoleUserDesktop), [Environment]::GetFolderPath('Desktop'), (Join-Path $env:PUBLIC 'Desktop'))) {
        if (-not $dir -or -not (Test-Path -LiteralPath $dir)) { continue }
        try {
            $path = Join-Path $dir $script:StepsFileName
            [IO.File]::WriteAllText($path, $Html, (New-Object Text.UTF8Encoding($true)))
            return $path
        } catch { Write-Log "Couldn't save the checklist in ${dir}: $($_.Exception.Message)" 'Warn' }
    }
    return ''
}
