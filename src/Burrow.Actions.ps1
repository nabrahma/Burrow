<#
    Destructive actions. Every one of them goes through the same steps, in order:

      1. GUARD     refuse critical locations (keys, wallets, password vaults,
                   mail, game saves, virtual disks, system folders), anything on
                   the whitelist, and - in Explore and Big files - anything
                   Windows or an installed program owns
      2. LOOK      look inside what is left for things that cannot be downloaded
                   again (keys, wallets, vaults, .env files, Git repositories) and
                   for cloud-synced folders; those are left out unless the user
                   types DELETE
      3. FIT       check the Recycle Bin can hold it - Windows would otherwise
                   delete it permanently without asking - and leave in place
                   whatever it cannot
      4. ASK       show exactly what will go; permanent mode needs DELETE typed
      5. DRY RUN   with Dry run on, stop here and report what would have happened
      6. RECORD    journal every item actually removed, so History can undo it

    The guard and the whitelist are re-checked here, at delete time, not trusted
    from the scan: a lot can change between the two.
#>

function Get-DeleteMode {
    @{ Recycle = [bool]$ChkRecycle.IsChecked
       Fresh   = [bool]$ChkFresh.IsChecked
       DryRun  = [bool]$ChkDry.IsChecked
       Cutoff  = (Get-Date).AddHours(-24) }
}

# Names of the processes in Names that are running right now.
function Get-RunningProcess {
    param([string[]]$Names)
    @($Names | Where-Object { $_ -and (Get-Process -Name $_ -ErrorAction SilentlyContinue) })
}

function Update-Ui { $Window.Dispatcher.Invoke([action]{}, 'Render') }

function Add-CsvRow {
    param([string]$Tab, [string]$Target, [int64]$Before, [int64]$After, [int]$Locked)
    [pscustomobject]@{ RunAt = (Get-Date -Format 's'); Tab = $Tab; Target = $Target
        BeforeGB = [math]::Round($Before / 1GB, 3); AfterGB = [math]::Round($After / 1GB, 3)
        FreedGB = [math]::Round(($Before - $After) / 1GB, 3); Locked = $Locked } |
        Export-Csv -Path $script:CsvFile -NoTypeInformation -Append -Encoding UTF8
}

function Format-ItemLine {
    param([int64]$Bytes, [string]$Name, [string]$Suffix = '')
    "{0,10}  {1}{2}" -f (Format-Size $Bytes), $Name, $Suffix
}

<#
    The one confirmation every delete passes through. Returns 'go' or 'cancel'.
    Cancel is the default, Enter included.
#>
function Confirm-Removal {
    param([string]$Kicker, [string]$Title, [string[]]$Lines, [int64]$Bytes, $Mode, [string[]]$Notes = @())
    $count = @($Lines).Count
    $what = "{0} across {1} item{2}" -f (Format-Size $Bytes), $count, $(if ($count -ne 1) { 's' } else { '' })
    $cancel = @{ Id = 'cancel'; Text = 'CANCEL'; Default = $true; Cancel = $true }
    if ($Mode.DryRun) {
        return Show-BurrowDialog -Kicker "$Kicker / dry run" -Title $Title -List $Lines -Notes $Notes `
            -Message "DRY RUN: Burrow takes every decision a real run would - same checks, same numbers - for $what, and deletes nothing." `
            -Buttons @($cancel, @{ Id = 'go'; Text = 'PREVIEW'; Kind = 'Blue' })
    }
    if ($Mode.Recycle) {
        return Show-BurrowDialog -Kicker $Kicker -Title $Title -List $Lines -Notes $Notes `
            -Message "$what will go to the Recycle Bin. History can put all of it back; the space is freed when the bin is emptied." `
            -Buttons @($cancel, @{ Id = 'go'; Text = 'MOVE TO RECYCLE BIN'; Kind = 'Primary' })
    }
    Show-BurrowDialog -Tone Danger -Kicker "$Kicker / permanent" -Title $Title -List $Lines -Notes $Notes -TypeWord 'DELETE' `
        -Message "$what will be DELETED PERMANENTLY. There is no undo - not from the Recycle Bin, not from History." `
        -Buttons @($cancel, @{ Id = 'go'; Text = 'DELETE PERMANENTLY'; Kind = 'Primary'; Typed = $true })
}

