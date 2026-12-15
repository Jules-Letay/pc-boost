// PC Boost - installateur et desinstallateur (PCBoost-Setup.exe)
// Installe PC Boost pour l'utilisateur courant dans %LOCALAPPDATA%\PC Boost, cree les raccourcis,
// telecharge le module de capteurs (LibreHardwareMonitor) et le pilote PawnIO depuis leurs pages officielles
// (empreintes SHA-256 verifiees), et peut ouvrir PC Boost en administrateur a chaque ouverture de session.
// Desinstallation : PCBoost-Setup.exe /uninstall (lance depuis Parametres Windows > Applications).

using System;
using System.Diagnostics;
using System.Drawing;
using System.IO;
using System.IO.Compression;
using System.Management;
using System.Net;
using System.Reflection;
using System.Security.Cryptography;
using System.Security.Principal;
using System.Text;
using System.Threading;
using System.Windows.Forms;
using Microsoft.Win32;

static class Programme
{
    [STAThread]
    static void Main(string[] args)
    {
        Application.EnableVisualStyles();
        Application.SetCompatibleTextRenderingDefault(false);
        string mode = args.Length > 0 ? args[0].ToLowerInvariant() : "";
        if (mode == "/uninstall") Installation.Desinstaller();
        else if (mode == "/update") Application.Run(new FenetreMiseAJour());
        else Application.Run(new FenetreInstallation());
    }
}

static class Installation
{
    public const string Nom = "PC Boost";
    public const string Editeur = "Jules Letay";
    public const string Tache = "PC Boost";
    public const string CleDesinstall = @"Software\Microsoft\Windows\CurrentVersion\Uninstall\PCBoost";

    const string UrlLhm = "https://github.com/LibreHardwareMonitor/LibreHardwareMonitor/releases/download/v0.9.6/LibreHardwareMonitor.zip";
    const string ShaLhm = "086d9f1b5a99e643edc2cfaaac16051685b551e4c5ac0b32a57c58c0e529c001";
    const string UrlPawn = "https://github.com/namazso/PawnIO.Setup/releases/download/2.2.0/PawnIO_setup.exe";
    const string ShaPawn = "1f519a22e47187f70a1379a48ca604981c4fcf694f4e65b734aaa74a9fba3032";
    const string UrlFps = "https://github.com/GameTechDev/PresentMon/releases/download/v2.6.0/PresentMon-2.6.0-x64.exe";
    const string ShaFps = "b2a706bc6ad475749e3b7e3409263aa1e6906d45bdcf993f6dbc0f660188f1af";

    // Mise a jour : memes options que l'installation existante, sans poser de question
    public static void MettreAJour(Action<string, int> etape)
    {
        // Capteurs deja choisis (dossier present) ou pilote PawnIO installe : on (re)installe les modules manquants
        bool capteurs = Directory.Exists(Path.Combine(Dossier, "Capteurs")) || PawnIoInstalle();
        bool demarrage = Executer("schtasks.exe", "/Query /TN \"" + Tache + "\"") == 0;
        bool bureau = File.Exists(LnkBureau);
        Installer(capteurs, demarrage, bureau, etape);
    }

