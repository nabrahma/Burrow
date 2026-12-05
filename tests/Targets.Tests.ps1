BeforeDiscovery {
    # -ForEach data is built at discovery time, before BeforeAll runs.
    . (Join-Path $PSScriptRoot 'TestSetup.ps1')
    $script:allTargets = Get-Targets
}
BeforeAll { . (Join-Path $PSScriptRoot 'TestSetup.ps1') }

Describe 'The target table' {
    It 'has unique names' {
        $dupes = Get-Targets | Group-Object { $_.Name } | Where-Object Count -gt 1
        $dupes | Should -BeNullOrEmpty
    }

    It '<_.Name> is fully described' -ForEach $allTargets {
        $_.Cat    | Should -Not -BeNullOrEmpty
        $_.Note   | Should -Not -BeNullOrEmpty
        $_.What   | Should -Not -BeNullOrEmpty -Because 'the hover card must say what this is'
        $_.Impact | Should -Not -BeNullOrEmpty -Because 'the hover card must say what deleting it costs'
        $_.Risk   | Should -BeIn @('safe', 'slow', 'stutter', 'blocked', 'manual')
        $_.Kind   | Should -BeIn @('Contents', 'Command', 'ProfileCache', 'Items', 'DriverStore', 'RecycleBin', 'Info')
    }

    It '<_.Name> is consistent with its kind' -ForEach $allTargets {
        $t = $_   # inside switch, $_ becomes the value being switched on
        switch ($t.Kind) {
            'Command' { $t.Cmd | Should -BeOfType [scriptblock] }
            'Items'   { $t.Resolver | Should -Not -BeNullOrEmpty }
            'Info'    { $t.Risk | Should -BeIn @('blocked', 'manual') -Because 'Info rows are never deleted' }
        }
        if ($t.Risk -in 'blocked', 'manual') { $t.Kind | Should -Be 'Info' -Because 'only Info rows are refused at clean time' }
        if ($t.Resolver) { Get-Command $t.Resolver -CommandType Function | Should -Not -BeNullOrEmpty }
        if ($t.Closed)   { @($t.Closed) | ForEach-Object { $_ | Should -Not -Match '\.exe$' -Because 'Get-Process wants names without .exe' } }
    }

    It '<_.Name> only empties paths the guard allows' -ForEach ($allTargets | Where-Object { $_.Kind -in 'Contents', 'Command' }) {
        foreach ($p in @($_.Path) + @($_.Sweep | Where-Object { $_ })) {
            [IO.Path]::IsPathRooted($p) | Should -BeTrue -Because "$p must be absolute"
            { Assert-SafePath $p } | Should -Not -Throw -Because "$p must never be a protected location"
        }
    }
}

Describe 'Get-ProfileCachePaths' {
    It 'returns only cache folders inside real profiles' {
        $ud = Join-Path $TestDrive 'User Data'
        New-TestFile "$ud\Default\Cache\Cache_Data\f_0001" | Out-Null
        New-TestFile "$ud\Default\Login Data" | Out-Null
        New-TestFile "$ud\Profile 2\Code Cache\js\x" | Out-Null
        New-TestFile "$ud\Profile 2\Bookmarks" | Out-Null
        New-TestFile "$ud\Crashpad\Cache\x" | Out-Null
        $p = @(Get-ProfileCachePaths $ud)
        $p | Should -HaveCount 2
        $p | Should -Contain "$ud\Default\Cache"
        $p | Should -Contain "$ud\Profile 2\Code Cache"
    }
}

