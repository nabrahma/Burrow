<#
    Destructive actions for Burrow. Every one of them:
      - re-checks the whitelist and the path guard at delete time, not just at scan
      - honours Recycle Bin mode, and never silently falls back to permanent delete
      - confirms with a list of exactly what will go
      - logs each item with its size and whatever was left behind
#>

function Get-DeleteMode {
    @{ Recycle = [bool]$ChkRecycle.IsChecked
       Fresh   = [bool]$ChkFresh.IsChecked
       Cutoff  = (Get-Date).AddHours(-24) }
}

function Confirm-Delete {
    param([string]$Title, [array]$Names, [long]$Bytes, [bool]$UseRecycle, [string]$Extra = '')
    $list = ($Names | Select-Object -First 15) -join "`n"
    if ($Names.Count -gt 15) { $list += "`n  ... and $($Names.Count - 15) more" }
    $how = if ($UseRecycle) {
        "They go to the RECYCLE BIN, so you can put them back.`nDisk space is only freed once you empty the bin.`nWindows may still permanently drop items larger than your bin quota."
    } else { 'PERMANENT DELETE - this cannot be undone.' }
    [System.Windows.MessageBox]::Show(
        ("{0}`n`nTotal: {1} across {2} item(s).`n`n{3}`n`n{4}{5}" -f $Title, (Format-Size $Bytes), $Names.Count, $list, $how, $Extra),
        'Confirm', 'YesNo', 'Warning')
}

# Names of the processes in Names that are running right now.
function Get-RunningProcess {
    param([string[]]$Names)
    @($Names | Where-Object { $_ -and (Get-Process -Name $_ -ErrorAction SilentlyContinue) })
}

