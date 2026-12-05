<#
    Scanners and live views for Burrow's tabs. Each scan runs on a background
    runspace and is drained by a DispatcherTimer so the window stays responsive.

    The runspace dot-sources the same engine files the window uses, so a scan
    and a clean can never disagree about what a function does.

    Deliberately NOT using .GetNewClosure() for the timer handlers: that runs them
    in a fresh module scope where this app's own functions are invisible, so every
    tick would throw and the grid would never fill. The tick finds its job by the
    timer's Tag instead.
#>

# ============================================================ JOB RUNNER ======
$script:Jobs = @{}

function Test-JobRunning {
    param([string]$Name)
    [bool]($script:Jobs[$Name] -and $script:Jobs[$Name].Running)
}

function New-BgRunspace {
    param([hashtable]$Vars)
    # Inherit the window's execution policy so the runspace can dot-source the
    # same files the window already loaded.
    $iss = [initialsessionstate]::CreateDefault()
    try { $iss.ExecutionPolicy = Get-ExecutionPolicy } catch { }
    $rs = [runspacefactory]::CreateRunspace($iss)
    $rs.ApartmentState = 'STA'; $rs.ThreadOptions = 'ReuseThread'; $rs.Open()
    foreach ($k in $Vars.Keys) { $rs.SessionStateProxy.SetVariable($k, $Vars[$k]) }
    $rs
}

<#
    Runs Script on a background runspace with $Sync (Results, Current), $SrcDir
    and every key of Vars defined. OnItem gets each result as it lands, OnTick
    runs every tick for progress text, OnDone runs once at the end.

    Returns $false without starting anything when a job of the same name is still
    running. Without that guard a second scan (Rescan clicked mid-scan, or the
    auto-rescan after a clean landing on top of one) leaves the first runspace
    alive, appending into the SAME result list that feeds the SAME grid. That is
    how a 45-target machine once reported "59 items, 54.09 GB" - one scan's worth
    of truth counted roughly twice.
#>
function Start-BackgroundJob {
    param([string]$Name, [hashtable]$Vars, [string]$Script,
          [scriptblock]$OnItem, [scriptblock]$OnTick, [scriptblock]$OnDone, [int]$IntervalMs = 200)
    if (Test-JobRunning $Name) { Write-BurrowLog "$Name scan already running - ignoring duplicate request"; return $false }

    $sync = [hashtable]::Synchronized(@{
        Results = [System.Collections.ArrayList]::Synchronized((New-Object System.Collections.ArrayList))
        Current = '' })
    $all = @{ Sync = $sync; SrcDir = $script:SrcDir }
    foreach ($k in $Vars.Keys) { $all[$k] = $Vars[$k] }

    $rs = New-BgRunspace $all
    $ps = [powershell]::Create(); $ps.Runspace = $rs
    [void]$ps.AddScript($Script)

    $timer = New-Object System.Windows.Threading.DispatcherTimer
    $timer.Interval = [TimeSpan]::FromMilliseconds($IntervalMs)
    $timer.Tag = $Name
    $script:Jobs[$Name] = @{ Name = $Name; Sync = $sync; PS = $ps; RS = $rs; Timer = $timer; Shown = 0; Vars = $Vars
                             OnItem = $OnItem; OnTick = $OnTick; OnDone = $OnDone; Running = $true }
    $timer.Add_Tick({ param($s, $e) Step-BackgroundJob $s.Tag })
    $script:Jobs[$Name].Handle = $ps.BeginInvoke()
    $timer.Start()
    Update-Busy
    $true
}

function Step-BackgroundJob {
    param([string]$Name)
    $job = $script:Jobs[$Name]
    if (-not $job -or -not $job.Running) { return }
    # Drain everything that landed since the last tick.
    while ($job.Shown -lt $job.Sync.Results.Count) {
        $r = $job.Sync.Results[$job.Shown]; $job.Shown++
        try { & $job.OnItem $r } catch { Write-BurrowLog "$Name row failed: $_" 'WARN' }
    }
    if ($job.OnTick) { & $job.OnTick $job }
    # Completion is the pipeline finishing, not a flag the script sets: a scan
    # that throws half way must still end, re-enable its buttons and say so.
    if (-not $job.Handle.IsCompleted -or $job.Shown -lt $job.Sync.Results.Count) { return }

    $job.Timer.Stop()
    $job.Running = $false
    $job.Failed = $null
    try { [void]$job.PS.EndInvoke($job.Handle) }
    catch { $job.Failed = $_.Exception.InnerException.Message; if (-not $job.Failed) { $job.Failed = "$_" }
            Write-BurrowLog "$Name scan FAILED: $($job.Failed)" 'ERROR' }
    foreach ($e in $job.PS.Streams.Error) { Write-BurrowLog "$Name scan error: $e" 'WARN' }
    $job.PS.Dispose(); $job.RS.Close()
    Update-Busy
    & $job.OnDone $job
}