    public static string Dossier { get { return Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData), Nom); } }
    public static string Exe { get { return Path.Combine(Dossier, "PCBoost.exe"); } }
    static string LnkMenu { get { return Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.Programs), Nom + ".lnk"); } }
    static string LnkBureau { get { return Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.DesktopDirectory), Nom + ".lnk"); } }
    static string LnkDemarrage { get { return Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.Startup), Nom + ".lnk"); } }

    public static string Version
    {
        get { Version v = Assembly.GetExecutingAssembly().GetName().Version; return v.Major + "." + v.Minor + "." + v.Build; }
    }

    // ------------------------------------------------------------ Installation
    public static void Installer(bool capteurs, bool demarrage, bool bureau, Action<string, int> etape)
    {
        etape("Fermeture de PC Boost s'il est ouvert…", 5);
        FermerPcBoost();

        etape("Copie de PC Boost…", 15);
        Directory.CreateDirectory(Dossier);
        using (Stream s = Assembly.GetExecutingAssembly().GetManifestResourceStream("PCBoost.exe"))
        using (FileStream f = File.Create(Exe)) { s.CopyTo(f); }
        string setupCopie = Path.Combine(Dossier, "PCBoost-Setup.exe");
        string moi = Assembly.GetExecutingAssembly().Location;
        if (!string.Equals(Path.GetFullPath(moi), Path.GetFullPath(setupCopie), StringComparison.OrdinalIgnoreCase))
            File.Copy(moi, setupCopie, true);

        etape("Création des raccourcis…", 25);
        CreerRaccourci(LnkMenu, Exe);
        if (bureau) CreerRaccourci(LnkBureau, Exe); else Supprimer(LnkBureau);

        if (capteurs)
        {
            string dossierCapteurs = Path.Combine(Dossier, "Capteurs");
            if (!File.Exists(Path.Combine(dossierCapteurs, "LibreHardwareMonitorLib.dll")))
            {
                etape("Téléchargement du module de capteurs (6 Mo)…", 35);
                string zip = Path.Combine(Path.GetTempPath(), "pcboost_lhm_" + Guid.NewGuid().ToString("N") + ".zip");
                try
                {
                    Telecharger(UrlLhm, zip, ShaLhm);
                    etape("Installation du module de capteurs…", 55);
                    if (Directory.Exists(dossierCapteurs)) Directory.Delete(dossierCapteurs, true);
                    ZipFile.ExtractToDirectory(zip, dossierCapteurs);
                }
                finally { Supprimer(zip); }
            }
            if (!PawnIoInstalle())
            {
                etape("Téléchargement du pilote PawnIO (3 Mo)…", 65);
                string setup = Path.Combine(Path.GetTempPath(), "PawnIO_setup_" + Guid.NewGuid().ToString("N") + ".exe");
                try
                {
                    Telecharger(UrlPawn, setup, ShaPawn);
                    etape("Installation du pilote PawnIO…", 75);
                    using (Process p = Process.Start(new ProcessStartInfo(setup, "-install -silent") { UseShellExecute = false }))
                    {
                        p.WaitForExit(120000);
                    }
                }
                finally { Supprimer(setup); }
                if (!PawnIoInstalle()) throw new Exception("Le pilote PawnIO n'a pas pu être installé. PC Boost fonctionnera sans la température du processeur.");
            }
            string fps = Path.Combine(Dossier, @"Modules\PresentMon-2.6.0-x64.exe");
            if (!File.Exists(fps))
            {
                etape("Téléchargement du module FPS (PresentMon, 1 Mo)…", 80);
                Directory.CreateDirectory(Path.GetDirectoryName(fps));
                try { Telecharger(UrlFps, fps, ShaFps); } catch { Supprimer(fps); }
            }
        }

        etape("Réglage du démarrage automatique…", 85);
        Supprimer(LnkDemarrage);
        Executer("schtasks.exe", "/Delete /TN \"" + Tache + "\" /F");
        if (demarrage) CreerTache();

        etape("Enregistrement dans les applications Windows…", 95);
        using (RegistryKey k = Registry.CurrentUser.CreateSubKey(CleDesinstall))
        {
            k.SetValue("DisplayName", Nom);
            k.SetValue("DisplayVersion", Version);
            k.SetValue("Publisher", Editeur);
            k.SetValue("DisplayIcon", Exe + ",0");
            k.SetValue("InstallLocation", Dossier);
            k.SetValue("UninstallString", "\"" + setupCopie + "\" /uninstall");
            k.SetValue("URLInfoAbout", "https://github.com/Jules-Letay/pc-boost");
            k.SetValue("EstimatedSize", 12000, RegistryValueKind.DWord);
            k.SetValue("NoModify", 1, RegistryValueKind.DWord);
            k.SetValue("NoRepair", 1, RegistryValueKind.DWord);
        }
        etape("Installation terminée.", 100);
    }

    // ------------------------------------------------------------ Desinstallation
    public static void Desinstaller()
    {
        if (MessageBox.Show("Désinstaller PC Boost ?", Nom, MessageBoxButtons.YesNo, MessageBoxIcon.Question) != DialogResult.Yes) return;
        bool donnees = MessageBox.Show("Supprimer aussi les réglages et l'historique des tests ?", Nom, MessageBoxButtons.YesNo, MessageBoxIcon.Question) == DialogResult.Yes;
        try
        {
            FermerPcBoost();
            Executer("schtasks.exe", "/Delete /TN \"" + Tache + "\" /F");
            Supprimer(LnkMenu); Supprimer(LnkBureau); Supprimer(LnkDemarrage);
            Registry.CurrentUser.DeleteSubKeyTree(CleDesinstall, false);
            Supprimer(Exe);
            SupprimerDossier(Path.Combine(Dossier, "app"));
            SupprimerDossier(Path.Combine(Dossier, "Capteurs"));
            SupprimerDossier(Path.Combine(Dossier, "Modules"));
            if (donnees) { Supprimer(Path.Combine(Dossier, "parametres.json")); SupprimerDossier(Path.Combine(Dossier, "Journaux")); }
            // L'installateur ne peut pas se supprimer lui-meme pendant qu'il tourne : suppression differee
            string cmd = "/c timeout /t 3 /nobreak >nul & del /f /q \"" + Path.Combine(Dossier, "PCBoost-Setup.exe") + "\"";
            if (donnees) cmd += " & rmdir /s /q \"" + Dossier + "\"";
            Process.Start(new ProcessStartInfo("cmd.exe", cmd) { CreateNoWindow = true, UseShellExecute = false });
            MessageBox.Show("PC Boost a été désinstallé.\n\nLe pilote PawnIO reste installé car d'autres logiciels peuvent l'utiliser. Il peut être retiré depuis Paramètres Windows > Applications.", Nom, MessageBoxButtons.OK, MessageBoxIcon.Information);
        }
        catch (Exception e) { MessageBox.Show("La désinstallation n'a pas pu aller au bout :\n" + e.Message, Nom, MessageBoxButtons.OK, MessageBoxIcon.Error); }
    }

    // ------------------------------------------------------------ Outils
    static void Telecharger(string url, string dest, string sha256)
    {
        // TLS 1.3 si Windows le permet, sinon TLS 1.2 (GitHub refuse les versions plus anciennes)
        try { ServicePointManager.SecurityProtocol = (SecurityProtocolType)12288 | SecurityProtocolType.Tls12; }
        catch (NotSupportedException) { ServicePointManager.SecurityProtocol = SecurityProtocolType.Tls12; }
        try { TelechargerFichier(url, dest); }
        catch (WebException)
        {
            // Certains Windows refusent TLS 1.3 en pratique : nouvel essai en TLS 1.2 seul
            ServicePointManager.SecurityProtocol = SecurityProtocolType.Tls12;
            TelechargerFichier(url, dest);
        }
        string h;
        using (SHA256 sha = SHA256.Create()) using (FileStream f = File.OpenRead(dest)) h = BitConverter.ToString(sha.ComputeHash(f)).Replace("-", "").ToLowerInvariant();
        if (h != sha256) throw new Exception("Le fichier téléchargé ne correspond pas au fichier officiel (" + Path.GetFileName(url) + "). Installation annulée par sécurité.");
    }

    static void TelechargerFichier(string url, string dest)
    {
        using (WebClient wc = new WebClient()) { wc.Headers.Add("User-Agent", "PCBoost-Setup"); wc.DownloadFile(url, dest); }
    }

    public static bool PawnIoInstalle()
    {
        using (RegistryKey k = Registry.LocalMachine.OpenSubKey(@"SYSTEM\CurrentControlSet\Services\PawnIO")) { return k != null; }
    }

    static void FermerPcBoost()
    {
        try
        {
            using (ManagementObjectSearcher s = new ManagementObjectSearcher("SELECT ProcessId, CommandLine FROM Win32_Process WHERE Name='powershell.exe'"))
            {
                foreach (ManagementObject o in s.Get())
                {
                    string cl = Convert.ToString(o["CommandLine"]);
                    if (cl != null && cl.IndexOf(@"PC Boost\app\PCBoost.ps1", StringComparison.OrdinalIgnoreCase) >= 0)
                    {
                        try { Process.GetProcessById(Convert.ToInt32(o["ProcessId"])).Kill(); } catch { }
                    }
                }
            }
            Thread.Sleep(800);
        }
        catch { }
    }

    static void CreerRaccourci(string chemin, string cible)
    {
        Type t = Type.GetTypeFromProgID("WScript.Shell");
        object shell = Activator.CreateInstance(t);
        object lnk = t.InvokeMember("CreateShortcut", BindingFlags.InvokeMethod, null, shell, new object[] { chemin });
        Type lt = lnk.GetType();
        lt.InvokeMember("TargetPath", BindingFlags.SetProperty, null, lnk, new object[] { cible });
        lt.InvokeMember("WorkingDirectory", BindingFlags.SetProperty, null, lnk, new object[] { Path.GetDirectoryName(cible) });
        lt.InvokeMember("IconLocation", BindingFlags.SetProperty, null, lnk, new object[] { cible + ",0" });
        lt.InvokeMember("Description", BindingFlags.SetProperty, null, lnk, new object[] { "Surveillance, tests et optimisation du PC" });
        lt.InvokeMember("Save", BindingFlags.InvokeMethod, null, lnk, null);
    }

    static void CreerTache()
    {
        string user = WindowsIdentity.GetCurrent().Name;
        string xml =
            "<?xml version=\"1.0\" encoding=\"UTF-16\"?>\n" +
            "<Task version=\"1.2\" xmlns=\"http://schemas.microsoft.com/windows/2004/02/mit/task\">\n" +
            "  <RegistrationInfo><Description>Ouvre PC Boost à l'ouverture de session</Description></RegistrationInfo>\n" +
            "  <Triggers><LogonTrigger><Enabled>true</Enabled><UserId>" + Echapper(user) + "</UserId><Delay>PT5S</Delay></LogonTrigger></Triggers>\n" +
            "  <Principals><Principal id=\"Author\"><UserId>" + Echapper(user) + "</UserId><LogonType>InteractiveToken</LogonType><RunLevel>HighestAvailable</RunLevel></Principal></Principals>\n" +
            "  <Settings><MultipleInstancesPolicy>IgnoreNew</MultipleInstancesPolicy><DisallowStartIfOnBatteries>false</DisallowStartIfOnBatteries>" +
            "<StopIfGoingOnBatteries>false</StopIfGoingOnBatteries><ExecutionTimeLimit>PT0S</ExecutionTimeLimit><Priority>7</Priority></Settings>\n" +
            "  <Actions Context=\"Author\"><Exec><Command>" + Echapper(Exe) + "</Command></Exec></Actions>\n" +
            "</Task>";
        string f = Path.Combine(Path.GetTempPath(), "pcboost_tache.xml");
        File.WriteAllText(f, xml, Encoding.Unicode);
        try
        {
            int code = Executer("schtasks.exe", "/Create /TN \"" + Tache + "\" /XML \"" + f + "\" /F");
            if (code != 0) throw new Exception("Le démarrage automatique n'a pas pu être réglé (code " + code + ").");
        }
        finally { Supprimer(f); }
    }

    static string Echapper(string s) { return System.Security.SecurityElement.Escape(s); }

    static int Executer(string exe, string args)
    {
        using (Process p = Process.Start(new ProcessStartInfo(exe, args) { CreateNoWindow = true, UseShellExecute = false }))
        {
            p.WaitForExit(30000);
            return p.ExitCode;
        }
    }

    static void Supprimer(string f) { try { if (File.Exists(f)) File.Delete(f); } catch { } }
    static void SupprimerDossier(string d) { try { if (Directory.Exists(d)) Directory.Delete(d, true); } catch { } }
}

