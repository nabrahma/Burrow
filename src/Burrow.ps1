<#
.SYNOPSIS
    Burrow - a careful disk cleaner for Windows.

.DESCRIPTION
    Four tabs:
      Clean   - known cache locations that refill over time
      Purge   - build artifacts inside real projects (node_modules, target, Library...)
      Big     - the largest files on your drives
      Apps    - installed programs by size, with leftover detection

    No install, no runtime: WPF via the PowerShell that ships with Windows.

    Design rules:
      - Nothing is deleted that was not scanned, listed and ticked by the user.
      - Every path passes a guard before removal, and the whitelist wins over
        everything.
      - Recycle Bin by default, so mistakes are recoverable.
      - Every run is logged outside %TEMP%, flushed per line, so the record
        survives the app clearing %TEMP% out from under itself.

.PARAMETER Report
    Print what the Clean tab would find, largest first, and exit. Read-only:
    nothing is deleted and no window opens.

.PARAMETER Path
    With -Report, measure everything inside this folder instead (the Explore tab
    without the window), largest first, labelling what Burrow recognises.

.PARAMETER Json
    With -Report, write JSON instead of a table.

.PARAMETER Screenshot
    Development aid: once the first scan finishes, save the window to this PNG
    and exit. Used to refresh the images in docs/.

.PARAMETER ScreenshotExplore
    With -Screenshot: open this folder in the Explore tab and capture that instead.

.PARAMETER ScreenshotSelectSafe
    With -Screenshot: press "Select safe" before capturing.

.PARAMETER ScreenshotHover
    With -Screenshot: draw the hover card of the row with this name, as if the
    pointer rested on it.

.EXAMPLE
    powershell -ExecutionPolicy Bypass -File .\src\Burrow.ps1 -Report

.EXAMPLE
    powershell -ExecutionPolicy Bypass -File .\src\Burrow.ps1 -Report -Path $env:LOCALAPPDATA
#>
[CmdletBinding()]
param(
    [switch]$Report,
    [string]$Path,
    [switch]$Json,
    [string]$Screenshot,
    [string]$ScreenshotExplore,
    [switch]$ScreenshotSelectSafe,
    [string]$ScreenshotHover
)

$ErrorActionPreference = 'Continue'

$script:SrcDir  = $PSScriptRoot
$script:AppRoot = Split-Path -Parent $PSScriptRoot

# ================================================================ ENGINE ======
. (Join-Path $SrcDir 'Burrow.Core.ps1')
. (Join-Path $SrcDir 'Burrow.Drivers.ps1')
. (Join-Path $SrcDir 'Burrow.Targets.ps1')
. (Join-Path $SrcDir 'Burrow.Walk.ps1')
. (Join-Path $SrcDir 'Burrow.Apps.ps1')
. (Join-Path $SrcDir 'Burrow.Delete.ps1')
. (Join-Path $SrcDir 'Burrow.Explore.ps1')

Initialize-BurrowPath
$script:White   = @(Get-Whitelist)
$script:IsAdmin = Test-IsAdmin

if ($Report) {
    . (Join-Path $SrcDir 'Burrow.Report.ps1')
    if ($Path) { Invoke-BurrowUsageReport -Path $Path -Json:$Json }
    else       { Invoke-BurrowReport -Json:$Json }
    return
}

# =================================================================== UI =======
Add-Type -AssemblyName PresentationFramework, PresentationCore, WindowsBase

