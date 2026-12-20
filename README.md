# FoxOS Post-Install

Made by **CatGamerOP** -
[Discord](https://discord.gg/ERvwkMsVpz) |
[Patreon](https://www.patreon.com/CatGamerOP) |
[YouTube](https://www.youtube.com/@RealCatGamerOP) |
[X/Twitter](https://x.com/itsCatGamer) |
[TikTok](https://www.tiktok.com/@realcatgamerop)

A script with a small window that does the FoxOS post-install guide (steps 3-14) for you:

- finds your motherboard and installs its chipset driver, plus missing or outdated drivers (Intel ME, Serial IO, LAN,
  Wi-Fi, Bluetooth...) that are made for a device in your PC and newer than what is installed. Realtek 2.5G/5G/10G
  Ethernet gets Realtek's NetAdapterCx "Not Support Power Saving" driver from realtek.com (you click through its
  captcha; the script unpacks the download and installs the WIN11\64 .inf files, without Realtek's setup program).
  Intel Wi-Fi gets the newest driver from the Desktop package or the Microsoft Update Catalog
- installs a browser, the FoxOS stripped NVIDIA driver (downloaded from the FoxOS Google Drive folder) or NVCleanstall,
  NVIDIA Control Panel and the FoxOS Main driver profile
- sets the time zone
- installs the apps you tick (Steam, Discord, Spotify, Epic Games, MSI Afterburner beta...) with winget; apps that are
  already installed are marked and left unticked. For Logitech G mice there's Onboard Memory Manager (ticked when
  a supported G mouse is plugged in) as a lighter alternative to G HUB, and Samsung Magician is ticked when the PC
  has a Samsung SSD. Remote desktop: AnyDesk, RustDesk, Parsec and TeamViewer
- installs OpenRGB (without its background service, which is turned off if it's there) and PawnIO (skipped when
  they're already installed)
- runs the browser, Discord and Spotify tweaks, applies the guide's MSI Afterburner settings and disables the
  ExitLag service
- updates the Microsoft Store apps and turns off content indexing on C:
- ends with a checklist of what still needs you (logins, settings to change by hand, anything that failed). Each
  settings step has a **How** button that lists the exact settings: NVIDIA Control Panel / NVIDIA App, drivers
  (motherboard, monitor, Realtek audio), Microsoft Store and Notepad, Discord, Spotify, Steam, Epic Games, OBS, ExitLag, Chrome,
  Brave and Firefox

No Discord customer role is needed: everything from the customer channels is in the script. The window is black by default.

## Download

**[Download FoxOS-PostInstall.zip](https://github.com/CatGamerOP/FoxOS-PostInstall/releases/latest/download/FoxOS-PostInstall.zip)** (latest version)

## How to use

1. Right-click the downloaded zip > **Properties** > tick **Unblock** > **OK**. Otherwise Windows asks before it runs each file.
2. Extract it. You get a `PostInstall` folder.
3. Double-click **Install to Program Files.bat** and allow administrator rights. It installs the app to
   `C:\Program Files\FoxOS Post-Install`, puts a **FoxOS Post-Install** shortcut on the Desktop and opens it. From then
   on, use the shortcut; the extracted folder can be deleted. The installed app updates itself from the latest release
   here whenever it starts.
   (Or, without installing: double-click **Start Post-Install.bat** in the folder. That copy doesn't update itself.)
4. Tick what you want in the window and press **Start**. A log is kept in `C:\ProgramData\FoxOS-PostInstall\Logs`.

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
