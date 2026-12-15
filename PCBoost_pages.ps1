# PC Boost - pages : tests, optimisation, programmes, informations systeme, parametres
# Ce fichier est charge par PCBoost.ps1.

# ================================================================ Historique des tests
$HistFile = Join-Path $LogDir 'historique_tests.json'
$History = New-Object 'System.Collections.Generic.List[object]'
if (Test-Path $HistFile) { foreach ($h in @(Get-Content $HistFile -Raw | ConvertFrom-Json)) { if ($h) { $History.Add($h) } } }
function Refresh-History { $ui.HistList.ItemsSource = @($History | Select-Object -First 40) }
function Add-History([string]$test, [string]$result) {
    $History.Insert(0, [pscustomobject]@{ Date = (Get-Date -Format 'dd/MM/yyyy HH:mm'); Test = $test; Result = $result })
    New-Item -ItemType Directory -Path $LogDir -Force | Out-Null
    @($History | Select-Object -First 200) | ConvertTo-Json | Set-Content $HistFile -Encoding UTF8
    Refresh-History
}
$ui.BtnClearHist.Add_Click({
        if (-not $History.Count) { return }
        $r = [System.Windows.MessageBox]::Show("Effacer l'historique des tests ?`nCette action ne peut pas être annulée.", 'PC Boost', 'YesNo', 'Warning')
        if ($r -eq 'Yes') { $History.Clear(); Remove-Item $HistFile -Force; Refresh-History }
    })
Refresh-History

# ================================================================ Onglets des tests
$TestTabs = [ordered]@{ TabStab = 'PanStab'; TabMem = 'PanMem'; TabDisk = 'PanDisk'; TabBench = 'PanBench' }
foreach ($t in $TestTabs.Keys) {
    $ui[$t].Add_Click({
            param($sender)
            foreach ($k in $TestTabs.Keys) {
                $sel = ($ui[$k] -eq $sender)
                $ui[$k].Tag = $(if ($sel) { 'sel' } else { $null }); $ui[$TestTabs[$k]].Visibility = $(if ($sel) { 'Visible' } else { 'Collapsed' })
            }
            $script:redrawAll = $true
        })
}
foreach ($p in 'DurPanel', 'TempPanel', 'LoadPanel', 'MemSizePanel', 'MemDurPanel', 'DiskSizePanel') {
    foreach ($b in $ui[$p].Children) { $b.Add_Click({ param($sender) if (-not (Get-RunningTest)) { Select-Seg $sender.Parent $sender } }) }
}
function Get-RunningTest {
    if ($script:test) { return 'stabilité' }
    if (-not [PcbMem]::Done) { return 'mémoire' }
    if (-not [PcbDisk]::Done) { return 'disque' }
    if (-not [PcbBench]::Done) { return 'score' }
    return $null
}
function Test-CanStart {
    $r = Get-RunningTest
    if ($r) { [void][System.Windows.MessageBox]::Show("Le test « $r » est déjà en cours. Attendre sa fin ou l'arrêter avant d'en lancer un autre.", 'PC Boost'); return $false }
    $f = $sync.Fast
    if ($f -and $f.HasBat -and -not $f.BatOnline -and $f.BatPct -lt 30) {
        [void][System.Windows.MessageBox]::Show("La batterie est à $($f.BatPct) %. Brancher le chargeur avant de lancer un test.", 'PC Boost', 'OK', 'Warning'); return $false
    }
    return $true
}
function Stop-AllTests { [PcbStress]::Stop(); [PcbMem]::Stop(); [PcbDisk]::Stop(); [PcbBench]::Stop(); [PcbScan]::Stop(); [PcbFps]::Stop() }
function Set-RunButton($btn, [bool]$running, [string]$idle) { if ($running) { $btn.Content = 'ARRÊTER'; $btn.Tag = 'run' } else { $btn.Content = $idle; $btn.Tag = $null } }

# ================================================================ Test de stabilite du processeur
$script:test = $null
function Stop-Stress([string]$reason) {
    if (-not $script:test) { return }
    [PcbStress]::Stop()
    $t = $script:test; $script:test = $null
    Set-RunButton $ui.BtnStress $false 'DÉMARRER LE TEST'
    $dur = ([DateTime]::Now - $t.Start)
    $f1 = if ($t.FreqFirst.Count) { ($t.FreqFirst | Measure-Object -Average).Average } else { 0 }
    $f2 = if ($t.FreqLast.Count) { ($t.FreqLast | Measure-Object -Average).Average } else { 0 }
    $errs = [PcbStress]::Errors; $loops = [PcbStress]::Loops
    $lines = @("Fin du test : $reason")
    $lines += ("Durée : {0} min {1:D2} s · {2:N0} calculs vérifiés sur {3} threads" -f [int][math]::Floor($dur.TotalMinutes), $dur.Seconds, $loops, $t.Threads)
    if ($errs -gt 0) { $lines += "Erreurs de calcul : $errs. Le processeur est instable (surchauffe ou réglage anormal). Vérifier son refroidissement." }
    else { $lines += 'Erreurs de calcul : aucune. Le processeur est stable.' }
    if ($t.TempMax -gt 0) { $lines += ("Température maximale ({0}) : {1:N1} °C" -f $t.TempLabel, $t.TempMax) }
    if ($f1 -gt 0 -and $f2 -gt 0) {
        $lines += ("Fréquence moyenne : {0:N0} MHz au début, {1:N0} MHz à la fin" -f $f1, $f2)
        if ($f2 -lt $f1 * 0.85 -and $dur.TotalSeconds -ge 60) { $lines += 'La fréquence a baissé pendant le test : le processeur ralentit pour limiter sa chaleur ou sa consommation. Nettoyer les aérations peut aider.' }
    } elseif ($f1 -gt 0) { $lines += ("Fréquence moyenne : {0:N0} MHz" -f $f1) }
    $ui.TestResult.Text = $lines -join "`n"
    $ui.StressStatus.Text = "Terminé : $reason"
    $sum = "{0} · {1} min {2:D2} s · {3}" -f $(if ($errs -gt 0) { "$errs erreur(s)" } else { 'stable' }), [int][math]::Floor($dur.TotalMinutes), $dur.Seconds, $reason
    if ($t.TempMax -gt 0) { $sum += (" · max {0:N1} °C" -f $t.TempMax) }
    Add-History 'Stabilité du processeur' $sum
    Log-UI "Test de stabilité terminé : $reason"
}
$ui.BtnStress.Add_Click({
        if ($script:test) { Stop-Stress 'arrêté manuellement'; return }
        if (-not (Test-CanStart)) { return }
        $threads = [Environment]::ProcessorCount
        if ($ui.LoadHalf.Tag -eq 'sel') { $threads = [math]::Max(1, [int]($threads / 2)) } elseif ($ui.LoadOne.Tag -eq 'sel') { $threads = 1 }
        $script:test = @{ Start = [DateTime]::Now; Minutes = (Get-SegValue $ui.DurPanel); Limit = (Get-SegValue $ui.TempPanel); Threads = $threads
            TempMax = 0; TempLabel = ''; FreqFirst = New-Object 'System.Collections.Generic.List[double]'; FreqLast = New-Object 'System.Collections.Generic.List[double]' }
        foreach ($c in $CTCpu, $CTFreq, $CTTemp) { $c.Series[0].Data.Clear() }
        [PcbStress]::Start($threads)
        Set-RunButton $ui.BtnStress $true ''
        $ui.TestResult.Text = 'Test en cours…'
        Log-UI "Test de stabilité démarré : $threads threads, $($script:test.Minutes) min, arrêt au-delà de $($script:test.Limit) °C"
    })

