<#
    Headless report: what the Clean tab would find, without opening a window and
    without deleting anything. Uses the same Measure-Target the window's scan
    uses, so the two always agree.

        powershell -ExecutionPolicy Bypass -File .\src\Burrow.ps1 -Report
        powershell -ExecutionPolicy Bypass -File .\src\Burrow.ps1 -Report -Json
#>

# What is inside one folder, largest first - the Explore tab without the window.
function Invoke-BurrowUsageReport {
    param([string]$Path, [switch]$Json)
    $full = [IO.Path]::GetFullPath($Path)
    if (-not [IO.Directory]::Exists($full)) { throw "Not a folder: $full" }
    $items = New-Object System.Collections.ArrayList
    $progress = @{}
    if (-not $Json) { Write-Host "Measuring $full ..." -ForegroundColor DarkGray }
    Get-FolderUsage -Path $full -Results $items -Progress $progress
    $index = @(Get-KnownLocationIndex (Get-Targets))
    $total = [double](($items | Measure-Object Bytes -Sum).Sum)
    $rows = $items | Sort-Object Bytes -Descending | ForEach-Object {
        $k = Find-KnownLocation $_.Path $index
        [pscustomobject]@{
            Name = $_.Name + $(if ($_.IsDir) { '\' } else { '' }); Path = $_.Path; IsDir = $_.IsDir
            Bytes = [int64]$_.Bytes; Share = $(if ($total) { [math]::Round(100 * $_.Bytes / $total, 1) } else { 0 })
            Known = $(if ($k) { $k.Label } else { '' })
        }
    }

    if ($Json) {
        [pscustomobject]@{ version = $script:BurrowVersion; path = $full; bytes = [int64]$total
                           items = @($rows | ForEach-Object {
                               [pscustomobject]@{ name = $_.Name.TrimEnd('\'); path = $_.Path; isDir = $_.IsDir
                                                  bytes = $_.Bytes; known = $_.Known } }) } | ConvertTo-Json -Depth 4
        return
    }
    Write-Host ''
    Write-Host ("{0}  -  {1} in {2} items" -f $full, (Format-Size $total), @($rows).Count) -ForegroundColor Cyan
    $rows | Where-Object { $_.Bytes -gt 0 } | Select-Object -First 40 |
        ForEach-Object { [pscustomobject]@{ Size = Format-Size $_.Bytes; Share = "$($_.Share)%"; Name = $_.Name; 'Burrow knows' = $_.Known } } |
        Format-Table -AutoSize | Out-String -Width 200 | Write-Host
}

function Invoke-BurrowReport {
    param([switch]$Json)

    $targets = Get-Targets
    $results = for ($i = 0; $i -lt $targets.Count; $i++) {
        if (-not $Json) {
            Write-Progress -Activity 'Burrow report' -Status $targets[$i].Name -PercentComplete (100 * $i / $targets.Count)
        }
        Measure-Target -Target $targets[$i] -Index $i
    }
    if (-not $Json) { Write-Progress -Activity 'Burrow report' -Completed }
    $found = @($results | Where-Object { $_.Bytes -gt 0 } | Sort-Object Bytes -Descending)

    $drive = Get-PSDrive $env:SystemDrive.TrimEnd(':')

    if ($Json) {
        [pscustomobject]@{
            version   = $script:BurrowVersion
            generated = (Get-Date).ToString('s')
            admin     = [bool]$script:IsAdmin
            drive     = [pscustomobject]@{ name = $env:SystemDrive; free = [int64]$drive.Free; total = [int64]($drive.Used + $drive.Free) }
            targets   = @($found | ForEach-Object {
                [pscustomobject]@{ category = $_.Cat; name = $_.Name; risk = $_.Risk; kind = $_.Kind
                                   bytes = [int64]$_.Bytes; needsAdmin = $_.Admin; paths = @($_.Paths) } })
        } | ConvertTo-Json -Depth 5
        return
    }

    $riskLabel = @{ safe = 'safe'; slow = 'costly'; stutter = 'stutter'; blocked = 'blocked'; manual = 'manual' }
    Write-Host ''
    Write-Host ("Burrow {0} - {1} {2} free of {3}" -f $script:BurrowVersion, $env:SystemDrive,
                (Format-Size $drive.Free), (Format-Size ($drive.Used + $drive.Free))) -ForegroundColor Cyan
    if (-not $script:IsAdmin) { Write-Host 'Not elevated: targets marked * need "Burrow (Admin)" to clean.' -ForegroundColor DarkGray }
    Write-Host ''

    $found | ForEach-Object {
        [pscustomobject]@{
            Size     = Format-Size $_.Bytes
            Risk     = $riskLabel[$_.Risk]
            Item     = $_.Name + $(if ($_.Admin -and -not $script:IsAdmin) { ' *' } else { '' })
            Category = $_.Cat
        }
    } | Format-Table -AutoSize | Out-String -Width 200 | Write-Host

    foreach ($group in @(
        @{ Risk = 'safe';    Label = 'Safe to clean now (Select safe)' }
        @{ Risk = 'slow';    Label = 'Cleanable, but costs a re-download or rebuild' }
        @{ Risk = 'stutter'; Label = 'Cleanable, games stutter for a while' }
        @{ Risk = 'manual';  Label = 'Not cleaned by Burrow - move or shrink by hand' })) {
        $sum = [int64](($found | Where-Object { $_.Risk -eq $group.Risk } | Measure-Object Bytes -Sum).Sum)
        if ($sum -gt 0) { Write-Host ('  {0,10}  {1}' -f (Format-Size $sum), $group.Label) }
    }
    Write-Host ''
    Write-Host 'Nothing was deleted. Open Burrow to review and clean.' -ForegroundColor DarkGray
}
