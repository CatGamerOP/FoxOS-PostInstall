# FoxOS Post-Install

Made by CatGamerOP. Links (Discord, Patreon, YouTube, X/Twitter, TikTok) are in the window header, at the bottom of the
finish window and in `Credits` in `config\settings.json`.

Automates the FoxOS post-install guide (steps 3-14): drivers, browser, NVIDIA, time zone, apps, OpenRGB/PawnIO and app/browser tweaks.

## Deploy

Installed (recommended): the app lives in `C:\Program Files\FoxOS Post-Install` and the Desktop has one
**FoxOS Post-Install** shortcut (FoxOS logo, asks for administrator rights).
- On a PC: double-click **Install to Program Files.bat** in the extracted folder. It copies the folder there, puts the
  shortcut on the Desktop of every user (Public Desktop) and opens the app.
- In a FoxOS image: `Install.ps1 -ImageRoot "<folder copied over C:\ when the image is built>"`. The app goes to
  `<folder>\Program Files\FoxOS Post-Install` and the shortcut to `<folder>\Users\Public\Desktop` (every user's
  Desktop), pointing at `C:\Program Files\FoxOS Post-Install`. (On the build PC the shortcut shows no icon, since
  that path doesn't exist there yet.) Windows notes in every shortcut on which PC it was made (its name, the drive's serial
  number, the account's ID); that is taken out, since an image goes to everybody. Running `Install.ps1 -NoStart` from the
  installed folder later just recreates the shortcut, e.g. from a first-logon script.

Portable: copy the whole `PostInstall` folder anywhere (e.g. the FoxOS Desktop) and double-click **Start
Post-Install.bat**.

Both update themselves when they are opened (see "Updates" below).

Wherever it runs from, the script finds the FoxOS Desktop folder (`Browsers`, `1. Drivers`, `2. Tweaking`) by itself:
next to its own folder, the user's Desktop (also the signed-in user's when elevated with another admin account), the
Public Desktop or `C:\Users\Default\Desktop`. A file that was deleted from that folder (all of `2. Tweaking`, say) is taken from
`C:\Users\Default\Desktop`, where FoxOS has the same folders for new users - except with `-DesktopRoot`.

### Updates

When the app starts and is online, it asks GitHub for the latest release (`Update` in `config\settings.json`: `Repo`,
`Asset`, `Enabled`). GitHub's API allows 60 requests an hour per internet address; when it doesn't answer, the release
page tells the version and the SHA-256. If the release tag is newer than `version.txt`, the app:
1. downloads `FoxOS-PostInstall.zip`, checks the SHA-256 that GitHub's API or the release page gives for it, and unpacks it.
   Without a SHA-256, or when it doesn't fit, nothing is updated and this version runs
2. backs up the files it replaces, copies the new ones over them and writes the tag into `version.txt`
3. starts the new version in the same window.

If anything fails, the old files are put back and this version runs. Other files in the folder are left alone. An
installed copy does this next to its own folder in Program Files, where only administrators can write. Any other copy
uses `%ProgramData%\FoxOS-PostInstall\Update` and keeps the files it replaced there, for the last five updates.

An update also replaces files you have changed yourself, e.g. the app list. To keep such a copy as it is, set `Enabled`
to `false` in it. A copy in a git checkout and the kept older versions never update themselves. `-NoUpdate` skips the
check once, and a dry run only logs what it would do.

Installed copies update themselves since 1.2.0 and portable ones since 1.3.1; older copies need the new zip once.

For a new release:
- Bump `version.txt` together with the release tag.
- An update that is cut off (window closed, power lost) leaves files of two versions, and the next start has to repair
  that. So everything the update uses keeps its name, parameters and file: what `PostInstall.ps1` calls up to its
  self-update block, what `lib\Setup.ps1` uses from `lib\Common.ps1` (`Write-Log`, `Get-WebJson`, `Save-WebFile`,
  `Read-JsonFile`, `$script:UA`, `$script:WorkRoot`, `$script:IsDryRun`), and `Update` and `WorkFolder` in
  `config\settings.json`.
- Older copies expect the zip under its present name, with `PostInstall.ps1`, `lib\Common.ps1` and
  `config\settings.json` in a `PostInstall` folder, and start the new version with the parameters they know.
