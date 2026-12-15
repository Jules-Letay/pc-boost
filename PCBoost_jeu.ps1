# PC Boost - jeu : icone pres de l'horloge, notifications, Mode Jeu, sessions de jeu, affichage en jeu, FPS
# Ce fichier est charge par PCBoost.ps1 (apres PCBoost_pages.ps1).

Add-Type -AssemblyName System.Windows.Forms, System.Drawing

# ================================================================ Reglages par defaut des nouvelles fonctions
foreach ($kv in @(@('Notif', $true), @('Tray', $true), @('Updates', $true), @('OverlayPos', 'Haut gauche'), @('TrayHintShown', $false))) {
    if ($null -eq $Settings[$kv[0]]) { $Settings[$kv[0]] = $kv[1] }
}
$FpsExe = Join-Path $DataDir 'Modules\PresentMon-2.6.0-x64.exe'

# ================================================================ Notifications Windows
$script:toastOk = $false
try {
    [void][Windows.UI.Notifications.ToastNotificationManager, Windows.UI.Notifications, ContentType = WindowsRuntime]
    [void][Windows.Data.Xml.Dom.XmlDocument, Windows.Data.Xml.Dom.XmlDocument, ContentType = WindowsRuntime]
    $script:toastOk = $true
} catch { }
# Identifiant sur le raccourci du menu Demarrer : Windows affiche alors les notifications au nom de PC Boost
$script:aumidReady = $false
if ((Test-Path $MenuLnk) -and [PcbShell]::SetShortcutAppId($MenuLnk, $AppId)) { $script:aumidReady = $true }

function Show-Notif([string]$title, [string]$text, [switch]$Force) {
    if (-not $Settings.Notif -and -not $Force) { return }
    $ok = $false
    if ($script:toastOk -and $script:aumidReady) {
        try {
            $e = [System.Security.SecurityElement]
            $xml = New-Object Windows.Data.Xml.Dom.XmlDocument
            $xml.LoadXml("<toast><visual><binding template='ToastGeneric'><text>$($e::Escape($title))</text><text>$($e::Escape($text))</text></binding></visual></toast>")
            [Windows.UI.Notifications.ToastNotificationManager]::CreateToastNotifier($AppId).Show((New-Object Windows.UI.Notifications.ToastNotification $xml))
            $ok = $true
        } catch { }
    }
    if (-not $ok -and $script:tray) { $script:tray.ShowBalloonTip(6000, $title, $text, [System.Windows.Forms.ToolTipIcon]::Info) }
}

# Alertes : une notification au plus toutes les 5 minutes par type
$script:lastNotif = @{}
function Test-NotifAlerts($cpuT, $gpuT, $ramPct) {
    $now = Get-Date
    $checks = @(
        @('cpu', ($null -ne $cpuT -and $cpuT -ge $Settings.AlertTemp), 'Processeur très chaud', ("Le processeur atteint {0:N1} °C (seuil {1} °C)." -f $cpuT, $Settings.AlertTemp)),
        @('gpu', ($null -ne $gpuT -and $gpuT -ge $Settings.AlertTemp), 'Carte graphique très chaude', ("La carte graphique atteint {0:N1} °C (seuil {1} °C)." -f $gpuT, $Settings.AlertTemp)),
        @('ram', ($ramPct -ge $Settings.AlertRam), 'Mémoire presque pleine', ("La mémoire est utilisée à {0:N0} %. Fermer des programmes peut aider." -f $ramPct))
    )
    foreach ($c in $checks) {
        if ($c[1]) {
            $last = $script:lastNotif[$c[0]]
            if (-not $last -or ($now - $last).TotalMinutes -ge 5) { $script:lastNotif[$c[0]] = $now; Show-Notif $c[2] $c[3] }
        }
    }
}

