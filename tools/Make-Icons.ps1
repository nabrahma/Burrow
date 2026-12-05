<#
    Generates Burrow's mark: assets\Burrow.ico, assets\Burrow-Admin.ico,
    assets\burrow-256.png, assets\burrow-logo.png (512px), and the two-ink
    prints for the window's postage stamp (burrow-stamp*.png).

    The look: a halftone. The mole surfacing from its burrow is drawn once as an
    ordinary picture, then re-drawn as a grid of diamonds whose size follows how
    bright the picture is at that point - a printed-screen, dot-matrix eye -
    fading out into sparse dots at the edges. Over it, an electric-blue ring with
    a soft glow, targeting squares, and a glyph pointing down into the burrow.

    Halftone turns to mush below about 40px, so the 16 and 32px icon frames use
    a simplified solid mark inside the same ring.

    Deterministic (fixed random seed): re-running produces identical files.
        powershell -ExecutionPolicy Bypass -File .\tools\Make-Icons.ps1
#>
Add-Type -AssemblyName PresentationFramework, PresentationCore, WindowsBase

$OutDir = Join-Path (Split-Path -Parent $PSScriptRoot) 'assets'

function New-Solid { param([string]$Hex)
    $b = New-Object Windows.Media.SolidColorBrush ([Windows.Media.ColorConverter]::ConvertFromString($Hex)); $b.Freeze(); $b }
function New-Pen { param([string]$Hex, [double]$W)
    $p = New-Object Windows.Media.Pen ((New-Solid $Hex), $W); $p.StartLineCap = 'Round'; $p.EndLineCap = 'Round'; $p.Freeze(); $p }

# ------------------------------------------------------------ the picture ----
# The mole, as a plain illustration on transparent - used only as the source
# the halftone samples brightness from.
function New-MoleSource {
    param([int]$S)
    $v = New-Object Windows.Media.DrawingVisual
    $dc = $v.RenderOpen()
    $u = { param($n) [double]($n * $S) }
    $P = { param($x, $y) New-Object Windows.Point (& $u $x), (& $u $y) }
    # Shaded, not flat: a halftone only reads when the tones vary.
    $headFill = New-Object Windows.Media.RadialGradientBrush
    $headFill.GradientOrigin = New-Object Windows.Point 0.38, 0.30; $headFill.Center = New-Object Windows.Point 0.45, 0.40
    $headFill.RadiusX = 0.75; $headFill.RadiusY = 0.75
    $headFill.GradientStops.Add((New-Object Windows.Media.GradientStop ([Windows.Media.Colors]::White), 0))
    $headFill.GradientStops.Add((New-Object Windows.Media.GradientStop ([Windows.Media.ColorConverter]::ConvertFromString('#FFB4B4B4')), 0.65))
    $headFill.GradientStops.Add((New-Object Windows.Media.GradientStop ([Windows.Media.ColorConverter]::ConvertFromString('#FF6A6A6A')), 1))
    $bodyFill = New-Object Windows.Media.LinearGradientBrush
    $bodyFill.StartPoint = New-Object Windows.Point 0.5, 0; $bodyFill.EndPoint = New-Object Windows.Point 0.5, 1
    $bodyFill.GradientStops.Add((New-Object Windows.Media.GradientStop ([Windows.Media.ColorConverter]::ConvertFromString('#FFC8C8C8')), 0))
    $bodyFill.GradientStops.Add((New-Object Windows.Media.GradientStop ([Windows.Media.ColorConverter]::ConvertFromString('#FF4A4A4A')), 1))

    $holeY = 0.715
    $hole = New-Object Windows.Media.EllipseGeometry ((& $P 0.50 $holeY), (& $u 0.300), (& $u 0.100))
    $aboveRim = New-Object Windows.Media.RectangleGeometry (New-Object Windows.Rect 0, 0, $S, (& $u $holeY))
    $clip = New-Object Windows.Media.CombinedGeometry ([Windows.Media.GeometryCombineMode]::Union, $aboveRim, $hole)
    # The rim of the burrow, a faint lit edge around the dark hole.
    $dc.DrawGeometry($null, (New-Object Windows.Media.Pen ((New-Solid '#FF5A5A5A'), (& $u 0.022))), $hole)
    $dc.PushClip($clip)
    $dc.DrawEllipse($bodyFill, $null, (& $P 0.50 0.700), (& $u 0.180), (& $u 0.115))
    $head = New-Object Windows.Media.StreamGeometry
    $h = $head.Open()
    $h.BeginFigure((& $P 0.300 0.470), $true, $true)
    $h.BezierTo((& $P 0.300 0.290), (& $P 0.700 0.290), (& $P 0.700 0.470), $true, $true)
    $h.BezierTo((& $P 0.700 0.580), (& $P 0.595 0.605), (& $P 0.545 0.635), $true, $true)
    $h.LineTo((& $P 0.500 0.665), $true, $true)
    $h.BezierTo((& $P 0.405 0.605), (& $P 0.300 0.580), (& $P 0.300 0.470), $true, $true)
    $h.Close(); $head.Freeze()
    $dc.DrawGeometry($headFill, $null, $head)
    $sn = New-Object Windows.Media.StreamGeometry
    $c = $sn.Open()
    $c.BeginFigure((& $P 0.500 0.662), $true, $true)
    $c.BezierTo((& $P 0.425 0.600), (& $P 0.430 0.548), (& $P 0.500 0.548), $true, $true)
    $c.BezierTo((& $P 0.570 0.548), (& $P 0.575 0.600), (& $P 0.500 0.662), $true, $true)
    $c.Close(); $sn.Freeze()
    $dc.DrawGeometry((New-Solid '#FF8C8C8C'), $null, $sn)
    foreach ($dx in -0.115, 0.115) { $dc.DrawEllipse((New-Solid '#FF000000'), $null, (& $P (0.50 + $dx) 0.458), (& $u 0.021), (& $u 0.023)) }
    $dc.Pop()
    $dc.Close()

    $rtb = New-Object Windows.Media.Imaging.RenderTargetBitmap $S, $S, 96, 96, ([Windows.Media.PixelFormats]::Pbgra32)
    $rtb.Render($v)
    $px = New-Object byte[] ($S * $S * 4)
    $rtb.CopyPixels($px, $S * 4, 0)
    [pscustomobject]@{ Size = $S; Pixels = $px; HoleY = $holeY }
}