# ================================================================ Test de la memoire
$script:memTest = $null
$ui.BtnMem.Add_Click({
        if ($script:memTest) { [PcbMem]::Stop(); $script:memTest.Reason = 'arrêté manuellement'; return }
        if (-not (Test-CanStart)) { return }
        $mb = Get-SegValue $ui.MemSizePanel
        $availMB = [int]($sync.Fast.RamFree * 1024)
        if ($mb -gt $availMB * 0.8) {
            [void][System.Windows.MessageBox]::Show("La quantité choisie ($mb Mo) dépasse la mémoire disponible (environ $availMB Mo). Choisir une valeur plus petite ou fermer des programmes.", 'PC Boost', 'OK', 'Warning'); return
        }
        $script:memTest = @{ Start = [DateTime]::Now; Minutes = (Get-SegValue $ui.MemDurPanel); MB = $mb; Reason = 'durée atteinte' }
        [PcbMem]::Start($mb)
        Set-RunButton $ui.BtnMem $true ''
        $ui.MemResult.Text = 'Test en cours…'
        Log-UI "Test de la mémoire démarré : $mb Mo, $($script:memTest.Minutes) min"
    })
function Update-MemTest {
    $t = $script:memTest; if (-not $t) { return }
    $el = ([DateTime]::Now - $t.Start).TotalSeconds; $total = $t.Minutes * 60
    $ui.MemPasses.Text = "{0:N0}" -f [PcbMem]::Passes
    $ui.MemErrors.Text = "{0:N0}" -f [PcbMem]::Errors
    $ui.MemErrors.SetResourceReference([System.Windows.Controls.TextBlock]::ForegroundProperty, $(if ([PcbMem]::Errors -gt 0) { 'Danger' } else { 'Success' }))
    $ui.MemSpeed.Text = $(if ([PcbMem]::MBps -gt 0) { "{0:N0} Mo/s" -f [PcbMem]::MBps } else { '--' })
    $ui.MemBar.Value = [math]::Min(100, $el / $total * 100)
    $rest = [math]::Max(0, $total - $el)
    $ui.MemStatus.Text = ("En cours · {0} Mo alloués sur {1} · reste {2}:{3:D2}" -f [PcbMem]::AllocatedMB, $t.MB, [int][math]::Floor($rest / 60), [int]($rest % 60))
    if (-not [PcbMem]::Done -and $el -ge $total) { [PcbMem]::Stop() }
    if ([PcbMem]::Done -and $el -gt 1) {
        $script:memTest = $null
        Set-RunButton $ui.BtnMem $false 'DÉMARRER LE TEST'
        $errs = [PcbMem]::Errors
        $res = if ([PcbMem]::Error) { "Erreur : $([PcbMem]::Error)" } elseif ($errs -gt 0) { "$errs erreur(s) détectée(s) : une barrette de mémoire est peut-être défectueuse. Refaire le test pour confirmer." } else { 'Aucune erreur : la mémoire testée est fiable.' }
        $ui.MemResult.Text = ("Fin du test : {0}`n{1:N0} passes sur {2} Mo · débit {3:N0} Mo/s`n{4}" -f $t.Reason, [PcbMem]::Passes, $t.MB, [PcbMem]::MBps, $res)
        $ui.MemStatus.Text = "Terminé : $($t.Reason)"
        Add-History 'Mémoire' ("{0} · {1} Mo · {2:N0} passes · {3:N0} Mo/s" -f $(if ($errs -gt 0) { "$errs erreur(s)" } else { 'aucune erreur' }), $t.MB, [PcbMem]::Passes, [PcbMem]::MBps)
        Log-UI "Test de la mémoire terminé : $($t.Reason)"
    }
}