# ================================================================= CLEAN ======
function Invoke-Clean {
    $sel = @($Rows | Where-Object Selected)
    if (-not $sel) { $Status.Text = 'Nothing ticked.'; return }

    $blocked = @($sel | Where-Object { $script:Targets[$_.Index].Kind -eq 'Info' })
    if ($blocked) {
        $bt = $script:Targets[$blocked[0].Index]
        [System.Windows.MessageBox]::Show(
            ("{0} cannot be cleaned from here.`n`n{1}" -f $bt.Name, $bt.Impact),
            'Not cleanable', 'OK', 'Warning') | Out-Null
        return
    }

    $m = Get-DeleteMode
    $sum = ($sel | Measure-Object Bytes -Sum).Sum
    $extra = if ($m.Fresh) { "`nAnything changed in the last 24h is skipped (protects in-progress installs)." }
             else { "`nWARNING: the 24h protection is OFF - an in-progress install could be broken." }
    $busy = @($sel | ForEach-Object { $t = $script:Targets[$_.Index]; if ($t.Closed -and (Get-RunningProcess $t.Closed)) { $t.Name } })
    if ($busy) { $extra += "`n`nWill be SKIPPED because the app is open: $($busy -join ', ')" }
    if ((Confirm-Delete 'Clean these caches?' ($sel | ForEach-Object { "  - $($_.Name)  ($($_.SizeText))" }) $sum $m.Recycle $extra) -ne 'Yes') {
        $Status.Text = 'Cancelled.'; return
    }

    $sysDrive  = $env:SystemDrive.TrimEnd(':')
    $freeStart = (Get-PSDrive $sysDrive).Free
    Write-BurrowLog ('=' * 70); Write-BurrowLog "CLEAN starting - $($sel.Count) item(s), recycle=$($m.Recycle) fresh=$($m.Fresh)"
    $BtnClean.IsEnabled = $false; $BtnScan.IsEnabled = $false
    # Measured per target, not inferred from disk free space. Free space moves for
    # reasons that have nothing to do with us, and in Recycle Bin mode it barely
    # moves at all - reporting it as "cleaned" is how a cleaner ends up lying.
    $done = 0; $skippedFresh = 0; $rows = @()
    $removedBytes = 0; $failed = @(); $partial = @()

    foreach ($row in $sel) {
        $t = $script:Targets[$row.Index]; $done++
        $Status.Text = "Cleaning $done of $($sel.Count): $($t.Name)"
        $Window.Dispatcher.Invoke([action]{}, 'Render')

        $running = if ($t.Closed) { Get-RunningProcess $t.Closed } else { @() }
        if ($running) {
            Write-BurrowLog "  $($t.Name) - SKIPPED, still running: $($running -join ', ')" 'WARN'
            $failed += [pscustomobject]@{ Name = $t.Name; Size = $row.Bytes; Why = "close $($running -join ' / ') first" }
            continue
        }

        $paths  = @(Resolve-TargetPaths $t | Where-Object { -not (Test-Whitelisted $_) })
        $before = [int64]($paths | ForEach-Object { Get-TreeBytes $_ } | Measure-Object -Sum).Sum
        $locked = 0; $longPath = 0; $freshMark = $skippedFresh
        Write-BurrowLog "  $($t.Name) - $(Format-Size $before)"

        switch ($t.Kind) {
            'RecycleBin' {
                try { Clear-RecycleBin -Force -ErrorAction Stop; Write-BurrowLog '    emptied' }
                catch { $locked++; Write-BurrowLog "    failed: $($_.Exception.Message)" 'WARN' }
            }
            'Command' {
                try { & $t.Cmd 2>&1 | Out-Null; Write-BurrowLog '    tool ran' }
                catch { $locked++; Write-BurrowLog "    tool failed: $($_.Exception.Message)" 'WARN' }
                $global:LASTEXITCODE = 0
                # A vendor tool only cleans what it considers its cache. `npm cache
                # clean` empties _cacache and walks straight past _npx, which can
                # be most of the folder. Sweep is the explicit list of directories
                # the tool is known to leave behind, so the target is really emptied.
                foreach ($sp in @($t.Sweep)) {
                    if ([string]::IsNullOrWhiteSpace($sp) -or -not (Test-Path -LiteralPath $sp)) { continue }
                    try { Assert-SafePath $sp | Out-Null }
                    catch { Write-BurrowLog "    REFUSED $sp - $_" 'ERROR'; continue }
                    $r = Clear-TreeContents -Path $sp -Fresh $m.Fresh -Cutoff $m.Cutoff -Recycle $m.Recycle
                    $locked += $r.Locked; $longPath += $r.LongPath; $skippedFresh += $r.KeptFresh
                    Write-BurrowLog "    swept $(Split-Path $sp -Leaf): $($r.Attempted) file(s)"
                }
            }
            'DriverStore' {
                # pnputil owns the DriverStore. Deleting the folder directly corrupts
                # Windows' driver database, so removal always goes through pnputil,
                # one package at a time, and never with /force.
                if (-not $IsAdmin) {
                    Write-BurrowLog '    needs Administrator - skipped' 'WARN'
                    $locked++
                } else {
                    foreach ($d in (Get-SupersededDrivers)) {
                        Write-BurrowLog ("    pnputil /delete-driver {0}  ({1}  {2} v{3})" -f
                            $d.Published, $(Format-Size $d.Bytes), $d.Original, $d.Version)
                        $r = & pnputil.exe /delete-driver $d.Published /uninstall 2>&1 | Out-String
                        $global:LASTEXITCODE = 0
                        if ($r -match 'success') { Write-BurrowLog '      removed' }
                        else { $locked++; Write-BurrowLog ("      kept: {0}" -f ($r -replace '\s+',' ').Trim()) 'WARN' }
                    }
                }
            }
            'Items' {
                # Whole items: an obsolete extension, an old browser build. Each is
                # its own unit, so each one is guarded and removed on its own.
                foreach ($p in $paths) {
                    try { Assert-SafePath $p | Out-Null }
                    catch { Write-BurrowLog "    REFUSED $p - $_" 'ERROR'; continue }
                    $r = Remove-TargetItem -Path $p -Fresh $m.Fresh -Cutoff $m.Cutoff -Recycle $m.Recycle
                    $locked += $r.Locked; $longPath += $r.LongPath; $skippedFresh += $r.KeptFresh
                    Write-BurrowLog ("    {0}  {1}" -f $(if ($r.Whole) { 'removed' } else { "partly ($($r.KeptFresh) fresh kept)" }), $p)
                }
            }
            default {
                foreach ($p in $paths) {
                    if (-not (Test-Path -LiteralPath $p)) { continue }
                    try { Assert-SafePath $p | Out-Null }
                    catch { Write-BurrowLog "    REFUSED $p - $_" 'ERROR'; continue }
                    # Per FILE, recursively. The old version tested the top-level
                    # children, so one recently-touched folder protected the whole
                    # cache under it and the target reported clean while nothing moved.
                    $r = Clear-TreeContents -Path $p -Fresh $m.Fresh -Cutoff $m.Cutoff -Recycle $m.Recycle
                    $locked += $r.Locked; $longPath += $r.LongPath; $skippedFresh += $r.KeptFresh
                    Write-BurrowLog ("    {0} file(s) targeted ({1} folder(s) taken whole), {2} kept fresh ({3}), {4} locked, {5} too-long path" -f
                        $r.Attempted, $r.Folders, $r.KeptFresh, (Format-Size $r.KeptBytes), $r.Locked, $r.LongPath)
                    foreach ($bad in ($r.Failed | Select-Object -First 5)) { Write-BurrowLog "      LOCKED $bad" 'WARN' }
                }
            }
        }
        # VERIFY: re-measure the same paths. This is the only number reported, and
        # a target that did not actually shrink is called out rather than counted.
        $after = [int64]($paths | ForEach-Object { Get-TreeBytes $_ } | Measure-Object -Sum).Sum
        $gone  = $before - $after
        $removedBytes += [math]::Max(0, $gone)

        $tFresh = $skippedFresh - $freshMark
        if ($before -gt 1MB -and $gone -le 0) {
            # Name the actual reason. "nothing removable" was being printed over
            # three different causes, which is how a target that never had a
            # chance looked identical to one that was genuinely already empty.
            $why = if ($t.Admin -and -not $IsAdmin) { 'needs Administrator' }
                   elseif ($tFresh -gt 0 -and $locked -eq 0 -and $longPath -eq 0) {
                       "all $tFresh file(s) changed in the last 24h - untick 'Protect changed <24h' to take them" }
                   elseif ($longPath -gt 0) { "$longPath file(s) have paths too long for the Recycle Bin - untick Recycle Bin to remove them" }
                   elseif ($locked) { "$locked file(s) in use - close the app that owns them" }
                   else { 'nothing removable' }
            $failed += [pscustomobject]@{ Name = $t.Name; Size = $before; Why = $why }
            Write-BurrowLog "    VERIFY: nothing removed ($(Format-Size $before) still there) - $why" 'WARN'
        } else {
            Write-BurrowLog "    VERIFY: removed $(Format-Size $gone), $(Format-Size $after) remains, $locked locked, $tFresh kept fresh"
            if ($tFresh -gt 0 -or $longPath -gt 0 -or $locked -gt 0) {
                $partial += [pscustomobject]@{ Name = $t.Name; Left = $after
                    Why = $(if ($tFresh)   { "$tFresh file(s) newer than 24h" }
                            elseif ($longPath) { "$longPath path(s) too long for the Recycle Bin" }
                            else { "$locked file(s) in use" }) }
            }
        }
        # The grid must agree with what just happened, immediately - not only
        # after the rescan finishes.
        $row.Bytes = $after; $row.SizeText = Format-Size $after
        if ($after -le 0) { $row.Selected = $false }

        $rows += [pscustomobject]@{ RunAt=(Get-Date -Format 's'); Tab='clean'; Target=$t.Name
            BeforeGB=[math]::Round($before/1GB,3); AfterGB=[math]::Round($after/1GB,3)
            FreedGB=[math]::Round($gone/1GB,3); Locked=$locked }
    }

    $freeEnd   = (Get-PSDrive $sysDrive).Free
    $freeDelta = $freeEnd - $freeStart
    Write-BurrowLog "TOTAL removed from targets: $(Format-Size $removedBytes)"
    Write-BurrowLog "Disk free change: $(Format-Size $freeDelta)  (recycle=$($m.Recycle))"
    Write-BurrowLog "Targets that did not shrink: $($failed.Count); fresh-guard kept $skippedFresh"
    if ($rows) { $rows | Export-Csv -Path $script:CsvFile -NoTypeInformation -Append -Encoding UTF8 }

    # Say what actually happened, and keep "removed from disk" separate from
    # "free space went up" - in Recycle Bin mode those are very different numbers.
    $msg = New-Object System.Text.StringBuilder
    if ($m.Recycle) {
        [void]$msg.AppendLine("Moved $(Format-Size $removedBytes) to the Recycle Bin.")
        [void]$msg.AppendLine()
        [void]$msg.AppendLine('Your free space has NOT gone up yet - recycled files still')
        [void]$msg.AppendLine('occupy the disk until the bin is emptied.')
    } else {
        [void]$msg.AppendLine("Deleted $(Format-Size $removedBytes) permanently.")
        [void]$msg.AppendLine()
        [void]$msg.AppendLine("$($sysDrive): free space went from $(Format-Size $freeStart) to $(Format-Size $freeEnd).")
        if ([math]::Abs($freeDelta - $removedBytes) -gt 200MB) {
            [void]$msg.AppendLine('(These differ because other programs were writing to the disk at the same time.)')
        }
    }
    if ($failed.Count) {
        [void]$msg.AppendLine()
        [void]$msg.AppendLine("$($failed.Count) item(s) could NOT be cleaned:")
        foreach ($f in ($failed | Select-Object -First 6)) {
            [void]$msg.AppendLine("  - $($f.Name)  ($(Format-Size $f.Size)) - $($f.Why)")
        }
    }
    if ($partial.Count) {
        [void]$msg.AppendLine()
        [void]$msg.AppendLine("$($partial.Count) item(s) cleaned only partly:")
        foreach ($f in ($partial | Select-Object -First 6)) {
            [void]$msg.AppendLine("  - $($f.Name)  ($(Format-Size $f.Left) left) - $($f.Why)")
        }
    }
    if ($skippedFresh) {
        [void]$msg.AppendLine()
        [void]$msg.AppendLine("$skippedFresh file(s) kept because they changed in the last 24h.")
    }

    if ($m.Recycle -and $removedBytes -gt 0) {
        [void]$msg.AppendLine()
        [void]$msg.AppendLine('Empty the Recycle Bin now to actually reclaim the space?')
        $ans = [System.Windows.MessageBox]::Show($msg.ToString(), 'Done', 'YesNo', 'Information')
        if ($ans -eq 'Yes') {
            $b4 = (Get-PSDrive $sysDrive).Free
            # Clear-RecycleBin with no drive walks every volume and throws on the
            # first one without a bin, abandoning the rest - then the old code
            # printed "emptied" anyway. Per-drive, and only claim what succeeded.
            $okDrives = @(); $badDrives = @()
            foreach ($dl in (Get-PSDrive -PSProvider FileSystem |
                             Where-Object { $null -ne $_.Free -and $_.Name.Length -eq 1 })) {
                try { Clear-RecycleBin -DriveLetter $dl.Name -Force -ErrorAction Stop; $okDrives += $dl.Name }
                catch { $badDrives += $dl.Name }
            }
            $af = (Get-PSDrive $sysDrive).Free
            $gain = $af - $b4
            Write-BurrowLog ("Recycle Bin: emptied on {0}; nothing to empty on {1}; {2}: free {3}" -f
                (($okDrives -join ',') -replace '^$','none'), (($badDrives -join ',') -replace '^$','none'), $sysDrive,
                $(if ($gain -ge 0) { "+$(Format-Size $gain)" } else { "-$(Format-Size ([math]::Abs($gain)))" }))
            $Status.Text = if ($okDrives) { "Bin emptied. $($sysDrive): free is now $(Format-Size $af) (+$(Format-Size $gain))." }
                           else { "Recycle Bin was already empty. $($sysDrive): free is $(Format-Size $af)." }
        }
    } else {
        [void]$msg.AppendLine()
        [void]$msg.AppendLine("Log: $script:LogFile")
        [System.Windows.MessageBox]::Show($msg.ToString(), 'Done', 'OK', 'Information') | Out-Null
    }
    Start-Scan
}

