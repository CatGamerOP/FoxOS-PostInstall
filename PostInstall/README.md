# FoxOS Post-Install

Made by CatGamerOP. Links (Discord, Patreon, YouTube, X/Twitter, TikTok) are in the window header, at the bottom of the
finish window and in `Credits` in `config\settings.json`.

Automates the FoxOS post-install guide (steps 3-14): drivers, browser, NVIDIA, time zone, apps, OpenRGB/PawnIO and app/browser tweaks.

## Deploy

Installed (recommended): the app lives in `C:\Program Files\FoxOS Post-Install` and the Desktop has one
**FoxOS Post-Install** shortcut (FoxOS logo, asks for administrator rights). The installed copy updates itself.
- On a PC: double-click **Install to Program Files.bat** in the extracted folder. It copies the folder there, puts the
  shortcut on the Desktop of every user (Public Desktop) and opens the app.
- In a FoxOS image: `Install.ps1 -ImageRoot "<folder copied over C:\ when the image is built>"`. The app goes to
  `<folder>\Program Files\FoxOS Post-Install` and the shortcut to `<folder>\Users\Public\Desktop` (every user's
  Desktop), pointing at `C:\Program Files\FoxOS Post-Install`. (On the build PC the shortcut shows no icon, since
  that path doesn't exist there yet.) Running `Install.ps1 -NoStart` from the installed folder later just recreates the
  shortcut, e.g. from a first-logon script.

Portable: copy the whole `PostInstall` folder anywhere (e.g. the FoxOS Desktop) and double-click **Start
Post-Install.bat**. A portable copy doesn't update itself.

Wherever it runs from, the script finds the FoxOS Desktop folder (`Browsers`, `1. Drivers`, `2. Tweaking`) by itself:
next to its own folder, the user's Desktop (also the signed-in user's when elevated with another admin account), the
Public Desktop or `C:\Users\Default\Desktop`.

### Updates

When an installed copy (in Program Files) starts and is online, it asks GitHub for the latest release
(`Update` in `config\settings.json`: `Repo`, `Asset`, `Enabled`). If the release tag is newer than `version.txt`, it:
1. downloads `FoxOS-PostInstall.zip` next to its folder, checks the SHA-256 that GitHub lists for it, and unpacks it
2. backs up its own files, copies the new ones over them and writes the tag into `version.txt`
3. starts the new version in the same window.

If anything fails, the old files are put back and this version runs. Files that only exist in the installed folder
are kept. Bump `version.txt` together with each release tag. `-NoUpdate` skips the check, and a dry run only logs
what it would do.

## What it does