# ================================================================ Test de vitesse du disque
$script:diskTest = $null
function Load-DiskDrives($disks) {
    if ($ui.DiskDrivePanel.Children.Count) {
        foreach ($b in $ui.DiskDrivePanel.Children) { $dk = $disks | Where-Object { $_.Letter -eq $b.DataContext } | Select-Object -First 1; if ($dk) { $b.Content = "$($dk.Letter) $($dk.Type)".Trim() } }
        return
    }
    $first = $true
    foreach ($dk in $disks) {
        $b = New-Object System.Windows.Controls.Button; $b.Style = $win.FindResource('Secondary')
        $b.Content = "$($dk.Letter) $($dk.Type)".Trim(); $b.DataContext = $dk.Letter
        if ($first) { $b.Tag = 'sel'; $first = $false }
        $b.Add_Click({ param($sender) if (-not (Get-RunningTest)) { Select-Seg $ui.DiskDrivePanel $sender } })
        [void]$ui.DiskDrivePanel.Children.Add($b)
    }
}
$ui.BtnDisk.Add_Click({
        if ($script:diskTest) { [PcbDisk]::Stop(); $script:diskTest.Reason = 'arrêté manuellement'; return }
        if (-not (Test-CanStart)) { return }
        $sel = $ui.DiskDrivePanel.Children | Where-Object { $_.Tag -eq 'sel' } | Select-Object -First 1
        if (-not $sel) { Log-UI 'Test du disque : aucun disque sélectionné'; return }
        $letter = "$($sel.DataContext)"; $mb = Get-SegValue $ui.DiskSizePanel
        $dk = $sync.Slow.Disks | Where-Object { $_.Letter -eq $letter } | Select-Object -First 1
        Log-UI "Test du disque : $letter, $mb Mo, $([int]$dk.FreeGB) Go libres"
        if ($dk -and $dk.FreeGB * 1024 -lt $mb + 2048) { [void][System.Windows.MessageBox]::Show("Pas assez d'espace libre sur $letter pour ce test.", 'PC Boost', 'OK', 'Warning'); return }
        $path = if ($letter -eq ($env:SystemDrive)) { Join-Path $env:TEMP 'pcboost_disktest.tmp' } else { "$letter\pcboost_disktest.tmp" }
        $script:diskTest = @{ Letter = $letter; Type = $dk.Type; MB = $mb; Reason = 'terminé' }
        $ui.DkW.Text = '--'; $ui.DkR.Text = '--'; $ui.DkI.Text = '--'; $ui.DkI2.Text = ''
        [PcbDisk]::Start($path, $mb)
        Set-RunButton $ui.BtnDisk $true ''
        $ui.DiskResult.Text = 'Test en cours…'
        Log-UI "Test du disque $letter démarré ($mb Mo)"
    })
function Update-DiskTest {
    $t = $script:diskTest; if (-not $t) { return }
    $ui.DiskBar.Value = [PcbDisk]::Progress
    $ui.DiskStatus.Text = "En cours · $([PcbDisk]::Phase)"
    if ([PcbDisk]::SeqWrite -gt 0) { $ui.DkW.Text = "{0:N0} Mo/s" -f [PcbDisk]::SeqWrite }
    if ([PcbDisk]::SeqRead -gt 0) { $ui.DkR.Text = "{0:N0} Mo/s" -f [PcbDisk]::SeqRead }
    if ([PcbDisk]::Done) {
        $script:diskTest = $null
        Set-RunButton $ui.BtnDisk $false 'DÉMARRER LE TEST'
        if ([PcbDisk]::Error) { $ui.DiskResult.Text = "Le test n'a pas pu aller au bout : $([PcbDisk]::Error)"; $ui.DiskStatus.Text = 'Erreur'; return }
        if ($t.Reason -ne 'terminé') { $ui.DiskResult.Text = 'Test arrêté avant la fin.'; $ui.DiskStatus.Text = 'Arrêté'; return }
        $ui.DkI.Text = "{0:N0} IOPS" -f [PcbDisk]::RandIops; $ui.DkI2.Text = "{0:N1} Mo/s" -f [PcbDisk]::RandMBps
        if (-not $t.Type) { $t.Type = ($sync.Slow.Disks | Where-Object { $_.Letter -eq $t.Letter } | Select-Object -First 1).Type }
        $kind = if ([PcbDisk]::SeqRead -ge 1500) { 'très rapide (SSD NVMe récent)' } elseif ([PcbDisk]::SeqRead -ge 400) { 'rapide (SSD)' } elseif ([PcbDisk]::SeqRead -ge 120) { 'correct (disque dur ou SSD lent)' } else { 'lent' }
        $ui.DiskResult.Text = ("Disque {0} {1} : {2}.`nÉcriture {3:N0} Mo/s · lecture {4:N0} Mo/s · aléatoire 4 Ko {5:N0} IOPS.`nLe fichier de test a été supprimé." -f $t.Letter, $t.Type, $kind, [PcbDisk]::SeqWrite, [PcbDisk]::SeqRead, [PcbDisk]::RandIops)
        $ui.DiskStatus.Text = 'Terminé'
        Add-History "Disque $($t.Letter) $($t.Type)" ("écriture {0:N0} Mo/s · lecture {1:N0} Mo/s · 4 Ko {2:N0} IOPS" -f [PcbDisk]::SeqWrite, [PcbDisk]::SeqRead, [PcbDisk]::RandIops)
        Log-UI "Test du disque $($t.Letter) terminé"
    }
}

# ================================================================ Score du processeur
$script:benchRun = $false
$ui.BtnBench.Add_Click({
        if ($script:benchRun) { [PcbBench]::Stop(); return }
        if (-not (Test-CanStart)) { return }
        $script:benchRun = $true; $script:benchPower = $(if ($sync.Fast.HasBat -and -not $sync.Fast.BatOnline) { 'sur batterie' } else { 'sur secteur' })
        $ui.BenchSingle.Text = '--'; $ui.BenchMulti.Text = '--'; $ui.BenchRatio.Text = '--'
        [PcbBench]::Start()
        Set-RunButton $ui.BtnBench $true ''
        Log-UI 'Mesure du score du processeur démarrée'
    })
