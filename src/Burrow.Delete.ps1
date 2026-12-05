<#
    Burrow deletion engine.

    This exists because the previous inline version was quietly failing on the
    biggest targets on the machine. Three defects, all fixed here:

    1. FRESHNESS WAS TESTED ON DIRECTORIES.
       The 24h guard looked at the top-level children of a target and skipped any
       whose LastWriteTime was recent. For a cache that is nonsense: a directory's
       mtime bumps whenever ANY file under it changes, and a cache is written to
       constantly. So "NVIDIA app update artifacts 3.68 GB" saw its 3 child
       folders all look fresh, kept every one, and removed nothing - while still
       being reported as cleaned. Freshness is now decided per FILE, recursively.

    2. THE RECYCLER FAILED WHOLE BATCHES.
       SHFileOperation is a MAX_PATH-era API. Hand it one path over 259 chars and
       it returns DE_INVALIDFILES (124) having deleted NOTHING - not just that
       item, the entire batch. npm's cache holds 65 such paths, which is why
       861 MB survived a "successful" clean. Batches are now chunked, a failed
       chunk is retried item-by-item so the culprit can be named, and long paths
       are counted and reported rather than silently swallowing the target.

    3. IT DELETED FILE-BY-FILE EVEN WHEN A WHOLE FOLDER WAS GOING.
       74,000 individual shell calls, each one a chance to trip over MAX_PATH.
       When nothing inside a directory is being kept, the directory itself is
       handed over as a single item - the shell recurses internally, the path it
       sees is short, and most long-path failures stop happening at all.

    Nothing here decides WHAT to delete - that is the target table's job. This
    only decides how, and reports honestly what it could not do.

    Callers must run every path through Assert-SafePath first. Needs
    Burrow.Core.ps1 (the Recycler type and Write-BurrowLog).
#>

# Shell APIs cap at MAX_PATH; the .NET file APIs go further with a \\?\ prefix.
$script:MaxShellPath = 259

