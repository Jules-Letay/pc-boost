# PC Boost 3 - surveillance, tests et optimisation (inspiré des outils de diagnostic comme OCCT)
# Lancement : powershell.exe -STA -ExecutionPolicy Bypass -File PCBoost.ps1
# Fichiers : PCBoost.ps1 (cœur), PCBoost_pages.ps1 (pages), PCBoost_graphes.ps1 (graphiques),
#            PCBoost_moteur.ps1 (capteurs et tests), PCBoost.xaml (mise en page), Capteurs\ (LibreHardwareMonitor)
# Parametres (passes par PCBoost.exe) : -DataDir = dossier des reglages et journaux, -ExeDir = dossier de l'exe
param([string]$DataDir = '', [string]$ExeDir = '', [switch]$Relance)

Add-Type -AssemblyName PresentationFramework, PresentationCore, WindowsBase
$ErrorActionPreference = 'SilentlyContinue'

# Une seule fenetre PC Boost a la fois : sinon, on ramene la fenetre deja ouverte au premier plan.
# -Relance (passage en administrateur) attend que l'ancienne fenetre se ferme.
$script:mutex = $null; $dejaOuvert = $false
try {
    $script:mutex = New-Object System.Threading.Mutex($false, 'Local\JulesLetay.PCBoost')
    if (-not $script:mutex.WaitOne($(if ($Relance) { 10000 } else { 0 }))) { $dejaOuvert = $true }
} catch [System.Threading.AbandonedMutexException] { } catch { $dejaOuvert = $true }
# Application WPF : l'app reste active quand la fenetre est cachee pres de l'horloge
$script:wpfApp = [System.Windows.Application]::Current
if (-not $script:wpfApp -and -not $dejaOuvert) { $script:wpfApp = New-Object System.Windows.Application; $script:wpfApp.ShutdownMode = 'OnExplicitShutdown' }
if ($dejaOuvert) {
    try { [void](New-Object -ComObject WScript.Shell).AppActivate('PC Boost') } catch { }
    exit
}
$AppVersion = '5.0.0'
$AppPath = $MyInvocation.MyCommand.Path
$AppDir = Split-Path -Parent $AppPath
if (-not $DataDir) { $DataDir = $AppDir }
New-Item -ItemType Directory -Path $DataDir -Force | Out-Null
$LogDir = Join-Path $DataDir 'Journaux'
$SettingsFile = Join-Path $DataDir 'parametres.json'
$IsAdmin = ([Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)

$sync = [hashtable]::Synchronized(@{
    Run = $true; Fast = $null; Slow = $null; Static = $null; Lhm = $null; Busy = $false; IsAdmin = $IsAdmin
    Log = New-Object 'System.Collections.Concurrent.ConcurrentQueue[string]'
})
. (Join-Path $AppDir 'PCBoost_moteur.ps1')
# Identite propre dans la barre des taches (logo PC Boost au lieu de PowerShell)
$AppId = 'JulesLetay.PCBoost'
[PcbShell]::SetProcessAppId($AppId)

# Lecture des capteurs lancee tout de suite, pendant la construction de la fenetre
Start-Collector $FastCollector
Start-Collector $SlowCollector
# LibreHardwareMonitor : dossier Capteurs a cote de l'exe, dans les donnees, ou a cote du script
$sync.LhmDir = @($ExeDir, $DataDir, $AppDir) | Where-Object { $_ } | ForEach-Object { Join-Path $_ 'Capteurs' } |
    Where-Object { Test-Path (Join-Path $_ 'LibreHardwareMonitorLib.dll') } | Select-Object -First 1
$script:lhmAvailable = [bool]$sync.LhmDir -and [Environment]::Is64BitProcess
$sync.DataDir = $DataDir
# Cartes graphiques lisibles en mode standard ; processeur et carte mere en mode administrateur
if ($script:lhmAvailable) { Start-Collector $LhmCollector }

# ---------------------------------------------------------------- Parametres
$Settings = @{ Theme = 'Sombre'; AlertTemp = 85; AlertRam = 90; Topmost = $false; Monitor = @('cpu.load', 'cpu.temp', 'gpu.temp', 'ram.pct', 'cpu.freq', 'bat.pow') }
if (Test-Path $SettingsFile) {
    $j = Get-Content $SettingsFile -Raw | ConvertFrom-Json
    foreach ($p in $j.PSObject.Properties) { $Settings[$p.Name] = $p.Value }
    $Settings.Monitor = @($Settings.Monitor)
}
function Save-Settings { $Settings | ConvertTo-Json | Set-Content $SettingsFile -Encoding UTF8 }

# ---------------------------------------------------------------- Interface
[xml]$xaml = [IO.File]::ReadAllText((Join-Path $AppDir 'PCBoost.xaml'), [Text.Encoding]::UTF8)
$win = [Windows.Markup.XamlReader]::Load((New-Object System.Xml.XmlNodeReader $xaml))
$ui = @{}
foreach ($n in $xaml.SelectNodes("//*[@Name]")) { $o = $win.FindName($n.Name); if ($o) { $ui[$n.Name] = $o } }
. (Join-Path $AppDir 'PCBoost_graphes.ps1')

# ---------------------------------------------------------------- Themes
$Themes = @{
    Dark  = @{ Bg = '#0B0D11'; Panel = '#12161C'; Panel2 = '#181D25'; Line = '#232A34'; Fg = '#E7EAEE'; Muted = '#8792A2'; Accent = '#FF7A1A'; AccentFg = '#0B0D11'; AccentSoft = '#26FF7A1A'
               S1 = '#3BA9FF'; S2 = '#FF7A1A'; S3 = '#2DD4BF'; S4 = '#B07CFF'; Danger = '#FF4D4F'; Warning = '#FFB020'; Success = '#3DDC84' }
    Light = @{ Bg = '#F2F3F5'; Panel = '#FFFFFF'; Panel2 = '#F5F6F8'; Line = '#DDE1E6'; Fg = '#12151A'; Muted = '#5B6573'; Accent = '#E2620B'; AccentFg = '#FFFFFF'; AccentSoft = '#1FE2620B'
               S1 = '#1F7AE0'; S2 = '#E2620B'; S3 = '#0F9F8F'; S4 = '#7C4DDB'; Danger = '#D92D2F'; Warning = '#C27803'; Success = '#1E9E57' }
}
$script:themeName = ''
function Apply-Theme {
    $name = switch ($Settings.Theme) {
        'Clair' { 'Light' }
        'Comme Windows' { if ((Get-ItemProperty 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Themes\Personalize').AppsUseLightTheme -eq 0) { 'Dark' } else { 'Light' } }
        default { 'Dark' }
    }
    if ($name -eq $script:themeName) { return }
    $script:themeName = $name
    foreach ($k in $Themes[$name].Keys) {
        $b = New-Object System.Windows.Media.SolidColorBrush ([System.Windows.Media.ColorConverter]::ConvertFromString($Themes[$name][$k]))
        $b.Freeze(); $win.Resources[$k] = $b.psobject.BaseObject
    }
    $script:redrawAll = $true; $script:forceSlow = $true
    Set-TitleBar
}
function Brush($key) { $win.Resources[$key] }
function ConvertTo-ColorRef($hex) { $v = [Convert]::ToInt32($hex.TrimStart('#'), 16); (($v -band 0xFF) -shl 16) -bor ($v -band 0xFF00) -bor (($v -shr 16) -band 0xFF) }
function Set-TitleBar {
    $h = (New-Object System.Windows.Interop.WindowInteropHelper $win).Handle
    if ($h -eq [IntPtr]::Zero) { return }
    $t = $Themes[$script:themeName]
    [PcbShell]::SetCaption($h, ($script:themeName -eq 'Dark'), (ConvertTo-ColorRef $t.Panel), (ConvertTo-ColorRef $t.Fg), (ConvertTo-ColorRef $t.Line))
}
Apply-Theme
function Level-Key($v, $warn, $crit, $normal) { if ($null -eq $v) { return $normal }; if ($v -ge $crit) { 'Danger' } elseif ($v -ge $warn) { 'Warning' } else { $normal } }

# ---------------------------------------------------------------- Journal et formats
function Log-UI($m) { $ui.LogBox.AppendText("[$(Get-Date -Format HH:mm:ss)] $m`r`n"); $ui.LogBox.ScrollToEnd() }
function Fmt-Dur([double]$h) { if ($h -le 0 -or $h -gt 99) { return '--' }; $m = [int]($h * 60); "{0} h {1:D2} min" -f [math]::Floor($m / 60), ($m % 60) }
function Select-Seg($panel, $btn) { foreach ($b in $panel.Children) { $b.Tag = $(if ($b -eq $btn) { 'sel' } else { $null }) } }
function Get-SegValue($panel) { $s = $panel.Children | Where-Object { $_.Tag -eq 'sel' } | Select-Object -First 1; [int]($s.Content -replace '[^\d]', '') }
function Set-SegByValue($panel, $value) { foreach ($b in $panel.Children) { $b.Tag = $(if ("$($b.Content)" -replace '[^\d]', '' -eq "$value" -or "$($b.Content)" -eq "$value") { 'sel' } else { $null }) } }

# ---------------------------------------------------------------- Navigation
$Pages = [ordered]@{ NavDash = 'PageDash'; NavMon = 'PageMon'; NavSensors = 'PageSensors'; NavTests = 'PageTests'; NavOptim = 'PageOptim'; NavProc = 'PageProc'; NavSys = 'PageSys'; NavSettings = 'PageSettings'; NavGame = 'PageGame'; NavStartup = 'PageStartup'; NavDisk = 'PageDisk' }
foreach ($nav in $Pages.Keys) {
    $ui[$nav].Add_Click({
            param($sender)
            foreach ($k in $Pages.Keys) {
                $isSel = ($ui[$k] -eq $sender)
                $ui[$k].Tag = $(if ($isSel) { 'sel' } else { $null })
                $ui[$Pages[$k]].Visibility = $(if ($isSel) { 'Visible' } else { 'Collapsed' })
            }
            $script:redrawAll = $true; $script:forceSlow = $true
            if ($sender -eq $ui.NavStartup) { Refresh-Startup } elseif ($sender -eq $ui.NavGame) { Refresh-GameList } elseif ($sender -eq $ui.NavSettings) { Refresh-FpsUi }
        })
}

# ---------------------------------------------------------------- Graphiques et jauges du tableau de bord
$CLoad = New-Chart $ui.ChartLoad @(@{ Key = 'cpu'; Name = 'Processeur'; Brush = 'S1'; Unit = ' %' }, @{ Key = 'gpu'; Name = 'Graphique'; Brush = 'S3'; Unit = ' %' }, @{ Key = 'ram'; Name = 'Mémoire'; Brush = 'S4'; Unit = ' %' }) 0 100 $false
Add-Legend $ui.LegLoad $CLoad
$CTemp = New-Chart $ui.ChartTemp @(@{ Key = 'cpu'; Name = 'Processeur'; Brush = 'S2'; Unit = ' °C'; Dec = 1 }, @{ Key = 'gpu'; Name = 'Carte graphique'; Brush = 'S1'; Unit = ' °C'; Dec = 1 }) 30 100 $false
Add-Legend $ui.LegTemp $CTemp
$CPow = New-Chart $ui.ChartPow @(@{ Key = 'p'; Name = 'W'; Brush = 'Accent'; Unit = ' W' }) 0 15 $true
$CTCpu = New-Chart $ui.GTCpu @(@{ Key = 'v'; Name = ''; Brush = 'S1'; Unit = '' }) 0 100 $false
$CTFreq = New-Chart $ui.GTFreq @(@{ Key = 'v'; Name = ''; Brush = 'S3'; Unit = '' }) 0 2500 $true
$CTTemp = New-Chart $ui.GTTemp @(@{ Key = 'v'; Name = ''; Brush = 'S2'; Unit = '' }) 30 100 $false
$CFanPow = New-Chart $ui.ChartFanPow @(@{ Key = 'p'; Name = 'W'; Brush = 'Accent'; Unit = ' W' }) 0 50 $true
$Charts = @($CLoad, $CTemp, $CPow, $CTCpu, $CTFreq, $CTTemp, $CFanPow)

# Carte « Ventilateurs et consommation » (PC fixe, sans batterie)
function Update-FanCard($lhm, $lhmOk, $cpuP, $gpus, $sysPow) {
    $rows = @()
    if ($null -ne $cpuP) { $rows += [pscustomobject]@{ Name = 'Processeur'; Value = ("{0:N1} W" -f $cpuP) } }
    foreach ($g in $gpus) { if ($null -ne $g.Power) { $rows += [pscustomobject]@{ Name = $g.Name; Value = ("{0:N1} W" -f $g.Power) } } }
    foreach ($g in $gpus) { if ($null -ne $g.Fan) { $rows += [pscustomobject]@{ Name = "Ventilateur $($g.Name)"; Value = ("{0:N0} tr/min" -f $g.Fan) } } }
    if ($lhmOk) { foreach ($fan in $lhm.Fans) { $rows += [pscustomobject]@{ Name = $fan.Name; Value = ("{0:N0} tr/min" -f $fan.Rpm) } } }
    $ui.FanList.ItemsSource = $rows
    $ui.FanNote.Text = if (-not $script:lhmAvailable) { 'Installer le module de capteurs (page Paramètres) pour voir les ventilateurs et la consommation.' }
    elseif (-not $IsAdmin) { 'Passer en administrateur pour voir les ventilateurs de la carte mère et la puissance du processeur.' }
    elseif (-not $rows.Count) { 'Aucun ventilateur ni capteur de puissance détecté sur ce PC.' }
    elseif ($null -ne $sysPow) { "Total mesuré : {0:N0} W" -f $sysPow } else { '' }
}
$GCpu = New-Gauge $ui.GaugeCpu; $GTemp = New-Gauge $ui.GaugeTemp; $GRam = New-Gauge $ui.GaugeRam; $GGpu = New-Gauge $ui.GaugeGpu; $GGpuT = New-Gauge $ui.GaugeGpuTemp

# ---------------------------------------------------------------- Capteurs (min / max / moyenne / historique)
$Sensors = [ordered]@{}
$GroupOrder = 'Processeur', 'Mémoire', 'Carte graphique', 'Ventilateurs', 'Carte mère', 'Batterie', 'Stockage', 'Réseau'
function Set-Sensor($key, $group, $name, $unit, $val, [int]$dec) {
    if ($null -eq $val) { return }
    $s = $Sensors[$key]
    if (-not $s) {
        $s = @{ Key = $key; Group = $group; Name = $name; Unit = $unit; Dec = $dec; Min = [double]::MaxValue; Max = [double]::MinValue; Sum = 0.0; N = 0; Cur = $null; History = New-Object 'System.Collections.Generic.List[double]' }
        $Sensors[$key] = $s; $script:sensorsChanged = $true
    }
    $v = [double]$val; $s.Cur = $v; $s.Name = $name
    if ($v -lt $s.Min) { $s.Min = $v }; if ($v -gt $s.Max) { $s.Max = $v }
    $s.Sum += $v; $s.N++
    $s.History.Add($v); if ($s.History.Count -gt $ChartCap) { $s.History.RemoveAt(0) }
}
function Fmt-Val($v, $s) { if ($null -eq $v) { return '' }; ("{0:N$($s.Dec)} {1}" -f $v, $s.Unit).Trim() }
function Refresh-SensorTable {
    $rows = New-Object 'System.Collections.Generic.List[object]'
    foreach ($g in $GroupOrder) {
        $items = @($Sensors.Values | Where-Object { $_.Group -eq $g })
        if (-not $items.Count) { continue }
        $rows.Add([pscustomobject]@{ Name = $g.ToUpper(); Weight = 'Bold'; NameColor = (Brush 'Accent'); Pad = '0,14,0,4'; Cur = ''; Min = ''; Max = ''; Avg = '' })
        foreach ($s in $items) {
            $rows.Add([pscustomobject]@{
                    Name = "   $($s.Name)"; Weight = 'Normal'; NameColor = (Brush 'Fg'); Pad = '0,3,0,3'
                    Cur = (Fmt-Val $s.Cur $s); Min = (Fmt-Val $s.Min $s); Max = (Fmt-Val $s.Max $s); Avg = (Fmt-Val ($s.Sum / [math]::Max(1, $s.N)) $s)
                })
        }
    }
    $ui.SensorList.ItemsSource = $rows
}
$ui.BtnReset.Add_Click({ foreach ($s in $Sensors.Values) { $s.Min = [double]::MaxValue; $s.Max = [double]::MinValue; $s.Sum = 0.0; $s.N = 0 }; Log-UI 'Minimums, maximums et moyennes réinitialisés' })

# Enregistrement CSV (separateur ; pour Excel en francais)
$script:logFile = $null
$ui.BtnLog.Add_Click({
        if ($script:logFile) {
            Log-UI "Enregistrement arrêté : $script:logFile"
            $script:logFile = $null; $ui.BtnLog.Content = 'Enregistrer dans un fichier CSV'; $ui.BtnLog.Tag = $null; $ui.StLog.Text = ''
        } else {
            New-Item -ItemType Directory -Path $LogDir -Force | Out-Null
            $script:logFile = Join-Path $LogDir ("capteurs_{0:yyyy-MM-dd_HH-mm-ss}.csv" -f (Get-Date))
            $script:logKeys = @($Sensors.Keys)
            $hdr = @('Heure') + ($script:logKeys | ForEach-Object { "$($Sensors[$_].Group) - $($Sensors[$_].Name) ($($Sensors[$_].Unit))" })
            [IO.File]::WriteAllText($script:logFile, ($hdr -join ';') + "`r`n", (New-Object Text.UTF8Encoding $true))
            $ui.BtnLog.Content = "Arrêter l'enregistrement"; $ui.BtnLog.Tag = 'sel'; $ui.StLog.Text = 'ENREGISTREMENT CSV EN COURS'
            Log-UI "Enregistrement des capteurs dans $script:logFile"
        }
    })
$ui.BtnOpenLogs.Add_Click({ New-Item -ItemType Directory -Path $LogDir -Force | Out-Null; Start-Process explorer.exe $LogDir })
function Write-LogLine {
    if (-not $script:logFile) { return }
    $vals = @((Get-Date -Format 'HH:mm:ss')) + ($script:logKeys | ForEach-Object { $s = $Sensors[$_]; if ($s -and $null -ne $s.Cur) { "{0:N$($s.Dec)}" -f $s.Cur } else { '' } })
    [IO.File]::AppendAllText($script:logFile, ($vals -join ';') + "`r`n", [Text.Encoding]::UTF8)
}

# ---------------------------------------------------------------- Moniteur (capteurs au choix, un graphique chacun)
$MonCards = @{}
$script:sensorsChanged = $false
function New-MonCard($key) {
    $s = $Sensors[$key]; if (-not $s) { return }
    $idx = $MonCards.Count % 4; $brush = @('S1', 'S2', 'S3', 'S4')[$idx]
    $card = New-Object System.Windows.Controls.Border; $card.Style = $win.FindResource('Card'); $card.Width = 300
    $sp = New-Object System.Windows.Controls.StackPanel
    $hd = New-Object System.Windows.Controls.Grid
    $lbl = New-Object System.Windows.Controls.TextBlock; $lbl.Style = $win.FindResource('Label'); $lbl.Text = "$($s.Group.ToUpper()) · $($s.Name)"; $lbl.TextTrimming = 'CharacterEllipsis'; $lbl.Margin = '0,0,90,0'
    $val = New-Object System.Windows.Controls.TextBlock; $val.Style = $win.FindResource('Mono'); $val.FontSize = 16; $val.FontWeight = 'SemiBold'; $val.HorizontalAlignment = 'Right'
    $val.SetResourceReference([System.Windows.Controls.TextBlock]::ForegroundProperty, $brush)
    [void]$hd.Children.Add($lbl); [void]$hd.Children.Add($val)
    $cv = New-Object System.Windows.Controls.Canvas; $cv.Height = 80; $cv.ClipToBounds = $true; $cv.Margin = '0,10,0,6'
    $mm = New-Object System.Windows.Controls.TextBlock; $mm.Style = $win.FindResource('Mono'); $mm.FontSize = 11
    $mm.SetResourceReference([System.Windows.Controls.TextBlock]::ForegroundProperty, 'Muted')
    [void]$sp.Children.Add($hd); [void]$sp.Children.Add($cv); [void]$sp.Children.Add($mm); $card.Child = $sp
    $isPct = ($s.Unit -eq '%')
    $chart = New-Chart $cv @(@{ Key = 'v'; Name = ''; Brush = $brush; Unit = '' }) 0 $(if ($isPct) { 100 } else { 1 }) (-not $isPct)
    $chart.Series[0].Data = $s.History
    [void]$ui.MonCards.Children.Add($card)
    $MonCards[$key] = @{ Card = $card; Chart = $chart; Val = $val; MinMax = $mm }
}
function Remove-MonCard($key) { $c = $MonCards[$key]; if ($c) { $ui.MonCards.Children.Remove($c.Card); $MonCards.Remove($key) } }
function Build-MonPicker {
    $ui.MonPicker.Children.Clear()
    foreach ($g in $GroupOrder) {
        $items = @($Sensors.Values | Where-Object { $_.Group -eq $g })
        if (-not $items.Count) { continue }
        $h = New-Object System.Windows.Controls.TextBlock; $h.Style = $win.FindResource('Label'); $h.Text = $g.ToUpper(); $h.Margin = '0,10,0,2'
        $h.SetResourceReference([System.Windows.Controls.TextBlock]::ForegroundProperty, 'Accent')
        [void]$ui.MonPicker.Children.Add($h)
        foreach ($s in $items) {
            $cb = New-Object System.Windows.Controls.CheckBox; $cb.Content = $s.Name; $cb.Tag = $s.Key; $cb.Margin = '0,3,0,3'
            $cb.IsChecked = ($Settings.Monitor -contains $s.Key)
            $cb.Add_Click({
                    param($sender)
                    $k = $sender.Tag
                    if ($sender.IsChecked) { if ($Settings.Monitor -notcontains $k) { $Settings.Monitor = @($Settings.Monitor) + $k }; if (-not $MonCards[$k]) { New-MonCard $k } }
                    else { $Settings.Monitor = @($Settings.Monitor | Where-Object { $_ -ne $k }); Remove-MonCard $k }
                    Save-Settings; $script:redrawAll = $true
                })
            [void]$ui.MonPicker.Children.Add($cb)
            if ($cb.IsChecked -and -not $MonCards[$s.Key]) { New-MonCard $s.Key }
        }
    }
}
function Update-MonCards {
    foreach ($k in @($MonCards.Keys)) {
        $c = $MonCards[$k]; $s = $Sensors[$k]; if (-not $s) { continue }
        $c.Val.Text = Fmt-Val $s.Cur $s
        $c.MinMax.Text = "min $(Fmt-Val $s.Min $s)   max $(Fmt-Val $s.Max $s)   moy $(Fmt-Val ($s.Sum / [math]::Max(1, $s.N)) $s)"
        Draw-Chart $c.Chart
    }
}

# ---------------------------------------------------------------- Pages (tests, optimisation, programmes, systeme, parametres)
. (Join-Path $AppDir 'PCBoost_pages.ps1')
. (Join-Path $AppDir 'PCBoost_jeu.ps1')
. (Join-Path $AppDir 'PCBoost_outils.ps1')

# ---------------------------------------------------------------- Mise a jour de l'affichage
$script:lastFast = -1; $script:lastSlow = -1; $script:staticDone = $false; $script:reloadPlans = $false
$script:redrawAll = $true; $script:forceSlow = $false; $script:tick = 0; $script:alertShown = $false
function Update-UI {
    $s = $sync.Static
    if ($s -and -not $script:staticDone) { $ui.Model.Text = $s.Model; $script:staticDone = $true }
    $f = $sync.Fast; $sl = $sync.Slow
    if (-not $f) { return }
    $newFast = $f.Seq -ne $script:lastFast
    $newSlow = $sl -and (($sl.Seq -ne $script:lastSlow) -or $script:forceSlow)

    $lhm = $sync.Lhm; $lhmOk = ($lhm -and $lhm.State -eq 'ok')
    $cpuT = $null; if ($lhmOk) { $cpuT = $lhm.CpuTemp }; if ($null -eq $cpuT -and $sl) { $cpuT = $sl.CpuTemp }
    $cpuP = if ($lhmOk) { $lhm.CpuPower } else { $null }
    $lhmGpus = if ($lhmOk) { @($lhm.Gpus) } else { @() }
    # Temperature graphique : pilote AMD, sinon LibreHardwareMonitor (NVIDIA, Intel, AMD), la plus chaude
    $gpuT = $f.GpuTemp
    foreach ($g in $lhmGpus) { if ($null -ne $g.Temp -and ($null -eq $gpuT -or $g.Temp -gt $gpuT)) { $gpuT = $g.Temp } }
    if ($null -eq $gpuT -and $sl) { $gpuT = $sl.LhmGpuTemp }
    # Puissance mesuree : processeur + cartes graphiques (PC fixe), sinon decharge de la batterie
    $sysPow = $null
    if ($null -ne $cpuP) { $sysPow = $cpuP }
    foreach ($g in $lhmGpus) { if ($null -ne $g.Power) { $sysPow = [double]$sysPow + $g.Power } }
    if ($null -ne $cpuT) { $refT = $cpuT; $refLabel = 'processeur' } else { $refT = $gpuT; $refLabel = 'puce graphique' }
    $script:refT = $refT; $script:refLabel = $refLabel; $script:cpuT = $cpuT; $script:gpuT = $gpuT

    if ($newFast) {
        $script:lastFast = $f.Seq
        $ramUsed = $f.RamTotal - $f.RamFree; $ramPct = $ramUsed / $f.RamTotal * 100
        $pow = $null; if ($f.HasBat -and -not $f.BatOnline -and $f.BatDis -gt 0) { $pow = $f.BatDis / 1000 }

        # Barre du haut
        $ui.ChipCpu.Text = "{0,3:N0} %" -f $f.CpuPct
        $ui.ChipCpuT.Text = $(if ($null -ne $cpuT) { "{0:N1} °C" -f $cpuT } else { 'N/D' })
        $ui.ChipGpu.Text = "{0,3:N0} %" -f $f.GpuPct
        $ui.ChipGpuT.Text = $(if ($null -ne $gpuT) { "{0:N1} °C" -f $gpuT } else { 'N/D' })
        $ui.ChipRam.Text = "{0:N0} %" -f $ramPct
        $ui.ChipPow.Text = $(if ($null -ne $pow) { "{0:N1} W" -f $pow } elseif ($null -ne $sysPow) { "{0:N1} W" -f $sysPow } elseif ($f.HasBat) { 'secteur' } else { 'N/D' })
        $ui.ChipCpuT.SetResourceReference([System.Windows.Controls.TextBlock]::ForegroundProperty, (Level-Key $cpuT 80 90 'Fg'))
        $ui.ChipGpuT.SetResourceReference([System.Windows.Controls.TextBlock]::ForegroundProperty, (Level-Key $gpuT 80 90 'Fg'))

        # Jauges
        Set-Gauge $GCpu $f.CpuPct 100 ("{0:N0}" -f $f.CpuPct) '%' (Level-Key $f.CpuPct 85 95 'S1')
        $ui.GaugeCpuSub.Text = "{0:N0} MHz · {1} threads" -f $f.CpuMHz, [Environment]::ProcessorCount
        # Temperature du processeur (1 decimale)
        if ($null -ne $cpuT) {
            Set-Gauge $GTemp $cpuT 105 ("{0:N1}" -f $cpuT) '°C' (Level-Key $cpuT 80 90 'S2')
            $mx = $Sensors['cpu.temp']; $ui.GaugeTempSub.Text = $(if ($mx -and $mx.N) { "max {0:N1} °C" -f $mx.Max } else { '' })
        } else {
            Set-Gauge $GTemp $null 105 'N/D' '' 'S2'
            $ui.GaugeTempSub.Text = $(if (-not $IsAdmin) { 'Passer en administrateur pour l''afficher' } elseif ($script:lhmAvailable -and (-not $lhm -or $lhm.State -eq 'loading')) { 'Démarrage des capteurs…' } else { 'Capteur indisponible' })
        }
        # Carte graphique : charge et temperature (1 decimale), point chaud et puissance si disponibles
        Set-Gauge $GGpu $f.GpuPct 100 ("{0:N0}" -f $f.GpuPct) '%' (Level-Key $f.GpuPct 95 99 'S3')
        $gp = @($lhmGpus | Where-Object { $null -ne $_.Power } | ForEach-Object Power)
        $ui.GaugeGpuSub.Text = $(if ($gp.Count) { "{0:N1} W · vidéo {1:N0} %" -f ($gp | Measure-Object -Sum).Sum, $f.GpuVideo } else { "Décodage vidéo {0:N0} %" -f $f.GpuVideo })
        if ($null -ne $gpuT) {
            Set-Gauge $GGpuT $gpuT 105 ("{0:N1}" -f $gpuT) '°C' (Level-Key $gpuT 80 90 'S2')
            $hot = @($lhmGpus | Where-Object { $null -ne $_.Hot } | ForEach-Object Hot)
            $mx = $Sensors['gpu.temp']
            $ui.GaugeGpuTempSub.Text = $(if ($hot.Count) { "point chaud {0:N1} °C" -f ($hot | Measure-Object -Maximum).Maximum } elseif ($mx -and $mx.N) { "max {0:N1} °C" -f $mx.Max } else { '' })
        } else {
            Set-Gauge $GGpuT $null 105 'N/D' '' 'S2'
            $ui.GaugeGpuTempSub.Text = $(if (-not $script:lhmAvailable) { 'Module de capteurs requis (Paramètres)' } else { 'Capteur indisponible' })
        }
        # Noms des composants en tete des cartes
        if ($s) { $ui.CpuTitle.Text = $s.CpuName }
        $ui.GpuTitle.Text = $(if ($lhmGpus.Count) { ($lhmGpus | ForEach-Object Name) -join ' + ' } elseif ($s) { $s.GpuName } else { '' })
        Set-Gauge $GRam $ramPct 100 ("{0:N0}" -f $ramPct) '%' (Level-Key $ramPct 80 90 'S4')
        $ui.GaugeRamSub.Text = "{0:N1} / {1:N1} Go" -f $ramUsed, $f.RamTotal

        # Batterie
        if ($f.HasBat) {
            $ui.BatBig.Text = "{0:N0} %" -f $f.BatPct; $ui.BatBar.Value = $f.BatPct
            $ui.BatBar.SetResourceReference([System.Windows.Controls.ProgressBar]::ForegroundProperty, $(if ($f.BatPct -le 15) { 'Danger' } elseif ($f.BatPct -le 30) { 'Warning' } else { 'Success' }))
            if ($f.BatCharging -and $f.BatChg -gt 0) { $ui.BatState.Text = 'en charge'; $ui.BatLine1.Text = "Puissance de charge : {0:N1} W" -f ($f.BatChg / 1000); $ui.BatLine2.Text = "Charge complète dans : " + (Fmt-Dur ((($sl.BatFull) - $f.BatRem) / $f.BatChg)) }
            elseif ($f.BatOnline) { $ui.BatState.Text = 'sur secteur'; $ui.BatLine1.Text = 'Alimenté par le chargeur'; $ui.BatLine2.Text = '' }
            else { $ui.BatState.Text = 'sur batterie'; $ui.BatLine1.Text = "Consommation du PC : {0:N1} W" -f $pow; $ui.BatLine2.Text = "Autonomie estimée : " + (Fmt-Dur ($f.BatRem / [math]::Max(1, $f.BatDis))) }
        } else { $ui.BatBig.Text = '--'; $ui.BatState.Text = 'aucune batterie' }
        # PC fixe : la carte Batterie est remplacee par Ventilateurs et consommation
        $ui.CardBat.Visibility = $(if ($f.HasBat) { 'Visible' } else { 'Collapsed' })
        $ui.CardFans.Visibility = $(if ($f.HasBat) { 'Collapsed' } else { 'Visible' })
        if (-not $f.HasBat) { Update-FanCard $lhm $lhmOk $cpuP $lhmGpus $sysPow }

        # Graphiques
        Push-Chart $CLoad 'cpu' $f.CpuPct; Push-Chart $CLoad 'gpu' $f.GpuPct; Push-Chart $CLoad 'ram' $ramPct
        Push-Chart $CTemp 'cpu' $cpuT; Push-Chart $CTemp 'gpu' $gpuT
        if ($null -ne $pow) { Push-Chart $CPow 'p' $pow } elseif ($null -ne $sysPow) { Push-Chart $CPow 'p' $sysPow; Push-Chart $CFanPow 'p' $sysPow }

        # Capteurs
        Set-Sensor 'cpu.load' 'Processeur' 'Utilisation' '%' $f.CpuPct 0
        Set-Sensor 'cpu.freq' 'Processeur' 'Fréquence effective' 'MHz' $f.CpuMHz 0
        Set-Sensor 'cpu.temp' 'Processeur' 'Température' '°C' $cpuT 1
        Set-Sensor 'cpu.power' 'Processeur' 'Puissance' 'W' $cpuP 1
        if ($lhmOk) { Set-Sensor 'cpu.coremax' 'Processeur' 'Fréquence du cœur le plus rapide' 'MHz' $lhm.CoreMax 0 }
        # Cartes graphiques, ventilateurs et carte mere (LibreHardwareMonitor)
        $gi = 0
        foreach ($g in $lhmGpus) {
            $n = $g.Name; $gi++
            Set-Sensor "lgpu.$gi.temp" 'Carte graphique' "$n · température" '°C' $g.Temp 1
            Set-Sensor "lgpu.$gi.hot" 'Carte graphique' "$n · point chaud" '°C' $g.Hot 1
            Set-Sensor "lgpu.$gi.load" 'Carte graphique' "$n · charge" '%' $g.Load 0
            Set-Sensor "lgpu.$gi.pow" 'Carte graphique' "$n · puissance" 'W' $g.Power 1
            Set-Sensor "lgpu.$gi.fan" 'Ventilateurs' "$n" 'tr/min' $g.Fan 0
        }
        if ($lhmOk) {
            foreach ($fan in $lhm.Fans) { Set-Sensor "fan.$($fan.Name)" 'Ventilateurs' $fan.Name 'tr/min' $fan.Rpm 0 }
            foreach ($bt in $lhm.Board) { Set-Sensor "board.$($bt.Name)" 'Carte mère' $bt.Name '°C' $bt.Temp 1 }
        }
        if (-not $f.HasBat) { Set-Sensor 'sys.pow' 'Processeur' 'Puissance processeur + cartes graphiques' 'W' $sysPow 1 }
        Set-Sensor 'ram.used' 'Mémoire' 'Utilisée' 'Go' $ramUsed 2
        Set-Sensor 'ram.pct' 'Mémoire' 'Utilisation' '%' $ramPct 0
        Set-Sensor 'ram.free' 'Mémoire' 'Disponible' 'Go' $f.RamFree 2
        Set-Sensor 'gpu.load' 'Carte graphique' 'Utilisation 3D' '%' $f.GpuPct 0
        Set-Sensor 'gpu.video' 'Carte graphique' 'Décodage vidéo' '%' $f.GpuVideo 0
        Set-Sensor 'gpu.temp' 'Carte graphique' 'Température' '°C' $gpuT 1
        if ($f.HasBat) {
            Set-Sensor 'bat.pct' 'Batterie' 'Charge' '%' $f.BatPct 0
            Set-Sensor 'bat.pow' 'Batterie' 'Consommation du PC' 'W' $pow 1
            if ($f.BatCharging -and $f.BatChg -gt 0) { Set-Sensor 'bat.chg' 'Batterie' 'Puissance de charge' 'W' ($f.BatChg / 1000) 1 }
            Set-Sensor 'bat.volt' 'Batterie' 'Tension' 'V' $f.BatVolt 2
            Set-Sensor 'bat.rem' 'Batterie' 'Énergie restante' 'Wh' ($f.BatRem / 1000) 1
        }
        Update-Tests $f
        Update-Game $f $cpuT $gpuT $ramPct
        Test-NotifAlerts $cpuT $gpuT $ramPct
        if ($f.Seq % 2 -eq 0) { Update-Tray $cpuT $gpuT $ramPct }
        Write-LogLine

        # Alertes
        $alerts = @()
        if ($null -ne $cpuT -and $cpuT -ge $Settings.AlertTemp) { $alerts += ("PROCESSEUR TRÈS CHAUD : {0:N1} °C" -f $cpuT) }
        if ($null -ne $gpuT -and $gpuT -ge $Settings.AlertTemp) { $alerts += ("CARTE GRAPHIQUE TRÈS CHAUDE : {0:N1} °C" -f $gpuT) }
        if ($ramPct -ge $Settings.AlertRam) { $alerts += ("MÉMOIRE PRESQUE PLEINE : {0:N0} %" -f $ramPct) }
        $ui.StAlert.Text = $alerts -join '   '
        $ui.StAlert.SetResourceReference([System.Windows.Controls.TextBlock]::ForegroundProperty, 'Danger')
        if ($alerts.Count -and -not $script:alertShown) { Log-UI ("Alerte : " + ($alerts -join ' / ')); $script:alertShown = $true } elseif (-not $alerts.Count) { $script:alertShown = $false }
    }

    if ($newSlow) {
        $script:lastSlow = $sl.Seq; $script:forceSlow = $false
        Set-Sensor 'ram.cache' 'Mémoire' 'Cache (compté comme disponible)' 'Go' $sl.RamCache 2
        Set-Sensor 'ram.comp' 'Mémoire' 'Compressée' 'Mo' $sl.RamCompressed 0
        Set-Sensor 'ram.commit' 'Mémoire' 'Mémoire engagée' 'Go' $sl.Commit 2
        $diskRows = @()
        foreach ($dk in $sl.Disks) {
            $n = "$($dk.Letter) $($dk.Type)".Trim()
            Set-Sensor "disk.$($dk.Letter).act" 'Stockage' "$n · activité" '%' $dk.Act 0
            Set-Sensor "disk.$($dk.Letter).r" 'Stockage' "$n · lecture" 'Mo/s' ($dk.Read / 1MB) 1
            Set-Sensor "disk.$($dk.Letter).w" 'Stockage' "$n · écriture" 'Mo/s' ($dk.Write / 1MB) 1
            Set-Sensor "disk.$($dk.Letter).t" 'Stockage' "$n · température" '°C' $dk.Temp 0
            $extra = ''; if ($null -ne $dk.Temp) { $extra = " · {0:N0} °C" -f $dk.Temp }
            $diskRows += [pscustomobject]@{
                Title = $n; Right = ("{0:N0} Go libres / {1:N0} Go" -f $dk.FreeGB, $dk.SizeGB); UsedPct = $dk.UsedPct
                Color = (Brush (Level-Key $dk.UsedPct 80 90 'S1'))
                Detail = ("{0} · activité {1:N0} %{2}" -f $dk.Model, $dk.Act, $extra)
            }
        }
        $ui.DiskList.ItemsSource = $diskRows
        Set-Sensor 'net.down' 'Réseau' 'Réception' 'Ko/s' ($sl.NetDown / 1KB) 0
        Set-Sensor 'net.up' 'Réseau' 'Envoi' 'Ko/s' ($sl.NetUp / 1KB) 0
        $ui.StUptime.Text = "ALLUMÉ DEPUIS {0} J {1} H {2:D2} MIN" -f $sl.Uptime.Days, $sl.Uptime.Hours, $sl.Uptime.Minutes
        Update-SlowPages $f $sl $s $lhm $refT
        Load-ScanDrives $sl.Disks
        if ($script:sensorsChanged) { $script:sensorsChanged = $false; Build-MonPicker }
    }

    if (($newFast -or $newSlow) -and $ui.PageSensors.Visibility -eq 'Visible') { Refresh-SensorTable }
    if ($newFast -or $newSlow -or $script:redrawAll) {
        foreach ($c in $Charts) { if ($c.Canvas.IsVisible) { Draw-Chart $c } }
        if ($ui.PageMon.Visibility -eq 'Visible') { Update-MonCards }
    }
    $script:redrawAll = $false
}

$timer = New-Object System.Windows.Threading.DispatcherTimer
$timer.Interval = [TimeSpan]::FromMilliseconds(250)
$timer.Add_Tick({
        try { Update-UI } catch { $script:lastError = $_ }
        try { Update-Scan; Update-UpdateUi; Update-UpdateDownload; if ($script:fpsCheck -and -not $sync.Busy) { $script:fpsCheck = $false; Refresh-FpsUi } } catch { $script:lastError = $_ }
        $line = $null
        while ($sync.Log.TryDequeue([ref]$line)) { Log-UI $line }
        $busy = $sync.Busy
        foreach ($b in 'BtnBoost', 'BtnTemp', 'BtnRam', 'BtnDns', 'BtnBin') { $ui[$b].IsEnabled = -not $busy }
        if (-not $busy -and $script:reloadPlans) { $script:reloadPlans = $false; Load-Plans }
        $script:tick++
        if ($script:tick % 4 -eq 0) { $ui.StClock.Text = (Get-Date -Format 'dddd d MMMM · HH:mm:ss').ToUpper() }
        if ($script:tick % 20 -eq 0) { Apply-Theme }
    })

# ---------------------------------------------------------------- Demarrage
$win.Topmost = [bool]$Settings.Topmost
$win.Title = "PC Boost $AppVersion"
foreach ($ico in (Join-Path $AppDir 'assets\logo.ico'), (Join-Path $AppDir 'logo.ico')) {
    if (Test-Path $ico) {
        # Chargement en memoire : le fichier n'est pas verrouille (mises a jour possibles pendant que l'app tourne)
        $fs = [IO.File]::OpenRead($ico)
        try { $win.Icon = [System.Windows.Media.Imaging.BitmapFrame]::Create($fs, 'None', 'OnLoad') } finally { $fs.Close() }
        break
    }
}
$win.Add_SourceInitialized({
        Set-TitleBar
        $hwnd = (New-Object System.Windows.Interop.WindowInteropHelper $win).Handle
        $exe = Join-Path $DataDir 'PCBoost.exe'
        if (Test-Path $exe) { [PcbShell]::SetWindowAppId($hwnd, $AppId, "`"$exe`"", "$exe,0", 'PC Boost') }
        else { [PcbShell]::SetWindowAppId($hwnd, $AppId, '', '', '') }
    })
$win.Add_Closed({
        if ($script:gm) { Stop-GameMode 'fermeture de PC Boost' }
        Stop-AllTests; $sync.Run = $false; $timer.Stop()
        try { if ($script:ov) { $script:ov.Close() } } catch { }
        try { $script:tray.Visible = $false; $script:tray.Dispose() } catch { }
        try { $script:mutex.ReleaseMutex() } catch { }
        if ($script:wpfApp) { $script:wpfApp.Shutdown() }
    })
$timer.Start()
Log-UI 'PC Boost prêt.'
# Boucle principale (les scripts de test remplacent la ligne suivante)
[void]$script:wpfApp.Run($win)
Stop-AllTests
$sync.Run = $false
