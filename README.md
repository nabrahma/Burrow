<p align="center">
  <img src="assets/burrow-256.png" width="112" alt="Burrow's logo: a halftone mole surfacing inside an electric-blue ring">
</p>

<h1 align="center">Burrow</h1>

<p align="center">
  <b>A careful disk cleaner for Windows.</b><br>
  See what is eating your drive, what each thing is, and get the space back without breaking anything - or losing anything you cannot get back.
</p>

<p align="center">
  <a href="https://github.com/nabrahma/Burrow/releases/latest"><img src="https://img.shields.io/github/v/release/nabrahma/Burrow?label=release&color=3349FF" alt="Latest release"></a>
  <a href="https://github.com/nabrahma/Burrow/actions/workflows/ci.yml"><img src="https://github.com/nabrahma/Burrow/actions/workflows/ci.yml/badge.svg" alt="CI"></a>
  <img src="https://img.shields.io/badge/Windows-10%20%7C%2011-0078D6" alt="Windows 10 and 11">
  <img src="https://img.shields.io/badge/install-none-FF4FD8" alt="No install">
  <a href="LICENSE"><img src="https://img.shields.io/badge/license-MIT-blue" alt="MIT license"></a>
</p>

<p align="center">
  <a href="https://github.com/nabrahma/Burrow/releases/latest/download/Burrow.zip"><b>Download for Windows</b></a>
  &nbsp;&middot;&nbsp; <a href="#install-and-run">Install</a>
  &nbsp;&middot;&nbsp; <a href="docs/TARGETS.md">What it cleans</a>
  &nbsp;&middot;&nbsp; <a href="#safety">Safety</a>
  &nbsp;&middot;&nbsp; <a href="#command-line">Command line</a>
</p>

