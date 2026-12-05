<#
    Cleans one Clean-tab target from start to finish: refuse, measure, delete,
    verify. Shared by the window and the headless -Clean, so both behave the
    same, and so the tests exercise the real thing.

    Dry run takes exactly the same decisions - the same plans, the same 24h
    guard, the same refusals - and stops before executing any of them.

    Needs Core, Targets, Delete (and Drivers for the DriverStore target).
#>

function Invoke-TargetClean {
    param($Target, [bool]$Recycle = $true, [bool]$Fresh = $true, [bool]$DryRun = $false, [bool]$IsAdmin = $false)

    $cutoff = (Get-Date).AddHours(-24)
    $r = [pscustomobject]@{
        Name = $Target.Name; Before = [int64]0; After = [int64]0; Removed = [int64]0; Would = [int64]0
        Locked = 0; LongPath = 0; TooBig = 0; KeptFresh = 0; NoBin = $null
        Skipped = $null; Why = $null; Partial = $null; Refused = 0
    }
    if ($Target.Kind -eq 'Info')          { $r.Skipped = 'shown for information only - Burrow does not delete it'; return $r }
    if ($Target.Admin -and -not $IsAdmin) { $r.Skipped = 'needs Administrator'; return $r }
    $running = @($Target.Closed | Where-Object { $_ -and (Get-Process -Name $_ -ErrorAction SilentlyContinue) })
    if ($running)                         { $r.Skipped = "close $($running -join ' / ') first"; return $r }

    $paths = @(Resolve-TargetPaths $Target | Where-Object { -not (Test-Whitelisted $_) })
    $r.Before = [int64](($paths | ForEach-Object { Get-TreeBytes $_ } | Measure-Object -Sum).Sum)
    Write-BurrowLog "  $($Target.Name) - $(Format-Size $r.Before)$(if ($DryRun) { ' (dry run)' })"

    # ---------------------------------------------------------------- dry run
    if ($DryRun) {
        switch ($Target.Kind) {
            'RecycleBin'  { $r.Would = $r.Before }
            'DriverStore' { $r.Would = $r.Before }
            default {
                $roots = @($paths) + @($Target.Sweep | Where-Object { $_ })
                foreach ($p in ($roots | Select-Object -Unique)) {
                    if (-not (Test-Path -LiteralPath $p)) { continue }
                    try { Assert-SafePath $p | Out-Null } catch { $r.Refused++; Write-BurrowLog "    WOULD REFUSE $p - $_" 'WARN'; continue }
                    $plan = Get-DeletePlan -Root $p -Fresh $Fresh -Cutoff $cutoff
                    # An Items target removes the item itself, so its own files count.
                    $r.Would += $plan.Bytes; $r.KeptFresh += $plan.KeptFresh
                }
                if ($Target.Kind -eq 'Command') { $r.Would = [math]::Min($r.Would, $r.Before) }
            }
        }
        if ($Recycle -and $r.Would -gt 0 -and $Target.Kind -ne 'RecycleBin') {
            $policy = Get-RecycleBinPolicy $(if ($paths) { $paths[0] } else { $env:SystemDrive + '\' })
            if (-not $policy.Enabled) { $r.NoBin = $policy.Why }
        }
        Write-BurrowLog "    DRY RUN: would remove $(Format-Size $r.Would), keep $($r.KeptFresh) fresh file(s)"
        return $r
    }

    # ------------------------------------------------------------- real clean
    switch ($Target.Kind) {
        'RecycleBin' {
            try { Clear-RecycleBin -Force -ErrorAction Stop; Write-BurrowLog '    emptied' }
            catch { $r.Locked++; Write-BurrowLog "    failed: $($_.Exception.Message)" 'WARN' }
        }
        'Command' {
            try { & $Target.Cmd 2>&1 | Out-Null; Write-BurrowLog '    tool ran' }
            catch { $r.Locked++; Write-BurrowLog "    tool failed: $($_.Exception.Message)" 'WARN' }
            $global:LASTEXITCODE = 0
            # A vendor tool only cleans what it considers its cache. `npm cache
            # clean` empties _cacache and walks straight past _npx, which can be
            # most of the folder. Sweep is the list of folders the tool is known
            # to leave behind, so the target is really emptied.
            foreach ($sp in @($Target.Sweep)) {
                if ([string]::IsNullOrWhiteSpace($sp) -or -not (Test-Path -LiteralPath $sp)) { continue }
                try { Assert-SafePath $sp | Out-Null } catch { $r.Refused++; Write-BurrowLog "    REFUSED $sp - $_" 'ERROR'; continue }
                $c = Clear-TreeContents -Path $sp -Fresh $Fresh -Cutoff $cutoff -Recycle $Recycle
                $r.Locked += $c.Locked; $r.LongPath += $c.LongPath; $r.TooBig += $c.TooBig; $r.KeptFresh += $c.KeptFresh
                if ($c.NoBin) { $r.NoBin = $c.NoBin }
                Write-BurrowLog "    swept $(Split-Path $sp -Leaf): $($c.Attempted) file(s)"
            }
        }
        'DriverStore' {
            # pnputil owns the DriverStore. Deleting the folder directly corrupts
            # Windows' driver database, so removal always goes through pnputil,
            # one package at a time, and never with /force.
            foreach ($d in (Get-SupersededDrivers)) {
                Write-BurrowLog ("    pnputil /delete-driver {0}  ({1}  {2} v{3})" -f $d.Published, (Format-Size $d.Bytes), $d.Original, $d.Version)
                $o = & pnputil.exe /delete-driver $d.Published /uninstall 2>&1 | Out-String
                $global:LASTEXITCODE = 0
                if ($o -match 'success') { Write-BurrowLog '      removed'; Add-RunItem @($d.Folder) }
                else { $r.Locked++; Write-BurrowLog ("      kept: {0}" -f ($o -replace '\s+', ' ').Trim()) 'WARN' }
            }
        }
        'Items' {
            foreach ($p in $paths) {
                try { Assert-SafePath $p | Out-Null } catch { $r.Refused++; Write-BurrowLog "    REFUSED $p - $_" 'ERROR'; continue }
                $c = Remove-TargetItem -Path $p -Fresh $Fresh -Cutoff $cutoff -Recycle $Recycle
                $r.Locked += $c.Locked; $r.LongPath += $c.LongPath; $r.TooBig += $c.TooBig; $r.KeptFresh += $c.KeptFresh
                Write-BurrowLog ("    {0}  {1}" -f $(if ($c.Whole) { 'removed' } else { 'partly' }), $p)
            }
        }
        default {
            foreach ($p in $paths) {
                if (-not (Test-Path -LiteralPath $p)) { continue }
                try { Assert-SafePath $p | Out-Null } catch { $r.Refused++; Write-BurrowLog "    REFUSED $p - $_" 'ERROR'; continue }
                # Per FILE, recursively. The old version tested the top-level
                # children, so one recently-touched folder protected the whole
                # cache under it and the target reported clean while nothing moved.
                $c = Clear-TreeContents -Path $p -Fresh $Fresh -Cutoff $cutoff -Recycle $Recycle
                $r.Locked += $c.Locked; $r.LongPath += $c.LongPath; $r.TooBig += $c.TooBig; $r.KeptFresh += $c.KeptFresh
                if ($c.NoBin) { $r.NoBin = $c.NoBin }
                Write-BurrowLog ("    {0} file(s), {1} folder(s) whole, {2} kept fresh, {3} locked, {4} too long, {5} too big for the bin" -f
                    $c.Attempted, $c.Folders, $c.KeptFresh, $c.Locked, $c.LongPath, $c.TooBig)
                foreach ($bad in ($c.Failed | Select-Object -First 5)) { Write-BurrowLog "      LOCKED $bad" 'WARN' }
            }
        }
    }

    # VERIFY: re-measure the same paths. This is the only number reported, and a
    # target that did not actually shrink is called out rather than counted.
    $r.After   = [int64](($paths | ForEach-Object { Get-TreeBytes $_ } | Measure-Object -Sum).Sum)
    $r.Removed = [math]::Max([int64]0, $r.Before - $r.After)
    # Tiny leftovers that did not move are noise - but a refusal or a missing
    # Recycle Bin is always explained, whatever the size.
    if ($r.Removed -le 0 -and ($r.Before -gt 1MB -or ($r.Before -gt 0 -and ($r.Refused -or $r.NoBin)))) {
        # Name the actual reason. "nothing removable" was once printed over three
        # different causes, so a target that never had a chance looked identical
        # to one that was genuinely already empty.
        $r.Why = if ($r.NoBin) { "$($r.NoBin) - untick Recycle Bin to delete permanently" }
                 elseif ($r.Refused) { 'refused by the safety guard - see the log' }
                 elseif ($r.KeptFresh -gt 0 -and $r.Locked -eq 0 -and $r.LongPath -eq 0 -and $r.TooBig -eq 0) {
                     "all $($r.KeptFresh) file(s) changed in the last 24h - untick 'Protect changed <24h' to take them" }
                 elseif ($r.TooBig) { "$($r.TooBig) file(s) too big for the Recycle Bin - untick Recycle Bin to remove them" }
                 elseif ($r.LongPath) { "$($r.LongPath) path(s) too long for the Recycle Bin - untick Recycle Bin to remove them" }
                 elseif ($r.Locked) { "$($r.Locked) file(s) in use - close the app that owns them" }
                 else { 'nothing removable' }
        Write-BurrowLog "    VERIFY: nothing removed - $($r.Why)" 'WARN'
    } else {
        Write-BurrowLog "    VERIFY: removed $(Format-Size $r.Removed), $(Format-Size $r.After) remains"
        if ($r.KeptFresh -or $r.LongPath -or $r.Locked -or $r.TooBig) {
            $r.Partial = if ($r.KeptFresh) { "$($r.KeptFresh) file(s) newer than 24h" }
                         elseif ($r.TooBig) { "$($r.TooBig) file(s) too big for the Recycle Bin" }
                         elseif ($r.LongPath) { "$($r.LongPath) path(s) too long for the Recycle Bin" }
                         else { "$($r.Locked) file(s) in use" }
        }
    }
    $r
}
