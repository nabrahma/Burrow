<#
    Explore: where did the space go?

    Sizes everything directly inside a folder, largest first, so you can walk
    down from a drive to whatever is eating it. Every row is checked against what
    Burrow already knows - the Clean targets, plus Windows' own big files - so a
    folder is not just "10 GB" but "10 GB: your WSL disk, and here is how to move it".

    Needs Burrow.Core.ps1, and Burrow.Targets.ps1 for recognition.
#>

# Appends one object per child of Path to Results: files first (their size is
# already in the directory listing, so they are free), then each folder as it is
# measured. Junctions are listed but never followed or counted.
function Get-FolderUsage {
    param([string]$Path, [System.Collections.IList]$Results, [hashtable]$Progress = @{})
    $di = [IO.DirectoryInfo]::new($Path)
    $entries = @($di.EnumerateFileSystemInfos())
    $isDir = [IO.FileAttributes]::Directory
    $reparse = [IO.FileAttributes]::ReparsePoint

    foreach ($e in ($entries | Where-Object { -not ($_.Attributes -band $isDir) })) {
        [void]$Results.Add([pscustomobject]@{
            Path = $e.FullName; Name = $e.Name; IsDir = $false; Reparse = [bool]($e.Attributes -band $reparse)
            Bytes = [int64]$e.Length; Modified = $e.LastWriteTime })
    }
    foreach ($e in ($entries | Where-Object { $_.Attributes -band $isDir })) {
        $Progress.Current = $e.FullName
        $isLink = [bool]($e.Attributes -band $reparse)
        [void]$Results.Add([pscustomobject]@{
            Path = $e.FullName; Name = $e.Name; IsDir = $true; Reparse = $isLink
            Bytes = $(if ($isLink) { [int64]0 } else { Get-TreeBytes $e.FullName }); Modified = $e.LastWriteTime })
    }
}

# Windows' own space users, which no Clean target covers. Labels only: Explore
# refuses to delete any of them.
function Get-SystemLocationNote {
    $SD = $env:SystemDrive; $W = $env:SystemRoot
    @(
        @{ Path = "$SD\pagefile.sys"; Name = 'Page file'
           Note = 'Virtual memory, managed by Windows. Move or cap it in System Properties > Advanced > Performance > Virtual memory.' }
        @{ Path = "$SD\swapfile.sys"; Name = 'Swap file'; Note = 'Used by Store apps. Managed by Windows alongside the page file.' }
        @{ Path = "$SD\hiberfil.sys"; Name = 'Hibernation file'
           Note = 'powercfg /h /type reduced roughly halves it; powercfg /h off removes it (Administrator).' }
        @{ Path = "$SD\System Volume Information"; Name = 'Restore points'
           Note = 'System Restore snapshots. Cap them in System Properties > System Protection > Configure.' }
        @{ Path = "$SD\`$Recycle.Bin"; Name = 'Recycle Bin'; Note = 'Empty it from the Clean tab.' }
        @{ Path = "$SD\Windows.old"; Name = 'Previous Windows'
           Note = 'Left by a Windows upgrade. Settings > System > Storage > Temporary files > Previous Windows installation.' }
        @{ Path = "$SD\`$WinREAgent"; Name = 'Recovery update scratch'; Note = 'Leftover from a recovery-environment update. Disk Cleanup removes it.' }
        @{ Path = "$W\WinSxS"; Name = 'Component store'
           Note = 'Mostly hard links to live system files, so it is smaller than it looks. Reclaim the rest with tools\WinSxS Cleanup.' }
    )
}

# A flat list of every location Burrow can name, built once per session.
function Get-KnownLocationIndex {
    param([object[]]$Targets)
    $idx = New-Object System.Collections.Generic.List[object]
    foreach ($t in $Targets) {
        # DriverStore needs pnputil (slow) and the Recycle Bin is not a path.
        if ($t.Kind -in 'DriverStore', 'RecycleBin') { continue }
        $paths = @()
        try { $paths = @(Resolve-TargetPaths $t) } catch { }
        foreach ($p in $paths) {
            $idx.Add([pscustomobject]@{ Path = $p.TrimEnd('\').ToLower(); Name = $t.Name; Note = $t.Note; Risk = $t.Risk; System = $false })
        }
    }
    foreach ($s in Get-SystemLocationNote) {
        $idx.Add([pscustomobject]@{ Path = $s.Path.TrimEnd('\').ToLower(); Name = $s.Name; Note = $s.Note; Risk = 'manual'; System = $true })
    }
    $idx
}

<#
    What Burrow knows about Path: the location it is (or sits inside), or the
    known locations inside it. Returns $null for a path Burrow knows nothing about.
#>
function Find-KnownLocation {
    param([string]$Path, [object[]]$Index)
    $p = $Path.TrimEnd('\').ToLower()
    $self = $Index | Where-Object { $p -eq $_.Path -or $p.StartsWith("$($_.Path)\") } | Select-Object -First 1
    if ($self) {
        return [pscustomobject]@{ Label = $self.Name; Contains = $false; Entries = @($self) }
    }
    $inner = @($Index | Where-Object { $_.Path.StartsWith("$p\") })
    if (-not $inner) { return $null }
    $names = @($inner | ForEach-Object { $_.Name } | Select-Object -Unique)
    $label = ($names | Select-Object -First 2) -join ', '
    if ($names.Count -gt 2) { $label += " +$($names.Count - 2) more" }
    [pscustomobject]@{ Label = "has: $label"; Contains = $true; Entries = $inner }
}

# Windows and installed programs own these. Explore lists them but will not
# delete them: removing a program's folder by hand is how uninstalls break.
function Test-SystemOwnedPath {
    param([string]$Path)
    $p = $Path.TrimEnd('\').ToLower()
    $SD = $env:SystemDrive.ToLower()
    foreach ($f in 'pagefile.sys', 'hiberfil.sys', 'swapfile.sys', 'dumpstack.log', 'dumpstack.log.tmp') {
        if ($p -eq "$SD\$f") { return $true }
    }
    $roots = @($env:SystemRoot, $env:ProgramFiles, ${env:ProgramFiles(x86)}, $env:ProgramW6432,
               "$SD\System Volume Information", "$SD\`$Recycle.Bin", "$SD\Recovery", "$SD\Boot",
               "$SD\`$WinREAgent", "$SD\`$Windows.~BT", "$SD\`$Windows.~WS")
    foreach ($r in ($roots | Where-Object { $_ })) {
        $r = $r.TrimEnd('\').ToLower()
        if ($p -eq $r -or $p.StartsWith("$r\")) { return $true }
    }
    $false
}