- `Start Post-Install.bat` is replaced while Windows is still reading it. `& exit /b` has to stay on its last line, and
  the file has to stay shorter than 220 bytes: the one in 1.2.0 to 1.3.0 has no `exit /b`, so Windows goes on reading
  the new file at byte 223.
- Copies from 1.3.1 on don't install a release with a syntax error in a `.ps1` or `config\*.json` file. Any other fault
  that keeps the app from starting would keep it from updating again too, so open an older copy and let it update before
  publishing.
- `tests\Run-Tests.ps1` checks all of this with every version since 1.2.0, `tests\Check-Sources.ps1` whether every download is
  still there (see `tests\README.md` in the repository; the release zip doesn't hold them).

## What it starts as administrator

The app has all rights on the PC, and everything it starts gets them too. So a file is only started when it is certain whose
it is. If it isn't, it is deleted (a download) or left alone (a file on the Desktop), and the result says why.

- **Installers** need their maker's valid digital signature: the browser installers from `Browsers` (otherwise winget installs
  the browser), NVIDIA's own driver, NVCleanstall, ExitLag, Medal, Spotify, RustDesk, and installers in driver packages (known
  ones only from AMD, Intel or ASUS; others from any maker Windows trusts). Drivers without an installer are checked by Windows.
- **winget** checks the SHA-256 of what it installs. winget itself, this app's updates and RustDesk come from GitHub and have
  to have the SHA-256 that GitHub gives for them.
- **The FoxOS NVIDIA drivers** have no signature, since parts are taken out. Only those whose SHA-256 is in
  `config\nvidia-drivers.json` are offered. The app reads that list from GitHub each time, so a new driver doesn't need a new
  version of the app: drag its .exe onto `tools\Add NVIDIA driver.bat` in the repository, before or after uploading it. Until then
  it isn't offered (the GPU tab names it), and the weekly check sends an e-mail about it.
- **The tweak scripts and NVIDIA Profile Inspector** in the FoxOS Desktop folders have no signature either. On FoxOS they run as
  they are: it signs in with Windows' built-in Administrator account, where every program has all rights anyway. With any other
  account a program without those rights could have changed them, so there only files whose SHA-256 is in
  `config\desktop-files.json` run, from a copy in the work folder. After changing one in the image:
  `tools\Update-KnownFiles.ps1 -Desktop "<image>\Users\Default\Desktop"`.
- **The work folder** (`%ProgramData%\FoxOS-PostInstall`) can only be changed by administrators. A download from an earlier run is
  used again only when it is still the same file.
- **An installed copy** of the app lies in Program Files, where only administrators can change it. A copy in any other folder can
  be changed by every program of the account, so on a PC that isn't FoxOS better install it.

With an account that isn't always an administrator (so not on FoxOS), a harmful program without those rights could also prepare something
that this app then starts with them. So with such an account:

- **winget** is started from the folder of its package in `C:\Program Files\WindowsApps`, which only Windows can change, not by the
  name `winget.exe`: that one lies in the account's own AppData folder.
- **Installers from the Desktop** (browsers, NVCleanstall, the Intel Wi-Fi driver) run from a copy in the work folder. There nobody can
  exchange them after the check or put a file next to them that they would load.
- **Links, and the files the last page opens**, are opened by Windows Explorer, so the browser doesn't get administrator rights.

And with every account, this app takes its PowerShell commands only from Windows' own folders, not from `Documents\WindowsPowerShell`, and
folders such as `%ProgramData%` are the ones Windows itself knows, whatever the account's environment variables say.

That closes what this app itself left open. It doesn't make such a PC safe from a harmful program that is already on it: some apps' installers
start PowerShell themselves, which looks into `Documents` again, and Windows has more ways of its own. (Microsoft doesn't call User Account
Control a security boundary.)

## What it does

1. Detects motherboard, CPU, GPU, network adapters and devices without drivers, and Windows services that are switched off
   although the app needs them (see "Tweaked Windows" below).