// ------------------------------------------------------------ Petite fenetre de mise a jour (PCBoost-Setup.exe /update)
class FenetreMiseAJour : Form
{
    Label lbl; ProgressBar barre;
    public FenetreMiseAJour()
    {
        Text = "Mise à jour de PC Boost"; FormBorderStyle = FormBorderStyle.FixedDialog; MaximizeBox = false; MinimizeBox = false;
        StartPosition = FormStartPosition.CenterScreen; ClientSize = new Size(420, 110);
        BackColor = ColorTranslator.FromHtml("#12161C"); ForeColor = ColorTranslator.FromHtml("#E7EAEE"); Font = new Font("Segoe UI", 10f);
        using (Stream s = Assembly.GetExecutingAssembly().GetManifestResourceStream("logo.ico")) { if (s != null) Icon = new Icon(s); }
        Controls.Add(new Label { Text = "Mise à jour vers PC Boost " + Installation.Version, Location = new Point(20, 16), AutoSize = true, Font = new Font("Segoe UI Semibold", 11f) });
        lbl = new Label { Text = "Préparation…", Location = new Point(20, 48), Size = new Size(380, 22), ForeColor = ColorTranslator.FromHtml("#8792A2") };
        barre = new ProgressBar { Location = new Point(20, 78), Size = new Size(380, 8) };
        Controls.Add(lbl); Controls.Add(barre);
        Shown += (o, e) =>
        {
            Thread t = new Thread(() =>
            {
                string erreur = null;
                try { Installation.MettreAJour((txt, pct) => BeginInvoke((Action)(() => { lbl.Text = txt; barre.Value = pct; }))); }
                catch (Exception ex) { erreur = ex.Message; }
                BeginInvoke((Action)(() =>
                {
                    if (erreur != null && !File.Exists(Installation.Exe)) MessageBox.Show("La mise à jour n'a pas pu se terminer :\n" + erreur, "PC Boost", MessageBoxButtons.OK, MessageBoxIcon.Error);
                    try { Process.Start(new ProcessStartInfo(Installation.Exe) { UseShellExecute = true }); } catch { }
                    Close();
                }));
            });
            t.IsBackground = true; t.Start();
        };
    }
}

