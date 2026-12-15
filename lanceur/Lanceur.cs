// PC Boost - lanceur .exe
// Contient tous les fichiers de l'application (scripts, mise en page, logo) en ressources.
// Au demarrage : se copie dans %LOCALAPPDATA%\PC Boost\PCBoost.exe, extrait les fichiers dans
// %LOCALAPPDATA%\PC Boost\app, puis lance PCBoost.ps1 sans fenetre de console.
// Compile par outils\construire.ps1 avec le compilateur C# fourni par Windows.

using System;
using System.Diagnostics;
using System.IO;
using System.Reflection;
using System.Windows.Forms;

static class Lanceur
{
    static bool Identiques(byte[] a, byte[] b)
    {
        if (a.Length != b.Length) return false;
        for (int i = 0; i < a.Length; i++) if (a[i] != b[i]) return false;
        return true;
    }

    [STAThread]
    static int Main()
    {
        try
        {
            string data = Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData), "PC Boost");
            string app = Path.Combine(data, "app");
            Directory.CreateDirectory(app);

            Assembly asm = Assembly.GetExecutingAssembly();
            foreach (string name in asm.GetManifestResourceNames())
            {
                string dest = Path.Combine(app, name.Replace('/', Path.DirectorySeparatorChar));
                Directory.CreateDirectory(Path.GetDirectoryName(dest));
                byte[] contenu;
                using (Stream src = asm.GetManifestResourceStream(name))
                using (MemoryStream ms = new MemoryStream()) { src.CopyTo(ms); contenu = ms.ToArray(); }
                // Fichier deja a jour : rien a faire. Fichier utilise par une autre fenetre PC Boost : on garde l'existant.
                try
                {
                    if (File.Exists(dest) && new FileInfo(dest).Length == contenu.Length && Identiques(File.ReadAllBytes(dest), contenu)) continue;
                    File.WriteAllBytes(dest, contenu);
                }
                catch (IOException) { }
                catch (UnauthorizedAccessException) { }
            }

            // Copie de l'exe dans le dossier de donnees : emplacement fixe pour le menu Demarrer et le demarrage automatique
            string installed = Path.Combine(data, "PCBoost.exe");
            if (!string.Equals(Path.GetFullPath(asm.Location), Path.GetFullPath(installed), StringComparison.OrdinalIgnoreCase))
            {
                try { File.Copy(asm.Location, installed, true); } catch { }
            }

            string exeDir = Path.GetDirectoryName(asm.Location).TrimEnd('\\');
            string ps = Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.System), @"WindowsPowerShell\v1.0\powershell.exe");
            string script = Path.Combine(app, "PCBoost.ps1");
            ProcessStartInfo psi = new ProcessStartInfo(ps,
                "-NoProfile -STA -ExecutionPolicy Bypass -WindowStyle Hidden -File \"" + script + "\" -DataDir \"" + data + "\" -ExeDir \"" + exeDir + "\"");
            psi.UseShellExecute = false;
            psi.CreateNoWindow = true;
            psi.WorkingDirectory = app;
            Process.Start(psi);
            return 0;
        }
        catch (Exception e)
        {
            MessageBox.Show("PC Boost n'a pas pu démarrer.\n\n" + e.Message, "PC Boost", MessageBoxButtons.OK, MessageBoxIcon.Error);
            return 1;
        }
    }
}