# ================================================================= PURGE ======
function Invoke-Purge {
    $sel = @($PRows | Where-Object Selected)
    if (-not $sel) { $Status.Text = 'Nothing ticked.'; return }

    $m = Get-DeleteMode
    $sum = ($sel | Measure-Object Bytes -Sum).Sum
    $fresh = @($sel | Where-Object { $_.Days -lt 7 })
    $extra = if ($fresh) { "`n$($fresh.Count) of these were touched in the last 7 days - those projects look active." } else { '' }
    if ((Confirm-Delete 'Purge these build artifacts?' ($sel | ForEach-Object { "  - $($_.Kind): $($_.Project)  ($($_.SizeText))" }) $sum $m.Recycle $extra) -ne 'Yes') {
        $Status.Text = 'Cancelled.'; return
    }

    Write-BurrowLog ('=' * 70); Write-BurrowLog "PURGE starting - $($sel.Count) folder(s), recycle=$($m.Recycle)"
    $BtnPurge.IsEnabled = $false; $BtnPScan.IsEnabled = $false
    $done = 0; $freed = 0; $rows = @()
    foreach ($row in $sel) {
        $done++
        $Status.Text = "Purging $done of $($sel.Count): $($row.Project)"
        $Window.Dispatcher.Invoke([action]{}, 'Render')
        if (-not (Test-Path -LiteralPath $row.Path)) { continue }
        try { Assert-SafePath $row.Path | Out-Null }
        catch { Write-BurrowLog "  REFUSED $($row.Path) - $_" 'ERROR'; continue }
        $before = Get-TreeBytes $row.Path
        $locked = 0
        Remove-Batch @($row.Path) $m.Recycle ([ref]$locked) | Out-Null
        $after = Get-TreeBytes $row.Path
        $freed += ($before - $after)
        Write-BurrowLog "  $($row.Kind)  $($row.Path)  freed $(Format-Size ($before-$after))"
        $rows += [pscustomobject]@{ RunAt=(Get-Date -Format 's'); Tab='purge'; Target=$row.Path
            BeforeGB=[math]::Round($before/1GB,3); AfterGB=[math]::Round($after/1GB,3)
            FreedGB=[math]::Round(($before-$after)/1GB,3); Locked=$locked }
    }
    if ($rows) { $rows | Export-Csv -Path $script:CsvFile -NoTypeInformation -Append -Encoding UTF8 }
    Write-BurrowLog "PURGE freed $(Format-Size $freed)"
    $where = if ($m.Recycle) { ' (in the Recycle Bin until you empty it)' } else { '' }
    [System.Windows.MessageBox]::Show(("Purged {0} from {1} folder(s){2}." -f (Format-Size $freed), $sel.Count, $where), 'Done', 'OK', 'Information') | Out-Null
    $BtnPurge.IsEnabled = $true; $BtnPScan.IsEnabled = $true
    Start-PurgeScan
}

