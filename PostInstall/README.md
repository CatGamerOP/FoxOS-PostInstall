# FoxOS Post-Install

Made by CatGamerOP. Links (Discord, Patreon, YouTube, X/Twitter, TikTok) are in the window header, at the bottom of the
finish window and in `Credits` in `config\settings.json`.

Automates the FoxOS post-install guide (steps 3-14): drivers, browser, NVIDIA, time zone, apps, OpenRGB/PawnIO and app/browser tweaks.

## Deploy

Copy this whole `PostInstall` folder onto the FoxOS Desktop, next to `Browsers`, `1. Drivers` and `2. Tweaking`
(in an image: `Users\Default\Desktop`, e.g. renamed to `0. Post-Install`). The script finds the Desktop folder by itself.

The user double-clicks **Start Post-Install.bat** (it asks for administrator rights).

## What it does

1. Detects motherboard, CPU, GPU, network adapters and devices without drivers.
2. Looks up drivers:
   - AMD boards: latest AMD Chipset Software from amd.com.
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
       three parts of the version; the fourth is the build date (1126.31.20.603 = June 3). So when the numbers match,
       the site's date is compared with the installed driver's date: a site release more than 30 days newer is offered
       as a newer build. realtek.com asks for a captcha
       before every download, so the script opens the download page, you download it in your browser, and the script
       picks the file up from your Downloads folder (waits up to 10 minutes, otherwise it goes to the checklist) and
       installs it.
     - Other Realtek chips, Windows 10, or when realtek.com can't be read: the newest driver for the chip's hardware ID
       from the Microsoft Update Catalog, on the installed driver line (NDIS 10.x or NetAdapterCx 11xx) and build.
       Catalog drivers are small .cab files the script downloads and installs with pnputil by itself.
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
   Browser tweaks and the Discord / Spotify debloat scripts are ticked by default (skipped if the app isn't installed).
   Also on the System & Tweaks tab, ticked by default:
   - guide step 8: MSI Afterburner settings from the guide, written to `Profiles\MSIAfterburner.cfg` (the 4.6.7 beta
     itself is on the Apps tab). Afterburner is closed first if it's running.
   - guide step 10: asks the Microsoft Store to install app updates (MDM update scan) and opens Library > Updates.
   - guide step 11: unticks "Allow files on this drive to have contents indexed" for C: and marks every folder and file
     as not indexed. Files in use are skipped, like "Ignore All" in Explorer. Takes a few minutes on a full drive.
   - ExitLag: `sc config ExitLagPmService start= disabled` when ExitLag is already installed.
4. Runs everything in order, logs it, then shows a checklist of what still needs a person (logins, failed items, and
   the settings changed by hand: their **How** button lists them). Nothing needs the FoxOS Discord customer role.

Driver packages: known installers run silently (AMD chipset `/S`, Intel `SetupChipset`/`SetupME`/`SetupSerialIO -s`, Intel Wi-Fi/BT `-q`);
LAN/Wi-Fi/BT/audio/Serial IO packages with .inf files go through `pnputil`; anything else opens its installer for the user.

## Options

```
PostInstall.ps1 -DryRun                     # detect, look up and show the window; install nothing
PostInstall.ps1 -SelectionFile <json>       # skip the window, reuse Logs\last-selection.json from an earlier run
PostInstall.ps1 -DesktopRoot <folder>       # folder holding Browsers / 1. Drivers / 2. Tweaking
PostInstall.ps1 -Theme Light                # light window instead of the black one
```

Work folder, downloads and logs: `%ProgramData%\FoxOS-PostInstall`.

## Editing

- `config\apps.json` - the app list (name, category, winget id, Default = pre-ticked, After = reminder shown at the end).
- `config\settings.json` - window theme, credits and links, browsers (local installer filter, silent args, winget
  fallback, tweak scripts), NVIDIA (Google Drive folder ID, paths), MSI Afterburner settings, OpenRGB/PawnIO,
  Discord/Spotify debloat scripts, and the `Guide` checklist. Each checklist step has Step, Title, Url (the Open button)
  and Details (lines shown by the How button). `"Only": "nvidia"` limits one to NVIDIA PCs; `Apps`, `Detect` and
  `Browser` show it only when that app or browser was picked or is installed; `SkipIfDone` hides it when the script
  already did that task.
