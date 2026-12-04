# FoxOS Post-Install

A script with a small window that does the FoxOS post-install guide (steps 3-14) for you:

- finds your motherboard and installs its chipset driver, plus missing or outdated drivers (Intel ME, Serial IO, LAN,
  Wi-Fi, Bluetooth...) that are made for a device in your PC and newer than what is installed
- installs a browser, the NVIDIA driver without the NVIDIA app, and the NVIDIA Control Panel settings
- sets the time zone
- installs the apps you tick (Steam, Discord, Spotify, Epic Games...) with winget
- installs OpenRGB and PawnIO
- runs the browser, Discord and Spotify tweaks
- ends with a checklist of what still needs you (logins, the Discord guide channels)

## Download

**[Download FoxOS-PostInstall.zip](https://github.com/CatGamerOP/FoxOS-PostInstall/releases/latest/download/FoxOS-PostInstall.zip)** (latest version)

## How to use

1. Right-click the downloaded zip > **Properties** > tick **Unblock** > **OK**. Otherwise Windows asks before it runs each file.
2. Extract it. You get a `PostInstall` folder.
3. Put that folder on the FoxOS Desktop, next to `Browsers`, `1. Drivers` and `2. Tweaking`. The script uses the files
   in those folders (browser installers, NVIDIA tools, tweak scripts). Without them, browsers come from winget instead and
   the steps that need those files are skipped or left for you.
4. Double-click **Start Post-Install.bat** and allow administrator rights.
5. Tick what you want in the window and press **Start**. A log is kept in `C:\ProgramData\FoxOS-PostInstall\Logs`.

To see what it would do without installing anything, open a Command Prompt in the folder and run:

```
"Start Post-Install.bat" -DryRun
```

Needs Windows 10 or 11 (64-bit), an internet connection and winget (App Installer).

More detail on how drivers are picked, and how to change the app list: [PostInstall/README.md](PostInstall/README.md).
