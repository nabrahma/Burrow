# Checks on the repository itself: things that break Burrow before any code runs.

BeforeDiscovery {
    $root = Split-Path -Parent $PSScriptRoot
    $script:scripts = @(Get-ChildItem (Join-Path $root 'src'), (Join-Path $root 'tools'), (Join-Path $root 'tests') -Filter *.ps1 -Recurse |
        ForEach-Object { @{ Name = $_.Name; Path = $_.FullName } })
    $script:shipped = @(Get-ChildItem (Join-Path $root 'src'), (Join-Path $root 'tools') -Recurse -File -Include *.ps1, *.cmd, *.xaml |
        ForEach-Object { @{ Name = $_.Name; Path = $_.FullName } }) +
        @(Get-ChildItem $root -Filter *.cmd | ForEach-Object { @{ Name = $_.Name; Path = $_.FullName } })
}

BeforeAll { $script:root = Split-Path -Parent $PSScriptRoot }

Describe 'Every script parses' {
    It '<Name>' -ForEach $scripts {
        $tokens = $null; $errors = $null
        [void][System.Management.Automation.Language.Parser]::ParseFile($Path, [ref]$tokens, [ref]$errors)
        $errors | Should -BeNullOrEmpty
    }
}

Describe 'Shipped files are plain ASCII' {
    # Windows PowerShell 5.1 reads a .ps1 without a BOM in the system code page,
    # so one curly quote or em dash can change what a string means. Keep it ASCII.
    It '<Name>' -ForEach $shipped {
        $bytes = [IO.File]::ReadAllBytes($Path)
        $start = if ($bytes.Length -ge 3 -and $bytes[0] -eq 0xEF -and $bytes[1] -eq 0xBB -and $bytes[2] -eq 0xBF) { 3 } else { 0 }
        $bad = @(for ($i = $start; $i -lt $bytes.Length; $i++) { if ($bytes[$i] -gt 127) { $i } })
        $bad | Should -BeNullOrEmpty -Because "byte offsets $($bad | Select-Object -First 5) are not ASCII"
    }
}

Describe 'The window layout' {
    It 'is valid XML that WPF can load' -Skip:(-not $IsWindows -and $PSVersionTable.PSEdition -eq 'Core') {
        Add-Type -AssemblyName PresentationFramework
        [xml]$x = Get-Content (Join-Path $root 'src\Burrow.xaml') -Raw
        { [Windows.Markup.XamlReader]::Load((New-Object System.Xml.XmlNodeReader $x)) } | Should -Not -Throw
    }
    It 'defines every control the script looks up' {
        $xaml = Get-Content (Join-Path $root 'src\Burrow.xaml') -Raw
        $ps1  = Get-Content (Join-Path $root 'src\Burrow.ps1') -Raw
        $list = [regex]::Match($ps1, "foreach \(\`$n in ([^\)]+)\)").Groups[1].Value
        $names = [regex]::Matches($list, "'([A-Za-z0-9]+)'") | ForEach-Object { $_.Groups[1].Value }
        $names.Count | Should -BeGreaterThan 20
        foreach ($n in $names) { $xaml | Should -Match "x:Name=`"$n`"" -Because "Burrow.ps1 calls FindName('$n')" }
    }
}

Describe 'Launchers' {
    It '<_> points at a script that exists' -ForEach @('Burrow.cmd', 'Burrow (Admin).cmd',
            'tools\WinSxS Cleanup - PREVIEW.cmd', 'tools\WinSxS Cleanup - RUN.cmd') {
        $cmd = Join-Path $root $_
        $text = Get-Content -LiteralPath $cmd -Raw
        $m = [regex]::Match($text, '%~dp0([^"\\]+(?:\\[^"\\]+)*\.ps1)')
        $m.Success | Should -BeTrue
        Join-Path (Split-Path -Parent $cmd) $m.Groups[1].Value | Should -Exist
    }
    It '<_> uses CRLF line endings' -ForEach @('Burrow.cmd', 'Burrow (Admin).cmd') {
        $raw = [IO.File]::ReadAllText((Join-Path $root $_))
        $raw | Should -Not -Match "[^`r]`n"
    }
}

Describe 'Release metadata' {
    It 'the CHANGELOG has an entry for the version in Burrow.Core.ps1' {
        $core = Get-Content (Join-Path $root 'src\Burrow.Core.ps1') -Raw
        $ver = [regex]::Match($core, "BurrowVersion = '([^']+)'").Groups[1].Value
        $ver | Should -Match '^\d+\.\d+\.\d+$'
        Get-Content (Join-Path $root 'CHANGELOG.md') -Raw | Should -Match ([regex]::Escape("## [$ver]"))
    }
    It 'docs/TARGETS.md lists every target' {
        . (Join-Path $root 'src\Burrow.Core.ps1')
        . (Join-Path $root 'src\Burrow.Drivers.ps1')
        . (Join-Path $root 'src\Burrow.Targets.ps1')
        $doc = Get-Content (Join-Path $root 'docs\TARGETS.md') -Raw
        foreach ($t in Get-Targets) {
            $doc | Should -Match ([regex]::Escape($t.Name)) -Because 'run tools\Export-TargetDocs.ps1 after changing targets'
        }
    }
}
