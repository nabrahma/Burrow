<#
    Burrow core: version, data paths, logging, formatting, the whitelist, the
    path guard and sizing.

    No WPF in here. This file is dot-sourced by the window, by every background
    scan runspace, by the headless -Report mode and by the tests, so it must load
    cleanly in all of them and must do nothing on load beyond defining things.
#>

$script:BurrowVersion = '1.1.0'

# Recycle Bin deletion. SHFileOperation with FOF_ALLOWUNDO is the only way to get a
# genuine undo; Remove-Item is always permanent. Batched (double-null separated) so
# a folder of 50k files is one shell call rather than 50k.
#
# Guarded because every scan runspace dot-sources this file, and the type only
# needs compiling once per process.
if (-not ('Burrow.Recycler' -as [type])) {
    Add-Type @'
using System;
using System.Runtime.InteropServices;
namespace Burrow {
    public static class Recycler {
        [StructLayout(LayoutKind.Sequential, CharSet = CharSet.Unicode)]
        struct SHFILEOPSTRUCT {
            public IntPtr hwnd;
            public uint   wFunc;
            public string pFrom;
            public string pTo;
            public ushort fFlags;
            public int    fAnyOperationsAborted;
            public IntPtr hNameMappings;
            public string lpszProgressTitle;
        }
        [DllImport("shell32.dll", CharSet = CharSet.Unicode)]
        static extern int SHFileOperation(ref SHFILEOPSTRUCT FileOp);

        const uint   FO_DELETE          = 3;
        const ushort FOF_SILENT         = 0x0004;
        const ushort FOF_NOCONFIRMATION = 0x0010;
        const ushort FOF_ALLOWUNDO      = 0x0040;
        const ushort FOF_NOCONFIRMMKDIR = 0x0200;
        const ushort FOF_NOERRORUI      = 0x0400;

        public static int Recycle(string[] paths) {
            if (paths == null || paths.Length == 0) return 0;
            SHFILEOPSTRUCT op = new SHFILEOPSTRUCT();
            op.wFunc  = FO_DELETE;
            op.pFrom  = string.Join("\0", paths) + "\0\0";
            op.fFlags = (ushort)(FOF_SILENT | FOF_NOCONFIRMATION | FOF_ALLOWUNDO |
                                 FOF_NOCONFIRMMKDIR | FOF_NOERRORUI);
            return SHFileOperation(ref op);
        }
    }
}
'@
}

# ================================================================ PATHS =======
# Logs, run history and the whitelist live in %LOCALAPPDATA%\Burrow, never under
# %TEMP%: the Clean tab empties %TEMP%, and the record of a run must survive the
# run itself. Set BURROW_DATA to keep them somewhere else.
function Get-BurrowDataDir {
    if ($env:BURROW_DATA) { return $env:BURROW_DATA }
    Join-Path $env:LOCALAPPDATA 'Burrow'
}

function Initialize-BurrowPath {
    param([string]$DataDir = (Get-BurrowDataDir))
    $logDir = Join-Path $DataDir 'logs'
    if (-not (Test-Path -LiteralPath $logDir)) { New-Item -ItemType Directory -Path $logDir -Force | Out-Null }
    $script:DataDir   = $DataDir
    $script:LogDir    = $logDir
    $script:LogFile   = Join-Path $logDir ('burrow_{0}.log' -f (Get-Date -Format 'yyyy-MM-dd_HHmmss'))
    $script:CsvFile   = Join-Path $logDir 'burrow-history.csv'
    $script:WhiteFile = Join-Path $DataDir 'whitelist.txt'
}

