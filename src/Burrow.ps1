<#
.SYNOPSIS
    Burrow - a careful disk cleaner for Windows.

.DESCRIPTION
    Seven tabs:
      Clean    - known cache locations that refill over time
      Explore  - what is taking the space, folder by folder
      Purge    - build artifacts inside real projects (node_modules, target, Library...)
      Big      - the largest files on your drives
      Apps     - installed programs by size, with leftover detection
      Health   - what the machine is doing now, and safe maintenance jobs
      History  - every run Burrow has made, and Undo for Recycle Bin runs

    No install, no runtime: WPF via the PowerShell that ships with Windows.

    Design rules:
      - Nothing is deleted that was not scanned, listed and ticked by the user.
      - Every path passes a guard before removal: critical locations (keys,
        wallets, password vaults, system folders...) are refused outright, and
        anything that looks irreplaceable inside a folder is left out unless the
        user types DELETE. The whitelist wins over everything.
      - Recycle Bin by default, never a silent permanent delete, and every run
        is journaled so it can be undone.
      - Dry run takes every decision a real run takes, and deletes nothing.
      - Every run is logged outside %TEMP%, flushed per line, so the record
        survives the app clearing %TEMP% out from under itself.

.PARAMETER Report
    Print what the Clean tab would find, largest first, and exit. Read-only:
    nothing is deleted and no window opens.

.PARAMETER Path
    With -Report, measure everything inside this folder instead (the Explore tab
    without the window), largest first, labelling what Burrow recognises.

.PARAMETER Clean
    Clean every target rated SAFE without opening a window: Recycle Bin, 24h
    guard always on. Asks first unless -Yes; refuses where it cannot ask.

.PARAMETER History
    List every run Burrow has recorded.

.PARAMETER Restore
    Put back everything a Recycle Bin run removed: a run id from -History, or 'last'.

.PARAMETER DryRun
    With -Clean or -Restore: show what would happen and change nothing.

.PARAMETER Permanent
    With -Clean: delete instead of using the Recycle Bin.

.PARAMETER Yes
    With -Clean: do not ask for confirmation (for scheduled tasks).

.PARAMETER Json
    With -Report, -Clean or -History: write JSON instead of a table.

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

.PARAMETER ScreenshotTab
    With -Screenshot: capture this tab instead (health or history).

.PARAMETER ScreenshotConfirm
    With -Screenshot -ScreenshotSelectSafe: press "Clean selected" and capture
    the confirmation it shows. The capture answers Cancel: nothing is deleted.

.EXAMPLE
    powershell -ExecutionPolicy Bypass -File .\src\Burrow.ps1 -Report

.EXAMPLE
    powershell -ExecutionPolicy Bypass -File .\src\Burrow.ps1 -Clean -DryRun
