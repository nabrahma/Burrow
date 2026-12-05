BeforeAll {
    . (Join-Path $PSScriptRoot 'TestSetup.ps1')
    function New-TestTarget {
        param([string[]]$Path, [hashtable]$Extra = @{})
        $t = @{ Cat = 'Test'; Name = 'test target'; Kind = 'Contents'; Risk = 'safe'; Path = $Path
                Note = 'n'; What = 'w'; Impact = 'i' }
        foreach ($k in $Extra.Keys) { $t[$k] = $Extra[$k] }
        $t
    }
}

Describe 'Invoke-TargetClean' {
    BeforeEach {
        $script:root = Join-Path $TestDrive ([guid]::NewGuid())
        New-TestFile "$root\old\a.bin" 1000 | Out-Null
        New-TestFile "$root\b.bin" 2000 | Out-Null
        New-TestFile "$root\fresh.bin" 500 -AgeDays 0 | Out-Null
    }
    AfterEach { $script:CriticalCache = $null }

    It 'removes what is old, keeps what is fresh, and reports what really went' {
        $r = Invoke-TargetClean -Target (New-TestTarget $root) -Recycle $false -Fresh $true
        $r.Before  | Should -Be 3500
        $r.Removed | Should -Be 3000
        $r.After   | Should -Be 500
        $r.KeptFresh | Should -Be 1
        $r.Partial | Should -BeLike '*newer than 24h*'
        Test-Path "$root\fresh.bin" | Should -BeTrue
        Test-Path $root | Should -BeTrue
    }
    It 'in a dry run, reports the same numbers and deletes nothing' {
        $r = Invoke-TargetClean -Target (New-TestTarget $root) -Recycle $false -Fresh $true -DryRun $true
        $r.Would | Should -Be 3000
        $r.Removed | Should -Be 0
        Test-Path "$root\old\a.bin" | Should -BeTrue
        Test-Path "$root\b.bin" | Should -BeTrue
    }
    It 'skips a target while its app is running' {
        $me = (Get-Process -Id $PID).ProcessName
        $r = Invoke-TargetClean -Target (New-TestTarget $root @{ Closed = @($me) }) -Recycle $false
        $r.Skipped | Should -BeLike "close $me*"
        Test-Path "$root\b.bin" | Should -BeTrue
    }
    It 'skips an admin target when not elevated' {
        (Invoke-TargetClean -Target (New-TestTarget $root @{ Admin = $true }) -IsAdmin $false).Skipped | Should -Be 'needs Administrator'
    }
    It 'never deletes an Info target' {
        (Invoke-TargetClean -Target (New-TestTarget $root @{ Kind = 'Info'; Risk = 'manual' })).Skipped | Should -Not -BeNullOrEmpty
        Test-Path "$root\b.bin" | Should -BeTrue
    }
    It 'refuses a path the guard calls critical, and says so' {
        $script:CriticalCache = @([pscustomobject]@{ Path = $root.ToLower(); Name = 'Test vault'; Why = 'w'; Scope = 'Tree'; Group = 'credentials' })
        $r = Invoke-TargetClean -Target (New-TestTarget $root) -Recycle $false -Fresh $false
        $r.Refused | Should -Be 1
        $r.Why | Should -BeLike 'refused by the safety guard*'
        Test-Path "$root\b.bin" | Should -BeTrue
    }
    It 'removes whole items for an Items target' {
        $pw = Join-Path $TestDrive ("pw-" + [guid]::NewGuid())
        New-TestFile "$pw\chromium-1\a.bin" 700 | Out-Null
        New-TestFile "$pw\chromium-2\b.bin" 900 | Out-Null
        $t = New-TestTarget $pw @{ Kind = 'Items'; Resolver = 'Get-StalePlaywrightBuild' }
        $r = Invoke-TargetClean -Target $t -Recycle $false -Fresh $true
        $r.Removed | Should -Be 700
        Test-Path "$pw\chromium-1" | Should -BeFalse
        Test-Path "$pw\chromium-2\b.bin" | Should -BeTrue
    }
}
