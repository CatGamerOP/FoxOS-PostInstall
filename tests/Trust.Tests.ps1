# What may run as administrator: signatures, fingerprints, the work folder, and where GitHub's fingerprints come from. Only files in this
# test's own folder are touched.
. "$PSScriptRoot\lib\TestHelpers.ps1" -Name 'trust'
$W = $script:Tmp
function Try-It { param([scriptblock]$Do) try { & $Do 6>$null; return 'fine' } catch { return $_.Exception.Message } }

# ---------------- signatures: a file of Windows that carries its signature inside
$signed = Get-ChildItem -LiteralPath "$env:windir\System32" -Filter *.exe -File | Where-Object { $s = Get-AuthenticodeSignature -LiteralPath $_.FullName; [string]$s.SignatureType -eq 'Authenticode' -and [string]$s.Status -eq 'Valid' } | Select-Object -First 1
$by = (Get-FileSigner -Path $signed.FullName).By
$exe = "$W\setup.exe"; Copy-Item -LiteralPath $signed.FullName -Destination $exe
Is "signed by the one it should be ($($signed.Name), $by)" (Try-It { Assert-FileSignedBy -Path $exe -Signer ('^' + [regex]::Escape($by) + '$') }) 'fine'
Is 'any maker will do' (Try-It { Assert-FileSignedBy -Path $exe }) 'fine'
Is 'signed by somebody else, one of the customer''s files' (Try-It { Assert-FileSignedBy -Path $exe -Signer '^NVIDIA Corporation' -Keep }) "setup.exe was not started: it is signed by $by, not by its maker"
Ok '... which stays' (Test-Path -LiteralPath $exe)
Set-Content -LiteralPath "$exe.sha256" -Value 'x'; [void](Try-It { Assert-FileSignedBy -Path $exe -Signer '^NVIDIA Corporation' }); Ok 'a downloaded one is deleted' (-not (Test-Path -LiteralPath $exe) -and -not (Test-Path -LiteralPath "$exe.sha256"))
$b = [IO.File]::ReadAllBytes($signed.FullName); $b[2000] = $b[2000] -bxor 1; [IO.File]::WriteAllBytes($exe, $b)
Is 'changed after it was signed' (Try-It { Assert-FileSignedBy -Path $exe -Signer '.' }) "setup.exe was not started: its digital signature isn't valid (HashMismatch)"
Remove-Item -LiteralPath $exe -ErrorAction SilentlyContinue; Add-Type -OutputAssembly $exe -OutputType ConsoleApplication -TypeDefinition 'public class P { public static void Main() { } }'
Is 'not signed at all' (Try-It { Assert-FileSignedBy -Path $exe }) 'setup.exe was not started: it has no digital signature'

# ---------------- fingerprints
$f = "$W\driver.exe"; Set-Content -LiteralPath $f -Value 'the driver'; $sha = (Get-FileHash -LiteralPath $f).Hash
Is 'the right file' (Try-It { Assert-FileHash -Path $f -Sha256 $sha.ToLower() -From 'the FoxOS list' }) 'fine'
foreach ($c in @('another one', ('0' * 64)), @('no fingerprint known', ''), @('something else in its place', 'yes')) {
    Set-Content -LiteralPath $f -Value 'the driver'; $r = Try-It { Assert-FileHash -Path $f -Sha256 $c[1] -From 'the FoxOS list' }
    Ok "$($c[0]): not started and deleted" ($r -eq "driver.exe was not started: it isn't the file the FoxOS list names (SHA-256 $sha)" -and -not (Test-Path -LiteralPath $f))
}
foreach ($c in @("sha256:$sha", $sha), @('', ''), @("sha256:$($sha.Substring(1))", ''), @("sha1:$sha", ''), @("sha256:$sha more", '')) { Is "GitHub's '$($c[0])'" (Get-DigestSha256 $c[0]) $c[1] }

# ---------------- GitHub's fingerprints when its API refuses: from the release's page, as it was on 2026-12-27
$page = @"
<ul data-view-component="true"> <li data-view-component="true" class="Box-row"> <a href="/x/y/releases/download/v9.9.9/Some%20Thing.zip" rel="nofollow"> <span class="text-bold">Some Thing.zip</span> </a>
 <span class="Truncate-text">sha256:$('1' * 64)</span> <clipboard-copy id="clipboard-button-sha256:$('1' * 64)" value="sha256:$('1' * 64)"></clipboard-copy> </li>