# ============================================================= BIG FILES ======
function Invoke-DeleteFiles {
    $sel = @($FRows | Where-Object Selected)
    if (-not $sel) { $Status.Text = 'Nothing ticked.'; return }
    $m = Get-DeleteMode
    $sum = ($sel | Measure-Object Bytes -Sum).Sum
    $extra = "`nBurrow has no idea what these files are. Make sure you do."
    if ((Confirm-Delete 'Delete these files?' ($sel | ForEach-Object { "  - $($_.Name)  ($($_.SizeText))" }) $sum $m.Recycle $extra) -ne 'Yes') {
        $Status.Text = 'Cancelled.'; return
    }
    Write-BurrowLog ('=' * 70); Write-BurrowLog "FILE delete - $($sel.Count) file(s), recycle=$($m.Recycle)"
    $batch = New-Object System.Collections.Generic.List[string]
    foreach ($r in $sel) {
        try { Assert-SafePath $r.Path | Out-Null }
        catch { Write-BurrowLog "  REFUSED $($r.Path) - $_" 'WARN'; continue }
        if (Test-Path -LiteralPath $r.Path) { $batch.Add($r.Path); Write-BurrowLog "  $($r.SizeText)  $($r.Path)" }
    }
    $locked = 0
    Remove-Batch $batch.ToArray() $m.Recycle ([ref]$locked) | Out-Null
    $gone = @($batch | Where-Object { -not (Test-Path -LiteralPath $_) })
    Write-BurrowLog "FILE delete: $($gone.Count) of $($batch.Count) removed"
    [System.Windows.MessageBox]::Show(("Removed {0} of {1} file(s)." -f $gone.Count, $batch.Count), 'Done', 'OK', 'Information') | Out-Null
    Start-FileScan
}

