<#
    Whole-drive scans for the Purge and Big files tabs.

    Both run on a background runspace and append to a results list the window
    drains on a timer, so they take an IList to add to rather than returning an
    array at the end. Progress is reported through a hashtable's Current key.

    Needs Burrow.Core.ps1 (Invoke-TreeWalk, Test-Whitelisted, Get-TreeBytes).
#>

# =========================================================== ARTIFACT RULES ===
# Each rule needs a marker file in the PARENT directory. Without that, a folder
# merely named "build" or "dist" - which could be hand-written source - would be
# eligible. The marker proves it is a real project of that kind.
$script:ArtifactRules = @(
    @{ Dir='node_modules'; Marker='package.json'; Kind='Node';   Note='npm/yarn/pnpm install restores it' }
    @{ Dir='.next';        Marker='package.json'; Kind='Next.js'; Note='next build regenerates it' }
    @{ Dir='.nuxt';        Marker='package.json'; Kind='Nuxt';    Note='nuxt build regenerates it' }
    @{ Dir='.svelte-kit';  Marker='package.json'; Kind='SvelteKit'; Note='vite dev / build regenerates it' }
    @{ Dir='.turbo';       Marker='package.json'; Kind='Turborepo'; Note='turbo cache - rebuilt on next run' }
    @{ Dir='.parcel-cache'; Marker='package.json'; Kind='Parcel'; Note='parcel cache - rebuilt on next build' }
    @{ Dir='dist';         Marker='package.json'; Kind='JS dist'; Note='your build script regenerates it' }
    @{ Dir='build';        Marker='package.json'; Kind='JS build'; Note='your build script regenerates it' }
    @{ Dir='out';          Marker='package.json'; Kind='JS out';  Note='your build script regenerates it' }
    @{ Dir='target';       Marker='Cargo.toml';   Kind='Rust';    Note='cargo build regenerates it' }
    @{ Dir='target';       Marker='pom.xml';      Kind='Maven';   Note='mvn package regenerates it' }
    @{ Dir='.venv';        Marker='requirements.txt'; Kind='Python venv'; Note='python -m venv + pip install -r requirements.txt' }
    @{ Dir='.venv';        Marker='pyproject.toml';   Kind='Python venv'; Note='recreate from pyproject.toml (uv sync / poetry install)' }
    @{ Dir='venv';         Marker='requirements.txt'; Kind='Python venv'; Note='python -m venv + pip install -r requirements.txt' }
    @{ Dir='venv';         Marker='pyproject.toml';   Kind='Python venv'; Note='recreate from pyproject.toml (uv sync / poetry install)' }
    @{ Dir='__pycache__';  Marker='';             Kind='Python';  Note='Python regenerates bytecode' }
    @{ Dir='.pytest_cache'; Marker='';            Kind='pytest';  Note='regenerated on next test run' }
    @{ Dir='.mypy_cache';  Marker='';             Kind='mypy';    Note='regenerated on next check' }
    @{ Dir='.ruff_cache';  Marker='';             Kind='ruff';    Note='regenerated on next lint' }
    @{ Dir='bin';          Marker='*.csproj';     Kind='.NET';    Note='dotnet build regenerates it' }
    @{ Dir='obj';          Marker='*.csproj';     Kind='.NET';    Note='dotnet build regenerates it' }
    @{ Dir='Library';      Marker='ProjectSettings'; Kind='Unity'; Note='Unity re-imports on next open - SLOW' }
    @{ Dir='Temp';         Marker='ProjectSettings'; Kind='Unity'; Note='Unity scratch' }
    @{ Dir='Intermediate'; Marker='*.uproject';   Kind='Unreal';  Note='Unreal rebuilds on next open - SLOW' }
    @{ Dir='DerivedDataCache'; Marker='*.uproject'; Kind='Unreal'; Note='Unreal rebuilds - SLOW' }
    @{ Dir='Saved';        Marker='*.uproject';   Kind='Unreal';  Note='logs/autosaves - check before purging' }
    @{ Dir='.godot';       Marker='project.godot'; Kind='Godot';  Note='Godot re-imports on next open' }
    @{ Dir='.gradle';      Marker='build.gradle'; Kind='Gradle';  Note='re-downloaded on next build' }
    @{ Dir='.gradle';      Marker='build.gradle.kts'; Kind='Gradle'; Note='re-downloaded on next build' }
    @{ Dir='.dart_tool';   Marker='pubspec.yaml'; Kind='Dart';    Note='dart pub get regenerates it' }
    @{ Dir='zig-cache';    Marker='build.zig';    Kind='Zig';     Note='zig build regenerates it' }
    @{ Dir='.zig-cache';   Marker='build.zig';    Kind='Zig';     Note='zig build regenerates it' }
)

