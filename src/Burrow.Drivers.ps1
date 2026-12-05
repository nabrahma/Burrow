<#
    Superseded driver packages in the Windows DriverStore.

    Every driver update stages a new package and leaves the old one behind. On a
    machine with an NVIDIA GPU those packages are 2-3 GB each, so a couple of
    updates quietly costs more than every browser cache combined.

    The rule this uses, and why it is safe:

      1. Group staged packages by their ORIGINAL inf name (nvami.inf, nvhda.inf).
      2. Ask Windows which inf is bound to real hardware right now
         (Win32_PnPSignedDriver.InfName -> the oemNN.inf actually in use).
      3. A package is a candidate ONLY if it is not one of those, AND another
         package in its group has a strictly newer driver version.

    So the newest package in every group survives, and anything Windows reports
    as in use survives, even if something newer exists. A group with one member
    is never touched.

    pnputil's labels are localised. On a non-English Windows the parser finds
    nothing, which means no candidates - the safe failure.
#>

# Parses the text of `pnputil /enum-drivers` into one object per package.
function ConvertFrom-PnpUtilOutput {
    param([string]$Text)
    if (-not $Text) { return @() }

    $out = @()
    foreach ($block in ($Text -split '\r?\n\s*\r?\n')) {
        $pub = [regex]::Match($block, 'Published Name\s*:\s*(\S+)')
        if (-not $pub.Success) { continue }
        $orig = [regex]::Match($block, 'Original Name\s*:\s*(\S+)')
        $ver  = [regex]::Match($block, 'Driver Version\s*:\s*(\S+)\s+(\S+)')
        $cls  = [regex]::Match($block, 'Class Name\s*:\s*(.+)')

        # pnputil always prints MM/dd/yyyy. Parsing with the current culture turns
        # "07/22/2026" into a failure on a dd/MM machine, which silently collapses
        # every date to MinValue and makes every package look the same age.
        $date = [datetime]::MinValue
        if ($ver.Success) {
            $ds  = $ver.Groups[1].Value
            $inv = [Globalization.CultureInfo]::InvariantCulture
            if (-not [datetime]::TryParseExact($ds, 'MM/dd/yyyy', $inv, 'None', [ref]$date)) {
                [void][datetime]::TryParse($ds, $inv, 'None', [ref]$date)
            }
        }

        # Version is the authoritative ordering; the date is only a tiebreak.
        $vnum = $null
        if ($ver.Success) { $parsed = $null; if ([version]::TryParse($ver.Groups[2].Value, [ref]$parsed)) { $vnum = $parsed } }

        $out += [pscustomobject]@{
            Published = $pub.Groups[1].Value
            Original  = $(if ($orig.Success) { $orig.Groups[1].Value.ToLower() } else { '' })
            Version   = $(if ($ver.Success) { $ver.Groups[2].Value } else { '' })
            VerNum    = $vnum
            Date      = $date
            Class     = $(if ($cls.Success) { $cls.Groups[1].Value.Trim() } else { '' })
        }
    }
    $out
}

function Get-StagedDrivers {
    # pnputil /enum-drivers reads without elevation; only deletion needs admin.
    $raw = & pnputil.exe /enum-drivers 2>$null | Out-String
    $global:LASTEXITCODE = 0
    ConvertFrom-PnpUtilOutput $raw
}

function Get-ActiveInfNames {
    # These are bound to hardware right now. Untouchable, whatever their age.
    $names = @()
    try {
        $names = Get-CimInstance Win32_PnPSignedDriver -ErrorAction Stop |
                 Where-Object { $_.InfName } |
                 ForEach-Object { $_.InfName.ToLower() }
    } catch { }
    @($names | Sort-Object -Unique)
}

<#
    The decision, with no I/O: given the staged packages and the infs in use,
    which packages are provably superseded? Returns the package objects, each
    with a SupersededBy property naming the version that replaces it.
#>
function Select-SupersededDrivers {
    param([object[]]$Staged, [string[]]$Active)
    $Active = @($Active | ForEach-Object { $_.ToLower() })

    $result = @()
    foreach ($group in ($Staged | Where-Object { $_.Original } | Group-Object Original)) {
        if ($group.Count -lt 2) { continue }        # only copy of its kind - keep

        # Rank by parsed version first, date second. Sorting on date alone was
        # wrong: it once ranked v32.0.16.1051 as older than v32.0.16.1029.
        $newest = ($group.Group |
                   Sort-Object @{ E = { if ($_.VerNum) { $_.VerNum } else { [version]'0.0.0.0' } } },
                               @{ E = { $_.Date } } -Descending |
                   Select-Object -First 1)

        foreach ($p in $group.Group) {
            if ($p.Published -eq $newest.Published)        { continue }   # the current one
            if ($Active -contains $p.Published.ToLower())  { continue }   # in use right now

            # Must be provably older. If neither version nor date can be compared,
            # leave it alone rather than guess.
            $older = $false
            if ($p.VerNum -and $newest.VerNum) { $older = $p.VerNum -lt $newest.VerNum }
            elseif ($p.Date -gt [datetime]::MinValue -and $newest.Date -gt [datetime]::MinValue) {
                $older = $p.Date -lt $newest.Date
            }
            if (-not $older) { continue }

            $result += $p | Select-Object *, @{ N = 'SupersededBy'; E = { $newest.Version } }
        }
    }
    $result
}

function Get-DriverStoreFolder {
    param([string]$OriginalInf, [string]$Version)
    # FileRepository folders are named <inf>_<arch>_<hash>. Match on the inf name,
    # then confirm by reading DriverVer out of the inf itself - the hash is opaque.
    $repo = Join-Path $env:SystemRoot 'System32\DriverStore\FileRepository'
    if (-not (Test-Path -LiteralPath $repo)) { return $null }
    $stem = [System.IO.Path]::GetFileNameWithoutExtension($OriginalInf)
    foreach ($d in (Get-ChildItem -LiteralPath $repo -Directory -Filter "$stem.inf_*" -ErrorAction SilentlyContinue)) {
        $inf = Join-Path $d.FullName $OriginalInf
        if (-not (Test-Path -LiteralPath $inf)) { continue }
        try {
            $line = Select-String -LiteralPath $inf -Pattern '^\s*DriverVer\s*=' -ErrorAction Stop |
                    Select-Object -First 1
            if ($line -and $line.Line -match [regex]::Escape($Version)) { return $d.FullName }
        } catch { }
    }
    $null
}

function Get-SupersededDrivers {
    $staged = Get-StagedDrivers
    if (-not $staged) { return @() }

    $result = foreach ($p in (Select-SupersededDrivers -Staged $staged -Active (Get-ActiveInfNames))) {
        $folder = Get-DriverStoreFolder $p.Original $p.Version
        [pscustomobject]@{
            Published    = $p.Published
            Original     = $p.Original
            Version      = $p.Version
            Date         = $p.Date
            Class        = $p.Class
            Folder       = $folder
            Bytes        = $(if ($folder) { Get-TreeBytes $folder } else { [int64]0 })
            SupersededBy = $p.SupersededBy
        }
    }
    @($result | Sort-Object Bytes -Descending)
}
