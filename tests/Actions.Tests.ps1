# Drives the window's delete flows end to end - guard, second check, confirm,
# dry run, journal - with scripted dialog answers. Recycle Bin mode is left to
# Journal.Tests (a fake bin): these never touch the machine's real bin.

BeforeDiscovery { $script:noWpf = -not $IsWindows -and $PSVersionTable.PSEdition -eq 'Core' }

Describe 'Delete flows' -Skip:$noWpf {
    BeforeAll { . (Join-Path $PSScriptRoot 'UiHarness.ps1') }
    BeforeEach {
        Initialize-BurrowPath -DataDir (Join-Path $TestDrive ([guid]::NewGuid()))
        $script:CriticalCache = $null
        $script:w = Join-Path $TestDrive ([guid]::NewGuid())
        New-TestFile "$w\plain\a.log" 5000 | Out-Null
        New-TestFile "$w\keys\deep\id_rsa" 100 | Out-Null
        New-TestFile "$w\webapp\.env" 20 | Out-Null
        New-TestFile "$w\webapp\.env.example" 20 | Out-Null
        New-Item -ItemType Directory "$w\node_modules\pkg\test" -Force | Out-Null
        Set-Content "$w\node_modules\pkg\test\key.pem" '-----BEGIN PRIVATE KEY-----'
        Set-Mode -Recycle $false
    }
    AfterEach { $script:CriticalCache = $null }

    It 'looks inside first, and leaves out what cannot be rebuilt' {
        Set-Answer 'skip', 'go', 'done'
        $items = @('plain', 'keys', 'webapp', 'node_modules') | ForEach-Object { New-PathItem "$w\$_" }
        Invoke-PathRemoval -Tab 'explore' -Kicker 'explore' -Title 't' -Items $items | Out-Null
        $second = $Asked[0]
        $second.Kicker | Should -Be 'second check'
        $second.TypeWord | Should -Be 'DELETE'
        ($second.List -join '|') | Should -Match 'id_rsa'
        ($second.List -join '|') | Should -Match '\.env'
        # Test certificates inside a dependency folder are not anyone's keys.
        ($second.List -join '|') | Should -Not -Match 'key\.pem'
        ($second.Buttons | Where-Object Default).Id | Should -Be 'skip'
        "$w\plain" | Should -Not -Exist
        "$w\node_modules" | Should -Not -Exist
        "$w\keys\deep\id_rsa" | Should -Exist
        "$w\webapp\.env" | Should -Exist
    }
    It 'deletes a flagged folder only when asked to include it' {
        Set-Answer 'include', 'go', 'done'
        Invoke-PathRemoval -Tab 'explore' -Kicker 'explore' -Title 't' -Items @(New-PathItem "$w\webapp") | Out-Null
        ($Asked[0].Buttons | Where-Object Id -eq 'include').Typed | Should -BeTrue
        "$w\webapp" | Should -Not -Exist
    }
    It 'cancelling the second check deletes nothing at all' {
        Set-Answer 'cancel'
        Invoke-PathRemoval -Tab 'explore' -Kicker 'explore' -Title 't' -Items @((New-PathItem "$w\plain"), (New-PathItem "$w\keys")) | Out-Null
        "$w\plain\a.log" | Should -Exist
        "$w\keys\deep\id_rsa" | Should -Exist
    }
    It 'asks for DELETE before a permanent delete, with Cancel as the default' {
        Set-Answer 'cancel'
        Invoke-PathRemoval -Tab 'explore' -Kicker 'explore' -Title 't' -Items @(New-PathItem "$w\plain") | Out-Null
        $Asked[0].Tone | Should -Be 'Danger'
        $Asked[0].TypeWord | Should -Be 'DELETE'
        ($Asked[0].Buttons | Where-Object Default).Id | Should -Be 'cancel'
        ($Asked[0].Buttons | Where-Object Id -eq 'go').Typed | Should -BeTrue
        "$w\plain\a.log" | Should -Exist
    }
    It 'removes and journals what was confirmed' {
        Set-Answer 'go', 'done'
        $r = Invoke-PathRemoval -Tab 'explore' -Kicker 'explore' -Title 't' -Items @(New-PathItem "$w\plain")
        $r.Freed | Should -Be 5000
        "$w\plain" | Should -Not -Exist
        $run = @(Get-BurrowRun)[0]
        $run.Mode | Should -Be 'permanent'
        $run.Items | Should -Be 1
        $run.Bytes | Should -Be 5000
    }
    It 'in a dry run, says what would go and deletes nothing' {
        Set-Mode -Recycle $false -Dry $true
        Set-Answer 'go', 'ok'
        Invoke-PathRemoval -Tab 'explore' -Kicker 'explore' -Title 't' -Items @(New-PathItem "$w\plain") | Out-Null
        $Asked[0].Kicker | Should -BeLike '*dry run'
        $Asked[1].Title | Should -Be 'Would remove 5 KB'
        "$w\plain\a.log" | Should -Exist
        @(Get-BurrowRun) | Should -HaveCount 0
    }
    It 'refuses a critical location without asking anything else' {
        $script:CriticalCache = @([pscustomobject]@{ Path = "$w\keys".ToLower(); Name = 'Test vault'; Why = 'w'; Scope = 'Tree'; Group = 'credentials' })
        Set-Answer 'ok'
        Invoke-PathRemoval -Tab 'explore' -Kicker 'explore' -Title 't' -Items @(New-PathItem "$w\keys") | Out-Null
        $Asked | Should -HaveCount 1
        $Asked[0].Kicker | Should -Be 'protected'
        "$w\keys\deep\id_rsa" | Should -Exist
    }
    It 'refuses what the whitelist protects' {
        $script:White = @("$w\plain")
        try {
            Set-Answer 'ok'
            Invoke-PathRemoval -Tab 'explore' -Kicker 'explore' -Title 't' -Items @(New-PathItem "$w\plain") | Out-Null
            ($Asked[0].List -join '') | Should -Match 'whitelist'
            "$w\plain\a.log" | Should -Exist
        } finally { $script:White = @() }
    }
}