#>
[CmdletBinding()]
param(
    [switch]$Report,
    [string]$Path,
    [switch]$Clean,
    [switch]$History,
    [string]$Restore,
    [switch]$DryRun,
    [switch]$Permanent,
    [switch]$Yes,
    [switch]$Json,
    [string]$Screenshot,
    [string]$ScreenshotExplore,
    [switch]$ScreenshotSelectSafe,
    [string]$ScreenshotHover,
    [ValidateSet('', 'health', 'history')][string]$ScreenshotTab = '',
    [switch]$ScreenshotConfirm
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
. (Join-Path $SrcDir 'Burrow.Journal.ps1')
. (Join-Path $SrcDir 'Burrow.Explore.ps1')
. (Join-Path $SrcDir 'Burrow.Clean.ps1')
. (Join-Path $SrcDir 'Burrow.Health.ps1')

Initialize-BurrowPath
$script:White   = @(Get-Whitelist)
$script:IsAdmin = Test-IsAdmin

if ($Report -or $Clean -or $History -or $Restore) {
    . (Join-Path $SrcDir 'Burrow.Report.ps1')
    if ($Clean)       { Invoke-BurrowClean -DryRun:$DryRun -Permanent:$Permanent -Yes:$Yes -Json:$Json }
    elseif ($History) { Invoke-BurrowHistory -Json:$Json }
    elseif ($Restore) { Invoke-BurrowRestore -RunId $Restore -DryRun:$DryRun }
    elseif ($Path)    { Invoke-BurrowUsageReport -Path $Path -Json:$Json }
    else              { Invoke-BurrowReport -Json:$Json }
    return
}

# =================================================================== UI =======
Add-Type -AssemblyName PresentationFramework, PresentationCore, WindowsBase

if (-not ('BurrowUi.TaskRow' -as [type])) {
    Add-Type @'
using System;
using System.ComponentModel;
using System.Runtime.InteropServices;
namespace BurrowUi {
    public abstract class Notify : INotifyPropertyChanged {
        public event PropertyChangedEventHandler PropertyChanged;
        protected void N(string p) { if (PropertyChanged != null) PropertyChanged(this, new PropertyChangedEventArgs(p)); }
        bool _s; public bool Selected { get { return _s; } set { if (_s == value) return; _s = value; N("Selected"); } }
        public string Detail { get; set; }
        // The small printed label: SAFE, SLOW, RECYCLE BIN...
        public string RiskText { get; set; }
        public string RiskBg { get; set; }
        public string RiskFg { get; set; }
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
        public string Name { get; set; }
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
    public class HistoryRow : Notify {
        public string Id { get; set; }
        public string When { get; set; }
        public string Action { get; set; }
        public int Items { get; set; }
        public string ItemsText { get; set; }
        public string SizeText { get; set; }
        public long Bytes { get; set; }
        public string Status { get; set; }
        public bool Restorable { get; set; }
    }
    public class TaskRow : Notify {
        public string Id { get; set; }
        public string Name { get; set; }
        public string Run { get; set; }
        public string What { get; set; }
        public string Preview { get; set; }
        public bool Admin { get; set; }
        string _r; public string Result { get { return _r; } set { _r = value; N("Result"); } }
    }
    public class ListRow {
        public string Name { get; set; }
        public string Value { get; set; }
        public double Percent { get; set; }
        public string Bar { get; set; }
    }
    public static class Native {
        [DllImport("dwmapi.dll")]
        static extern int DwmSetWindowAttribute(IntPtr hwnd, int attribute, ref int value, int size);
        // A dark title bar in the window's own colours. Windows 10 understands
        // only the first attribute; Windows 11 all four. Failures are ignored.
        public static void DarkTitle(IntPtr hwnd, int caption, int text, int border) {
            int on = 1;
            DwmSetWindowAttribute(hwnd, 20, ref on, 4);
            DwmSetWindowAttribute(hwnd, 35, ref caption, 4);
            DwmSetWindowAttribute(hwnd, 36, ref text, 4);
            DwmSetWindowAttribute(hwnd, 34, ref border, 4);
        }
        // Paper grain: sparse specks of white (and black, when dark) at low alpha.
        public static byte[] Grain(int size, int seed, int maxAlpha, bool dark) {
            byte[] px = new byte[size * size * 4];
            Random r = new Random(seed);
            for (int i = 0; i < px.Length; i += 4) {
                if (r.NextDouble() < 0.5) continue;
                byte v = (byte)((dark && r.NextDouble() < 0.5) ? 0 : 255);
                px[i] = v; px[i + 1] = v; px[i + 2] = v; px[i + 3] = (byte)r.Next(0, maxAlpha);
            }
            return px;
        }
    }
}
'@
}

[xml]$Xaml = Get-Content -LiteralPath (Join-Path $SrcDir 'Burrow.xaml') -Raw
$Window = [Windows.Markup.XamlReader]::Load((New-Object System.Xml.XmlNodeReader $Xaml))
foreach ($n in 'Tabs','Main','Grain','Stamp','StampGrain','LogoImg','Badge','PostDate','GuardText','BusyDot',
               'Grid1','Grid2','Grid3','Grid4','Grid5','Grid7','Status','SelText','DriveText','DriveBar','SubTitle','VersionText',
               'TabClean','TabExplore','TabPurge','TabFiles','TabApps','TabHealth','TabHistory',
               'DrivePanel','BtnEUp','BtnERescan','BtnEOpen','BtnENone','BtnEDel','ExplorePath',
               'BtnScan','BtnAll','BtnNone','BtnClean','ChkRecycle','ChkFresh','ChkDry',
               'BtnPScan','BtnPAll','BtnPNone','BtnPurge','BtnPWhite',
               'BtnFScan','BtnFNone','BtnFDel','BtnFOpen','RbSize0','RbSize1','RbSize2','RbSize3',
               'BtnAScan','BtnANone','BtnAUnin','BtnALeft',
               'BtnHRefresh','ChkLive','BtnHRun','ScoreTile','HScore','HScoreSub','HCpu','HCpuSub','HMem','HMemSub',
               'HDisk','HDiskSub','HNet','HNetSub','HUp','HUpSub','HDrives','HDiskHealth','HWriters','HMemTop','HTasks',
               'BtnRestore','BtnHistRefresh','BtnHistOpen','HistSummary',
               'Modal','ModalCard','ModalBand','ModalKicker','ModalTitle','ModalMessage','ModalListBox','ModalList',
               'ModalNotes','ModalTypeBox','ModalTypeHint','ModalTyped','ModalButtons',
               'LinkLog','LinkWhite') {
    Set-Variable -Name $n -Value $Window.FindName($n) -Scope Script
}

# ================================================================= THEME ======
$script:Brush = New-Object Windows.Media.BrushConverter
function Get-Brush { param([string]$Hex) $script:Brush.ConvertFromString($Hex) }

function New-GrainBrush {
    param([int]$Size, [int]$Seed, [int]$MaxAlpha, [bool]$Dark)
    $px = [BurrowUi.Native]::Grain($Size, $Seed, $MaxAlpha, $Dark)
    $bmp = [Windows.Media.Imaging.BitmapSource]::Create($Size, $Size, 96, 96, [Windows.Media.PixelFormats]::Bgra32, $null, $px, $Size * 4)
    $b = New-Object Windows.Media.ImageBrush $bmp
    $b.TileMode = 'Tile'; $b.Stretch = 'None'; $b.ViewportUnits = 'Absolute'
    $b.Viewport = New-Object Windows.Rect 0, 0, $Size, $Size
    $b.Freeze(); $b
}

<#
    A postage stamp's edge: the rectangle with a half-hole punched every Pitch
    along each side, and a quarter-hole at each corner. Used as a Clip, so it is
    rebuilt whenever the element changes size. BottomOnly perforates just the
    bottom edge (the dialog's header band).
#>
function New-PerforatedClip {
    param([double]$W, [double]$H, [double]$R = 4.5, [double]$Pitch = 15, [switch]$BottomOnly)
    $holes = New-Object Windows.Media.GeometryGroup
    $nx = [math]::Max(1, [math]::Round($W / $Pitch)); $sx = $W / $nx
    for ($i = 0; $i -lt $nx; $i++) {
        $x = ($i + 0.5) * $sx
        if (-not $BottomOnly) { [void]$holes.Children.Add((New-Object Windows.Media.EllipseGeometry (New-Object Windows.Point $x, 0), $R, $R)) }
        [void]$holes.Children.Add((New-Object Windows.Media.EllipseGeometry (New-Object Windows.Point $x, $H), $R, $R))
    }
    if (-not $BottomOnly) {
        $ny = [math]::Max(1, [math]::Round($H / $Pitch)); $sy = $H / $ny
        for ($i = 0; $i -lt $ny; $i++) {
            $y = ($i + 0.5) * $sy
            [void]$holes.Children.Add((New-Object Windows.Media.EllipseGeometry (New-Object Windows.Point 0, $y), $R, $R))
            [void]$holes.Children.Add((New-Object Windows.Media.EllipseGeometry (New-Object Windows.Point $W, $y), $R, $R))
        }
        foreach ($c in @(@(0, 0), @($W, 0), @(0, $H), @($W, $H))) {
            [void]$holes.Children.Add((New-Object Windows.Media.EllipseGeometry (New-Object Windows.Point $c[0], $c[1]), ($R + 1), ($R + 1)))
        }
    }
    $rect = New-Object Windows.Media.RectangleGeometry (New-Object Windows.Rect 0, 0, $W, $H)
    $g = New-Object Windows.Media.CombinedGeometry ([Windows.Media.GeometryCombineMode]::Exclude), $rect, $holes
    $g.Freeze(); $g
}

function Register-Perforation {
    param($Element, [switch]$BottomOnly)
    $Element.Tag = if ($BottomOnly) { 'perforate-bottom' } else { 'perforate' }
    $Element.Add_SizeChanged({
        param($s, $e)
        if ($s.ActualWidth -le 0 -or $s.ActualHeight -le 0) { return }
        $s.Clip = New-PerforatedClip $s.ActualWidth $s.ActualHeight -BottomOnly:($s.Tag -eq 'perforate-bottom')
    })
}

# A starburst: N points between two radii, for the version badge.
function New-Starburst {
    param([double]$C, [double]$Outer, [double]$Inner, [int]$Points)
    $g = New-Object Windows.Media.StreamGeometry
    $ctx = $g.Open()
    for ($i = 0; $i -lt 2 * $Points; $i++) {
        $r = if ($i % 2) { $Inner } else { $Outer }
        $a = [math]::PI * $i / $Points - [math]::PI / 2
        $pt = New-Object Windows.Point ($C + $r * [math]::Cos($a)), ($C + $r * [math]::Sin($a))
        if ($i -eq 0) { $ctx.BeginFigure($pt, $true, $true) } else { $ctx.LineTo($pt, $true, $true) }
    }
    $ctx.Close(); $g.Freeze(); $g
}

function Get-AssetImage {
    param([string]$Name)
    $p = Join-Path $AppRoot "assets\$Name"
    if (-not (Test-Path -LiteralPath $p)) { return $null }
    try {
        $bi = New-Object Windows.Media.Imaging.BitmapImage
        $bi.BeginInit(); $bi.CacheOption = 'OnLoad'; $bi.UriSource = New-Object Uri $p; $bi.EndInit(); $bi.Freeze()
        $bi
    } catch { $null }
}

$Window.Title     = "Burrow $BurrowVersion"
$VersionText.Text = ($BurrowVersion -split '\.')[0..1] -join '.'
$PostDate.Text    = (Get-Date).ToString('dd MMM yyyy', [Globalization.CultureInfo]::InvariantCulture).ToUpper()
$SubTitle.Text = if ($IsAdmin) { 'ADMINISTRATOR - SYSTEM CACHES UNLOCKED' }
                 else { 'STANDARD USER - SYSTEM CACHES NEED "BURROW (ADMIN)"' }
if ($IsAdmin) {
    # Elevated: the stamp is printed in magenta, so it is never mistaken.
    $Window.Resources['StampBg']   = Get-Brush '#FFFF4FD8'
    $Window.Resources['StampText'] = Get-Brush '#FF0A0A0B'
}
$LogoImg.Source = Get-AssetImage $(if ($IsAdmin) { 'burrow-stamp-admin.png' } else { 'burrow-stamp.png' })
$icon = Get-AssetImage $(if ($IsAdmin) { 'Burrow-Admin.ico' } else { 'Burrow.ico' })
if ($icon) { $Window.Icon = $icon }
$Badge.Data = New-Starburst 36 36 29 16
$Grain.Fill = New-GrainBrush 160 7 16 $false
$StampGrain.Fill = New-GrainBrush 120 11 38 $true
Register-Perforation $Stamp
Register-Perforation $ScoreTile
Register-Perforation $ModalBand -BottomOnly
$Window.Add_SourceInitialized({
    try {
        $h = (New-Object Windows.Interop.WindowInteropHelper $Window).Handle
        # COLORREF is 0x00BBGGRR: page #0A0A0B, paper #F4EEDC, line #26262B.
        [BurrowUi.Native]::DarkTitle($h, 0x000B0A0A, 0x00DCEEF4, 0x002B2626)
    } catch { }
})

# The safety chips say what they do in their current state, and the delete
# buttons say "preview" while a dry run is on.
function Update-SafetyChip {
    $ChkRecycle.Content = if ($ChkRecycle.IsChecked) { 'RECYCLE BIN - UNDOABLE' } else { 'PERMANENT - NO UNDO' }
    $ChkFresh.Content   = if ($ChkFresh.IsChecked) { 'SKIP FILES CHANGED IN 24H' } else { '24H PROTECTION OFF' }
    $dry = [bool]$ChkDry.IsChecked
    $ChkDry.Content  = if ($dry) { 'DRY RUN - NOTHING IS DELETED' } else { 'DRY RUN' }
    $BtnClean.Content = if ($dry) { 'PREVIEW CLEAN' } else { 'CLEAN SELECTED' }
    $BtnPurge.Content = if ($dry) { 'PREVIEW PURGE' } else { 'PURGE SELECTED' }
    $BtnEDel.Content  = if ($dry) { 'PREVIEW DELETE' } else { 'DELETE SELECTED' }
    $BtnFDel.Content  = if ($dry) { 'PREVIEW DELETE' } else { 'DELETE SELECTED' }
}

# What the guard protects, in one line, with the detail on hover.
function Update-GuardText {
    $crit = @(Get-CriticalLocation | Where-Object { Test-Path -LiteralPath $_.Path })
    $script:CloudRoots = @(Get-CloudSyncRoot)
    $c = $script:CloudRoots.Count
    $GuardText.Text = 'GUARD ON  /  {0} PROTECTED LOCATIONS  /  {1} CLOUD FOLDER{2}' -f $crit.Count, $c, $(if ($c -ne 1) { 'S' } else { '' })
    $groups = $crit | Group-Object Group | Sort-Object Count -Descending | ForEach-Object { "  {0,-14} {1}" -f $_.Name, $_.Count }
    $cloud = if ($c) { "`n`nCLOUD-SYNCED - a delete there deletes everywhere, so Burrow asks twice:`n" + (($script:CloudRoots | ForEach-Object { "  $($_.Name)  $($_.Path)" }) -join "`n") } else { '' }
    $GuardText.ToolTip = "NEVER DELETED, WHATEVER IS TICKED`n" + ($groups -join "`n") + $cloud +
        "`n`nBefore anything is removed, Burrow also looks inside it for keys, wallets, password vaults, .env files and Git repositories, and leaves those out unless you type DELETE."
}

$Rows  = New-Object System.Collections.ObjectModel.ObservableCollection[BurrowUi.Row]
$PRows = New-Object System.Collections.ObjectModel.ObservableCollection[BurrowUi.PurgeRow]
$FRows = New-Object System.Collections.ObjectModel.ObservableCollection[BurrowUi.FileRow]
$ARows = New-Object System.Collections.ObjectModel.ObservableCollection[BurrowUi.AppRow]
$ERows = New-Object System.Collections.ObjectModel.ObservableCollection[BurrowUi.ExploreRow]
$HRows = New-Object System.Collections.ObjectModel.ObservableCollection[BurrowUi.HistoryRow]
$TRows = New-Object System.Collections.ObjectModel.ObservableCollection[BurrowUi.TaskRow]
$Grid1.ItemsSource = $Rows; $Grid2.ItemsSource = $PRows
$Grid3.ItemsSource = $FRows; $Grid4.ItemsSource = $ARows; $Grid5.ItemsSource = $ERows
$Grid7.ItemsSource = $HRows; $HTasks.ItemsSource = $TRows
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

# The small square left of the status line pulses magenta while anything runs.
$script:WasBusy = $false
function Update-Busy {
    $busy = @($script:Jobs.Values | Where-Object { $_.Running }).Count -gt 0
    if ($busy -eq $script:WasBusy) { return }
    $script:WasBusy = $busy
    if ($busy) {
        $BusyDot.Fill = $Window.FindResource('Magenta')
        $a = New-Object Windows.Media.Animation.DoubleAnimation 1.0, 0.2, ([TimeSpan]::FromMilliseconds(650))
        $a.AutoReverse = $true; $a.RepeatBehavior = [Windows.Media.Animation.RepeatBehavior]::Forever
        $BusyDot.BeginAnimation([Windows.UIElement]::OpacityProperty, $a)
    } else {
        $BusyDot.BeginAnimation([Windows.UIElement]::OpacityProperty, $null)
        $BusyDot.Opacity = 1; $BusyDot.Fill = $Window.FindResource('Cobalt')
    }
}

# ============================================================ SCREENSHOT ======
# Renders the window's content (not the OS frame) at the monitor's real DPI, so
# the image is identical however the desktop is scaled.
$script:ScreenshotPath = if ($Screenshot) { [IO.Path]::GetFullPath($Screenshot) } else { $null }
$script:ShotExplore    = $ScreenshotExplore
$script:ShotSelectSafe = [bool]$ScreenshotSelectSafe
$script:ShotHover      = $ScreenshotHover
$script:ShotTab        = $ScreenshotTab
$script:ShotConfirm    = [bool]$ScreenshotConfirm

# The hover card, drawn the way the row's tooltip draws it. A real tooltip is a
# separate popup window that a capture of the main window would miss.
function New-HoverCardImage {
    param([string]$Text, [double]$ScaleX, [double]$ScaleY)
    $tb = New-Object Windows.Controls.TextBlock
    $tb.Text = $Text; $tb.TextWrapping = 'Wrap'; $tb.FontSize = 12.5; $tb.LineHeight = 18
    $tb.FontFamily = New-Object Windows.Media.FontFamily 'Bahnschrift'
    $tb.Foreground = Get-Brush '#FFF4EEDC'
    $card = New-Object Windows.Controls.Border
    $card.Background = Get-Brush '#FF0A0A0B'; $card.BorderBrush = Get-Brush '#FF3349FF'
    $card.BorderThickness = New-Object Windows.Thickness 1, 4, 1, 1; $card.MaxWidth = 600; $card.Child = $tb
    $card.Padding = New-Object Windows.Thickness 12, 9, 12, 11
    $card.Effect = New-Object Windows.Media.Effects.DropShadowEffect
    $card.Effect.BlurRadius = 22; $card.Effect.ShadowDepth = 5; $card.Effect.Opacity = 0.7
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
    $cw = $el.ActualWidth; $ch = $el.ActualHeight
    $w = [int][math]::Ceiling($cw * $sx); $h = [int][math]::Ceiling($ch * $sy)
    $dv = New-Object Windows.Media.DrawingVisual
    $dc = $dv.RenderOpen()
    $dc.DrawRectangle($Window.Background, $null, (New-Object Windows.Rect 0, 0, $cw, $ch))
    $dc.DrawRectangle((New-Object Windows.Media.VisualBrush $el), $null, (New-Object Windows.Rect 0, 0, $cw, $ch))
    if ($HoverRow) {
        $item = $HoverGrid.ItemContainerGenerator.ContainerFromItem($HoverRow)
        if ($item) {
            $pt = $item.TranslatePoint((New-Object Windows.Point 0, 0), $el)
            $card = New-HoverCardImage $HoverRow.Detail $sx $sy
            # Where a tooltip would open: just under the pointer, over the row's name.
            $x = $pt.X + 330 - $card.Pad
            $y = $pt.Y + $item.ActualHeight + 2 - $card.Pad
            if ($y + $card.Height - $card.Pad -gt $ch) { $y = $pt.Y - $card.Height + 2 * $card.Pad - 4 }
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
    if ($script:ShotConfirm) {
        # Show-BurrowDialog captures the confirmation, answers Cancel and closes.
        $script:ShotModal = $true
        Invoke-Clean
        return
    }
    switch ($script:ShotTab) {
        'health'  { $Tabs.SelectedItem = $TabHealth; Request-Screenshot -DelayMs 7000; return }
        'history' { $Tabs.SelectedItem = $TabHistory; Request-Screenshot -DelayMs 1500; return }
    }
    Request-Screenshot
}

# Waits a moment so the last rows are laid out, then saves and closes.
function Request-Screenshot {
    param([int]$DelayMs = 1500)
    $script:ShotGrid = if ($script:ShotExplore) { $Grid5 } else { $Grid1 }
    $script:ShotRow  = $null
    if ($script:ShotHover) {
        $script:ShotRow = @($script:ShotGrid.ItemsSource) | Where-Object { $_.Name -eq $script:ShotHover } | Select-Object -First 1
        if ($script:ShotRow) { $script:ShotGrid.ScrollIntoView($script:ShotRow) }
        else { Write-BurrowLog "screenshot: no row named '$script:ShotHover'" 'WARN' }
    }
    $script:ShotTimer = New-Object System.Windows.Threading.DispatcherTimer
    $script:ShotTimer.Interval = [TimeSpan]::FromMilliseconds($DelayMs)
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

. (Join-Path $SrcDir 'Burrow.Dialog.ps1')
. (Join-Path $SrcDir 'Burrow.Scan.ps1')
. (Join-Path $SrcDir 'Burrow.Actions.ps1')

# =============================================================== WIRING =======
foreach ($chip in $ChkRecycle, $ChkFresh, $ChkDry) { $chip.Add_Click({ Update-SafetyChip }) }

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

# One chip per fixed drive. Wired after the initial selection, so opening the
# window does not start a whole-drive measurement nobody asked for.
foreach ($d in Get-FixedDriveRoot) {
    $rb = New-Object Windows.Controls.RadioButton
    $rb.Content = $d.TrimEnd('\'); $rb.GroupName = 'drive'; $rb.Tag = $d
    $rb.Style = $Window.FindResource('Seg')
    $rb.IsChecked = ($rb.Content -eq $env:SystemDrive)
    $rb.Add_Checked({ param($s, $e) Open-ExploreFolder $s.Tag })
    [void]$DrivePanel.Children.Add($rb)
}
$script:VisitedTabs = @{}
$Tabs.Add_SelectionChanged({
    param($s, $e)
    # SelectionChanged bubbles up from every grid inside the tabs.
    if ($e.OriginalSource -ne $Tabs) { return }
    $tab = $Tabs.SelectedItem
    $first = -not $script:VisitedTabs.ContainsKey($tab.Name)
    $script:VisitedTabs[$tab.Name] = $true
    if ($tab -eq $TabExplore -and -not $script:ExplorePathNow) { Open-ExploreFolder "$env:SystemDrive\" }
    if ($tab -eq $TabApps -and $first -and $ARows.Count -eq 0) { Start-AppScan }
    if ($tab -eq $TabHealth) { Start-HealthMonitor }
    if ($tab -eq $TabHistory) { Update-History }
    Set-HealthPaused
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

# The row a double-click landed on - not the header, not blank space.
function Get-ClickedRow {
    param($Source)
    $dep = $Source
    try {
        while ($dep -and -not ($dep -is [System.Windows.Controls.DataGridRow])) {
            $dep = if ($dep -is [Windows.Media.Visual]) { [Windows.Media.VisualTreeHelper]::GetParent($dep) }
                   else { [Windows.LogicalTreeHelper]::GetParent($dep) }
        }
    } catch { $dep = $null }
    if ($dep) { $dep.Item } else { $null }
}
$Grid5.Add_MouseDoubleClick({
    param($s, $e)
    $r = Get-ClickedRow $e.OriginalSource
    if (-not $r) { return }
    if ($r.IsDir -and -not $r.Reparse) { Open-ExploreFolder $r.Path }
    else { Start-Process explorer.exe "/select,`"$($r.Path)`"" }
})

$BtnAScan.Add_Click({ Start-AppScan })
$BtnANone.Add_Click({ $ARows | ForEach-Object { $_.Selected = $false }; Update-Total })
$BtnALeft.Add_Click({ Find-Leftovers })
$BtnAUnin.Add_Click({ Invoke-Uninstall })

foreach ($t in Get-MaintenanceTasks) {
    $row = New-Object BurrowUi.TaskRow
    $row.Id = $t.Id; $row.Name = $t.Name; $row.Run = $t.Run; $row.What = $t.What; $row.Preview = $t.Preview; $row.Admin = $t.Admin
    Set-RiskBadge $row $(if ($t.Admin -and -not $IsAdmin) { 'admin' } else { $t.Risk })
    $row.Detail = @("$($t.Name)", '', 'WHAT IT DOES', "  $($t.What)", '', 'WHAT YOU WILL NOTICE', "  $($t.Impact)", '',
                    'EXACTLY', "  $($t.Preview)", $(if ($t.Admin -and -not $IsAdmin) { "`nNeeds Administrator - relaunch with `"Burrow (Admin)`"." })) -join "`n"
    $TRows.Add($row)
}
$BtnHRefresh.Add_Click({ Request-HealthRefresh })
$ChkLive.Add_Click({ Set-HealthPaused })
$BtnHRun.Add_Click({ Invoke-Maintenance })

$BtnHistRefresh.Add_Click({ Update-History })
$BtnHistOpen.Add_Click({ Start-Process explorer.exe "`"$(Get-JournalDir)`"" })
$BtnRestore.Add_Click({
    $r = $Grid7.SelectedItem
    if (-not $r) { $Status.Text = 'Click a run first, then PUT THIS RUN BACK.'; return }
    Invoke-RestoreRun -RunId $r.Id
})
$Grid7.Add_MouseDoubleClick({
    param($s, $e)
    $r = Get-ClickedRow $e.OriginalSource
    if (-not $r) { return }
    $j = Join-Path (Get-JournalDir) "$($r.Id).txt"
    if (Test-Path -LiteralPath $j) { Start-Process notepad.exe "`"$j`"" }
})

$LinkLog.Add_MouseLeftButtonUp({ Start-Process explorer.exe $script:LogDir })
$LinkWhite.Add_MouseLeftButtonUp({
    if (-not (Test-Path -LiteralPath $script:WhiteFile)) { Add-Whitelist @() }
    Start-Process notepad.exe $script:WhiteFile
})

$Window.Add_Closing({
    param($s, $e)
    # A dialog is open: close the dialog (as Cancel), not the window.
    if ($script:ModalFrame) { $e.Cancel = $true; Close-BurrowDialog $script:ModalCancel }
})
$Window.Add_Closed({ Stop-AllBackgroundJobs; Stop-HealthMonitor })

Write-BurrowLog "Burrow $BurrowVersion started (admin=$IsAdmin, whitelist=$($script:White.Count) entries, data=$script:DataDir)"
Update-SafetyChip
Update-DriveBar
$Window.Add_ContentRendered({
    try { Update-GuardText } catch { Write-BurrowLog "guard summary failed: $_" 'WARN' }
    Start-Scan
})
[void]$Window.ShowDialog()
Write-BurrowLog 'Burrow closed'
