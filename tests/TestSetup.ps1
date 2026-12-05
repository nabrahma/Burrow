# Shared setup, dot-sourced from each test file's BeforeAll.
# Loads the engine (no WPF) exactly as a scan runspace does.

$script:RepoRoot = Split-Path -Parent $PSScriptRoot
$script:SrcDir   = Join-Path $RepoRoot 'src'

. (Join-Path $SrcDir 'Burrow.Core.ps1')
. (Join-Path $SrcDir 'Burrow.Drivers.ps1')
. (Join-Path $SrcDir 'Burrow.Targets.ps1')
. (Join-Path $SrcDir 'Burrow.Walk.ps1')
. (Join-Path $SrcDir 'Burrow.Apps.ps1')
. (Join-Path $SrcDir 'Burrow.Delete.ps1')
. (Join-Path $SrcDir 'Burrow.Explore.ps1')

# Format-Size uses the current culture; pin it so expectations are stable.
[Threading.Thread]::CurrentThread.CurrentCulture = [Globalization.CultureInfo]::GetCultureInfo('en-US')

$script:White = @()

function New-TestFile {
    param([string]$Path, [int]$Bytes = 16, [int]$AgeDays = 10)
    $dir = Split-Path -Parent $Path
    if (-not (Test-Path -LiteralPath $dir)) { New-Item -ItemType Directory -Path $dir -Force | Out-Null }
    [IO.File]::WriteAllBytes($Path, (New-Object byte[] $Bytes))
    if ($AgeDays -gt 0) { [IO.File]::SetLastWriteTime($Path, (Get-Date).AddDays(-$AgeDays)) }
    $Path
}