if (-not ('BurrowUi.Row' -as [type])) {
    Add-Type @'
using System.ComponentModel;
namespace BurrowUi {
    public abstract class Notify : INotifyPropertyChanged {
        public event PropertyChangedEventHandler PropertyChanged;
        protected void N(string p) { if (PropertyChanged != null) PropertyChanged(this, new PropertyChangedEventArgs(p)); }
        bool _s; public bool Selected { get { return _s; } set { _s = value; N("Selected"); } }
        public string Detail { get; set; }
    }
    public class Row : Notify {
        public string Cat { get; set; }
        public string Name { get; set; }
        // Size changes after a clean and the grid has to follow it, so these notify.
        string _sz; public string SizeText { get { return _sz; } set { _sz = value; N("SizeText"); } }
        long _b;    public long Bytes { get { return _b; } set { _b = value; N("Bytes"); } }
        public string Note { get; set; }
        public int Index { get; set; }
    }
    public class PurgeRow : Notify {
        public string Kind { get; set; }
        public string Project { get; set; }
        public string SizeText { get; set; }
        public string Age { get; set; }
        public string Path { get; set; }
        public long Bytes { get; set; }
        public int Days { get; set; }
    }
    public class FileRow : Notify {
        public string Name { get; set; }
        public string Folder { get; set; }
        public string SizeText { get; set; }
        public string Modified { get; set; }
        public string Path { get; set; }
        public long Bytes { get; set; }
    }
    public class ExploreRow : Notify {
        public string Name { get; set; }
        public string Path { get; set; }
        public bool IsDir { get; set; }
        public bool Reparse { get; set; }
        public string SizeText { get; set; }
        public long Bytes { get; set; }
        public string Modified { get; set; }
        public string Known { get; set; }
        double _p; public double Percent { get { return _p; } set { _p = value; N("Percent"); } }
        string _pt; public string PercentText { get { return _pt; } set { _pt = value; N("PercentText"); } }
    }
    public class AppRow : Notify {
        public string Name { get; set; }
        public string Publisher { get; set; }
        public string SizeText { get; set; }
        public string Installed { get; set; }
        public string Location { get; set; }
        public string Uninstall { get; set; }
        public string RegPath { get; set; }
        public long Bytes { get; set; }
    }
}
'@
}

[xml]$Xaml = Get-Content -LiteralPath (Join-Path $SrcDir 'Burrow.xaml') -Raw
$Window = [Windows.Markup.XamlReader]::Load((New-Object System.Xml.XmlNodeReader $Xaml))
foreach ($n in 'Tabs','Grid1','Grid2','Grid3','Grid4','Grid5','Status','SelText','DriveText','DriveBar','SubTitle','VersionText',
               'TabExplore','CmbDrive','BtnEUp','BtnERescan','BtnEOpen','BtnENone','BtnEDel','ExplorePath',
               'BtnScan','BtnAll','BtnNone','BtnClean','ChkRecycle','ChkFresh',
               'BtnPScan','BtnPAll','BtnPNone','BtnPurge','BtnPWhite',
               'BtnFScan','BtnFNone','BtnFDel','BtnFOpen','CmbSize',
               'BtnAScan','BtnANone','BtnAUnin','BtnALeft','LinkLog','LinkWhite') {
    Set-Variable -Name $n -Value $Window.FindName($n) -Scope Script
}

$Window.Title     = "Burrow $BurrowVersion - Disk Cleaner"
$VersionText.Text = "v$BurrowVersion"
$SubTitle.Text = if ($IsAdmin) { 'Administrator - system caches available' }
                 else { 'Normal user - system caches greyed out (use "Burrow (Admin)" for those)' }

$icoPath = Join-Path $AppRoot $(if ($IsAdmin) { 'assets\Burrow-Admin.ico' } else { 'assets\Burrow.ico' })
if (Test-Path -LiteralPath $icoPath) {
    try { $Window.Icon = New-Object Windows.Media.Imaging.BitmapImage (New-Object Uri $icoPath) } catch { }
}

$Rows  = New-Object System.Collections.ObjectModel.ObservableCollection[BurrowUi.Row]
$PRows = New-Object System.Collections.ObjectModel.ObservableCollection[BurrowUi.PurgeRow]
$FRows = New-Object System.Collections.ObjectModel.ObservableCollection[BurrowUi.FileRow]
$ARows = New-Object System.Collections.ObjectModel.ObservableCollection[BurrowUi.AppRow]
$ERows = New-Object System.Collections.ObjectModel.ObservableCollection[BurrowUi.ExploreRow]
$Grid1.ItemsSource = $Rows; $Grid2.ItemsSource = $PRows
$Grid3.ItemsSource = $FRows; $Grid4.ItemsSource = $ARows; $Grid5.ItemsSource = $ERows
$script:Targets = @()

function Update-DriveBar {
    $d = Get-PSDrive $env:SystemDrive.TrimEnd(':')
    $total = $d.Used + $d.Free
    $DriveText.Text = '{0}  {1} free of {2}' -f $env:SystemDrive, (Format-Size $d.Free), (Format-Size $total)
    $DriveBar.Value = [math]::Round(($d.Used / $total) * 100, 1)
}

function Update-Total {
    $all = @($Rows | Where-Object Selected) + @($PRows | Where-Object Selected) +
           @($FRows | Where-Object Selected) + @($ARows | Where-Object Selected) +
           @($ERows | Where-Object Selected)
    if ($all.Count) { $SelText.Text = Format-Size (($all | Measure-Object Bytes -Sum).Sum) }
    else            { $SelText.Text = '0 GB' }
}