# ================================================================ Icone pres de l'horloge
$script:tray = New-Object System.Windows.Forms.NotifyIcon
$icoPath = @((Join-Path $AppDir 'assets\logo.ico'), (Join-Path $AppDir 'logo.ico')) | Where-Object { Test-Path $_ } | Select-Object -First 1
if ($icoPath) { $ms = New-Object IO.MemoryStream (, [IO.File]::ReadAllBytes($icoPath)); $script:tray.Icon = New-Object System.Drawing.Icon $ms, 16, 16 }
$script:tray.Text = 'PC Boost'
$menu = New-Object System.Windows.Forms.ContextMenuStrip
$miOpen = $menu.Items.Add('Ouvrir PC Boost')
$miGame = $menu.Items.Add('Activer le Mode Jeu')
$miOverlay = $menu.Items.Add('Afficher le panneau en jeu')
[void]$menu.Items.Add((New-Object System.Windows.Forms.ToolStripSeparator))
$miQuit = $menu.Items.Add('Quitter PC Boost')
$miOpen.Font = New-Object System.Drawing.Font $miOpen.Font, ([System.Drawing.FontStyle]::Bold)
$script:tray.ContextMenuStrip = $menu
function Show-Main { $win.Show(); if ($win.WindowState -eq 'Minimized') { $win.WindowState = 'Maximized' }; [void]$win.Activate(); $script:redrawAll = $true }
$miOpen.Add_Click({ Show-Main })
$script:tray.Add_DoubleClick({ Show-Main })
$miGame.Add_Click({ if ($script:gm) { Stop-GameMode 'arrêté depuis l''icône' } else { Start-GameMode } })
$miOverlay.Add_Click({ Switch-Overlay })
$miQuit.Add_Click({ $script:quitting = $true; $win.Close() })
$script:tray.Visible = [bool]$Settings.Tray

# Fermeture de la fenetre : PC Boost reste pres de l'horloge (sauf si l'option est desactivee)
$script:quitting = $false
$win.Add_Closing({
        param($sender, $e)
        if (-not $script:quitting -and $Settings.Tray) {
            $e.Cancel = $true; $win.Hide()
            if (-not $Settings.TrayHintShown) {
                $Settings.TrayHintShown = $true; Save-Settings
                Show-Notif 'PC Boost continue en arrière-plan' 'La surveillance continue près de l''horloge. Clic droit sur l''icône PC Boost pour quitter.' -Force
            }
        }
    })
function Update-Tray($cpuT, $gpuT, $ramPct) {
    $t = 'PC Boost'
    if ($null -ne $cpuT) { $t += (" · CPU {0:N1}°C" -f $cpuT) }
    if ($null -ne $gpuT) { $t += (" · GPU {0:N1}°C" -f $gpuT) }
    $t += (" · RAM {0:N0}%" -f $ramPct)
    if ($t.Length -gt 63) { $t = $t.Substring(0, 63) }
    $script:tray.Text = $t
    $miGame.Text = $(if ($script:gm) { 'Désactiver le Mode Jeu' } else { 'Activer le Mode Jeu' })
    $miOverlay.Text = $(if ($script:ov -and $script:ov.IsVisible) { 'Masquer le panneau en jeu' } else { 'Afficher le panneau en jeu' })
}

