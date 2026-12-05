# Changelog

All notable changes to Burrow are documented here. The format follows
[Keep a Changelog](https://keepachangelog.com/en/1.1.0/), and Burrow uses
[Semantic Versioning](https://semver.org/).

## [Unreleased]

## [1.1.0] - 2026-12-05

A safety release, a new look, and the two tabs Mole users asked for.

### Added
- **A critical-location guard.** Burrow now refuses, whatever is ticked and in
  every tab, the places whose loss cannot be undone by a re-download: SSH, GPG,
  cloud and Git credentials, Windows' own credential and certificate stores,
  password managers (KeePass, 1Password, Bitwarden), crypto wallets and the
  extension storage inside browser profiles where MetaMask and others keep
  their vaults, mail
  stores, game saves, WSL / Docker / Hyper-V / VirtualBox disks, registry
  hives, fonts, the search index and Prefetch, and Windows' system folders.
  Browser profiles and cloud-sync roots are protected as a whole while their
  caches stay cleanable.
- **A second check before anything is removed.** Explore, Big files and
  Leftovers look inside what you ticked for private keys, `.env` files, wallet
  and vault files, signing keystores, mailboxes, virtual disks and Git, SVN or
  Mercurial repositories, and for folders that sync to OneDrive, Dropbox,
  Google Drive, iCloud, Box or MEGA. Those are left out unless you type DELETE.
  Purge runs the same check during its scan, and never offers such a folder.
- **Dry run.** A switch in the window and `-DryRun` on the command line: every
  decision a real run takes - same guard, same 24h rule, same refusals - and
  nothing deleted.
- **History and Undo.** Every run is journaled. The new History tab lists them,
  and puts a Recycle Bin run back where it came from - never overwriting
  anything that exists there now. `-History` and `-Restore <id>|last` do the
  same from the command line.
- **Health tab**: a 0-100 score with the reasons, CPU, memory, disk and network
  activity, drives, disk health (and wear, as Administrator), the processes
  writing to disk and using memory right now, refreshed every two seconds.
- **Maintenance**: flush DNS, refresh the icon cache, re-TRIM SSDs, check disk
  health, Windows component cleanup and restarting Explorer - each explained,
  previewed and confirmed. Burrow deliberately offers no RAM "booster", registry
  "cleaner" or Prefetch wiping: each of those makes Windows slower.
- **Unattended clean**: `-Clean` cleans every target rated safe, Recycle Bin
  and 24h guard on. It asks first unless `-Yes`, and refuses in a session where
  it cannot ask. `-Json` for scripts.
- An UNDO and an EMPTY RECYCLE BIN button at the end of every run.

### Changed
- **New look.** The window is a cobalt postage stamp on black - perforated
  edges, a halftone print, black ink, a cream version badge and a postmark that
  counts what is ticked - and the stamp turns magenta when Burrow runs as
  Administrator. New halftone logo and icons.
- Every confirmation is drawn inside the window instead of a message box, with
  Cancel as the default button. Deleting permanently now asks you to type
  DELETE.
- Safety switches (Recycle Bin, 24h guard, Dry run) moved to one bar that
  applies to every tab, and they turn magenta when a protection is off.
- Explore picks drives with one click; Big files picks its size the same way.
- Big files and Purge drop deleted rows instead of rescanning every drive.
- Apps scans on first visit.

### Fixed
- Windows permanently deletes, without asking, anything too big for its
  Recycle Bin or on a drive without one. Burrow now checks the bin's size and
  policy first and leaves such items in place, naming each one, instead of
  letting them be deleted for good.
- A clean that included the Recycle Bin target could empty the bin after
  recycling the other targets, making the whole run permanent. The bin is now
  always emptied first.

## [1.0.0] - 2026-12-05

First public release.

### Added
- **Explore tab**: walk any drive folder by folder, largest first, with a share
  bar per item. Burrow labels every location it recognises and explains what
  it is; it refuses to delete anything Windows or an installed program owns,
  and anything it has decided never to delete (a WSL disk, for example).
- **Headless reports**: `-Report` prints what the Clean tab would find, and
  `-Report -Path <folder>` prints what is inside a folder. Both accept `-Json`.
  Neither deletes anything.
- **"Move or shrink" rows** for space Burrow will not delete but you can win
  back: WSL distro disks, the Docker Desktop disk and the hibernation file, each
  with the exact commands.
- New Clean targets: VS Code / Cursor obsolete extensions and half-finished
  installs, cached `.vsix` downloads, old Playwright browser builds (the newest
  of each browser is kept), uv, Bun, Hugging Face models, Discord, Slack, the
  Logitech G HUB update cache, and old installers in Downloads.
- New Purge rules: Nuxt, SvelteKit, Turborepo, Parcel, ruff, Dart, Zig, and
  Gradle Kotlin DSL projects.
- Purge never offers a folder that contains files Git tracks.
- Targets can name processes that must be closed first; the clean skips them
  while those apps run, and **Select safe** leaves them unticked.
- `docs/TARGETS.md`, generated from the target table, listing every location
  Burrow can touch.
- Pester test suite, PSScriptAnalyzer settings and a GitHub Actions workflow
  that runs both under Windows PowerShell 5.1 and PowerShell 7.

### Changed
- Code moved into `src/`, icons into `assets/`, helper scripts into `tools/`;
  the window layout now lives in `src/Burrow.xaml`.
- Logs, history and the whitelist moved to `%LOCALAPPDATA%\Burrow`
  (override with `BURROW_DATA`), so Burrow works from any folder.
- Protected locations are built from the environment rather than hard-coded
  `C:\` paths, so a machine with Windows on another drive, or with Documents
  redirected to OneDrive, is protected the same way.
- Background scans share one job runner: every tab now refuses to start a
  second scan on top of a running one, and a scan that fails ends cleanly with
  its error shown instead of leaving buttons disabled.
- Disabled buttons now look disabled.

### Fixed
- Uninstalling an app whose uninstall command is an unquoted path with spaces
  (`C:\Program Files\Foo\uninst.exe /S`) failed to start.
- `MsiExec /I{...}` uninstall entries opened the Repair dialog instead of
  uninstalling; they are now run as `/X{...}`.
- "Find leftovers" could offer unrelated folders: it searched with generic
  words such as "Microsoft" or "Graphics", matched plain folders in the user
  profile, and could match another installed program's folder. It now ignores
  generic words, only searches dot-folders in the profile, and never offers a
  folder that belongs to an app that is still installed.
- The Big files delete button stayed enabled during a scan, so a delete could
  start a second scan on top of the first.
