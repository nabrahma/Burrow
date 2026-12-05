<#
    Headless report: what the Clean tab would find, without opening a window and
    without deleting anything. Uses the same Measure-Target the window's scan
    uses, so the two always agree.

        powershell -ExecutionPolicy Bypass -File .\src\Burrow.ps1 -Report
        powershell -ExecutionPolicy Bypass -File .\src\Burrow.ps1 -Report -Json
#>

<#
    Headless clean: only targets rated SAFE, the 24h guard always on, Recycle
    Bin unless -Permanent. It never runs unattended by accident - without -Yes
    it asks, and in a session that cannot ask, it refuses.
#>
function Invoke-BurrowClean {
    param([switch]$DryRun, [switch]$Permanent, [switch]$Yes, [switch]$Json)
    $targets = @(Get-Targets | Where-Object { $_.Risk -eq 'safe' -and $_.Kind -ne 'Info' })
    $recycle = -not $Permanent

    if (-not $DryRun -and -not $Yes) {
        $how = if ($recycle) { 'to the Recycle Bin' } else { 'PERMANENTLY' }
        Write-Host "Burrow will clean $($targets.Count) safe targets $how, skipping files changed in the last 24h." -ForegroundColor Cyan
        Write-Host 'Preview first with -DryRun. Type yes to continue: ' -NoNewline -ForegroundColor Yellow
        $answer = $null
        try { $answer = Read-Host } catch { throw 'Refusing to delete without -Yes in a session that cannot ask. Run with -DryRun to preview.' }
        if ($answer -ne 'yes') { Write-Host 'Cancelled. Nothing was deleted.'; return }
    }

    Reset-BinRefusal
    if (-not $DryRun) { [void](Start-BurrowRun -Tab 'cli-clean' -Mode $(if ($recycle) { 'recycle' } else { 'permanent' }) -Targets $targets.Name) }
    Write-BurrowLog ('=' * 70); Write-BurrowLog "CLI CLEAN - $($targets.Count) safe target(s), recycle=$recycle dryrun=$DryRun"
    $results = for ($i = 0; $i -lt $targets.Count; $i++) {
        if (-not $Json) { Write-Progress -Activity 'Burrow clean' -Status $targets[$i].Name -PercentComplete (100 * $i / $targets.Count) }
        Invoke-TargetClean -Target $targets[$i] -Recycle $recycle -Fresh $true -DryRun ([bool]$DryRun) -IsAdmin ([bool]$script:IsAdmin)
    }
    if (-not $Json) { Write-Progress -Activity 'Burrow clean' -Completed }
    $total = [int64](($results | ForEach-Object { if ($DryRun) { $_.Would } else { $_.Removed } } | Measure-Object -Sum).Sum)
    if (-not $DryRun) {
        Complete-BurrowRun -Bytes $total
        $results | Where-Object { -not $_.Skipped } | ForEach-Object {
            [pscustomobject]@{ RunAt = (Get-Date -Format 's'); Tab = 'cli-clean'; Target = $_.Name
                BeforeGB = [math]::Round($_.Before / 1GB, 3); AfterGB = [math]::Round($_.After / 1GB, 3)
                FreedGB = [math]::Round($_.Removed / 1GB, 3); Locked = $_.Locked }
        } | Export-Csv -Path $script:CsvFile -NoTypeInformation -Append -Encoding UTF8
    }

    if ($Json) {
        [pscustomobject]@{ version = $script:BurrowVersion; dryRun = [bool]$DryRun; recycle = $recycle; bytes = $total
            targets = @($results | ForEach-Object { [pscustomobject]@{ name = $_.Name; before = $_.Before
                bytes = $(if ($DryRun) { $_.Would } else { $_.Removed }); skipped = $_.Skipped; why = $_.Why } }) } |
            ConvertTo-Json -Depth 4
        return
    }
    $results | Where-Object { $_.Before -gt 0 -or $_.Skipped } | ForEach-Object {
        [pscustomobject]@{
            ($(if ($DryRun) { 'Would remove' } else { 'Removed' })) = Format-Size $(if ($DryRun) { $_.Would } else { $_.Removed })
            Item = $_.Name
            Note = $(if ($_.Skipped) { "skipped: $($_.Skipped)" } elseif ($_.Why) { $_.Why } elseif ($_.Partial) { $_.Partial } else { '' })
        }
    } | Format-Table -AutoSize | Out-String -Width 200 | Write-Host
    if ($DryRun) { Write-Host "Dry run: $(Format-Size $total) would be removed. Nothing was deleted." -ForegroundColor Cyan }
    elseif ($recycle) { Write-Host "Moved $(Format-Size $total) to the Recycle Bin. Undo with: -Restore last" -ForegroundColor Green }
    else { Write-Host "Deleted $(Format-Size $total) permanently." -ForegroundColor Green }
    foreach ($b in ($script:BinRefusals | Select-Object -First 5)) { Write-Host "  not recycled: $($b.Path) - $($b.Why)" -ForegroundColor Yellow }
}