# Abandons a job: its results are never shown and OnDone never runs.
function Stop-BackgroundJob {
    param([string]$Name)
    $job = $script:Jobs[$Name]
    if (-not $job -or -not $job.Running) { return }
    $job.Timer.Stop(); $job.Running = $false
    # No callback: a scriptblock invoked on a thread-pool thread has no runspace
    # to run in and can take the whole process down. The runspace is left to be
    # reclaimed when the window closes.
    try { [void]$job.PS.BeginStop($null, $null) } catch { }
    Update-Busy
}

# Called when the window closes, so no runspace outlives it.
function Stop-AllBackgroundJobs {
    foreach ($name in @($script:Jobs.Keys)) { Stop-BackgroundJob $name }
}

# Sorting a live ObservableCollection per tick is wasteful; sort once at the end.
function Update-RowOrder {
    param($Collection)
    $sorted = @($Collection | Sort-Object Bytes -Descending)
    $Collection.Clear(); foreach ($s in $sorted) { $Collection.Add($s) }
}

# ============================================================ HOVER TEXT ======
function Build-Detail {
    param($R)
    $verdict = switch ($R.Risk) {
        'safe'    { 'SAFE - rebuilds on its own, no visible cost' }
        'slow'    { 'SAFE BUT COSTLY - you pay time or bandwidth to get it back' }
        'stutter' { 'CAUTION - your games will stutter until shaders recompile' }
        'blocked' { 'BLOCKED - Burrow will not delete this' }
        'manual'  { 'MANUAL - Burrow will not delete this, but you can reclaim it yourself' }
        default   { 'Unclassified' }
    }
    $sb = New-Object System.Text.StringBuilder
    [void]$sb.AppendLine("$($R.Name)   -   $(Format-Size $R.Bytes)")
    [void]$sb.AppendLine($R.Cat); [void]$sb.AppendLine()
    [void]$sb.AppendLine($verdict); [void]$sb.AppendLine()
    if ($R.What)   { [void]$sb.AppendLine('WHAT IT IS');       [void]$sb.AppendLine("  $($R.What)");   [void]$sb.AppendLine() }
    $impactHead = if ($R.Kind -eq 'Info') { 'HOW TO RECLAIM IT' } else { 'IF YOU DELETE IT' }
    if ($R.Impact) { [void]$sb.AppendLine($impactHead); [void]$sb.AppendLine("  $($R.Impact)"); [void]$sb.AppendLine() }
    if ($R.Admin -and -not $IsAdmin) {
        [void]$sb.AppendLine('Needs Administrator - relaunch with "Burrow (Admin)".'); [void]$sb.AppendLine()
    }
    if ($R.Closed) {
        [void]$sb.AppendLine("Skipped while running: $($R.Closed -join ', ')"); [void]$sb.AppendLine()
    }
    if ($R.Kind -ne 'Info') {
        [void]$sb.AppendLine("PICKED BY 'SELECT SAFE': " + $(if ($R.Risk -eq 'safe' -and -not ($R.Admin -and -not $IsAdmin) -and $R.Bytes -gt 0) { 'yes' } else { 'no' }))
        [void]$sb.AppendLine()
    }
    if ($R.Extra) {
        [void]$sb.AppendLine('EXACTLY WHICH PACKAGES')
        [void]$sb.AppendLine($R.Extra)
        [void]$sb.AppendLine()
    }
    $paths = @($R.Paths)
    $verb = switch ($R.Kind) { 'Info' { 'LOCATED AT' } 'Items' { 'REMOVES' } default { 'EMPTIES' } }
    [void]$sb.AppendLine("$verb ($($paths.Count) location$(if($paths.Count -ne 1){'s'}))")
    foreach ($p in ($paths | Select-Object -First 8)) { [void]$sb.AppendLine("  $p") }
    if ($paths.Count -gt 8) { [void]$sb.AppendLine("  ... and $($paths.Count - 8) more") }
    $sb.ToString().TrimEnd()
}

