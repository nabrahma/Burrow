BeforeAll { . (Join-Path $PSScriptRoot 'TestSetup.ps1') }

Describe 'Find-BuildArtifacts' {
    BeforeAll {
        $script:root = Join-Path $TestDrive 'projects'
        # A real Node project.
        New-TestFile "$root\web\package.json" | Out-Null
        New-TestFile "$root\web\node_modules\pkg\big.bin" 2MB | Out-Null
        New-TestFile "$root\web\node_modules\pkg\node_modules\inner\big.bin" 2MB | Out-Null
        # A folder called build with no project marker: hand-written, never touched.
        New-TestFile "$root\notes\build\chapter.bin" 2MB | Out-Null
        # A Rust project.
        New-TestFile "$root\crate\Cargo.toml" | Out-Null
        New-TestFile "$root\crate\target\debug\app.bin" 2MB | Out-Null
        # A project the user protected.
        New-TestFile "$root\guarded\package.json" | Out-Null
        New-TestFile "$root\guarded\node_modules\x\big.bin" 2MB | Out-Null
        # Too small to matter.
        New-TestFile "$root\tiny\package.json" | Out-Null
        New-TestFile "$root\tiny\node_modules\x\small.bin" 10KB | Out-Null

        $script:White = @("$root\guarded".ToLower())
        $script:found = New-Object System.Collections.ArrayList
        Find-BuildArtifacts -Roots @($root) -Results $found -MinBytes 1MB
        $script:White = @()
    }

    It 'finds artifacts inside real projects' {
        $found.Path | Should -Contain "$root\web\node_modules"
        $found.Path | Should -Contain "$root\crate\target"
        ($found | Where-Object Path -eq "$root\crate\target").Kind | Should -Be 'Rust'
    }
    It 'reports the whole artifact once, not the nested copies inside it' {
        @($found | Where-Object { $_.Path -like "$root\web\*" }) | Should -HaveCount 1
        ($found | Where-Object Path -eq "$root\web\node_modules").Bytes | Should -Be (4MB)
    }
    It 'ignores a folder whose parent has no marker file' {
        $found.Path | Should -Not -Contain "$root\notes\build"
    }
    It 'hides whitelisted projects' {
        $found.Path | Where-Object { $_ -like "$root\guarded*" } | Should -BeNullOrEmpty
    }
    It 'skips artifacts below the size floor' {
        $found.Path | Should -Not -Contain "$root\tiny\node_modules"
    }
    It 'records the project and how long it has been idle' {
        $web = $found | Where-Object Path -eq "$root\web\node_modules"
        $web.Project | Should -Be "$root\web"
        $web.Days | Should -BeGreaterOrEqual 0
    }
}

Describe 'Test-ArtifactMarker' {
    It 'matches a wildcard marker such as *.csproj' {
        New-TestFile (Join-Path $TestDrive 'dotnet\App.csproj') | Out-Null
        Test-ArtifactMarker (Join-Path $TestDrive 'dotnet') '*.csproj' | Should -BeTrue
        Test-ArtifactMarker (Join-Path $TestDrive 'dotnet') '*.uproject' | Should -BeFalse
    }
    It 'treats an empty marker as always present' {
        Test-ArtifactMarker $TestDrive '' | Should -BeTrue
    }
}

Describe 'Find-BigFiles' {
    It 'finds files over the threshold and does not walk into node_modules' {
        $root = Join-Path $TestDrive 'big'
        New-TestFile "$root\video.bin" 2MB | Out-Null
        New-TestFile "$root\note.txt" 10KB | Out-Null
        New-TestFile "$root\app\node_modules\huge.bin" 3MB | Out-Null
        $res = New-Object System.Collections.ArrayList
        Find-BigFiles -Roots @($root) -MinBytes 1MB -Results $res
        $res.Name | Should -Be @('video.bin')
        $res[0].Bytes | Should -Be (2MB)
    }
}

Describe 'Purge protects what was left in build output' {
    It 'never offers a build folder holding a key, or one holding a whole repository' {
        $root = Join-Path $TestDrive 'protect'
        New-TestFile "$root\app\package.json" | Out-Null
        New-TestFile "$root\app\build\bundle.js" 2MB | Out-Null
        New-TestFile "$root\app\build\release.jks" | Out-Null          # signing keystore
        New-TestFile "$root\lib\package.json" | Out-Null
        New-TestFile "$root\lib\dist\big.bin" 2MB | Out-Null
        New-TestFile "$root\lib\dist\vendor\.git\HEAD" | Out-Null      # a repository inside dist
        New-TestFile "$root\ok\package.json" | Out-Null
        New-TestFile "$root\ok\dist\big.bin" 2MB | Out-Null
        $found = New-Object System.Collections.ArrayList
        $progress = @{}
        Find-BuildArtifacts -Roots @($root) -Results $found -Progress $progress -MinBytes 1MB
        $found.Path | Should -Be @("$root\ok\dist")
        $progress.Protected | Should -Be 2
    }
}