function Test-IsAdmin {
    ([Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()
    ).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
}

# ============================================================== LOGGING =======
# Flushed per line, so the record survives a crash or a killed window.
function Write-BurrowLog {
    param([string]$Msg, [string]$Level = 'INFO')
    if (-not $script:LogFile) { return }
    $line = '{0}  {1,-5}  {2}' -f (Get-Date -Format 'HH:mm:ss'), $Level, $Msg
    [System.IO.File]::AppendAllText($script:LogFile, $line + [Environment]::NewLine)
}

function Format-Size {
    param([double]$Bytes)
    if ($Bytes -ge 1GB) { return '{0:N2} GB' -f ($Bytes / 1GB) }
    if ($Bytes -ge 1MB) { return '{0:N0} MB' -f ($Bytes / 1MB) }
    if ($Bytes -gt 0)   { return '{0:N0} KB' -f ($Bytes / 1KB) }
    return '-'
}

# ============================================================= WHITELIST ======
# One path prefix per line; environment variables such as %USERPROFILE% expand.
# Anything under a listed path is invisible to every tab, and the whitelist is
# checked again at delete time - not just at scan time.
function Get-Whitelist {
    param([string]$Path = $script:WhiteFile)
    if (-not $Path -or -not (Test-Path -LiteralPath $Path)) { return @() }
    @(Get-Content -LiteralPath $Path -ErrorAction SilentlyContinue |
        Where-Object { $_.Trim() -and -not $_.Trim().StartsWith('#') } |
        ForEach-Object { [Environment]::ExpandEnvironmentVariables($_.Trim()).TrimEnd('\').ToLower() })
}

function Test-Whitelisted {
    param([string]$Path, [string[]]$List = $script:White)
    if (-not $List -or [string]::IsNullOrWhiteSpace($Path)) { return $false }
    $p = $Path.TrimEnd('\').ToLower()
    foreach ($w in $List) { if ($p -eq $w -or $p.StartsWith("$w\")) { return $true } }
    $false
}

function Add-Whitelist {
    param([string[]]$Paths)
    if (-not (Test-Path -LiteralPath $script:WhiteFile)) {
        @('# Burrow whitelist - one path per line. %ENVIRONMENT% variables are expanded.',
          '# Anything at or under these paths is ignored by every tab.') |
            Set-Content -LiteralPath $script:WhiteFile -Encoding UTF8
    }
    if ($Paths) { Add-Content -LiteralPath $script:WhiteFile $Paths -Encoding UTF8 }
    $script:White = @(Get-Whitelist)
    if ($Paths) { Write-BurrowLog "WHITELIST added: $($Paths -join ' ; ')" }
}

# ================================================================ SAFETY ======
# Locations that are never deleted as a whole, whatever a target or a selection
# says. Built from the environment rather than hard-coded, so a machine with
# Windows on D: or a redirected Documents folder is protected just the same.
function Get-ProtectedPath {
    $u = $env:USERPROFILE
    $list = @(
        "$env:SystemDrive\", $env:SystemRoot, (Join-Path $env:SystemRoot 'System32'),
        $env:ProgramFiles, ${env:ProgramFiles(x86)}, $env:ProgramData,
        (Split-Path -Parent $u), $u, $env:LOCALAPPDATA, $env:APPDATA, "$u\AppData", "$u\AppData\LocalLow",
        "$u\Documents", "$u\Desktop", "$u\Downloads", "$u\Pictures", "$u\Videos", "$u\Music", "$u\OneDrive",
        $env:OneDrive,
        [Environment]::GetFolderPath('MyDocuments'), [Environment]::GetFolderPath('Desktop'),
        [Environment]::GetFolderPath('MyPictures'), [Environment]::GetFolderPath('MyVideos'),
        [Environment]::GetFolderPath('MyMusic')
    )
    @($list | Where-Object { $_ } | ForEach-Object { $_.TrimEnd('\').ToLower() } | Sort-Object -Unique)
}

function Assert-SafePath {
    param([string]$Path)
    if ([string]::IsNullOrWhiteSpace($Path))   { throw 'empty path' }
    if (-not [IO.Path]::IsPathRooted($Path))   { throw 'not an absolute path' }
    $p = $Path.TrimEnd('\')
    if ($p.ToLower() -match '^[a-z]:$')        { throw 'drive root' }
    if ((Get-ProtectedPath) -contains $p.ToLower()) { throw 'protected location' }
    if (Test-Whitelisted $p)                   { throw 'whitelisted' }
    $crit = Test-CriticalPath $p
    if ($crit) { throw "critical: $($crit.Name) - $($crit.Why)" }
    $true
}

# ================================================================ SIZING ======
function Get-RecycleBinByte {
    try {
        $shell = New-Object -ComObject Shell.Application
        $sum = [int64]0
        $shell.NameSpace(0xA).Items() | ForEach-Object { $sum += [int64]$_.ExtendedProperty('Size') }
        return $sum
    } catch { return [int64]0 }
}

# Bytes under a folder, or the size of a single file. robocopy /L lists without
# copying and is several times faster than Get-ChildItem -Recurse on big trees;
# /XJ keeps it from following junctions out of the folder being measured.
function Get-TreeBytes {
    param([string]$Path)
    if ([string]::IsNullOrWhiteSpace($Path)) { return [int64]0 }
    if ($Path -eq 'shell:RecycleBinFolder') { return Get-RecycleBinByte }
    if ([IO.Directory]::Exists($Path)) {
        $out = robocopy $Path NULL /L /S /BYTES /NC /NDL /NFL /NJH /XJ /R:0 /W:0 /MT:16 2>$null | Out-String
        $global:LASTEXITCODE = 0   # robocopy reports findings, not failure
        if ($out -match 'Bytes\s*:\s+(\d+)') { return [int64]$Matches[1] }
        return [int64]0
    }
    # A single file. Read the length from the directory listing rather than by
    # opening the file: hiberfil.sys and pagefile.sys are always in use, and a
    # plain stat of them fails while the directory entry is still readable.
    try {
        $parent = [IO.Path]::GetDirectoryName($Path)
        $leaf   = [IO.Path]::GetFileName($Path)
        if (-not $parent -or -not $leaf) { return [int64]0 }
        foreach ($f in ([IO.DirectoryInfo]::new($parent)).EnumerateFiles($leaf)) { return [int64]$f.Length }
    } catch { }
    [int64]0
}

# ============================================================== WALKING =======
# The walker used by Purge and Big files. A plain recursive enumeration would
# descend into node_modules and spend minutes there; this prunes at the boundary.
# OnDir returns $true to stop descending into a directory.
function Invoke-TreeWalk {
    param([string]$Root, [string[]]$SkipNames, [scriptblock]$OnDir, [scriptblock]$OnFile, [int]$MaxDepth = 12)
    $stack = New-Object System.Collections.Generic.Stack[object]
    $stack.Push(@{ P = $Root; D = 0 })
    while ($stack.Count -gt 0) {
        $cur = $stack.Pop()
        if ($cur.D -gt $MaxDepth) { continue }
        $subs = $null
        try { $subs = [System.IO.Directory]::GetDirectories($cur.P) } catch { continue }
        if ($OnFile) {
            # DirectoryInfo.EnumerateFiles hands back FileInfo objects whose size
            # and timestamps are already populated from the directory scan itself.
            # Building a FileInfo from a path string instead costs one extra stat
            # per file, and that dominates the cost of a whole-drive walk.
            try {
                foreach ($f in ([System.IO.DirectoryInfo]::new($cur.P)).EnumerateFiles()) { & $OnFile $f }
            } catch { }
        }
        foreach ($s in $subs) {
            $leaf = [System.IO.Path]::GetFileName($s).ToLower()
            if ($SkipNames -contains $leaf) { continue }
            $prune = $false
            if ($OnDir) { $prune = [bool](& $OnDir $s) }
            if (-not $prune) { $stack.Push(@{ P = $s; D = $cur.D + 1 }) }
        }
    }
}

function Get-FixedDriveRoot {
    @((Get-CimInstance Win32_LogicalDisk -Filter 'DriveType=3').DeviceID | ForEach-Object { "$_\" })
}

# The guardrails Assert-SafePath relies on. Loaded from here so that every
# runspace, the CLI and the tests get them simply by loading the core.
. (Join-Path $PSScriptRoot 'Burrow.Guard.ps1')