# ================================================================ GUARD ======
# Why Path must not be deleted from a tab, or $null.
function Get-PathRefusal {
    param([string]$Path, [switch]$SystemOwned)
    if (Test-Whitelisted $Path) { return 'on your whitelist' }
    if ($SystemOwned -and (Test-SystemOwnedPath $Path)) { return 'Windows or an installed program owns it - remove programs from the Apps tab' }
    try { Assert-SafePath $Path | Out-Null } catch { return ("$($_.Exception.Message)" -replace '^critical: ', 'protected: ') }
    if ($SystemOwned) {
        # Nothing Burrow has decided not to delete (a WSL disk, the Installer
        # cache), nor any folder that contains one.
        $known = Find-KnownLocation $Path (Get-KnownIndex)
        if ($known) {
            $hard = @($known.Entries | Where-Object { $_.Risk -in 'manual', 'blocked' })
            if ($hard) {
                $how = if ($known.Contains) { 'it contains' } else { 'it is' }
                return "$how $($hard[0].Name), which Burrow will not delete - hover the row for how to reclaim it"
            }
        }
    }
    $null
}

# Folders of downloaded dependencies: re-downloadable by definition, and full of
# test certificates that would look like keys.
$script:DependencyLeaf = @('node_modules', '.venv', 'venv', 'site-packages', '__pycache__', '.gradle', '.m2', '.nuget', '.cargo',
                           '.pnpm-store', 'bower_components', 'vendor')

<#
    What makes Path look irreplaceable: things inside it that cannot be
    downloaded again, or a cloud-synced location (a delete there is a delete on
    every device). Partial: too many files to look at them all.