function Invoke-BurrowHistory {
    param([switch]$Json)
    $runs = @(Get-BurrowRun)
    if ($Json) {
        @($runs | ForEach-Object { [pscustomobject]@{ id = $_.Id; started = $_.Started; tab = $_.Tab; mode = $_.Mode
            items = $_.Items; bytes = [int64]$_.Bytes; restored = [bool]$_.Restored; targets = @($_.Targets) } }) | ConvertTo-Json -Depth 4
        return
    }
    if (-not $runs) { Write-Host 'No runs recorded yet.'; return }
    $total = [int64](($runs | Measure-Object Bytes -Sum).Sum)
    Write-Host ("Burrow has removed {0} in {1} run(s)." -f (Format-Size $total), $runs.Count) -ForegroundColor Cyan
    $runs | ForEach-Object {
        [pscustomobject]@{ When = ([datetime]$_.Started).ToString('yyyy-MM-dd HH:mm'); Id = $_.Id; Action = $_.Tab
            Mode = $_.Mode; Items = $_.Items; Size = Format-Size $_.Bytes; Restored = $(if ($_.Restored) { 'yes' } else { '' }) }
    } | Format-Table -AutoSize | Out-String -Width 200 | Write-Host
    Write-Host 'Undo a Recycle Bin run with: -Restore <Id>  (or -Restore last)' -ForegroundColor DarkGray
}

function Invoke-BurrowRestore {
    param([string]$RunId, [switch]$DryRun)
    if ($RunId -eq 'last') {
        $last = Get-BurrowRun | Where-Object { $_.Mode -eq 'recycle' -and -not $_.Restored } | Select-Object -First 1
        if (-not $last) { Write-Host 'No Recycle Bin run left to restore.'; return }
        $RunId = $last.Id
    }
    $r = Restore-BurrowRun -RunId $RunId -DryRun:$DryRun
    if ($r.Error) { Write-Host "Cannot restore $($RunId): $($r.Error)" -ForegroundColor Red; return }
    $verb = if ($DryRun) { 'Would restore' } else { 'Restored' }
    Write-Host ("{0} {1} item(s), {2}, from run {3}." -f $verb, $r.Restored, (Format-Size $r.Bytes), $RunId) -ForegroundColor Green
    if ($r.Conflicts) { Write-Host "  $($r.Conflicts.Count) left in the bin - something already exists at the original path:" -ForegroundColor Yellow
                        $r.Conflicts | Select-Object -First 5 | ForEach-Object { Write-Host "    $_" } }
    if ($r.Missing)   { Write-Host "  $($r.Missing) no longer in the Recycle Bin (emptied, or purged by Windows when it was full)." -ForegroundColor Yellow }
    foreach ($f in $r.Failed | Select-Object -First 5) { Write-Host "  failed: $f" -ForegroundColor Red }
}

