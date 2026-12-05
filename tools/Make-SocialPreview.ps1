<#
.SYNOPSIS
    Renders docs/social-preview.png (1280x640), the card GitHub shows when the
    repository link is shared.

.DESCRIPTION
    The app's own look: a cobalt postage stamp with the halftone mark, black
    ink, a cream badge and a postmark, beside the real screenshot. Built from
    the real assets, so refresh those first:
        powershell -ExecutionPolicy Bypass -File .\tools\Make-Icons.ps1
        powershell -ExecutionPolicy Bypass -File .\src\Burrow.ps1 -Screenshot .\docs\screenshot.png -ScreenshotSelectSafe
        powershell -ExecutionPolicy Bypass -File .\tools\Make-SocialPreview.ps1

    Then upload it in the repository's Settings > General > Social preview.
#>
[CmdletBinding()]
param([string]$OutFile)

Add-Type -AssemblyName PresentationFramework, PresentationCore, WindowsBase

$repo = Split-Path -Parent $PSScriptRoot
if (-not $OutFile) { $OutFile = Join-Path $repo 'docs\social-preview.png' }
$W = 1280; $H = 640
$Ink = '#FF0A0A0B'; $Paper = '#FFF4EEDC'; $Cobalt = '#FF3349FF'; $Magenta = '#FFFF4FD8'

$bc = New-Object Windows.Media.BrushConverter
function Get-Brush { param([string]$Hex) $bc.ConvertFromString($Hex) }
function Get-Image {
    param([string]$Path)
    $bi = New-Object Windows.Media.Imaging.BitmapImage
    $bi.BeginInit(); $bi.CacheOption = 'OnLoad'; $bi.UriSource = New-Object Uri $Path; $bi.EndInit(); $bi.Freeze()
    $bi
}
function New-Text {
    param([string]$Text, [double]$Size, [string]$Color, [string]$Font = 'Bahnschrift', [string]$Weight = 'Normal')
    $t = New-Object Windows.Controls.TextBlock
    $t.Text = $Text; $t.FontSize = $Size; $t.Foreground = Get-Brush $Color
    $t.FontFamily = New-Object Windows.Media.FontFamily $Font
    $t.FontWeight = [Windows.FontWeights]::$Weight
    $t
}
function Add-At { param($Canvas, $El, [double]$X, [double]$Y)
    [Windows.Controls.Canvas]::SetLeft($El, $X); [Windows.Controls.Canvas]::SetTop($El, $Y); [void]$Canvas.Children.Add($El) }

# Paper grain: deterministic specks, so re-running gives the same file.
function New-Grain {
    param([int]$Size, [int]$Seed, [int]$MaxAlpha, [bool]$Dark)
    $px = New-Object byte[] ($Size * $Size * 4)
    $r = New-Object Random $Seed
    for ($i = 0; $i -lt $px.Length; $i += 4) {
        if ($r.NextDouble() -lt 0.5) { continue }
        $v = if ($Dark -and $r.NextDouble() -lt 0.5) { 0 } else { 255 }
        $px[$i] = $v; $px[$i + 1] = $v; $px[$i + 2] = $v; $px[$i + 3] = $r.Next(0, $MaxAlpha)
    }
    $bmp = [Windows.Media.Imaging.BitmapSource]::Create($Size, $Size, 96, 96, [Windows.Media.PixelFormats]::Bgra32, $null, $px, $Size * 4)
    $b = New-Object Windows.Media.ImageBrush $bmp
    $b.TileMode = 'Tile'; $b.Stretch = 'None'; $b.ViewportUnits = 'Absolute'; $b.Viewport = New-Object Windows.Rect 0, 0, $Size, $Size
    $b
}
# The stamp's perforated edge (the same shape the window uses).
function New-Perforated {
    param([double]$W, [double]$H, [double]$R = 7, [double]$Pitch = 22)
    $holes = New-Object Windows.Media.GeometryGroup
    $nx = [math]::Round($W / $Pitch); $sx = $W / $nx
    for ($i = 0; $i -lt $nx; $i++) { foreach ($y in 0, $H) { [void]$holes.Children.Add((New-Object Windows.Media.EllipseGeometry (New-Object Windows.Point (($i + 0.5) * $sx), $y), $R, $R)) } }
    $ny = [math]::Round($H / $Pitch); $sy = $H / $ny
    for ($i = 0; $i -lt $ny; $i++) { foreach ($x in 0, $W) { [void]$holes.Children.Add((New-Object Windows.Media.EllipseGeometry (New-Object Windows.Point $x, (($i + 0.5) * $sy)), $R, $R)) } }
    foreach ($c in @(@(0, 0), @($W, 0), @(0, $H), @($W, $H))) { [void]$holes.Children.Add((New-Object Windows.Media.EllipseGeometry (New-Object Windows.Point $c[0], $c[1]), ($R + 1), ($R + 1))) }
    New-Object Windows.Media.CombinedGeometry ([Windows.Media.GeometryCombineMode]::Exclude), (New-Object Windows.Media.RectangleGeometry (New-Object Windows.Rect 0, 0, $W, $H)), $holes
}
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
    $ctx.Close(); $g
}

