# Refait les captures d'ecran du README (assets\captures) en ouvrant l'application environ 40 secondes.
# Usage : powershell -STA -ExecutionPolicy Bypass -File outils\captures-ecran.ps1

$root = Split-Path -Parent $PSScriptRoot
$out = Join-Path $root 'assets\captures'
New-Item -ItemType Directory -Path $out -Force | Out-Null
$tmpData = Join-Path $env:TEMP 'pcboost_captures'
$code = [IO.File]::ReadAllText((Join-Path $root 'PCBoost.ps1'), [Text.Encoding]::UTF8)
$code = $code.Replace('$AppDir = Split-Path -Parent $AppPath', '$AppDir = "' + $root + '"; $DataDir = "' + $tmpData + '"')
# Fenetre de capture independante de PC Boost s'il est deja ouvert
$code = $code.Replace("'Local\JulesLetay.PCBoost'", "'Local\JulesLetay.PCBoost.Captures'")
$hook = @'
$script:steps = 0
function Shot($name) {
    $w = [int]$win.ActualWidth; $h = [int]$win.ActualHeight
    $rtb = New-Object System.Windows.Media.Imaging.RenderTargetBitmap $w, $h, 96, 96, ([System.Windows.Media.PixelFormats]::Pbgra32)
    $rtb.Render($win.Content)
    $enc = New-Object System.Windows.Media.Imaging.PngBitmapEncoder; $enc.Frames.Add([System.Windows.Media.Imaging.BitmapFrame]::Create($rtb))
    $fs = [IO.File]::Create((Join-Path 'OUTDIR' "$name.png")); $enc.Save($fs); $fs.Close()
}
$click = { param($b) $b.RaiseEvent((New-Object System.Windows.RoutedEventArgs ([System.Windows.Controls.Button]::ClickEvent))) }
$Settings.Theme = 'Sombre'; Apply-Theme
$ct = New-Object System.Windows.Threading.DispatcherTimer; $ct.Interval = [TimeSpan]::FromSeconds(1)
$ct.Add_Tick({
    $script:steps++
    switch ($script:steps) {
        25 { Shot 'tableau-de-bord'; & $click $ui.NavMon }
        27 { Shot 'moniteur'; & $click $ui.NavTests; & $click $ui.TabStab; & $click $ui.BtnStress }
        37 { Shot 'test-stabilite'; Stop-AllTests; $script:test = $null; $Settings.Theme = 'Clair'; Apply-Theme; & $click $ui.NavDash }
        39 { Shot 'theme-clair'; $ct.Stop(); $script:quitting = $true; $win.Close() }
    }
})
$ct.Start()
[void]$win.ShowDialog()
'@
$code = $code.Replace('[void]$script:wpfApp.Run($win)', $hook.Replace('OUTDIR', $out))
$code = $code.Replace('if ($Settings.Updates) { Start-UpdateCheck }', '')   # pas de recherche de mise a jour pendant les captures
$tmp = Join-Path $env:TEMP 'pcboost_captures.ps1'
[IO.File]::WriteAllText($tmp, $code, (New-Object Text.UTF8Encoding $true))
& "$env:windir\System32\WindowsPowerShell\v1.0\powershell.exe" -NoProfile -STA -ExecutionPolicy Bypass -File $tmp
Remove-Item $tmp, $tmpData -Recurse -Force -ErrorAction SilentlyContinue
Get-ChildItem $out | ForEach-Object { "Capture : $($_.Name)" }
