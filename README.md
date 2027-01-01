<div align="center">

<img src=".github/foxos.png" width="128" alt="FoxOS logo">

# FoxOS Post-Install

**Sets up a fresh FoxOS PC for you: drivers, browser, NVIDIA, apps and tweaks, from one small window.**

<a href="https://github.com/CatGamerOP/FoxOS-PostInstall/releases"><img height="32" src="https://img.shields.io/github/downloads/CatGamerOP/FoxOS-PostInstall/total?style=for-the-badge&amp;labelColor=1f1f24&amp;color=ea6c20&amp;label=Downloads&amp;logo=data%3Aimage%2Fsvg%2Bxml%3Bbase64%2CPHN2ZyB4bWxucz0iaHR0cDovL3d3dy53My5vcmcvMjAwMC9zdmciIHZpZXdCb3g9IjAgMCAyNCAyNCIgZmlsbD0iI2ZmZiI%2BPHBhdGggZD0iTTEwLjUgM2gzdjguMmwzLjEtMy4xIDIuMSAyLjFMMTIgMTYuOWwtNi43LTYuNyAyLjEtMi4xIDMuMSAzLjF6TTQgMTguNWgxNnYzSDR6Ii8%2BPC9zdmc%2B" alt="Number of downloads"></a>
<a href="https://github.com/CatGamerOP/FoxOS-PostInstall/releases/latest"><img height="32" src="https://img.shields.io/github/v/release/CatGamerOP/FoxOS-PostInstall?style=for-the-badge&amp;labelColor=1f1f24&amp;color=ea6c20&amp;label=Version" alt="Latest version"></a>
<a href="#how-to-use"><img height="32" src="https://img.shields.io/badge/Windows-10%20%7C%2011-ea6c20?style=for-the-badge&amp;labelColor=1f1f24" alt="For Windows 10 and 11"></a>

Made by **CatGamerOP**

<a href="https://discord.gg/ERvwkMsVpz"><img src="https://img.shields.io/badge/Discord-1f1f24?style=for-the-badge&amp;logo=discord&amp;logoColor=white" alt="Discord"></a>
<a href="https://www.patreon.com/CatGamerOP"><img src="https://img.shields.io/badge/Patreon-1f1f24?style=for-the-badge&amp;logo=patreon&amp;logoColor=white" alt="Patreon"></a>
<a href="https://www.youtube.com/@RealCatGamerOP"><img src="https://img.shields.io/badge/YouTube-1f1f24?style=for-the-badge&amp;logo=youtube&amp;logoColor=white" alt="YouTube"></a>
<a href="https://x.com/itsCatGamer"><img src="https://img.shields.io/badge/X-1f1f24?style=for-the-badge&amp;logo=x&amp;logoColor=white" alt="X"></a>
<a href="https://www.tiktok.com/@realcatgamerop"><img src="https://img.shields.io/badge/TikTok-1f1f24?style=for-the-badge&amp;logo=tiktok&amp;logoColor=white" alt="TikTok"></a>

</div>

A script with a small window that does the FoxOS post-install guide (steps 3-14) for you:

- finds your motherboard and installs its chipset driver, then checks the devices in Device Manager: unknown devices and
  outdated drivers (Intel ME, Serial IO, LAN, Wi-Fi, Bluetooth, sound, monitor...) are looked up by hardware ID on the
  motherboard's site and in the Microsoft Update Catalog, and only drivers newer than the installed ones are offered. After
  installing it scans again for devices that only show up then, until every new one has its driver
- gives your monitor its maker's driver and color profile (ASUS, LG, Samsung, AOC, Philips, MSI and others). A color profile you have
  picked yourself stays
- installs a browser, the FoxOS stripped NVIDIA driver (downloaded from the FoxOS Google Drive folder) or NVCleanstall,
  NVIDIA Control Panel and the FoxOS Main driver profile. Only drivers that support your card are offered; GTX 900 and 10
  cards get NVIDIA's own newest driver for them
