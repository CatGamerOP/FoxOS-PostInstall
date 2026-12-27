# Releases for the update tests, made from this working copy the way "git archive" makes the real one (CRLF, a PostInstall folder).
Add-Type -AssemblyName System.IO.Compression, System.IO.Compression.FileSystem
$script:Utf8 = New-Object Text.UTF8Encoding($false)

# -Edit gets the path and text of each text file and returns the text to use. -Add: more files (path -> text).
function New-ReleaseZip {
    param([Parameter(Mandatory)][string]$Path, [Parameter(Mandatory)][string]$Version, [scriptblock]$Edit, [hashtable]$Add = @{})
    $files = [ordered]@{}
    foreach ($f in Get-ChildItem -LiteralPath $script:AppDir -Recurse -File) {
        $rel = $f.FullName.Substring($script:AppDir.Length + 1)
        $bytes = [IO.File]::ReadAllBytes($f.FullName)
        if ($rel -match '\.(ps1|bat|json|md|txt)$') {
            $text = $script:Utf8.GetString($bytes) -replace '\r?\n', "`r`n"
            if ($rel -eq 'version.txt') { $text = "$Version`r`n" } elseif ($Edit) { $text = [string](& $Edit $rel $text) }
            $bytes = $script:Utf8.GetBytes($text)
        }
        $files[$rel] = $bytes
    }
    foreach ($rel in $Add.Keys) { $files[$rel] = $script:Utf8.GetBytes([string]$Add[$rel]) }
    if (Test-Path -LiteralPath $Path) { Remove-Item -LiteralPath $Path -Force }
    $zip = [IO.Compression.ZipFile]::Open($Path, 'Create')
    try {
        foreach ($rel in $files.Keys) {
            $s = $zip.CreateEntry('PostInstall/' + $rel.Replace('\', '/')).Open()
            try { $s.Write($files[$rel], 0, $files[$rel].Length) } finally { $s.Dispose() }
        }
    } finally { $zip.Dispose() }
}

# Every file under a folder with its SHA-256.
function Get-Tree {
    param([Parameter(Mandatory)][string]$Dir)
    $root = [IO.Path]::GetFullPath($Dir).TrimEnd('\')
    $h = @{}
    foreach ($f in Get-ChildItem -LiteralPath $root -Recurse -File -Force) { $h[$f.FullName.Substring($root.Length + 1)] = (Get-FileHash -LiteralPath $f.FullName).Hash }
    return $h
}
function Test-SameTree { param($A, $B) return ($A.Count -eq $B.Count -and -not @($A.Keys | Where-Object { $A[$_] -ne $B[$_] })) }
# Files of a release that a folder doesn't have, or not like that.
function Get-TreeDifference { param($Want, $Have, [string[]]$Except = @()) return (@($Want.Keys | Where-Object { $Except -notcontains $_ -and $Have[$_] -ne $Want[$_] } | Sort-Object) -join ', ') }
