# Tests

Both run in Windows PowerShell 5.1 and need nothing installed. They change nothing on the PC: everything they write goes to
a folder of their own in TEMP, and downloads, installers and GitHub's answers are made up in the tests.

**Does the app still work the way it should?** All tests, several at once, about 40 seconds:

```
powershell -ExecutionPolicy Bypass -File tests\Run-Tests.ps1
powershell -ExecutionPolicy Bypass -File tests\Run-Tests.ps1 -Only Update
powershell -ExecutionPolicy Bypass -File tests\Run-Tests.ps1 -Culture tr-TR     # as on a PC with Turkish region settings
```

| Test | What it checks |
| --- | --- |
| Config | no syntax errors, the app list and settings are complete, what older copies need for updating is there |
| Trust | what may run as administrator: signatures, fingerprints, the work folder that only administrators can change |
| Traps | what a program without those rights could prepare on a normal account: PowerShell commands, folder variables, another winget or browser, a file next to an installer. The traps are laid, and none may go off |
| Drivers, Catalog | which devices are looked up, which driver is newer, what is offered and ticked (made-up devices) |
| DriverFit | a package that fits a device is never refused, and one that doesn't is: small examples, then the packages Windows keeps on this PC (`-All` for every one) and the drivers in use |
| DriverInstall | packages and single driver files that would change other devices too, which installer of a package is started, which version is the right one, and the result for every device |
| Monitor, MonitorList | which maker's package is for which monitor, Samsung's archives, when only the color profile is added, that one picked by hand stays, and what `tools\Update-MonitorList.ps1` writes down |
| DriverRandom | packages and PCs thrown together by chance, installed by a small stand-in for Windows: no working disk controller or graphics card changes without a question, no device that isn't done hides behind an OK (`-Cases` and `-Seed` for more) |
| Nvidia | the right driver per card, only known FoxOS drivers, and an honest result: installer closed, another version installed, a card that reports an error |
| Apps | results, time limit and order of the installs, browsers, RustDesk from GitHub |
| Scripts, Discord | the FoxOS scripts from the Desktop folders: they never wait, their result is what they have changed; Discord's waits until Discord is ready |
| SwitchedOff | "tweaked" Windows: services for Store apps or devices that are switched off. Installed apps are still found, nothing is tried that can't work, and the reason is named |
| Autostart | which programs are kept from starting with Windows, which are left alone, and undoing it |
| Main | the whole app from start to end with a made-up PC, the restart, `Install.ps1` for an image, and that every function that is called exists |
| Modes, Choices | a dry run and pictures that must not change anything, runs with saved choices, files that are refused |
| Review, ReviewFollowUp | the scripts of the independent review of 1.4.0 and of its second look: what they found stays fixed |
| Tools | `tools\Update-KnownFiles.ps1` keeps the list of tweak scripts up to date |
| Shortcut | the Desktop shortcut: starts the app as administrator, and the one of an image names nothing of the PC it was made on |
| Update | the self-update: folders, installed copies, files in use, two windows, broken releases, what is kept |
| OldVersions | every version since 1.2.0 (from the git tags) updates itself to this one, also after an update that was cut off at any file |
| Download | the real download code against a small web server on this PC: resuming, cut-off files, web pages instead of files |
| Report, Window | the checklist, the page on the Desktop, the report without the customer's name, small screens |

**Can the app still get everything it installs?** Asks winget, the Microsoft Store, every download address, the driver
sites, NVIDIA, 30 packages of each monitor maker, the Google Drive folder, the Discord invites and the links in the app; a few minutes:

```
powershell -ExecutionPolicy Bypass -File tests\Check-Sources.ps1
```

`GONE` is an alarm: an address or package that isn't there any more, or a source that answers without what the app looks for (a
renamed file, a changed page), or a new FoxOS NVIDIA driver on Google Drive that isn't on the list of known ones yet
(`tools\Add NVIDIA driver.bat`). So is a run in which most sources can't be reached. `unclear` isn't: a server that refuses or is
busy right now. Some websites always refuse scripts; they are named in one line. Add `-Verbose` to list what is fine.

GitHub runs both every Monday, and the tests on every push (`.github\workflows\checks.yml`), and sends an e-mail when one
fails. It switches the Monday run off after 60 days without a change in the repository: **Actions > Checks > Enable** turns it
on again.

What these can't show: whether an installer really runs through on a fresh FoxOS. That needs a test PC and a run of the app.
