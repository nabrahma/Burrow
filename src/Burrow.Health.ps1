<#
    Health: what the machine is doing right now, and a short list of
    maintenance jobs that are genuinely safe.

    Deliberately absent: "RAM boosters" that empty working sets (Windows
    immediately pages it all back in, so everything gets slower), registry
    "cleaners", Prefetch wiping, and defragmenting SSDs. Each of those makes a
    Windows PC slower or less stable, and each is refused by the guard anyway.

    Counters come from CIM's Win32_PerfFormattedData classes, which have the same
    names on every language of Windows (the PerformanceCounter names do not).
    Needs Burrow.Core.ps1.
#>

# One reading of everything the Health tab shows. Takes about a second, so the
# window calls it from a background runspace.
function Get-SystemSnapshot {
    $s = [pscustomobject]@{
        Taken = Get-Date; CpuPct = 0.0; MemTotal = [int64]0; MemUsed = [int64]0; MemPct = 0.0
        DiskReadBps = 0.0; DiskWriteBps = 0.0; NetDownBps = 0.0; NetUpBps = 0.0; Uptime = [TimeSpan]::Zero
        Drives = @(); TopWriters = @(); TopMemory = @(); Cores = [Environment]::ProcessorCount
    }
    try {
        $cpu = Get-CimInstance Win32_PerfFormattedData_PerfOS_Processor -Filter "Name='_Total'" -ErrorAction Stop
        $s.CpuPct = [double]$cpu.PercentProcessorTime
    } catch { }
    try {
        $os = Get-CimInstance Win32_OperatingSystem -ErrorAction Stop
        $s.MemTotal = [int64]$os.TotalVisibleMemorySize * 1KB
        $s.MemUsed  = $s.MemTotal - [int64]$os.FreePhysicalMemory * 1KB
        $s.MemPct   = if ($s.MemTotal) { 100.0 * $s.MemUsed / $s.MemTotal } else { 0 }
        $s.Uptime   = (Get-Date) - $os.LastBootUpTime
    } catch { }
    try {
        $d = Get-CimInstance Win32_PerfFormattedData_PerfDisk_PhysicalDisk -Filter "Name='_Total'" -ErrorAction Stop
        $s.DiskReadBps = [double]$d.DiskReadBytesPersec; $s.DiskWriteBps = [double]$d.DiskWriteBytesPersec
    } catch { }
    try {
        $n = @(Get-CimInstance Win32_PerfFormattedData_Tcpip_NetworkInterface -ErrorAction Stop)
        $s.NetDownBps = [double](($n | Measure-Object BytesReceivedPersec -Sum).Sum)
        $s.NetUpBps   = [double](($n | Measure-Object BytesSentPersec -Sum).Sum)
    } catch { }
    try {
        $s.Drives = @(Get-CimInstance Win32_LogicalDisk -Filter 'DriveType=3' -ErrorAction Stop | ForEach-Object {
            [pscustomobject]@{ Name = $_.DeviceID; Label = $_.VolumeName; Free = [int64]$_.FreeSpace; Total = [int64]$_.Size } })
    } catch { }
    try {
        $procs = @(Get-CimInstance Win32_PerfFormattedData_PerfProc_Process -ErrorAction Stop |
                   Where-Object { $_.Name -notin '_Total', 'Idle' -and $_.IDProcess -ne 0 })
        $s.TopWriters = @($procs | Where-Object { $_.IOWriteBytesPersec -gt 0 } | Sort-Object IOWriteBytesPersec -Descending |
            Select-Object -First 6 | ForEach-Object { [pscustomobject]@{ Name = ($_.Name -replace '#\d+$', ''); Pid = $_.IDProcess; Value = [double]$_.IOWriteBytesPersec } })
        $s.TopMemory = @($procs | Sort-Object WorkingSetPrivate -Descending |
            Select-Object -First 6 | ForEach-Object { [pscustomobject]@{ Name = ($_.Name -replace '#\d+$', ''); Pid = $_.IDProcess; Value = [double]$_.WorkingSetPrivate } })
    } catch { }
    $s
}

