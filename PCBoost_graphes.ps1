# PC Boost - graphiques a plusieurs courbes et jauges circulaires
# Ce fichier est charge par PCBoost.ps1 (il utilise $win pour les couleurs du theme).

$ChartCap = 120   # nombre de points affiches (2 minutes a 1 point par seconde)

function New-Chart($canvas, $series, [double]$min, [double]$max, [bool]$auto) {
    $grid = @()
    foreach ($i in 0..3) {
        $l = New-Object System.Windows.Shapes.Line
        $l.SetResourceReference([System.Windows.Shapes.Shape]::StrokeProperty, 'Line'); $l.StrokeThickness = 1
        $l.StrokeDashArray = New-Object System.Windows.Media.DoubleCollection (, [double[]](2, 3))
        [void]$canvas.Children.Add($l); $grid += $l
    }
    $axis = New-Object System.Windows.Controls.TextBlock
    $axis.FontSize = 10; $axis.SetResourceReference([System.Windows.Controls.TextBlock]::ForegroundProperty, 'Muted')
    [void]$canvas.Children.Add($axis)
    $list = @()
    $first = $true
    foreach ($s in $series) {
        $fill = $null
        if ($first) {
            $fill = New-Object System.Windows.Shapes.Polygon
            $fill.SetResourceReference([System.Windows.Shapes.Shape]::FillProperty, $s.Brush)
            $fill.Opacity = 0.14
            [void]$canvas.Children.Add($fill)
        }
        $line = New-Object System.Windows.Shapes.Polyline
        $line.SetResourceReference([System.Windows.Shapes.Shape]::StrokeProperty, $s.Brush)
        $line.StrokeThickness = 1.6; $line.StrokeLineJoin = 'Round'
        [void]$canvas.Children.Add($line)
        $list += @{ Key = $s.Key; Name = $s.Name; Brush = $s.Brush; Line = $line; Fill = $fill; Data = New-Object 'System.Collections.Generic.List[double]'; ValueText = $null; Unit = $s.Unit; Dec = [int]$s.Dec }
        $first = $false
    }
    $canvas.Add_SizeChanged({ $script:redrawAll = $true })
    return @{ Canvas = $canvas; Series = $list; Grid = $grid; Axis = $axis; Min = $min; Max = $max; Auto = $auto }
}

function Add-Legend($panel, $chart) {
    foreach ($s in $chart.Series) {
        $sp = New-Object System.Windows.Controls.StackPanel; $sp.Orientation = 'Horizontal'; $sp.Margin = $(if ($panel.Children.Count) { '16,0,0,0' } else { '0' })
        $dot = New-Object System.Windows.Shapes.Rectangle; $dot.Width = 10; $dot.Height = 3; $dot.VerticalAlignment = 'Center'; $dot.Margin = '0,0,6,0'
        $dot.SetResourceReference([System.Windows.Shapes.Shape]::FillProperty, $s.Brush)
        $t = New-Object System.Windows.Controls.TextBlock; $t.Text = $s.Name; $t.FontSize = 11; $t.SetResourceReference([System.Windows.Controls.TextBlock]::ForegroundProperty, 'Muted')
        $v = New-Object System.Windows.Controls.TextBlock; $v.FontSize = 11; $v.Margin = '6,0,0,0'; $v.FontFamily = $win.FindResource('MonoFont')
        $v.SetResourceReference([System.Windows.Controls.TextBlock]::ForegroundProperty, 'Fg')
        [void]$sp.Children.Add($dot); [void]$sp.Children.Add($t); [void]$sp.Children.Add($v); [void]$panel.Children.Add($sp)
        $s.ValueText = $v
    }
}

function Push-Chart($chart, $key, $v) {
    $s = $chart.Series | Where-Object { $_.Key -eq $key } | Select-Object -First 1
    if (-not $s -or $null -eq $v) { return }
    $s.Data.Add([double]$v); if ($s.Data.Count -gt $ChartCap) { $s.Data.RemoveAt(0) }
    if ($s.ValueText) { $s.ValueText.Text = ("{0:N$($s.Dec)}{1}" -f $v, $s.Unit) }
}

