<#
.SYNOPSIS
    Everything CI checks, in whichever PowerShell runs it. Run it locally to see
    exactly what CI will see:

        powershell -NoProfile -ExecutionPolicy Bypass -File .\tests\Invoke-CI.ps1
        pwsh -NoProfile -File .\tests\Invoke-CI.ps1

    1. The Pester suite (installs Pester 5 for the current user if it is missing).
    2. A smoke test of the real entry point: both headless reports, end to end.
       Read-only - nothing on the machine is changed.
#>
[CmdletBinding()]
param([string]$ResultFile = 'testResults.xml')

$ErrorActionPreference = 'Stop'
$repo = Split-Path -Parent $PSScriptRoot
"PowerShell $($PSVersionTable.PSVersion) ($($PSVersionTable.PSEdition))"

$min = [version]'5.5.0'
if (-not (Get-Module Pester | Where-Object { $_.Version -ge $min })) {
    if (-not (Get-Module -ListAvailable Pester | Where-Object { $_.Version -ge $min })) {
        if ($PSVersionTable.PSEdition -eq 'Desktop') {
            # Windows PowerShell 5.1 ships Pester 3.4, defaults to old TLS, and asks
            # before fetching the NuGet provider - which a CI run cannot answer.
            [Net.ServicePointManager]::SecurityProtocol = [Net.ServicePointManager]::SecurityProtocol -bor [Net.SecurityProtocolType]::Tls12
            if (-not (Get-PackageProvider -ListAvailable -Name NuGet -ErrorAction SilentlyContinue |
                      Where-Object { $_.Version -ge [version]'2.8.5.201' })) {
                Install-PackageProvider -Name NuGet -MinimumVersion 2.8.5.201 -Scope CurrentUser -Force | Out-Null
            }
        }
        Install-Module Pester -MinimumVersion $min -Scope CurrentUser -Force -SkipPublisherCheck
    }
    Import-Module Pester -MinimumVersion $min
}
"Pester $((Get-Module Pester).Version)"

$c = New-PesterConfiguration
$c.Run.Path = Join-Path $repo 'tests'
$c.Run.PassThru = $true
$c.Output.Verbosity = 'Detailed'
$c.TestResult.Enabled = $true
$c.TestResult.OutputPath = $ResultFile
$r = Invoke-Pester -Configuration $c
if ($r.FailedCount -gt 0 -or $r.Result -ne 'Passed') { throw "Pester: $($r.FailedCount) failed, result $($r.Result)" }

$burrow = Join-Path $repo 'src\Burrow.ps1'

$report = & $burrow -Report -Json | Out-String | ConvertFrom-Json
if (-not $report.version) { throw 'clean report: no version in the output' }
"Clean report OK: $(@($report.targets).Count) targets with data on $($report.drive.name)"

$temp = [IO.Path]::GetFullPath($env:TEMP)
$usage = & $burrow -Report -Path $temp -Json | Out-String | ConvertFrom-Json
if ($usage.path -ne $temp) { throw "usage report: expected $temp, got $($usage.path)" }
"Usage report OK: $(@($usage.items).Count) items in $($usage.path)"