# Physical disks, with wear and temperature when Windows will tell us (that part
# usually needs Administrator).
function Get-DiskHealth {
    $out = @()
    try {
        foreach ($pd in (Get-PhysicalDisk -ErrorAction Stop)) {
            $rel = $null
            try { $rel = $pd | Get-StorageReliabilityCounter -ErrorAction Stop } catch { }
            $out += [pscustomobject]@{
                Name = $pd.FriendlyName; Media = "$($pd.MediaType)"; Size = [int64]$pd.Size
                Health = "$($pd.HealthStatus)"; Status = "$($pd.OperationalStatus)"
                Wear = $(if ($rel -and $null -ne $rel.Wear) { [int]$rel.Wear } else { $null })
                TempC = $(if ($rel -and $rel.Temperature) { [int]$rel.Temperature } else { $null })
            }
        }
    } catch { }
    $out
}

<#
    0-100, with the reasons that cost points, most important first. Simple on
    purpose: every deduction is something the user can understand and act on.
#>
function Get-HealthScore {
    param($Snapshot, [object[]]$Disks = @())
    $score = 100; $why = New-Object System.Collections.Generic.List[string]
    $sys = $Snapshot.Drives | Where-Object { $_.Name -eq $env:SystemDrive } | Select-Object -First 1
    if ($sys -and $sys.Total) {
        $freePct = 100.0 * $sys.Free / $sys.Total
        if ($freePct -lt 5)      { $score -= 40; $why.Add(("{0} is {1:N0}% full - Windows needs room for updates and the page file" -f $sys.Name, (100 - $freePct))) }
        elseif ($freePct -lt 10) { $score -= 25; $why.Add(("{0} is {1:N0}% full" -f $sys.Name, (100 - $freePct))) }
        elseif ($freePct -lt 20) { $score -= 10; $why.Add(("{0} is {1:N0}% full" -f $sys.Name, (100 - $freePct))) }
    }
    foreach ($d in $Disks) {
        if ($d.Health -and $d.Health -ne 'Healthy') { $score -= 35; $why.Add("disk '$($d.Name)' reports $($d.Health) - back it up") }
        elseif ($null -ne $d.Wear -and $d.Wear -ge 90) { $score -= 20; $why.Add("SSD '$($d.Name)' is $($d.Wear)% worn") }
    }
    if ($Snapshot.MemPct -ge 90) { $score -= 15; $why.Add(("memory is {0:N0}% used" -f $Snapshot.MemPct)) }
    if ($Snapshot.CpuPct -ge 90) { $score -= 10; $why.Add(("CPU is {0:N0}% busy" -f $Snapshot.CpuPct)) }
    if ($Snapshot.Uptime.TotalDays -ge 14) { $score -= 5; $why.Add(("no restart for {0:N0} days - updates may be waiting" -f $Snapshot.Uptime.TotalDays)) }
    [pscustomobject]@{ Score = [math]::Max(0, $score); Reasons = $why.ToArray() }
}

# ============================================================= MAINTENANCE ====
# Each Run names a function, so it can execute on a background runspace (a
# scriptblock would be bound to the window's thread). Each returns one line.
function Get-MaintenanceTasks {
    @(
        @{ Id = 'dns'; Name = 'Flush DNS cache'; Risk = 'safe'; Admin = $false; Run = 'Invoke-FlushDns'
           What = 'Forgets the website addresses Windows has cached.'
           Impact = 'Nothing visible. Fixes sites that moved or VPN and hosts-file changes that do not take. The cache refills as you browse.'
           Preview = 'runs: ipconfig /flushdns' }
        @{ Id = 'icons'; Name = 'Refresh icon cache'; Risk = 'safe'; Admin = $false; Run = 'Invoke-RefreshIcons'
           What = 'Asks Windows to redraw icons from scratch.'
           Impact = 'Fixes blank or wrong icons. Nothing is deleted.'
           Preview = 'runs: ie4uinit.exe -show' }
        @{ Id = 'trim'; Name = 'Re-TRIM SSDs'; Risk = 'safe'; Admin = $true; Run = 'Invoke-ReTrim'
           What = 'Tells each SSD which blocks are free - the job Windows schedules weekly.'
           Impact = 'Can restore write speed on a full or busy SSD. Hard drives are skipped: this never defragments.'
           Preview = 'runs: Optimize-Volume -ReTrim on each SSD volume' }
        @{ Id = 'disks'; Name = 'Check disk health'; Risk = 'safe'; Admin = $false; Run = 'Invoke-DiskHealthCheck'
           What = 'Reads each drive''s own health report (and wear, as Administrator).'
           Impact = 'Read-only. A drive reporting trouble should be backed up first, cleaned later.'
           Preview = 'reads: Get-PhysicalDisk, Get-StorageReliabilityCounter' }
        @{ Id = 'winsxs'; Name = 'Clean up Windows components'; Risk = 'slow'; Admin = $true; Run = 'Invoke-ComponentCleanup'
           What = 'Removes superseded copies of Windows system files with DISM.'
           Impact = 'Takes 10-20 minutes in its own window; do not interrupt it. Installed updates stay uninstallable.'
           Preview = 'opens tools\WinSxS Cleanup - RUN.cmd (DISM /StartComponentCleanup)' }
        @{ Id = 'explorer'; Name = 'Restart Windows Explorer'; Risk = 'caution'; Admin = $false; Run = 'Invoke-RestartExplorer'
           What = 'Restarts the taskbar, Start menu and File Explorer.'
           Impact = 'Fixes a frozen taskbar or Start menu. Open File Explorer windows close.'
           Preview = 'stops and restarts explorer.exe' }
    )
}