function Update-Bench {
    if (-not $script:benchRun) { return }
    $ui.BenchBar.Value = [PcbBench]::Progress
    $ui.BenchStatus.Text = "En cours · $([PcbBench]::Phase)"
    if ([PcbBench]::Single -gt 0) { $ui.BenchSingle.Text = "{0:N0}" -f [PcbBench]::Single }
    if ([PcbBench]::Done) {
        $script:benchRun = $false
        Set-RunButton $ui.BtnBench $false 'LANCER LA MESURE'
        if ([PcbBench]::Multi -gt 0) {
            $ui.BenchMulti.Text = "{0:N0}" -f [PcbBench]::Multi
            $ui.BenchRatio.Text = "x {0:N1}" -f ([PcbBench]::Multi / [math]::Max(1, [PcbBench]::Single))
            $ui.BenchStatus.Text = "Terminé ($script:benchPower)"
            Add-History 'Score du processeur' ("un cœur {0:N0} · tous les cœurs {1:N0} · {2}" -f [PcbBench]::Single, [PcbBench]::Multi, $script:benchPower)
        } else { $ui.BenchStatus.Text = 'Mesure arrêtée.' }
    }
}

# ================================================================ Mise a jour des tests (chaque seconde)
function Update-Tests($f) {
    Push-Chart $CTCpu 'v' $f.CpuPct; $ui.GvTCpu.Text = "{0:N0} %" -f $f.CpuPct
    Push-Chart $CTFreq 'v' $f.CpuMHz; $ui.GvTFreq.Text = "{0:N0} MHz" -f $f.CpuMHz
    Push-Chart $CTTemp 'v' $script:refT; $ui.GlTTemp.Text = "TEMPÉRATURE · $($script:refLabel.ToUpper())"; if ($null -ne $script:refT) { $ui.GvTTemp.Text = "{0:N1} °C" -f $script:refT }
    $t = $script:test
    if ($t) {
        $el = ([DateTime]::Now - $t.Start).TotalSeconds; $total = $t.Minutes * 60
        $ui.StressBar.Value = [math]::Min(100, $el / $total * 100)
        $rest = [math]::Max(0, $total - $el)
        $ui.StressStatus.Text = ("En cours · {0} threads · reste {1}:{2:D2} · erreurs : {3}" -f $t.Threads, [int][math]::Floor($rest / 60), [int]($rest % 60), [PcbStress]::Errors)
        if ($el -ge 5 -and $el -le 35) { $t.FreqFirst.Add($f.CpuMHz) }
        if ($el -ge $total - 30) { $t.FreqLast.Add($f.CpuMHz) }
        $temp = $script:refT
        if ($null -ne $temp -and $temp -gt $t.TempMax) { $t.TempMax = $temp; $t.TempLabel = $script:refLabel }
        if ($null -ne $temp -and $temp -ge $t.Limit) { Stop-Stress ("arrêt de sécurité, {0:N1} °C atteints (seuil {1} °C)" -f $temp, $t.Limit) }
        elseif ($f.HasBat -and -not $f.BatOnline -and $f.BatPct -le 15) { Stop-Stress 'arrêt de sécurité, batterie faible' }
        elseif ([PcbStress]::Errors -gt 0) { Stop-Stress 'arrêt, erreur de calcul détectée' }
        elseif ($el -ge $total) { Stop-Stress 'durée atteinte' }
    }
    if ($script:memTest -and $null -ne $script:refT -and $script:refT -ge 95) { [PcbMem]::Stop(); $script:memTest.Reason = 'arrêt de sécurité (température)' }
    Update-MemTest; Update-DiskTest; Update-Bench
    $run = Get-RunningTest
    $ui.StTest.Text = $(if ($run) { "TEST EN COURS : $($run.ToUpper())" } else { '' })
}

# ================================================================ Optimisation
$ui.BtnBoost.Add_Click({ Log-UI 'Optimisation en cours…'; Start-Action 'Clear-TempFiles; Clear-Ram; Clear-Dns; Set-PerfPlan; Log "Optimisation terminée"'; $script:reloadPlans = $true })
$ui.BtnTemp.Add_Click({ Log-UI 'Suppression des fichiers temporaires…'; Start-Action 'Clear-TempFiles' })
$ui.BtnRam.Add_Click({ Log-UI 'Allègement de la mémoire…'; Start-Action 'Clear-Ram' })
$ui.BtnDns.Add_Click({ Start-Action 'Clear-Dns' })
$ui.BtnBin.Add_Click({
        $r = [System.Windows.MessageBox]::Show("Vider définitivement la corbeille ?`nLes fichiers qu'elle contient ne pourront plus être récupérés.", 'PC Boost', 'YesNo', 'Warning')
        if ($r -eq 'Yes') { Start-Action 'Clear-RecycleBin -Force; Log "Corbeille vidée"' }
    })
$ui.BtnStartup.Add_Click({ Start-Process ms-settings:startupapps; Log-UI 'Paramètres des applications au démarrage ouverts' })
$ui.BtnCleanmgr.Add_Click({ Start-Process cleanmgr.exe; Log-UI 'Nettoyage de disque Windows ouvert' })
function Load-Plans {
    $ui.PlanPanel.Children.Clear()
    foreach ($l in powercfg /list) {
        if ($l -match '([0-9a-fA-F-]{36})\s+\((.+?)\)\s*(\*)?\s*$') {
            $b = New-Object System.Windows.Controls.Button
            $b.Style = $win.FindResource('Secondary'); $b.Content = $Matches[2]; $b.DataContext = $Matches[1]
            if ($Matches[3]) { $b.Tag = 'sel' }
            $b.Add_Click({ param($sender) powercfg /setactive $sender.DataContext; Select-Seg $ui.PlanPanel $sender; Log-UI "Mode d'alimentation : $($sender.Content)" })
            [void]$ui.PlanPanel.Children.Add($b)
        }
    }
}
Load-Plans