1. Detects motherboard, CPU, GPU, network adapters and devices without drivers.
2. Looks up drivers:
   - AMD boards: latest AMD Chipset Software from amd.com (the link for your Windows version; today Windows 10
     and 11 get the same file, which installs the W11x64 drivers on Windows 11).
   - ASUS, ASRock: the board's Windows 11 x64 driver list from the vendor site. Utilities and extras (APP Shop, OC tools, NPU...) are dropped.
   - Gigabyte, MSI, others: the board's support page is offered instead (their sites block automated requests).
   - Only drivers made for a device in this PC are listed. For each package the script reads just the .inf files inside
     the zip (HTTP range requests, not the whole download) and keeps it when an .inf lists one of the PC's hardware IDs,
     the same rule Windows uses. Packages with only an installer inside (e.g. Realtek LAN) are matched by chip maker.
     Each device keeps only its newest matching driver. Results are cached in `%ProgramData%\FoxOS-PostInstall\Cache`.
   - Realtek Ethernet:
     - RTL8125 / 8126 / 8127 (2.5G, 5G, 10G) on Windows 11: always realtek.com's "Win11 Auto Installation Program
       (NetAdapterCx) - Not Support Power Saving". The script reads Realtek's public version list (11.031.20 there =
       driver 1126.31.20.x on an RTL8126). It's offered when it's newer than the installed driver, and also when the
       installed driver is NDIS (10.x) or a power-saving build (x.x.50), to switch to it. The site shows only the first
       three parts of the version (the fourth is the build date), and its update date is the package's: the
       11.031.20 package dated 2026/10/05 still holds the June 3 build (1126.31.20.603), so a release with the same
       three numbers is not offered again. realtek.com asks for a captcha before every download, so the script opens
       the download page, you download it in your browser, and the script picks the file up from your Downloads folder
       (waits up to 10 minutes, otherwise it goes to the checklist). Realtek's setup program is not run: the zip holds
       a self-extracting .exe, which the script unpacks with Windows' own tar.exe (or 7-Zip if installed), then it
       installs the .inf files from WIN11\64 with pnputil. Only if it can't be unpacked does Realtek's installer open.
     - Other Realtek chips, Windows 10, or when realtek.com can't be read: the newest driver for the chip's hardware ID
       from the Microsoft Update Catalog, on the installed driver line (NDIS 10.x or NetAdapterCx 11xx) and build.
       Catalog drivers are small .cab files the script downloads and installs with pnputil by itself.
   - Intel Wi-Fi: Intel's own package from `1. Drivers\Intel WiFi` on the Desktop when it's there, and the newest
     driver for the chip from the Microsoft Update Catalog (intel.com refuses scripts); the newer one wins per card.
     The catalog search is fuzzy and shows at most 25 rows, so the chip is searched with and without the Windows
     version, and an entry is used only when its details page lists the chip. The catalog is usually about one Intel
     release behind intel.com.
   - Catalog drivers are offered per chip, but an .inf lists card models (SUBSYS). So before pnputil runs, the script
     checks that the downloaded .inf files list your device. If they don't, nothing is installed and the result says
     so (for Intel Wi-Fi the checklist then links Intel's Wi-Fi driver page).
   - After installing, the script checks the driver each device uses now and reports what really happened: the new
     version, "Skipped - nothing newer in the package" when the package held the driver already installed, or Failed
     when Windows refused a driver you picked (a Realtek power-saving -> no power saving switch of the same build,
     a vendor driver for a device on Windows' generic one); then the checklist has the Device Manager steps.
   - Only drivers newer than what is installed are offered. Compared: the installed driver version of each device
     against the version in the package's .inf (or the catalog's), the chipset software version in Programs and Features
     (AMD Chipset Software / Intel Chipset Device Software), and the Intel ME driver version. A package whose real
     driver version can't be read is offered only to devices without a vendor driver.
   - Ticked: anything newer than installed; any device with no driver; LAN / Wi-Fi / Bluetooth that only have Windows'
     generic driver. Up-to-date drivers are named on the Drivers tab and in the log.
3. Shows a window with tabs (Drivers, Browser, GPU, Apps, System & Tweaks) to choose what to do. The window is black
   by default; set `"Theme": "Light"` in `config\settings.json` (or run with `-Theme Light`) for the light one.
   NVIDIA: the FoxOS stripped drivers are listed live from the public FoxOS Google Drive folder (`Nvidia.DriveFolderId`),
   newest Game Ready driver first. The chosen one is downloaded (resumes if the connection drops), then its installer
   opens. It's ticked when there's no NVIDIA driver or the Drive has a newer one than installed. If Google refuses the
   download (its daily download limit for a popular file), the folder opens in the browser instead.
   NVCleanstall (the other driver option) runs from the Desktop when it's there, else from where it's installed;
   if it's neither, winget installs it (`TechPowerUp.NVCleanstall`). NVIDIA Control Panel: the appx from
   `2. Tweaking\GPU\NVIDIA`, else (or if that fails) the same app from the Microsoft Store (`9NF8H0H7WMLT`).
   Apps tab: apps that are already installed (Programs and Features, Store apps) are marked "(installed)" and left
   unticked, also by the Defaults button.
   Logitech: Onboard Memory Manager is listed next to G HUB as the lighter option. It saves DPI, polling rate and
   buttons on the mouse itself, so nothing runs in the background afterwards (lighting, macros and firmware updates
   still need G HUB). It's ticked when a Logitech G mouse it supports is plugged in: by its USB ID over the cable, or by
   the LIGHTSPEED receiver it ships with (list in `lib\Hardware.ps1`). Receivers that also come with keyboards (C547,
   used by the PRO X SUPERLIGHT, G502 X and G309) don't count, since a receiver shows up as a mouse even with only a
   keyboard paired. Of those mice only the PRO X SUPERLIGHT is found, when it's plugged in by its cable; for the
   others tick it yourself. Office mice (M/MX series, Unifying, Bolt) and Bluetooth don't count either. The PRO X3
   SUPERSTRIKE isn't pre-ticked yet: it needs OMM 2.7, and winget still has 2.6. It isn't ticked when G HUB is already installed, since
   the two shouldn't run at the same time. It's a portable app, so it's installed for all users in
   `C:\Program Files\WinGet\Packages` and gets a Start menu shortcut, which a later run removes again if the app
   was uninstalled.
   Samsung Magician (firmware updates, drive health and benchmarks for Samsung SSDs) is ticked when the PC has a
   Samsung SSD that Magician supports: a retail drive ("Samsung SSD 990 PRO...") or a T-series portable SSD; OEM
   Samsung drives in laptops and prebuilts ("SAMSUNG MZVL...", "SAMSUNG SSD PM851...") don't count. It's installed silently from Samsung's
   listing in the Microsoft Store; if that fails, the guru3d download page opens at the end.
   Remote Desktop: AnyDesk, RustDesk, Parsec and TeamViewer, none ticked by default. RustDesk isn't in winget, so its
   latest .msi comes from RustDesk's GitHub releases and is installed silently.
   Browser tweaks and the Discord / Spotify debloat scripts are ticked by default (skipped if the app isn't installed).
   Also on the System & Tweaks tab, ticked by default:
   - guide step 8: MSI Afterburner settings from the guide, written to `Profiles\MSIAfterburner.cfg` (the 4.6.7 beta
     itself is on the Apps tab). Afterburner is closed first if it's running.
   - guide step 9: OpenRGB (latest release from openrgb.org, winget if that fails) and PawnIO. OpenRGB is installed
     without its background Windows service (MSI property `INSTALLLEVEL=1`; OpenRGB 1.1 otherwise adds an "OpenRGB"
     service that starts with Windows), and if that service exists anyway it's stopped and set to Disabled. OpenRGB
     then runs only when it's opened - as administrator for RAM and motherboard RGB. Whichever app is already installed
     is skipped; when both are, the step is left unticked and marked "(both installed)", unless the OpenRGB service is
     on - then it's ticked to turn the service off.
   - guide step 10: asks the Microsoft Store to install app updates (MDM update scan) and opens Library > Updates.
   - guide step 11: unticks "Allow files on this drive to have contents indexed" for C: and marks every folder and file
     as not indexed. Files in use are skipped, like "Ignore All" in Explorer. Takes a few minutes on a full drive.
   - ExitLag: `sc config ExitLagPmService start= disabled` when ExitLag is already installed.
4. Runs everything in order, logs it, then shows a checklist of what still needs a person (logins, failed items, and
   the settings changed by hand: their **How** button lists them). Nothing needs the FoxOS Discord customer role.

Driver packages: known installers run silently (AMD chipset `/S`, Intel `SetupChipset`/`SetupME`/`SetupSerialIO -s`, Intel Wi-Fi/BT `-q`);
LAN/Wi-Fi/BT/audio/Serial IO packages with .inf files go through `pnputil`, also when the .inf files are inside a
self-extracting .exe (unpacked with tar.exe or 7-Zip, never run). Only the folders for this PC are used: no WinPE / WDS
copies, no other processor's (32-bit, ARM64), and when the package has a folder per Windows version (WIN10, WIN11,
Win11X64...) only this version's, plus folders without a version in their name.
Anything else opens its installer for the user.
An AMD or Intel chipset installer that ends with an unknown exit code still counts as done when Programs and Features
shows the new version (AMD Chipset Software's `/S` returned 2 after installing every driver).

## Options

```
PostInstall.ps1 -DryRun                     # detect, look up and show the window; install nothing
PostInstall.ps1 -SelectionFile <json>       # skip the window, reuse Logs\last-selection.json from an earlier run
PostInstall.ps1 -DesktopRoot <folder>       # folder holding Browsers / 1. Drivers / 2. Tweaking
PostInstall.ps1 -Theme Light                # light window instead of the black one
PostInstall.ps1 -NoUpdate                   # don't check GitHub for a newer version (installed copies only)
Install.ps1 [-NoStart]                      # install to Program Files + Desktop shortcut, then open it
Install.ps1 -ImageRoot <folder>             # the same into a FoxOS image folder (copied over C:\)
```

Work folder, downloads and logs: `%ProgramData%\FoxOS-PostInstall`.

## Editing

- `config\apps.json` - the app list (name, category, winget id, Default = pre-ticked, After = reminder shown at the end).
  "Already installed" is found by the app's name in Programs and Features (the part before any brackets); add
  `Match` (a regex for that name) when it's listed differently, `MinVersion` when older versions don't count, `Appx`
  for the Store version, or `Detect` (paths). The name only counts alone or followed by a version or bracket, so
  "Medal of Honor" isn't Medal and "Discord Canary" isn't Discord.
  `TickIf` pre-ticks an app when that hardware flag is set (`HasLogitechGMouse`, `HasSamsungSsd`), unless the app
  named in `NotWith` is installed. `Scope` (`machine` / `user`) is passed to winget, `Source` picks the winget source
  (`msstore` for a Microsoft Store listing), and `Portable` adds a Start menu shortcut for a portable package (winget
  doesn't make one). An app that isn't in winget can use `GitHub` (`owner/repo`) and `Asset` (a regex for the file
  name) instead of `Id`: the latest release's matching file is installed - an .msi silently, an .exe only with
  `InstallArgs`.
- `config\settings.json` - window theme, self-update (`Update`), credits and links, browsers (local installer filter, silent args, winget
  fallback, tweak scripts), NVIDIA (Google Drive folder ID, paths, the NVCleanstall winget ID and the NVIDIA Control
  Panel's Store ID), MSI Afterburner settings, OpenRGB/PawnIO,
  Discord/Spotify debloat scripts, and the `Guide` checklist. Each checklist step has Step, Title, Url (the Open button;
  `{BoardSupportUrl}` = this motherboard's support page) and Details (lines shown by the How button).
  `"Only": "nvidia"` limits one to NVIDIA PCs; `Apps`, `Detect` and `Browser` show it only when that app or browser
  was picked or is installed; `SkipIfDone` hides it when the script already did that task.