function Draw-Chart($chart) {
    $c = $chart.Canvas; $w = $c.ActualWidth; $h = $c.ActualHeight
    if ($w -le 0 -or $h -le 0) { return }
    for ($i = 0; $i -lt 4; $i++) { $y = [math]::Max(0.5, [math]::Round($h * $i / 3) - 0.5); $l = $chart.Grid[$i]; $l.X1 = 0; $l.X2 = $w; $l.Y1 = $y; $l.Y2 = $y }
    $lo = $chart.Min; $hi = $chart.Max
    if ($chart.Auto) {
        $mx = 0; foreach ($s in $chart.Series) { foreach ($v in $s.Data) { if ($v -gt $mx) { $mx = $v } } }
        $hi = [math]::Max($chart.Max, [math]::Ceiling($mx * 1.15))
    }
    $chart.Axis.Text = "$hi"; [System.Windows.Controls.Canvas]::SetLeft($chart.Axis, 2); [System.Windows.Controls.Canvas]::SetTop($chart.Axis, 2)
    foreach ($s in $chart.Series) {
        $n = $s.Data.Count
        if ($n -lt 2) { $s.Line.Points = $null; if ($s.Fill) { $s.Fill.Points = $null }; continue }
        $pts = New-Object System.Windows.Media.PointCollection
        for ($i = 0; $i -lt $n; $i++) {
            $x = $w * ($ChartCap - $n + $i) / ($ChartCap - 1)
            $v = [math]::Max($lo, [math]::Min($hi, $s.Data[$i]))
            $pts.Add((New-Object System.Windows.Point $x, ($h - ($v - $lo) / ($hi - $lo) * ($h - 4) - 2)))
        }
        $s.Line.Points = $pts
        if ($s.Fill) {
            $fp = New-Object System.Windows.Media.PointCollection
            $fp.Add((New-Object System.Windows.Point ($w * ($ChartCap - $n) / ($ChartCap - 1)), $h))
            foreach ($p in $pts) { $fp.Add($p) }
            $fp.Add((New-Object System.Windows.Point $w, $h))
            $s.Fill.Points = $fp
        }
    }
}

# ---------------------------------------------------------------- Jauges circulaires (arc de 240 degres)
function Get-ArcGeometry([double]$cx, [double]$cy, [double]$r, [double]$a0, [double]$a1) {
    $rad0 = $a0 * [math]::PI / 180; $rad1 = $a1 * [math]::PI / 180
    $p0 = New-Object System.Windows.Point ($cx + $r * [math]::Cos($rad0)), ($cy + $r * [math]::Sin($rad0))
    $p1 = New-Object System.Windows.Point ($cx + $r * [math]::Cos($rad1)), ($cy + $r * [math]::Sin($rad1))
    $seg = New-Object System.Windows.Media.ArcSegment $p1, (New-Object System.Windows.Size $r, $r), 0, (($a1 - $a0) -gt 180), ([System.Windows.Media.SweepDirection]::Clockwise), $true
    $fig = New-Object System.Windows.Media.PathFigure; $fig.StartPoint = $p0; [void]$fig.Segments.Add($seg)
    $geo = New-Object System.Windows.Media.PathGeometry; [void]$geo.Figures.Add($fig)
    return $geo
}

function New-Gauge($hostGrid) {
    $cv = New-Object System.Windows.Controls.Canvas; $cv.Width = 180; $cv.Height = 130; $cv.HorizontalAlignment = 'Center'
    $bg = New-Object System.Windows.Shapes.Path; $bg.StrokeThickness = 10; $bg.StrokeStartLineCap = 'Round'; $bg.StrokeEndLineCap = 'Round'
    $bg.SetResourceReference([System.Windows.Shapes.Shape]::StrokeProperty, 'Panel2')
    $bg.Data = Get-ArcGeometry 90 72 58 150 390
    $fg = New-Object System.Windows.Shapes.Path; $fg.StrokeThickness = 10; $fg.StrokeStartLineCap = 'Round'; $fg.StrokeEndLineCap = 'Round'
    $fg.SetResourceReference([System.Windows.Shapes.Shape]::StrokeProperty, 'Accent')
    [void]$cv.Children.Add($bg); [void]$cv.Children.Add($fg)
    $val = New-Object System.Windows.Controls.TextBlock; $val.FontSize = 28; $val.FontWeight = 'SemiBold'; $val.FontFamily = $win.FindResource('MonoFont')
    $val.SetResourceReference([System.Windows.Controls.TextBlock]::ForegroundProperty, 'Fg'); $val.Width = 180; $val.TextAlignment = 'Center'; $val.Text = '--'
    [System.Windows.Controls.Canvas]::SetTop($val, 50)
    $unit = New-Object System.Windows.Controls.TextBlock; $unit.FontSize = 11; $unit.Width = 180; $unit.TextAlignment = 'Center'
    $unit.SetResourceReference([System.Windows.Controls.TextBlock]::ForegroundProperty, 'Muted')
    [System.Windows.Controls.Canvas]::SetTop($unit, 88)
    [void]$cv.Children.Add($val); [void]$cv.Children.Add($unit)
    [void]$hostGrid.Children.Add($cv)
    return @{ Fg = $fg; Val = $val; Unit = $unit; Last = -1 }
}

function Set-Gauge($g, $value, [double]$max, [string]$text, [string]$unit, [string]$brushKey) {
    $g.Val.Text = $text; $g.Unit.Text = $unit
    $g.Fg.SetResourceReference([System.Windows.Shapes.Shape]::StrokeProperty, $brushKey)
    if ($null -eq $value) { $g.Fg.Data = $null; return }
    $p = [math]::Max([double]0, [math]::Min([double]1, [double]$value / $max))
    $deg = [math]::Round(240 * $p, 1)
    if ($deg -eq $g.Last) { return }
    $g.Last = $deg
    if ($deg -lt 1) { $g.Fg.Data = $null } else { $g.Fg.Data = Get-ArcGeometry 90 72 58 150 (150 + $deg) }
}