// ------------------------------------------------------------ Fenetre de l'installateur
class FenetreInstallation : Form
{
    static readonly Color Fond = ColorTranslator.FromHtml("#12161C");
    static readonly Color Fond2 = ColorTranslator.FromHtml("#181D25");
    static readonly Color Texte = ColorTranslator.FromHtml("#E7EAEE");
    static readonly Color Gris = ColorTranslator.FromHtml("#8792A2");
    static readonly Color Accent = ColorTranslator.FromHtml("#FF7A1A");

    CheckBox chkCapteurs, chkDemarrage, chkBureau;
    Label lblEtat;
    ProgressBar barre;
    Button btnPrincipal, btnFermer;
    bool termine;

    public FenetreInstallation()
    {
        Text = "Installation de PC Boost";
        FormBorderStyle = FormBorderStyle.FixedDialog; MaximizeBox = false; MinimizeBox = false;
        StartPosition = FormStartPosition.CenterScreen;
        ClientSize = new Size(560, 450);
        BackColor = Fond; ForeColor = Texte;
        Font = new Font("Segoe UI", 10f);
        using (Stream s = Assembly.GetExecutingAssembly().GetManifestResourceStream("logo.ico")) { if (s != null) Icon = new Icon(s); }

        PictureBox logo = new PictureBox { Location = new Point(28, 26), Size = new Size(64, 64), SizeMode = PictureBoxSizeMode.Zoom };
        using (Stream s = Assembly.GetExecutingAssembly().GetManifestResourceStream("logo.png")) { if (s != null) logo.Image = Image.FromStream(s); }
        Controls.Add(logo);

        Label titre = new Label { Text = "PC Boost " + Installation.Version, Location = new Point(108, 30), AutoSize = true, Font = new Font("Segoe UI Semibold", 17f) };
        Label sous = new Label { Text = "Surveillance, tests et optimisation du PC", Location = new Point(110, 64), AutoSize = true, ForeColor = Gris };
        Controls.Add(titre); Controls.Add(sous);

        chkCapteurs = Case("Installer les capteurs de température (recommandé)", 120, true);
        Controls.Add(Note("Module LibreHardwareMonitor et pilote PawnIO, téléchargés depuis leurs pages officielles (environ 10 Mo). Nécessaires pour la température du processeur, des cartes graphiques NVIDIA et Intel, et les ventilateurs.", 146, 60));
        chkDemarrage = Case("Ouvrir PC Boost à chaque démarrage de Windows", 216, true);
        Controls.Add(Note("En mode administrateur, sans demande de confirmation, pour que toutes les températures s'affichent.", 242, 40));
        chkBureau = Case("Créer un raccourci sur le Bureau", 292, true);

        lblEtat = new Label { Text = "Dossier d'installation : " + Installation.Dossier, Location = new Point(28, 334), Size = new Size(504, 40), ForeColor = Gris, Font = new Font("Segoe UI", 9f) };
        barre = new ProgressBar { Location = new Point(28, 376), Size = new Size(504, 6), Visible = false };
        Controls.Add(lblEtat); Controls.Add(barre);

        btnFermer = Bouton("Annuler", false); btnFermer.Location = new Point(300, 394);
        btnFermer.Click += (o, e) => Close();
        btnPrincipal = Bouton("Installer", true); btnPrincipal.Location = new Point(420, 394);
        btnPrincipal.Click += Principal_Click;
        Controls.Add(btnFermer); Controls.Add(btnPrincipal);
        AcceptButton = btnPrincipal;
    }

