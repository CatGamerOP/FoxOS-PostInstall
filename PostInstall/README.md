# FoxOS Post-Install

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
   - Realtek Ethernet: the newest driver for the chip's hardware ID from the Microsoft Update Catalog (Realtek's own
     download page needs a captcha). It stays on the installed driver line (NDIS 10.x or NetAdapterCx 11xx); a chip
     without a driver gets the newest. Catalog drivers are small .cab files installed with pnputil.
   - Only drivers newer than what is installed are offered. Compared: the installed driver version of each device
     against the version in the package's .inf (or the catalog's), the chipset software version in Programs and Features
     (AMD Chipset Software / Intel Chipset Device Software), and the Intel ME driver version. A package whose real
     driver version can't be read is offered only to devices without a vendor driver.
   - Ticked: anything newer than installed; any device with no driver; LAN / Wi-Fi / Bluetooth that only have Windows'
     generic driver. Up-to-date drivers are named on the Drivers tab and in the log.
3. Shows a window with tabs (Drivers, Browser, GPU, Apps, System & Tweaks) to choose what to do.
   Browser tweaks and the Discord / Spotify debloat scripts are ticked by default (skipped if the app isn't installed).
4. Runs everything in order, logs it, then shows a checklist of the steps that still need a person (Discord guide channels, logins).

Driver packages: known installers run silently (AMD chipset `/S`, Intel `SetupChipset`/`SetupME`/`SetupSerialIO -s`, Intel Wi-Fi/BT `-q`);
LAN/Wi-Fi/BT/audio/Serial IO packages with .inf files go through `pnputil`; anything else opens its installer for the user.

## Options

```
PostInstall.ps1 -DryRun                     # detect, look up and show the window; install nothing
PostInstall.ps1 -SelectionFile <json>       # skip the window, reuse Logs\last-selection.json from an earlier run
PostInstall.ps1 -DesktopRoot <folder>       # folder holding Browsers / 1. Drivers / 2. Tweaking
```

Work folder, downloads and logs: `%ProgramData%\FoxOS-PostInstall`.

## Editing

- `config\apps.json` - the app list (name, category, winget id, Default = pre-ticked, After = reminder shown at the end).
- `config\settings.json` - browsers (local installer filter, silent args, winget fallback, tweak scripts), NVIDIA paths,
  OpenRGB/PawnIO, Discord/Spotify debloat scripts, and the `Guide` checklist.
  **Guide steps 5, 8, 10 and 11 have placeholder titles** ("Guide step 5"...): replace them with what those Discord channels contain.