# Brightness 0..1 at a normalised point, averaged over a small square.
function Get-Brightness {
    param($Src, [double]$X, [double]$Y, [double]$R)
    $S = $Src.Size; $sum = 0.0; $n = 0
    $x0 = [int][math]::Max(0, ($X - $R) * $S); $x1 = [int][math]::Min($S - 1, ($X + $R) * $S)
    $y0 = [int][math]::Max(0, ($Y - $R) * $S); $y1 = [int][math]::Min($S - 1, ($Y + $R) * $S)
    for ($yy = $y0; $yy -le $y1; $yy += 2) {
        for ($xx = $x0; $xx -le $x1; $xx += 2) {
            $i = ($yy * $S + $xx) * 4
            $sum += (0.114 * $Src.Pixels[$i] + 0.587 * $Src.Pixels[$i + 1] + 0.299 * $Src.Pixels[$i + 2]) / 255.0
            $n++
        }
    }
    if ($n) { $sum / $n } else { 0 }
}

# --------------------------------------------------------------- the mark ----
<#
    -Print draws the mark as a two-ink print for the window's postage stamp:
    transparent background, halftone in Dots, everything else in Accent, and no
    glow - ink on paper does not glow.
#>
function New-MarkImage {
    param([int]$S, [string]$Accent, $Src, [switch]$Tile, [switch]$Print, [string]$Dots)
    $v = New-Object Windows.Media.DrawingVisual
    $dc = $v.RenderOpen()
    $u = { param($n) [double]($n * $S) }
    $P = { param($x, $y) New-Object Windows.Point (& $u $x), (& $u $y) }

    $bgRect = New-Object Windows.Rect 0, 0, $S, $S
    if ($Print) { }
    elseif ($Tile) { $dc.DrawRoundedRectangle((New-Solid '#FF060608'), (New-Pen '#FF1C1C22' ([math]::Max(1, $S / 128))), $bgRect, (& $u 0.20), (& $u 0.20)) }
    else { $dc.DrawRectangle((New-Solid '#FF060608'), $null, $bgRect) }

    $cx = 0.50; $cy = 0.50; $ringR = 0.315
    $accentFaint = '#28' + $Accent.Substring(3); $accentMid = '#66' + $Accent.Substring(3)

    if ($S -ge 40) {
        # The halftone: a grid of diamonds, size following brightness.
        $cells = if ($S -ge 512) { 56 } elseif ($S -ge 256) { 42 } elseif ($S -ge 128) { 28 } else { 16 }
        $cell = 1.0 / $cells
        $rng = New-Object Random 42
        for ($gy = 0; $gy -lt $cells; $gy++) {
            for ($gx = 0; $gx -lt $cells; $gx++) {
                $x = ($gx + 0.5) * $cell; $y = ($gy + 0.5) * $cell
                $b = Get-Brightness $Src $x $y ($cell * 0.45)
                # The eye-shaped halo: faint dots that thin out towards its edge.
                $ex = ($x - $cx) / 0.50; $ey = ($y - $cy) / 0.31
                $e = [math]::Sqrt($ex * $ex + $ey * $ey)
                if ($e -lt 1.0) {
                    $halo = 0.34 * [math]::Pow(1.0 - $e, 0.6)
                    $inHole = ((($x - 0.5) / 0.30) * (($x - 0.5) / 0.30) + (($y - $Src.HoleY) / 0.105) * (($y - $Src.HoleY) / 0.105)) -lt 1.0
                    if (-not $inHole -and $rng.NextDouble() -lt (1.0 - 0.8 * $e * $e)) { $b = [math]::Max($b, $halo) }
                }
                if ($b -lt 0.05) { continue }
                $r = $cell * 0.5 * [math]::Min(1.0, [math]::Sqrt($b) * 1.05)
                $g = [int](120 + 125 * [math]::Min(1, $b))
                $col = if ($Print) { $Dots } else { '#FF{0:X2}{0:X2}{1:X2}' -f $g, [math]::Min(255, $g + 6) }
                $geo = New-Object Windows.Media.StreamGeometry
                $ctx = $geo.Open()
                $ctx.BeginFigure((& $P $x ($y - $r)), $true, $true)
                $ctx.LineTo((& $P ($x + $r) $y), $true, $false)
                $ctx.LineTo((& $P $x ($y + $r)), $true, $false)
                $ctx.LineTo((& $P ($x - $r) $y), $true, $false)
                $ctx.Close(); $geo.Freeze()
                $dc.DrawGeometry((New-Solid $col), $null, $geo)
            }
        }
    } else {
        # Too small for halftone: a solid, simplified mole.
        $dc.DrawEllipse((New-Solid '#FFE8E8EE'), $null, (& $P 0.50 0.52), (& $u 0.19), (& $u 0.17))
        $dc.DrawEllipse((New-Solid '#FF060608'), $null, (& $P 0.50 0.74), (& $u 0.26), (& $u 0.07))
    }

    # The ring, with a glow built from wide, faint strokes under a sharp one.
    $ringW = if ($S -ge 40) { 0.0075 } else { 0.07 }
    # Assigned, not returned from an if: a pipeline would flatten the one-layer list.
    $ringLayers = @(@($accentFaint, $ringW * 6), @($accentMid, $ringW * 2.4), @($Accent, $ringW))
    if ($Print) { $ringLayers = @(, @($Accent, $ringW * 1.8)) }
    foreach ($layer in $ringLayers) {
        $dc.DrawEllipse($null, (New-Pen $layer[0] (& $u $layer[1])), (& $P $cx $cy), (& $u $ringR), (& $u $ringR))
    }

    if ($S -ge 64) {
        # Targeting squares, as on a scope.
        $sq = 0.042; $sw = [math]::Max(1, (& $u $(if ($Print) { 0.008 } else { 0.006 })))
        $pen = New-Pen $(if ($Print) { $Accent } else { '#FFF2F2F5' }) $sw
        foreach ($pt in @(@(0.50, 0.105), @((0.50 - $ringR * 0.83), (0.50 + $ringR * 0.66)), @((0.50 + $ringR * 0.83), (0.50 + $ringR * 0.66)))) {
            $dc.DrawRectangle($null, $pen, (New-Object Windows.Rect (& $u ($pt[0] - $sq / 2)), (& $u ($pt[1] - $sq / 2)), (& $u $sq), (& $u $sq)))
        }
        # The glyph: a mound and a mark pointing down into the burrow.
        $arc = New-Object Windows.Media.StreamGeometry
        $a = $arc.Open()
        $a.BeginFigure((& $P 0.385 0.835), $false, $false)
        $a.QuadraticBezierTo((& $P 0.50 0.895), (& $P 0.615 0.835), $true, $false)
        $a.Close(); $arc.Freeze()
        $arcLayers = @(@($accentFaint, 0.030), @($Accent, 0.011))
        if ($Print) { $arcLayers = @(, @($Accent, 0.013)) }
        foreach ($layer in $arcLayers) { $dc.DrawGeometry($null, (New-Pen $layer[0] (& $u $layer[1])), $arc) }
        $glyph = New-Object Windows.Media.StreamGeometry
        $gctx = $glyph.Open()
        foreach ($seg in @(@(0.50, 0.868, 0.50, 0.965), @(0.50, 0.900, 0.445, 0.950), @(0.50, 0.900, 0.555, 0.950))) {
            $gctx.BeginFigure((& $P $seg[0] $seg[1]), $false, $false)
            $gctx.LineTo((& $P $seg[2] $seg[3]), $true, $false)
        }
        $gctx.Close(); $glyph.Freeze()
        $glyphLayers = @(@($accentFaint, 0.026), @($Accent, 0.009))
        if ($Print) { $glyphLayers = @(, @($Accent, 0.011)) }
        foreach ($layer in $glyphLayers) { $dc.DrawGeometry($null, (New-Pen $layer[0] (& $u $layer[1])), $glyph) }
    }
    $dc.Close()

    $rtb = New-Object Windows.Media.Imaging.RenderTargetBitmap $S, $S, 96, 96, ([Windows.Media.PixelFormats]::Pbgra32)
    $rtb.Render($v)
    $enc = New-Object Windows.Media.Imaging.PngBitmapEncoder
    $enc.Frames.Add([Windows.Media.Imaging.BitmapFrame]::Create($rtb))
    $ms = New-Object System.IO.MemoryStream
    $enc.Save($ms)
    $ms.ToArray()
}