function ConvertTo-ExtendedPath {
    param([string]$Path)
    if ($Path.StartsWith('\\?\')) { return $Path }
    if ($Path.StartsWith('\\'))   { return '\\?\UNC\' + $Path.Substring(2) }
    '\\?\' + $Path
}

<#
    Walks a target and decides, file by file, what is eligible to go.

    Also works out which directories can go whole. A directory is "blocked" if
    anything under it is being kept - a fresh file, or a subtree we could not
    read. Blocked bubbles up to the root, so a single protected file keeps every
    directory above it alive and nothing gets deleted out from under it.
#>
function Get-DeletePlan {
    param([string]$Root, [bool]$Fresh, [datetime]$Cutoff)

    $plan = [pscustomobject]@{
        Root       = "$Root".TrimEnd('\')
        Files      = New-Object System.Collections.Generic.List[string]
        Dirs       = New-Object System.Collections.Generic.List[string]
        Collapse   = New-Object System.Collections.Generic.List[string]
        Bytes      = [int64]0
        KeptFresh  = 0
        KeptBytes  = [int64]0
        Unreadable = 0
    }
    if ([string]::IsNullOrWhiteSpace($Root) -or -not (Test-Path -LiteralPath $Root)) { return $plan }

    $rootNorm = $Root.TrimEnd('\')
    $cmp      = [StringComparer]::OrdinalIgnoreCase
    $blocked  = New-Object 'System.Collections.Generic.HashSet[string]' $cmp
    # The target root itself is never deleted - "clean the contents" means the
    # folder stays - so it starts blocked and every collapse stops below it.
    [void]$blocked.Add($rootNorm)

    function Add-Blocked {
        param([string]$Dir)
        $d = $Dir.TrimEnd('\')
        while ($d -and $d.Length -ge $rootNorm.Length) {
            if (-not $blocked.Add($d)) { break }   # ancestors already marked
            if ($d -eq $rootNorm) { break }
            $d = [IO.Path]::GetDirectoryName($d)
        }
    }

    $stack = New-Object System.Collections.Generic.Stack[string]
    $stack.Push($rootNorm)
    # A parent is always discovered before its children, so reversing discovery
    # order gives children first - the order rmdir needs.
    $seen = New-Object System.Collections.Generic.List[string]

    while ($stack.Count) {
        $cur = $stack.Pop()
        $di = $null
        try { $di = New-Object System.IO.DirectoryInfo (ConvertTo-ExtendedPath $cur) }
        catch { $plan.Unreadable++; Add-Blocked $cur; continue }

        try {
            foreach ($f in $di.EnumerateFiles()) {
                if ($Fresh -and $f.LastWriteTime -gt $Cutoff) {
                    $plan.KeptFresh++; $plan.KeptBytes += $f.Length
                    Add-Blocked $cur
                    continue
                }
                $plan.Files.Add($cur + '\' + $f.Name)
                $plan.Bytes += $f.Length
            }
        } catch { $plan.Unreadable++; Add-Blocked $cur }

        try {
            foreach ($d in $di.EnumerateDirectories()) {
                # Never follow a reparse point. A junction inside a cache would
                # walk the delete straight out of the target and into real data.
                # It also must not be collapsed away, so its parent stays blocked.
                if ($d.Attributes -band [IO.FileAttributes]::ReparsePoint) { Add-Blocked $cur; continue }
                $child = $cur + '\' + $d.Name
                $seen.Add($child); $stack.Push($child)
            }
        } catch { $plan.Unreadable++; Add-Blocked $cur }
    }

    $seen.Reverse()
    $plan.Dirs = $seen

    # A directory can go whole when it is not blocked but its parent is: that
    # makes it the highest point at which everything below is expendable.
    foreach ($d in $seen) {
        if ($blocked.Contains($d)) { continue }
        if ($blocked.Contains([IO.Path]::GetDirectoryName($d))) { [void]$plan.Collapse.Add($d) }
    }
    $plan | Add-Member -NotePropertyName BlockedDirs -NotePropertyValue $blocked -PassThru
}

<#
    Executes a plan. Returns what actually happened, including the items it could
    not touch and why, so the caller never has to guess.
#>
function Invoke-DeletePlan {
    param($Plan, [bool]$Recycle)

    $res = [pscustomobject]@{
        Locked   = 0
        LongPath = 0
        TooBig   = 0
        NoBin    = $null
        Failed   = New-Object System.Collections.Generic.List[string]
    }

    # Files still needing individual handling: the ones sitting in a directory
    # that has to survive. Everything else is covered by a collapsed folder.
    $loose = New-Object System.Collections.Generic.List[string]
    if ($Plan.BlockedDirs) {
        foreach ($f in $Plan.Files) {
            if ($Plan.BlockedDirs.Contains([IO.Path]::GetDirectoryName($f))) { [void]$loose.Add($f) }
        }
    } else { $loose.AddRange($Plan.Files) }

    $items = New-Object System.Collections.Generic.List[string]
    $items.AddRange($Plan.Collapse)
    $items.AddRange($loose)
    if ($items.Count -eq 0) { return $res }

    if ($Recycle) {
        # The Recycle Bin promise. A drive without a bin, or an item bigger than
        # the bin, would be deleted permanently by the shell without a word.
        $policy = Get-RecycleBinPolicy $(if ($Plan.Root) { $Plan.Root } else { $items[0] })
        if (-not $policy.Enabled) {
            $res.NoBin = $policy.Why
            Add-BinRefusal $Plan.Root $policy.Why
            return $res
        }
        if ($Plan.Bytes -gt $policy.MaxBytes) {
            # Something in here might not fit. Any collapsed folder too big for the
            # bin is broken into its files, and any single file too big is refused.
            $fits = New-Object System.Collections.Generic.List[string]
            foreach ($d in $Plan.Collapse) {
                if ((Get-TreeBytes $d) -le $policy.MaxBytes) { [void]$fits.Add($d); continue }
                foreach ($f in [IO.Directory]::EnumerateFiles((ConvertTo-ExtendedPath $d), '*', 'AllDirectories')) {
                    [void]$loose.Add(($f -replace '^\\\\\?\\', ''))
                }
            }
            $items = New-Object System.Collections.Generic.List[string]
            $items.AddRange($fits)
            foreach ($f in $loose) {
                $len = [int64]0
                try { $len = ([IO.FileInfo]::new((ConvertTo-ExtendedPath $f))).Length } catch { }
                $why = Test-RecycleRefusal $len $policy
                if ($why) { $res.TooBig++; Add-BinRefusal $f $why } else { [void]$items.Add($f) }
            }
        }
        $ok = New-Object System.Collections.Generic.List[string]
        foreach ($f in $items) {
            if ($f.Length -gt $script:MaxShellPath) { $res.LongPath++ } else { [void]$ok.Add($f) }
        }
        $chunk = 500
        for ($i = 0; $i -lt $ok.Count; $i += $chunk) {
            $slice = $ok.GetRange($i, [math]::Min($chunk, $ok.Count - $i)).ToArray()
            if ([Burrow.Recycler]::Recycle($slice) -eq 0) { Add-RunItem $slice; continue }
            # The chunk refused as a whole. Retry singly so one bad item costs one
            # item, and so the log can name it rather than shrugging.
            foreach ($one in $slice) {
                if ([Burrow.Recycler]::Recycle(@($one)) -eq 0) { Add-RunItem @($one); continue }
                try { [IO.File]::SetAttributes((ConvertTo-ExtendedPath $one), [IO.FileAttributes]::Normal) } catch { }
                if ([Burrow.Recycler]::Recycle(@($one)) -eq 0) { Add-RunItem @($one); continue }
                $res.Locked++
                if ($res.Failed.Count -lt 20) { [void]$res.Failed.Add($one) }
            }
        }
    } else {
        foreach ($d in $Plan.Collapse) {
            $x = ConvertTo-ExtendedPath $d
            try { [IO.Directory]::Delete($x, $true); Add-RunItem @($d) }
            catch { $res.Locked++; if ($res.Failed.Count -lt 20) { [void]$res.Failed.Add($d) } }
        }
        foreach ($f in $loose) {
            $x = ConvertTo-ExtendedPath $f
            try { [IO.File]::Delete($x); Add-RunItem @($f) }
            catch {
                try { [IO.File]::SetAttributes($x, [IO.FileAttributes]::Normal); [IO.File]::Delete($x); Add-RunItem @($f) }
                catch {
                    $res.Locked++
                    if ($res.Failed.Count -lt 20) { [void]$res.Failed.Add($f) }
                }
            }
        }
    }

    # Sweep up directories that are now empty. Anything still holding a kept-fresh
    # or locked file keeps its folder; the target root is never in $Plan.Dirs.
    foreach ($d in $Plan.Dirs) {
        $x = ConvertTo-ExtendedPath $d
        try {
            if (-not [IO.Directory]::Exists($x)) { continue }
            $en = [IO.Directory]::EnumerateFileSystemEntries($x).GetEnumerator()
            $empty = -not $en.MoveNext()
            $en.Dispose()
            if ($empty) { [IO.Directory]::Delete($x) }
        } catch { }
    }
    $res
}

<#
    Plan + execute for one path, with the numbers the caller needs to report
    truthfully. Never throws on a locked file: that is a result, not an error.
#>
function Clear-TreeContents {
    param([string]$Path, [bool]$Fresh, [datetime]$Cutoff, [bool]$Recycle)

    $plan = Get-DeletePlan -Root $Path -Fresh $Fresh -Cutoff $Cutoff
    if ($plan.Files.Count -eq 0 -and $plan.KeptFresh -eq 0) {
        return [pscustomobject]@{ Attempted=0; Bytes=0; KeptFresh=0; KeptBytes=0
                                  Locked=0; LongPath=0; TooBig=0; NoBin=$null; Folders=0; Failed=@() }
    }
    $r = Invoke-DeletePlan -Plan $plan -Recycle $Recycle
    [pscustomobject]@{
        Attempted = $plan.Files.Count
        Bytes     = $plan.Bytes
        KeptFresh = $plan.KeptFresh
        KeptBytes = $plan.KeptBytes
        Locked    = $r.Locked
        LongPath  = $r.LongPath
        TooBig    = $r.TooBig
        NoBin     = $r.NoBin
        Folders   = $plan.Collapse.Count
        Failed    = $r.Failed
    }
}

# ================================================= RECYCLE BIN REFUSALS =====
# Everything the bin could not take during the current action, so the action
# can say exactly what stayed behind and why instead of a bare count.
$script:BinRefusals = New-Object System.Collections.Generic.List[object]
function Add-BinRefusal {
    param([string]$Path, [string]$Why)
    $script:BinRefusals.Add([pscustomobject]@{ Path = $Path; Why = $Why })
    Write-BurrowLog "    NOT RECYCLED $Path - $Why" 'WARN'
}
function Reset-BinRefusal { $script:BinRefusals.Clear() }

# The run journal lives in Burrow.Journal.ps1; without it (the tests load this
# file alone) recording what was removed is simply skipped.
if (-not (Get-Command Add-RunItem -ErrorAction SilentlyContinue)) {
    function Add-RunItem { param([string[]]$Paths) }
}

<#
    Removes whole named paths: a purged node_modules, a ticked big file, a
    leftover folder. Returns $true when the Recycle Bin handled it.

    The old version passed the entire batch to SHFileOperation in one call and
    counted a non-zero result as "some items kept" - but a non-zero result usually
    means NOTHING was deleted, and it never said which item caused it. Chunked,
    with a single-item retry, so one bad path costs one path and the log can name it.
#>
function Remove-Batch {
    param([string[]]$Paths, [bool]$UseRecycle, [ref]$Locked, [hashtable]$Sizes)
    if (-not $Paths -or $Paths.Count -eq 0) { return $true }
    if ($UseRecycle) {
        $ok = New-Object System.Collections.Generic.List[string]
        foreach ($p in $Paths) {
            if ($p.Length -gt $script:MaxShellPath) {
                $Locked.Value++; Add-BinRefusal $p 'path too long for the Recycle Bin'; continue
            }
            # Never let the shell decide an item is "too big to recycle": with the
            # no-confirmation flag it deletes it permanently instead.
            $bytes = if ($Sizes -and $Sizes.ContainsKey($p)) { [int64]$Sizes[$p] } else { Get-TreeBytes $p }
            $why = Test-RecycleRefusal $bytes (Get-RecycleBinPolicy $p)
            if ($why) { $Locked.Value++; Add-BinRefusal $p $why; continue }
            [void]$ok.Add($p)
        }
        $chunk = 500
        for ($i = 0; $i -lt $ok.Count; $i += $chunk) {
            $slice = $ok.GetRange($i, [math]::Min($chunk, $ok.Count - $i)).ToArray()
            if ([Burrow.Recycler]::Recycle($slice) -eq 0) { Add-RunItem $slice; continue }
            foreach ($one in $slice) {
                if ([Burrow.Recycler]::Recycle(@($one)) -eq 0) { Add-RunItem @($one); continue }
                try { [IO.File]::SetAttributes((ConvertTo-ExtendedPath $one), [IO.FileAttributes]::Normal) } catch { }
                if ([Burrow.Recycler]::Recycle(@($one)) -eq 0) { Add-RunItem @($one); continue }
                # It must NOT fall through to a permanent delete - the user asked
                # for undoable, so anything the bin refuses simply stays.
                $Locked.Value++
                Write-BurrowLog "    recycle refused $one - left in place" 'WARN'
            }
        }
        return $true
    }
    foreach ($p in $Paths) {
        try {
            $x = ConvertTo-ExtendedPath $p
            if ([IO.Directory]::Exists($x)) { [IO.Directory]::Delete($x, $true) }
            else { [IO.File]::Delete($x) }
            Add-RunItem @($p)
        }
        catch { $Locked.Value++; Write-BurrowLog "    LOCKED $(Split-Path $p -Leaf) - $($_.Exception.Message)" 'WARN' }
    }
    $false
}

<#
    Removes one item of an 'Items' target - an obsolete extension folder, an old
    browser build - as a whole, while still honouring the 24h guard.

    If nothing inside it is fresh or unreadable, the item goes as a single unit
    (one Recycle Bin entry, one shell call). Otherwise only its eligible contents
    are cleared and the item itself stays, exactly as a Contents target would.
#>
function Remove-TargetItem {
    param([string]$Path, [bool]$Fresh, [datetime]$Cutoff, [bool]$Recycle)

    $res = [pscustomobject]@{ Locked = 0; LongPath = 0; TooBig = 0; KeptFresh = 0; Whole = $false; Failed = @() }
    if (-not (Test-Path -LiteralPath $Path)) { return $res }

    if (-not [IO.Directory]::Exists($Path)) {
        $locked = 0
        [void](Remove-Batch @($Path) $Recycle ([ref]$locked))
        $res.Locked = $locked; $res.Whole = ($locked -eq 0)
        return $res
    }

    $plan = Get-DeletePlan -Root $Path -Fresh $Fresh -Cutoff $Cutoff
    if ($plan.KeptFresh -eq 0 -and $plan.Unreadable -eq 0) {
        if ($Recycle -and $Path.Length -gt $script:MaxShellPath) { $res.LongPath = 1; return $res }
        if ($Recycle -and (Test-RecycleRefusal $plan.Bytes (Get-RecycleBinPolicy $Path))) {
            # Too big to go as one unit: fall through and go file by file, so
            # whatever does fit is still recycled and nothing goes permanently.
            $r = Invoke-DeletePlan -Plan $plan -Recycle $Recycle
            $res.Locked = $r.Locked; $res.LongPath = $r.LongPath; $res.TooBig = $r.TooBig; $res.Failed = $r.Failed
            return $res
        }
        $locked = 0
        [void](Remove-Batch @($Path) $Recycle ([ref]$locked) @{ $Path = $plan.Bytes })
        $res.Locked = $locked; $res.Whole = ($locked -eq 0)
        return $res
    }

    $r = Invoke-DeletePlan -Plan $plan -Recycle $Recycle
    $res.Locked = $r.Locked; $res.LongPath = $r.LongPath; $res.TooBig = $r.TooBig; $res.KeptFresh = $plan.KeptFresh; $res.Failed = $r.Failed
    $res
}