$canvas = New-Object Windows.Controls.Canvas
$canvas.Width = $W; $canvas.Height = $H
$canvas.Background = Get-Brush $Ink
$grain = New-Object Windows.Shapes.Rectangle
$grain.Width = $W; $grain.Height = $H; $grain.Fill = New-Grain 160 7 18 $false
Add-At $canvas $grain 0 0

# ------------------------------------------------- the app, on the right ----
$shot = New-Object Windows.Controls.Image
$shot.Source = Get-Image (Join-Path $repo 'docs\screenshot.png'); $shot.Width = 820; $shot.Stretch = 'Uniform'
$frame = New-Object Windows.Controls.Border
$frame.BorderBrush = Get-Brush '#FF45454D'; $frame.BorderThickness = New-Object Windows.Thickness 1; $frame.Child = $shot
$frame.Effect = New-Object Windows.Media.Effects.DropShadowEffect
$frame.Effect.BlurRadius = 50; $frame.Effect.ShadowDepth = 0; $frame.Effect.Opacity = 0.9
Add-At $canvas $frame 560 92

# --------------------------------------------------- the stamp, on the left --
$sw = 470; $sh = 500
$stamp = New-Object Windows.Controls.Grid
$stamp.Width = $sw; $stamp.Height = $sh; $stamp.Background = Get-Brush $Cobalt
$stamp.Clip = New-Perforated $sw $sh
$stamp.Effect = New-Object Windows.Media.Effects.DropShadowEffect
$stamp.Effect.BlurRadius = 30; $stamp.Effect.ShadowDepth = 6; $stamp.Effect.Opacity = 0.6
$sg = New-Object Windows.Shapes.Rectangle; $sg.Fill = New-Grain 120 11 40 $true
[void]$stamp.Children.Add($sg)
$innerFrame = New-Object Windows.Controls.Border
$innerFrame.Margin = New-Object Windows.Thickness 18; $innerFrame.BorderBrush = Get-Brush $Ink
$innerFrame.BorderThickness = New-Object Windows.Thickness 2
[void]$stamp.Children.Add($innerFrame)
$inner = New-Object Windows.Controls.Canvas
$inner.Margin = New-Object Windows.Thickness 18
[void]$stamp.Children.Add($inner)

$mark = New-Object Windows.Controls.Image
$mark.Source = Get-Image (Join-Path $repo 'assets\burrow-stamp.png'); $mark.Width = 330; $mark.Height = 330
Add-At $inner $mark -12 -26
$k1 = New-Text ([string][char]0x5DE3) 46 $Ink 'Yu Gothic UI' 'Bold'
$k2 = New-Text ([string][char]0x7A74) 46 $Ink 'Yu Gothic UI' 'Bold'
Add-At $inner $k1 352 24
Add-At $inner $k2 352 80
Add-At $inner (New-Text 'A CAREFUL DISK CLEANER FOR WINDOWS' 15 $Ink 'Cascadia Mono, Consolas') 22 292
Add-At $inner (New-Text 'BURROW' 76 $Ink 'Arial Black') 14 304
Add-At $inner (New-Text 'NOTHING GOES THAT YOU DID NOT TICK' 15 $Ink 'Cascadia Mono, Consolas') 22 412
Add-At $canvas $stamp 52 70