# Directories never worth walking into at all. node_modules deliberately is NOT
# here: skipping it would hide the single biggest artifact type from the scan.
$script:WalkSkip = @('$recycle.bin','system volume information','windows','$windows.~bt',
                     'msdownld.tmp','winsxs','.git','.svn','.hg')

# Descend no further once inside one of these, whether or not a rule matched it.
# Without this the scan drowns in the thousands of tiny __pycache__ folders that
# live under site-packages, and takes minutes longer to do it.
$script:PruneAlways = @('node_modules','.venv','venv','site-packages','__pycache__')

# Artifacts smaller than this are noise, not disk space.
$script:MinArtifactBytes = 1MB

# Dependency folders: always rebuilt from a lockfile, and full of packages that
# ship test certificates - scanning them for keys would cry wolf every time.
$script:NoContentScan = @('node_modules', '.venv', 'venv', '__pycache__', '.pytest_cache', '.mypy_cache',
                          '.ruff_cache', '.gradle', '.dart_tool', '.parcel-cache', '.turbo')

# A rule fires only when its marker exists in the PARENT directory. That is what
# separates a generated "build" folder from a hand-written one.
function Test-ArtifactMarker {
    param([string]$Parent, [string]$Marker)
    if (-not $Marker) { return $true }
    try {
        if ($Marker.Contains('*')) { return [bool]([System.IO.Directory]::GetFiles($Parent, $Marker).Count) }
        return (Test-Path -LiteralPath (Join-Path $Parent $Marker))
    } catch { return $false }
}