Describe 'Get-StaleEditorExtension' {
    BeforeEach {
        $script:ext = Join-Path $TestDrive ([guid]::NewGuid())
        foreach ($d in 'pub.ext-1.0.0', 'pub.ext-2.0.0', 'other.tool-0.5.0', 'lone.thing-1.0.0',
                       '.d744f619-74e4-458e-8611-f8f109043d71') {
            New-TestFile (Join-Path $ext "$d\package.json") | Out-Null
        }
        '{"pub.ext-1.0.0":true,"other.tool-0.5.0":true,"lone.thing-1.0.0":true}' |
            Set-Content -LiteralPath (Join-Path $ext '.obsolete')
    }

    It 'returns obsolete versions and broken installs, never a registered extension' {
        @(
            @{ relativeLocation = 'pub.ext-2.0.0' }
            @{ relativeLocation = 'other.tool-0.5.0' }   # listed obsolete, but still registered
        ) | ConvertTo-Json | Set-Content -LiteralPath (Join-Path $ext 'extensions.json')

        $r = @(Get-StaleEditorExtension -Roots $ext | ForEach-Object { Split-Path $_ -Leaf })
        $r | Should -Contain 'pub.ext-1.0.0'
        $r | Should -Contain 'lone.thing-1.0.0'
        $r | Should -Contain '.d744f619-74e4-458e-8611-f8f109043d71'
        $r | Should -Not -Contain 'pub.ext-2.0.0'
        $r | Should -Not -Contain 'other.tool-0.5.0'
    }

    It 'without extensions.json, only takes an obsolete folder that has a newer sibling' {
        $r = @(Get-StaleEditorExtension -Roots $ext | ForEach-Object { Split-Path $_ -Leaf })
        $r | Should -Contain 'pub.ext-1.0.0'
        $r | Should -Contain '.d744f619-74e4-458e-8611-f8f109043d71'
        $r | Should -Not -Contain 'lone.thing-1.0.0'
        $r | Should -Not -Contain 'pub.ext-2.0.0'
    }

    It 'ignores a root that does not exist' {
        @(Get-StaleEditorExtension -Roots (Join-Path $TestDrive 'nope')) | Should -HaveCount 0
    }
}

Describe 'Get-StalePlaywrightBuild' {
    It 'keeps the newest revision of each browser and returns the rest' {
        $pw = Join-Path $TestDrive 'ms-playwright'
        foreach ($d in 'chromium-1208', 'chromium-1254', 'chromium_headless_shell-1254',
                       'firefox-1300', 'firefox-1400', 'ffmpeg-1011', '.links') {
            New-Item -ItemType Directory -Path (Join-Path $pw $d) -Force | Out-Null
        }
        $r = @(Get-StalePlaywrightBuild -Roots $pw | ForEach-Object { Split-Path $_ -Leaf } | Sort-Object)
        $r | Should -Be @('chromium-1208', 'firefox-1300')
    }
}

Describe 'Measure-Target' {
    It 'sizes a target and drops whitelisted paths' {
        $a = Join-Path $TestDrive 'm\a'; $b = Join-Path $TestDrive 'm\b'
        New-TestFile "$a\x.bin" 1000 | Out-Null
        New-TestFile "$b\y.bin" 3000 | Out-Null
        $t = @{ Cat = 'T'; Name = 'Test'; Kind = 'Contents'; Risk = 'safe'; Path = @($a, $b)
                Note = 'n'; What = 'w'; Impact = 'i' }
        (Measure-Target -Target $t -Index 0).Bytes | Should -Be 4000

        $script:White = @($b.ToLower())
        try {
            $m = Measure-Target -Target $t -Index 0
            $m.Bytes | Should -Be 1000
            $m.Paths | Should -Be @($a)
        } finally { $script:White = @() }
    }
    It 'resolves an Items target through its resolver' {
        $pw = Join-Path $TestDrive 'pw2'
        New-TestFile "$pw\chromium-1\a.bin" 500 | Out-Null
        New-TestFile "$pw\chromium-2\b.bin" 700 | Out-Null
        $t = @{ Cat = 'T'; Name = 'PW'; Kind = 'Items'; Risk = 'slow'; Path = @($pw)
                Resolver = 'Get-StalePlaywrightBuild'; Note = 'n'; What = 'w'; Impact = 'i' }
        $m = Measure-Target -Target $t -Index 3
        $m.Bytes | Should -Be 500
        $m.Index | Should -Be 3
    }
}
