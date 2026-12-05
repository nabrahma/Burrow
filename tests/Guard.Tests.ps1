BeforeAll { . (Join-Path $PSScriptRoot 'TestSetup.ps1') }

Describe 'Test-CriticalPath' {
    BeforeAll {
        $script:list = @(
            [pscustomobject]@{ Path = 'c:\u\.ssh'; Name = 'SSH keys'; Why = 'w'; Scope = 'Tree'; Group = 'credentials' }
            [pscustomobject]@{ Path = 'c:\u\chrome\user data'; Name = 'Browser profiles'; Why = 'w'; Scope = 'Self'; Group = 'data' }
        )
    }
    It 'refuses a Tree location, anything inside it and anything containing it' {
        (Test-CriticalPath 'C:\u\.ssh' $list).Name          | Should -Be 'SSH keys'
        (Test-CriticalPath 'C:\u\.ssh\id_rsa' $list).Name   | Should -Be 'SSH keys'
        (Test-CriticalPath 'C:\u' $list).Name               | Should -Be 'SSH keys'
    }
    It 'lets named things inside a Self location go, but never the location or its parents' {
        Test-CriticalPath 'C:\u\Chrome\User Data\Default\Cache' $list | Should -BeNullOrEmpty
        (Test-CriticalPath 'C:\u\Chrome\User Data' $list).Name | Should -Be 'Browser profiles'
        (Test-CriticalPath 'C:\u\Chrome' $list).Name           | Should -Be 'Browser profiles'
    }
    It 'ignores unrelated paths and look-alike names' {
        Test-CriticalPath 'C:\u\.sshtool' $list | Should -BeNullOrEmpty
        Test-CriticalPath 'D:\data' $list | Should -BeNullOrEmpty
    }
}

Describe 'The real critical list' {
    It 'protects <_>' -ForEach @(
        "$env:USERPROFILE\.ssh", "$env:USERPROFILE\.ssh\id_ed25519", "$env:APPDATA\Microsoft\Protect",
        "$env:LOCALAPPDATA\Microsoft\Credentials", "$env:SystemRoot\Prefetch", "$env:SystemRoot\Fonts",
        "$env:ProgramData\Microsoft\Search", "$env:USERPROFILE\Saved Games", "$env:LOCALAPPDATA\wsl",
        "$env:SystemRoot\System32\drivers", "$env:LOCALAPPDATA\Google", "$env:USERPROFILE\.aws\credentials"
    ) {
        Test-CriticalPath $_ | Should -Not -BeNullOrEmpty
        { Assert-SafePath $_ } | Should -Throw
    }
    It 'still allows browser cache folders inside a profile' {
        Test-CriticalPath "$env:LOCALAPPDATA\Google\Chrome\User Data\Default\Cache" | Should -BeNullOrEmpty
        Test-CriticalPath "$env:LOCALAPPDATA\Microsoft\Edge\User Data\Profile 1\Code Cache" | Should -BeNullOrEmpty
    }
    It 'protects wallet extensions and site data inside every browser profile' {
        $real = $env:LOCALAPPDATA
        try {
            $env:LOCALAPPDATA = Join-Path $TestDrive 'local'
            New-Item -ItemType Directory "$env:LOCALAPPDATA\Google\Chrome\User Data\Profile 2" -Force | Out-Null
            $script:CriticalCache = $null
            $p = "$env:LOCALAPPDATA\Google\Chrome\User Data\Profile 2"
            (Test-CriticalPath "$p\Local Extension Settings\nkbihfbeogaeaoehlefnkodbefgpgknn").Group | Should -Be 'credentials'
            Test-CriticalPath "$p\IndexedDB" | Should -Not -BeNullOrEmpty
            Test-CriticalPath "$p\Cache" | Should -BeNullOrEmpty
        } finally { $env:LOCALAPPDATA = $real; $script:CriticalCache = $null }
    }
    It 'says why it refused' {
        { Assert-SafePath "$env:USERPROFILE\.ssh" } | Should -Throw '*critical: SSH*'
    }
}

Describe 'Test-SensitiveFile' {
    BeforeAll {
        $script:d = Join-Path $TestDrive 'files'
        New-Item -ItemType Directory -Path $d -Force | Out-Null
        Set-Content "$d\server.pem" "-----BEGIN RSA PRIVATE KEY-----`nabc"
        Set-Content "$d\ca.pem" "-----BEGIN CERTIFICATE-----`nabc"
    }
    It 'flags <Name>' -ForEach @(
        @{ Name = 'id_rsa' }, @{ Name = 'id_ed25519' }, @{ Name = 'passwords.kdbx' }, @{ Name = 'wallet.dat' },
        @{ Name = '.env' }, @{ Name = '.env.production' }, @{ Name = 'release.jks' }, @{ Name = 'mail.pst' },
        @{ Name = 'disk.vhdx' }, @{ Name = 'Login Data' }, @{ Name = 'main.tfstate' }
    ) {
        Test-SensitiveFile (Join-Path $TestDrive $Name) | Should -Not -BeNullOrEmpty
    }
    It 'does not flag <Name>' -ForEach @(
        @{ Name = 'id_rsa.pub' }, @{ Name = '.env.example' }, @{ Name = 'photo.jpg' }, @{ Name = 'notes.txt' }
    ) {
        Test-SensitiveFile (Join-Path $TestDrive $Name) | Should -BeNullOrEmpty
    }
    It 'reads a .pem and flags it only when it holds a private key' {
        Test-SensitiveFile "$d\server.pem" | Should -Be 'private key'
        Test-SensitiveFile "$d\ca.pem" | Should -BeNullOrEmpty
    }
}