# ============================================================ SCREENSHOT ======
# Renders the window's content (not the OS frame) at the monitor's real DPI, so
# the image is identical however the desktop is scaled.
$script:ScreenshotPath = if ($Screenshot) { [IO.Path]::GetFullPath($Screenshot) } else { $null }
$script:ShotExplore    = $ScreenshotExplore
$script:ShotSelectSafe = [bool]$ScreenshotSelectSafe
$script:ShotHover      = $ScreenshotHover

# The hover card, drawn the way the row's tooltip draws it. A real tooltip is a
# separate popup window that a capture of the main window would miss.
function New-HoverCardImage {
    param([string]$Text, [double]$ScaleX, [double]$ScaleY)
    $bc = New-Object Windows.Media.BrushConverter
    $tb = New-Object Windows.Controls.TextBlock
    $tb.Text = $Text; $tb.TextWrapping = 'Wrap'; $tb.FontSize = 12.5; $tb.LineHeight = 18
    $tb.Foreground = $bc.ConvertFromString('#FFE6E8EC'); $tb.Margin = New-Object Windows.Thickness 10, 8, 10, 10
    $card = New-Object Windows.Controls.Border
    $card.Background = $bc.ConvertFromString('#FF14161B'); $card.BorderBrush = $bc.ConvertFromString('#FF3D4350')
    $card.BorderThickness = New-Object Windows.Thickness 1; $card.MaxWidth = 580; $card.Child = $tb
    $card.Effect = New-Object Windows.Media.Effects.DropShadowEffect
    $card.Effect.BlurRadius = 22; $card.Effect.ShadowDepth = 5; $card.Effect.Opacity = 0.65
    # Padding around the card so its shadow is not clipped.
    $host_ = New-Object Windows.Controls.Grid
    $host_.Margin = New-Object Windows.Thickness 24; [void]$host_.Children.Add($card)
    $host_.Measure((New-Object Windows.Size ([double]::PositiveInfinity), ([double]::PositiveInfinity)))
    $host_.Arrange((New-Object Windows.Rect 0, 0, $host_.DesiredSize.Width, $host_.DesiredSize.Height))
    $host_.UpdateLayout()
    $w = $host_.DesiredSize.Width; $h = $host_.DesiredSize.Height
    $rtb = New-Object Windows.Media.Imaging.RenderTargetBitmap ([int][math]::Ceiling($w * $ScaleX)),
        ([int][math]::Ceiling($h * $ScaleY)), (96 * $ScaleX), (96 * $ScaleY), ([Windows.Media.PixelFormats]::Pbgra32)
    $rtb.Render($host_)
    [pscustomobject]@{ Image = $rtb; Width = $w; Height = $h; Pad = 24 }
}

function Save-WindowImage {
    param([string]$Path, $HoverGrid, $HoverRow)
    $el = $Window.Content
    $Window.UpdateLayout()
    $sx = 1.0; $sy = 1.0
    try { $dpi = [Windows.Media.VisualTreeHelper]::GetDpi($Window); $sx = $dpi.DpiScaleX; $sy = $dpi.DpiScaleY } catch { }
    $mg = $el.Margin
    $cw = $el.ActualWidth + $mg.Left + $mg.Right; $ch = $el.ActualHeight + $mg.Top + $mg.Bottom
    $w = [int][math]::Ceiling($cw * $sx); $h = [int][math]::Ceiling($ch * $sy)
    $dv = New-Object Windows.Media.DrawingVisual
    $dc = $dv.RenderOpen()
    $dc.DrawRectangle($Window.Background, $null, (New-Object Windows.Rect 0, 0, $cw, $ch))
    $dc.DrawRectangle((New-Object Windows.Media.VisualBrush $el), $null,
        (New-Object Windows.Rect $mg.Left, $mg.Top, $el.ActualWidth, $el.ActualHeight))
    if ($HoverRow) {
        $item = $HoverGrid.ItemContainerGenerator.ContainerFromItem($HoverRow)
        if ($item) {
            $pt = $item.TranslatePoint((New-Object Windows.Point 0, 0), $el)
            $card = New-HoverCardImage $HoverRow.Detail $sx $sy
            # Where a tooltip would open: just under the pointer, over the row's name.
            $x = $mg.Left + $pt.X + 300 - $card.Pad
            $y = $mg.Top + $pt.Y + $item.ActualHeight + 2 - $card.Pad
            if ($y + $card.Height - $card.Pad -gt $ch) { $y = $mg.Top + $pt.Y - $card.Height + 2 * $card.Pad - 4 }
            $x = [math]::Min($x, $cw - $card.Width + $card.Pad)
            $dc.DrawImage($card.Image, (New-Object Windows.Rect $x, $y, $card.Width, $card.Height))
        }
    }
    $dc.Close()
    $rtb = New-Object Windows.Media.Imaging.RenderTargetBitmap $w, $h, (96 * $sx), (96 * $sy), ([Windows.Media.PixelFormats]::Pbgra32)
    $rtb.Render($dv)
    $enc = New-Object Windows.Media.Imaging.PngBitmapEncoder
    $enc.Frames.Add([Windows.Media.Imaging.BitmapFrame]::Create($rtb))
    $dir = Split-Path -Parent $Path
    if ($dir -and -not (Test-Path -LiteralPath $dir)) { New-Item -ItemType Directory -Path $dir -Force | Out-Null }
    $fs = [IO.File]::Create($Path)
    try { $enc.Save($fs) } finally { $fs.Close() }
}

