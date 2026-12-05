BeforeAll { . (Join-Path $PSScriptRoot 'TestSetup.ps1') }

Describe 'Format-Size' {
    It 'formats <Bytes> bytes as "<Text>"' -ForEach @(
        @{ Bytes = 0;           Text = '-' }
        @{ Bytes = 2048;        Text = '2 KB' }
        @{ Bytes = 5MB;         Text = '5 MB' }
        @{ Bytes = 1.5GB;       Text = '1.50 GB' }
    ) {
        Format-Size $Bytes | Should -Be $Text
    }
}

Describe 'Test-Whitelisted' {
    It 'matches the path itself and anything under it, case-insensitively' {
        Test-Whitelisted 'C:\Keep'          -List @('c:\keep') | Should -BeTrue
        Test-Whitelisted 'C:\KEEP\deep\x'   -List @('c:\keep') | Should -BeTrue
        Test-Whitelisted 'C:\Keep\'         -List @('c:\keep') | Should -BeTrue
    }
    It 'does not match a sibling that merely shares a prefix' {
        Test-Whitelisted 'C:\Keeper' -List @('c:\keep') | Should -BeFalse
    }
    It 'is false with an empty whitelist or an empty path' {
        Test-Whitelisted 'C:\Keep' -List @() | Should -BeFalse
        Test-Whitelisted ''        -List @('c:\keep') | Should -BeFalse
    }
}

Describe 'Get-Whitelist' {
    It 'skips comments and blanks, expands variables, trims and lowercases' {
        $f = Join-Path $TestDrive 'whitelist.txt'
        @('# a comment', '', '   ', 'D:\Work\Keep\', '%SystemRoot%\Custom', '  # indented comment') |
            Set-Content -LiteralPath $f
        $w = Get-Whitelist -Path $f
        $w | Should -HaveCount 2
        $w | Should -Contain 'd:\work\keep'
        $w | Should -Contain ("$env:SystemRoot\custom".ToLower())
    }
    It 'returns nothing when the file does not exist' {
        @(Get-Whitelist -Path (Join-Path $TestDrive 'missing.txt')) | Should -HaveCount 0
    }
}

Describe 'Assert-SafePath' {
    BeforeEach { $script:White = @() }
    AfterAll   { $script:White = @() }

    It 'refuses <Why>' -ForEach @(
        @{ Why = 'a drive root';         Path = 'C:\' }
        @{ Why = 'a bare drive';         Path = 'D:' }
        @{ Why = 'a relative path';      Path = 'some\folder' }
        @{ Why = 'an empty path';        Path = '' }
    ) {
        { Assert-SafePath $Path } | Should -Throw
    }
    It 'refuses protected locations built from the environment' {
        foreach ($p in @($env:SystemRoot, $env:USERPROFILE, $env:LOCALAPPDATA, $env:APPDATA,
                         $env:ProgramFiles, $env:ProgramData, "$env:USERPROFILE\Documents",
                         "$env:USERPROFILE\Downloads", "$env:USERPROFILE\Desktop")) {
            { Assert-SafePath $p } | Should -Throw '*protected*' -Because $p
            { Assert-SafePath "$p\" } | Should -Throw -Because "$p with a trailing slash"
        }
    }
    It 'refuses a whitelisted path, at delete time' {
        $script:White = @('c:\guarded')
        { Assert-SafePath 'C:\guarded\cache' } | Should -Throw '*whitelisted*'
    }
    It 'allows an ordinary folder' {
        Assert-SafePath (Join-Path $env:LOCALAPPDATA 'npm-cache\_cacache') | Should -BeTrue
    }
}

Describe 'Get-TreeBytes' {
    It 'sums every file under a folder' {
        New-TestFile (Join-Path $TestDrive 'tree\a.bin') 1000
        New-TestFile (Join-Path $TestDrive 'tree\sub\b.bin') 2500
        Get-TreeBytes (Join-Path $TestDrive 'tree') | Should -Be 3500
    }
    It 'returns the length of a single file' {
        $f = New-TestFile (Join-Path $TestDrive 'one.bin') 4321
        Get-TreeBytes $f | Should -Be 4321
    }
    It 'returns 0 for a missing or empty path' {
        Get-TreeBytes (Join-Path $TestDrive 'nope') | Should -Be 0
        Get-TreeBytes '' | Should -Be 0
    }
    It 'sizes an in-use system file such as the page file without opening it' -Skip:(-not @(([IO.DirectoryInfo]"$env:SystemDrive\").GetFiles('pagefile.sys')).Count) {
        Get-TreeBytes "$env:SystemDrive\pagefile.sys" | Should -BeGreaterThan 0
    }
}

Describe 'Invoke-TreeWalk' {
    It 'visits files, skips named folders and honours a prune' {
        New-TestFile (Join-Path $TestDrive 'walk\keep\a.txt')
        New-TestFile (Join-Path $TestDrive 'walk\.git\b.txt')
        New-TestFile (Join-Path $TestDrive 'walk\pruned\c.txt')
        $seen = New-Object System.Collections.ArrayList
        Invoke-TreeWalk -Root (Join-Path $TestDrive 'walk') -SkipNames @('.git') `
            -OnDir { param($d) [IO.Path]::GetFileName($d) -eq 'pruned' } `
            -OnFile { param($f) [void]$seen.Add($f.Name) }
        $seen | Should -Be @('a.txt')
    }
}
