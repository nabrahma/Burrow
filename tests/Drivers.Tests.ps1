BeforeAll {
    . (Join-Path $PSScriptRoot 'TestSetup.ps1')

    function New-Pkg {
        param([string]$Pub, [string]$Orig, [string]$Ver, [string]$Date)
        [pscustomobject]@{
            Published = $Pub; Original = $Orig; Version = $Ver
            VerNum = $(if ($Ver) { [version]$Ver } else { $null })
            Date = $(if ($Date) { [datetime]::ParseExact($Date, 'yyyy-MM-dd', $null) } else { [datetime]::MinValue })
            Class = 'Display'
        }
    }
}

Describe 'ConvertFrom-PnpUtilOutput' {
    BeforeAll {
        $script:sample = @'
Microsoft PnP Utility

Published Name:     oem10.inf
Original Name:      nvhda.inf
Provider Name:      NVIDIA Corporation
Class Name:         Sound, video and game controllers
Class GUID:         {4d36e96c-e325-11ce-bfc1-08002be10318}
Driver Version:     07/22/2026 1.4.2.6
Signer Name:        Microsoft Windows Hardware Compatibility Publisher

Published Name:     oem11.inf
Original Name:      NVHDA.INF
Provider Name:      NVIDIA Corporation
Class Name:         Sound, video and game controllers
Driver Version:     01/05/2026 1.4.0.1
Signer Name:        Microsoft Windows Hardware Compatibility Publisher
'@
    }

    It 'reads one object per package' {
        $p = ConvertFrom-PnpUtilOutput $sample
        $p | Should -HaveCount 2
        $p[0].Published | Should -Be 'oem10.inf'
        $p[0].Class | Should -Be 'Sound, video and game controllers'
    }
    It 'lower-cases the original inf name so groups match' {
        (ConvertFrom-PnpUtilOutput $sample)[1].Original | Should -Be 'nvhda.inf'
    }
    It 'parses MM/dd/yyyy dates whatever the current culture is' {
        $saved = [Threading.Thread]::CurrentThread.CurrentCulture
        try {
            [Threading.Thread]::CurrentThread.CurrentCulture = [Globalization.CultureInfo]::GetCultureInfo('en-GB')
            $p = ConvertFrom-PnpUtilOutput $sample
            $p[0].Date | Should -Be ([datetime]'2026-07-22')
            $p[1].Date | Should -Be ([datetime]'2026-01-05')
        } finally { [Threading.Thread]::CurrentThread.CurrentCulture = $saved }
    }
    It 'parses the version as a [version]' {
        (ConvertFrom-PnpUtilOutput $sample)[0].VerNum | Should -Be ([version]'1.4.2.6')
    }
    It 'returns nothing for empty or localised output it cannot read' {
        @(ConvertFrom-PnpUtilOutput '') | Should -HaveCount 0
        @(ConvertFrom-PnpUtilOutput "Veroeffentlichter Name: oem1.inf") | Should -HaveCount 0
    }
}

Describe 'Select-SupersededDrivers' {
    It 'keeps the newest package by VERSION, even when an older one has a newer date' {
        # Regression: sorting on date alone once ranked 1051 as older than 1029.
        $staged = @(
            New-Pkg 'oem1.inf' 'nv.inf' '32.0.16.1029' '2026-08-01'
            New-Pkg 'oem2.inf' 'nv.inf' '32.0.16.1051' '2026-07-01'
        )
        $r = @(Select-SupersededDrivers -Staged $staged -Active @())
        $r | Should -HaveCount 1
        $r[0].Published | Should -Be 'oem1.inf'
        $r[0].SupersededBy | Should -Be '32.0.16.1051'
    }
    It 'never offers a package Windows reports as bound to hardware' {
        $staged = @(
            New-Pkg 'oem1.inf' 'nv.inf' '1.0.0.0' '2026-01-01'
            New-Pkg 'oem2.inf' 'nv.inf' '2.0.0.0' '2026-02-01'
            New-Pkg 'oem3.inf' 'nv.inf' '3.0.0.0' '2026-03-01'
        )
        $r = @(Select-SupersededDrivers -Staged $staged -Active @('OEM1.INF'))
        $r.Published | Should -Be @('oem2.inf')
    }
    It 'never touches the only package of its kind' {
        @(Select-SupersededDrivers -Staged @(New-Pkg 'oem1.inf' 'solo.inf' '1.0.0.0' '2020-01-01') -Active @()) |
            Should -HaveCount 0
    }
    It 'leaves a package alone when neither version nor date can be compared' {
        $staged = @(
            New-Pkg 'oem1.inf' 'x.inf' '' ''
            New-Pkg 'oem2.inf' 'x.inf' '2.0.0.0' ''
        )
        @(Select-SupersededDrivers -Staged $staged -Active @()) | Should -HaveCount 0
    }
    It 'falls back to the date when versions are missing' {
        $staged = @(
            New-Pkg 'oem1.inf' 'y.inf' '' '2025-01-01'
            New-Pkg 'oem2.inf' 'y.inf' '' '2026-01-01'
        )
        (@(Select-SupersededDrivers -Staged $staged -Active @())).Published | Should -Be @('oem1.inf')
    }
    It 'ignores packages with no original name' {
        $staged = @(
            New-Pkg 'oem1.inf' '' '1.0.0.0' '2025-01-01'
            New-Pkg 'oem2.inf' '' '2.0.0.0' '2026-01-01'
        )
        @(Select-SupersededDrivers -Staged $staged -Active @()) | Should -HaveCount 0
    }
}