![Burrow's Clean tab: caches listed with a SAFE or SLOW label, their sizes and what deleting each costs, 15 GB of safe items selected](docs/screenshot.png)

## Why Burrow

Windows fills up quietly: package caches, editor leftovers, driver updates, browser builds, a Linux disk that only ever grows. Most cleaners either show you a number and a big button, or a list of paths you have to research yourself. Burrow does neither.

- **Every row explains itself.** Hover anything for what it is, what deleting it costs - a re-download, a slow first build, a stutter - and whether **Select safe** will pick it.
- **It will not delete what you cannot get back.** SSH and cloud keys, password vaults, crypto wallets, mail, game saves, virtual-machine disks and Windows itself are refused outright. Before removing a folder you pointed at, Burrow looks inside it for keys, `.env` files and Git repositories, and leaves those out unless you type DELETE.
- **Everything can be undone.** Recycle Bin by default, a journal of every run, and an **Undo** that puts a whole run back where it came from.
- **Try it first.** **Dry run** takes every decision a real run would and deletes nothing.
- **It finds the space other cleaners miss.** Obsolete VS Code extensions, old Playwright browsers, superseded GPU drivers, Logitech and NVIDIA update caches, `node_modules` across every drive - and the big things it will not touch, like WSL and Docker disks, with the commands to move them.
- **It proves what it removed.** Each target is measured again after cleaning; anything that did not shrink is named, with the reason.
- **Nothing to install.** One folder, no runtime, no admin unless you ask. It runs on the PowerShell built into Windows 10 and 11.

Inspired by [Mole](https://github.com/tw93/mole) for macOS, and rebuilt from scratch for Windows around one idea: **a cleaner should never make you guess.**

## Contents

- [What it does](#what-it-does)
- [Safety](#safety)
- [Install and run](#install-and-run)
- [Command line](#command-line)
- [What it cleans](#what-it-cleans)
- [Whitelist, history, logs and data](#whitelist-history-logs-and-data)
- [Advanced: WinSxS cleanup](#advanced-winsxs-cleanup)
- [FAQ](#faq)
- [Burrow and Mole](#burrow-and-mole)
- [Development](#development)

## What it does

| Tab | What it is for |
|---|---|
| **01 Clean** | 57 known locations that refill over time - package-manager caches, browser caches, IDE leftovers, GPU shader caches, update downloads, superseded drivers. Each is sized, labelled (SAFE, SLOW, STUTTER, BY HAND) and explained. **Select safe** ticks only what rebuilds invisibly. |
| **02 Explore** | Where did the space go? Walk down from any drive, largest first, with a share bar for every item. Burrow labels what it recognises: `wsl\` is *your WSL disk, and here is how to move it*; `pagefile.sys` is *the page file, and here is where to resize it*. |
| **03 Purge** | Build artifacts in your projects on every drive: `node_modules`, `target`, `.venv`, `bin`/`obj`, Unity `Library`, Unreal `Intermediate` and more. Only folders proven to be generated (a marker such as `package.json` beside them) are offered, and never one that holds files Git tracks, keys or `.env` files. |
| **04 Big files** | Every file over 100 MB / 500 MB / 1 GB / 5 GB on every drive, largest first. |
| **05 Apps** | Installed programs by real size on disk. Runs each vendor's own uninstaller, then finds the folders it left behind. |
| **06 Health** | A 0-100 score with its reasons; CPU, memory, disk and network activity; every drive; disk health; and the processes writing to disk and using memory right now. Plus safe maintenance: flush DNS, rebuild icons, re-TRIM SSDs, component cleanup. |
| **07 History** | Every run Burrow has made - what, when, how much - and **Put this run back** for any Recycle Bin run. |

It also sizes the big things it will **not** delete - WSL distro disks, the Docker Desktop disk, the hibernation file - and tells you the exact commands to move or shrink them. On a typical developer machine that is often the largest single win.

### Every row explains itself

![The hover card for npm cache: what it is, what happens if you delete it, whether Select safe picks it, and the exact folder](docs/hover.png)

### Explore: where did the space go?

![Burrow's Explore tab on C: - Users, Windows and Program Files with share bars, and the page file and hibernation file labelled](docs/explore.png)

### Health: what is the machine doing right now?

![Burrow's Health tab: a health score of 60 because C: is 96% full, CPU, memory, disk and network tiles, drives, top disk writers and memory users, and a maintenance list](docs/health.png)

## Safety

Burrow is built on the assumption that a cleaner which deletes the wrong thing once is worse than no cleaner at all. Every delete, in every tab, passes these in order:

![Burrow asking before a clean: 15 GB across 15 items will go to the Recycle Bin, with the list and Cancel as the default](docs/confirm.png)

1. **You saw it and ticked it.** Nothing is selected for you except by **Select safe**, and every action lists exactly what will go and asks first. Cancel is always the default button; Enter never deletes.
2. **The guard.** Some places are refused outright, whatever is ticked, with no override:
   - **credentials** - `.ssh`, `.gnupg`, `.aws`, `.azure`, `.kube`, gcloud, Docker and `gh` logins, `.git-credentials`, `.npmrc`, Windows' credential, DPAPI and certificate stores;
   - **password managers and wallets** - KeePass, 1Password, Bitwarden, Dashlane, Bitcoin, Electrum, Exodus, Ledger Live, and the extension storage in every browser profile where wallets such as MetaMask keep their vaults;
   - **your data** - Outlook and Thunderbird mail, game saves, Firefox profiles; and, as a whole, Documents, Desktop, Pictures, your profile and cloud-sync roots;
   - **virtual disks** - WSL distros, Docker Desktop, Hyper-V and VirtualBox VMs;
   - **Windows** - `System32`, `WinSxS`, `Installer`, `WindowsApps`, registry hives, fonts, the search index, Prefetch.

   Browser profiles are protected as a whole while their caches stay cleanable - your passwords, cookies and history are never touched.
3. **A second look.** Before removing a folder you pointed at (Explore, Big files, Leftovers), Burrow looks inside it for private keys, `.env` files, wallet and vault files, signing keystores, mailboxes, virtual disks and Git repositories - and checks whether it syncs to OneDrive, Dropbox, Google Drive, iCloud, Box or MEGA, where a delete is a delete on every device. Anything it finds is left out unless you type **DELETE**. Purge does the same check while scanning and never offers such a folder.
4. **The Recycle Bin, honestly.** Recycle Bin is the default. Windows silently deletes, for good, anything too big for its bin or on a drive without one; Burrow checks first and leaves those items in place, naming each one. It never falls back to a permanent delete behind your back.
5. **Permanent means typing DELETE.** Untick Recycle Bin and every delete asks you to type it.
6. **Dry run.** One switch, and every button only works out what *would* go - same guard, same checks, same numbers - and deletes nothing.
7. **History and Undo.** Every item removed is written to a journal. **Undo** at the end of a run, or **Put this run back** in History, returns it to where it was - and never overwrites anything that exists there now.
8. **A 24-hour guard, per file.** Anything changed in the last day is kept, so an installer that is unpacking right now is never broken. It is decided file by file, so one busy file protects only itself.
9. **Your whitelist wins over everything,** and is checked again at the moment of deletion, not only when scanning.
10. **Junctions are never followed.** A link inside a cache can never walk a delete out into real data.
11. **Drivers only through `pnputil`,** one package at a time, never `/force`. The newest version of every driver, and anything bound to hardware, is always kept.
12. **Nothing that makes Windows slower.** No RAM "boosting", registry "cleaning", Prefetch wiping or SSD defragmenting - each of those is a myth that costs performance, and the guard refuses the folders they would touch.
13. **It reports the truth.** Each target is measured again after cleaning; "moved to the Recycle Bin" and "free space went up" are reported separately, and anything that did not shrink is named with the reason (in use, too fresh, needs admin, too big for the bin).
14. **Everything is logged** to `%LOCALAPPDATA%\Burrow\logs`, one line at a time.

Found a way to make Burrow delete something it should not? Please report it privately - see [SECURITY.md](SECURITY.md).

## Install and run

**Requirements:** Windows 10 or 11. Nothing else.

1. **[Download Burrow.zip](https://github.com/nabrahma/Burrow/releases/latest/download/Burrow.zip)** from the latest release.
2. Right-click the zip > **Properties** > tick **Unblock** > **OK**, then extract it anywhere (Documents, a tools folder, a USB stick).
3. Double-click **`Burrow.cmd`**.

Or clone it, if you would like to update with `git pull`:

```powershell
git clone https://github.com/nabrahma/Burrow.git
```

For system locations (Windows temp, Windows Update cache, superseded drivers, the Logitech G HUB cache) and the admin-only maintenance jobs, use **`Burrow (Admin).cmd`** instead. You will get a UAC prompt; the stamp turns magenta so you always know which one you are in.

The launchers start PowerShell with `-ExecutionPolicy Bypass` for that one process only. Your machine's policy is not changed.

## Command line

Everything the Clean tab does also works without a window - for scripts, scheduled tasks and remote sessions.

```powershell
# What the Clean tab would find, largest first, with totals by risk (read-only)
powershell -ExecutionPolicy Bypass -File .\src\Burrow.ps1 -Report

# What is inside a folder - the Explore tab without the window (read-only)
powershell -ExecutionPolicy Bypass -File .\src\Burrow.ps1 -Report -Path $env:LOCALAPPDATA

# Clean every target rated SAFE: Recycle Bin and the 24h guard always on
powershell -ExecutionPolicy Bypass -File .\src\Burrow.ps1 -Clean -DryRun    # preview first
powershell -ExecutionPolicy Bypass -File .\src\Burrow.ps1 -Clean            # asks before it starts
powershell -ExecutionPolicy Bypass -File .\src\Burrow.ps1 -Clean -Yes       # for Task Scheduler

# Every run Burrow has made, and undo one
powershell -ExecutionPolicy Bypass -File .\src\Burrow.ps1 -History
powershell -ExecutionPolicy Bypass -File .\src\Burrow.ps1 -Restore last

# Add -Json to -Report, -Clean or -History for machine-readable output
```

`-Clean` never runs unattended by accident: without `-Yes` it asks, and in a session that cannot ask it refuses. `-Permanent` skips the Recycle Bin.

```text
PS> .\src\Burrow.ps1 -Clean -DryRun

Would remove Item                                 Note
------------ ----                                 ----
760 MB       npm cache
448 MB       pnpm store
1.45 GB      uv cache
-            VS Code / Cursor old extensions      skipped: close Code first
2.09 GB      VS Code / Cursor extension downloads
919 MB       Chrome cache (all profiles)
3.93 GB      NVIDIA app update artifacts
-            Windows Update cache                 skipped: needs Administrator
...

Dry run: 10.85 GB would be removed. Nothing was deleted.
```

## What it cleans

The full list, with what each location is, what deleting it costs and the exact paths, is in **[docs/TARGETS.md](docs/TARGETS.md)** - generated from the same table the app runs on. In short:

| Area | Examples |
|---|---|
| Package managers | npm (including `_npx`), pnpm, Yarn, Bun, pip, uv, NuGet, Gradle, Maven, Cargo, Composer, pub |
| Build caches | Go, .NET, old Playwright browsers (newest kept), Puppeteer, Hugging Face models, Electron |
| Editors | VS Code / Cursor obsolete extensions and half-finished installs, cached `.vsix` downloads, C/C++ IntelliSense, JetBrains, Visual Studio, Unity / Unreal |
| Browsers and apps | Chrome, Edge and Brave caches in every profile (never logins, cookies or history), Discord, Slack |
| GPU | NVIDIA, AMD and DirectX shader caches (marked *stutter*) |
| Leftovers | NVIDIA driver and app updates, the NVIDIA extraction folder, Logitech G HUB updates, superseded DriverStore packages, old installers in Downloads |
| Windows | Temp, crash dumps, error reports, thumbnails, logs, Windows Update and Delivery Optimization caches, the Recycle Bin |
| Explained, not deleted | WSL disks, Docker Desktop disk, hibernation file, `Windows\Installer` |

## Whitelist, history, logs and data

Burrow keeps its data in `%LOCALAPPDATA%\Burrow` (set the `BURROW_DATA` environment variable to put it elsewhere):

| File | What it is |
|---|---|
| `whitelist.txt` | One path per line. Anything at or under it is invisible to every tab. `%ENVIRONMENT%` variables expand. Open it from **Whitelist** in the window, or tick projects in Purge and click **Protect selected**. |
| `runs.jsonl` | One line per run: when, which tab, Recycle Bin or permanent, how many items, how much. The History tab reads it. |
| `journal\<run>.txt` | Every path a run removed, one per line - what Undo puts back. |
| `logs\burrow_*.log` | One log per session: every item, its size before and after, and anything left behind and why. |
| `logs\burrow-history.csv` | Every target ever cleaned, with before / after / freed sizes. |

## Advanced: WinSxS cleanup

`tools\WinSxS Cleanup - PREVIEW.cmd` measures the Windows component store and update cache and changes nothing. `tools\WinSxS Cleanup - RUN.cmd` runs `DISM /StartComponentCleanup` and empties the Windows Update download cache. Both ask for Administrator. RUN keeps your ability to uninstall Windows updates; see the comments in the `.cmd` file if you want the extra space from `/ResetBase` and accept losing that.

The Health tab's **Clean up Windows components** job opens the same RUN script in its own window: DISM takes 10-20 minutes and must not be interrupted.

## FAQ

**I cleaned 5 GB but my free space did not change.**
Recycle Bin mode moves files to the bin; they still occupy the disk until it is emptied. Burrow offers **Empty Recycle Bin** at the end of every run - but once the bin is emptied, that run can no longer be undone.

**Can I undo a clean?**
Yes, as long as the items are still in the Recycle Bin. Press **Undo** at the end of the run, or pick the run in **History** and press **Put this run back**. From the command line: `-Restore last`.

**Burrow left something out that I ticked.**
It will say why: protected by the guard, holding something that looked irreplaceable, too big for the Recycle Bin, changed in the last 24 hours, or in use. The second-check dialog lets you include flagged items by typing DELETE; the guard has no override, by design.

**Why does Burrow show things it refuses to delete?**
Because you cannot fix what you cannot see. A 10 GB WSL disk is not a cache, but it is space you can win back by moving it to another drive - Burrow shows the command.

**What is the health score?**
100, minus points for things you can act on: a nearly full system drive (the biggest one), a disk reporting trouble or heavy wear, memory or CPU pinned, and weeks without a restart. Hover the score for the reasons.

**Will it log me out of my browser?**
No. Only the cache folders inside each profile are emptied. Passwords, cookies, history, bookmarks and extensions live in other files, and the guard protects them.

**Is it safe to run while I work?**
Yes - that is what the 24-hour guard and the in-use checks are for. For the VS Code extensions target, Burrow skips it while the editor is open.

**My antivirus is suspicious of a PowerShell script that deletes files.**
That is reasonable of it. Every line of Burrow is readable in `src\`; nothing is downloaded or compiled from elsewhere.

## Burrow and Mole

[Mole](https://github.com/tw93/mole) by tw93 is an excellent macOS cleaner and the inspiration for Burrow. Burrow is an independent project for Windows: it shares no code with Mole and is not affiliated with it. Mole also offers its own Windows command-line build.

Where Burrow tries to go further on Windows:

- **A guard that knows what is irreplaceable** - keys, vaults, wallets, mail, saves, VM disks - and a second look inside anything you point at.
- **Undo for whole runs,** from a journal, not only "it is in the Recycle Bin somewhere".
- **Honest about the Recycle Bin,** which Windows bypasses for big items without asking.
- **Explains, not just lists.** Every row carries what it is and what deleting it costs; Explore labels known folders as you browse.
- **Per-file freshness and verify-after-delete,** so a "cleaned" target really shrank.
- **Windows-specific depth:** DriverStore packages via `pnputil`, WSL and Docker disks, the hibernation file, Logitech and NVIDIA update caches, VS Code extension leftovers, `Windows\Installer` protection.
- **A desktop app** with live Health and a full command line, including dry run and unattended mode.

What Burrow deliberately leaves out: the "optimizations" that are folklore on Windows - RAM boosters, registry cleaners, Prefetch wiping - because each one makes a PC slower. See the [roadmap](CONTRIBUTING.md#roadmap) for what is next.

## Development

```powershell
# Tests (Pester 5) - run in both Windows PowerShell 5.1 and PowerShell 7
Invoke-Pester .\tests

# Lint
Invoke-ScriptAnalyzer -Path .\src -Recurse -Settings .\PSScriptAnalyzerSettings.psd1
```

```text
Burrow.cmd, Burrow (Admin).cmd   double-click launchers
src/
  Burrow.ps1          entry point: loads the engine, then the window or the command line
  Burrow.xaml         window layout and theme
  Burrow.Core.ps1     paths, logging, whitelist, path guard, sizing
  Burrow.Guard.ps1    critical locations, irreplaceable-content and cloud checks, Recycle Bin policy
  Burrow.Targets.ps1  the Clean table and its resolvers
  Burrow.Delete.ps1   the deletion engine (freshness, recycle, verify)
  Burrow.Clean.ps1    one Clean target, start to finish (window and -Clean share it)
  Burrow.Journal.ps1  run journal, history and Undo
  Burrow.Walk.ps1     Purge and Big files scans, Purge rules
  Burrow.Explore.ps1  folder sizing and location recognition
  Burrow.Drivers.ps1  superseded DriverStore packages
  Burrow.Apps.ps1     installed apps, uninstall strings, leftovers
  Burrow.Health.ps1   system snapshot, health score, maintenance jobs
  Burrow.Dialog.ps1   the in-window dialogs
  Burrow.Scan.ps1     background scans and live views feeding the window
  Burrow.Actions.ps1  everything that deletes: guard, second look, confirm, journal
  Burrow.Report.ps1   the command line
tests/                Pester tests (temp folders only - never real data)
tools/                WinSxS cleanup, icon, docs and social-card generators
docs/                 TARGETS.md and screenshots
```

Contributions are welcome - new cleanup targets especially. Please read [CONTRIBUTING.md](CONTRIBUTING.md) first: every target needs honest *What* and *Impact* text, and there is a short checklist of safety rules.

## License

[MIT](LICENSE) (c) 2026 Nabaskar Brahma.
