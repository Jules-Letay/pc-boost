# Genere le logo de PC Boost : assets\logo.png (512 px) et assets\logo.ico (16 a 256 px)
# Usage : powershell -STA -ExecutionPolicy Bypass -File outils\creer-logo.ps1

Add-Type -AssemblyName PresentationFramework, PresentationCore, WindowsBase
$root = Split-Path -Parent $PSScriptRoot
$assets = Join-Path $root 'assets'
New-Item -ItemType Directory -Path $assets -Force | Out-Null

function C($hex) { [System.Windows.Media.ColorConverter]::ConvertFromString($hex) }
function Pt($x, $y) { New-Object System.Windows.Point $x, $y }
function Arc([double]$cx, [double]$cy, [double]$r, [double]$a0, [double]$a1) {
    $p0 = Pt ($cx + $r * [math]::Cos($a0 * [math]::PI / 180)) ($cy + $r * [math]::Sin($a0 * [math]::PI / 180))
    $p1 = Pt ($cx + $r * [math]::Cos($a1 * [math]::PI / 180)) ($cy + $r * [math]::Sin($a1 * [math]::PI / 180))
    $seg = New-Object System.Windows.Media.ArcSegment $p1, (New-Object System.Windows.Size $r, $r), 0, (($a1 - $a0) -gt 180), ([System.Windows.Media.SweepDirection]::Clockwise), $true
    $fig = New-Object System.Windows.Media.PathFigure; $fig.StartPoint = $p0; [void]$fig.Segments.Add($seg)
    $g = New-Object System.Windows.Media.PathGeometry; [void]$g.Figures.Add($fig); $g
}

function Render([int]$size) {
    $dv = New-Object System.Windows.Media.DrawingVisual
    $dc = $dv.RenderOpen()
    $dc.PushTransform((New-Object System.Windows.Media.ScaleTransform ($size / 256), ($size / 256)))

    # Fond : carre arrondi sombre avec un leger degrade
    $bg = New-Object System.Windows.Media.LinearGradientBrush (C '#1E242D'), (C '#0B0D11'), 90
    $dc.DrawRoundedRectangle($bg, (New-Object System.Windows.Media.Pen (New-Object System.Windows.Media.SolidColorBrush (C '#2A313C')), 2), (New-Object System.Windows.Rect 4, 4, 248, 248), 56, 56)

    # Jauge : piste grise puis arc orange degrade (75 %)
    $track = New-Object System.Windows.Media.Pen (New-Object System.Windows.Media.SolidColorBrush (C '#2A313C')), 20
    $track.StartLineCap = 'Round'; $track.EndLineCap = 'Round'
    $dc.DrawGeometry($null, $track, (Arc 128 140 80 150 390))
    $grad = New-Object System.Windows.Media.LinearGradientBrush
    $grad.StartPoint = Pt 0 1; $grad.EndPoint = Pt 1 0
    $grad.GradientStops.Add((New-Object System.Windows.Media.GradientStop (C '#FFB020'), 0))
    $grad.GradientStops.Add((New-Object System.Windows.Media.GradientStop (C '#FF7A1A'), 0.55))
    $grad.GradientStops.Add((New-Object System.Windows.Media.GradientStop (C '#FF4D4F'), 1))
    $arc = New-Object System.Windows.Media.Pen $grad, 20
    $arc.StartLineCap = 'Round'; $arc.EndLineCap = 'Round'
    $dc.DrawGeometry($null, $arc, (Arc 128 140 80 150 330))

    # Eclair au centre
    $bolt = [System.Windows.Media.Geometry]::Parse('M 140,74 L 98,146 L 124,146 L 112,200 L 160,120 L 133,120 L 148,74 Z')
    $glow = New-Object System.Windows.Media.SolidColorBrush (C '#FF7A1A'); $glow.Opacity = 0.35
    $dc.PushTransform((New-Object System.Windows.Media.TranslateTransform 0, 3))
    $dc.DrawGeometry($glow, $null, $bolt)
    $dc.Pop()
    $dc.DrawGeometry((New-Object System.Windows.Media.SolidColorBrush (C '#F4F4F5')), $null, $bolt)

    $dc.Pop(); $dc.Close()
    $bmp = New-Object System.Windows.Media.Imaging.RenderTargetBitmap $size, $size, 96, 96, ([System.Windows.Media.PixelFormats]::Pbgra32)
    $bmp.Render($dv)
    $enc = New-Object System.Windows.Media.Imaging.PngBitmapEncoder
    $enc.Frames.Add([System.Windows.Media.Imaging.BitmapFrame]::Create($bmp))
    $ms = New-Object System.IO.MemoryStream; $enc.Save($ms)
    return , $ms.ToArray()
}

# PNG 512 px
[IO.File]::WriteAllBytes((Join-Path $assets 'logo.png'), (Render 512))

# ICO multi-tailles (images PNG dans le conteneur ICO)
$sizes = 16, 24, 32, 48, 64, 128, 256
$images = @(); foreach ($s in $sizes) { $images += , (Render $s) }
$ms = New-Object System.IO.MemoryStream; $w = New-Object System.IO.BinaryWriter $ms
$w.Write([uint16]0); $w.Write([uint16]1); $w.Write([uint16]$sizes.Count)
$offset = 6 + 16 * $sizes.Count
for ($i = 0; $i -lt $sizes.Count; $i++) {
    $s = $sizes[$i]; $b = if ($s -ge 256) { 0 } else { $s }
    $w.Write([byte]$b); $w.Write([byte]$b); $w.Write([byte]0); $w.Write([byte]0)
    $w.Write([uint16]1); $w.Write([uint16]32); $w.Write([uint32]$images[$i].Length); $w.Write([uint32]$offset)
    $offset += $images[$i].Length
}
foreach ($img in $images) { $w.Write($img) }
$w.Flush(); [IO.File]::WriteAllBytes((Join-Path $assets 'logo.ico'), $ms.ToArray())
"Logo créé : $assets"
