# Contributing to Burrow

Thanks for helping. Burrow deletes files on other people's computers, so the bar
for changes is "would I run this on my own machine without reading the diff?"
This page tells you how to get there.

## Getting set up

You need Windows 10 or 11. Nothing else is required to run Burrow; to develop it:

```powershell
Install-Module Pester -MinimumVersion 5.5 -Scope CurrentUser -SkipPublisherCheck
Install-Module PSScriptAnalyzer -Scope CurrentUser
```

Run it straight from your clone:

```powershell
.\Burrow.cmd                                                    # the window
powershell -ExecutionPolicy Bypass -File .\src\Burrow.ps1 -Report   # headless
```

Set `BURROW_DATA` to a scratch folder if you want development logs kept apart
from your real ones.

## Before you open a pull request

```powershell
# Exactly what CI runs: the tests plus a smoke test of the headless reports
powershell -NoProfile -ExecutionPolicy Bypass -File .\tests\Invoke-CI.ps1   # Windows PowerShell 5.1
pwsh -NoProfile -File .\tests\Invoke-CI.ps1                                 # PowerShell 7

Invoke-ScriptAnalyzer -Path .\src -Recurse -Settings .\PSScriptAnalyzerSettings.psd1
```

Both PowerShell versions matter: the launchers use Windows PowerShell 5.1,
because it is on every Windows machine. CI runs the tests on both.

## Adding a Clean target

Targets live in `src/Burrow.Targets.ps1`. Each one is a hashtable; the header
of that file documents every field. A good target:

1. **Is something that refills by itself.** Caches, downloads already applied,
   leftovers. Not user data, not settings, not anything a program needs to run.
2. **Has honest `What` and `Impact` text.** `What` says what the location is.
   `Impact` says exactly what the user pays if it goes: a re-download, a slow
   first build, a stutter, lost local history. If you are not sure, it is not
   `safe`.
3. **Picks the right `Risk`.** Only `safe` is ticked by **Select safe**:
   - `safe` - rebuilds quickly and invisibly
   - `slow` - correct to delete, but costs real time or bandwidth to get back
   - `stutter` - degrades how something feels until it warms up again
   - `blocked` / `manual` - shown and explained, never deleted (`Kind='Info'`)
