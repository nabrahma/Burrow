<#
.SYNOPSIS
    Administrator-only disk cleanup: the WinSxS component store and the Windows
    Update download cache.

.DESCRIPTION
    Launch with "WinSxS Cleanup - PREVIEW.cmd" (measures, changes nothing) or
    "WinSxS Cleanup - RUN.cmd" (does it) in this folder. Both self-elevate.

    Burrow's window does not do this, on purpose: DISM takes 10-20 minutes, must
    not be interrupted, and has a mode that cannot be undone.

    Logs to the same place as Burrow (%LOCALAPPDATA%\Burrow\logs, or BURROW_DATA).
    Every line is flushed immediately, so the record survives a crash, a reboot,
    or a closed window.

    WHAT GETS DELETED
      1. Superseded component versions in %SystemRoot%\WinSxS - the OLD copies of
         system files kept so updates can be rolled back. Nothing Windows uses is
         removed: DISM decides, not this script.
      2. The contents of %SystemRoot%\SoftwareDistribution\Download - installer
         payloads Windows Update already downloaded. It re-downloads what it needs.

    WHAT IT NEVER TOUCHES
      Personal files, installed programs, drivers, and %SystemRoot%\Installer.

    THE ONE IRREVERSIBLE PART
      Without -KeepUpdateRollback, DISM runs with /ResetBase: installed Windows
      updates can no longer be uninstalled. RUN.cmd passes -KeepUpdateRollback;
      delete that argument from it only if you want the extra space and accept that.

    Do not run this while Windows Update is mid-install. Do not interrupt DISM.

.PARAMETER DryRun
    Analyse and report only. Nothing is changed.

.PARAMETER KeepUpdateRollback
    Skip /ResetBase, so installed updates stay uninstallable. Frees less space.
#>
[CmdletBinding()]
param(
    [switch]$DryRun,
    [switch]$KeepUpdateRollback
)

$ErrorActionPreference = 'Continue'
. (Join-Path $PSScriptRoot '..\src\Burrow.Core.ps1')

# ---------------------------------------------------------------- logging ----
$LogDir = Join-Path (Get-BurrowDataDir) 'logs'
if (-not (Test-Path -LiteralPath $LogDir)) { New-Item -ItemType Directory -Path $LogDir -Force | Out-Null }
$LogFile = Join-Path $LogDir ('winsxs-cleanup_{0}.log' -f (Get-Date -Format 'yyyy-MM-dd_HHmmss'))

function Write-CleanupLog {
    param([string]$Msg, [string]$Level = 'INFO', [ConsoleColor]$Color = 'Gray')
    $line = '{0}  {1,-5}  {2}' -f (Get-Date -Format 'HH:mm:ss'), $Level, $Msg
    Write-Host $line -ForegroundColor $Color
    [System.IO.File]::AppendAllText($LogFile, $line + [Environment]::NewLine)
}

function Get-FreeByte { (Get-PSDrive $env:SystemDrive.TrimEnd(':')).Free }

function Exit-AfterKey {
    param([int]$Code = 0)
    Write-Host "`nFull log: $LogFile" -ForegroundColor Cyan
    Write-Host 'Press any key to close...' -ForegroundColor Yellow
    $null = $Host.UI.RawUI.ReadKey('NoEcho,IncludeKeyDown')
    exit $Code
}

# -------------------------------------------------------------- elevation ----
if (-not (Test-IsAdmin)) {
    Write-CleanupLog 'NOT RUNNING AS ADMINISTRATOR - nothing was changed.' 'ERROR' 'Red'
    Write-CleanupLog 'Close this and double-click "WinSxS Cleanup - RUN.cmd" instead.' 'ERROR' 'Red'
    Exit-AfterKey 1
}

$freeStart = Get-FreeByte
$mode = if ($DryRun) { 'DRY RUN - nothing will be changed' } else { 'LIVE' }
$sxs  = Join-Path $env:SystemRoot 'WinSxS'

Write-CleanupLog ('=' * 78)
Write-CleanupLog "WinSxS cleanup (Burrow $BurrowVersion) - $mode"
Write-CleanupLog "Host $env:COMPUTERNAME   User $env:USERNAME"
Write-CleanupLog "Log  $LogFile"
Write-CleanupLog "$($env:SystemDrive) free before: $(Format-Size $freeStart)"
Write-CleanupLog ('=' * 78)