Describe 'Clean tab flow' -Skip:$noWpf {
    BeforeAll { . (Join-Path $PSScriptRoot 'UiHarness.ps1') }
    BeforeEach {
        Initialize-BurrowPath -DataDir (Join-Path $TestDrive ([guid]::NewGuid()))
        $script:cache = Join-Path $TestDrive ([guid]::NewGuid())
        New-TestFile "$cache\old.bin" 3000 | Out-Null
        New-TestFile "$cache\sub\old2.bin" 2000 | Out-Null
        New-TestFile "$cache\fresh.bin" 500 -AgeDays 0 | Out-Null
        $script:Targets = @(
            @{ Cat = 'Test'; Name = 'test cache'; Kind = 'Contents'; Risk = 'safe'; Path = @($cache); Note = 'n'; What = 'w'; Impact = 'i' },
            @{ Cat = 'Test'; Name = 'by hand'; Kind = 'Info'; Risk = 'manual'; Path = @($cache); Note = 'n'; What = 'w'; Impact = 'move it' })
        $Rows.Clear()
        $row = New-Object BurrowUi.Row
        $row.Index = 0; $row.Name = 'test cache'; $row.Bytes = 5500; $row.Selected = $true
        $Rows.Add($row)
        Set-Mode -Recycle $false
    }

    It 'cleans what is old, keeps what is fresh, and journals the run' {
        Set-Answer 'go', 'done'
        Invoke-Clean
        "$cache\old.bin" | Should -Not -Exist
        "$cache\fresh.bin" | Should -Exist
        $Rows[0].Bytes | Should -Be 500
        $run = @(Get-BurrowRun)[0]
        $run.Tab | Should -Be 'clean'
        $run.Bytes | Should -Be 5000
    }
    It 'previews in a dry run without deleting' {
        Set-Mode -Recycle $false -Dry $true
        Set-Answer 'go', 'ok'
        Invoke-Clean
        $Asked[1].Title | Should -Be 'Would remove 5 KB'
        "$cache\old.bin" | Should -Exist
        @(Get-BurrowRun) | Should -HaveCount 0
    }
    It 'will not clean a by-hand item, and says how to reclaim it' {
        $Rows[0].Index = 1
        Set-Answer 'ok'
        Invoke-Clean
        $Asked[0].Kicker | Should -Be 'by hand'
        "$cache\old.bin" | Should -Exist
    }
}

Describe 'History view' -Skip:$noWpf {
    BeforeAll { . (Join-Path $PSScriptRoot 'UiHarness.ps1') }
    It 'lists runs, newest first, and only recycle runs as restorable' {
        Initialize-BurrowPath -DataDir (Join-Path $TestDrive ([guid]::NewGuid()))
        Start-BurrowRun -Tab 'purge' -Mode 'permanent' -Targets @('a') | Out-Null; Add-RunItem @('C:\x'); Complete-BurrowRun -Bytes 10
        Start-Sleep -Milliseconds 1100
        Start-BurrowRun -Tab 'clean' -Mode 'recycle' -Targets @('b') | Out-Null; Add-RunItem @('C:\y'); Complete-BurrowRun -Bytes 20
        Update-History
        $HRows | Should -HaveCount 2
        $HRows[0].Action | Should -Be 'Clean'
        $HRows[0].Restorable | Should -BeTrue
        $HRows[1].RiskText | Should -Be 'PERMANENT'
        $HRows[1].Restorable | Should -BeFalse
    }
}