- sets the time zone
- installs the apps you tick (Steam, Discord, Spotify, Epic Games, ExitLag, MSI Afterburner beta...) silently, most of
  them with winget; apps that are already installed are marked and left unticked. For Logitech G mice there's Onboard
  Memory Manager (ticked when a supported G mouse is plugged in) as a lighter alternative to G HUB, and Samsung Magician
  is ticked when the PC has a Samsung SSD. Remote desktop: AnyDesk, RustDesk, HopToDesk, Parsec
  and TeamViewer
- installs OpenRGB (without its background service, which is turned off if it's there) and PawnIO (skipped when
  they're already installed)
- runs the browser, Discord and Spotify tweaks, applies the guide's MSI Afterburner settings and disables the
  ExitLag service
- keeps the apps it installed from starting with Windows, except mouse, keyboard and RGB software and others that have to run to
  do their job. Each one can be turned on again in Task Manager > Startup apps (ExitLag and Samsung Magician: in their settings).
  Other programs are left alone
- updates the Microsoft Store apps and turns off content indexing on C:
- ends with a checklist of what still needs you (logins, settings to change by hand, anything that failed and what to do
  about it). Each settings step has a **How** button that lists the exact settings: NVIDIA Control Panel / NVIDIA App, drivers
  (motherboard, Realtek audio), Microsoft Store and Notepad, Discord, Spotify, Steam, Epic Games, OBS, ExitLag, Chrome,
  Brave and Firefox. The same list is saved on the Desktop as **FoxOS - what is left**, so it is still there after a restart,
  with a short report to copy and send in the FoxOS Discord when something didn't work

Installers are only started when it is certain who made them: by their digital signature or by the fingerprint their publisher
gives for them. The app's own updates are checked the same way.

No Discord customer role is needed: everything from the customer channels is in the script. The window is black by default.

## Download

**[Download FoxOS-PostInstall.zip](https://github.com/CatGamerOP/FoxOS-PostInstall/releases/latest/download/FoxOS-PostInstall.zip)** (latest version)

## How to use

1. Right-click the downloaded zip > **Properties** > tick **Unblock** > **OK**. Otherwise Windows asks before it runs each file.
2. Extract it. You get a `PostInstall` folder.
3. Double-click **Install to Program Files.bat** and allow administrator rights. It installs the app to
   `C:\Program Files\FoxOS Post-Install`, puts a **FoxOS Post-Install** shortcut on the Desktop and opens it. From then
   on, use the shortcut; the extracted folder can be deleted.
   (Or, without installing: double-click **Start Post-Install.bat** in the folder.)
4. Tick what you want in the window and press **Start**. A log is kept in `C:\ProgramData\FoxOS-PostInstall\Logs`.
   Want the drivers and nothing else? Tick **Only install drivers** at the top right: the rest of the window goes away, and no
   apps, tweaks or settings are touched.

Whenever it starts with an internet connection, the app updates itself to the latest release here. Two kinds of older
copies can't do that and need this download once more: versions before 1.2.0, and copies before 1.3.1 that are not
installed in Program Files (run from the extracted folder, a USB stick...).

It finds the FoxOS Desktop folders (`Browsers`, `1. Drivers`, `2. Tweaking`) by itself and uses their files (browser
installers, NVIDIA tools, tweak scripts). Without them, browsers and NVCleanstall come from winget, NVIDIA Control
Panel from the Microsoft Store and the Intel Wi-Fi driver from the Microsoft Update Catalog; the steps that need the
other files (the NVIDIA profile, tweak scripts) are skipped or left for you.

For a FoxOS image: run `Install.ps1 -ImageRoot "<folder copied over C:\>"` to put the app in that folder's
`Program Files` and the shortcut on its `Users\Public\Desktop` (every user's Desktop).

To see what it would do without installing anything, open a Command Prompt in the folder and run:

```
"Start Post-Install.bat" -DryRun
```

Needs Windows 10 or 11 (64-bit), an internet connection and winget (App Installer).

More detail on how drivers are picked, and how to change the app list: [PostInstall/README.md](PostInstall/README.md).
The tests: [tests/README.md](tests/README.md).
