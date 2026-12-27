# Tests

Both run in Windows PowerShell 5.1 and need nothing installed. They change nothing on the PC: everything they write goes to
a folder of their own in TEMP, and downloads, installers and GitHub's answers are made up in the tests.

**Does the app still work the way it should?** All tests, several at once, about 25 seconds:

```
powershell -ExecutionPolicy Bypass -File tests\Run-Tests.ps1
powershell -ExecutionPolicy Bypass -File tests\Run-Tests.ps1 -Only Update
```

| Test | What it checks |
| --- | --- |
| Config | no syntax errors, the app list and settings are complete, what older copies need for updating is there |
| Drivers, Catalog | which devices are looked up, which driver is newer, what is offered and ticked (made-up devices) |
| DriverFit | a package that fits a device is never refused: small examples, then the packages Windows keeps on this PC (`-All` for every one) |
| Nvidia | the right driver per card, and an honest result when its installer was closed |
| Apps | results, time limit and order of the installs, scripts that ask something, Discord's modules |
| Update | the self-update: folders, installed copies, files in use, two windows, broken releases, what is kept |
| OldVersions | every version since 1.2.0 (from the git tags) updates itself to this one, also after an update that was cut off at any file |
| Report, Window | the checklist, the page on the Desktop, the report without the customer's name, small screens, autostart entries |

**Can the app still get everything it installs?** Asks winget, the Microsoft Store, every download address, the driver
sites, NVIDIA, the Google Drive folder, the Discord invites and the links in the app; about 30 seconds:

```
powershell -ExecutionPolicy Bypass -File tests\Check-Sources.ps1
```

Only `GONE` is an alarm. Some websites always refuse scripts; they are named in one line. Add `-Verbose` to list what is fine.

GitHub runs both every Monday, and the tests on every push (`.github\workflows\checks.yml`), and sends an e-mail when one
fails. It switches the Monday run off after 60 days without a change in the repository: **Actions > Checks > Enable** turns it
on again.

What these can't show: whether an installer really runs through on a fresh FoxOS. That needs a test PC and a run of the app.