# ============================================================ CLEAN SCAN ======
function Start-Scan {
    if (Test-JobRunning 'clean') { Write-BurrowLog 'clean scan already running - ignoring duplicate request'; return }
    $script:Targets = Get-Targets
    $Rows.Clear(); Update-Total

    $started = Start-BackgroundJob -Name 'clean' -IntervalMs 120 `
        -Vars @{ Targets = $script:Targets; White = $script:White } -Script @'
. (Join-Path $SrcDir 'Burrow.Core.ps1')
. (Join-Path $SrcDir 'Burrow.Drivers.ps1')
. (Join-Path $SrcDir 'Burrow.Targets.ps1')
$script:White = $White
for ($i = 0; $i -lt $Targets.Count; $i++) {
    $Sync.Current = $Targets[$i].Name
    [void]$Sync.Results.Add((Measure-Target -Target $Targets[$i] -Index $i))
}
'@ -OnItem {
        param($r)
        # Empty targets are noise - unless the row exists to say "needs admin".
        if ($r.Bytes -le 0 -and -not ($r.Admin -and -not $IsAdmin)) { return }
        $row = New-Object BurrowUi.Row
        $row.Index = $r.Index; $row.Cat = $r.Cat; $row.Name = $r.Name
        $row.Bytes = $r.Bytes; $row.SizeText = Format-Size $r.Bytes
        $row.Note = if ($r.Admin -and -not $IsAdmin) { 'Needs Administrator - relaunch elevated' } else { $r.Note }
        Set-RiskBadge $row $(if ($r.Admin -and -not $IsAdmin) { 'admin' } elseif ($r.Kind -eq 'Info') { 'manual' } else { $r.Risk })
        $row.Detail = Build-Detail $r
        $row.Add_PropertyChanged({ Update-Total })
        $Rows.Add($row)
    } -OnTick {
        param($job)
        $Status.Text = "Scanning: $($job.Sync.Current)"
    } -OnDone {
        param($job)
        $tot = (($Rows | Where-Object { $script:Targets[$_.Index].Kind -ne 'Info' }) | Measure-Object Bytes -Sum).Sum
        $manual = (($Rows | Where-Object { $script:Targets[$_.Index].Risk -eq 'manual' }) | Measure-Object Bytes -Sum).Sum
        $Status.Text = if ($job.Failed) { "Scan failed: $($job.Failed) - see the log." }
                       else {
                           $m = if ($manual -gt 0) { "  Another $(Format-Size $manual) can be moved or shrunk by hand (see 'Move or shrink')." } else { '' }
                           "Found $(@($Rows).Count) items, $(Format-Size $tot) reclaimable. Tick what you want gone.$m" }
        $BtnScan.IsEnabled = $true; $BtnClean.IsEnabled = $true; $BtnAll.IsEnabled = $true
        Update-DriveBar
        Write-BurrowLog "SCAN complete: $(@($Rows).Count) items, $(Format-Size $tot)"
        if ($script:ScreenshotPath) { Start-ScreenshotFlow }
    }
    if (-not $started) { return }
    $BtnScan.IsEnabled = $false; $BtnClean.IsEnabled = $false; $BtnAll.IsEnabled = $false
    $Status.Text = 'Scanning caches...'
}

# ============================================================ PURGE SCAN ======
function Start-PurgeScan {
    if (Test-JobRunning 'purge') { return }
    $PRows.Clear(); Update-Total

    $started = Start-BackgroundJob -Name 'purge' `
        -Vars @{ Roots = Get-FixedDriveRoot; White = $script:White } -Script @'
. (Join-Path $SrcDir 'Burrow.Core.ps1')
. (Join-Path $SrcDir 'Burrow.Walk.ps1')
$script:White = $White
Find-BuildArtifacts -Roots $Roots -Results $Sync.Results -Progress $Sync
'@ -OnItem {
        param($r)
        $row = New-Object BurrowUi.PurgeRow
        $row.Kind = $r.Kind; $row.Path = $r.Path; $row.Project = $r.Project
        $row.Name = "$($r.Kind): $($r.Project)"
        $row.Bytes = $r.Bytes; $row.SizeText = Format-Size $r.Bytes
        $row.Days = $r.Days
        $row.Age = if ($r.Days -le 1) { 'today' } elseif ($r.Days -lt 60) { "$($r.Days) days ago" }
                   else { '{0:N0} months ago' -f ($r.Days / 30) }
        $row.Detail = @(
            "$($r.Kind) build artifact   -   $(Format-Size $r.Bytes)",
            '', "FOLDER`n  $($r.Path)",
            "PROJECT`n  $($r.Project)",
            "PROOF THIS IS A REAL PROJECT`n  marker file: $(if($r.Marker){$r.Marker}else{'(none needed)'})",
            "  git: $(if ($r.GitChecked) { 'no tracked files inside' } else { 'not a repository, or git is not installed to check' })",
            "  keys, wallets, .env: $(if ($null -eq $r.ScanComplete) { 'not looked for - a dependency folder, downloaded by definition' }
                                     elseif ($r.ScanComplete) { "none among its $('{0:N0}' -f $r.Scanned) files" }
                                     else { "none in the first $('{0:N0}' -f $r.Scanned) files" })",
            '', "IF YOU DELETE IT`n  $($r.Note)",
            '', "LAST TOUCHED`n  $($r.Last.ToString('yyyy-MM-dd')) ($($r.Days) days ago)"
        ) -join "`n"
        $row.Add_PropertyChanged({ Update-Total })
        $PRows.Add($row)
    } -OnTick {
        param($job)
        $Status.Text = "Scanning $($job.Sync.Current) - found $($PRows.Count)"
    } -OnDone {
        param($job)
        Update-RowOrder $PRows
        $tot = ($PRows | Measure-Object Bytes -Sum).Sum
        $prot = [int]$job.Sync.Protected
        $Status.Text = if ($job.Failed) { "Project scan failed: $($job.Failed)" }
                       else { "$($PRows.Count) artifact folders, $(Format-Size $tot) total. Largest first." +
                              $(if ($prot) { "  $prot more held back: Git tracks files inside, or they hold keys, wallets or .env files." } else { '' }) }
        $BtnPScan.IsEnabled = $true; $BtnPurge.IsEnabled = $true
        Write-BurrowLog "PURGE scan: $($PRows.Count) folders, $(Format-Size $tot)"
    }
    if (-not $started) { return }
    $BtnPScan.IsEnabled = $false; $BtnPurge.IsEnabled = $false
    $Status.Text = 'Scanning for project build artifacts...'
}