    CheckBox Case(string texte, int y, bool coche)
    {
        CheckBox c = new CheckBox { Text = texte, Checked = coche, Location = new Point(28, y), AutoSize = true, Font = new Font("Segoe UI Semibold", 10f), FlatStyle = FlatStyle.Flat };
        Controls.Add(c); return c;
    }
    Label Note(string texte, int y, int h) { return new Label { Text = texte, Location = new Point(48, y), Size = new Size(484, h), ForeColor = Gris, Font = new Font("Segoe UI", 9f) }; }
    Button Bouton(string texte, bool principal)
    {
        Button b = new Button { Text = texte, Size = new Size(112, 38), FlatStyle = FlatStyle.Flat, Cursor = Cursors.Hand };
        b.FlatAppearance.BorderColor = principal ? Accent : ColorTranslator.FromHtml("#2E3540");
        b.BackColor = principal ? Accent : Fond2; b.ForeColor = principal ? Fond : Texte;
        if (principal) b.Font = new Font("Segoe UI Semibold", 10f);
        return b;
    }

    void Principal_Click(object sender, EventArgs e)
    {
        if (termine)
        {
            try { Process.Start(new ProcessStartInfo(Installation.Exe) { UseShellExecute = true }); } catch { }
            Close(); return;
        }
        btnPrincipal.Enabled = false; btnFermer.Enabled = false;
        chkCapteurs.Enabled = chkDemarrage.Enabled = chkBureau.Enabled = false;
        barre.Visible = true;
        bool cap = chkCapteurs.Checked, dem = chkDemarrage.Checked, bur = chkBureau.Checked;
        Thread t = new Thread(() =>
        {
            string erreur = null;
            try { Installation.Installer(cap, dem, bur, (txt, pct) => BeginInvoke((Action)(() => { lblEtat.Text = txt; barre.Value = pct; }))); }
            catch (Exception ex) { erreur = ex.Message; }
            BeginInvoke((Action)(() => Fin(erreur)));
        });
        t.IsBackground = true; t.Start();
    }

    void Fin(string erreur)
    {
        btnFermer.Enabled = true; btnFermer.Text = "Fermer";
        if (erreur == null || File.Exists(Installation.Exe))
        {
            termine = true;
            lblEtat.ForeColor = erreur == null ? ColorTranslator.FromHtml("#3DDC84") : ColorTranslator.FromHtml("#FFB020");
            lblEtat.Text = erreur == null ? "PC Boost est installé. Il est disponible dans le menu Démarrer." : "PC Boost est installé, avec une réserve : " + erreur;
            btnPrincipal.Text = "Lancer PC Boost"; btnPrincipal.Size = new Size(150, 38); btnPrincipal.Location = new Point(382, 394);
            btnFermer.Location = new Point(262, 394);
            btnPrincipal.Enabled = true;
        }
        else
        {
            lblEtat.ForeColor = ColorTranslator.FromHtml("#FF4D4F");
            lblEtat.Text = "Échec de l'installation : " + erreur;
        }
    }
}