<li class="Box-row"> <a href="/x/y/releases/download/v9.9.9/old.txt"><span>old.txt</span></a> 164 KB </li>
<li class="Box-row"> <a href="/x/y/archive/refs/tags/v9.9.9.zip"><span>Source code</span></a> </li> </ul>
"@
function Get-WebJson { param($Url, $TimeoutSec) throw '(403) rate limit exceeded' }
function Get-RedirectTarget { param($Url) return $script:To }
function Get-WebText { param($Url, $TimeoutSec) $script:Asked = $Url; return $page }
$script:To = 'https://github.com/x/y/releases/tag/v9.9.9'; $r = Get-GitHubRelease -Repo 'x/y'
Is 'tag, files and fingerprints' "$($r.tag_name): $(@($r.assets | ForEach-Object { "$($_.name) [$($_.digest)] $($_.browser_download_url)" }) -join ', ')" "v9.9.9: Some Thing.zip [sha256:$('1' * 64)] https://github.com/x/y/releases/download/v9.9.9/Some%20Thing.zip, old.txt [] https://github.com/x/y/releases/download/v9.9.9/old.txt"
Is '... from the page of that release' $script:Asked 'https://github.com/x/y/releases/expanded_assets/v9.9.9'
$script:To = 'https://github.com/login'; Is 'neither answers: the reason of the API' (Try-It { Get-GitHubRelease -Repo 'x/y' }) '(403) rate limit exceeded'

# ---------------- the NVIDIA Control Panel's package
Add-Type -AssemblyName System.IO.Compression, System.IO.Compression.FileSystem
function New-Appx { param($Name, $Publisher) $p = "$W\p.appx"; Remove-Item -LiteralPath $p -ErrorAction SilentlyContinue; $z = [IO.Compression.ZipFile]::Open($p, 'Create'); $s = New-Object IO.StreamWriter($z.CreateEntry('AppxManifest.xml').Open()); $s.Write("<?xml version=""1.0""?><Package xmlns=""http://schemas.microsoft.com/appx/manifest/foundation/windows10""><Identity Name=""$Name"" Publisher=""$Publisher"" Version=""8.1.0.0""/></Package>"); $s.Dispose(); $z.Dispose(); return $p }
Ok 'an app package: name and publisher fit' (Test-AppxIdentity -Path (New-Appx 'A.Panel' 'CN=1') -Name 'A.Panel' -Publisher 'CN=1')
Ok '... the same name from somebody else' (-not (Test-AppxIdentity -Path (New-Appx 'A.Panel' 'CN=2') -Name 'A.Panel' -Publisher 'CN=1'))
Ok '... no package at all' (-not (Test-AppxIdentity -Path $PSCommandPath -Name 'A.Panel' -Publisher 'CN=1'))

# ---------------- does every program of the account have administrator rights?
$me = [Security.Principal.WindowsIdentity]::GetCurrent().User.Value; $real = ${function:Test-AlwaysAdmin}
function Get-ConsoleUserSid { return $script:SignedIn }
function Get-ItemProperty { param($LiteralPath, $Path, $Name, $ErrorAction) if ($LiteralPath -like '*Policies\System') { return $script:Uac }; return (Microsoft.PowerShell.Management\Get-ItemProperty @PSBoundParameters) }
$script:SignedIn = $me; $script:Uac = [pscustomobject]@{ EnableLUA = 0 }; Ok 'User Account Control is off: yes' (Test-AlwaysAdmin)
$script:SignedIn = 'S-1-5-21-1-2-3-1001'; Ok 'started with another account''s password: no' (-not (Test-AlwaysAdmin))
$script:SignedIn = ''; Ok 'nobody knows who is signed in: no' (-not (Test-AlwaysAdmin))
$script:SignedIn = $me; $script:Uac = [pscustomobject]@{ EnableLUA = 1 }; Is 'otherwise only the built-in Administrator' (Test-AlwaysAdmin) ($me -like 'S-1-5-21-*-500')
$script:Uac = [pscustomobject]@{ EnableLUA = 1; FilterAdministratorToken = 1 }; Ok '... unless Windows asks that one too' (-not (Test-AlwaysAdmin))
Remove-Item function:Get-ItemProperty