# ========================================================= BIG FILE SCAN ======
function Start-FileScan {
    if (Test-JobRunning 'files') { return }
    $FRows.Clear(); Update-Total
    $min = if ($RbSize0.IsChecked) { 100MB } elseif ($RbSize2.IsChecked) { 1GB } elseif ($RbSize3.IsChecked) { 5GB } else { 500MB }

    $started = Start-BackgroundJob -Name 'files' -IntervalMs 250 `
        -Vars @{ Roots = Get-FixedDriveRoot; White = $script:White; MinBytes = [int64]$min } -Script @'
. (Join-Path $SrcDir 'Burrow.Core.ps1')
. (Join-Path $SrcDir 'Burrow.Walk.ps1')
$script:White = $White
Find-BigFiles -Roots $Roots -MinBytes $MinBytes -Results $Sync.Results -Progress $Sync
'@ -OnItem {
        param($r)
        $row = New-Object BurrowUi.FileRow
        $row.Path = $r.Path; $row.Name = $r.Name; $row.Folder = $r.Folder
        $row.Bytes = $r.Bytes; $row.SizeText = Format-Size $r.Bytes
        $row.Modified = $r.Modified.ToString('yyyy-MM-dd')
        $days = [int]((Get-Date) - $r.Modified).TotalDays
        $row.Detail = @(
            "$($r.Name)   -   $(Format-Size $r.Bytes)",
            '', "FULL PATH`n  $($r.Path)",
            '', "LAST MODIFIED`n  $($r.Modified.ToString('yyyy-MM-dd HH:mm'))  ($days days ago)",
            '', 'Burrow does not judge these - it only reports size. Check what it is before deleting.'
        ) -join "`n"
        $row.Add_PropertyChanged({ Update-Total })
        $FRows.Add($row)
    } -OnTick {
        param($job)
        $Status.Text = "Scanning $($job.Sync.Current) - $($FRows.Count) files found"
    } -OnDone {
        param($job)
        Update-RowOrder $FRows
        $Status.Text = if ($job.Failed) { "File scan failed: $($job.Failed)" }
                       else { "$($FRows.Count) files, $(Format-Size (($FRows | Measure-Object Bytes -Sum).Sum)) total. Largest first." }
        $BtnFScan.IsEnabled = $true; $BtnFDel.IsEnabled = $true
        Write-BurrowLog "FILE scan: $($FRows.Count) files"
    }
    if (-not $started) { return }
    # Delete stays off while scanning: its rescan would otherwise land on this one.
    $BtnFScan.IsEnabled = $false; $BtnFDel.IsEnabled = $false
    $Status.Text = "Looking for files over $(Format-Size $min)..."
}