$BgRoot = 'HKCU:\Software\Microsoft\Windows\CurrentVersion\BackgroundAccessApplications'
$BgApps = [ordered]@{
    'Microsoft.BingNews_8wekyb3d8bbwe' = 'Actualités'; 'Microsoft.BingWeather_8wekyb3d8bbwe' = 'Météo'
    'Microsoft.MicrosoftSolitaireCollection_8wekyb3d8bbwe' = 'Solitaire'; 'Microsoft.GamingApp_8wekyb3d8bbwe' = 'Application Xbox'
    'Microsoft.XboxGamingOverlay_8wekyb3d8bbwe' = 'Xbox Game Bar'; 'Microsoft.SkypeApp_kzf8qxf38zg5c' = 'Skype'
    'Microsoft.People_8wekyb3d8bbwe' = 'Contacts'; 'Microsoft.MicrosoftOfficeHub_8wekyb3d8bbwe' = 'Microsoft 365 (Office)'
    'Microsoft.OutlookForWindows_8wekyb3d8bbwe' = 'Outlook'; 'Microsoft.GetHelp_8wekyb3d8bbwe' = 'Obtenir de l''aide'
    'Microsoft.MixedReality.Portal_8wekyb3d8bbwe' = 'Portail de réalité mixte'; 'Microsoft.PowerAutomateDesktop_8wekyb3d8bbwe' = 'Power Automate'
    'Microsoft.OneDrive.Photos_8wekyb3d8bbwe' = 'Photos OneDrive'; 'Microsoft.Windows.Photos_8wekyb3d8bbwe' = 'Photos'
    'Microsoft.ZuneMusic_8wekyb3d8bbwe' = 'Lecteur multimédia'; 'Microsoft.WindowsMaps_8wekyb3d8bbwe' = 'Cartes'
    '57540AMZNMobileLLC.AmazonAlexa_22t9g3sebte08' = 'Amazon Alexa'; 'Clipchamp.Clipchamp_yxz26nhyzhsrt' = 'Clipchamp'
    'MicrosoftCorporationII.QuickAssist_8wekyb3d8bbwe' = 'Assistance rapide'
}
$PhonePkgs = 'Microsoft.YourPhone_8wekyb3d8bbwe', 'MicrosoftWindows.CrossDevice_cw5n1h2txyewy'
function Test-BgBlocked($pfn) { (Get-ItemProperty "$BgRoot\$pfn").DisabledByUser -eq 1 }
function Stop-Pkg($pfn) {
    $prefix = "*\WindowsApps\$($pfn.Split('_')[0])_*"; $mb = 0
    foreach ($p in Get-CimInstance Win32_Process | Where-Object { $_.ExecutablePath -like $prefix }) { $mb += $p.WorkingSetSize / 1MB; Stop-Process -Id $p.ProcessId -Force }
    return $mb
}
function Set-BgBlocked($pfn, [bool]$block) {
    $k = "$BgRoot\$pfn"
    if ($block) {
        if (-not (Test-Path $k)) { New-Item $k -Force | Out-Null }
        Set-ItemProperty $k Disabled 1 -Type DWord; Set-ItemProperty $k DisabledByUser 1 -Type DWord
        return (Stop-Pkg $pfn)
    }
    Remove-ItemProperty $k -Name Disabled, DisabledByUser; return 0
}
function Set-PhoneLink([bool]$block) {
    $mob = 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Mobility'
    $v = if ($block) { 0 } else { 1 }
    Set-ItemProperty $mob PhoneLinkEnabled $v -Type DWord; Set-ItemProperty $mob CrossDeviceEnabled $v -Type DWord
    $mb = 0; foreach ($p in $PhonePkgs) { $mb += Set-BgBlocked $p $block }
    if ($block) { Log-UI ("Lien avec le téléphone désactivé : {0:N0} Mo libérés" -f $mb) } else { Log-UI 'Lien avec le téléphone réactivé' }
}
$ui.ChkPhone.IsChecked = (Test-BgBlocked $PhonePkgs[0])
$ui.ChkPhone.Add_Click({ Set-PhoneLink ([bool]$ui.ChkPhone.IsChecked) })
$bgChecks = @()
$installed = @{}; foreach ($pk in Get-AppxPackage) { $installed[$pk.PackageFamilyName] = $true }
foreach ($pfn in $BgApps.Keys) {
    if (-not $installed[$pfn]) { continue }
    $cb = New-Object System.Windows.Controls.CheckBox
    $cb.Content = $BgApps[$pfn]; $cb.Tag = $pfn; $cb.MinWidth = 190
    $cb.IsChecked = (Test-BgBlocked $pfn)
    $cb.Add_Click({
            param($sender)
            $on = [bool]$sender.IsChecked; $mb = Set-BgBlocked $sender.Tag $on
            if ($on) { Log-UI ("{0} : arrière-plan désactivé{1}" -f $sender.Content, $(if ($mb -gt 0) { " ({0:N0} Mo libérés)" -f $mb } else { '' })) }
            else { Log-UI "$($sender.Content) : arrière-plan rétabli" }
        })
    [void]$ui.BgAppsPanel.Children.Add($cb); $bgChecks += $cb
}
$ui.BtnAllBg.Add_Click({
        $mb = 0; $n = 0
        foreach ($cb in $bgChecks) { if (-not $cb.IsChecked) { $mb += Set-BgBlocked $cb.Tag $true; $cb.IsChecked = $true; $n++ } }
        Log-UI ("{0} applications désactivées en arrière-plan ({1:N0} Mo libérés)" -f $n, $mb)
    })
$ui.BtnNoBg.Add_Click({
        foreach ($cb in $bgChecks) { if ($cb.IsChecked) { [void](Set-BgBlocked $cb.Tag $false); $cb.IsChecked = $false } }
        if ($ui.ChkPhone.IsChecked) { Set-PhoneLink $false; $ui.ChkPhone.IsChecked = $false }
        Log-UI 'Toutes les applications sont rétablies en arrière-plan'
    })

# ================================================================ Programmes
$protected = 'System', 'Idle', 'csrss', 'wininit', 'winlogon', 'services', 'lsass', 'smss', 'svchost', 'dwm', 'explorer', 'Registry', 'fontdrvhost', 'MsMpEng', 'powershell', 'Memory Compression', 'audiodg', 'sihost', 'ctfmon', 'SecurityHealthService', 'NisSrv'
$ui.KillBtn.Add_Click({
        $sel = $ui.ProcList.SelectedItem
        if (-not $sel) { [void][System.Windows.MessageBox]::Show('Sélectionner d''abord un programme dans la liste.', 'PC Boost'); return }
        if ($protected -contains $sel.Name) { [void][System.Windows.MessageBox]::Show("« $($sel.Name) » est un processus essentiel de Windows. Il ne peut pas être fermé ici.", 'PC Boost'); return }
        $r = [System.Windows.MessageBox]::Show("Fermer « $($sel.Name) » ?`nLes travaux non enregistrés dans ce programme seront perdus.", 'PC Boost', 'YesNo', 'Question')
        if ($r -eq 'Yes') { Get-Process -Name $sel.Name | Stop-Process -Force; Log-UI "« $($sel.Name) » fermé" }
    })

