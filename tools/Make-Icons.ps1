<#
    Generates Burrow.ico and Burrow-Admin.ico.

    Drawn with WPF vector geometry and rendered to a real multi-resolution .ico
    (256/128/64/48/32/16, PNG-compressed entries), so the icon stays crisp on the
    desktop, in the taskbar and in small list views.

    The mark: a mole surfacing from its burrow. Silhouette-first so it still reads
    at 16px, where detail turns to mush.

    Re-run any time to regenerate assets\Burrow.ico and assets\Burrow-Admin.ico:
        powershell -ExecutionPolicy Bypass -File .\tools\Make-Icons.ps1
#>
Add-Type -AssemblyName PresentationFramework, PresentationCore, WindowsBase

$OutDir = Join-Path (Split-Path -Parent $PSScriptRoot) 'assets'

function New-Brush {
    param([string]$From, [string]$To)
    $b = New-Object Windows.Media.LinearGradientBrush
    $b.StartPoint = New-Object Windows.Point 0, 0
    $b.EndPoint   = New-Object Windows.Point 1, 1
    $b.GradientStops.Add((New-Object Windows.Media.GradientStop ([Windows.Media.ColorConverter]::ConvertFromString($From)), 0))
    $b.GradientStops.Add((New-Object Windows.Media.GradientStop ([Windows.Media.ColorConverter]::ConvertFromString($To)),   1))
    $b.Freeze(); $b
}
function New-Solid { param([string]$Hex)
    $b = New-Object Windows.Media.SolidColorBrush ([Windows.Media.ColorConverter]::ConvertFromString($Hex)); $b.Freeze(); $b }