function Write-Ico {
    param([string]$Path, [byte[][]]$Images, [int[]]$Sizes)
    $fs = [System.IO.File]::Create($Path)
    $bw = New-Object System.IO.BinaryWriter $fs
    $bw.Write([uint16]0); $bw.Write([uint16]1); $bw.Write([uint16]$Images.Count)
    $offset = 6 + (16 * $Images.Count)
    for ($i = 0; $i -lt $Images.Count; $i++) {
        $s = $Sizes[$i]
        $bw.Write([byte]$(if ($s -ge 256) { 0 } else { $s }))   # 0 means 256 in the ICO spec
        $bw.Write([byte]$(if ($s -ge 256) { 0 } else { $s }))
        $bw.Write([byte]0); $bw.Write([byte]0)
        $bw.Write([uint16]1); $bw.Write([uint16]32)
        $bw.Write([uint32]$Images[$i].Length)
        $bw.Write([uint32]$offset)
        $offset += $Images[$i].Length
    }
    foreach ($img in $Images) { $bw.Write($img) }
    $bw.Flush(); $bw.Close(); $fs.Close()
}

$src = New-MoleSource 512
$sizes = 256, 128, 64, 48, 32, 16
$blue = '#FF3346FF'; $magenta = '#FFE25AD3'

$imgs = foreach ($s in $sizes) { ,(New-MarkImage -S $s -Accent $blue -Src $src -Tile) }
Write-Ico (Join-Path $OutDir 'Burrow.ico') $imgs $sizes
"wrote Burrow.ico"