# ================================================================ Affichage en jeu (panneau par-dessus les jeux)
$script:ov = $null; $script:ovText = $null
function New-Overlay {
    $o = New-Object System.Windows.Window
    $o.WindowStyle = 'None'; $o.AllowsTransparency = $true; $o.Background = [System.Windows.Media.Brushes]::Transparent
    $o.Topmost = $true; $o.ShowInTaskbar = $false; $o.ShowActivated = $false; $o.ResizeMode = 'NoResize'
    $o.SizeToContent = 'WidthAndHeight'; $o.Focusable = $false; $o.Title = 'PC Boost - panneau en jeu'
    $b = New-Object System.Windows.Controls.Border
    $b.Background = New-Object System.Windows.Media.SolidColorBrush ([System.Windows.Media.ColorConverter]::ConvertFromString('#D90B0D11'))
    $b.BorderBrush = New-Object System.Windows.Media.SolidColorBrush ([System.Windows.Media.ColorConverter]::ConvertFromString('#40FF7A1A'))
    $b.BorderThickness = 1; $b.CornerRadius = 6; $b.Padding = '12,8'
    $tb = New-Object System.Windows.Controls.TextBlock
    $tb.FontFamily = New-Object System.Windows.Media.FontFamily 'Cascadia Mono, Consolas'; $tb.FontSize = 13; $tb.LineHeight = 19
    $b.Child = $tb; $o.Content = $b
    $o.Add_SourceInitialized({ param($s) $h = (New-Object System.Windows.Interop.WindowInteropHelper $s).Handle; [PcbWin]::ClickThrough($h) })
    $o.Add_SizeChanged({ param($s) Set-OverlayPosition $s })
    $script:ovText = $tb
    return $o
}
function Set-OverlayPosition($o) {
    $wa = [System.Windows.SystemParameters]::WorkArea
    $sw = [System.Windows.SystemParameters]::PrimaryScreenWidth; $sh = [System.Windows.SystemParameters]::PrimaryScreenHeight
    $m = 12
    switch ($Settings.OverlayPos) {
        'Haut droite' { $o.Left = $sw - $o.ActualWidth - $m; $o.Top = $m }
        'Bas gauche' { $o.Left = $m; $o.Top = $wa.Bottom - $o.ActualHeight - $m }
        'Bas droite' { $o.Left = $sw - $o.ActualWidth - $m; $o.Top = $wa.Bottom - $o.ActualHeight - $m }
        default { $o.Left = $m; $o.Top = $m }
    }
}
function Show-Overlay { if (-not $script:ov) { $script:ov = New-Overlay }; $script:ov.Show(); Set-OverlayPosition $script:ov; $ui.BtnOverlay.Content = 'Masquer le panneau en jeu' }
function Hide-Overlay { if ($script:ov) { $script:ov.Hide() }; $ui.BtnOverlay.Content = 'Afficher le panneau en jeu' }
function Switch-Overlay { if ($script:ov -and $script:ov.IsVisible) { Hide-Overlay } else { Show-Overlay } }
$ui.BtnOverlay.Add_Click({ Switch-Overlay })
$OvCol = @{ Label = '#8792A2'; Val = '#E7EAEE'; Warn = '#FFB020'; Danger = '#FF4D4F'; Accent = '#FF7A1A' }
function Add-OvRun($tb, $text, $col) {
    $r = New-Object System.Windows.Documents.Run $text
    $r.Foreground = New-Object System.Windows.Media.SolidColorBrush ([System.Windows.Media.ColorConverter]::ConvertFromString($col))
    $tb.Inlines.Add($r)
}
function Get-LevelCol($v, $warn, $crit) { if ($null -eq $v) { $OvCol.Val } elseif ($v -ge $crit) { $OvCol.Danger } elseif ($v -ge $warn) { $OvCol.Warn } else { $OvCol.Val } }
function Update-Overlay($f, $cpuT, $gpuT, $ramPct) {
    if (-not $script:ov -or -not $script:ov.IsVisible) { return }
    $tb = $script:ovText; $tb.Inlines.Clear()
    if ([PcbFps]::Running) {
        $fps = [PcbFps]::Fps
        Add-OvRun $tb 'FPS ' $OvCol.Label; Add-OvRun $tb ("{0,4:N0}" -f $fps) $OvCol.Accent
        $low = [PcbFps]::Low1; if ($low -gt 0) { Add-OvRun $tb ("   1 % bas {0:N0}" -f $low) $OvCol.Label }
        $tb.Inlines.Add((New-Object System.Windows.Documents.LineBreak))
    }
    Add-OvRun $tb 'CPU ' $OvCol.Label; Add-OvRun $tb ("{0,3:N0} %" -f $f.CpuPct) (Get-LevelCol $f.CpuPct 85 95)
    if ($null -ne $cpuT) { Add-OvRun $tb ("  {0,5:N1} °C" -f $cpuT) (Get-LevelCol $cpuT 80 90) }
    $tb.Inlines.Add((New-Object System.Windows.Documents.LineBreak))
    Add-OvRun $tb 'GPU ' $OvCol.Label; Add-OvRun $tb ("{0,3:N0} %" -f $f.GpuPct) $OvCol.Val
    if ($null -ne $gpuT) { Add-OvRun $tb ("  {0,5:N1} °C" -f $gpuT) (Get-LevelCol $gpuT 80 90) }
    $tb.Inlines.Add((New-Object System.Windows.Documents.LineBreak))
    Add-OvRun $tb 'RAM ' $OvCol.Label; Add-OvRun $tb ("{0,3:N0} %" -f $ramPct) (Get-LevelCol $ramPct 85 92)
    if ($script:tick % 8 -eq 0) { [PcbWin]::KeepOnTop((New-Object System.Windows.Interop.WindowInteropHelper $script:ov).Handle) }
}