# What is inside one folder, largest first - the Explore tab without the window.
function Invoke-BurrowUsageReport {
    param([string]$Path, [switch]$Json)
    $full = [IO.Path]::GetFullPath($Path)
    if (-not [IO.Directory]::Exists($full)) { throw "Not a folder: $full" }
    $items = New-Object System.Collections.ArrayList
    $progress = @{}
    if (-not $Json) { Write-Host "Measuring $full ..." -ForegroundColor DarkGray }
    Get-FolderUsage -Path $full -Results $items -Progress $progress
    $index = @(Get-KnownLocationIndex (Get-Targets))
    $total = [double](($items | Measure-Object Bytes -Sum).Sum)
    $rows = $items | Sort-Object Bytes -Descending | ForEach-Object {
        $k = Find-KnownLocation $_.Path $index
        [pscustomobject]@{
            Name = $_.Name + $(if ($_.IsDir) { '\' } else { '' }); Path = $_.Path; IsDir = $_.IsDir
            Bytes = [int64]$_.Bytes; Share = $(if ($total) { [math]::Round(100 * $_.Bytes / $total, 1) } else { 0 })
            Known = $(if ($k) { $k.Label } else { '' })
        }
    }

    if ($Json) {
        [pscustomobject]@{ version = $script:BurrowVersion; path = $full; bytes = [int64]$total
                           items = @($rows | ForEach-Object {
                               [pscustomobject]@{ name = $_.Name.TrimEnd('\'); path = $_.Path; isDir = $_.IsDir
                                                  bytes = $_.Bytes; known = $_.Known } }) } | ConvertTo-Json -Depth 4
        return
    }
    Write-Host ''
    Write-Host ("{0}  -  {1} in {2} items" -f $full, (Format-Size $total), @($rows).Count) -ForegroundColor Cyan
    $rows | Where-Object { $_.Bytes -gt 0 } | Select-Object -First 40 |
        ForEach-Object { [pscustomobject]@{ Size = Format-Size $_.Bytes; Share = "$($_.Share)%"; Name = $_.Name; 'Burrow knows' = $_.Known } } |
        Format-Table -AutoSize | Out-String -Width 200 | Write-Host
}

function Invoke-BurrowReport {
    param([switch]$Json)

    $targets = Get-Targets
    $results = for ($i = 0; $i -lt $targets.Count; $i++) {
        if (-not $Json) {
            Write-Progress -Activity 'Burrow report' -Status $targets[$i].Name -PercentComplete (100 * $i / $targets.Count)
        }
        Measure-Target -Target $targets[$i] -Index $i
    }
    if (-not $Json) { Write-Progress -Activity 'Burrow report' -Completed }
    $found = @($results | Where-Object { $_.Bytes -gt 0 } | Sort-Object Bytes -Descending)

    $drive = Get-PSDrive $env:SystemDrive.TrimEnd(':')

    if ($Json) {
        [pscustomobject]@{
            version   = $script:BurrowVersion
            generated = (Get-Date).ToString('s')
            admin     = [bool]$script:IsAdmin
            drive     = [pscustomobject]@{ name = $env:SystemDrive; free = [int64]$drive.Free; total = [int64]($drive.Used + $drive.Free) }
            targets   = @($found | ForEach-Object {
                [pscustomobject]@{ category = $_.Cat; name = $_.Name; risk = $_.Risk; kind = $_.Kind
                                   bytes = [int64]$_.Bytes; needsAdmin = $_.Admin; paths = @($_.Paths) } })
        } | ConvertTo-Json -Depth 5
        return
    }

    $riskLabel = @{ safe = 'safe'; slow = 'costly'; stutter = 'stutter'; blocked = 'blocked'; manual = 'manual' }
    Write-Host ''
    Write-Host ("Burrow {0} - {1} {2} free of {3}" -f $script:BurrowVersion, $env:SystemDrive,
                (Format-Size $drive.Free), (Format-Size ($drive.Used + $drive.Free))) -ForegroundColor Cyan
    if (-not $script:IsAdmin) { Write-Host 'Not elevated: targets marked * need "Burrow (Admin)" to clean.' -ForegroundColor DarkGray }
    Write-Host ''

    $found | ForEach-Object {
        [pscustomobject]@{
            Size     = Format-Size $_.Bytes
            Risk     = $riskLabel[$_.Risk]
            Item     = $_.Name + $(if ($_.Admin -and -not $script:IsAdmin) { ' *' } else { '' })
            Category = $_.Cat
        }
    } | Format-Table -AutoSize | Out-String -Width 200 | Write-Host

    foreach ($group in @(
        @{ Risk = 'safe';    Label = 'Safe to clean now (Select safe)' }
        @{ Risk = 'slow';    Label = 'Cleanable, but costs a re-download or rebuild' }
        @{ Risk = 'stutter'; Label = 'Cleanable, games stutter for a while' }
        @{ Risk = 'manual';  Label = 'Not cleaned by Burrow - move or shrink by hand' })) {
        $sum = [int64](($found | Where-Object { $_.Risk -eq $group.Risk } | Measure-Object Bytes -Sum).Sum)
        if ($sum -gt 0) { Write-Host ('  {0,10}  {1}' -f (Format-Size $sum), $group.Label) }
    }
    Write-Host ''
    Write-Host 'Nothing was deleted. Open Burrow to review and clean.' -ForegroundColor DarkGray
}