# The README logo: the same 256px frame, as a plain PNG GitHub can render.
[IO.File]::WriteAllBytes((Join-Path $OutDir 'burrow-256.png'), $imgs[0])
"wrote burrow-256.png"

# Full-bleed 512px mark for the window header, the banner and social cards.
[IO.File]::WriteAllBytes((Join-Path $OutDir 'burrow-logo.png'), (New-MarkImage -S 512 -Accent $blue -Src $src))
"wrote burrow-logo.png"

# Admin: the same mark in magenta, so an elevated window is unmistakable.
$imgsA = foreach ($s in $sizes) { ,(New-MarkImage -S $s -Accent $magenta -Src $src -Tile) }
Write-Ico (Join-Path $OutDir 'Burrow-Admin.ico') $imgsA $sizes
"wrote Burrow-Admin.ico"
[IO.File]::WriteAllBytes((Join-Path $OutDir 'burrow-logo-admin.png'), (New-MarkImage -S 512 -Accent $magenta -Src $src))
"wrote burrow-logo-admin.png"

# The window's postage stamp is cobalt (magenta when elevated), so its mark is
# printed in the other ink, with black for the ring and the line work.
$ink = '#FF0A0A0B'; $stampMagenta = '#FFFF4FD8'; $stampCobalt = '#FF3349FF'
[IO.File]::WriteAllBytes((Join-Path $OutDir 'burrow-stamp.png'), (New-MarkImage -S 512 -Accent $ink -Dots $stampMagenta -Src $src -Print))
"wrote burrow-stamp.png"
[IO.File]::WriteAllBytes((Join-Path $OutDir 'burrow-stamp-admin.png'), (New-MarkImage -S 512 -Accent $ink -Dots $stampCobalt -Src $src -Print))
"wrote burrow-stamp-admin.png"