# ================================================================ Liste des programmes (choix du jeu)
$NotGames = 'dwm', 'explorer', 'csrss', 'Idle', 'System', 'ShellExperienceHost', 'SearchHost', 'StartMenuExperienceHost', 'TextInputHost', 'LockApp', 'ApplicationFrameHost', 'SystemSettings', 'powershell', 'pwsh', 'WindowsTerminal', 'Taskmgr'
function Refresh-GameList {
    $by = if ($sync.Fast) { $sync.Fast.GpuByPid } else { @{} }
    $sel = $ui.GameList.SelectedItem
    $items = @([pscustomobject]@{ Label = 'Automatique : le programme qui utilise le plus la carte graphique'; Info = ''; Pid = 0; Name = '' })
    $procs = Get-Process | Where-Object { $_.MainWindowHandle -ne 0 -and $_.MainWindowTitle -and $_.Id -ne $PID -and $NotGames -notcontains $_.ProcessName }
    $items += @($procs | ForEach-Object {
            $g = [double]$by["$($_.Id)"]
            [pscustomobject]@{ Label = "$($_.MainWindowTitle)  ($($_.ProcessName))"; Info = ("GPU {0:N0} %" -f $g); Pid = $_.Id; Name = $_.ProcessName; G = $g }
        } | Sort-Object G -Descending)
    $ui.GameList.ItemsSource = $items
    $keep = if ($sel) { $items | Where-Object { $_.Pid -eq $sel.Pid } | Select-Object -First 1 }
    $ui.GameList.SelectedItem = $(if ($keep) { $keep } else { $items[0] })
}
$ui.BtnGameRefresh.Add_Click({ Refresh-GameList })

# ================================================================ Mode Jeu
$script:gm = $null
$SessFile = Join-Path $LogDir 'sessions-jeu.json'
$Sessions = New-Object 'System.Collections.Generic.List[object]'
if (Test-Path $SessFile) { foreach ($x in @(Get-Content $SessFile -Raw | ConvertFrom-Json)) { if ($x) { $Sessions.Add($x) } } }
function Refresh-Sessions {
    $ui.SessionList.ItemsSource = @($Sessions | Select-Object -First 50)
    $ui.SessionsEmpty.Visibility = $(if ($Sessions.Count) { 'Collapsed' } else { 'Visible' })
}
Refresh-Sessions
$ui.BtnClearSessions.Add_Click({
        if (-not $Sessions.Count) { return }
        if ([System.Windows.MessageBox]::Show("Effacer l'historique des sessions de jeu ?`nCette action ne peut pas être annulée.", 'PC Boost', 'YesNo', 'Warning') -eq 'Yes') { $Sessions.Clear(); Remove-Item $SessFile -Force; Refresh-Sessions }
    })
function Fmt-Span([TimeSpan]$t) { if ($t.TotalHours -ge 1) { "{0} h {1:D2} min" -f [int][math]::Floor($t.TotalHours), $t.Minutes } else { "{0} min {1:D2} s" -f [int][math]::Floor($t.TotalMinutes), $t.Seconds } }

