# PC Boost - outils : programmes au demarrage, espace disque, rapport a envoyer, mises a jour automatiques
# Ce fichier est charge par PCBoost.ps1 (apres PCBoost_jeu.ps1).

# ================================================================ Programmes au demarrage
$ApprovedRoot = 'Software\Microsoft\Windows\CurrentVersion\Explorer\StartupApproved'
$StartupSources = @(
    @{ Hive = 'HKCU'; Key = 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Run'; Approved = "HKCU:\$ApprovedRoot\Run"; Admin = $false }
    @{ Hive = 'HKLM'; Key = 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Run'; Approved = "HKLM:\$ApprovedRoot\Run"; Admin = $true }
    @{ Hive = 'HKLM'; Key = 'HKLM:\SOFTWARE\WOW6432Node\Microsoft\Windows\CurrentVersion\Run'; Approved = "HKLM:\$ApprovedRoot\Run32"; Admin = $true }
    @{ Hive = 'HKCU'; Folder = [Environment]::GetFolderPath('Startup'); Approved = "HKCU:\$ApprovedRoot\StartupFolder"; Admin = $false }
    @{ Hive = 'HKLM'; Folder = [Environment]::GetFolderPath('CommonStartup'); Approved = "HKLM:\$ApprovedRoot\StartupFolder"; Admin = $true }
)
$script:startupRows = @{}
function Get-ExeFromCommand([string]$cmd) {
    $c = [Environment]::ExpandEnvironmentVariables($cmd.Trim())
    if ($c.StartsWith('"')) { return $c.Substring(1, $c.IndexOf('"', 1) - 1) }
    $i = $c.ToLower().IndexOf('.exe'); if ($i -gt 0) { return $c.Substring(0, $i + 4) }
    return ($c -split ' ')[0]
}
function Refresh-Startup {
    $rows = @(); $i = 0
    $byPath = @{}; foreach ($p in Get-Process) { if ($p.Path) { $byPath[$p.Path.ToLower()] = [double]$byPath[$p.Path.ToLower()] + $p.WorkingSet64 } }
    foreach ($src in $StartupSources) {
        $entries = @()
        if ($src.Key) {
            $k = Get-Item $src.Key -ErrorAction SilentlyContinue
            if ($k) { foreach ($n in $k.GetValueNames()) { if ($n) { $entries += @{ Name = $n; Cmd = "$($k.GetValue($n))" } } } }
        } elseif ($src.Folder -and (Test-Path $src.Folder)) {
            $ws = New-Object -ComObject WScript.Shell
            foreach ($f in Get-ChildItem $src.Folder -File | Where-Object { $_.Name -ne 'desktop.ini' }) {
                $target = $f.FullName; if ($f.Extension -eq '.lnk') { $target = $ws.CreateShortcut($f.FullName).TargetPath }
                $entries += @{ Name = $f.Name; Cmd = $target; Display = $f.BaseName }
            }
        }
        foreach ($en in $entries) {
            $i++
            $appr = (Get-ItemProperty $src.Approved -ErrorAction SilentlyContinue).($en.Name)
            $enabled = (-not $appr) -or (($appr[0] -band 1) -eq 0)
            $exe = Get-ExeFromCommand $en.Cmd
            $vi = if ($exe -and (Test-Path $exe)) { (Get-Item $exe).VersionInfo } else { $null }
            $ram = [double]$byPath[("$exe").ToLower()]
            $row = [pscustomobject]@{
                Id = "$i"; Name = $(if ($en.Display) { $en.Display } else { $en.Name })
                Detail = $(if ($vi -and $vi.FileDescription) { "$($vi.FileDescription) · $exe" } else { $exe })
                Publisher = $(if ($vi -and $vi.CompanyName) { $vi.CompanyName } else { 'Inconnu' })
                Ram = $(if ($ram -gt 0) { "{0:N0} Mo" -f ($ram / 1MB) } else { 'non lancé' })
                Enabled = $enabled; CanEdit = ((-not $src.Admin) -or $IsAdmin)
                Approved = $src.Approved; ValueName = $en.Name
            }
            $script:startupRows["$i"] = $row; $rows += $row
        }
    }
    $ui.StartupList.ItemsSource = @($rows | Sort-Object @{ e = { -not $_.Enabled } }, Name)
    $on = @($rows | Where-Object Enabled).Count
    $ui.StartupNote2.Text = "$on programme(s) actif(s) sur $($rows.Count)." + $(if (-not $IsAdmin) { ' Les programmes installés pour tous les utilisateurs se modifient en mode administrateur.' } else { '' })
}
function Set-StartupItem($id, [bool]$enable) {
    $r = $script:startupRows["$id"]; if (-not $r) { return }
    try {
        if (-not (Test-Path $r.Approved)) { New-Item $r.Approved -Force | Out-Null }
        # Meme format que le Gestionnaire des taches : 02 = actif, 03 + date = desactive
        $bytes = New-Object byte[] 12
        if ($enable) { $bytes[0] = 2 } else { $bytes[0] = 3; [BitConverter]::GetBytes([DateTime]::Now.ToFileTime()).CopyTo($bytes, 4) }
        Set-ItemProperty $r.Approved -Name $r.ValueName -Value $bytes -Type Binary -ErrorAction Stop
        Log-UI ("Démarrage : {0} {1}" -f $r.Name, $(if ($enable) { 'activé' } else { 'désactivé' }))
    } catch { [void][System.Windows.MessageBox]::Show("Modification impossible : $($_.Exception.Message)", 'PC Boost') }
    Refresh-Startup
}
$ui.StartupList.AddHandler([System.Windows.Controls.Primitives.ButtonBase]::ClickEvent, [System.Windows.RoutedEventHandler] {
        param($s, $e)
        $cb = $e.OriginalSource
        if ($cb -is [System.Windows.Controls.CheckBox]) { Set-StartupItem $cb.Tag ([bool]$cb.IsChecked) }
    })
$ui.BtnStartupRefresh.Add_Click({ Refresh-Startup })

# ================================================================ Analyse de l'espace disque
$script:scanRun = $false; $script:scanUsed = 1
function Load-ScanDrives($disks) {
    if ($ui.ScanDrivePanel.Children.Count -or -not $disks) { return }
    $first = $true
    foreach ($dk in $disks) {
        $b = New-Object System.Windows.Controls.Button; $b.Style = $win.FindResource('Secondary')
        $b.Content = ("{0} {1} · {2:N0} Go utilisés" -f $dk.Letter, $dk.Type, ($dk.SizeGB - $dk.FreeGB)).Replace('  ', ' '); $b.DataContext = $dk.Letter
        if ($first) { $b.Tag = 'sel'; $first = $false }
        $b.Add_Click({ param($sender) if (-not $script:scanRun) { Select-Seg $ui.ScanDrivePanel $sender } })
        [void]$ui.ScanDrivePanel.Children.Add($b)
    }
}
$ui.BtnScan.Add_Click({
        if ($script:scanRun) { [PcbScan]::Stop(); return }
        $sel = $ui.ScanDrivePanel.Children | Where-Object { $_.Tag -eq 'sel' } | Select-Object -First 1
        if (-not $sel) { return }
        $letter = "$($sel.DataContext)"
        $dk = $sync.Slow.Disks | Where-Object { $_.Letter -eq $letter } | Select-Object -First 1
        $script:scanUsed = [math]::Max(1, ($dk.SizeGB - $dk.FreeGB) * 1GB)
        $script:scanRoot = "$letter\"
        [PcbScan]::Start($script:scanRoot); $script:scanRun = $true
        Set-RunButton $ui.BtnScan $true ''
        $ui.ScanDirs.ItemsSource = $null; $ui.ScanFiles.ItemsSource = $null
        Log-UI "Analyse de l'espace disque de $letter"
    })
function Fmt-Size([double]$b) { if ($b -ge 1GB) { "{0:N1} Go" -f ($b / 1GB) } else { "{0:N0} Mo" -f ($b / 1MB) } }
function Update-Scan {
    if (-not $script:scanRun) { return }
    $ui.ScanStatus.Text = ("Analyse en cours · {0:N0} fichiers · {1} · {2}" -f [PcbScan]::Files, (Fmt-Size ([PcbScan]::Bytes)), [PcbScan]::Current)
    $ui.ScanBar.Value = [math]::Min([double]100, [PcbScan]::Bytes / $script:scanUsed * 100)
    if (-not [PcbScan]::Done) { return }
    $script:scanRun = $false
    Set-RunButton $ui.BtnScan $false 'ANALYSER'
    $ui.ScanBar.Value = 100
    $ui.ScanStatus.Text = ("Analyse terminée : {0:N0} fichiers, {1} analysés." -f [PcbScan]::Files, (Fmt-Size ([PcbScan]::Bytes)))
    # Dossiers : les plus gros dossiers « utiles », hors dossiers de Windows et des programmes
    $sizes = @{}; $depths = @{}
    foreach ($kv in [PcbScan]::GetDirs()) { $sizes[$kv.Key] = $kv.Value }
    foreach ($kv in [PcbScan]::GetDepths()) { $depths[$kv.Key] = $kv.Value }
    $sys = '^[A-Z]:\\(Windows|Program Files|Program Files \(x86\)|ProgramData|\$Recycle\.Bin|System Volume Information|Recovery)(\\|$)'
    $biggestChild = @{}
    foreach ($p in $sizes.Keys) { $par = Split-Path $p -Parent; if ($sizes.ContainsKey($par) -and $sizes[$p] -gt [double]$biggestChild[$par]) { $biggestChild[$par] = $sizes[$p] } }
    $cands = foreach ($p in $sizes.Keys) {
        $s = $sizes[$p]
        if ($s -lt 200MB -or $p -match $sys -or $depths[$p] -lt 2) { continue }
        if ([double]$biggestChild[$p] -gt $s * 0.5) { continue }   # un sous-dossier fait plus de la moitie : on montre plutot celui-la
        [pscustomobject]@{ Path = $p; Size = $s }
    }
    $top = @($cands | Sort-Object Size -Descending | Select-Object -First 15)
    $max = if ($top.Count) { $top[0].Size } else { 1 }
    $ui.ScanDirs.ItemsSource = @($top | ForEach-Object { [pscustomobject]@{ Name = $_.Path; Path = $_.Path; Size = (Fmt-Size $_.Size); Pct = $_.Size / $max * 100 } })
    $ui.ScanFiles.ItemsSource = @([PcbScan]::GetBig() | Where-Object { $_.Key -notmatch '\\(pagefile|hiberfil|swapfile)\.sys$' -and $_.Key -notmatch $sys } | Select-Object -First 25 | ForEach-Object {
            [pscustomobject]@{ Name = (Split-Path $_.Key -Leaf); Folder = (Split-Path $_.Key -Parent); Path = $_.Key; Size = (Fmt-Size $_.Value) }
        })
    Log-UI 'Analyse de l''espace disque terminée'
}
$openHandler = [System.Windows.RoutedEventHandler] {
    param($s, $e)
    $b = $e.OriginalSource
    if ($b -is [System.Windows.Controls.Button] -and $b.Tag) { Start-Process explorer.exe "/select,`"$($b.Tag)`"" }
}
$ui.ScanDirs.AddHandler([System.Windows.Controls.Primitives.ButtonBase]::ClickEvent, $openHandler)
$ui.ScanFiles.AddHandler([System.Windows.Controls.Primitives.ButtonBase]::ClickEvent, $openHandler)

# ================================================================ Rapport a envoyer
function New-Report {
    Build-SysInfo
    $L = New-Object 'System.Collections.Generic.List[string]'
    $L.Add("RAPPORT PC BOOST $AppVersion - $(Get-Date -Format 'dd/MM/yyyy HH:mm')")
    $L.Add("Mode administrateur : $(if ($IsAdmin) { 'oui' } else { 'non' }) · module de capteurs : $(if ($script:lhmAvailable) { 'installé' } else { 'absent' }) · module FPS : $(if (Test-Path $FpsExe) { 'installé' } else { 'absent' })")
    $L.Add('')
    foreach ($r in $script:sysRows) { if ($r.V) { $L.Add("  $($r.K) : $($r.V)") } else { $L.Add(''); $L.Add("[$($r.K)]") } }
    $L.Add(''); $L.Add('[CAPTEURS]  actuel / minimum / maximum')
    foreach ($g in $GroupOrder) {
        foreach ($s in @($Sensors.Values | Where-Object { $_.Group -eq $g })) { $L.Add(("  {0} · {1} : {2} / {3} / {4}" -f $g, $s.Name, (Fmt-Val $s.Cur $s), (Fmt-Val $s.Min $s), (Fmt-Val $s.Max $s))) }
    }
    $L.Add(''); $L.Add('[TESTS RÉCENTS]'); foreach ($h in @($History | Select-Object -First 15)) { $L.Add("  $($h.Date) · $($h.Test) · $($h.Result)") }
    $L.Add(''); $L.Add('[SESSIONS DE JEU RÉCENTES]'); foreach ($h in @($Sessions | Select-Object -First 10)) { $L.Add("  $($h.Date) · $($h.Game) · $($h.Duration) · $($h.Summary)") }
    $j = Join-Path $LogDir 'capteurs-journal.txt'
    $L.Add(''); $L.Add('[JOURNAL DU MODULE DE CAPTEURS]'); if (Test-Path $j) { foreach ($x in Get-Content $j -Encoding UTF8) { $L.Add("  $x") } } else { $L.Add('  (aucun)') }
    $L.Add(''); $L.Add('[ERREURS INTERNES RÉCENTES]')
    foreach ($er in @($Error | Select-Object -First 25)) { $L.Add("  $($er.ToString()) (ligne $($er.InvocationInfo.ScriptLineNumber))") }
    $L.Add(''); $L.Add('[JOURNAL DE L''APPLICATION]'); foreach ($x in ($ui.LogBox.Text -split "`r?`n" | Select-Object -Last 40)) { if ($x) { $L.Add("  $x") } }
    $file = Join-Path ([Environment]::GetFolderPath('Desktop')) ("Rapport PC Boost {0:yyyy-MM-dd HH'h'mm}.txt" -f (Get-Date))
    [IO.File]::WriteAllLines($file, $L, (New-Object Text.UTF8Encoding $true))
    Start-Process explorer.exe "/select,`"$file`""
    Log-UI "Rapport enregistré sur le Bureau : $(Split-Path $file -Leaf)"
}
$ui.BtnReport.Add_Click({ New-Report })

# ================================================================ Mises a jour automatiques (page Releases de GitHub)
$UpdateRepo = 'Jules-Letay/pc-boost'
$sync.Update = $null; $script:updateShown = $false
$UpdateCheck = {
    $ErrorActionPreference = 'SilentlyContinue'
    try {
        [Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::SystemDefault
        $r = Invoke-RestMethod "https://api.github.com/repos/$($sync.UpdateRepo)/releases/latest" -Headers @{ 'User-Agent' = 'PCBoost' } -TimeoutSec 15 -ErrorAction Stop
        $a = $r.assets | Where-Object { $_.name -eq 'PCBoost-Setup.exe' } | Select-Object -First 1
        $sync.Update = @{ Ok = $true; Version = ("$($r.tag_name)").TrimStart('v'); Url = $a.browser_download_url; Digest = "$($a.digest)"; Notes = "$($r.body)" }
    } catch { $sync.Update = @{ Ok = $false; Error = "$($_.Exception.Message)" } }
}
$sync.UpdateRepo = $UpdateRepo
function Start-UpdateCheck { $sync.Update = $null; $script:updateShown = $false; Start-Collector $UpdateCheck }
function Update-UpdateUi {
    $u = $sync.Update
    if (-not $u -or $script:updateShown) { return }
    $script:updateShown = $true
    if (-not $u.Ok) { $ui.UpdateNote.Text = "Vérification impossible : $($u.Error)"; return }
    $newer = $false; try { $newer = [version]$u.Version -gt [version]$AppVersion } catch { }
    if ($newer -and $u.Url) {
        $ui.UpdateTxt.Text = "VERSION $($u.Version) DISPONIBLE"; $ui.UpdateBanner.Visibility = 'Visible'
        $ui.UpdateNote.Text = "La version $($u.Version) est disponible (version actuelle : $AppVersion)."
        Show-Notif "PC Boost $($u.Version) est disponible" 'Cliquer sur « Installer » en haut de la fenêtre PC Boost pour mettre à jour.'
    } else { $ui.UpdateNote.Text = "PC Boost est à jour (version $AppVersion)." }
}
$ui.BtnCheckUpdate.Add_Click({ $ui.UpdateNote.Text = 'Recherche en cours…'; Start-UpdateCheck })
$ui.BtnUpdate.Add_Click({
        $u = $sync.Update; if (-not $u -or -not $u.Url) { return }
        $r = [System.Windows.MessageBox]::Show("Installer PC Boost $($u.Version) ?`nPC Boost va se fermer, Windows va demander l'autorisation, puis la nouvelle version s'ouvrira. Les réglages sont conservés.", 'PC Boost', 'YesNo', 'Question')
        if ($r -ne 'Yes') { return }
        $ui.BtnUpdate.IsEnabled = $false; $ui.UpdateTxt.Text = 'TÉLÉCHARGEMENT…'
        $sync.UpdateUrl = $u.Url; $sync.UpdateDigest = $u.Digest; $sync.UpdateFile = $null
        Start-Action 'Get-UpdateFile'
        $script:updateWait = $true
    })
function Update-UpdateDownload {
    if (-not $script:updateWait -or $sync.Busy) { return }
    $script:updateWait = $false
    if (-not $sync.UpdateFile) { $ui.UpdateTxt.Text = 'ÉCHEC DU TÉLÉCHARGEMENT'; $ui.BtnUpdate.IsEnabled = $true; return }
    try {
        Start-Process $sync.UpdateFile -ArgumentList '/update' -Verb RunAs -ErrorAction Stop
        $script:quitting = $true; $win.Close()
    } catch { $ui.UpdateTxt.Text = 'MISE À JOUR ANNULÉE'; $ui.BtnUpdate.IsEnabled = $true }
}
if ($Settings.Updates) { Start-UpdateCheck }