# ================================================================ Administrateur
if ($IsAdmin) {
    $ui.AdminTxt.Text = 'MODE ADMINISTRATEUR'; $ui.AdminTxt.SetResourceReference([System.Windows.Controls.TextBlock]::ForegroundProperty, 'Success')
    $ui.AdminBtn.Visibility = 'Collapsed'
} else { $ui.AdminTxt.Text = 'MODE STANDARD' }
$ui.AdminBtn.Add_Click({
        try {
            $args2 = "-NoProfile -STA -ExecutionPolicy Bypass -WindowStyle Hidden -File `"$AppPath`" -DataDir `"$DataDir`" -Relance"
            if ($ExeDir) { $args2 += " -ExeDir `"$ExeDir`"" }
            Start-Process powershell.exe -Verb RunAs -WindowStyle Hidden -ArgumentList $args2 -ErrorAction Stop
            # Quitter vraiment (et non se cacher pres de l'horloge) pour laisser la place a la fenetre administrateur
            $script:quitting = $true
            $win.Close()
        } catch { Log-UI 'Passage en administrateur annulé' }
    })

# ================================================================ Informations systeme
function Build-SysInfo {
    $s = $sync.Static; $sl = $sync.Slow; $f = $sync.Fast
    if (-not $s) { return }
    $rows = New-Object 'System.Collections.Generic.List[object]'
    $H = { param($t) $rows.Add([pscustomobject]@{ K = $t.ToUpper(); V = ''; Weight = 'Bold'; KColor = (Brush 'Accent'); Pad = '0,16,0,6' }) }
    $R = { param($k, $v) if ($v) { $rows.Add([pscustomobject]@{ K = $k; V = "$v"; Weight = 'Normal'; KColor = (Brush 'Muted'); Pad = '0,3,0,3' }) } }
    & $H 'Ordinateur'; & $R 'Modèle' $s.Model; & $R 'Type' $(if ($s.IsLaptop) { 'PC portable' } else { 'PC fixe' })
    & $R 'Carte mère' $s.Board; & $R 'Système' $s.Windows; & $R 'Version du BIOS' $s.Bios
    if ($sl) { & $R 'Allumé depuis' ("{0} j {1} h {2:D2} min" -f $sl.Uptime.Days, $sl.Uptime.Hours, $sl.Uptime.Minutes) }
    & $H 'Processeur'; & $R 'Modèle' $s.CpuName; & $R 'Cœurs / threads' "$($s.Cores) / $($s.Threads)"; & $R 'Fréquence de base' "$($s.MaxMHz) MHz"
    if ($s.L3) { & $R 'Mémoire cache' ("L2 {0:N0} Ko · L3 {1:N0} Mo" -f $s.L2, ($s.L3 / 1024)) }
    & $H 'Mémoire'; & $R 'Barrettes' $s.RamModules; & $R 'Emplacements' $s.RamSlots
    if ($f) { & $R 'Utilisable par Windows' ("{0:N1} Go (le reste est réservé à la puce graphique)" -f $f.RamTotal) }
    & $H 'Carte graphique'
    $gn = 0; foreach ($g in @($s.Gpus)) { $gn++; & $R $(if (@($s.Gpus).Count -gt 1) { "Carte $gn" } else { 'Modèle' }) $g }
    & $R 'Écran principal' $s.Screen
    if ($sl) {
        & $H 'Stockage'
        foreach ($dk in $sl.Disks) {
            $st = if ($dk.Health -eq 'Healthy') { 'bon état' } elseif ($dk.Health) { $dk.Health } else { 'état inconnu' }
            $extra = ''; if ($null -ne $dk.Wear -and $dk.Type -eq 'SSD') { $extra += " · usure $($dk.Wear) %" }; if ($dk.Hours) { $extra += " · $($dk.Hours) h de fonctionnement" }
            & $R "$($dk.Letter) $($dk.Type)" ("{0} · {1:N0} Go dont {2:N0} Go libres · {3}{4}" -f $dk.Model, $dk.SizeGB, $dk.FreeGB, $st, $extra)
        }
    }
    if ($f -and $f.HasBat) {
        & $H 'Batterie'
        if ($sl -and $sl.BatFull) { & $R 'Capacité à pleine charge' ("{0:N1} Wh" -f ($sl.BatFull / 1000)) }
        if ($s.BatDesign -and $sl.BatFull) { & $R "Capacité d'origine" ("{0:N1} Wh · santé {1:N0} %" -f ($s.BatDesign / 1000), ($sl.BatFull / $s.BatDesign * 100)) }
        if ($sl -and $sl.BatCycles) { & $R 'Cycles de charge' $sl.BatCycles }
    }
    $ui.SysList.ItemsSource = $rows
    $script:sysRows = $rows
}
$ui.BtnCopy.Add_Click({
        if (-not $script:sysRows) { return }
        $txt = ($script:sysRows | ForEach-Object { if ($_.V) { "$($_.K) : $($_.V)" } else { "`r`n[$($_.K)]" } }) -join "`r`n"
        [System.Windows.Clipboard]::SetText("Rapport PC Boost - $(Get-Date -Format 'dd/MM/yyyy HH:mm')`r`n$txt")
        Log-UI 'Rapport système copié dans le presse-papiers'
    })

# ================================================================ Parametres
Set-SegByValue $ui.ThemePanel $Settings.Theme
Set-SegByValue $ui.AlertTempPanel $Settings.AlertTemp
Set-SegByValue $ui.AlertRamPanel $Settings.AlertRam
$ui.ChkTopmost.IsChecked = [bool]$Settings.Topmost
foreach ($b in $ui.ThemePanel.Children) { $b.Add_Click({ param($sender) Select-Seg $ui.ThemePanel $sender; $Settings.Theme = "$($sender.Content)"; Save-Settings; Apply-Theme }) }
foreach ($b in $ui.AlertTempPanel.Children) { $b.Add_Click({ param($sender) Select-Seg $ui.AlertTempPanel $sender; $Settings.AlertTemp = Get-SegValue $ui.AlertTempPanel; Save-Settings }) }
foreach ($b in $ui.AlertRamPanel.Children) { $b.Add_Click({ param($sender) Select-Seg $ui.AlertRamPanel $sender; $Settings.AlertRam = Get-SegValue $ui.AlertRamPanel; Save-Settings }) }
$ui.ChkTopmost.Add_Click({ $Settings.Topmost = [bool]$ui.ChkTopmost.IsChecked; $win.Topmost = $Settings.Topmost; Save-Settings })
$ui.BtnOpenApp.Add_Click({ Start-Process explorer.exe $DataDir })

# ================================================================ Module de capteurs (LibreHardwareMonitor) et pilote PawnIO
function Refresh-LhmUi {
    $pawn = [bool](Get-CimInstance Win32_SystemDriver -Filter "Name='PawnIO'")
    $ui.LhmState.Text = ("Module : {0}`nPilote PawnIO : {1}" -f $(if ($script:lhmAvailable) { "installé ($($sync.LhmDir))" } elseif ($sync.LhmInstalled) { 'installé, redémarrer PC Boost pour l''utiliser' } else { 'non installé' }), $(if ($pawn) { 'installé' } else { 'non installé' }))
    $ui.BtnLhmInstall.Visibility = $(if ($script:lhmAvailable -or $sync.LhmInstalled) { 'Collapsed' } else { 'Visible' })
    $ui.BtnPawnIO.Visibility = $(if ($pawn) { 'Collapsed' } else { 'Visible' })
}
$ui.BtnLhmInstall.Add_Click({
        $r = [System.Windows.MessageBox]::Show("Télécharger LibreHardwareMonitor 0.9.6 (6 Mo) depuis sa page GitHub officielle et l'installer dans :`n$DataDir\Capteurs ?", 'PC Boost', 'YesNo', 'Question')
        if ($r -eq 'Yes') { $ui.NavOptim.RaiseEvent((New-Object System.Windows.RoutedEventArgs ([System.Windows.Controls.Button]::ClickEvent))); Start-Action 'Install-Lhm' }
    })
$ui.BtnPawnIO.Add_Click({ Start-Process 'https://github.com/namazso/PawnIO.Setup/releases/latest'; Log-UI 'Page de téléchargement de PawnIO ouverte : lancer PawnIO_setup.exe puis redémarrer PC Boost' })
Refresh-LhmUi

# ================================================================ Menu Demarrer et demarrage automatique
$StartupLnk = Join-Path ([Environment]::GetFolderPath('Startup')) 'PC Boost.lnk'
$MenuLnk = Join-Path ([Environment]::GetFolderPath('Programs')) 'PC Boost.lnk'
$TaskName = 'PC Boost'
function Get-ExeTarget {
    foreach ($p in @((Join-Path $DataDir 'PCBoost.exe'), $(if ($ExeDir) { Join-Path $ExeDir 'PCBoost.exe' }))) { if ($p -and (Test-Path $p)) { return $p } }
    return $null
}
function New-Shortcut($path, $target) {
    $ws = New-Object -ComObject WScript.Shell
    $l = $ws.CreateShortcut($path); $l.TargetPath = $target; $l.WorkingDirectory = (Split-Path $target)
    $l.IconLocation = "$target,0"; $l.Description = 'Surveillance, tests et optimisation du PC'; $l.Save()
}
function Get-ShortcutTarget($path) { if (Test-Path $path) { (New-Object -ComObject WScript.Shell).CreateShortcut($path).TargetPath } }
$ExeTarget = Get-ExeTarget
# Raccourci du menu Demarrer (recherche Windows) cree ou corrige automatiquement
if ($ExeTarget -and (Get-ShortcutTarget $MenuLnk) -ne $ExeTarget) { New-Shortcut $MenuLnk $ExeTarget }

function Refresh-StartupUi {
    $task = Get-ScheduledTask -TaskName $TaskName -ErrorAction SilentlyContinue
    $script:startupLoading = $true
    $ui.ChkStartup.IsChecked = ((Test-Path $StartupLnk) -or [bool]$task)
    $ui.ChkStartupAdmin.IsChecked = [bool]$task
    $ui.ChkStartupAdmin.IsEnabled = [bool]$ui.ChkStartup.IsChecked
    $script:startupLoading = $false
    $ui.StartupNote.Text = if (-not $ExeTarget) { 'Disponible avec PCBoost.exe uniquement.' }
    elseif ($task) { 'PC Boost s''ouvre en mode administrateur à chaque ouverture de session, sans demande de confirmation.' }
    elseif (Test-Path $StartupLnk) { 'PC Boost s''ouvre en mode standard à chaque ouverture de session.' }
    else { 'PC Boost ne s''ouvre pas automatiquement.' }
}
function Set-Startup([bool]$on, [bool]$admin) {
    if (-not $ExeTarget) { Refresh-StartupUi; return }
    $task = Get-ScheduledTask -TaskName $TaskName -ErrorAction SilentlyContinue
    if (($task -or $admin) -and -not $IsAdmin) {
        [void][System.Windows.MessageBox]::Show('Ce réglage nécessite le mode administrateur. Cliquer d''abord sur « Passer en administrateur » en haut à droite.', 'PC Boost')
        Refresh-StartupUi; return
    }
    Remove-Item $StartupLnk -Force -ErrorAction SilentlyContinue
    if ($task) { Unregister-ScheduledTask -TaskName $TaskName -Confirm:$false }
    if ($on -and $admin) {
        $act = New-ScheduledTaskAction -Execute $ExeTarget
        $trg = New-ScheduledTaskTrigger -AtLogOn -User "$env:USERDOMAIN\$env:USERNAME"
        $prc = New-ScheduledTaskPrincipal -UserId "$env:USERDOMAIN\$env:USERNAME" -LogonType Interactive -RunLevel Highest
        $set = New-ScheduledTaskSettingsSet -AllowStartIfOnBatteries -DontStopIfGoingOnBatteries -ExecutionTimeLimit ([TimeSpan]::Zero)
        Register-ScheduledTask -TaskName $TaskName -Action $act -Trigger $trg -Principal $prc -Settings $set -Description 'Ouvre PC Boost à l''ouverture de session' | Out-Null
        Log-UI 'Démarrage automatique activé (mode administrateur)'
    } elseif ($on) { New-Shortcut $StartupLnk $ExeTarget; Log-UI 'Démarrage automatique activé' }
    else { Log-UI 'Démarrage automatique désactivé' }
    Refresh-StartupUi
}
$script:startupLoading = $false
$ui.ChkStartup.Add_Click({ if (-not $script:startupLoading) { Set-Startup ([bool]$ui.ChkStartup.IsChecked) ([bool]$ui.ChkStartupAdmin.IsChecked) } })
$ui.ChkStartupAdmin.Add_Click({ if (-not $script:startupLoading) { Set-Startup ([bool]$ui.ChkStartup.IsChecked) ([bool]$ui.ChkStartupAdmin.IsChecked) } })
Refresh-StartupUi

# ================================================================ Mise a jour lente des pages (toutes les 2 s)
function Update-SlowPages($f, $sl, $s, $lhm, $refT) {
    Load-DiskDrives $sl.Disks
    $note = @()
    $lhmOk = ($lhm -and $lhm.State -eq 'ok')
    if ($lhmOk -and $null -ne $lhm.CpuTemp) { $note += 'Processeur : lu directement sur son capteur grâce à LibreHardwareMonitor et au pilote PawnIO.' }
    elseif ($sl.TempSrc) { $note += "Processeur : lu via $($sl.TempSrc)." }
    elseif (-not $script:lhmAvailable) { $note += 'Processeur : Windows ne transmet pas ce capteur sur ce modèle. Installer le module de capteurs depuis la page Paramètres.' }
    elseif (-not $sync.IsAdmin) { $note += 'Processeur : cliquer sur « Passer en administrateur » (en haut à droite) pour afficher la température du processeur.' }
    elseif ($lhm -and $lhm.State -eq 'error') { $note += "Processeur : erreur de lecture ($($lhm.Error))." }
    elseif ($lhmOk) { $note += 'Processeur : le capteur ne répond pas. Installer le pilote PawnIO (bouton dans Paramètres), puis relancer PC Boost.' }
    else { $note += 'Processeur : lecture du capteur en cours…' }
    if ($null -ne $f.GpuTemp) { $note += 'Puce graphique AMD : lue directement dans le pilote AMD Radeon.' }
    if ($lhmOk -and @($lhm.Gpus).Count) { $note += 'Cartes graphiques : ' + ((@($lhm.Gpus) | ForEach-Object { $_.Name }) -join ', ') + ' (LibreHardwareMonitor).' }
    if ($lhmOk -and $sync.IsAdmin) { $note += ("Carte mère : {0} capteur(s) de température, {1} ventilateur(s) détecté(s)." -f @($lhm.Board).Count, @($lhm.Fans).Count) }
    if (-not $sync.IsAdmin) { $note += 'Disques : la température des disques s''affiche en mode administrateur.' }
    $ui.TempNote.Text = $note -join "`n`n"

    $adv = @()
    $ramPct = ($f.RamTotal - $f.RamFree) / $f.RamTotal * 100
    if ($null -ne $script:cpuT -and $script:cpuT -ge $Settings.AlertTemp) { $adv += ("Processeur très chaud ({0:N1} °C). Vérifier que les aérations ne sont pas obstruées et que le PC repose sur une surface dure." -f $script:cpuT) }
    if ($null -ne $script:gpuT -and $script:gpuT -ge $Settings.AlertTemp) { $adv += ("Carte graphique très chaude ({0:N1} °C). Vérifier la ventilation du boîtier ou baisser les réglages graphiques du jeu." -f $script:gpuT) }
    if ($ramPct -ge 85) { $adv += 'La mémoire est presque pleine. Fermer des programmes ou utiliser l''économiseur de mémoire (page Optimisation).' }
    if ($sl.Uptime.TotalDays -ge 3) { $adv += ("Le PC est allumé depuis {0} jours. Un redémarrage le rendra plus fluide." -f [int]$sl.Uptime.TotalDays) }
    $c = $sl.Disks | Where-Object { $_.Letter -eq 'C:' }
    if ($c -and $c.UsedPct -ge 85) { $adv += ("Le disque C: est rempli à {0:N0} %. Un nettoyage est conseillé." -f $c.UsedPct) }
    if ($f.HasBat -and $s.BatDesign -and $sl.BatFull -and ($sl.BatFull / $s.BatDesign) -lt 0.6) { $adv += 'La batterie a perdu plus de 40 % de sa capacité d''origine.' }
    if (-not $adv.Count) { $adv += 'Aucun problème détecté.' }
    $ui.Advice.Text = ($adv | ForEach-Object { "•  $_" }) -join "`n`n"

    if ($ui.PageProc.Visibility -eq 'Visible' -and -not $ui.ProcList.IsMouseOver) {
        $selName = if ($ui.ProcList.SelectedItem) { $ui.ProcList.SelectedItem.Name } else { $null }
        $ui.ProcList.ItemsSource = $sl.Procs
        if ($selName) { $ui.ProcList.SelectedItem = $sl.Procs | Where-Object Name -eq $selName | Select-Object -First 1 }
    }
    if ($ui.PageSys.Visibility -eq 'Visible' -or -not $script:sysRows) { Build-SysInfo }
    if ($ui.PageSettings.Visibility -eq 'Visible') { Refresh-LhmUi }
}