function Attach-Game([int]$gpid) {
    $p = Get-Process -Id $gpid -ErrorAction SilentlyContinue
    if (-not $p) { return }
    $g = $script:gm; $g.Pid = $gpid; $g.Name = $p.ProcessName; $g.Title = $(if ($p.MainWindowTitle) { $p.MainWindowTitle } else { $p.ProcessName }); $g.Waiting = $false
    if ($g.Opt.Prio) { try { $p.PriorityClass = 'High'; $g.PrioSet = $true } catch { Log-UI "Priorité haute impossible pour $($p.ProcessName) (le jeu tourne peut-être en administrateur)" } }
    if ((Test-Path $FpsExe) -and $IsAdmin) { if (-not [PcbFps]::Start($FpsExe, $gpid)) { Log-UI "FPS : $([PcbFps]::Error)" } }
    Log-UI "Mode Jeu : jeu détecté, $($g.Title)"
}
function Start-GameMode {
    if ($script:gm) { return }
    $sel = $ui.GameList.SelectedItem
    $g = @{ Start = [DateTime]::Now; Pid = 0; Name = ''; Title = ''; Waiting = $true; Cand = @{}; PrevPlan = $null; Services = @(); PrioSet = $false; OvByGame = $false; Samples = New-Object 'System.Collections.Generic.List[object]'
        Opt = @{ Perf = [bool]$ui.ChkGamePerf.IsChecked; Prio = [bool]$ui.ChkGamePrio.IsChecked; Bg = [bool]$ui.ChkGameBg.IsChecked; Wu = [bool]$ui.ChkGameWu.IsChecked; Ov = [bool]$ui.ChkGameOverlay.IsChecked; Rec = [bool]$ui.ChkGameRecord.IsChecked } }
    $script:gm = $g
    if ($g.Opt.Perf) {
        if ((powercfg /getactivescheme) -match '([0-9a-fA-F-]{36})') { $g.PrevPlan = $Matches[1] }
        $line = powercfg /list | Where-Object { $_ -match 'Performance|High performance|Hautes performances' } | Select-Object -First 1
        if ($line -match '([0-9a-fA-F-]{36})') { powercfg /setactive $Matches[1]; Log-UI 'Mode Jeu : mode d''alimentation Performance' }
    }
    if ($g.Opt.Bg) {
        $mb = 0; foreach ($pfn in $BgApps.Keys) { if ($pfn -notmatch 'Xbox|GamingApp') { $mb += Stop-Pkg $pfn } }
        Log-UI ("Mode Jeu : applications en arrière-plan fermées ({0:N0} Mo libérés)" -f $mb)
    }
    if ($g.Opt.Wu) {
        if ($IsAdmin) {
            foreach ($svc in 'wuauserv', 'BITS', 'DoSvc') { $s = Get-Service $svc -ErrorAction SilentlyContinue; if ($s -and $s.Status -eq 'Running') { Stop-Service $svc -Force -ErrorAction SilentlyContinue; $g.Services += $svc } }
            Log-UI 'Mode Jeu : Windows Update en pause'
        } else { Log-UI 'Mode Jeu : la pause de Windows Update nécessite le mode administrateur' }
    }
    if ($g.Opt.Ov -and -not ($script:ov -and $script:ov.IsVisible)) { Show-Overlay; $g.OvByGame = $true }
    if ($sel -and $sel.Pid -gt 0) { Attach-Game $sel.Pid }
    Set-RunButton $ui.BtnGame $true ''; $ui.BtnGame.Content = 'DÉSACTIVER LE MODE JEU'
    $ui.StTest.Text = 'MODE JEU ACTIF'
    Log-UI 'Mode Jeu activé'
}
function Stop-GameMode([string]$reason) {
    $g = $script:gm; if (-not $g) { return }
    $script:gm = $null
    [PcbFps]::Stop()
    if ($g.PrevPlan) { powercfg /setactive $g.PrevPlan; $script:reloadPlans = $true }
    if ($g.PrioSet) { $p = Get-Process -Id $g.Pid -ErrorAction SilentlyContinue; if ($p) { try { $p.PriorityClass = 'Normal' } catch { } } }
    foreach ($svc in $g.Services) { Start-Service $svc -ErrorAction SilentlyContinue }
    if ($g.OvByGame) { Hide-Overlay }
    Set-RunButton $ui.BtnGame $false 'ACTIVER LE MODE JEU'
    $dur = [DateTime]::Now - $g.Start
    $ui.GameStatus.Text = "Mode Jeu désactivé ($reason)."
    Log-UI "Mode Jeu désactivé : $reason"
    # Resume de la session
    $sm = $g.Samples.ToArray()
    if ($g.Opt.Rec -and $sm.Count -ge 30) {
        function St($k) { $v = @($sm | Where-Object { $null -ne $_.$k } | ForEach-Object { $_.$k }); if ($v.Count) { @{ Max = ($v | Measure-Object -Maximum).Maximum; Avg = ($v | Measure-Object -Average).Average } } }
        $parts = @()
        $c = St 'CpuT'; if ($c) { $parts += ("CPU max {0:N1} °C (moy. {1:N1})" -f $c.Max, $c.Avg) }
        $gt = St 'GpuT'; if ($gt) { $parts += ("GPU max {0:N1} °C (moy. {1:N1})" -f $gt.Max, $gt.Avg) }
        $fp = St 'Fps'; if ($fp) { $parts += ("{0:N0} FPS en moyenne" -f $fp.Avg) }
        $gl = St 'GpuL'; if ($gl) { $parts += ("charge GPU moy. {0:N0} %" -f $gl.Avg) }
        $cl = St 'CpuL'; if ($cl) { $parts += ("charge CPU moy. {0:N0} %" -f $cl.Avg) }
        $summary = $parts -join ' · '
        $name = $(if ($g.Title) { $g.Title } else { 'Jeu non détecté' })
        $Sessions.Insert(0, [pscustomobject]@{ Date = (Get-Date -Format 'dd/MM/yyyy HH:mm'); Game = $name; Duration = (Fmt-Span $dur); Summary = $summary })
        New-Item -ItemType Directory -Path $LogDir -Force | Out-Null
        @($Sessions | Select-Object -First 200) | ConvertTo-Json | Set-Content $SessFile -Encoding UTF8
        Refresh-Sessions
        Show-Notif "Session de jeu terminée : $(Fmt-Span $dur)" $summary
    }
    $ui.StTest.Text = ''
}
$ui.BtnGame.Add_Click({ if ($script:gm) { Stop-GameMode 'désactivé manuellement' } else { Start-GameMode } })

