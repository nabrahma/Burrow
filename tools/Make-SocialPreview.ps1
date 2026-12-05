<#
.SYNOPSIS
    Renders docs/social-preview.png (1280x640), the card GitHub shows when the
    repository link is shared.

.DESCRIPTION
    Built from the real logo and the real screenshot, so refresh those first:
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

$bc = New-Object Windows.Media.BrushConverter
function Get-Brush { param([string]$Hex) $bc.ConvertFromString($Hex) }
function Get-Image {
    param([string]$Path)
    $bi = New-Object Windows.Media.Imaging.BitmapImage
    $bi.BeginInit(); $bi.CacheOption = 'OnLoad'; $bi.UriSource = New-Object Uri $Path; $bi.EndInit(); $bi.Freeze()
    $bi
}
function New-Text {
    param([string]$Text, [double]$Size, [string]$Color, [string]$Weight = 'Normal')
    $t = New-Object Windows.Controls.TextBlock
    $t.Text = $Text; $t.FontSize = $Size; $t.Foreground = Get-Brush $Color
    $t.FontWeight = [Windows.FontWeights]::$Weight
    $t.FontFamily = New-Object Windows.Media.FontFamily 'Segoe UI'
    $t
}

$canvas = New-Object Windows.Controls.Canvas
$canvas.Width = $W; $canvas.Height = $H
$bg = New-Object Windows.Media.LinearGradientBrush
$bg.StartPoint = New-Object Windows.Point 0, 0; $bg.EndPoint = New-Object Windows.Point 1, 1
$bg.GradientStops.Add((New-Object Windows.Media.GradientStop ([Windows.Media.ColorConverter]::ConvertFromString('#FF20232B')), 0))
$bg.GradientStops.Add((New-Object Windows.Media.GradientStop ([Windows.Media.ColorConverter]::ConvertFromString('#FF121419')), 1))
$canvas.Background = $bg

# The app itself, bleeding off the right edge.
$shot = New-Object Windows.Controls.Image
$shot.Source = Get-Image (Join-Path $repo 'docs\screenshot.png'); $shot.Width = 760; $shot.Stretch = 'Uniform'
$frame = New-Object Windows.Controls.Border
$frame.CornerRadius = New-Object Windows.CornerRadius 14; $frame.BorderBrush = Get-Brush '#FF3D4350'
$frame.BorderThickness = New-Object Windows.Thickness 1; $frame.ClipToBounds = $true; $frame.Child = $shot
$frame.Effect = New-Object Windows.Media.Effects.DropShadowEffect
$frame.Effect.BlurRadius = 40; $frame.Effect.ShadowDepth = 0; $frame.Effect.Opacity = 0.7
[Windows.Controls.Canvas]::SetLeft($frame, 600); [Windows.Controls.Canvas]::SetTop($frame, 118)
[void]$canvas.Children.Add($frame)

# Logo, name, promise.
$logo = New-Object Windows.Controls.Image
$logo.Source = Get-Image (Join-Path $repo 'assets\burrow-256.png'); $logo.Width = 112; $logo.Height = 112
[Windows.Controls.Canvas]::SetLeft($logo, 72); [Windows.Controls.Canvas]::SetTop($logo, 96)
[void]$canvas.Children.Add($logo)

$items = @(
    @{ E = (New-Text 'Burrow' 80 '#FFE6E8EC' 'Bold');                      X = 66; Y = 214 }
    @{ E = (New-Text 'A careful disk cleaner for Windows' 28 '#FFB4BAC7'); X = 72; Y = 322 }
    @{ E = (New-Text 'Every item says what it is and what deleting it costs' 19 '#FF8A90A0'); X = 72; Y = 398 }
    @{ E = (New-Text 'Recycle Bin by default  |  Nothing to install' 19 '#FF8A90A0'); X = 72; Y = 430 }
    @{ E = (New-Text 'github.com/nabrahma/Burrow' 19 '#FF6FD3A3' 'SemiBold'); X = 72; Y = 520 }
)
foreach ($i in $items) {
    [Windows.Controls.Canvas]::SetLeft($i.E, $i.X); [Windows.Controls.Canvas]::SetTop($i.E, $i.Y)
    [void]$canvas.Children.Add($i.E)
}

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
