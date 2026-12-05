# Changelog

All notable changes to Burrow are documented here. The format follows
[Keep a Changelog](https://keepachangelog.com/en/1.1.0/), and Burrow uses
[Semantic Versioning](https://semver.org/).

## [Unreleased]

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