# The working tree a folder belongs to, or $null. Cached per parent, because a
# whole-drive scan asks about the same handful of repositories over and over.
$script:GitRootCache = @{}
function Get-GitRoot {
    param([string]$Dir)
    $d = $Dir.TrimEnd('\')
    $walked = @()
    $root = $null
    while ($d) {
        if ($script:GitRootCache.ContainsKey($d)) { $root = $script:GitRootCache[$d]; break }
        $walked += $d
        if (Test-Path -LiteralPath (Join-Path $d '.git')) { $root = $d; break }
        $up = [IO.Path]::GetDirectoryName($d)
        if (-not $up -or $up -eq $d) { $root = $null; break }
        $d = $up
    }
    foreach ($w in $walked) { $script:GitRootCache[$w] = $root }
    $root
}

<#
    Does Git track any file inside Dir? A committed dist/ or build/ is source as
    far as its repository is concerned - deleting it changes the repo, not just
    the disk - so such a folder is never offered, whatever its name says.
    Returns $null when Dir is in a repository but git is not installed to ask.
#>
function Test-GitTracked {
    param([string]$Dir)
    $root = Get-GitRoot ([IO.Path]::GetDirectoryName($Dir))
    if (-not $root) { return $false }
    if ($null -eq $script:GitExe) {
        $script:GitExe = "$((Get-Command git -CommandType Application -ErrorAction SilentlyContinue | Select-Object -First 1).Source)"
    }
    if (-not $script:GitExe) { return $null }
    $rel = $Dir.Substring($root.Length).TrimStart('\') -replace '\\', '/'
    $hit = & $script:GitExe -C $root ls-files --cached -- "$rel/" 2>$null | Select-Object -First 1
    $global:LASTEXITCODE = 0
    [bool]$hit
}

function Find-BuildArtifacts {
    param(
        [string[]]$Roots,
        [System.Collections.IList]$Results,
        [hashtable]$Progress = @{},
        [object[]]$Rules = $script:ArtifactRules,
        [int64]$MinBytes = $script:MinArtifactBytes,
        [int]$MaxDepth = 10
    )
    $byName = @{}
    foreach ($r in $Rules) {
        $k = $r.Dir.ToLower()
        if (-not $byName.ContainsKey($k)) { $byName[$k] = @() }
        $byName[$k] += $r
    }
    $now = Get-Date

    foreach ($root in $Roots) {
        $Progress.Current = $root
        Invoke-TreeWalk -Root $root -SkipNames $script:WalkSkip -MaxDepth $MaxDepth -OnDir {
            param($dir)
            $leaf = [System.IO.Path]::GetFileName($dir).ToLower()
            if (-not $byName.ContainsKey($leaf)) {
                # Not an artifact, but still not worth descending into.
                return ($script:PruneAlways -contains $leaf)
            }
            if (Test-Whitelisted $dir) { return $true }   # pruned and hidden
            $parent = [System.IO.Path]::GetDirectoryName($dir)
            foreach ($rule in $byName[$leaf]) {
                if (-not (Test-ArtifactMarker $parent $rule.Marker)) { continue }
                $b = Get-TreeBytes $dir
                $tracked = if ($b -ge $MinBytes) { Test-GitTracked $dir } else { $false }
                if ($tracked) {
                    $Progress.Protected = 1 + [int]$Progress.Protected
                    return $true
                }
                # Build output is where people drop things they should not: a
                # signing keystore in build/, a .env in dist/, a whole repository
                # cloned into out/. Any of those and the folder is not offered.
                $scan = $null
                if ($b -ge $MinBytes -and $script:NoContentScan -notcontains $leaf) {
                    $scan = Find-SensitiveContent -Path $dir -MaxEntries 20000 -MaxHits 1
                    if ($scan.Hits.Count) {
                        $Progress.Protected = 1 + [int]$Progress.Protected
                        return $true
                    }
                }
                if ($b -ge $MinBytes) {
                    $t1 = [System.IO.Directory]::GetLastWriteTime($dir)
                    $t2 = $t1
                    if ($rule.Marker -and -not $rule.Marker.Contains('*')) {
                        $mk = Join-Path $parent $rule.Marker
                        if (Test-Path -LiteralPath $mk) { $t2 = [System.IO.File]::GetLastWriteTime($mk) }
                    }
                    $newest = if ($t2 -gt $t1) { $t2 } else { $t1 }
                    [void]$Results.Add([pscustomobject]@{
                        Kind = $rule.Kind; Path = $dir; Project = $parent; Bytes = $b
                        Days = [int]($now - $newest).TotalDays
                        Last = $newest; Note = $rule.Note; Marker = $rule.Marker
                        GitChecked = ($null -ne $tracked)
                        Scanned = $(if ($scan) { $scan.Scanned } else { 0 })
                        ScanComplete = $(if ($scan) { -not $scan.Truncated } else { $null }) })
                }
                return $true    # never descend into an artifact folder
            }
            # Name matched a rule but the marker was absent, so it is not a real
            # project artifact. Still prune the known-heavy names.
            ($script:PruneAlways -contains $leaf)
        } -OnFile $null
    }
}

function Find-BigFiles {
    param(
        [string[]]$Roots,
        [int64]$MinBytes,
        [System.Collections.IList]$Results,
        [hashtable]$Progress = @{},
        [int]$MaxDepth = 12
    )
    foreach ($root in $Roots) {
        $Progress.Current = $root
        Invoke-TreeWalk -Root $root -SkipNames $script:WalkSkip -MaxDepth $MaxDepth -OnDir {
            param($d)
            if (Test-Whitelisted $d) { return $true }
            # Big files are not hiding inside node_modules or a venv, and walking
            # them costs more than the rest of the drive combined.
            ($script:PruneAlways -contains [System.IO.Path]::GetFileName($d).ToLower())
        } -OnFile {
            param($fi)
            if ($fi.Length -ge $MinBytes -and -not (Test-Whitelisted $fi.FullName)) {
                [void]$Results.Add([pscustomobject]@{
                    Path = $fi.FullName; Name = $fi.Name; Folder = $fi.DirectoryName
                    Bytes = $fi.Length; Modified = $fi.LastWriteTime })
            }
        }
    }
}