# --------------------------------------- 1. WinSxS component store -----------
Write-CleanupLog '[1/2] WinSxS component store' 'INFO' 'Cyan'
Write-CleanupLog "      apparent WinSxS size: $(Format-Size (Get-TreeBytes $sxs))"
Write-CleanupLog '      NOTE: much of WinSxS is hard links to live system files, so the'
Write-CleanupLog '            reclaimable share is far smaller than the number above.'

if ($DryRun) {
    Write-CleanupLog '      analysing only (Dism /AnalyzeComponentStore)' 'DRY' 'Yellow'
    $out = Dism.exe /Online /Cleanup-Image /AnalyzeComponentStore 2>&1 | Out-String
} else {
    Write-CleanupLog '      this takes 10-20 minutes; do not interrupt it'
    if ($KeepUpdateRollback) {
        Write-CleanupLog '      running WITHOUT /ResetBase - update rollback preserved' 'INFO' 'Cyan'
        $out = Dism.exe /Online /Cleanup-Image /StartComponentCleanup 2>&1 | Out-String
    } else {
        Write-CleanupLog '      running WITH /ResetBase - update rollback will be LOST' 'WARN' 'DarkYellow'
        $out = Dism.exe /Online /Cleanup-Image /StartComponentCleanup /ResetBase 2>&1 | Out-String
    }
}
$out.Trim() -split "`n" | Where-Object { $_.Trim() } | ForEach-Object { Write-CleanupLog "      $($_.Trim())" }
Write-CleanupLog "      DISM exit code: $LASTEXITCODE"

# --------------------------------------- 2. Windows Update download cache ----
Write-CleanupLog '[2/2] Windows Update download cache' 'INFO' 'Cyan'

$wuPath   = Join-Path $env:SystemRoot 'SoftwareDistribution\Download'
$wuBefore = Get-TreeBytes $wuPath
Write-CleanupLog "      size now: $(Format-Size $wuBefore)"

if ($DryRun) {
    Write-CleanupLog "      would delete $(Format-Size $wuBefore) of downloaded update payloads" 'DRY' 'Yellow'
} elseif ($wuBefore -eq 0) {
    Write-CleanupLog '      already empty, nothing to do' 'SKIP' 'DarkGray'
} else {
    Write-CleanupLog '      stopping wuauserv + bits'
    Stop-Service wuauserv, bits -Force -ErrorAction SilentlyContinue

    $removed = 0; $locked = 0
    Get-ChildItem -LiteralPath $wuPath -Force -ErrorAction SilentlyContinue | ForEach-Object {
        try { Remove-Item -LiteralPath $_.FullName -Recurse -Force -ErrorAction Stop; $removed++ }
        catch {
            $locked++
            Write-CleanupLog "      LOCKED $($_.Name) :: $($_.Exception.Message -replace '\s+', ' ')" 'WARN' 'DarkYellow'
        }
    }

    Write-CleanupLog '      restarting wuauserv + bits'
    Start-Service wuauserv, bits -ErrorAction SilentlyContinue
    Write-CleanupLog "      removed $removed item(s), $locked locked" 'OK' 'Green'
}

# ---------------------------------------------------------------- summary ----
$freeEnd = Get-FreeByte
Write-CleanupLog ('=' * 78)
Write-CleanupLog "$($env:SystemDrive) free after: $(Format-Size $freeEnd)"
Write-CleanupLog "RECLAIMED:     $(Format-Size ($freeEnd - $freeStart))" 'OK' 'Green'
Write-CleanupLog ('=' * 78)
Write-CleanupLog ''
Write-CleanupLog 'NOT DONE HERE, ON PURPOSE: orphaned .msp patches in %SystemRoot%\Installer.'
Write-CleanupLog 'Deleting those by hand permanently breaks Repair / Modify / Uninstall for'
Write-CleanupLog 'Office and Visual Studio, with a full reinstall as the only fix. Use'
Write-CleanupLog 'PatchCleaner (https://www.homedev.com.au/free/patchcleaner), which reads the MSI'
Write-CleanupLog 'registry and only offers genuinely orphaned files. Choose MOVE rather than'
Write-CleanupLog 'Delete, reboot, confirm Office and VS still open, then delete the moved folder.'

Exit-AfterKey 0
