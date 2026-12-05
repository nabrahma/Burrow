<p align="center">
  <img src="assets/burrow-256.png" width="112" alt="Burrow logo: a mole climbing out of its burrow">
</p>

<h1 align="center">Burrow</h1>

<p align="center">
  <b>A careful disk cleaner for Windows.</b><br>
  See what is eating your drive, what each thing is, and get the space back without breaking anything.
</p>

<p align="center">
  <a href="https://github.com/nabrahma/Burrow/releases/latest"><img src="https://img.shields.io/github/v/release/nabrahma/Burrow?label=release&color=2F7D5C" alt="Latest release"></a>
  <a href="https://github.com/nabrahma/Burrow/actions/workflows/ci.yml"><img src="https://github.com/nabrahma/Burrow/actions/workflows/ci.yml/badge.svg" alt="CI"></a>
  <img src="https://img.shields.io/badge/Windows-10%20%7C%2011-0078D6" alt="Windows 10 and 11">
  <img src="https://img.shields.io/badge/install-none-2F7D5C" alt="No install">
  <a href="LICENSE"><img src="https://img.shields.io/badge/license-MIT-blue" alt="MIT license"></a>
</p>

<p align="center">
  <a href="https://github.com/nabrahma/Burrow/releases/latest/download/Burrow.zip"><b>Download for Windows</b></a>
  &nbsp;&middot;&nbsp; <a href="#install-and-run">Install</a>
  &nbsp;&middot;&nbsp; <a href="docs/TARGETS.md">What it cleans</a>
  &nbsp;&middot;&nbsp; <a href="#safety">Safety</a>
  &nbsp;&middot;&nbsp; <a href="#command-line">Command line</a>
</p>