function New-IconImage {
    param([int]$S, [string]$TileFrom, [string]$TileTo, [switch]$Admin)

    $v  = New-Object Windows.Media.DrawingVisual
    $dc = $v.RenderOpen()
    $u  = { param($n) [double]($n * $S) }   # normalised 0..1 -> pixels

    # --- tile -------------------------------------------------------------
    $tile = New-Object Windows.Rect (& $u 0.015), (& $u 0.015), (& $u 0.97), (& $u 0.97)
    $dc.DrawRoundedRectangle((New-Brush $TileFrom $TileTo), $null, $tile, (& $u 0.22), (& $u 0.22))

    # --- soil mound: a lighter band the burrow sits in ---------------------
    $mound = New-Object Windows.Media.EllipseGeometry (
        (New-Object Windows.Point (& $u 0.50), (& $u 0.95)), (& $u 0.46), (& $u 0.30))
    $dc.PushClip((New-Object Windows.Media.RectangleGeometry $tile))
    $dc.DrawGeometry((New-Solid '#26000000'), $null, $mound)

    # --- the hole ---------------------------------------------------------
    $holeY = 0.720
    $hole  = New-Object Windows.Media.EllipseGeometry (
        (New-Object Windows.Point (& $u 0.50), (& $u $holeY)), (& $u 0.340), (& $u 0.128))
    $dc.DrawGeometry((New-Solid '#FF13241D'), $null, $hole)

    # The mole may spill over the rim, but must never appear BELOW the hole - so
    # clip it to (everything above the rim line) UNION (the hole itself). Painting
    # the rim over the top instead leaves the body visible underneath and the whole
    # thing reads as an animal sitting on a black bar.
    $aboveRim = New-Object Windows.Media.RectangleGeometry (New-Object Windows.Rect 0, 0, $S, (& $u $holeY))
    $moleClip = New-Object Windows.Media.CombinedGeometry (
        [Windows.Media.GeometryCombineMode]::Union, $aboveRim, $hole)
    $moleClip.Freeze()
    $dc.PushClip($moleClip)

    # --- mole ------------------------------------------------------------
    # Body runs from 0.30 down to 0.86 so the hole's front lip genuinely cuts
    # across it. Without that overlap it reads as an animal sitting on a shadow.
    $cream = New-Solid '#FFF4EADA'
    $dark  = New-Solid '#FF2A211B'

    # No ears, and a head that tapers to the snout. Round ears plus a round head
    # is a bear; the taper is what makes this read as a mole.
    $P = { param($x, $y) New-Object Windows.Point (& $u $x), (& $u $y) }

    # shoulders first, so the head sits in front
    $dc.DrawEllipse($cream, $null, (& $P 0.50 0.700), (& $u 0.185), (& $u 0.120))

    $head = New-Object Windows.Media.StreamGeometry
    $h = $head.Open()
    $h.BeginFigure((& $P 0.285 0.470), $true, $true)
    $h.BezierTo((& $P 0.285 0.290), (& $P 0.715 0.290), (& $P 0.715 0.470), $true, $true)  # domed skull
    $h.BezierTo((& $P 0.715 0.585), (& $P 0.600 0.610), (& $P 0.545 0.640), $true, $true)  # right cheek in
    $h.LineTo((& $P 0.500 0.672), $true, $true)                                            # snout tip
    $h.BezierTo((& $P 0.400 0.610), (& $P 0.285 0.585), (& $P 0.285 0.470), $true, $true)  # left cheek up
    $h.Close(); $head.Freeze()
    $dc.DrawGeometry($cream, $null, $head)

    # pink snout, wrapped around the tapered tip
    $sg = New-Object Windows.Media.StreamGeometry
    $c  = $sg.Open()
    $c.BeginFigure((& $P 0.500 0.668), $true, $true)
    $c.BezierTo((& $P 0.420 0.600), (& $P 0.425 0.545), (& $P 0.500 0.545), $true, $true)
    $c.BezierTo((& $P 0.575 0.545), (& $P 0.580 0.600), (& $P 0.500 0.668), $true, $true)
    $c.Close(); $sg.Freeze()
    $dc.DrawGeometry((New-Solid '#FFE58AA0'), $null, $sg)

    if ($S -ge 32) {
        # moles are famously near-blind: tiny dots, set high and wide
        foreach ($dx in -0.125, 0.125) {
            $dc.DrawEllipse($dark, $null, (& $P (0.50 + $dx) 0.455), (& $u 0.021), (& $u 0.023))
        }
    }

    $dc.Pop()   # end mole clip

    # --- rim highlight, to read as an edge rather than a flat shadow -------
    $rimPen = New-Object Windows.Media.Pen ((New-Solid '#33FFFFFF'), (& $u 0.022))
    $dc.DrawGeometry($null, $rimPen, $hole)

    # --- digging paws gripping the near rim --------------------------------
    # Drawn last and unclipped, so they overlap the rim: that overlap is what
    # sells "climbing out" rather than "pasted behind".
    if ($S -ge 32) {
        foreach ($dx in -0.230, 0.230) {
            $dc.DrawEllipse($cream, $null,
                (New-Object Windows.Point (& $u (0.50 + $dx)), (& $u 0.705)), (& $u 0.072), (& $u 0.052))
            # spade-like digging claws - the other unmistakable mole cue
            if ($S -ge 48) {
                foreach ($k in -1, 0, 1) {
                    $cxx = 0.50 + $dx + ($k * 0.030)
                    $dc.DrawEllipse($dark, $null,
                        (New-Object Windows.Point (& $u $cxx), (& $u 0.740)), (& $u 0.010), (& $u 0.018))
                }
            }
        }
    }

    # --- admin badge: a UAC-style shield, bottom right ---------------------
    if ($Admin -and $S -ge 32) {
        $cx = & $u 0.775; $cy = & $u 0.775; $r = & $u 0.185
        $sg = New-Object Windows.Media.StreamGeometry
        $ctx = $sg.Open()
        $ctx.BeginFigure((New-Object Windows.Point $cx, ($cy - $r)), $true, $true)
        $ctx.LineTo((New-Object Windows.Point ($cx + $r * 0.85), ($cy - $r * 0.55)), $true, $true)
        $ctx.LineTo((New-Object Windows.Point ($cx + $r * 0.85), ($cy + $r * 0.15)), $true, $true)
        $ctx.LineTo((New-Object Windows.Point $cx, ($cy + $r)), $true, $true)
        $ctx.LineTo((New-Object Windows.Point ($cx - $r * 0.85), ($cy + $r * 0.15)), $true, $true)
        $ctx.LineTo((New-Object Windows.Point ($cx - $r * 0.85), ($cy - $r * 0.55)), $true, $true)
        $ctx.Close()
        $sg.Freeze()
        $pen = New-Object Windows.Media.Pen ((New-Solid '#FFFFFFFF'), (& $u 0.030))
        $dc.DrawGeometry((New-Solid '#FF2C6ED5'), $pen, $sg)
        # left half lighter, the way the Windows shield is split
        $half = New-Object Windows.Media.RectangleGeometry (New-Object Windows.Rect 0, 0, $cx, $S)
        $dc.PushClip($half)
        $dc.DrawGeometry((New-Solid '#FFF2C230'), $null, $sg)
        $dc.Pop()
        $dc.DrawGeometry($null, $pen, $sg)
    }

    $dc.Pop()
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

$sizes = 256, 128, 64, 48, 32, 16

# Standard: the green of Burrow's own accent.
$imgs = foreach ($s in $sizes) { ,(New-IconImage -S $s -TileFrom '#FF3E9A72' -TileTo '#FF14402F') }
Write-Ico (Join-Path $OutDir 'Burrow.ico') $imgs $sizes
"wrote Burrow.ico"

# The README logo: the same 256px frame, as a plain PNG GitHub can render.
[IO.File]::WriteAllBytes((Join-Path $OutDir 'burrow-256.png'), $imgs[0])
"wrote burrow-256.png"

# Admin: amber, so it is unmistakable at a glance, plus the shield.
$imgsA = foreach ($s in $sizes) { ,(New-IconImage -S $s -TileFrom '#FFD79A3C' -TileTo '#FF6B3F12' -Admin) }
Write-Ico (Join-Path $OutDir 'Burrow-Admin.ico') $imgsA $sizes
"wrote Burrow-Admin.ico"