# Chaque seconde : detection automatique du jeu, mesures, fin automatique quand le jeu se ferme
function Update-Game($f, $cpuT, $gpuT, $ramPct) {
    $g = $script:gm
    if ($g) {
        if ($g.Waiting) {
            # Programme qui utilise le plus la carte graphique pendant 3 secondes
            $best = $null; $bestV = 15
            foreach ($k in @($f.GpuByPid.Keys)) {
                $v = [double]$f.GpuByPid[$k]; $pp = [int]$k
                if ($pp -eq $PID -or $v -lt $bestV) { continue }
                $pr = Get-Process -Id $pp -ErrorAction SilentlyContinue
                if (-not $pr -or $NotGames -contains $pr.ProcessName) { continue }
                $best = $pp; $bestV = $v
            }
            if ($best) { $g.Cand[$best] = [int]$g.Cand[$best] + 1; if ($g.Cand[$best] -ge 3) { Attach-Game $best } }
        } elseif (-not (Get-Process -Id $g.Pid -ErrorAction SilentlyContinue)) {
            Stop-GameMode 'le jeu est fermé'; return
        }
        $fps = $(if ([PcbFps]::Running) { [PcbFps]::Fps } else { $null })
        if ($g.Opt.Rec -and -not $g.Waiting) { $g.Samples.Add([pscustomobject]@{ CpuL = $f.CpuPct; CpuT = $cpuT; GpuL = $f.GpuPct; GpuT = $gpuT; Ram = $ramPct; Fps = $(if ($fps -gt 0) { $fps } else { $null }) }) }
        $dur = [DateTime]::Now - $g.Start
        $ui.GameStatus.Text = $(if ($g.Waiting) { 'Mode Jeu actif. En attente du jeu : lancer la partie, il sera détecté automatiquement.' } else { "Mode Jeu actif depuis $(Fmt-Span $dur)." })
        $lines = @()
        $lines += $(if ($g.Waiting) { 'Jeu      : en attente…' } else { "Jeu      : $($g.Name)" })
        $lines += $(if ($null -ne $fps -and $fps -gt 0) { "FPS      : {0:N0}   (1 % bas {1:N0})" -f $fps, [PcbFps]::Low1 } elseif (-not (Test-Path $FpsExe)) { 'FPS      : module FPS non installé' } elseif (-not $IsAdmin) { 'FPS      : mode administrateur requis' } else { 'FPS      : --' })
        $lines += "Processeur : {0,3:N0} %  {1}" -f $f.CpuPct, $(if ($null -ne $cpuT) { "{0:N1} °C" -f $cpuT } else { '' })
        $lines += "Graphique  : {0,3:N0} %  {1}" -f $f.GpuPct, $(if ($null -ne $gpuT) { "{0:N1} °C" -f $gpuT } else { '' })
        $lines += "Mémoire    : {0,3:N0} %" -f $ramPct
        $ui.GameLive.Text = $lines -join "`n"
    }
    Update-Overlay $f $cpuT $gpuT $ramPct
}