Describe 'Find-SensitiveContent' {
    BeforeAll {
        $script:root = Join-Path $TestDrive 'scan'
        New-TestFile "$root\keys\id_rsa" | Out-Null
        New-TestFile "$root\keys\id_rsa.pub" | Out-Null
        New-TestFile "$root\vault\me.kdbx" | Out-Null
        New-TestFile "$root\project\.git\HEAD" | Out-Null
        New-TestFile "$root\project\src\main.c" | Out-Null
        New-Item -ItemType Directory -Path "$root\project\node_modules\pkg" -Force | Out-Null
        Set-Content "$root\project\node_modules\pkg\test.pem" "-----BEGIN PRIVATE KEY-----"
        New-TestFile "$root\photos\a.jpg" | Out-Null
    }
    It 'finds keys, vaults and repositories, and nothing else' {
        $r = Find-SensitiveContent $root
        $r.Truncated | Should -BeFalse
        $leaves = $r.Hits | ForEach-Object { Split-Path $_.Path -Leaf }
        $leaves | Should -Contain 'id_rsa'
        $leaves | Should -Contain 'me.kdbx'
        $leaves | Should -Contain '.git'
        $leaves | Should -Not -Contain 'id_rsa.pub'
        $leaves | Should -Not -Contain 'test.pem'   # dependency folders are not scanned
        $leaves | Should -Not -Contain 'a.jpg'
    }
    It 'says when it stopped early instead of pretending it checked everything' {
        (Find-SensitiveContent $root -MaxEntries 3).Truncated | Should -BeTrue
    }
    It 'checks a single file by name' {
        (Find-SensitiveContent "$root\vault\me.kdbx").Hits.Count | Should -Be 1
        (Find-SensitiveContent "$root\photos\a.jpg").Hits.Count | Should -Be 0
    }
}

Describe 'Test-CloudSyncPath' {
    It 'recognises paths inside a synced folder' {
        $roots = @([pscustomobject]@{ Name = 'OneDrive'; Path = 'C:\Users\me\OneDrive' })
        (Test-CloudSyncPath 'C:\Users\me\OneDrive\Documents\cv.docx' $roots).Name | Should -Be 'OneDrive'
        Test-CloudSyncPath 'C:\Users\me\OneDriveBackup' $roots | Should -BeNullOrEmpty
    }
}

Describe 'Recycle Bin policy' {
    AfterEach { Clear-FakeBinPolicy }

    It 'refuses when the drive has no bin, and when an item is bigger than the bin' {
        $off = [pscustomobject]@{ Drive = 'X:'; Enabled = $false; MaxBytes = 0; Why = 'a removable drive has no Recycle Bin' }
        Test-RecycleRefusal 10 $off | Should -Be 'a removable drive has no Recycle Bin'
        $small = [pscustomobject]@{ Drive = 'X:'; Enabled = $true; MaxBytes = 1MB; Why = '' }
        Test-RecycleRefusal 2MB $small | Should -BeLike 'too big for the Recycle Bin*'
        Test-RecycleRefusal 512KB $small | Should -BeNullOrEmpty
    }
    It 'reads a real policy for the system drive' {
        $p = Get-RecycleBinPolicy "$env:SystemDrive\Windows"
        $p.Enabled | Should -BeTrue
        $p.MaxBytes | Should -BeGreaterThan 0
    }
    It 'knows a network share has no bin' {
        (Get-RecycleBinPolicy '\\server\share\file.txt').Enabled | Should -BeFalse
    }
    It 'never deletes permanently in Recycle Bin mode when the drive has no bin' {
        $root = Join-Path $TestDrive 'nobin'
        New-TestFile "$root\a\x.bin" 300 | Out-Null
        New-TestFile "$root\y.bin" 300 | Out-Null
        Set-FakeBinPolicy -Enabled $false
        $r = Clear-TreeContents -Path $root -Fresh $false -Cutoff (Get-Date) -Recycle $true
        $r.NoBin | Should -Not -BeNullOrEmpty
        Test-Path "$root\a\x.bin" | Should -BeTrue
        Test-Path "$root\y.bin" | Should -BeTrue
    }
    It 'refuses files bigger than the bin instead of letting Windows delete them' {
        $root = Join-Path $TestDrive 'toobig'
        New-TestFile "$root\a\big1.bin" 4096 | Out-Null
        New-TestFile "$root\big2.bin" 4096 | Out-Null
        Set-FakeBinPolicy -Enabled $true -MaxBytes 1024
        $r = Clear-TreeContents -Path $root -Fresh $false -Cutoff (Get-Date) -Recycle $true
        $r.TooBig | Should -Be 2
        Test-Path "$root\a\big1.bin" | Should -BeTrue
        Test-Path "$root\big2.bin" | Should -BeTrue
    }
    It 'Remove-Batch refuses an item bigger than the bin' {
        $f = New-TestFile (Join-Path $TestDrive 'rb\big.bin') 4096
        Set-FakeBinPolicy -Enabled $true -MaxBytes 1024
        $locked = 0
        Remove-Batch @($f) $true ([ref]$locked) | Out-Null
        $locked | Should -Be 1
        Test-Path $f | Should -BeTrue
    }
}
