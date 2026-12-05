<#
    History and Undo.

    Every action that deletes is a RUN. While it runs, each item handed to the
    Recycle Bin (or deleted permanently) is appended to a journal file, one path
    per line, flushed as it goes. When it ends, a summary line goes into
    runs.jsonl. The History tab lists those runs; for Recycle Bin runs,
    Restore-BurrowRun puts every item back.

    Restore reads Windows' own Recycle Bin index. Each recycled item becomes a
    pair in X:\$Recycle.Bin\<SID>\ - $Rxxxxxx (the data) and $Ixxxxxx (where it
    came from, when, how big). Restoring is moving $R back to its original path
    and deleting $I: exactly what Explorer's "Restore" does, done by Burrow so it
    can restore a whole run - thousands of items - in one go.

    Needs Burrow.Core.ps1 (data paths, Write-BurrowLog).
#>

function Get-JournalDir {
    $d = Join-Path $script:DataDir 'journal'
    if (-not (Test-Path -LiteralPath $d)) { New-Item -ItemType Directory -Path $d -Force | Out-Null }
    $d
}

function Start-BurrowRun {
    param([string]$Tab, [string]$Mode, [string[]]$Targets)
    if (-not $script:DataDir) { return $null }
    $id = '{0}-{1}' -f (Get-Date -Format 'yyyyMMdd-HHmmss'), $Tab
    $script:CurrentRun = [pscustomobject]@{
        Id = $id; Started = (Get-Date).ToString('o'); Finished = $null; Tab = $Tab; Mode = $Mode
        Targets = @($Targets | Select-Object -First 40); Items = 0; Bytes = [int64]0
        Journal = Join-Path (Get-JournalDir) "$id.txt"
    }
    Write-BurrowLog "RUN $id started ($Mode)"
    $script:CurrentRun
}

# Called by the deletion engine for everything it actually removed.
function Add-RunItem {
    param([string[]]$Paths)
    if (-not $script:CurrentRun -or -not $Paths) { return }
    [IO.File]::AppendAllLines($script:CurrentRun.Journal, [string[]]$Paths)
    $script:CurrentRun.Items += $Paths.Count
}

function Complete-BurrowRun {
    param([int64]$Bytes)
    $run = $script:CurrentRun
    if (-not $run) { return }
    $run.Bytes = $Bytes
    $run.Finished = (Get-Date).ToString('o')
    $line = $run | Select-Object Id, Started, Finished, Tab, Mode, Targets, Items, Bytes | ConvertTo-Json -Compress -Depth 3
    [IO.File]::AppendAllText((Join-Path $script:DataDir 'runs.jsonl'), $line + [Environment]::NewLine)
    Write-BurrowLog "RUN $($run.Id) finished: $($run.Items) item(s), $(Format-Size $Bytes)"
    $script:CurrentRun = $null
}

# Every recorded run, newest first, with whether it has been restored.
function Get-BurrowRun {
    $f = Join-Path $script:DataDir 'runs.jsonl'
    if (-not (Test-Path -LiteralPath $f)) { return @() }
    $dir = Get-JournalDir
    $runs = foreach ($line in [IO.File]::ReadAllLines($f)) {
        if (-not $line.Trim()) { continue }
        try { $r = $line | ConvertFrom-Json } catch { continue }
        $marker = Join-Path $dir "$($r.Id).restored"
        $r | Add-Member -NotePropertyName Restored -NotePropertyValue (Test-Path -LiteralPath $marker) -PassThru
    }
    @($runs | Sort-Object Started -Descending)
}

<#
    Reads one $I index file. Version 1 (Vista-8) stores a fixed 260-character
    path; version 2 (Windows 10+) stores its length first.
#>
function Read-RecycleBinIndex {
    param([string]$Path)
    $b = [IO.File]::ReadAllBytes($Path)
    if ($b.Length -lt 24) { return $null }
    $ver = [BitConverter]::ToInt64($b, 0)
    $orig = if ($ver -ge 2) {
        $len = [BitConverter]::ToInt32($b, 24)
        [Text.Encoding]::Unicode.GetString($b, 28, [math]::Max(0, ($len - 1) * 2))
    } else {
        [Text.Encoding]::Unicode.GetString($b, 24, [math]::Min(520, $b.Length - 24)).TrimEnd([char]0)
    }
    $leaf = [IO.Path]::GetFileName($Path)
    [pscustomobject]@{
        Index    = $Path
        Data     = Join-Path ([IO.Path]::GetDirectoryName($Path)) ('$R' + $leaf.Substring(2))
        Original = $orig
        Size     = [BitConverter]::ToInt64($b, 8)
        Deleted  = [DateTime]::FromFileTime([BitConverter]::ToInt64($b, 16))
    }
}