# ---------------- the work folder: nobody else can change what is started from it
if (([Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)) {
    function Test-AlwaysAdmin { return $false }   # as on a PC that isn't FoxOS
    $w1 = "$W\new folder"; Is 'a new one' (Protect-WorkFolder -Path $w1) ''
    Ok '... only administrators can change it' (Test-AdminOnlyFolder -Path $w1)
    $rules = @([IO.Directory]::GetAccessControl($w1).GetAccessRules($true, $true, [Security.Principal.SecurityIdentifier]) | ForEach-Object { "$($_.IdentityReference) $($_.FileSystemRights)" } | Sort-Object)
    Is '... everybody can read it' ($rules -join ', ') 'S-1-5-18 FullControl, S-1-5-32-544 FullControl, S-1-5-32-545 ReadAndExecute, Synchronize'
    [void][IO.Directory]::CreateDirectory("$w1\Downloads"); Set-Content -LiteralPath "$w1\Downloads\a.exe" -Value 'x'
    Ok 'the next start leaves it as it is' ((Protect-WorkFolder -Path $w1) -eq '' -and (Test-Path -LiteralPath "$w1\Downloads\a.exe"))
    # As versions before 1.4.1 have made it, with something slipped in: a file, and a folder that leads somewhere else.
    $w2 = "$W\old folder"; [void][IO.Directory]::CreateDirectory("$W\elsewhere"); Set-Content -LiteralPath "$W\elsewhere\precious.txt" -Value 'mine'
    foreach ($d in 'Downloads\NVIDIA', 'Extract', 'Cache', 'Logs', 'Update\2026') { [void][IO.Directory]::CreateDirectory("$w2\$d") }
    Set-Content -LiteralPath "$w2\Downloads\NVIDIA\setup.exe", "$w2\Logs\old.log", "$w2\Update\2026\PostInstall.ps1" -Value 'x'; New-Item -ItemType Junction -Path "$w2\Extract\link" -Target "$W\elsewhere" | Out-Null; New-Item -ItemType Junction -Path "$w2\Tools" -Target "$W\elsewhere" | Out-Null
    & icacls.exe $w2 /setowner '*S-1-5-32-544' /T /Q | Out-Null; & icacls.exe $w2 /grant '*S-1-5-32-545:(OI)(CI)(W)' /Q | Out-Null
    Ok 'one that every user can write to is recognised' (-not (Test-AdminOnlyFolder -Path $w2))
    $r = Protect-WorkFolder -Path $w2 -OnlyNew; Ok 'a dry run leaves it' ($r -eq '' -and (Test-Path -LiteralPath "$w2\Downloads\NVIDIA\setup.exe"))
    $r = Protect-WorkFolder -Path $w2
    Ok 'then only administrators can, also what is in it' ($r -like 'The work folder can only be changed by administrators*' -and (Test-AdminOnlyFolder -Path $w2) -and (Test-AdminOnlyFolder -Path "$w2\Logs"))
    Is 'downloads are dropped, logs and kept versions stay' (@(Get-ChildItem -LiteralPath $w2 | Sort-Object Name | ForEach-Object Name) -join ', ') 'Logs, Update'
    Ok 'nothing outside is touched through a link' ((Get-Content -LiteralPath "$W\elsewhere\precious.txt") -eq 'mine')
    New-Item -ItemType Junction -Path "$W\trap" -Target "$W\elsewhere" | Out-Null; [void](Protect-WorkFolder -Path "$W\trap")
    Ok 'the folder itself leads somewhere else: a real one takes its place' ((Test-AdminOnlyFolder -Path "$W\trap") -and -not (Test-Path -LiteralPath "$W\trap\precious.txt") -and (Test-Path -LiteralPath "$W\elsewhere\precious.txt"))
} else { Write-Output '   (the work folder is left out: this needs administrator rights)' }

Complete-Tests