#>
function Get-Irreplaceable {
    param([string]$Path, [switch]$SkipContent)
    $out = [pscustomobject]@{ Reasons = @(); Partial = $false; Scanned = 0 }
    $cloud = Test-CloudSyncPath $Path
    if ($cloud) { $out.Reasons += "inside $($cloud.Name): deleting it here deletes it in the cloud and on every synced device" }
    if ($SkipContent -or $script:DependencyLeaf -contains ([IO.Path]::GetFileName($Path.TrimEnd('\')).ToLower())) { return $out }
    $scan = Find-SensitiveContent -Path $Path -MaxEntries 30000 -MaxHits 4
    $out.Scanned = $scan.Scanned
    $root = $Path.TrimEnd('\')
    foreach ($h in $scan.Hits) {
        $rel = if ($h.Path.Length -gt $root.Length) { $h.Path.Substring($root.Length).TrimStart('\') } else { [IO.Path]::GetFileName($h.Path) }
        $out.Reasons += "$($h.Why): $rel"
    }
    if ($scan.Truncated -and -not $scan.Hits.Count) {
        $out.Partial = $true
        $out.Reasons += 'over 30,000 files - too many to look at them all, so Burrow cannot vouch for what is inside'
    }
    $out
}

<#
    Explore, Big files, Purge and Leftovers: removes whole paths. Items are rows
    (or objects) with Name, Path and Bytes. Returns what was removed, or $null
    when nothing was (refused, cancelled or a dry run).
#>
function Invoke-PathRemoval {
    param([string]$Tab, [string]$Kicker, [string]$Title, [object[]]$Items, [string[]]$Notes = @(),
          [switch]$SystemOwned, [switch]$SkipContentScan)
    $m = Get-DeleteMode

    # 1. GUARD
    $ok = New-Object System.Collections.Generic.List[object]
    $refused = @()
    foreach ($it in $Items) {
        $why = Get-PathRefusal $it.Path -SystemOwned:$SystemOwned
        if ($why) { $refused += "$($it.Name)  -  $why"; Write-BurrowLog "  REFUSED $($it.Path) - $why" 'WARN' }
        else { $ok.Add($it) }
    }
    if ($ok.Count -eq 0) {
        [void](Show-BurrowDialog -Kicker 'protected' -Title 'Burrow will not delete any of these' -List $refused `
            -Message 'Each one is something Burrow protects, whatever is ticked.')
        $Status.Text = 'Nothing deleted - everything ticked is protected.'
        return $null
    }

    # 2. LOOK
    $flagged = @(); $i = 0
    foreach ($it in $ok) {
        $i++
        $Status.Text = "Looking inside $i of $($ok.Count) for keys, wallets, vaults and repositories: $($it.Name)"
        Update-Ui
        $irr = Get-Irreplaceable $it.Path -SkipContent:$SkipContentScan
        if ($irr.Reasons) { $flagged += [pscustomobject]@{ Item = $it; Reasons = $irr.Reasons } }
    }
    if ($flagged) {
        $lines = foreach ($f in $flagged) { $f.Item.Name; foreach ($r in $f.Reasons) { "    $r" } }
        $ans = Show-BurrowDialog -Tone Danger -Kicker 'second check' -TypeWord 'DELETE' -List $lines `
            -Title $(if ($flagged.Count -eq 1) { 'This may hold something irreplaceable' } else { "$($flagged.Count) of these may hold something irreplaceable" }) `
            -Message 'Burrow looked inside before deleting and found things that cannot be downloaded or rebuilt. They are left out unless you say otherwise.' `
            -Buttons @(@{ Id = 'cancel'; Text = 'CANCEL'; Cancel = $true },
                       @{ Id = 'include'; Text = 'DELETE THEM TOO'; Kind = 'Primary'; Typed = $true },
                       @{ Id = 'skip'; Text = 'LEAVE THEM OUT'; Kind = 'Blue'; Default = $true })
        switch ($ans) {
            'skip' {
                $leave = @($flagged | ForEach-Object { $_.Item })
                foreach ($l in $leave) { [void]$ok.Remove($l); Write-BurrowLog "  LEFT OUT (irreplaceable) $($l.Path)" }
            }
            'include' { foreach ($f in $flagged) { Write-BurrowLog "  INCLUDED on request despite: $($f.Item.Path) - $($f.Reasons -join '; ')" 'WARN' } }
            default { $Status.Text = 'Cancelled. Nothing was deleted.'; return $null }
        }
        if ($ok.Count -eq 0) { $Status.Text = 'Nothing left to delete - everything ticked was left out.'; return $null }
    }

    # 3. FIT
    $notes = @($Notes)
    $stays = @()
    if ($m.Recycle) {
        foreach ($it in $ok) {
            $why = Test-RecycleRefusal ([int64]$it.Bytes) (Get-RecycleBinPolicy $it.Path)
            if ($why) { $stays += $it; $notes += "$($it.Name): $why. It will be LEFT IN PLACE, never deleted permanently behind your back - untick Recycle Bin to delete it." }
        }
    }
    if ($refused) {
        $notes += "Not included, protected: " + (($refused | Select-Object -First 4) -join ';  ') +
                  $(if ($refused.Count -gt 4) { "  ... and $($refused.Count - 4) more" } else { '' })
    }

    # 4. ASK
    $sum = [int64](($ok | Measure-Object Bytes -Sum).Sum)
    $lines = @($ok | ForEach-Object { Format-ItemLine $_.Bytes $_.Name })
    if ((Confirm-Removal -Kicker $Kicker -Title $Title -Lines $lines -Bytes $sum -Mode $m -Notes $notes) -ne 'go') {
        $Status.Text = 'Cancelled. Nothing was deleted.'
        return $null
    }

    # 5. DRY RUN
    if ($m.DryRun) {
        $would = [int64](($ok | Where-Object { $stays -notcontains $_ } | Measure-Object Bytes -Sum).Sum)
        Write-BurrowLog "DRY RUN $Tab - would remove $(Format-Size $would) from $($ok.Count - $stays.Count) item(s)"
        [void](Show-BurrowDialog -Kicker "$Kicker / dry run" -Title "Would remove $(Format-Size $would)" -List $lines `
            -Message 'Nothing was deleted. Turn Dry run off to do it for real.' `
            -Notes @($stays | ForEach-Object { "Would stay: $($_.Name) - too big for the Recycle Bin" }))
        $Status.Text = "Dry run: would remove $(Format-Size $would). Nothing was deleted."
        return $null
    }

    # 6. RECORD (and remove)
    Reset-BinRefusal
    $run = Start-BurrowRun -Tab $Tab -Mode $(if ($m.Recycle) { 'recycle' } else { 'permanent' }) -Targets @($ok | ForEach-Object { $_.Path })
    Write-BurrowLog ('=' * 70); Write-BurrowLog "$($Tab.ToUpper()) - $($ok.Count) item(s), recycle=$($m.Recycle)"
    $freed = [int64]0; $left = @(); $i = 0
    foreach ($it in $ok) {
        $i++
        $Status.Text = "Removing $i of $($ok.Count): $($it.Name)"
        Update-Ui
        if (-not (Test-Path -LiteralPath $it.Path)) { continue }
        $before = [int64](Get-TreeBytes $it.Path)
        $locked = 0
        [void](Remove-Batch @($it.Path) $m.Recycle ([ref]$locked) @{ $it.Path = $before })
        $after = if (Test-Path -LiteralPath $it.Path) { [int64](Get-TreeBytes $it.Path) } else { [int64]0 }
        $freed += [math]::Max([int64]0, $before - $after)
        if ($after -gt 0) { $left += Format-ItemLine $after $it.Name }
        Write-BurrowLog "  $(Format-Size ($before - $after)) of $(Format-Size $before)  $($it.Path)"
        Add-CsvRow $Tab $it.Path $before $after $locked
    }
    Complete-BurrowRun -Bytes $freed
    Write-BurrowLog "$($Tab.ToUpper()) removed $(Format-Size $freed)"

    $resultNotes = @()
    if ($left) { $resultNotes += "Still there (in use, or refused by the bin): " + (($left | Select-Object -First 5) -join ';  ') }
    Show-RunResult -Run $run -Bytes $freed -Mode $m -Kicker $Kicker -Title "Removed $(Format-Size $freed)" -Notes $resultNotes
    Update-DriveBar
    [pscustomobject]@{ Freed = $freed; Removed = @($ok | Where-Object { -not (Test-Path -LiteralPath $_.Path) }) }
}

<#
    After a real run: what happened, with UNDO and EMPTY RECYCLE BIN when they
    apply. Bin refusals are listed by name, not as a bare count.
#>
function Show-RunResult {
    param($Run, [int64]$Bytes, $Mode, [string]$Kicker, [string]$Title, [string[]]$List = @(), [string[]]$Notes = @())
    $notes = @($Notes)
    foreach ($b in ($script:BinRefusals | Select-Object -First 6)) { $notes += "Not recycled, left in place: $($b.Path) - $($b.Why)" }
    if ($script:BinRefusals.Count -gt 6) { $notes += "... and $($script:BinRefusals.Count - 6) more left in place - see the log." }
    $buttons = @()
    if ($Mode.Recycle -and $Run -and $Run.Items -gt 0) { $buttons += @{ Id = 'undo'; Text = 'UNDO' } }
    if ($Mode.Recycle -and $Bytes -gt 0) { $buttons += @{ Id = 'empty'; Text = 'EMPTY RECYCLE BIN' } }
    $buttons += @{ Id = 'done'; Text = 'DONE'; Kind = 'Blue'; Default = $true; Cancel = $true }
    $msg = if ($Mode.Recycle) { "Moved $(Format-Size $Bytes) to the Recycle Bin. The space comes back when the bin is emptied; until then UNDO, or the History tab, puts every item back." }
           else { "Deleted $(Format-Size $Bytes) permanently." }
    $ans = Show-BurrowDialog -Kicker "$Kicker / done" -Title $Title -Message $msg -List $List -Notes $notes -Buttons $buttons
    switch ($ans) {
        'undo'  { Invoke-RestoreRun -RunId $Run.Id -NoConfirm }
        'empty' { Clear-AllRecycleBin }
    }
}

<#
    Empties the bin on every drive. Asks first: it is the one step that turns
    every Recycle Bin run - Burrow's and everyone else's - permanent.
#>
function Clear-AllRecycleBin {
    $ans = Show-BurrowDialog -Tone Danger -Kicker 'recycle bin' -Title 'Empty the Recycle Bin on every drive?' `
        -Message 'This is permanent. Everything in the bin goes - from Burrow and from anything else - and History can no longer put those runs back.' `
        -Buttons @(@{ Id = 'cancel'; Text = 'CANCEL'; Default = $true; Cancel = $true }, @{ Id = 'go'; Text = 'EMPTY IT'; Kind = 'Primary' })
    if ($ans -ne 'go') { return }
    $sysDrive = $env:SystemDrive.TrimEnd(':')
    $b4 = (Get-PSDrive $sysDrive).Free
    # Clear-RecycleBin with no drive walks every volume and throws on the first
    # one without a bin, abandoning the rest. Per drive, and only claim what
    # succeeded.
    $okDrives = @(); $badDrives = @()
    foreach ($dl in (Get-PSDrive -PSProvider FileSystem | Where-Object { $null -ne $_.Free -and $_.Name.Length -eq 1 })) {
        try { Clear-RecycleBin -DriveLetter $dl.Name -Force -ErrorAction Stop; $okDrives += $dl.Name }
        catch { $badDrives += $dl.Name }
    }
    $af = (Get-PSDrive $sysDrive).Free
    $gain = $af - $b4
    Write-BurrowLog ("Recycle Bin: emptied on {0}; nothing to empty on {1}; {2}: free {3}" -f
        (($okDrives -join ',') -replace '^$', 'none'), (($badDrives -join ',') -replace '^$', 'none'), $sysDrive, (Format-Size $gain))
    $Status.Text = if ($okDrives) { "Bin emptied. $($sysDrive): free is now $(Format-Size $af) (+$(Format-Size ([math]::Max(0, $gain))))." }
                   else { "The Recycle Bin was already empty. $($sysDrive): free is $(Format-Size $af)." }
    Update-DriveBar
}

# =============================================================== RESTORE ======
function Invoke-RestoreRun {
    param([string]$RunId, [switch]$NoConfirm)
    $preview = Restore-BurrowRun -RunId $RunId -DryRun
    if ($preview.Error) {
        [void](Show-BurrowDialog -Kicker 'history' -Title 'This run cannot be put back' -Message "$($preview.Error).")
        return
    }
    if ($preview.Restored -le 0) {
        [void](Show-BurrowDialog -Kicker 'history' -Title 'Nothing from this run is in the Recycle Bin any more' `
            -Message $(if ($preview.Conflicts) { 'What is left would land on top of files that exist now, and Burrow never overwrites.' }
                       else { 'The bin has been emptied since, or Windows purged the oldest items when it filled up.' }) `
            -List @($preview.Conflicts | Select-Object -First 20))
        return
    }
    $notes = @()
    if ($preview.Missing) { $notes += "$($preview.Missing) item(s) are no longer in the bin (emptied, or purged by Windows when it was full)." }
    if ($preview.Conflicts) { $notes += "$($preview.Conflicts.Count) stay in the bin: something exists at their original path now, and Burrow never overwrites." }
    if (-not $NoConfirm) {
        $ans = Show-BurrowDialog -Kicker 'undo' -Title "Put back $($preview.Restored) item(s), $(Format-Size $preview.Bytes)?" `
            -Message 'Everything goes back exactly where it came from.' -Notes $notes `
            -Buttons @(@{ Id = 'cancel'; Text = 'CANCEL'; Default = $true; Cancel = $true }, @{ Id = 'go'; Text = 'PUT IT BACK'; Kind = 'Blue' })
        if ($ans -ne 'go') { $Status.Text = 'Cancelled.'; return }
    }
    $Status.Text = 'Putting it back...'
    Update-Ui
    $r = Restore-BurrowRun -RunId $RunId
    $notes = @()
    if ($r.Missing) { $notes += "$($r.Missing) item(s) were no longer in the bin." }
    if ($r.Conflicts) { $notes += "$($r.Conflicts.Count) left in the bin - something exists at the original path now." }
    foreach ($f in ($r.Failed | Select-Object -First 4)) { $notes += "Failed: $f" }
    [void](Show-BurrowDialog -Kicker 'undo / done' -Title "Put back $($r.Restored) item(s), $(Format-Size $r.Bytes)" `
        -Message 'Each item is back at its original path.' -Notes $notes)
    $Status.Text = "Put back $($r.Restored) item(s) from run $RunId."
    Update-History
    Update-DriveBar
}

# ================================================================= CLEAN ======
function Invoke-Clean {
    $sel = @($Rows | Where-Object Selected)
    if (-not $sel) { $Status.Text = 'Nothing ticked.'; return }

    $info = @($sel | Where-Object { $script:Targets[$_.Index].Kind -eq 'Info' })
    if ($info) {
        $bt = $script:Targets[$info[0].Index]
        [void](Show-BurrowDialog -Kicker 'by hand' -Title "Burrow does not delete $($bt.Name)" -Message $bt.Impact)
        return
    }

    $m = Get-DeleteMode
    # The Recycle Bin target goes first, so it can never empty what this same
    # run has just recycled - which would quietly make the whole run permanent.
    $bins = @($sel | Where-Object { $script:Targets[$_.Index].Kind -eq 'RecycleBin' })
    $sel  = $bins + @($sel | Where-Object { $script:Targets[$_.Index].Kind -ne 'RecycleBin' })
    $sum  = [int64](($sel | Measure-Object Bytes -Sum).Sum)

    $notes = @()
    $notes += if ($m.Fresh) { 'Anything changed in the last 24 hours is skipped, so an install, download or build in progress is never broken.' }
              else { '24-hour protection is OFF: files changed moments ago go too, and an install in progress could break.' }
    $busy = @($sel | ForEach-Object { $t = $script:Targets[$_.Index]; if ($t.Closed -and (Get-RunningProcess $t.Closed)) { "$($t.Name) (close $($t.Closed -join ' / '))" } })
    if ($busy) { $notes += "Skipped because the app is open: $($busy -join ', ')." }
    $adm = @($sel | ForEach-Object { $t = $script:Targets[$_.Index]; if ($t.Admin -and -not $IsAdmin) { $t.Name } })
    if ($adm) { $notes += "Skipped without Administrator: $($adm -join ', ')." }
    if ($bins) { $notes += 'Emptying the Recycle Bin is permanent - it is the one item here that cannot be undone.' }
    if ($m.Recycle) {
        foreach ($row in $sel) {
            $t = $script:Targets[$row.Index]
            if ($t.Kind -in 'RecycleBin', 'DriverStore') { continue }
            $first = @(Resolve-TargetPaths $t) | Select-Object -First 1
            if (-not $first) { continue }
            $pol = Get-RecycleBinPolicy $first
            if (-not $pol.Enabled) { $notes += "$($t.Name): $($pol.Why), so nothing there is removed unless you untick Recycle Bin." }
            elseif ($row.Bytes -gt $pol.MaxBytes) { $notes += "$($t.Name) is bigger than the Recycle Bin on $($pol.Drive) ($(Format-Size $pol.MaxBytes)): Burrow recycles what fits, file by file, and leaves the rest in place." }
        }
    }
    $lines = @($sel | ForEach-Object { Format-ItemLine $_.Bytes $_.Name })
    if ((Confirm-Removal -Kicker 'clean' -Title 'Clean these caches?' -Lines $lines -Bytes $sum -Mode $m -Notes $notes) -ne 'go') {
        $Status.Text = 'Cancelled. Nothing was deleted.'; return
    }

    Write-BurrowLog ('=' * 70)
    Write-BurrowLog "CLEAN starting - $($sel.Count) item(s), recycle=$($m.Recycle) fresh=$($m.Fresh) dryrun=$($m.DryRun)"
    $BtnClean.IsEnabled = $false; $BtnScan.IsEnabled = $false
    Reset-BinRefusal
    $run = if (-not $m.DryRun) { Start-BurrowRun -Tab 'clean' -Mode $(if ($m.Recycle) { 'recycle' } else { 'permanent' }) -Targets @($sel | ForEach-Object { $_.Name }) }
    # Measured per target, not inferred from free space: that moves for reasons
    # of its own, and in Recycle Bin mode it barely moves at all.
    $results = @(); $i = 0
    foreach ($row in $sel) {
        $i++
        $t = $script:Targets[$row.Index]
        $Status.Text = "$(if ($m.DryRun) { 'Previewing' } else { 'Cleaning' }) $i of $($sel.Count): $($t.Name)"
        Update-Ui
        $r = Invoke-TargetClean -Target $t -Recycle $m.Recycle -Fresh $m.Fresh -DryRun $m.DryRun -IsAdmin ([bool]$IsAdmin)
        $results += $r
        if (-not $m.DryRun -and -not $r.Skipped) {
            # The grid agrees with what just happened, immediately.
            $row.Bytes = $r.After; $row.SizeText = Format-Size $r.After
            if ($r.After -le 0) { $row.Selected = $false }
            Add-CsvRow 'clean' $t.Name $r.Before $r.After $r.Locked
        }
    }
    $total = [int64](($results | ForEach-Object { if ($m.DryRun) { $_.Would } else { $_.Removed } } | Measure-Object -Sum).Sum)
    if ($run) { Complete-BurrowRun -Bytes $total }
    $BtnClean.IsEnabled = $true; $BtnScan.IsEnabled = $true
    Write-BurrowLog "CLEAN $(if ($m.DryRun) { 'would remove' } else { 'removed' }) $(Format-Size $total)"

    $list = foreach ($r in $results) {
        $b = if ($m.DryRun) { $r.Would } else { $r.Removed }
        $why = if ($r.Skipped) { "  - skipped: $($r.Skipped)" } elseif ($r.Why) { "  - $($r.Why)" } elseif ($r.Partial) { "  - partly: $($r.Partial)" } else { '' }
        Format-ItemLine $b $r.Name $why
    }
    $kept = [int](($results | Measure-Object KeptFresh -Sum).Sum)
    $resNotes = @()
    if ($kept) { $resNotes += "$kept file(s) $(if ($m.DryRun) { 'would be' } else { 'were' }) kept because they changed in the last 24 hours." }
    if ($m.DryRun) {
        [void](Show-BurrowDialog -Kicker 'clean / dry run' -Title "Would remove $(Format-Size $total)" -List $list -Notes $resNotes `
            -Message 'Nothing was deleted. Turn Dry run off to do it for real.')
        $Status.Text = "Dry run: would remove $(Format-Size $total). Nothing was deleted."
        return
    }
    Show-RunResult -Run $run -Bytes $total -Mode $m -Kicker 'clean' -Title "Removed $(Format-Size $total)" -List $list -Notes $resNotes
    Update-DriveBar
    Start-Scan
}

# ================================================================= PURGE ======
function Invoke-Purge {
    $sel = @($PRows | Where-Object Selected)
    if (-not $sel) { $Status.Text = 'Nothing ticked.'; return }
    $notes = @()
    $fresh = @($sel | Where-Object { $_.Days -lt 7 })
    if ($fresh) { $notes += "$($fresh.Count) of these were touched in the last 7 days - those projects look active, and will rebuild on the next build." }
    $BtnPurge.IsEnabled = $false; $BtnPScan.IsEnabled = $false
    # The scan already looked inside each folder for keys and repositories, so
    # only the cloud check runs again here.
    $res = Invoke-PathRemoval -Tab 'purge' -Kicker 'purge' -Title 'Purge these build artifacts?' -Items $sel -Notes $notes -SkipContentScan
    $BtnPurge.IsEnabled = $true; $BtnPScan.IsEnabled = $true
    if ($res) { Remove-GoneRow $PRows }
}

# Drops rows whose path no longer exists - cheaper and truer than a rescan.
function Remove-GoneRow {
    param($Collection)
    foreach ($r in @($Collection)) { if (-not (Test-Path -LiteralPath $r.Path)) { [void]$Collection.Remove($r) } }
    Update-Total
}

# ============================================================= BIG FILES ======
function Invoke-DeleteFiles {
    $sel = @($FRows | Where-Object Selected)
    if (-not $sel) { $Status.Text = 'Nothing ticked.'; return }
    $res = Invoke-PathRemoval -Tab 'files' -Kicker 'big files' -Title 'Delete these files?' -Items $sel -SystemOwned `
        -Notes @('Burrow only knows these are big, not what they are. Make sure you do.')
    if ($res) { Remove-GoneRow $FRows }
}

# =============================================================== EXPLORE ======
function Invoke-ExploreDelete {
    $sel = @($ERows | Where-Object Selected)
    if (-not $sel) { $Status.Text = 'Nothing ticked.'; return }
    $notes = @('Burrow does not know what most folders are. Hover a row to see what it does know.')
    $cleanable = @($sel | Where-Object { $_.Known -and $_.Known -notlike 'has:*' })
    if ($cleanable) { $notes += "The Clean tab already handles $($cleanable.Count) of these more carefully, file by file with the 24-hour guard." }
    $BtnEDel.IsEnabled = $false
    $res = Invoke-PathRemoval -Tab 'explore' -Kicker 'explore' -Title "Delete from $($script:ExplorePathNow)?" -Items $sel -Notes $notes -SystemOwned
    $BtnEDel.IsEnabled = $true
    if ($res) {
        # Every cached size above this folder is now wrong.
        $script:ExploreCache.Clear()
        Open-ExploreFolder $script:ExplorePathNow -Force
    }
}

# ================================================================== APPS ======
function Invoke-Uninstall {
    $sel = @($ARows | Where-Object Selected)
    if (-not $sel) { $Status.Text = 'Nothing ticked.'; return }
    $noUn = @($sel | Where-Object { -not $_.Uninstall })
    if ($noUn) {
        [void](Show-BurrowDialog -Kicker 'apps' -Title "$($noUn[0].Name) has no uninstaller" `
            -Message 'It registered no uninstaller, so Burrow cannot remove it safely. Untick it and try again.')
        return
    }
    if ($ChkDry.IsChecked) {
        [void](Show-BurrowDialog -Kicker 'apps / dry run' -Title "Would uninstall $($sel.Count) application(s)" `
            -List @($sel | ForEach-Object { Format-ItemLine $_.Bytes $_.Name }) `
            -Message 'Nothing was run. Each would go through its own vendor uninstaller, one at a time.')
        return
    }
    $ans = Show-BurrowDialog -Kicker 'apps' -Title "Uninstall $($sel.Count) application(s)?" `
        -List @($sel | ForEach-Object { Format-ItemLine $_.Bytes $_.Name }) `
        -Message 'Each vendor uninstaller runs in turn. Some show their own window and ask questions - answer them as they appear.' `
        -Notes @('Not undoable from Burrow or the Recycle Bin: to get an app back, reinstall it.') `
        -Buttons @(@{ Id = 'cancel'; Text = 'CANCEL'; Default = $true; Cancel = $true }, @{ Id = 'go'; Text = 'UNINSTALL'; Kind = 'Primary' })
    if ($ans -ne 'go') { $Status.Text = 'Cancelled.'; return }

    Write-BurrowLog ('=' * 70); Write-BurrowLog "UNINSTALL - $($sel.Count) app(s)"
    $script:LastUninstalled = @()
    foreach ($a in $sel) {
        $Status.Text = "Uninstalling $($a.Name)..."
        Update-Ui
        $cmd = Split-UninstallString $a.Uninstall
        Write-BurrowLog "  $($a.Name)  ($($a.SizeText))  ->  $($cmd.FilePath) $($cmd.Arguments)"
        try {
            $p = if ($cmd.Arguments) { Start-Process $cmd.FilePath -ArgumentList $cmd.Arguments -PassThru -Wait -ErrorAction Stop }
                 else                { Start-Process $cmd.FilePath -PassThru -Wait -ErrorAction Stop }
            Write-BurrowLog "    exit code $($p.ExitCode)"
            $script:LastUninstalled += $a.Name
        } catch { Write-BurrowLog "    FAILED: $($_.Exception.Message)" 'ERROR' }
    }
    $Status.Text = "Uninstalled $($script:LastUninstalled.Count). Press FIND LEFTOVERS to sweep what they left behind."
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
    Update-Ui
    Write-BurrowLog "LEFTOVERS search terms: $($terms -join ', ')"

    # Every OTHER installed app's folder is off limits, whatever its name.
    $keep = @($ARows | Where-Object { -not $_.Selected -and $_.Location } | ForEach-Object { $_.Location })
    $uniq = @(Find-LeftoverFolders -Terms $terms -KeepLocations $keep)
    $ruq  = @(Find-LeftoverRegistryKeys -Terms $terms)
    foreach ($k in $ruq) { Write-BurrowLog "  REG  $k" }

    if (-not $uniq) {
        [void](Show-BurrowDialog -Kicker 'leftovers' -Title $(if ($ruq) { 'No leftover folders' } else { 'No leftovers. A clean uninstall.' }) `
            -Message $(if ($ruq) { 'These registry keys were found. Burrow does not remove registry keys; they are listed in the log too.' } else { '' }) `
            -List @($ruq | Select-Object -First 20))
        $Status.Text = if ($ruq) { 'Only registry keys found - listed in the log.' } else { 'No leftovers found.' }
        return
    }

    $items = @($uniq | ForEach-Object { [pscustomobject]@{ Name = $_; Path = $_; Bytes = [int64](Get-TreeBytes $_) } } | Sort-Object Bytes -Descending)
    Write-BurrowLog "LEFTOVERS: $($items.Count) folders, $(Format-Size (($items | Measure-Object Bytes -Sum).Sum)); $($ruq.Count) registry keys"
    $notes = @("Read the list first: a shared folder such as 'Common Files' should NOT be removed.")
    if ($ruq) { $notes += "$($ruq.Count) registry key(s) were found too. Burrow lists them in the log but never removes registry keys." }
    [void](Invoke-PathRemoval -Tab 'leftovers' -Kicker 'leftovers' -Title "Remove $($items.Count) leftover folder(s)?" -Items $items -Notes $notes)
}

# =========================================================== MAINTENANCE ======
function Invoke-Maintenance {
    if (Test-JobRunning 'maint') { return }
    $sel = @($TRows | Where-Object Selected)
    if (-not $sel) { $Status.Text = 'Tick a maintenance job first.'; return }
    $notes = @()
    $adm = @($sel | Where-Object { $_.Admin -and -not $IsAdmin })
    if ($adm) { $notes += "Needs Administrator, so it will only say so: $(($adm | ForEach-Object { $_.Name }) -join ', ')." }
    if ($sel | Where-Object { $_.Id -eq 'explorer' }) { $notes += 'Restarting Explorer closes open File Explorer windows, and the taskbar vanishes for a few seconds.' }
    if ($sel | Where-Object { $_.Id -eq 'winsxs' }) { $notes += 'Component cleanup opens its own window and takes 10-20 minutes. Do not interrupt it.' }
    $list = foreach ($t in $sel) { $t.Name; "    $($t.Preview)" }
    if ($ChkDry.IsChecked) {
        [void](Show-BurrowDialog -Kicker 'maintenance / dry run' -Title "Would run $($sel.Count) job(s)" -List $list -Notes $notes `
            -Message 'Nothing was run. Turn Dry run off to run them.')
        return
    }
    $ans = Show-BurrowDialog -Kicker 'maintenance' -Title "Run $($sel.Count) job(s)?" -List $list -Notes $notes `
        -Message 'They run one after another in the background; each result appears under its name.' `
        -Buttons @(@{ Id = 'cancel'; Text = 'CANCEL'; Default = $true; Cancel = $true }, @{ Id = 'go'; Text = 'RUN'; Kind = 'Blue' })
    if ($ans -ne 'go') { $Status.Text = 'Cancelled.'; return }

    foreach ($t in $sel) { $t.Result = 'waiting...' }
    $started = Start-BackgroundJob -Name 'maint' -Vars @{ Runs = @($sel | ForEach-Object { $_.Run }) } -Script @'
. (Join-Path $SrcDir 'Burrow.Core.ps1')
. (Join-Path $SrcDir 'Burrow.Health.ps1')
foreach ($f in $Runs) {
    $Sync.Current = $f
    $text = try { (& $f) -join ' ' } catch { "failed: $($_.Exception.Message)" }
    [void]$Sync.Results.Add([pscustomobject]@{ Run = $f; Text = "$text" })
}
'@ -OnItem {
        param($r)
        $row = $TRows | Where-Object { $_.Run -eq $r.Run } | Select-Object -First 1
        if ($row) { $row.Result = "$(Get-Date -Format 'HH:mm')  $($r.Text)"; $row.Selected = $false }
        Write-BurrowLog "MAINTENANCE $($r.Run): $($r.Text)"
    } -OnTick {
        param($job)
        $Status.Text = "Running: $($job.Sync.Current)"
    } -OnDone {
        param($job)
        $BtnHRun.IsEnabled = $true
        $Status.Text = if ($job.Failed) { "Maintenance failed: $($job.Failed)" } else { 'Maintenance finished. Each result is under its job.' }
    }
    if ($started) { $BtnHRun.IsEnabled = $false; Write-BurrowLog "MAINTENANCE - $(($sel | ForEach-Object { $_.Name }) -join ', ')" }
}