# The version, on a cream starburst over the stamp's corner.
$badge = New-Object Windows.Controls.Grid
$badge.Width = 104; $badge.Height = 104
$star = New-Object Windows.Shapes.Path
$star.Data = New-Starburst 52 52 42 18; $star.Fill = Get-Brush $Paper
[void]$badge.Children.Add($star)
$bv = New-Object Windows.Controls.StackPanel
$bv.HorizontalAlignment = 'Center'; $bv.VerticalAlignment = 'Center'
$t1 = New-Text 'VER.' 11 $Ink 'Cascadia Mono, Consolas'; $t1.HorizontalAlignment = 'Center'
$core = Get-Content (Join-Path $repo 'src\Burrow.Core.ps1') -Raw
$ver = ([regex]::Match($core, "BurrowVersion = '(\d+\.\d+)").Groups[1].Value)
$t2 = New-Text $ver 24 $Ink 'Arial Black'; $t2.HorizontalAlignment = 'Center'
[void]$bv.Children.Add($t1); [void]$bv.Children.Add($t2)
[void]$badge.Children.Add($bv)
Add-At $canvas $badge (52 + $sw - 70) 40

# The postmark, over the screenshot's corner.
$pm = New-Object Windows.Controls.Grid
$pm.Width = 170; $pm.Height = 170
$disc = New-Object Windows.Shapes.Ellipse
$disc.Fill = Get-Brush $Ink; $disc.Stroke = Get-Brush $Paper; $disc.StrokeThickness = 2.5
$ring = New-Object Windows.Shapes.Ellipse
$ring.Margin = New-Object Windows.Thickness 9; $ring.Stroke = Get-Brush '#FF45454D'; $ring.StrokeThickness = 1.2
$ring.StrokeDashArray = New-Object Windows.Media.DoubleCollection; $ring.StrokeDashArray.Add(2); $ring.StrokeDashArray.Add(3)
[void]$pm.Children.Add($disc); [void]$pm.Children.Add($ring)
$pv = New-Object Windows.Controls.StackPanel
$pv.HorizontalAlignment = 'Center'; $pv.VerticalAlignment = 'Center'
foreach ($line in @(@('RECYCLE BIN', 12, '#FFA8A293', 'Cascadia Mono, Consolas'), @('UNDO', 30, $Magenta, 'Arial Black'), @('BY DEFAULT', 12, '#FFA8A293', 'Cascadia Mono, Consolas'))) {
    $t = New-Text $line[0] $line[1] $line[2] $line[3]; $t.HorizontalAlignment = 'Center'
    [void]$pv.Children.Add($t)
}
[void]$pm.Children.Add($pv)
Add-At $canvas $pm 1070 430

$url = New-Text 'github.com/nabrahma/Burrow' 18 $Paper 'Cascadia Mono, Consolas'
Add-At $canvas $url 58 596

$canvas.Measure((New-Object Windows.Size $W, $H))
$canvas.Arrange((New-Object Windows.Rect 0, 0, $W, $H))
$canvas.UpdateLayout()
$rtb = New-Object Windows.Media.Imaging.RenderTargetBitmap $W, $H, 96, 96, ([Windows.Media.PixelFormats]::Pbgra32)
$rtb.Render($canvas)
$enc = New-Object Windows.Media.Imaging.PngBitmapEncoder
$enc.Frames.Add([Windows.Media.Imaging.BitmapFrame]::Create($rtb))
$fs = [IO.File]::Create($OutFile)
try { $enc.Save($fs) } finally { $fs.Close() }
"wrote $OutFile"