# Called once the Clean scan is done: stages the window as asked, then captures.
function Start-ScreenshotFlow {
    if ($script:ShotExplore) {
        # Captured when the Explore measurement finishes instead.
        Open-ExploreFolder $script:ShotExplore
        $Tabs.SelectedItem = $TabExplore
        return
    }
    if ($script:ShotSelectSafe) { Select-SafeRows }
    Request-Screenshot
}

# Waits a moment so the last rows are laid out, then saves and closes.
function Request-Screenshot {
    $script:ShotGrid = if ($script:ShotExplore) { $Grid5 } else { $Grid1 }
    $script:ShotRow  = $null
    if ($script:ShotHover) {
        $script:ShotRow = @($script:ShotGrid.ItemsSource) | Where-Object { $_.Name -eq $script:ShotHover } | Select-Object -First 1
        if ($script:ShotRow) { $script:ShotGrid.ScrollIntoView($script:ShotRow) }
        else { Write-BurrowLog "screenshot: no row named '$script:ShotHover'" 'WARN' }
    }
    $script:ShotTimer = New-Object System.Windows.Threading.DispatcherTimer
    $script:ShotTimer.Interval = [TimeSpan]::FromMilliseconds(1500)
    $script:ShotTimer.Add_Tick({
        $script:ShotTimer.Stop()
        try {
            Save-WindowImage $script:ScreenshotPath -HoverGrid $script:ShotGrid -HoverRow $script:ShotRow
            Write-BurrowLog "screenshot saved: $script:ScreenshotPath"
        } catch { Write-BurrowLog "screenshot failed: $_" 'ERROR' }
        $Window.Close()
    })
    $script:ShotTimer.Start()
}

# What "Select safe" ticks. Reads the same Risk field the hover card reports, so
# what the tooltip promises and what this button ticks can never drift apart.
# Only 'safe' is auto-selected, and never a target whose app is open right now -
# the clean would skip it.
function Select-SafeRows {
    foreach ($r in $Rows) {
        $t = $script:Targets[$r.Index]
        $r.Selected = ($t.Risk -eq 'safe') -and $t.Kind -ne 'Info' -and -not ($t.Admin -and -not $IsAdmin) -and
                      ($r.Bytes -gt 0) -and -not ($t.Closed -and (Get-RunningProcess $t.Closed))
    }
    Update-Total
}

. (Join-Path $SrcDir 'Burrow.Scan.ps1')
. (Join-Path $SrcDir 'Burrow.Actions.ps1')

# =============================================================== WIRING =======
$BtnScan.Add_Click({ Start-Scan })
$BtnNone.Add_Click({ $Rows | ForEach-Object { $_.Selected = $false }; Update-Total })
$BtnAll.Add_Click({ Select-SafeRows })
$BtnClean.Add_Click({ Invoke-Clean })

