BeforeAll {
    . (Join-Path $PSScriptRoot 'TestSetup.ps1')
    function New-Snap {
        param([double]$FreePct = 50, [double]$Mem = 40, [double]$Cpu = 10, [double]$UpDays = 1)
        [pscustomobject]@{
            CpuPct = $Cpu; MemPct = $Mem; Uptime = [TimeSpan]::FromDays($UpDays)
            Drives = @([pscustomobject]@{ Name = $env:SystemDrive; Free = [int64](1000 * $FreePct); Total = [int64]100000 })
        }
    }
}

Describe 'Get-HealthScore' {
    It 'is 100 for a machine with nothing wrong' {
        (Get-HealthScore (New-Snap)).Score | Should -Be 100
    }
    It 'costs most for a nearly full system drive, and says so' {
        $h = Get-HealthScore (New-Snap -FreePct 3)
        $h.Score | Should -Be 60
        $h.Reasons[0] | Should -BeLike '*full*'
    }
    It 'flags a disk that reports trouble' {
        $h = Get-HealthScore (New-Snap) @([pscustomobject]@{ Name = 'SSD'; Health = 'Warning'; Wear = $null })
        $h.Score | Should -Be 65
        $h.Reasons -join ' ' | Should -BeLike '*back it up*'
    }
    It 'adds up several small problems' {
        (Get-HealthScore (New-Snap -Mem 95 -Cpu 95 -UpDays 30)).Score | Should -Be 70
    }
}

Describe 'Maintenance tasks' {
    It '<_.Name> is described and runnable' -ForEach (& {
        . (Join-Path $PSScriptRoot 'TestSetup.ps1'); Get-MaintenanceTasks }) {
        $_.What | Should -Not -BeNullOrEmpty
        $_.Impact | Should -Not -BeNullOrEmpty
        $_.Preview | Should -Not -BeNullOrEmpty
        $_.Risk | Should -BeIn @('safe', 'slow', 'caution')
        Get-Command $_.Run -CommandType Function | Should -Not -BeNullOrEmpty
    }
    It 'offers nothing that is known to make Windows slower' {
        $names = (Get-MaintenanceTasks | ForEach-Object { "$($_.Name) $($_.What)" }) -join ' '
        $names | Should -Not -Match 'prefetch|defrag|registry|working set|RAM'
    }
}

Describe 'Get-SystemSnapshot' {
    It 'reads memory, uptime and drives from this machine' {
        $s = Get-SystemSnapshot
        $s.MemTotal | Should -BeGreaterThan 0
        $s.Uptime.TotalSeconds | Should -BeGreaterThan 0
        @($s.Drives).Count | Should -BeGreaterThan 0
    }
}