# ============================================================== APP SCAN ======
function Start-AppScan {
    if (Test-JobRunning 'apps') { return }
    $ARows.Clear(); Update-Total

    $started = Start-BackgroundJob -Name 'apps' -Vars @{} -Script @'
. (Join-Path $SrcDir 'Burrow.Core.ps1')
. (Join-Path $SrcDir 'Burrow.Apps.ps1')
Get-InstalledApps -Results $Sync.Results -Progress $Sync
'@ -OnItem {
        param($r)
        $row = New-Object BurrowUi.AppRow
        $row.Name = $r.Name; $row.Publisher = $r.Publisher; $row.Bytes = $r.Bytes
        $row.SizeText = Format-Size $r.Bytes
        $row.Location = $r.Location; $row.Uninstall = $r.Uninstall; $row.RegPath = $r.RegPath
        $row.Installed = if ($r.InstallDate -match '^(\d{4})(\d{2})(\d{2})$') { "$($Matches[1])-$($Matches[2])-$($Matches[3])" }
                         elseif ($r.InstallDate) { "$($r.InstallDate)" } else { '-' }
        $row.Detail = @(
            "$($r.Name)  $($r.Version)   -   $(Format-Size $r.Bytes)",
            "by $($r.Publisher)",
            '', "INSTALL LOCATION`n  $(if($r.Location){$r.Location}else{'(not recorded by the installer)'})",
            '', "UNINSTALLER`n  $(if($r.Uninstall){$r.Uninstall}else{'(none registered)'})",
            "  silent switch available: $(if($r.Quiet){'yes'}else{'no - its window will appear'})",
            '', 'Burrow runs the vendor uninstaller, then "Find leftovers" searches for what it left behind.'
        ) -join "`n"
        $row.Add_PropertyChanged({ Update-Total })
        $ARows.Add($row)
    } -OnTick {
        param($job)
        $Status.Text = "Reading: $($job.Sync.Current)"
    } -OnDone {
        param($job)
        Update-RowOrder $ARows
        $Status.Text = if ($job.Failed) { "App scan failed: $($job.Failed)" }
                       else { "$($ARows.Count) applications, largest first." }
        $BtnAScan.IsEnabled = $true; $BtnAUnin.IsEnabled = $true
        Write-BurrowLog "APP scan: $($ARows.Count) apps"
    }
    if (-not $started) { return }
    $BtnAScan.IsEnabled = $false; $BtnAUnin.IsEnabled = $false
    $Status.Text = 'Reading installed applications...'
}

# =============================================================== EXPLORE ======
$script:ExploreCache   = @{}
$script:ExplorePathNow = $null
$script:KnownIndex     = $null

function Get-KnownIndex {
    if ($null -eq $script:KnownIndex) { $script:KnownIndex = @(Get-KnownLocationIndex (Get-Targets)) }
    $script:KnownIndex
}