![Burrow's Clean tab: caches listed with their sizes and what deleting each costs, 15 GB of safe items selected](docs/screenshot.png)

## Why Burrow

Windows fills up quietly: package caches, editor leftovers, driver updates, browser builds, a Linux disk that only ever grows. Most cleaners either show you a number and a big button, or a list of paths you have to research yourself. Burrow does neither.

- **Every row explains itself.** Hover anything for what it is, what deleting it costs - a re-download, a slow first build, a stutter - and whether **Select safe** will pick it.
- **It finds the space other cleaners miss.** Obsolete VS Code extensions, old Playwright browsers, superseded GPU drivers, Logitech and NVIDIA update caches, `node_modules` across every drive - and the big things it will not touch, like WSL and Docker disks, with the commands to move them.
- **Undo by default.** Everything goes to the Recycle Bin unless you say otherwise.
- **It proves what it removed.** Each target is measured again after cleaning; anything that did not shrink is named, with the reason.
- **Nothing to install.** One folder, no runtime, no admin unless you ask. It runs on the PowerShell built into Windows 10 and 11.

Inspired by [Mole](https://github.com/tw93/mole) for macOS, and rebuilt from scratch for Windows around one idea: **a cleaner should never make you guess.**

## Contents

- [What it does](#what-it-does)
- [Safety](#safety)
- [Install and run](#install-and-run)
- [Command line](#command-line)
- [What it cleans](#what-it-cleans)
- [Whitelist, logs and data](#whitelist-logs-and-data)
- [Advanced: WinSxS cleanup](#advanced-winsxs-cleanup)
- [FAQ](#faq)
- [Burrow and Mole](#burrow-and-mole)
- [Development](#development)

## What it does

| Tab | What it is for |
|---|---|
| **Clean** | 57 known locations that refill over time - package-manager caches, browser caches, IDE leftovers, GPU shader caches, update downloads, superseded drivers. Each is sized, rated (safe, costly, stutter) and explained. **Select safe** ticks only what rebuilds invisibly. |
| **Explore** | Where did the space go? Walk down from any drive, largest first, with a share bar for every item. Burrow labels what it recognises: `wsl\` is *your WSL disk, and here is how to move it*; `pagefile.sys` is *the page file, and here is where to resize it*. |
| **Purge** | Build artifacts in your projects on every drive: `node_modules`, `target`, `.venv`, `bin`/`obj`, Unity `Library`, Unreal `Intermediate` and more. Only folders proven to be generated (by a marker file such as `package.json` beside them) are offered, and never one that holds files Git tracks. |
| **Big files** | Every file over 100 MB / 500 MB / 1 GB / 5 GB on every drive, largest first. |
| **Apps** | Installed programs by real size on disk. Runs each vendor's own uninstaller, then finds the folders it left behind. |

It also sizes the big things it will **not** delete - WSL distro disks, the Docker Desktop disk, the hibernation file - and tells you the exact commands to move or shrink them. On a typical developer machine that is often the largest single win.

### Every row explains itself

![The hover card for npm cache: what it is, what happens if you delete it, whether Select safe picks it, and the exact folder](docs/hover.png)

### Explore: where did the space go?

![Burrow's Explore tab on C: - Users, Windows and Program Files with share bars, and the page file and hibernation file labelled](docs/explore.png)

## Safety

Burrow is built on the assumption that a cleaner which deletes the wrong thing once is worse than no cleaner at all.

1. **Nothing is deleted that you did not see and tick.** Every action lists exactly what will go and asks first.
2. **Recycle Bin by default.** Mistakes are undoable. If the bin refuses an item, Burrow leaves it in place - it never quietly falls back to a permanent delete.
3. **A path guard at the moment of deletion.** Drive roots, `Windows`, `Program Files`, `ProgramData`, your profile, Documents, Desktop, Downloads, Pictures, Videos and OneDrive are refused as a whole, wherever Windows has put them.
4. **Your whitelist wins over everything,** and is checked again at deletion time, not only when scanning.
5. **A 24-hour guard, per file.** Anything changed in the last day is kept, so an installer that is unpacking right now is never broken. It is decided file by file, so one busy file protects only itself.
6. **Junctions are never followed.** A link inside a cache can never walk a delete out into real data.
7. **Purge needs proof.** A folder named `build` is only offered if its project marker is beside it, and never if Git tracks any file inside it.
8. **Explore refuses what Windows and your programs own,** and anything Burrow has decided never to delete (such as a WSL disk), even when you tick it.
9. **Drivers only through `pnputil`,** one package at a time, never `/force`. The newest version of every driver, and anything bound to hardware, is always kept.
10. **`Windows\Installer` is never touched.** Deleting from it by hand breaks Office and Visual Studio repair permanently.
11. **It reports the truth.** Each target is measured again after cleaning; "moved to the Recycle Bin" and "free space went up" are reported separately, and anything that did not shrink is named with the reason (in use, too fresh, needs admin, path too long).
12. **Everything is logged** to `%LOCALAPPDATA%\Burrow\logs`, one line at a time, with a CSV history of every run.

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

For system locations (Windows temp, Windows Update cache, superseded drivers, the Logitech G HUB cache), use **`Burrow (Admin).cmd`** instead. You will get a UAC prompt; the window turns amber so you always know which one you are in.

The launchers start PowerShell with `-ExecutionPolicy Bypass` for that one process only. Your machine's policy is not changed.

## Command line

Burrow can report without opening a window. Both commands are read-only.

```powershell
# What the Clean tab would find, largest first, with totals by risk
powershell -ExecutionPolicy Bypass -File .\src\Burrow.ps1 -Report

# What is inside a folder (the Explore tab without the window)
powershell -ExecutionPolicy Bypass -File .\src\Burrow.ps1 -Report -Path $env:LOCALAPPDATA

# Either one as JSON, for scripts and dashboards
powershell -ExecutionPolicy Bypass -File .\src\Burrow.ps1 -Report -Json
```

Example:

```text
Burrow 1.0.0 - C: 11.98 GB free of 306.48 GB

Size     Risk    Item                                 Category
----     ----    ----                                 --------
10.70 GB manual  WSL Linux disks                      Move or shrink
6.62 GB  stutter NVIDIA DX shader cache               GPU shader caches
5.12 GB  safe    Logitech G HUB update cache *        Installer leftovers
4.80 GB  safe    VS Code / Cursor old extensions      IDE caches
3.93 GB  safe    NVIDIA app update artifacts          Installer leftovers
...
    24.99 GB  Safe to clean now (Select safe)
    11.46 GB  Cleanable, but costs a re-download or rebuild
     7.13 GB  Cleanable, games stutter for a while
    21.20 GB  Not cleaned by Burrow - move or shrink by hand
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

## Whitelist, logs and data

Burrow keeps its data in `%LOCALAPPDATA%\Burrow` (set the `BURROW_DATA` environment variable to put it elsewhere):

| File | What it is |
|---|---|
| `whitelist.txt` | One path per line. Anything at or under it is invisible to every tab. `%ENVIRONMENT%` variables expand. Open it from **edit whitelist** in the window, or tick projects in Purge and click **Protect selected**. |
| `logs\burrow_*.log` | One log per session: every item, its size before and after, and anything left behind and why. |
| `logs\burrow-history.csv` | Every target ever cleaned, with before / after / freed sizes. |

## Advanced: WinSxS cleanup

`tools\WinSxS Cleanup - PREVIEW.cmd` measures the Windows component store and update cache and changes nothing. `tools\WinSxS Cleanup - RUN.cmd` runs `DISM /StartComponentCleanup` and empties the Windows Update download cache. Both ask for Administrator. RUN keeps your ability to uninstall Windows updates; see the comments in the `.cmd` file if you want the extra space from `/ResetBase` and accept losing that.

This is kept out of the main window on purpose: DISM takes 10-20 minutes and must not be interrupted.

## FAQ

**I cleaned 5 GB but my free space did not change.**
Recycle Bin mode moves files to the bin; they still occupy the disk until it is emptied. Burrow offers to empty it for you at the end of a clean, or untick **Recycle Bin** for permanent deletion.

**Why does Burrow show things it refuses to delete?**
Because you cannot fix what you cannot see. A 10 GB WSL disk is not a cache, but it is space you can win back by moving it to another drive - Burrow shows the command.

**Some items say "kept fresh" or "locked".**
Files changed in the last 24 hours are protected, and files in use by a running app cannot be removed. Close the app, or wait a day. The log names every file left behind.

**Will it log me out of my browser?**
No. Only the cache folders inside each profile are emptied. Passwords, cookies, history, bookmarks and extensions live in other files.

**Is it safe to run while I work?**
Yes - that is what the 24-hour guard and the in-use checks are for. For the VS Code extensions target, Burrow skips it while the editor is open.

**My antivirus is suspicious of a PowerShell script that deletes files.**
That is reasonable of it. Every line of Burrow is readable in `src\`; nothing is downloaded or compiled from elsewhere.

## Burrow and Mole

[Mole](https://github.com/tw93/mole) by tw93 is an excellent macOS cleaner and the inspiration for Burrow. Burrow is an independent project for Windows: it shares no code with Mole and is not affiliated with it. Mole also offers its own Windows command-line build.

Where Burrow tries to go further on Windows:

- **Explains, not just lists.** Every row carries what it is and what deleting it costs; Explore labels known folders as you browse.
- **Recycle Bin first, everywhere** - including caches and build artifacts.
- **Per-file freshness and verify-after-delete,** so a "cleaned" target really shrank.
- **Windows-specific depth:** DriverStore packages via `pnputil`, WSL and Docker disks, the hibernation file, Logitech and NVIDIA update caches, VS Code extension leftovers, `Windows\Installer` protection.
- **A desktop app** with a headless report for scripts.

What Mole has that Burrow does not (yet): a live system-status dashboard, an `optimize` command, and dry-run / unattended modes for every action. See the [roadmap](CONTRIBUTING.md#roadmap).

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
  Burrow.ps1          entry point: loads the engine, then the window or -Report
  Burrow.xaml         window layout
  Burrow.Core.ps1     paths, logging, whitelist, path guard, sizing
  Burrow.Targets.ps1  the Clean table and its resolvers
  Burrow.Delete.ps1   the deletion engine (freshness, recycle, verify)
  Burrow.Walk.ps1     Purge and Big files scans, Purge rules
  Burrow.Explore.ps1  folder sizing and location recognition
  Burrow.Drivers.ps1  superseded DriverStore packages
  Burrow.Apps.ps1     installed apps, uninstall strings, leftovers
  Burrow.Scan.ps1     background scans feeding the window
  Burrow.Actions.ps1  everything that deletes, with confirmation
  Burrow.Report.ps1   headless reports
tests/                Pester tests (temp folders only - never real data)
tools/                WinSxS cleanup, icon and docs generators
docs/                 TARGETS.md and screenshots
```

Contributions are welcome - new cleanup targets especially. Please read [CONTRIBUTING.md](CONTRIBUTING.md) first: every target needs honest *What* and *Impact* text, and there is a short checklist of safety rules.

## License

[MIT](LICENSE) (c) 2026 Nabaskar Brahma.