# =============================================================== EXPLORE ======
<#
    Explore can delete anything the user points at, so it refuses more than any
    other tab: on top of the path guard and the whitelist, nothing Windows or an
    installed program owns, and nothing Burrow has explicitly decided not to
    delete (a WSL disk, the Installer cache) - nor any folder that contains one.
#>
function Get-ExploreRefusal {
    param([string]$Path)
    if (Test-SystemOwnedPath $Path) { return 'Windows or an installed program owns it - use the Apps tab' }
    try { Assert-SafePath $Path | Out-Null } catch { return "$_" }
    $known = Find-KnownLocation $Path (Get-KnownIndex)
    if ($known) {
        $hard = @($known.Entries | Where-Object { $_.Risk -in 'manual', 'blocked' })
        if ($hard) {
            $how = if ($known.Contains) { 'it contains' } else { 'it is' }
            return "$how $($hard[0].Name), which Burrow will not delete - hover the row for how to reclaim it"
        }
    }
    $null
}

function Invoke-ExploreDelete {
    $sel = @($ERows | Where-Object Selected)
    if (-not $sel) { $Status.Text = 'Nothing ticked.'; return }

    $ok = @(); $refused = @()
    foreach ($r in $sel) {
        $why = Get-ExploreRefusal $r.Path
        if ($why) { $refused += "  - $($r.Name)  ($why)" } else { $ok += $r }
    }
    if (-not $ok) {
        [System.Windows.MessageBox]::Show("None of these can be deleted from Explore:`n`n$($refused -join "`n")",
            'Protected', 'OK', 'Warning') | Out-Null
        return
    }

    $m = Get-DeleteMode
    $sum = ($ok | Measure-Object Bytes -Sum).Sum
    $extra = "`nBurrow does not know what most folders are. Hover a row to see what it does know."
    $cleanable = @($ok | Where-Object { $_.Known -and $_.Known -notlike 'has:*' })
    if ($cleanable) { $extra += "`n`nThe Clean tab already handles $($cleanable.Count) of these more carefully (per-file 24h guard)." }
    if ($refused) { $extra += "`n`nWILL NOT be deleted:`n$($refused -join "`n")" }
    if ((Confirm-Delete 'Delete these from disk?' ($ok | ForEach-Object { "  - $($_.Name)  ($($_.SizeText))" }) $sum $m.Recycle $extra) -ne 'Yes') {
        $Status.Text = 'Cancelled.'; return
    }

    Write-BurrowLog ('=' * 70); Write-BurrowLog "EXPLORE delete - $($ok.Count) item(s) in $script:ExplorePathNow, recycle=$($m.Recycle)"
    $BtnEDel.IsEnabled = $false
    $rows = @(); $freed = 0
    foreach ($r in $ok) {
        $Status.Text = "Deleting $($r.Name)..."
        $Window.Dispatcher.Invoke([action]{}, 'Render')
        $before = Get-TreeBytes $r.Path
        $locked = 0
        Remove-Batch @($r.Path) $m.Recycle ([ref]$locked) | Out-Null
        $after = Get-TreeBytes $r.Path
        $freed += ($before - $after)
        Write-BurrowLog "  $(Format-Size ($before - $after)) of $(Format-Size $before)  $($r.Path)"
        $rows += [pscustomobject]@{ RunAt=(Get-Date -Format 's'); Tab='explore'; Target=$r.Path
            BeforeGB=[math]::Round($before/1GB,3); AfterGB=[math]::Round($after/1GB,3)
            FreedGB=[math]::Round(($before-$after)/1GB,3); Locked=$locked }
    }
    if ($rows) { $rows | Export-Csv -Path $script:CsvFile -NoTypeInformation -Append -Encoding UTF8 }
    Write-BurrowLog "EXPLORE removed $(Format-Size $freed)"
    $where = if ($m.Recycle) { ' (in the Recycle Bin until you empty it)' } else { '' }
    [System.Windows.MessageBox]::Show(("Removed {0}{1}." -f (Format-Size $freed), $where), 'Done', 'OK', 'Information') | Out-Null
    $BtnEDel.IsEnabled = $true
    # Every cached size above this folder is now wrong.
    $script:ExploreCache.Clear()
    Open-ExploreFolder $script:ExplorePathNow -Force
}

# ================================================================== APPS ======
function Invoke-Uninstall {
    $sel = @($ARows | Where-Object Selected)
    if (-not $sel) { $Status.Text = 'Nothing ticked.'; return }
    $noUn = @($sel | Where-Object { -not $_.Uninstall })
    if ($noUn) {
        [System.Windows.MessageBox]::Show(
            ("{0} has no registered uninstaller, so Burrow cannot remove it safely.`n`nUntick it and try again." -f $noUn[0].Name),
            'No uninstaller', 'OK', 'Warning') | Out-Null
        return
    }
    $answer = [System.Windows.MessageBox]::Show(
        ("Uninstall {0} application(s)?`n`n{1}`n`nEach vendor uninstaller runs in turn. Some will show their own window and ask questions - answer them as they appear.`n`nThis is NOT undoable by the Recycle Bin." -f
            $sel.Count, (($sel | ForEach-Object { "  - $($_.Name)  ($($_.SizeText))" }) -join "`n")),
        'Confirm uninstall', 'YesNo', 'Warning')
    if ($answer -ne 'Yes') { $Status.Text = 'Cancelled.'; return }

    Write-BurrowLog ('=' * 70); Write-BurrowLog "UNINSTALL - $($sel.Count) app(s)"
    $script:LastUninstalled = @()
    foreach ($a in $sel) {
        $Status.Text = "Uninstalling $($a.Name)..."
        $Window.Dispatcher.Invoke([action]{}, 'Render')
        $cmd = Split-UninstallString $a.Uninstall
        Write-BurrowLog "  $($a.Name)  ($($a.SizeText))  ->  $($cmd.FilePath) $($cmd.Arguments)"
        try {
            $p = if ($cmd.Arguments) { Start-Process $cmd.FilePath -ArgumentList $cmd.Arguments -PassThru -Wait -ErrorAction Stop }
                 else                { Start-Process $cmd.FilePath -PassThru -Wait -ErrorAction Stop }
            Write-BurrowLog "    exit code $($p.ExitCode)"
            $script:LastUninstalled += $a.Name
        } catch { Write-BurrowLog "    FAILED: $($_.Exception.Message)" 'ERROR' }
    }
    $Status.Text = "Uninstalled $($script:LastUninstalled.Count). Click 'Find leftovers' to sweep what they left behind."
    Start-AppScan
}

function Find-Leftovers {
    $sel = @($ARows | Where-Object Selected)
    $names = if ($sel) { $sel | ForEach-Object { $_.Name } }
             elseif ($script:LastUninstalled) { $script:LastUninstalled }
             else { @() }
    if (-not $names) { $Status.Text = 'Tick an app first, or uninstall something and try again.'; return }

    $terms = Get-LeftoverTerms $names
    if (-not $terms) { $Status.Text = 'That name is too generic to search for safely.'; return }

    $Status.Text = "Searching for leftovers of: $($names -join ', ')..."
    $Window.Dispatcher.Invoke([action]{}, 'Render')
    Write-BurrowLog "LEFTOVERS search terms: $($terms -join ', ')"

    # Every OTHER installed app's folder is off limits, whatever its name.
    $keep = @($ARows | Where-Object { -not $_.Selected -and $_.Location } | ForEach-Object { $_.Location })
    $uniq = Find-LeftoverFolders -Terms $terms -KeepLocations $keep
    $ruq  = Find-LeftoverRegistryKeys -Terms $terms

    if (-not $uniq -and -not $ruq) {
        [System.Windows.MessageBox]::Show('No leftovers found. Clean uninstall.', 'Leftovers', 'OK', 'Information') | Out-Null
        $Status.Text = 'No leftovers found.'; return
    }

    $sizes = @{}
    foreach ($p in $uniq) { $sizes[$p] = Get-TreeBytes $p }
    $total = ($sizes.Values | Measure-Object -Sum).Sum
    $listing = ($uniq | Sort-Object { -$sizes[$_] } | Select-Object -First 20 |
                ForEach-Object { "  $(Format-Size $sizes[$_])  $_" }) -join "`n"
    $reg = if ($ruq) { "`n`nRegistry keys (not removed automatically):`n" + (($ruq | Select-Object -First 10) -join "`n") } else { '' }

    Write-BurrowLog "LEFTOVERS: $($uniq.Count) folders, $(Format-Size $total); $($ruq.Count) registry keys"
    foreach ($p in $uniq) { Write-BurrowLog "  $(Format-Size $sizes[$p])  $p" }
    foreach ($k in $ruq)  { Write-BurrowLog "  REG  $k" }
    if (-not $uniq) {
        [System.Windows.MessageBox]::Show("No leftover folders. Registry keys found (not removed):`n$($reg.Trim())", 'Leftovers', 'OK', 'Information') | Out-Null
        $Status.Text = 'Only registry keys found - listed in the log.'; return
    }

    $m = Get-DeleteMode
    $answer = [System.Windows.MessageBox]::Show(
        ("Found {0} leftover folder(s), {1}:`n`n{2}{3}`n`nDelete the folders now?`n{4}`n`nRead the list first - a shared folder like 'Common Files' should NOT be removed." -f
            $uniq.Count, (Format-Size $total), $listing, $reg,
            $(if ($m.Recycle) { 'They go to the Recycle Bin.' } else { 'PERMANENT.' })),
        'Leftovers found', 'YesNo', 'Warning')
    if ($answer -ne 'Yes') { $Status.Text = "$($uniq.Count) leftovers found - listed in the log, nothing deleted."; return }

    $batch = New-Object System.Collections.Generic.List[string]
    foreach ($p in $uniq) {
        try { Assert-SafePath $p | Out-Null; $batch.Add($p) }
        catch { Write-BurrowLog "  REFUSED $p - $_" 'ERROR' }
    }
    $locked = 0
    Remove-Batch $batch.ToArray() $m.Recycle ([ref]$locked) | Out-Null
    $gone = @($batch | Where-Object { -not (Test-Path -LiteralPath $_) })
    Write-BurrowLog "LEFTOVERS removed $($gone.Count) of $($batch.Count)"
    $Status.Text = "Removed $($gone.Count) leftover folder(s). Registry keys are listed in the log."
}