2. Looks up drivers:
   - AMD boards: latest AMD Chipset Software from amd.com (the link for your Windows version; today Windows 10
     and 11 get the same file, which installs the W11x64 drivers on Windows 11).
   - ASUS, ASRock: the board's Windows 11 x64 driver list from the vendor site. Utilities and extras (APP Shop, OC tools, NPU...) are dropped.
   - Gigabyte, MSI, others: the board's support page is offered instead (their sites block automated requests).
   - Every PC: the devices in Device Manager, looked up in the Microsoft Update Catalog by hardware ID (see
     "Microsoft Update Catalog" below). It's often newer than the motherboard's site.
   - Only drivers made for a device in this PC are listed. For each package from a vendor site the script reads just the
     .inf files inside the zip (HTTP range requests, not the whole download) and keeps it when an .inf lists one of the
     PC's hardware IDs, the same rule Windows uses. Packages with only an installer inside (e.g. Realtek LAN) are matched by
     chip maker. Each device keeps only its newest matching driver, whatever the source. Results are cached in
     `%ProgramData%\FoxOS-PostInstall\Cache`.
   - Intel Wi-Fi: also Intel's own package from `1. Drivers\Intel WiFi` on the Desktop when it's there.
   - Only drivers newer than what is installed are offered. Compared: the installed driver version of each device
     against the version in the package's .inf (or the catalog's version and date), and the chipset software version in
     Programs and Features (AMD Chipset Software / Intel Chipset Device Software). A package whose real driver version
     can't be read is offered only to devices without a vendor driver.
   - Ticked: anything newer than installed; any device with no driver; LAN, Wi-Fi, Bluetooth, Serial IO, HID, Intel ME and
     monitors that only have Windows' generic driver. Not ticked: graphics drivers (except Intel's when the PC has no other
     graphics and no Intel driver), updates for storage controllers that work (RAID, Intel VMD, Samsung's NVMe driver:
     Windows starts from them), sound that runs on Windows' driver, updates for mice, headsets and other peripherals (their
     maker's app looks after those) and for sound add-ons such as Realtek's or Dolby's (they belong to the installed sound
     driver). Storage and graphics are told by the device itself (what Windows takes it for, its class code), not by what the
     package is called. Up-to-date drivers are named on the Drivers tab and in the log.
   - Windows gives a package to every device its .inf files list. So a package that would also change a working device from that
     second list (a chipset package that also covers the SSD Windows starts from) isn't ticked, the row says what else it would
     change, and Start asks once more when you tick it. The same goes for a device the script has nothing newer for, when Windows
     would take the package's driver all the same: it goes by the driver's date first, then by its version.
     Before installing, the unpacked .inf files are compared with all devices of the PC once more, since the page a package was
     found on can say less. Files that are only for devices it wasn't picked for are left out, except software components such as
     sound effects: they belong to the driver next to them. So are files that would take a device back to an older version, or that
     have nothing newer for it. A file that is for a picked device and would also change another one nobody was asked about isn't
     installed: the checklist then has the way to install it for the one device only (Device Manager). The next start goes by
     the package's own files, so the row names the other device if Windows would still change it. What you have unticked stays as
     it is as well.
   - Devices that are switched off (disabled) in Device Manager are left out on purpose: Windows doesn't load their driver, so a newer
     one changes nothing. The Drivers tab and the log name them. After switching one on again, just open the app once more.
   - Monitors that run on Windows' own driver get their maker's: the name, the modes and the color profile, see "Monitors" below.
   - After a LAN or Wi-Fi driver the script waits up to a minute for the connection to come back before it goes on.
   - After installing, the script checks every device the package was picked for: does it use the version the package has for it
     (read from its .inf files), and does it work? OK means yes for all of them, or after a restart when Windows says so about
     the device itself. Otherwise the result names each device that isn't done, whatever the others say: another version
     than the package's, an error code from Device Manager (43, say), no driver, "only 1 of 2 devices have it". The checklist
     then has the Device Manager steps and the support page. "Skipped - nothing newer in the package" means it held the driver
     already installed.
   - Then it scans for new devices and installs their drivers too, until no new ones turn up (checkbox on the Drivers tab,
     on by default). Example: Intel's ME driver adds two or three software devices ("Generic software component" in Device
     Manager) that need drivers of their own. A package that would also change a device that was there before is left to you. Whatever
     still has no driver at the end is listed in the checklist with its hardware ID and the reason (no driver found, installing
     failed, catalog busy).