$BtnPScan.Add_Click({ Start-PurgeScan })
$BtnPNone.Add_Click({ $PRows | ForEach-Object { $_.Selected = $false }; Update-Total })
$BtnPAll.Add_Click({
    # 30 days is the line between "between sessions" and "genuinely dormant".
    foreach ($r in $PRows) { $r.Selected = ($r.Days -ge 30) }
    Update-Total
})
$BtnPWhite.Add_Click({
    $sel = @($PRows | Where-Object Selected)
    if (-not $sel) { $Status.Text = 'Tick the projects you want protected first.'; return }
    Add-Whitelist ($sel | ForEach-Object { Split-Path $_.Path -Parent } | Sort-Object -Unique)
    $Status.Text = "Whitelisted $($sel.Count) project(s). Rescan to see the effect."
})
$BtnPurge.Add_Click({ Invoke-Purge })

$BtnFScan.Add_Click({ Start-FileScan })
$BtnFNone.Add_Click({ $FRows | ForEach-Object { $_.Selected = $false }; Update-Total })
$BtnFOpen.Add_Click({
    $r = $Grid3.SelectedItem
    if ($r) { Start-Process explorer.exe "/select,`"$($r.Path)`"" }
    else { $Status.Text = 'Click a row first.' }
})
$BtnFDel.Add_Click({ Invoke-DeleteFiles })

foreach ($d in Get-FixedDriveRoot) { [void]$CmbDrive.Items.Add($d.TrimEnd('\')) }
$CmbDrive.SelectedItem = $env:SystemDrive
# Attached after the initial selection, so opening the window does not start a
# whole-drive measurement nobody asked for.
$CmbDrive.Add_SelectionChanged({ if ($CmbDrive.SelectedItem) { Open-ExploreFolder "$($CmbDrive.SelectedItem)\" } })
$Tabs.Add_SelectionChanged({
    param($s, $e)
    # SelectionChanged bubbles up from every grid and combo inside the tabs.
    if ($e.OriginalSource -ne $Tabs) { return }
    if ($Tabs.SelectedItem -eq $TabExplore -and -not $script:ExplorePathNow) { Open-ExploreFolder "$env:SystemDrive\" }
})
$BtnEUp.Add_Click({
    $up = [IO.Path]::GetDirectoryName($script:ExplorePathNow)
    if ($up) { Open-ExploreFolder $up }
})
$BtnERescan.Add_Click({ if ($script:ExplorePathNow) { $script:ExploreCache.Clear(); Open-ExploreFolder $script:ExplorePathNow -Force } })
$BtnEOpen.Add_Click({
    $r = $Grid5.SelectedItem
    if ($r) { Start-Process explorer.exe "/select,`"$($r.Path)`"" }
    elseif ($script:ExplorePathNow) { Start-Process explorer.exe "`"$script:ExplorePathNow`"" }
})
$BtnENone.Add_Click({ $ERows | ForEach-Object { $_.Selected = $false }; Update-Total })
$BtnEDel.Add_Click({ Invoke-ExploreDelete })
$Grid5.Add_MouseDoubleClick({
    param($s, $e)
    # Only a double-click on a row navigates - not one on the header or blank space.
    $dep = $e.OriginalSource
    try {
        while ($dep -and -not ($dep -is [System.Windows.Controls.DataGridRow])) {
            $dep = if ($dep -is [Windows.Media.Visual]) { [Windows.Media.VisualTreeHelper]::GetParent($dep) }
                   else { [Windows.LogicalTreeHelper]::GetParent($dep) }
        }
    } catch { $dep = $null }
    if (-not $dep) { return }
    $r = $dep.Item
    if ($r.IsDir -and -not $r.Reparse) { Open-ExploreFolder $r.Path }
    else { Start-Process explorer.exe "/select,`"$($r.Path)`"" }
})

$BtnAScan.Add_Click({ Start-AppScan })
$BtnANone.Add_Click({ $ARows | ForEach-Object { $_.Selected = $false }; Update-Total })
$BtnALeft.Add_Click({ Find-Leftovers })
$BtnAUnin.Add_Click({ Invoke-Uninstall })

$LinkLog.Add_MouseLeftButtonUp({ Start-Process explorer.exe $script:LogDir })
$LinkWhite.Add_MouseLeftButtonUp({
    if (-not (Test-Path -LiteralPath $script:WhiteFile)) { Add-Whitelist @() }
    Start-Process notepad.exe $script:WhiteFile
})

$Window.Add_Closed({ Stop-AllBackgroundJobs })

Write-BurrowLog "Burrow $BurrowVersion started (admin=$IsAdmin, whitelist=$($script:White.Count) entries, data=$script:DataDir)"
Update-DriveBar
$Window.Add_ContentRendered({ Start-Scan })
[void]$Window.ShowDialog()
Write-BurrowLog 'Burrow closed'
