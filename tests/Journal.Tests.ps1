BeforeAll {
    . (Join-Path $PSScriptRoot 'TestSetup.ps1')

    # Builds a Windows 10 ($I version 2) Recycle Bin index file.
    function New-IndexFile {
        param([string]$Path, [string]$Original, [int64]$Size, [datetime]$Deleted)
        $name = [Text.Encoding]::Unicode.GetBytes($Original + [char]0)
        $ms = New-Object IO.MemoryStream
        $bw = New-Object IO.BinaryWriter $ms
        $bw.Write([int64]2); $bw.Write($Size); $bw.Write($Deleted.ToFileTime())
        $bw.Write([int32]($Original.Length + 1)); $bw.Write($name); $bw.Flush()
        [IO.File]::WriteAllBytes($Path, $ms.ToArray())
    }
}

Describe 'Run journal' {
    BeforeEach {
        Initialize-BurrowPath -DataDir (Join-Path $TestDrive ([guid]::NewGuid()))
    }
    It 'records a run, its items and its size' {
        Start-BurrowRun -Tab 'clean' -Mode 'recycle' -Targets @('npm cache') | Out-Null
        Add-RunItem @('C:\a', 'C:\b')
        Add-RunItem @('C:\c')
        Complete-BurrowRun -Bytes 4096
        $runs = @(Get-BurrowRun)
        $runs | Should -HaveCount 1
        $runs[0].Items | Should -Be 3
        $runs[0].Bytes | Should -Be 4096
        $runs[0].Mode | Should -Be 'recycle'
        $runs[0].Restored | Should -BeFalse
        Get-Content (Join-Path (Get-JournalDir) "$($runs[0].Id).txt") | Should -Be @('C:\a', 'C:\b', 'C:\c')
    }
    It 'ignores items when no run is open' {
        { Add-RunItem @('C:\x') } | Should -Not -Throw
        @(Get-BurrowRun) | Should -HaveCount 0
    }
}

Describe 'Read-RecycleBinIndex' {
    It 'parses a version 2 index file' {
        $i = Join-Path $TestDrive '$IABC123.txt'
        $when = (Get-Date).AddMinutes(-5)
        New-IndexFile $i 'C:\Users\me\file.txt' 1234 $when
        $e = Read-RecycleBinIndex $i
        $e.Original | Should -Be 'C:\Users\me\file.txt'
        $e.Size | Should -Be 1234
        [math]::Abs(($e.Deleted - $when).TotalSeconds) | Should -BeLessThan 1
        $e.Data | Should -Be (Join-Path $TestDrive '$RABC123.txt')
    }
}

Describe 'Restore-BurrowRun' {
    BeforeEach {
        Initialize-BurrowPath -DataDir (Join-Path $TestDrive ([guid]::NewGuid()))
        $script:bin  = Join-Path $TestDrive ("bin-" + [guid]::NewGuid())
        $script:orig = Join-Path $TestDrive ("orig-" + [guid]::NewGuid())
        New-Item -ItemType Directory -Path $bin, $orig -Force | Out-Null

        $run = Start-BurrowRun -Tab 'clean' -Mode 'recycle' -Targets @('t')
        $script:runId = $run.Id
        # Three items "recycled" by this run: a file, a folder, and one that
        # Windows has since purged from the bin.
        Add-RunItem @("$orig\a.txt", "$orig\dir", "$orig\gone.txt")
        Complete-BurrowRun -Bytes 30
        $now = Get-Date
        Set-Content "$bin\`$R000001.txt" 'hello'
        New-IndexFile "$bin\`$I000001.txt" "$orig\a.txt" 5 $now
        New-Item -ItemType Directory -Path "$bin\`$R000002" | Out-Null
        Set-Content "$bin\`$R000002\inner.txt" 'x'
        New-IndexFile "$bin\`$I000002" "$orig\dir" 1 $now
        # Something unrelated in the bin must be left alone.
        Set-Content "$bin\`$R000003.txt" 'other'
        New-IndexFile "$bin\`$I000003.txt" "$orig\unrelated.txt" 5 $now
    }

    It 'puts every item back where it came from' {
        $r = Restore-BurrowRun -RunId $runId -BinDirs @($bin)
        $r.Error | Should -BeNullOrEmpty
        $r.Restored | Should -Be 2
        $r.Missing | Should -Be 1
        Get-Content "$orig\a.txt" | Should -Be 'hello'
        Test-Path "$orig\dir\inner.txt" | Should -BeTrue
        Test-Path "$bin\`$I000001.txt" | Should -BeFalse
        Test-Path "$bin\`$R000003.txt" | Should -BeTrue
        (Get-BurrowRun | Where-Object Id -eq $runId).Restored | Should -BeTrue
    }
    It 'never overwrites something that already exists' {
        Set-Content "$orig\a.txt" 'new file'
        $r = Restore-BurrowRun -RunId $runId -BinDirs @($bin)
        $r.Conflicts | Should -Contain "$orig\a.txt"
        Get-Content "$orig\a.txt" | Should -Be 'new file'
        Test-Path "$bin\`$R000001.txt" | Should -BeTrue
    }
    It 'changes nothing in a dry run' {
        $r = Restore-BurrowRun -RunId $runId -BinDirs @($bin) -DryRun
        $r.Restored | Should -Be 2
        Test-Path "$orig\a.txt" | Should -BeFalse
        Test-Path "$bin\`$R000001.txt" | Should -BeTrue
    }
    It 'refuses to restore a permanent run' {
        Start-BurrowRun -Tab 'purge' -Mode 'permanent' -Targets @('x') | Out-Null
        $id = $script:CurrentRun.Id
        Complete-BurrowRun -Bytes 1
        (Restore-BurrowRun -RunId $id -BinDirs @($bin)).Error | Should -BeLike '*permanently*'
    }
}