function Add-ExploreRow {
    param($r)
    $row = New-Object BurrowUi.ExploreRow
    $row.Path = $r.Path; $row.IsDir = $r.IsDir; $row.Reparse = $r.Reparse
    $row.Name = if ($r.IsDir) { "$($r.Name)\" } else { $r.Name }
    $row.Bytes = $r.Bytes
    $row.SizeText = if ($r.Reparse -and $r.IsDir) { 'link' } else { Format-Size $r.Bytes }
    $row.Modified = $r.Modified.ToString('yyyy-MM-dd')
    $known = Find-KnownLocation $r.Path (Get-KnownIndex)
    $row.Known = if ($known) { $known.Label } else { '' }

    $d = New-Object System.Text.StringBuilder
    [void]$d.AppendLine("$($row.Name)   -   $($row.SizeText)")
    [void]$d.AppendLine(); [void]$d.AppendLine('FULL PATH'); [void]$d.AppendLine("  $($r.Path)")
    [void]$d.AppendLine(); [void]$d.AppendLine('LAST MODIFIED'); [void]$d.AppendLine("  $($r.Modified.ToString('yyyy-MM-dd HH:mm'))")
    if ($known -and -not $known.Contains) {
        $k = $known.Entries[0]
        [void]$d.AppendLine(); [void]$d.AppendLine('BURROW KNOWS THIS')
        [void]$d.AppendLine("  $($k.Name) - $($k.Note)")
        if (-not $k.System -and $k.Risk -notin 'manual', 'blocked') {
            [void]$d.AppendLine('  The Clean tab handles it safely - prefer that to deleting it here.')
        }
    } elseif ($known) {
        [void]$d.AppendLine(); [void]$d.AppendLine('INSIDE, BURROW KNOWS')
        foreach ($k in ($known.Entries | Select-Object -First 6)) { [void]$d.AppendLine("  $($k.Name) - $($k.Note)") }
    }
    if ($r.Reparse) { [void]$d.AppendLine(); [void]$d.AppendLine('A link to somewhere else - not followed and not counted.') }
    if (Test-SystemOwnedPath $r.Path) {
        [void]$d.AppendLine(); [void]$d.AppendLine('Windows or an installed program owns this - Explore will not delete it. Remove programs from the Apps tab.')
    }
    $row.Detail = $d.ToString().TrimEnd()
    # Only a tick changes the selected total; Percent updates must not recount it.
    $row.Add_PropertyChanged({ param($s, $e) if ($e.PropertyName -eq 'Selected') { Update-Total } })
    $ERows.Add($row)
}

function Update-ExplorePercent {
    $total = [double](($ERows | Measure-Object Bytes -Sum).Sum)
    foreach ($r in $ERows) {
        $pc = if ($total -gt 0) { 100.0 * $r.Bytes / $total } else { 0 }
        $r.Percent = $pc
        $r.PercentText = if ($pc -ge 0.1) { '{0:N1}%' -f $pc } else { '' }
    }
}

function Get-ExploreSummary {
    $total = ($ERows | Measure-Object Bytes -Sum).Sum
    $top = $ERows | Select-Object -First 1
    $s = "$($script:ExplorePathNow): $(Format-Size $total) in $($ERows.Count) items."
    if ($top -and $top.Bytes -gt 0) { $s += "  Largest: $($top.Name) ($($top.SizeText))." }
    $s
}

# Shows a folder's contents, from cache when it has already been measured.
function Open-ExploreFolder {
    param([string]$Path, [switch]$Force)
    if (-not $Path) { return }
    $Path = if ($Path -match '^[A-Za-z]:\\?$') { $Path.Substring(0, 2) + '\' } else { $Path.TrimEnd('\') }
    if (-not [IO.Directory]::Exists($Path)) { $Status.Text = "Cannot open $Path"; return }

    Stop-BackgroundJob 'explore'
    $script:ExplorePathNow = $Path
    $ExplorePath.Text = $Path
    $ERows.Clear(); Update-Total
    $BtnEUp.IsEnabled = [bool][IO.Path]::GetDirectoryName($Path)

    $key = $Path.ToLower()
    if (-not $Force -and $script:ExploreCache.ContainsKey($key)) {
        foreach ($r in $script:ExploreCache[$key]) { Add-ExploreRow $r }
        Update-RowOrder $ERows; Update-ExplorePercent
        $Status.Text = Get-ExploreSummary
        return
    }

    $null = Start-BackgroundJob -Name 'explore' -Vars @{ Target = $Path } -Script @'
. (Join-Path $SrcDir 'Burrow.Core.ps1')
. (Join-Path $SrcDir 'Burrow.Explore.ps1')
Get-FolderUsage -Path $Target -Results $Sync.Results -Progress $Sync
'@ -OnItem {
        param($r)
        Add-ExploreRow $r
    } -OnTick {
        param($job)
        Update-ExplorePercent
        if ($job.Sync.Current) { $Status.Text = "Measuring $($job.Sync.Current)" }
    } -OnDone {
        param($job)
        Update-RowOrder $ERows; Update-ExplorePercent
        if ($job.Failed) { $Status.Text = "Cannot read $($job.Vars.Target): $($job.Failed)" }
        else {
            $script:ExploreCache[$job.Vars.Target.ToLower()] = @($job.Sync.Results)
            $Status.Text = Get-ExploreSummary
        }
        if ($script:ScreenshotPath -and $script:ShotExplore) { Request-Screenshot }
    }
    $Status.Text = "Measuring $Path ..."
}

# ============================================================ RISK LABEL ======
# The small printed label on a row: text, background, ink.
function Set-RiskBadge {
    param($Row, [string]$Risk)
    $b = switch ($Risk) {
        'safe'      { 'SAFE', '#FF3349FF', '#FFF4EEDC' }
        'slow'      { 'SLOW', '#FFF4EEDC', '#FF0A0A0B' }
        'stutter'   { 'STUTTER', '#FFFF4FD8', '#FF0A0A0B' }
        'caution'   { 'CAUTION', '#FFFF4FD8', '#FF0A0A0B' }
        'manual'    { 'BY HAND', '#FF1F1F24', '#FFA8A293' }
        'blocked'   { 'BLOCKED', '#FF1F1F24', '#FF6F6B62' }
        'admin'     { 'ADMIN', '#FF1F1F24', '#FFA8A293' }
        'recycle'   { 'RECYCLE BIN', '#FF3349FF', '#FFF4EEDC' }
        'permanent' { 'PERMANENT', '#FFFF4FD8', '#FF0A0A0B' }
        'restored'  { 'PUT BACK', '#FFF4EEDC', '#FF0A0A0B' }
        default     { "$Risk".ToUpper(), '#FF1F1F24', '#FFA8A293' }
    }
    $Row.RiskText = $b[0]; $Row.RiskBg = $b[1]; $Row.RiskFg = $b[2]
}

# ================================================================ HEALTH ======
<#
    One background runspace takes a snapshot every two seconds while the Health
    tab is showing (and Live is on), and sleeps otherwise. The window only reads
    the latest snapshot - it never waits on WMI itself.
#>
$script:Health = $null
$script:HealthScript = @'
. (Join-Path $SrcDir 'Burrow.Core.ps1')
. (Join-Path $SrcDir 'Burrow.Health.ps1')
$lastDisk = [datetime]::MinValue
while (-not $Sync.Stop) {
    $Sync.Snap = Get-SystemSnapshot
    $Sync.Once = $false
    $Sync.Seq++
    # Physical-disk health is slow to read and changes rarely.
    if (((Get-Date) - $lastDisk).TotalSeconds -ge 60) { $Sync.Disks = @(Get-DiskHealth); $lastDisk = Get-Date; $Sync.Seq++ }
    for ($i = 0; $i -lt 20 -and -not $Sync.Stop -and -not $Sync.Once; $i++) { Start-Sleep -Milliseconds 100 }
    while ($Sync.Paused -and -not $Sync.Once -and -not $Sync.Stop) { Start-Sleep -Milliseconds 150 }
}
'@

function Start-HealthMonitor {
    if ($script:Health) { Set-HealthPaused; return }
    $sync = [hashtable]::Synchronized(@{ Stop = $false; Paused = $false; Once = $false; Snap = $null; Disks = @(); Seq = 0 })
    $rs = New-BgRunspace @{ Sync = $sync; SrcDir = $script:SrcDir }
    $ps = [powershell]::Create(); $ps.Runspace = $rs
    [void]$ps.AddScript($script:HealthScript)
    $timer = New-Object System.Windows.Threading.DispatcherTimer
    $timer.Interval = [TimeSpan]::FromMilliseconds(400)
    $timer.Add_Tick({
        $h = $script:Health
        if (-not $h -or $h.Sync.Seq -eq $h.Shown) { return }
        $h.Shown = $h.Sync.Seq
        try { Update-HealthView } catch { Write-BurrowLog "health view failed: $_" 'WARN' }
    })
    $script:Health = @{ Sync = $sync; PS = $ps; RS = $rs; Timer = $timer; Shown = 0 }
    $script:Health.Handle = $ps.BeginInvoke()
    $timer.Start()
    $Status.Text = 'Reading this machine...'
}

function Set-HealthPaused {
    if (-not $script:Health) { return }
    $script:Health.Sync.Paused = -not (($Tabs.SelectedItem -eq $TabHealth) -and [bool]$ChkLive.IsChecked)
}

function Request-HealthRefresh {
    if (-not $script:Health) { Start-HealthMonitor; return }
    $script:Health.Sync.Once = $true
}

function Stop-HealthMonitor {
    if (-not $script:Health) { return }
    $script:Health.Sync.Stop = $true
    $script:Health.Timer.Stop()
}

function Format-Rate {
    param([double]$Bps)
    if ($Bps -lt 1KB) { return '0 KB/s' }
    "$(Format-Size $Bps)/s"
}

function Format-Uptime {
    param([TimeSpan]$T)
    if ($T.TotalDays -ge 1) { '{0}d {1}h' -f [int][math]::Floor($T.TotalDays), $T.Hours }
    else { '{0}h {1}m' -f $T.Hours, $T.Minutes }
}

function New-ListRow {
    param([string]$Name, [string]$Value, [double]$Percent = 0, [string]$Bar = '#FFF4EEDC')
    $r = New-Object BurrowUi.ListRow
    $r.Name = $Name; $r.Value = $Value; $r.Percent = $Percent; $r.Bar = $Bar
    $r
}

function Update-HealthView {
    $s = $script:Health.Sync.Snap
    if (-not $s) { return }
    $disks = @($script:Health.Sync.Disks)
    $score = Get-HealthScore $s $disks
    $HScore.Text = "$($score.Score)"
    $HScoreSub.Text = if ($score.Reasons) { $score.Reasons[0].ToUpper() } else { 'NOTHING NEEDS ATTENTION' }
    $ScoreTile.ToolTip = if ($score.Reasons) { "WHAT COSTS POINTS`n" + (($score.Reasons | ForEach-Object { "  - $_" }) -join "`n") }
                         else { 'Nothing costs points right now: room to spare on the system drive, healthy disks, memory and CPU not maxed out, restarted recently.' }

    $HCpu.Text = '{0:N0}%' -f $s.CpuPct
    $HCpuSub.Text = "$($s.Cores) LOGICAL CORES"
    $HMem.Text = '{0:N0}%' -f $s.MemPct
    $HMemSub.Text = "$(Format-Size $s.MemUsed) OF $(Format-Size $s.MemTotal)"
    $HDisk.Text = Format-Rate ($s.DiskReadBps + $s.DiskWriteBps)
    $HDiskSub.Text = "READ $(Format-Rate $s.DiskReadBps)  WRITE $(Format-Rate $s.DiskWriteBps)"
    $HNet.Text = Format-Rate $s.NetDownBps
    $HNetSub.Text = "DOWN  /  UP $(Format-Rate $s.NetUpBps)"
    $HUp.Text = Format-Uptime $s.Uptime
    $HUpSub.Text = 'SINCE ' + ((Get-Date) - $s.Uptime).ToString('dd MMM HH:mm', [Globalization.CultureInfo]::InvariantCulture).ToUpper()

    $HDrives.ItemsSource = @(foreach ($d in $s.Drives) {
        if (-not $d.Total) { continue }
        $free = $d.Free / $d.Total
        New-ListRow -Name ("{0}  {1}" -f $d.Name, $d.Label) -Value "$(Format-Size $d.Free) FREE / $(Format-Size $d.Total)" `
            -Percent (100 * (1 - $free)) -Bar $(if ($free -lt 0.10) { '#FFFF4FD8' } else { '#FFF4EEDC' })
    })
    $HDiskHealth.Text = (@($disks | ForEach-Object {
        $extra = @()
        if ($null -ne $_.Wear) { $extra += "$($_.Wear)% worn" }
        if ($_.TempC) { $extra += "$($_.TempC) C" }
        "{0}: {1}{2}" -f $_.Name, $_.Health, $(if ($extra) { ', ' + ($extra -join ', ') } else { '' })
    })) -join "`n"
    $w = @($s.TopWriters | ForEach-Object { New-ListRow $_.Name (Format-Rate $_.Value) })
    $HWriters.ItemsSource = if ($w) { $w } else { @(New-ListRow 'nothing is writing' '-') }
    $HMemTop.ItemsSource = @($s.TopMemory | ForEach-Object { New-ListRow $_.Name (Format-Size $_.Value) })
    if ($Tabs.SelectedItem -eq $TabHealth -and -not (Test-JobRunning 'maint')) {
        $Status.Text = "Health $($score.Score)/100 - read at $($s.Taken.ToString('HH:mm:ss'))$(if (-not $ChkLive.IsChecked) { ' (live updates paused)' })"
    }
}

# =============================================================== HISTORY ======
$script:RunNames = @{ 'clean' = 'Clean'; 'explore' = 'Explore'; 'purge' = 'Purge'; 'files' = 'Big files'
                      'leftovers' = 'Leftovers'; 'cli-clean' = 'Clean (command line)' }

function Update-History {
    $HRows.Clear()
    $runs = @(Get-BurrowRun)
    foreach ($r in $runs) {
        $row = New-Object BurrowUi.HistoryRow
        $row.Id = $r.Id
        $started = [datetime]$r.Started
        $row.When = $started.ToString('yyyy-MM-dd  HH:mm')
        $row.Action = if ($script:RunNames[$r.Tab]) { $script:RunNames[$r.Tab] } else { "$($r.Tab)" }
        $row.Items = [int]$r.Items; $row.ItemsText = '{0:N0}' -f $row.Items
        $row.Bytes = [int64]$r.Bytes; $row.SizeText = Format-Size $row.Bytes
        $row.Restorable = ($r.Mode -eq 'recycle' -and -not $r.Restored -and $row.Items -gt 0)
        Set-RiskBadge $row $(if ($r.Restored) { 'restored' } elseif ($r.Mode -eq 'recycle') { 'recycle' } else { 'permanent' })
        $row.Status = if ($r.Restored) { 'put back where it came from' }
                      elseif ($r.Mode -ne 'recycle') { 'deleted permanently - cannot be undone' }
                      elseif ($row.Items -eq 0) { 'nothing was removed' }
                      else { 'can be put back while it is still in the Recycle Bin' }
        $targets = @($r.Targets | Where-Object { $_ })
        $lines = @("$($row.Action)   -   $($row.SizeText) in $($row.ItemsText) item(s)",
                   "run $($r.Id), $($started.ToString('yyyy-MM-dd HH:mm:ss'))", '', 'WHAT IT COVERED')
        $lines += @($targets | Select-Object -First 10 | ForEach-Object { "  $_" })
        if ($targets.Count -gt 10) { $lines += "  ... and $($targets.Count - 10) more" }
        $lines += @('', 'JOURNAL - every item removed, one per line (double-click the row to open it)',
                    "  $(Join-Path (Get-JournalDir) "$($r.Id).txt")", '')
        $lines += if ($row.Restorable) { 'Putting it back moves every item from the Recycle Bin to where it was, and never overwrites anything that exists there now.' }
                  elseif ($r.Restored) { 'Already put back.' }
                  else { 'Deleted permanently, so there is nothing to put back.' }
        $row.Detail = $lines -join "`n"
        $HRows.Add($row)
    }
    $total = [int64](($runs | Measure-Object Bytes -Sum).Sum)
    $open = @($HRows | Where-Object Restorable).Count
    $HistSummary.Text = if ($runs) { "{0} removed in {1} run(s). {2} can still be put back: click one, then PUT THIS RUN BACK." -f (Format-Size $total), $runs.Count, $open }
                        else { 'No runs yet. Everything Burrow removes is recorded here, and Recycle Bin runs can be undone.' }
    if ($Tabs.SelectedItem -eq $TabHistory) { $Status.Text = "History: $($runs.Count) run(s), recorded in $(Get-JournalDir)" }
}
