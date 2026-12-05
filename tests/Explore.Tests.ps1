BeforeAll { . (Join-Path $PSScriptRoot 'TestSetup.ps1') }

Describe 'Get-FolderUsage' {
    It 'lists files and sizes folders, without following junctions' {
        $root = Join-Path $TestDrive 'usage'
        New-TestFile "$root\big\a.bin" 3000 | Out-Null
        New-TestFile "$root\big\sub\b.bin" 2000 | Out-Null
        New-TestFile "$root\loose.bin" 700 | Out-Null
        $outside = Join-Path $TestDrive 'usage-outside'
        New-TestFile "$outside\far.bin" 9000 | Out-Null
        New-Item -ItemType Junction -Path "$root\link" -Target $outside | Out-Null

        $res = New-Object System.Collections.ArrayList
        Get-FolderUsage -Path $root -Results $res
        $res | Should -HaveCount 3
        ($res | Where-Object Name -eq 'big').Bytes   | Should -Be 5000
        ($res | Where-Object Name -eq 'big').IsDir   | Should -BeTrue
        ($res | Where-Object Name -eq 'loose.bin').Bytes | Should -Be 700
        $link = $res | Where-Object Name -eq 'link'
        $link.Reparse | Should -BeTrue
        $link.Bytes   | Should -Be 0
    }
}

Describe 'Find-KnownLocation' {
    BeforeAll {
        $script:index = @(
            [pscustomobject]@{ Path = 'c:\users\me\appdata\local\npm-cache'; Name = 'npm cache'; Note = 'n'; Risk = 'safe'; System = $false }
            [pscustomobject]@{ Path = 'c:\users\me\appdata\local\wsl\{x}\ext4.vhdx'; Name = 'WSL Linux disks'; Note = 'n'; Risk = 'manual'; System = $false }
        )
    }
    It 'names a known location and anything inside it' {
        (Find-KnownLocation 'C:\Users\me\AppData\Local\npm-cache' $index).Label | Should -Be 'npm cache'
        (Find-KnownLocation 'C:\Users\me\AppData\Local\npm-cache\_npx\x' $index).Label | Should -Be 'npm cache'
    }
    It 'says what a parent folder contains' {
        $k = Find-KnownLocation 'C:\Users\me\AppData\Local' $index
        $k.Contains | Should -BeTrue
        $k.Label | Should -Be 'has: npm cache, WSL Linux disks'
    }
    It 'returns nothing for an unrelated folder' {
        Find-KnownLocation 'C:\Users\me\Music' $index | Should -BeNullOrEmpty
    }
    It 'builds an index from the real target table without error' {
        $idx = @(Get-KnownLocationIndex (Get-Targets))
        $idx.Count | Should -BeGreaterThan 20
        $idx.Name | Should -Contain 'Page file'
    }
}

Describe 'Test-SystemOwnedPath' {
    It 'protects <_>' -ForEach @(
        "$env:SystemRoot", "$env:SystemRoot\System32\drivers", "$env:ProgramFiles\Some App",
        "$env:SystemDrive\pagefile.sys", "$env:SystemDrive\System Volume Information"
    ) {
        Test-SystemOwnedPath $_ | Should -BeTrue
    }
    It 'does not protect user caches' {
        Test-SystemOwnedPath "$env:LOCALAPPDATA\npm-cache" | Should -BeFalse
        Test-SystemOwnedPath "$env:SystemDrive\NVIDIA" | Should -BeFalse
    }
}

Describe 'Get-OldInstaller' {
    It 'finds old installers at the top level only' {
        $dl = Join-Path $TestDrive 'Downloads'
        New-TestFile "$dl\setup-old.exe" -AgeDays 30 | Out-Null
        New-TestFile "$dl\tool.msi" -AgeDays 30 | Out-Null
        New-TestFile "$dl\fresh-setup.exe" -AgeDays 1 | Out-Null
        New-TestFile "$dl\photo.jpg" -AgeDays 30 | Out-Null
        New-TestFile "$dl\Projects\keep.exe" -AgeDays 30 | Out-Null
        $r = @(Get-OldInstaller -Roots $dl | ForEach-Object { Split-Path $_ -Leaf } | Sort-Object)
        $r | Should -Be @('setup-old.exe', 'tool.msi')
    }
}

Describe 'Git-tracked artifacts' -Skip:(-not (Get-Command git -ErrorAction SilentlyContinue)) {
    BeforeAll {
        $script:repo = Join-Path $TestDrive 'repo'
        New-TestFile "$repo\package.json" | Out-Null
        New-TestFile "$repo\dist\lib.js" 4096 | Out-Null          # committed build output
        New-TestFile "$repo\node_modules\x\index.js" 4096 | Out-Null
        git -C $repo init -q 2>$null | Out-Null
        git -C $repo add package.json dist/lib.js 2>$null | Out-Null
        $global:LASTEXITCODE = 0
    }
    It 'knows which folders Git tracks files in' {
        Test-GitTracked "$repo\dist" | Should -BeTrue
        Test-GitTracked "$repo\node_modules" | Should -BeFalse
    }
    It 'never offers a folder with tracked files to Purge' {
        $found = New-Object System.Collections.ArrayList
        $progress = @{}
        Find-BuildArtifacts -Roots @($repo) -Results $found -Progress $progress -MinBytes 1
        $found.Path | Should -Contain "$repo\node_modules"
        $found.Path | Should -Not -Contain "$repo\dist"
        $progress.Protected | Should -Be 1
    }
    It 'is false outside any repository' {
        New-TestFile (Join-Path $TestDrive 'norepo\dist\a.js') | Out-Null
        Test-GitTracked (Join-Path $TestDrive 'norepo\dist') | Should -BeFalse
    }
}
