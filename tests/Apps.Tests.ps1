BeforeAll { . (Join-Path $PSScriptRoot 'TestSetup.ps1') }

Describe 'Split-UninstallString' {
    It 'splits <Raw>' -ForEach @(
        @{ Raw = '"C:\Program Files\Foo\uninst.exe" /S';  File = 'C:\Program Files\Foo\uninst.exe'; Expected = '/S' }
        @{ Raw = 'C:\Program Files\Foo\uninst.exe /S';    File = 'C:\Program Files\Foo\uninst.exe'; Expected = '/S' }
        @{ Raw = 'C:\Program Files\Foo\uninst.exe';       File = 'C:\Program Files\Foo\uninst.exe'; Expected = '' }
        @{ Raw = '"C:\Foo\setup.exe"';                    File = 'C:\Foo\setup.exe';                Expected = '' }
        @{ Raw = 'rundll32.exe "C:\x\y.dll",Uninstall';   File = 'rundll32.exe';                    Expected = '"C:\x\y.dll",Uninstall' }
    ) {
        $r = Split-UninstallString $Raw
        $r.FilePath  | Should -Be $File
        $r.Arguments | Should -Be $Expected
    }

    It 'turns MsiExec /I (repair) into /X (uninstall)' -ForEach @(
        @{ Raw = 'MsiExec.exe /I{11111111-2222-3333-4444-555555555555}';   Expected = '/X{11111111-2222-3333-4444-555555555555}' }
        @{ Raw = 'MsiExec.exe /i {11111111-2222-3333-4444-555555555555}';  Expected = '/X {11111111-2222-3333-4444-555555555555}' }
        @{ Raw = 'msiexec /I{11111111-2222-3333-4444-555555555555} /qn';   Expected = '/X{11111111-2222-3333-4444-555555555555} /qn' }
    ) {
        (Split-UninstallString $Raw).Arguments | Should -Be $Expected
    }

    It 'leaves MsiExec /X alone' {
        (Split-UninstallString 'MsiExec.exe /X{11111111-2222-3333-4444-555555555555}').Arguments |
            Should -Be '/X{11111111-2222-3333-4444-555555555555}'
    }
    It 'does not rewrite /I for programs other than msiexec' {
        (Split-UninstallString '"C:\Foo\uninst.exe" /I{abc}').Arguments | Should -Be '/I{abc}'
    }
}

Describe 'Get-LeftoverTerms' {
    It 'keeps distinctive words' {
        Get-LeftoverTerms @('Blender 4.2 (x64)') | Should -Be @('Blender')
    }
    It 'drops vendor and generic words that would match unrelated folders' {
        Get-LeftoverTerms @('Microsoft Visual C++ 2015-2022 Redistributable (x64)') | Should -BeNullOrEmpty
        Get-LeftoverTerms @('NVIDIA Graphics Driver 560.94') | Should -BeNullOrEmpty
        Get-LeftoverTerms @('Google Chrome') | Should -Be @('Chrome')
    }
    It 'dedupes across several apps' {
        Get-LeftoverTerms @('Krita (x64)', 'Krita Plugins') | Should -Be @('Krita')
    }
}

Describe 'Test-SharedLocation' {
    It 'is true for the same folder, a parent, or a child of an installed app' {
        $locs = @('C:\Program Files\Acme\Studio')
        Test-SharedLocation 'C:\Program Files\Acme\Studio'      $locs | Should -BeTrue
        Test-SharedLocation 'C:\Program Files\Acme'             $locs | Should -BeTrue
        Test-SharedLocation 'C:\Program Files\Acme\Studio\Bin'  $locs | Should -BeTrue
    }
    It 'is false for an unrelated folder that only shares a prefix' {
        Test-SharedLocation 'C:\Program Files\AcmeTools' @('C:\Program Files\Acme') | Should -BeFalse
    }
}
