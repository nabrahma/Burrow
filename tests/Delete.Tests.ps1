BeforeAll { . (Join-Path $PSScriptRoot 'TestSetup.ps1') }

Describe 'ConvertTo-ExtendedPath' {
    It 'prefixes a local path' { ConvertTo-ExtendedPath 'C:\x\y' | Should -Be '\\?\C:\x\y' }
    It 'rewrites a UNC path'   { ConvertTo-ExtendedPath '\\srv\share\x' | Should -Be '\\?\UNC\srv\share\x' }
    It 'leaves a prefixed path alone' { ConvertTo-ExtendedPath '\\?\C:\x' | Should -Be '\\?\C:\x' }
}

Describe 'Get-DeletePlan' {
    BeforeEach {
        $script:root = Join-Path $TestDrive ([guid]::NewGuid())
        New-TestFile "$root\old\deep\a.bin" 100      | Out-Null
        New-TestFile "$root\mixed\old.bin" 200       | Out-Null
        New-TestFile "$root\mixed\new.bin" 300 -AgeDays 0 | Out-Null
        New-TestFile "$root\top.bin" 50              | Out-Null
        $script:cutoff = (Get-Date).AddHours(-24)
    }

    It 'decides freshness per file, not per folder' {
        $plan = Get-DeletePlan -Root $root -Fresh $true -Cutoff $cutoff
        $plan.KeptFresh | Should -Be 1
        $plan.KeptBytes | Should -Be 300
        $plan.Files | Should -Contain "$root\mixed\old.bin"
        $plan.Files | Should -Not -Contain "$root\mixed\new.bin"
        $plan.Bytes | Should -Be 350
    }
    It 'collapses a folder only when nothing under it is kept' {
        $plan = Get-DeletePlan -Root $root -Fresh $true -Cutoff $cutoff
        $plan.Collapse | Should -Contain "$root\old"
        $plan.Collapse | Should -Not -Contain "$root\old\deep"   # its parent already goes whole
        $plan.Collapse | Should -Not -Contain "$root\mixed"      # holds a fresh file
    }
    It 'never collapses the target root itself' {
        $plan = Get-DeletePlan -Root $root -Fresh $false -Cutoff $cutoff
        $plan.Collapse | Should -Not -Contain $root
        $plan.KeptFresh | Should -Be 0
    }
    It 'does not follow a junction out of the target' {
        $outside = Join-Path $TestDrive ("outside-" + [guid]::NewGuid())
        New-TestFile "$outside\precious.txt" | Out-Null
        New-Item -ItemType Junction -Path "$root\link" -Target $outside | Out-Null
        $plan = Get-DeletePlan -Root $root -Fresh $false -Cutoff $cutoff
        $plan.Files | Where-Object { $_ -like '*precious*' } | Should -BeNullOrEmpty
        $plan.Collapse | Should -Not -Contain "$root\link"
    }
}

Describe 'Clear-TreeContents (permanent mode)' {
    It 'removes old files, keeps fresh ones and keeps the target folder' {
        $root = Join-Path $TestDrive 'clear'
        New-TestFile "$root\old\a.bin" | Out-Null
        New-TestFile "$root\mixed\old.bin" | Out-Null
        New-TestFile "$root\mixed\new.bin" -AgeDays 0 | Out-Null
        $r = Clear-TreeContents -Path $root -Fresh $true -Cutoff (Get-Date).AddHours(-24) -Recycle $false
        $r.KeptFresh | Should -Be 1
        $r.Locked | Should -Be 0
        Test-Path $root | Should -BeTrue
        Test-Path "$root\old" | Should -BeFalse
        Test-Path "$root\mixed\old.bin" | Should -BeFalse
        Test-Path "$root\mixed\new.bin" | Should -BeTrue
    }
    It 'leaves the far side of a junction untouched' {
        $root = Join-Path $TestDrive 'clear-j'
        $outside = Join-Path $TestDrive 'clear-j-outside'
        New-TestFile "$outside\precious.txt" | Out-Null
        New-TestFile "$root\junk.bin" | Out-Null
        New-Item -ItemType Junction -Path "$root\link" -Target $outside | Out-Null
        Clear-TreeContents -Path $root -Fresh $false -Cutoff (Get-Date) -Recycle $false | Out-Null
        Test-Path "$root\junk.bin" | Should -BeFalse
        Test-Path "$outside\precious.txt" | Should -BeTrue
    }
    It 'returns an empty result for a missing folder' {
        $r = Clear-TreeContents -Path (Join-Path $TestDrive 'missing') -Fresh $true -Cutoff (Get-Date) -Recycle $false
        $r.Attempted | Should -Be 0
    }
}

Describe 'Remove-TargetItem (permanent mode)' {
    It 'removes an item whole when nothing in it is fresh' {
        $item = Join-Path $TestDrive 'ext\pub.ext-1.0.0'
        New-TestFile "$item\package.json" | Out-Null
        New-TestFile "$item\dist\main.js" | Out-Null
        $r = Remove-TargetItem -Path $item -Fresh $true -Cutoff (Get-Date).AddHours(-24) -Recycle $false
        $r.Whole | Should -BeTrue
        Test-Path $item | Should -BeFalse
    }
    It 'keeps the item and its fresh files when something inside is fresh' {
        $item = Join-Path $TestDrive 'ext\.d744f619-74e4-458e-8611-f8f109043d71'
        New-TestFile "$item\old.js" | Out-Null
        New-TestFile "$item\installing.js" -AgeDays 0 | Out-Null
        $r = Remove-TargetItem -Path $item -Fresh $true -Cutoff (Get-Date).AddHours(-24) -Recycle $false
        $r.Whole | Should -BeFalse
        $r.KeptFresh | Should -Be 1
        Test-Path "$item\installing.js" | Should -BeTrue
        Test-Path "$item\old.js" | Should -BeFalse
    }
}

Describe 'Remove-Batch (permanent mode)' {
    It 'removes files and folders and counts what it could not' {
        $a = New-TestFile (Join-Path $TestDrive 'batch\a.bin')
        $d = Split-Path -Parent (New-TestFile (Join-Path $TestDrive 'batch\dir\b.bin'))
        $locked = 0
        Remove-Batch @($a, $d) $false ([ref]$locked) | Should -BeFalse
        $locked | Should -Be 0
        Test-Path $a | Should -BeFalse
        Test-Path $d | Should -BeFalse
    }
}
