<#
    Installed applications: listing, running their uninstallers, and finding what
    they left behind.

    Needs Burrow.Core.ps1.
#>

$script:UninstallKeys = @(
    'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall\*',
    'HKLM:\SOFTWARE\WOW6432Node\Microsoft\Windows\CurrentVersion\Uninstall\*',
    'HKCU:\SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall\*'
)

# Appends one object per installed app to Results as it goes, so the window can
# fill progressively. Sizing the install folder is the slow part.
function Get-InstalledApps {
    param([System.Collections.IList]$Results, [hashtable]$Progress = @{}, [switch]$NoSize)
    # SystemComponent=1 and update entries are Windows plumbing, not apps.
    $apps = Get-ItemProperty $script:UninstallKeys -ErrorAction SilentlyContinue |
            Where-Object { $_.DisplayName -and -not $_.SystemComponent -and -not $_.ParentKeyName }
    foreach ($a in $apps) {
        $Progress.Current = $a.DisplayName
        $loc = "$($a.InstallLocation)".Trim().Trim('"')
        $b = [int64]0
        if (-not $NoSize -and $loc -and (Test-Path -LiteralPath $loc)) { $b = Get-TreeBytes $loc }
        elseif ($a.EstimatedSize) { $b = [int64]$a.EstimatedSize * 1024 }
        [void]$Results.Add([pscustomobject]@{
            Name = $a.DisplayName; Publisher = $a.Publisher; Version = $a.DisplayVersion
            Bytes = $b; Location = $loc; InstallDate = $a.InstallDate
            Uninstall = $(if ($a.QuietUninstallString) { $a.QuietUninstallString } else { $a.UninstallString })
            Quiet = [bool]$a.QuietUninstallString; RegPath = $a.PSPath })
    }
}

<#
    Splits a registry UninstallString into the program and its arguments.

    Handles the three shapes seen in the wild:
      "C:\Program Files\Foo\uninst.exe" /S       quoted path
      C:\Program Files\Foo\uninst.exe /S         unquoted path WITH spaces
      MsiExec.exe /I{GUID}                       Windows Installer

    MsiExec /I is the INSTALL verb - for an installed product it opens the
    Repair/Modify dialog rather than removing anything. Many vendors register it
    anyway, so it is rewritten to /X, the uninstall verb.
#>
function Split-UninstallString {
    param([string]$Command)
    $c = "$Command".Trim()
    if ($c -match '^"([^"]+)"\s*(.*)$')          { $exe = $Matches[1]; $rest = $Matches[2] }
    elseif ($c -match '^(.+?\.exe)(?:\s+(.*))?$') { $exe = $Matches[1]; $rest = $Matches[2] }
    elseif ($c -match '^(\S+)(?:\s+(.*))?$')      { $exe = $Matches[1]; $rest = $Matches[2] }   # msiexec /x ...
    else                                          { $exe = $c;          $rest = '' }
    if ([IO.Path]::GetFileName($exe) -match '^msiexec(\.exe)?$') {
        $rest = "$rest" -replace '(?i)(^|\s)/I(\s*\{)', '$1/X$2'
    }
    [pscustomobject]@{ FilePath = $exe; Arguments = "$rest".Trim() }
}

# Words too generic to search the disk for. Searching for "Microsoft" because the
# app was "Microsoft Visual Studio Tools" would offer up every Microsoft folder.
$script:LeftoverStopWords = @(
    'microsoft','windows','google','adobe','nvidia','intel','apple','amazon','oracle','mozilla',
    'update','updater','tools','tool','common','files','file','runtime','driver','drivers','studio',
    'visual','software','system','service','services','program','programs','data','user','users',
    'local','apps','application','desktop','client','setup','installer','install','launcher','helper',
    'plugin','plugins','package','packages','manager','support','core','framework','library','libraries',
    'cloud','online','player','edition','version','home','free','plus','professional','standard',
    'extension','extensions','games','game','components','component','redistributable','shared',
    'graphics','audio','video','sound','display','device','devices','network','wireless','bluetooth',
    'controller','chipset','firmware','utility','utilities','center','control','panel','settings',
    'browser','media','music','office','document','documents','printer','scanner','camera','security',
    'backup','sync','connect','mobile','phone','assistant','engine','server','console','developer',
    'x64','x86','amd64','arm64','64-bit','32-bit','bit','build','release','preview','beta','with',
    'inc','ltd','llc','corp','corporation','company','the','and','for','from','your'
)

# The distinctive words of each app name, for searching. "Foo 2.1 (x64)" leaves
# folders called just "Foo", so the whole name is useless as a search term.
function Get-LeftoverTerms {
    param([string[]]$Names)
    @($Names | ForEach-Object {
        ($_ -replace '[^A-Za-z0-9 ]', ' ') -split '\s+' |
            Where-Object { $_.Length -ge 4 -and $_ -notmatch '^\d' -and $script:LeftoverStopWords -notcontains $_.ToLower() }
    } | Sort-Object -Unique)
}

# True when Path is, contains, or sits inside the install folder of another
# application that is still installed. Such a folder is not a leftover.
function Test-SharedLocation {
    param([string]$Path, [string[]]$Locations)
    $p = $Path.TrimEnd('\').ToLower()
    foreach ($l in $Locations) {
        if (-not $l) { continue }
        $o = $l.TrimEnd('\').ToLower()
        if ($p -eq $o -or $p.StartsWith("$o\") -or $o.StartsWith("$p\")) { return $true }
    }
    $false
}

<#
    Folders that look like what an uninstalled app left behind.

    Only the top level of the usual roots is searched, and in the user profile
    only dot-folders (.android, .gradle): a plain profile folder is the user's own
    data and must never be offered just because its name contains a word.
#>
function Find-LeftoverFolders {
    param([string[]]$Terms, [string[]]$KeepLocations)
    $roots = @($env:LOCALAPPDATA, $env:APPDATA, (Join-Path $env:USERPROFILE 'AppData\LocalLow'),
               $env:ProgramFiles, ${env:ProgramFiles(x86)}, $env:ProgramData)
    $hits = New-Object System.Collections.Generic.List[string]
    foreach ($r in ($roots + $env:USERPROFILE)) {
        if (-not $r -or -not (Test-Path -LiteralPath $r)) { continue }
        $dirs = @(Get-ChildItem -LiteralPath $r -Directory -Force -ErrorAction SilentlyContinue)
        if ($r -eq $env:USERPROFILE) { $dirs = @($dirs | Where-Object { $_.Name.StartsWith('.') }) }
        foreach ($t in $Terms) {
            foreach ($d in ($dirs | Where-Object { $_.Name -like "*$t*" })) {
                if (Test-Whitelisted $d.FullName) { continue }
                if (Test-SharedLocation $d.FullName $KeepLocations) { continue }
                try { Assert-SafePath $d.FullName | Out-Null } catch { continue }
                $hits.Add($d.FullName)
            }
        }
    }
    @($hits | Sort-Object -Unique)
}

function Find-LeftoverRegistryKeys {
    param([string[]]$Terms)
    $out = foreach ($h in 'HKCU:\SOFTWARE','HKLM:\SOFTWARE','HKLM:\SOFTWARE\WOW6432Node') {
        foreach ($t in $Terms) {
            Get-ChildItem $h -ErrorAction SilentlyContinue |
                Where-Object { $_.PSChildName -like "*$t*" } | ForEach-Object { $_.Name }
        }
    }
    @($out | Sort-Object -Unique)
}