# The current user's bin folder on each drive. BinDirs overrides it (tests).
function Get-RecycleBinEntry {
    param([string[]]$Drives, [string[]]$BinDirs)
    if (-not $BinDirs) {
        $sid = [Security.Principal.WindowsIdentity]::GetCurrent().User.Value
        $BinDirs = @($Drives | ForEach-Object { Join-Path "$($_.TrimEnd('\'))\" "`$Recycle.Bin\$sid" })
    }
    foreach ($d in $BinDirs) {
        if (-not (Test-Path -LiteralPath $d)) { continue }
        foreach ($i in (Get-ChildItem -LiteralPath $d -Force -Filter '$I*' -ErrorAction SilentlyContinue)) {
            try { $e = Read-RecycleBinIndex $i.FullName; if ($e) { $e } } catch { }
        }
    }
}

<#
    Puts back everything a Recycle Bin run removed. Never overwrites: if
    something already exists at an original path, that item stays in the bin
    and is reported as a conflict. Items Windows has since purged from the bin
    (it drops the oldest when the bin is full) are reported as missing.
#>
function Restore-BurrowRun {
    param([string]$RunId, [switch]$DryRun, [string[]]$BinDirs)
    $res = [pscustomobject]@{ RunId = $RunId; Restored = 0; Bytes = [int64]0; Conflicts = @(); Missing = 0; Failed = @(); Error = $null }
    $run = Get-BurrowRun | Where-Object { $_.Id -eq $RunId } | Select-Object -First 1
    if (-not $run) { $res.Error = "no run with id $RunId"; return $res }
    if ($run.Mode -ne 'recycle') { $res.Error = 'that run deleted permanently - there is nothing in the Recycle Bin to restore'; return $res }
    $journal = Join-Path (Get-JournalDir) "$RunId.txt"
    if (-not (Test-Path -LiteralPath $journal)) { $res.Error = 'the journal for that run is missing'; return $res }

    $wanted = New-Object 'System.Collections.Generic.HashSet[string]' ([StringComparer]::OrdinalIgnoreCase)
    foreach ($l in [IO.File]::ReadAllLines($journal)) { if ($l) { [void]$wanted.Add($l) } }
    $drives = @($wanted | ForEach-Object { [IO.Path]::GetPathRoot($_) } | Where-Object { $_ } | Sort-Object -Unique)
    $since = ([datetime]$run.Started).AddMinutes(-1)

    # If the same path was recycled again later, the copy from THIS run is the
    # first one deleted after it started.
    $entries = Get-RecycleBinEntry -Drives $drives -BinDirs $BinDirs |
        Where-Object { $wanted.Contains($_.Original) -and $_.Deleted -ge $since } |
        Group-Object Original | ForEach-Object { $_.Group | Sort-Object Deleted | Select-Object -First 1 }
    $found = @($entries)
    $res.Missing = $wanted.Count - $found.Count

    foreach ($e in $found) {
        $to = ConvertTo-ExtendedPath $e.Original
        if ([IO.File]::Exists($to) -or [IO.Directory]::Exists($to)) { $res.Conflicts += $e.Original; continue }
        if ($DryRun) { $res.Restored++; $res.Bytes += $e.Size; continue }
        try {
            $parent = [IO.Path]::GetDirectoryName($e.Original)
            if ($parent -and -not [IO.Directory]::Exists((ConvertTo-ExtendedPath $parent))) { [void][IO.Directory]::CreateDirectory((ConvertTo-ExtendedPath $parent)) }
            $from = ConvertTo-ExtendedPath $e.Data
            if ([IO.Directory]::Exists($from)) { [IO.Directory]::Move($from, $to) } else { [IO.File]::Move($from, $to) }
            [IO.File]::Delete($e.Index)
            $res.Restored++; $res.Bytes += $e.Size
        } catch { $res.Failed += "$($e.Original) - $($_.Exception.Message)" }
    }
    if (-not $DryRun -and $res.Restored -gt 0) {
        $summary = "restored $($res.Restored) item(s), $($res.Bytes) bytes, $($res.Conflicts.Count) conflict(s), $($res.Missing) missing, on $((Get-Date).ToString('o'))"
        [IO.File]::WriteAllText((Join-Path (Get-JournalDir) "$RunId.restored"), $summary)
        Write-BurrowLog "RESTORE $RunId - $summary"
    }
    $res
}