function Invoke-FlushDns {
    $o = & ipconfig.exe /flushdns 2>&1 | Out-String
    $global:LASTEXITCODE = 0
    if ($o -match 'Successfully|flushed') { 'DNS cache flushed.' } else { "ipconfig said: $(($o -replace '\s+', ' ').Trim())" }
}

function Invoke-RefreshIcons {
    $exe = Join-Path $env:SystemRoot 'System32\ie4uinit.exe'
    if (-not (Test-Path -LiteralPath $exe)) { return 'Skipped: ie4uinit.exe is not available on this Windows.' }
    Start-Process $exe -ArgumentList '-show' -Wait -WindowStyle Hidden
    'Icon cache refresh requested. Icons redraw over the next few seconds.'
}

function Invoke-ReTrim {
    if (-not (Test-IsAdmin)) { return 'Skipped: needs Administrator - relaunch with "Burrow (Admin)".' }
    $done = @(); $skipped = @()
    foreach ($pd in (Get-PhysicalDisk -ErrorAction SilentlyContinue)) {
        $letters = @(Get-Partition -DiskNumber $pd.DeviceId -ErrorAction SilentlyContinue | Where-Object DriveLetter | ForEach-Object { $_.DriveLetter })
        if ("$($pd.MediaType)" -ne 'SSD') { $skipped += $letters | ForEach-Object { "$($_): not an SSD" }; continue }
        foreach ($l in $letters) {
            try { Optimize-Volume -DriveLetter $l -ReTrim -ErrorAction Stop; $done += "$($l):" }
            catch { $skipped += "$($l): $($_.Exception.Message)" }
        }
    }
    $msg = if ($done) { "Re-trimmed $($done -join ' ')." } else { 'No SSD volumes were re-trimmed.' }
    if ($skipped) { $msg += " Skipped $($skipped -join '; ')." }
    $msg
}

function Invoke-DiskHealthCheck {
    $d = @(Get-DiskHealth)
    if (-not $d) { return 'Windows did not report any physical disks.' }
    ($d | ForEach-Object {
        $extra = @()
        if ($null -ne $_.Wear) { $extra += "$($_.Wear)% worn" }
        if ($_.TempC) { $extra += "$($_.TempC) C" }
        "{0} ({1}, {2}): {3}{4}" -f $_.Name, $_.Media, (Format-Size $_.Size), $_.Health,
            $(if ($extra) { ', ' + ($extra -join ', ') } else { '' })
    }) -join '  |  '
}

function Invoke-ComponentCleanup {
    $cmd = Join-Path (Split-Path -Parent $PSScriptRoot) 'tools\WinSxS Cleanup - RUN.cmd'
    if (-not (Test-Path -LiteralPath $cmd)) { return 'Skipped: tools\WinSxS Cleanup - RUN.cmd is missing.' }
    Start-Process -FilePath $cmd
    'Started in its own window. Approve the Administrator prompt and leave it to finish (10-20 min).'
}

function Invoke-RestartExplorer {
    Get-Process explorer -ErrorAction SilentlyContinue | Stop-Process -Force
    Start-Sleep -Seconds 2
    if (-not (Get-Process explorer -ErrorAction SilentlyContinue)) { Start-Process explorer.exe }
    'Explorer restarted.'
}