4. **Uses environment variables, never `C:\`.** `$L` (`%LOCALAPPDATA%`), `$A`,
   `$U`, `$PD`, `$W` and `$SD` are defined at the top of `Get-Targets`.
5. **Sets `Admin=$true`** if a normal user cannot delete there, and
   **`Closed=@('process')`** if the app must be closed first.
6. **Prefers `Contents`.** Use `Items` with a resolver only when the folder
   holds a mix of things to keep and things to remove (see
   `Get-StaleEditorExtension` and `Get-StalePlaywrightBuild`).

Then:

- add a test if you wrote a resolver (see `tests/Targets.Tests.ps1`);
- regenerate the docs: `powershell -ExecutionPolicy Bypass -File .\tools\Export-TargetDocs.ps1`
  (a test fails if you forget);
- note it in `CHANGELOG.md` under **Unreleased**.

Paths in `Contents` and `Command` targets are run through the path guard by the
test suite, so a target that points at a protected location fails CI.

## Adding a Purge rule

Rules live at the top of `src/Burrow.Walk.ps1`. Every rule needs a **marker**:
a file that must exist in the parent folder to prove the match is a generated
artifact of a real project. A rule without a marker is only acceptable for
names that nothing hand-written ever uses (`__pycache__`, `.pytest_cache`).

## Safety rules for code

These are not style preferences. A pull request that breaks one will not be merged.

- **Every delete goes through `Assert-SafePath` at the moment of deletion,**
  not only at scan time. The whitelist can change between the two.
- **Recycle Bin mode never falls back to a permanent delete.** If the bin
  refuses an item, the item stays and the log says so.
- **Never follow a reparse point** (junction or symlink) into or out of a target.
- **Never claim more than was removed.** Re-measure after deleting, and report
  "moved to the Recycle Bin" separately from "free space went up".
- **Nothing deletes without asking first.** In the window every removal goes
  through `Confirm-Removal` (or `Invoke-PathRemoval`, which calls it), and the
  default button of every dialog that removes something is the one that does
  not. Permanent deletes ask for DELETE to be typed. `-Report` stays read-only.
- **The critical-location guard has no override.** `Burrow.Guard.ps1` lists
  what is never deleted; `Assert-SafePath` refuses it. Add to that list freely;
  never add a way around it.
- **Look before deleting what the user pointed at.** Explore, Big files and
  Leftovers run `Find-SensitiveContent` and the cloud-sync check, and leave
  flagged items out unless DELETE is typed.
- **Dry run takes the same decisions.** Same plans, same guard, same refusals -
  it only stops before executing them.
- **Journal what you remove.** Anything the engine deletes goes through
  `Add-RunItem`, so History can show it and Undo can put it back.
- **Never let Windows decide.** Check `Get-RecycleBinPolicy` before recycling:
  the shell permanently deletes what its bin cannot hold, without asking.
- **Tests use `$TestDrive` only.** No test may touch a real user location.

## Code style

- PowerShell 5.1 compatible: no `?.`, `??`, ternaries or `ForEach-Object -Parallel`
  in `src/`.
- **ASCII only** in `src/`, `tools/` and the launchers. Windows PowerShell 5.1
  reads a `.ps1` without a byte-order mark in the system code page, so a single
  curly quote or em dash can change a string. A test enforces this.
- Approved verbs (`Get-Verb`) for function names.
- Comments explain **why**, especially the scar tissue: when code looks more
  careful than it needs to be, the comment above it says what went wrong
  without it. Keep those.
- Engine files (`Core`, `Guard`, `Targets`, `Delete`, `Journal`, `Clean`,
  `Walk`, `Explore`, `Drivers`, `Apps`, `Health`) must not touch WPF. They are loaded by background runspaces and by
  the tests.

## Regenerating assets

```powershell
powershell -ExecutionPolicy Bypass -File .\tools\Make-Icons.ps1          # assets\*.ico, *.png
powershell -ExecutionPolicy Bypass -File .\tools\Export-TargetDocs.ps1   # docs\TARGETS.md
powershell -ExecutionPolicy Bypass -File .\src\Burrow.ps1 -Screenshot .\docs\screenshot.png -ScreenshotSelectSafe
powershell -ExecutionPolicy Bypass -File .\src\Burrow.ps1 -Screenshot .\docs\hover.png -ScreenshotSelectSafe -ScreenshotHover "npm cache"
powershell -ExecutionPolicy Bypass -File .\src\Burrow.ps1 -Screenshot .\docs\explore.png -ScreenshotExplore C:\
powershell -ExecutionPolicy Bypass -File .\src\Burrow.ps1 -Screenshot .\docs\health.png -ScreenshotTab health
powershell -ExecutionPolicy Bypass -File .\src\Burrow.ps1 -Screenshot .\docs\confirm.png -ScreenshotSelectSafe -ScreenshotConfirm
powershell -ExecutionPolicy Bypass -File .\tools\Make-SocialPreview.ps1     # docs\social-preview.png
```

Screenshots show the machine they are taken on - check them before committing.
`-ScreenshotConfirm` captures the real confirmation and then answers Cancel, so
it never deletes anything.

## Releasing

1. Move **Unreleased** in `CHANGELOG.md` to a new version heading.
2. Bump `$script:BurrowVersion` in `src/Burrow.Core.ps1` (a test checks the two agree).
3. Build the download - `git archive` honours the `export-ignore` entries in
   `.gitattributes`, so tests and CI files stay out of it:

   ```powershell
   git archive --format=zip --prefix=Burrow/ -o Burrow.zip vX.Y.Z
   ```

4. Create the GitHub release for tag `vX.Y.Z` and attach it as **`Burrow.zip`**
   - keep that exact name, because the README's download link points at
   `releases/latest/download/Burrow.zip`.

## Roadmap

Ideas that would make Burrow better, roughly in order. Open an issue before
starting a big one.

- Schedule `-Clean` from the window (a Task Scheduler entry, shown and removable).
- A duplicate-file finder: hash-verified, Recycle Bin only, never inside the guard.
- Startup apps: list what runs at sign-in and switch it off (never delete it).
- Show WinSxS cleanup progress inside the Admin window.
- Per-target whitelist entries (keep the pnpm store, clean everything else).
- Localised `pnputil` parsing, so superseded drivers are found on non-English Windows.

## Conduct

Be kind. This project follows the [Code of Conduct](CODE_OF_CONDUCT.md).