3. Shows a window with tabs (Drivers, Browser, GPU, Apps, System & Tweaks) to choose what to do. The window is black
   by default; set `"Theme": "Light"` in `config\settings.json` (or run with `-Theme Light`) for the light one.
   NVIDIA: the FoxOS stripped drivers are listed live from the public FoxOS Google Drive folder (`Nvidia.DriveFolderId`),
   newest Game Ready driver first. The chosen one is downloaded (resumes if the connection drops), then its installer
   opens (see "What it starts as administrator"). It's ticked when there's no NVIDIA driver or the Drive has a newer one than installed. If Google refuses the
   download (its daily download limit for a popular file), the folder opens in the browser instead.
   Only drivers that support the card are listed: NVIDIA is asked for its newest driver for the card's device ID, like the
   NVIDIA App does. Cards whose support has ended (GTX 900 and 10: 582.x, GTX 600 and 700: 475.x) don't get anything newer than
   that branch; without an answer from NVIDIA, 590 and newer is left out for everything older than RTX 20 and GTX 16. When no
   driver on the Drive supports the card, NVIDIA's own one takes its place: downloaded from nvidia.com and opened only when
   NVIDIA has signed it. (If the Drive folder can't be read, nobody knows what fits: then it opens in the browser, and only cards
   whose support has ended get NVIDIA's own one.) The result says which driver the card really uses afterwards and whether it
   works with it, so a closed installer, another version than the picked one or code 43 isn't an OK, also after an installation by hand.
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
   others tick it yourself. Office mice (M/MX series, Unifying, Bolt) and Bluetooth don't count either. It isn't ticked when
   G HUB is already installed, since the two shouldn't run at the same time. It's a portable app, so it's installed for all users in
   `C:\Program Files\WinGet\Packages` and gets a Start menu shortcut, which a later run removes again if the app
   was uninstalled.
   Samsung Magician (firmware updates, drive health and benchmarks for Samsung SSDs) is ticked when the PC has a
   Samsung SSD that Magician supports: a retail drive ("Samsung SSD 990 PRO...") or a T-series portable SSD; OEM
   Samsung drives in laptops and prebuilts ("SAMSUNG MZVL...", "SAMSUNG SSD PM851...") don't count. It's installed silently from Samsung's
   listing in the Microsoft Store; if that fails, the guru3d download page opens at the end.
   Remote Desktop: AnyDesk, RustDesk, HopToDesk, Parsec and TeamViewer, none ticked by default. RustDesk isn't in winget, so its
   latest .msi comes from RustDesk's GitHub releases and is installed silently.
   Spotify, ExitLag and Medal are installed silently with their makers' own installers. winget can't do it: it doesn't have ExitLag, its Medal version is from 2024 and no
   longer online, and it refuses to install Spotify as administrator (0x8A150056), which FoxOS always is, since it signs in
   with the built-in Administrator account. ExitLag brings out a new version every few weeks and has no "latest" link, so
   the script asks its download server for the version numbers that can follow the one in `config\apps.json` and takes
   the newest.
   Every app and browser installed with winget is looked up afterwards (Programs and Features, winget's own list, or its
   files): winget also says OK when an installer has only opened. What isn't there yet is looked for again at the end, since
   some installers go on in the background (iCUE). Those that wait for clicks (`Clicks` in `config\apps.json`, today Razer
   Synapse) come last, and an installer that isn't done after 30 minutes is stopped, so the rest doesn't wait for it.
   Browser tweaks are ticked by default (skipped if the browser wasn't picked). So are the Discord and Spotify debloat
   scripts, unless that app was there before. They close their app, so they run right after it was installed, without a
   window or a question: whether Discord's overlay goes too is a box of its own (off by default). For Discord the script
   first waits until Discord has everything it asks for, because the removed parts only stay away when they were there: its
   updater installs about six modules, then Discord starts and asks for as many more. Its updater log
   (`%APPDATA%\discord\logs`) shows when that is over, usually after 15 to 40 seconds; if it isn't after two minutes, the
   script runs at the end instead.
   What a tweak script reports is the exit code of just any of its lines. So when one ends with an error, what counts is whether its
   work is done: the services, settings and files it names. The Discord and Spotify scripts are always looked at like that: which
   parts of Discord, which languages of Spotify are still there.
   Also on the System & Tweaks tab, ticked by default:
   - installed apps don't start with Windows: the autostart entries that came with the browsers and apps are switched off
     the way Task Manager does it, so Task Manager > Startup apps turns each one on again. Scheduled tasks that do nothing
     but start a program at sign-in (ExitLag, Samsung Magician) are disabled too; those programs have a setting for it. An entry
     counts as an app's when its program lies in the folder the app was installed to, when it has exactly the app's name, or when
     `Autostart` in `config\apps.json` names it. Everything else stays on, also when it appeared during the run, and the result
     names it. Left on as well: what lies in the Windows folder, services, updaters, and programs that have to run to do their
     job (mouse, keyboard and RGB software, volume control, Parsec; `AutostartKeep` in `config\settings.json`).
     What was switched off is written down in `Logs\autostart-changes.json` in the work folder;
     `PostInstall.ps1 -RestoreAutostart` switches all of it on again.
   - guide step 8: MSI Afterburner settings from the guide, written to `Profiles\MSIAfterburner.cfg` (the 4.6.7 beta
     itself is on the Apps tab). Afterburner is closed first if it's running.
   - guide step 9: OpenRGB and PawnIO, both with winget. OpenRGB is installed
     without its background Windows service (MSI property `INSTALLLEVEL=1`; OpenRGB 1.1 otherwise adds an "OpenRGB"
     service that starts with Windows), and if that service exists anyway it's stopped and set to Disabled. OpenRGB
     then runs only when it's opened - as administrator for RAM and motherboard RGB. Whichever app is already installed
     is skipped; when both are, the step is left unticked and marked "(both installed)", unless the OpenRGB service is
     on - then it's ticked to turn the service off.
   - guide step 10: asks the Microsoft Store to install app updates (MDM update scan) and opens Library > Updates.
   - guide step 11: unticks "Allow files on this drive to have contents indexed" for C: and marks every folder and file
     as not indexed. Files in use are skipped, like "Ignore All" in Explorer. Takes a few minutes on a full drive.
   - ExitLag: `sc config ExitLagPmService start= disabled` when ExitLag is installed, also right after the script installed
     it. The service is Intel's PresentMon (measures FPS and hardware data); the connection doesn't need it.
4. Runs everything in order, logs it, then shows a checklist of what still needs a person (logins, failed items with what to
   do about them, and the settings changed by hand: their **How** button lists them). Nothing needs the FoxOS Discord customer
   role. The same list is saved as `FoxOS - what is left.html` on the Desktop, with boxes to tick off and a short report for
   support: the PC's parts, what failed and the last warnings, without the name of the Windows account, short enough for one
   Discord message. **Copy report** in the finish window copies it too.
   "Restart the PC automatically" asks for a minute first, doesn't close programs with unsaved work by force, and doesn't restart
   while something may still be installing; then it is a step on the checklist.

Driver packages: known installers run silently (AMD chipset `/S`, Intel `SetupChipset`/`SetupME`/`SetupSerialIO -s`, Intel Wi-Fi/BT `-q`);
LAN/Wi-Fi/BT/audio/Serial IO packages with .inf files and everything from the Update Catalog go through `pnputil`, also when
the .inf files are inside a self-extracting .exe (unpacked with tar.exe or 7-Zip, never run). Only the folders for this PC are used: no WinPE / WDS
copies, no other processor's (32-bit, ARM64), and when the package has a folder per Windows version (WIN10, WIN11,
Win11X64...) only this version's, plus folders without a version in their name.
Anything else opens its installer for the user; when a package has several and it isn't clear which one is meant, the checklist opens
the folder instead.
An AMD or Intel chipset installer that ends with an unknown exit code still counts as done when Programs and Features
shows the new version (AMD Chipset Software's `/S` returned 2 after installing every driver).

## Microsoft Update Catalog

https://www.catalog.update.microsoft.com holds every driver Windows Update knows, as small .cab files with just the .inf
driver. The script searches it like you would by hand: hardware ID from Device Manager, newest entry for this Windows and
processor, download, install with pnputil.

- **Which devices**: every device without a driver; every device with a maker's driver (is there a newer one?); and network,
  Bluetooth, Serial IO, HID event filter, Intel ME, the board's sound chip, monitors and software components that run on
  Windows' own driver. Not looked up: NVIDIA and AMD graphics cards (GPU tab), and what runs fine on Windows' own drivers
  (USB hubs, disks, keyboards and mice, PCI bridges): those are updated with Windows.
- **Hardware IDs** are cut to the form the catalog knows: Windows shows `ACPI\VEN_INTC&DEV_1085` and the device path
  `ACPI\INTC1078\2&DABA3FF&0`; searched are `ACPI\INTC1085` and `ACPI\INTC1078`. The first form finds nothing.
- **The year is added to the search** (`PCI\VEN_8086&DEV_7A68 2026`). Without it the catalog picks 1000 of the many
  entries for a common chip, and the newest driver often isn't among them.
- An entry is only used when its details page lists one of the device's IDs. Before installing, the script also checks that
  the downloaded .inf files list the device.
- **Limit**: after about 200 searches in a few minutes the catalog answers "Too many search requests" for about three
  minutes. The script searches once per driver package, not per device (typically 5 to 25 searches, 10 to 20 seconds), and keeps the answers
  for 12 hours. If the catalog is busy or can't be reached, the Drivers tab says so, and the scan for new devices after Start
  tries the ones without a driver again (it waits for the catalog once, about three minutes).
- **Realtek Ethernet**: `1125.31.20.603`, `1125.31.50.603` and `1125.31.603.2026` are the same release (June 3) without
  power saving, with it, and as published for Windows Update. So only the release number (the 31) counts, on the same
  driver line (10.x = NDIS, 11xx = NetAdapterCx), and the build without power saving (`.20`, the one in the FoxOS image) is
  only replaced by a newer build of that kind. realtek.com isn't used any more.
- **Intel ME**: the catalog has the drivers of Intel's 1.2 GB package
  ([682431](https://www.intel.com/content/www/us/en/download/682431/intel-management-engine-drivers-for-windows-10-and-windows-11.html))
  as single files of up to 1 MB, and newer: on 2026-12-25 2632.10.6.0 against 2603.9.4.0 in Intel's 2618.9.30.0. Intel's
  page can't be read by scripts; the checklist links it if the ME driver couldn't be installed.
- **Intel Wi-Fi** entries are published for a few card models, but the package is Intel's whole driver: it's offered for the
  chip and checked against the .inf files before installing (if they don't list the card, the checklist links Intel's
  Wi-Fi driver page).
- **Monitors**: entries for "Windows 10 and later" count on Windows 11 as well. A monitor's driver is the same for both.

## Monitors

A monitor works without its maker's driver. The driver tells Windows its name, its modes and its color profile, which browsers and
photo programs go by; games mostly don't.

- **Where it comes from**: from the maker's website. Windows only knows a monitor by an ID like `AUS27FD`, and no website can be asked for
  that. So the packages on the makers' websites were read once: `monitors\AUS.json` in the repository says which address is for which
  ID. The app reads the lists from GitHub, so they can grow without a new version, and downloads the package from the maker. If the
  Microsoft Update Catalog has a newer one, that is taken.
- **Which model**: one ID can be several models (`AOC2703` is thirty of them), and no color profile at all is better than another model's.
  So the name the monitor gives itself has to fit as well. Many only say "LG ULTRAGEAR": then the red, green and blue the monitor says it
  has are compared with those of the color profile, or there is only one profile for its ID. For AOC and MSI only the name counts. A
  profile that says quite other colors than the monitor itself isn't used either, even when it is the maker's for this very model. (Of the
  packages in the Update Catalog only the names are compared.)
- **What is installed**: the .inf file for this monitor, when Microsoft has signed it and it is nothing but a driver. Windows would ask
  about one that only the maker has signed (many of Samsung's), it refuses one without a signature, a few bring a program along
  (ASUS' DisplayWidget Center, HP's app), when two connected monitors of different models have the same ID, Windows would give it to
  both, and when another color profile with the same file name is there already, the driver would replace it: LG calls fifteen different
  ones `ULTRAGEAR.ICM`, and Windows keeps all of them in one folder. Then only the color profile is added, with Windows' own functions
  (under a name of its own if need be), and only when it is the very file the list names. Installers in a package are never started.
- **Nothing to install**: the drivers of ASUS' newest monitors only have the sRGB profile Windows uses anyway, and bring that program along.
  They are left out, and the window says so.
- **A color profile you have picked yourself** in Windows' color management stays, and the result says so. A monitor on Windows' own driver
  that has one for everybody already (from calibration software, say) is left alone.
- **HDR**: some newer packages have a color profile only for HDR and "Automatically manage color for apps". The result says so too.
- **A new PC without a graphics driver** doesn't know yet which monitor is connected. After the NVIDIA driver the script looks again.
  (With AMD's driver, which you install yourself at the end: start the app once more.)
- Nothing found? The window and the checklist at the end name the monitor and its maker's support page. The websites of Gigabyte, Acer, Dell
  and iiyama refuse programs, so for their monitors there is hardly more than what the Update Catalog has.
- **Making the lists**: `tools\Update-MonitorList.ps1` in the repository reads the makers' support pages, looks once into every package it
  doesn't know yet and writes the lists. Look at the changes, run the tests, push them. What it has read stays in `tools\cache`; `-Fresh`
  reads all of it again. For a maker whose website refuses programs, put the address of a package (from the monitor's page in your browser)
  into `tools\monitor-addresses.txt` first.

## Tweaked Windows

Tweaks often switch off Windows services that winget and Store apps need. The app checks that at the start, doesn't wait for what can't
come, and names the services as Windows' list of services does.

- **AppX Deployment Service (AppXSVC)** or **State Repository Service** is off: winget can't install anything then, so nearly every app
  would fail, and neither can Windows install the NVIDIA Control Panel. A small window asks before the setup window comes. **Switch on and
  restart** sets the service back to "Manual" (Windows starts it only when needed) and restarts the PC, because Windows lets no
  administrator change these services while it runs. Open the app again after that. **Go on without it** does everything else: drivers,
  Spotify, ExitLag, Medal, Wootility, RustDesk, the settings. The apps that need winget are on the last page, with their download links.
  Windows 11 itself needs the State Repository Service: when a tweak has just switched it off, no desktop comes up after the next restart,
  only a black screen (seen on build 26300). The window warns of that; **Switch on and restart** prevents it.
- **Client License Service (ClipSVC)** is off: Store apps can't be installed and don't start. With an NVIDIA card the same window asks,
  because of the NVIDIA Control Panel.
- **Only the Microsoft Store** is off (Microsoft Store Install Service, Windows License Manager Service, Storage Service, Delivery
  Optimization): winget works, so there is no question. "Update the Microsoft Store apps" isn't ticked, and when the NVIDIA Control Panel
  is missing, the last page says which services have to be on for it. The app doesn't switch these on, not even for a moment: Windows
  then turns Windows Update on again by itself, which somebody may have switched off on purpose.
- Without the service Windows can't list the installed Store apps either (until 1.5.2 that was a red `Get-AppxPackage` error in the black
  window). The app reads them from Windows' registry then.
- With `-SelectionFile` or `-DriversOnly` nobody is asked; the log says what is off.

## Options

```
PostInstall.ps1 -DryRun                     # detect, look up and show the window; install nothing
PostInstall.ps1 -DriversOnly                # opens with "Only install drivers" ticked, see below
PostInstall.ps1 -SelectionFile <json>       # skip the window, use Logs\last-selection.json from an earlier run
PostInstall.ps1 -RestoreAutostart           # let every program start with Windows again that the app has kept from it
PostInstall.ps1 -SnapshotDir <folder>       # only make pictures of the windows for this folder
PostInstall.ps1 -DesktopRoot <folder>       # folder holding Browsers / 1. Drivers / 2. Tweaking
PostInstall.ps1 -Theme Light                # light window instead of the black one
PostInstall.ps1 -NoUpdate                   # don't check GitHub for a newer version
Install.ps1 [-NoStart]                      # install to Program Files + Desktop shortcut, then open it
Install.ps1 -ImageRoot <folder>             # the same into a FoxOS image folder (copied over C:\)
```

A run with `-SelectionFile` does only what the file names (a small file like `{ "Apps": [ "Steam", "7-Zip" ] }` is fine) and scans
for new devices only when `RescanDevices` is true in it. A file that isn't all right (not there, a wrong name, a text instead of true)
is refused before anything happens. Exit code: 0 all done, 1 something failed, isn't there any more or isn't finished (the
checklist says what), 2 the file can't be used.
A driver that would also change another device that works, or that is for a working disk controller or graphics card itself, needs
that device's path in `DriversAlsoChange`: the window saves it when you have ticked such a driver and said yes to its question.
Without it that driver isn't installed.
**Only drivers:** with "Only install drivers" ticked (top right in the window, or `-DriversOnly`), a run does what is ticked on the
Drivers tab, the scan for new devices and the graphics driver picked on the GPU tab. Everything else is off, also the NVIDIA Control
Panel, the FoxOS profile and the NVIDIA App. What is left is a page of its own on the Desktop, `FoxOS - what is left (drivers).html`: that
of an earlier whole run stays. With `-SelectionFile`, only what the file says about drivers counts (`"DriversOnly": true` in the file does
the same). Which choices are about drivers is written down in `lib\Choices.ps1`; a new choice is off in this mode until it is named there.
A dry run changes nothing: it keeps its choices in `Logs\last-dry-run.json`, not in place of the last real ones.

Work folder, downloads and logs: `%ProgramData%\FoxOS-PostInstall`.

## Editing

- `config\apps.json` - the app list (name, category, winget id, Default = pre-ticked, After = reminder shown at the end, Url =
  website for the checklist when it can't be installed).
  "Already installed" is found by the app's name in Programs and Features (the part before any brackets); add
  `Match` (a regex for that name) when it's listed differently, `MinVersion` when older versions don't count, `Appx`
  for the Store version, or `Detect` (paths). The name only counts alone or followed by a version or bracket, so
  "Medal of Honor" isn't Medal and "Discord Canary" isn't Discord.
  `TickIf` pre-ticks an app when that hardware flag is set (`HasLogitechGMouse`, `HasSamsungSsd`), unless the app
  named in `NotWith` is installed. `Scope` (`machine` / `user`) is passed to winget (a portable package needs
  `machine`: since version 1.30 winget refuses it otherwise on an account that isn't always an administrator, 0x8A15007D), `Source` picks the winget source
  (`msstore` for a Microsoft Store listing), `Location` is an install folder for packages that need to be told one (winget
  0x8A15005F, today Battle.net), `Clicks` marks an installer that waits for the customer, and `Portable` adds a Start menu
  shortcut for a portable package (winget doesn't make one). An app that isn't in winget can use `GitHub` (`owner/repo`) and `Asset` (a regex for the file
  name) instead of `Id`: the latest release's matching file is installed - an .msi silently, an .exe only with
  `InstallArgs`. Or `Download`, a direct link to the maker's installer: it's run with `InstallArgs`. Both need `Signer`, a regex
  for the name in the installer's digital signature. A version in braces in the link
  (`SetupExitLag-{5.25.0}-x64.exe`) means that version or the newest one after it. `AsUser` runs the installer as the
  signed-in user, for apps that install into the user's profile. `Autostart` (a regex) names an autostart entry that belongs to the
  app although its program lies somewhere else (Riot Client for VALORANT). An app with only a `Url` gets a * in the window: its
  download page is in the checklist at the end.
- `config\settings.json` - window theme, self-update (`Update`), credits and links, where customers get help (`SupportUrl`),
  programs that may start with Windows (`AutostartKeep`, a regex), browsers (local installer filter, silent args, winget
  fallback, tweak scripts), NVIDIA (Google Drive folder ID, paths, the NVCleanstall winget ID and the NVIDIA Control
  Panel's Store ID), MSI Afterburner settings, OpenRGB/PawnIO,
  Discord/Spotify debloat scripts, and the `Guide` checklist. Each checklist step has Step, Title, Url (the Open button;
  `{BoardSupportUrl}` = this motherboard's support page) and Details (lines shown by the How button).
  `"Only": "nvidia"` limits one to NVIDIA PCs; `Apps`, `Detect` and `Browser` show it only when that app or browser
  was picked or is installed; `SkipIfDone` hides it when the script already did that task.