# ================================================================ Module FPS (PresentMon) et reglages
function Refresh-FpsUi {
    $inst = Test-Path $FpsExe
    $ui.FpsState.Text = if (-not $inst) { 'Module FPS non installé.' } elseif (-not $IsAdmin) { 'Module FPS installé. Les FPS s''affichent quand PC Boost est en mode administrateur.' } else { 'Module FPS installé et actif pendant le Mode Jeu.' }
    $ui.BtnFpsInstall.Visibility = $(if ($inst) { 'Collapsed' } else { 'Visible' })
}
$sync.FpsExe = $FpsExe
$ui.BtnFpsInstall.Add_Click({
        $r = [System.Windows.MessageBox]::Show("Télécharger PresentMon 2.6.0 (Intel, gratuit, 1 Mo) depuis sa page GitHub officielle pour mesurer les FPS des jeux ?", 'PC Boost', 'YesNo', 'Question')
        if ($r -eq 'Yes') { Start-Action 'Install-PresentMon'; $script:fpsCheck = $true }
    })
Refresh-FpsUi
Set-SegByValue $ui.OverlayPosPanel $Settings.OverlayPos
foreach ($b in $ui.OverlayPosPanel.Children) { $b.Add_Click({ param($sender) Select-Seg $ui.OverlayPosPanel $sender; $Settings.OverlayPos = "$($sender.Content)"; Save-Settings; if ($script:ov) { Set-OverlayPosition $script:ov } }) }
$ui.ChkNotif.IsChecked = [bool]$Settings.Notif; $ui.ChkTray.IsChecked = [bool]$Settings.Tray; $ui.ChkUpdates.IsChecked = [bool]$Settings.Updates
$ui.ChkNotif.Add_Click({ $Settings.Notif = [bool]$ui.ChkNotif.IsChecked; Save-Settings })
$ui.ChkTray.Add_Click({ $Settings.Tray = [bool]$ui.ChkTray.IsChecked; $script:tray.Visible = $Settings.Tray; Save-Settings })
$ui.ChkUpdates.Add_Click({ $Settings.Updates = [bool]$ui.ChkUpdates.IsChecked; Save-Settings })
$ui.BtnTestNotif.Add_Click({ Show-Notif 'PC Boost' 'Les notifications fonctionnent.' -Force })
