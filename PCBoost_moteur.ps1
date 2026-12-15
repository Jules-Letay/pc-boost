# PC Boost - moteur : code natif, collecte des capteurs, actions d'optimisation
# Ce fichier est charge par PCBoost.ps1.

# ---------------------------------------------------------------- Code natif : capteurs AMD + test de stabilite
if (-not ('PcbAdl' -as [type])) {
Add-Type -TypeDefinition @'
using System;
using System.Runtime.InteropServices;
using System.Threading;

public static class PcbAdl {
    public delegate IntPtr AllocCb(int size);
    static AllocCb keep = new AllocCb(Alloc);
    static IntPtr Alloc(int size) { return Marshal.AllocCoTaskMem(size); }
    [DllImport("atiadlxx.dll")] static extern int ADL2_Main_Control_Create(AllocCb cb, int e, out IntPtr ctx);
    [DllImport("atiadlxx.dll")] static extern int ADL2_Adapter_NumberOfAdapters_Get(IntPtr ctx, out int n);
    [DllImport("atiadlxx.dll")] static extern int ADL2_Adapter_Active_Get(IntPtr ctx, int i, out int a);
    [DllImport("atiadlxx.dll")] static extern int ADL2_New_QueryPMLogData_Get(IntPtr ctx, int i, IntPtr d);
    static IntPtr ctx = IntPtr.Zero; static int adapter = -1; static IntPtr buf = IntPtr.Zero;
    const int Size = 4 + 256 * 8;
    public static bool Init() {
        try {
            if (ADL2_Main_Control_Create(keep, 1, out ctx) != 0) return false;
            int n; ADL2_Adapter_NumberOfAdapters_Get(ctx, out n);
            for (int i = 0; i < n; i++) { int a; if (ADL2_Adapter_Active_Get(ctx, i, out a) == 0 && a != 0) { adapter = i; break; } }
            buf = Marshal.AllocHGlobal(Size);
            return adapter >= 0;
        } catch { return false; }
    }
    // Capteur 8 = temperature de la puce graphique (edge)
    public static int Read(int sensor) {
        if (adapter < 0) return -1;
        try {
            for (int k = 0; k < Size; k += 4) Marshal.WriteInt32(buf, k, 0);
            Marshal.WriteInt32(buf, 0, Size);
            if (ADL2_New_QueryPMLogData_Get(ctx, adapter, buf) != 0) return -1;
            if (Marshal.ReadInt32(buf, 4 + sensor * 8) == 0) return -1;
            return Marshal.ReadInt32(buf, 8 + sensor * 8);
        } catch { return -1; }
    }
}

public static class PcbStress {
    public static volatile bool Run;
    public static long Errors;
    public static long Loops;
    static double reference;
    static double Work() {
        double x = 0;
        for (int k = 1; k < 200000; k++) { x += Math.Sqrt(k) * Math.Sin(k) / k; }
        return x;
    }
    public static void Start(int threads) {
        Errors = 0; Loops = 0; reference = Work(); Run = true;
        for (int i = 0; i < threads; i++) {
            Thread t = new Thread(Loop); t.IsBackground = true; t.Priority = ThreadPriority.BelowNormal; t.Start();
        }
    }
    static void Loop() {
        while (Run) {
            double r = Work();
            if (r != reference) Interlocked.Increment(ref Errors);
            Interlocked.Increment(ref Loops);
        }
    }
    public static void Stop() { Run = false; }
}
'@
}

# ---------------------------------------------------------------- Code natif : test memoire, test disque, score processeur
if (-not ('PcbMem' -as [type])) {
Add-Type -TypeDefinition @'
using System;
using System.Runtime.InteropServices;
using System.Threading;
using System.Diagnostics;
using Microsoft.Win32.SafeHandles;

// Test de la memoire : remplit des blocs avec un motif, puis verifie chaque valeur.
public static class PcbMem {
    public static volatile bool Run;
    public static volatile bool Done = true;
    public static long Errors, Passes, AllocatedMB;
    public static double MBps;
    public static string Error = "";
    static Thread th;
    public static void Start(int mb) {
        Errors = 0; Passes = 0; AllocatedMB = 0; MBps = 0; Error = ""; Run = true; Done = false;
        th = new Thread(() => Work(mb)); th.IsBackground = true; th.Priority = ThreadPriority.BelowNormal; th.Start();
    }
    static void Work(int mb) {
        ulong[][] blocks = null;
        try {
            int chunkMB = 32; int n = Math.Max(1, mb / chunkMB);
            blocks = new ulong[n][];
            for (int i = 0; i < n && Run; i++) { blocks[i] = new ulong[chunkMB * 1024 * 1024 / 8]; AllocatedMB += chunkMB; }
            ulong seed = 0x9E3779B97F4A7C15UL;
            while (Run) {
                Stopwatch sw = Stopwatch.StartNew(); long bytes = 0;
                ulong pat = seed * (ulong)(Passes + 1);
                for (int b = 0; b < n && Run; b++) {
                    ulong[] a = blocks[b]; if (a == null) continue;
                    for (int k = 0; k < a.Length; k++) a[k] = ((ulong)k * 0x5851F42D4C957F2DUL) ^ pat ^ (ulong)b;
                    for (int k = 0; k < a.Length; k++) if (a[k] != (((ulong)k * 0x5851F42D4C957F2DUL) ^ pat ^ (ulong)b)) Interlocked.Increment(ref Errors);
                    for (int k = 0; k < a.Length; k++) a[k] = ~a[k];
                    for (int k = 0; k < a.Length; k++) if (a[k] != ~(((ulong)k * 0x5851F42D4C957F2DUL) ^ pat ^ (ulong)b)) Interlocked.Increment(ref Errors);
                    bytes += (long)a.Length * 8 * 4;
                }
                if (Run) { Passes++; MBps = bytes / 1048576.0 / Math.Max(0.001, sw.Elapsed.TotalSeconds); }
            }
        } catch (Exception e) { Error = e.Message; }
        finally { blocks = null; GC.Collect(); Run = false; Done = true; }
    }
    public static void Stop() { Run = false; }
}

// Test de vitesse du disque : ecriture et lecture sans cache Windows, puis lecture aleatoire 4 Ko.
public static class PcbDisk {
    [DllImport("kernel32.dll", SetLastError = true, CharSet = CharSet.Unicode)]
    static extern SafeFileHandle CreateFile(string name, uint access, uint share, IntPtr sa, uint disp, uint flags, IntPtr tmpl);
    [DllImport("kernel32.dll", SetLastError = true)] static extern bool WriteFile(SafeFileHandle h, IntPtr buf, int len, out int written, IntPtr ov);
    [DllImport("kernel32.dll", SetLastError = true)] static extern bool ReadFile(SafeFileHandle h, IntPtr buf, int len, out int read, IntPtr ov);
    [DllImport("kernel32.dll", SetLastError = true)] static extern bool SetFilePointerEx(SafeFileHandle h, long dist, IntPtr newPos, uint method);
    [DllImport("kernel32.dll", SetLastError = true)] static extern IntPtr VirtualAlloc(IntPtr addr, UIntPtr size, uint type, uint protect);
    [DllImport("kernel32.dll", SetLastError = true)] static extern bool VirtualFree(IntPtr addr, UIntPtr size, uint type);
    public static volatile bool Run;
    public static volatile bool Done = true;
    public static string Phase = "", Error = "";
    public static double Progress, SeqWrite, SeqRead, RandMBps, RandIops;
    public static void Start(string path, int sizeMB) {
        Phase = "Préparation"; Error = ""; Progress = 0; SeqWrite = 0; SeqRead = 0; RandMBps = 0; RandIops = 0; Run = true; Done = false;
        Thread t = new Thread(() => Work(path, sizeMB)); t.IsBackground = true; t.Start();
    }
    public static void Stop() { Run = false; }
    static void Work(string path, int sizeMB) {
        const int Blk = 4 * 1024 * 1024;
        IntPtr buf = IntPtr.Zero; SafeFileHandle h = null;
        try {
            buf = VirtualAlloc(IntPtr.Zero, (UIntPtr)Blk, 0x3000, 0x04);
            Random rnd = new Random(42); byte[] tmp = new byte[Blk]; rnd.NextBytes(tmp); Marshal.Copy(tmp, 0, buf, Blk);
            // GENERIC_READ|GENERIC_WRITE, CREATE_ALWAYS, NO_BUFFERING|WRITE_THROUGH|DELETE_ON_CLOSE
            h = CreateFile(path, 0xC0000000, 0, IntPtr.Zero, 2, 0x20000000 | 0x80000000 | 0x04000000, IntPtr.Zero);
            if (h.IsInvalid) { Error = "Impossible de créer le fichier de test (code " + Marshal.GetLastWin32Error() + ")."; return; }
            int blocks = sizeMB * 1024 * 1024 / Blk; int done;
            Phase = "Écriture séquentielle"; Stopwatch sw = Stopwatch.StartNew();
            for (int i = 0; i < blocks && Run; i++) { if (!WriteFile(h, buf, Blk, out done, IntPtr.Zero)) { Error = "Erreur d'écriture (code " + Marshal.GetLastWin32Error() + ")."; return; } Progress = (i + 1) * 40.0 / blocks; }
            if (!Run) return;
            SeqWrite = sizeMB / sw.Elapsed.TotalSeconds;
            Phase = "Lecture séquentielle"; SetFilePointerEx(h, 0, IntPtr.Zero, 0); sw.Restart();
            for (int i = 0; i < blocks && Run; i++) { if (!ReadFile(h, buf, Blk, out done, IntPtr.Zero)) { Error = "Erreur de lecture (code " + Marshal.GetLastWin32Error() + ")."; return; } Progress = 40 + (i + 1) * 40.0 / blocks; }
            if (!Run) return;
            SeqRead = sizeMB / sw.Elapsed.TotalSeconds;
            Phase = "Lecture aléatoire 4 Ko"; long pages = (long)sizeMB * 256; long ops = 0; sw.Restart();
            while (Run && sw.Elapsed.TotalSeconds < 6) {
                long off = (long)(rnd.NextDouble() * (pages - 1)) * 4096;
                SetFilePointerEx(h, off, IntPtr.Zero, 0);
                if (!ReadFile(h, buf, 4096, out done, IntPtr.Zero)) break;
                ops++; if ((ops & 255) == 0) Progress = 80 + sw.Elapsed.TotalSeconds / 6 * 20;
            }
            RandIops = ops / sw.Elapsed.TotalSeconds; RandMBps = RandIops * 4096 / 1048576.0;
            Progress = 100; Phase = "Terminé";
        } catch (Exception e) { Error = e.Message; }
        finally {
            if (h != null) h.Dispose();
            if (buf != IntPtr.Zero) VirtualFree(buf, UIntPtr.Zero, 0x8000);
            Run = false; Done = true;
        }
    }
}

// Score du processeur : calculs par seconde sur un coeur, puis sur tous les coeurs.
public static class PcbBench {
    public static volatile bool Run;
    public static volatile bool Done = true;
    public static string Phase = "";
    public static double Single, Multi, Progress;
    static double Work() { double x = 0; for (int k = 1; k < 200000; k++) { x += Math.Sqrt(k) * Math.Sin(k) / k; } return x; }
    static double Measure(int threads, int ms) {
        long loops = 0; bool go = true;
        Thread[] t = new Thread[threads];
        for (int i = 0; i < threads; i++) { t[i] = new Thread(() => { double s = 0; while (go && Run) { s += Work(); Interlocked.Increment(ref loops); } }); t[i].IsBackground = true; t[i].Start(); }
        Stopwatch sw = Stopwatch.StartNew();
        while (sw.ElapsedMilliseconds < ms && Run) Thread.Sleep(50);
        go = false; foreach (Thread x in t) x.Join();
        return loops / sw.Elapsed.TotalSeconds;
    }
    public static void Start() {
        Single = 0; Multi = 0; Progress = 0; Run = true; Done = false;
        Thread th = new Thread(() => {
            try {
                Phase = "Un cœur"; Progress = 5; Single = Measure(1, 8000) * 100; Progress = 50;
                if (Run) { Phase = "Tous les cœurs"; Multi = Measure(Environment.ProcessorCount, 10000) * 100; }
                Progress = 100; Phase = "Terminé";
            } finally { Run = false; Done = true; }
        });
        th.IsBackground = true; th.Start();
    }
    public static void Stop() { Run = false; }
}
'@
}

# ---------------------------------------------------------------- Code natif : FPS (PresentMon), analyse du disque, fenetres
if (-not ('PcbFps' -as [type])) {
Add-Type -TypeDefinition @'
using System;
using System.Collections.Generic;
using System.Diagnostics;
using System.Globalization;
using System.IO;
using System.Runtime.InteropServices;
using System.Threading;

// FPS d'un programme, mesures par PresentMon (Intel, licence MIT). Necessite le mode administrateur.
public static class PcbFps {
    static Process proc;
    static readonly object lk = new object();
    static readonly Queue<KeyValuePair<DateTime, double>> recent = new Queue<KeyValuePair<DateTime, double>>();
    static int col = -1;
    public static volatile bool Running;
    public static string Error = "";
    public static int Pid;

    public static bool Start(string exe, int pid) {
        Stop();
        Error = ""; col = -1; Pid = pid;
        lock (lk) recent.Clear();
        ProcessStartInfo psi = new ProcessStartInfo(exe, "--process_id " + pid + " --output_stdout --no_console_stats --v1_metrics --session_name PCBoost --stop_existing_session --terminate_on_proc_exit");
        psi.UseShellExecute = false; psi.RedirectStandardOutput = true; psi.RedirectStandardError = true; psi.CreateNoWindow = true;
        proc = new Process(); proc.StartInfo = psi; proc.EnableRaisingEvents = true;
        proc.OutputDataReceived += (s, e) => { if (e.Data != null) Ligne(e.Data); };
        proc.ErrorDataReceived += (s, e) => { if (!string.IsNullOrEmpty(e.Data)) Error = e.Data; };
        proc.Exited += (s, e) => { Running = false; };
        try { proc.Start(); proc.BeginOutputReadLine(); proc.BeginErrorReadLine(); Running = true; return true; }
        catch (Exception ex) { Error = ex.Message; Running = false; return false; }
    }
    static void Ligne(string l) {
        string[] p = l.Split(',');
        if (col < 0) { for (int i = 0; i < p.Length; i++) if (p[i].Trim() == "MsBetweenPresents") col = i; return; }
        double ms;
        if (col < p.Length && double.TryParse(p[col], NumberStyles.Float, CultureInfo.InvariantCulture, out ms) && ms > 0 && ms < 5000) {
            lock (lk) {
                DateTime now = DateTime.UtcNow;
                recent.Enqueue(new KeyValuePair<DateTime, double>(now, ms));
                while (recent.Count > 0 && (now - recent.Peek().Key).TotalSeconds > 5) recent.Dequeue();
            }
        }
    }
    // FPS moyen sur la derniere seconde
    public static double Fps {
        get {
            lock (lk) {
                DateTime now = DateTime.UtcNow; double sum = 0; int n = 0;
                foreach (KeyValuePair<DateTime, double> kv in recent) if ((now - kv.Key).TotalSeconds <= 1) { sum += kv.Value; n++; }
                return n > 0 ? 1000.0 / (sum / n) : 0;
            }
        }
    }
    // « 1 % bas » : FPS des 1 % d'images les plus lentes des 5 dernieres secondes
    public static double Low1 {
        get {
            lock (lk) {
                if (recent.Count < 20) return 0;
                List<double> v = new List<double>(); foreach (KeyValuePair<DateTime, double> kv in recent) v.Add(kv.Value);
                v.Sort(); v.Reverse();
                int n = Math.Max(1, v.Count / 100); double s = 0; for (int i = 0; i < n; i++) s += v[i];
                return 1000.0 / (s / n);
            }
        }
    }
    public static void Stop() {
        try { if (proc != null && !proc.HasExited) proc.Kill(); } catch { }
        proc = null; Running = false;
    }
}

// Analyse de l'espace disque : taille de chaque dossier et plus gros fichiers
public static class PcbScan {
    public static volatile bool Run;
    public static volatile bool Done = true;
    public static long Files, Bytes;
    public static string Current = "";
    static readonly object lk = new object();
    public static List<KeyValuePair<string, long>> Dirs = new List<KeyValuePair<string, long>>();
    public static List<KeyValuePair<string, long>> DirDepth = new List<KeyValuePair<string, long>>();
    public static List<KeyValuePair<string, long>> Big = new List<KeyValuePair<string, long>>();

    public static void Start(string root) {
        Run = true; Done = false; Files = 0; Bytes = 0; Current = root;
        lock (lk) { Dirs.Clear(); DirDepth.Clear(); Big.Clear(); }
        Thread t = new Thread(() => {
            try { Scan(new DirectoryInfo(root), 0); }
            finally { Run = false; Done = true; }
        });
        t.IsBackground = true; t.Priority = ThreadPriority.BelowNormal; t.Start();
    }
    public static void Stop() { Run = false; }
    static long Scan(DirectoryInfo d, int depth) {
        long total = 0;
        if (depth <= 3) Current = d.FullName;
        try {
            foreach (FileInfo f in d.EnumerateFiles()) {
                if (!Run) return total;
                long l; try { l = f.Length; } catch { continue; }
                total += l; Interlocked.Increment(ref Files); Interlocked.Add(ref Bytes, l);
                AddBig(f.FullName, l);
            }
        } catch { }
        try {
            foreach (DirectoryInfo s in d.EnumerateDirectories()) {
                if (!Run) return total;
                if ((s.Attributes & FileAttributes.ReparsePoint) != 0) continue;
                total += Scan(s, depth + 1);
            }
        } catch { }
        if (depth >= 1 && depth <= 5) lock (lk) { Dirs.Add(new KeyValuePair<string, long>(d.FullName, total)); DirDepth.Add(new KeyValuePair<string, long>(d.FullName, depth)); }
        return total;
    }
    static void AddBig(string path, long len) {
        lock (lk) {
            if (Big.Count >= 40 && len <= Big[Big.Count - 1].Value) return;
            Big.Add(new KeyValuePair<string, long>(path, len));
            Big.Sort((a, b) => b.Value.CompareTo(a.Value));
            if (Big.Count > 40) Big.RemoveAt(Big.Count - 1);
        }
    }
    public static KeyValuePair<string, long>[] GetDirs() { lock (lk) return Dirs.ToArray(); }
    public static KeyValuePair<string, long>[] GetDepths() { lock (lk) return DirDepth.ToArray(); }
    public static KeyValuePair<string, long>[] GetBig() { lock (lk) return Big.ToArray(); }
}

// Fenetre d'affichage en jeu : laisse passer les clics et ne prend pas le focus
public static class PcbWin {
    [DllImport("user32.dll", EntryPoint = "GetWindowLongPtrW")] static extern IntPtr GetWindowLongPtr(IntPtr h, int i);
    [DllImport("user32.dll", EntryPoint = "SetWindowLongPtrW")] static extern IntPtr SetWindowLongPtr(IntPtr h, int i, IntPtr v);
    [DllImport("user32.dll")] static extern bool SetWindowPos(IntPtr h, IntPtr after, int x, int y, int cx, int cy, uint flags);
    public static void ClickThrough(IntPtr h) {
        long ex = GetWindowLongPtr(h, -20).ToInt64();
        ex |= 0x20 | 0x80000 | 0x80 | 0x08000000;   // TRANSPARENT | LAYERED | TOOLWINDOW | NOACTIVATE
        SetWindowLongPtr(h, -20, new IntPtr(ex));
    }
    public static void KeepOnTop(IntPtr h) { SetWindowPos(h, new IntPtr(-1), 0, 0, 0, 0, 0x0001 | 0x0002 | 0x0010); }
}
'@
}

# ---------------------------------------------------------------- Identite de l'application dans la barre des taches
# Sans cela, Windows regroupe la fenetre avec PowerShell et affiche son icone.
if (-not ('PcbShell' -as [type])) {
Add-Type -TypeDefinition @'
using System;
using System.Runtime.InteropServices;

public static class PcbShell {
    [DllImport("shell32.dll")] static extern int SetCurrentProcessExplicitAppUserModelID([MarshalAs(UnmanagedType.LPWStr)] string id);
    [DllImport("shell32.dll")] static extern int SHGetPropertyStoreForWindow(IntPtr hwnd, ref Guid iid, [MarshalAs(UnmanagedType.Interface)] out IPropertyStore store);

    [StructLayout(LayoutKind.Sequential, Pack = 4)]
    struct PropertyKey { public Guid fmtid; public uint pid; public PropertyKey(Guid g, uint p) { fmtid = g; pid = p; } }

    [StructLayout(LayoutKind.Explicit, Size = 16)]
    struct PropVariant { [FieldOffset(0)] public ushort vt; [FieldOffset(8)] public IntPtr p; }

    [ComImport, Guid("886D8EEB-8CF2-4446-8D02-CDBA1DBDCF99"), InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
    interface IPropertyStore {
        int GetCount(out uint c);
        int GetAt(uint i, out PropertyKey k);
        int GetValue(ref PropertyKey k, out PropVariant v);
        int SetValue(ref PropertyKey k, ref PropVariant v);
        int Commit();
    }

    static readonly Guid AppModel = new Guid("9F4C2855-9F79-4B39-A8D0-E1D42DE1D5F3");

    [DllImport("dwmapi.dll")] static extern int DwmSetWindowAttribute(IntPtr h, int attr, ref int value, int size);
    // Barre de titre : mode sombre (20), couleur de fond (35), du texte (36) et de la bordure (34)
    public static void SetCaption(IntPtr h, bool dark, int caption, int text, int border) {
        try {
            int d = dark ? 1 : 0;
            DwmSetWindowAttribute(h, 20, ref d, 4);
            DwmSetWindowAttribute(h, 35, ref caption, 4);
            DwmSetWindowAttribute(h, 36, ref text, 4);
            DwmSetWindowAttribute(h, 34, ref border, 4);
        } catch { }
    }
    public static void SetProcessAppId(string id) { try { SetCurrentProcessExplicitAppUserModelID(id); } catch { } }

    // Identifiant sur un raccourci (.lnk) : permet a Windows d'afficher les notifications au nom de PC Boost
    public static bool SetShortcutAppId(string lnk, string id) {
        try {
            object link = Activator.CreateInstance(Type.GetTypeFromCLSID(new Guid("00021401-0000-0000-C000-000000000046")));
            System.Runtime.InteropServices.ComTypes.IPersistFile pf = (System.Runtime.InteropServices.ComTypes.IPersistFile)link;
            pf.Load(lnk, 2);
            IPropertyStore store = (IPropertyStore)link;
            Set(store, 5, id);
            store.Commit();
            pf.Save(lnk, true);
            Marshal.ReleaseComObject(link);
            return true;
        } catch { return false; }
    }

    // Identifiant, commande de relance et icone utilises quand la fenetre est epinglee a la barre des taches
    public static void SetWindowAppId(IntPtr hwnd, string id, string relaunchCmd, string iconRes, string name) {
        try {
            Guid iid = new Guid("886D8EEB-8CF2-4446-8D02-CDBA1DBDCF99");
            IPropertyStore store;
            if (SHGetPropertyStoreForWindow(hwnd, ref iid, out store) != 0 || store == null) return;
            Set(store, 5, id);
            if (!string.IsNullOrEmpty(relaunchCmd)) {
                Set(store, 2, relaunchCmd);
                Set(store, 3, iconRes);
                Set(store, 4, name);
            }
            store.Commit();
            Marshal.ReleaseComObject(store);
        } catch { }
    }
    static void Set(IPropertyStore store, uint pid, string value) {
        PropertyKey k = new PropertyKey(AppModel, pid);
        PropVariant v = new PropVariant(); v.vt = 31; v.p = Marshal.StringToCoTaskMemUni(value);
        try { store.SetValue(ref k, ref v); } finally { Marshal.FreeCoTaskMem(v.p); }
    }
}
'@
}

# ---------------------------------------------------------------- Collecte rapide (chaque seconde)
$FastCollector = {
    $ErrorActionPreference = 'SilentlyContinue'
    $PSDefaultParameterValues['Get-CimInstance:CimSession'] = New-CimSession
    $maxMHz = (Get-CimInstance Win32_Processor | Select-Object -First 1).MaxClockSpeed
    $adl = [PcbAdl]::Init()
    $seq = 0
    while ($sync.Run) {
        $t0 = [DateTime]::Now
        $d = @{ Seq = $seq; HasAdl = $adl }
        $p = Get-CimInstance Win32_PerfFormattedData_Counters_ProcessorInformation -Filter "Name='_Total'"
        $d.CpuPct = [double]$p.PercentProcessorTime
        $d.CpuMHz = [double]($maxMHz * $p.PercentProcessorPerformance / 100)
        $os = Get-CimInstance Win32_OperatingSystem
        $d.RamTotal = $os.TotalVisibleMemorySize / 1MB
        $d.RamFree = $os.FreePhysicalMemory / 1MB
        $eng = Get-CimInstance Win32_PerfFormattedData_GPUPerformanceCounters_GPUEngine
        # Charge par carte graphique (identifiant LUID) : la plus chargee est retenue, sans additionner les cartes
        $by3d = @{}; $byVid = @{}; $byPid = @{}
        foreach ($e in $eng) {
            if ($e.Name -match '(luid_0x[0-9a-fA-F]+_0x[0-9a-fA-F]+)') {
                $l = $Matches[1]
                if ($e.Name -like '*engtype_3D') {
                    $by3d[$l] = [double]$by3d[$l] + $e.UtilizationPercentage
                    # Charge graphique par programme : sert a reconnaitre le jeu automatiquement
                    if ($e.Name -match '^pid_(\d+)_') { $byPid[$Matches[1]] = [double]$byPid[$Matches[1]] + $e.UtilizationPercentage }
                }
                elseif ($e.Name -like '*engtype_Video*') { $byVid[$l] = [double]$byVid[$l] + $e.UtilizationPercentage }
            }
        }
        $d.GpuByPid = $byPid
        $d.GpuPct = [math]::Min([double]100, [double](@($by3d.Values) + 0 | Measure-Object -Maximum).Maximum)
        $d.GpuVideo = [math]::Min([double]100, [double](@($byVid.Values) + 0 | Measure-Object -Maximum).Maximum)
        $d.GpuCount = [math]::Max(1, $by3d.Count)
        $d.GpuTemp = $null
        if ($adl) { $t = [PcbAdl]::Read(8); if ($t -gt 0 -and $t -lt 150) { $d.GpuTemp = [double]$t } }
        $bs = Get-CimInstance -Namespace root\wmi -ClassName BatteryStatus | Select-Object -First 1
        if ($bs) {
            $d.HasBat = $true
            $d.BatOnline = [bool]$bs.PowerOnline; $d.BatCharging = [bool]$bs.Charging
            $d.BatDis = [double]$bs.DischargeRate; $d.BatChg = [double]$bs.ChargeRate
            $d.BatRem = [double]$bs.RemainingCapacity; $d.BatVolt = [double]$bs.Voltage / 1000
            $d.BatPct = [double](Get-CimInstance Win32_Battery | Select-Object -First 1).EstimatedChargeRemaining
        }
        $sync.Fast = $d
        $seq++
        $wait = 1000 - ([DateTime]::Now - $t0).TotalMilliseconds
        if ($wait -gt 50) { Start-Sleep -Milliseconds ([int]$wait) }
    }
}

# ---------------------------------------------------------------- Collecte lente (toutes les 2 s)
$SlowCollector = {
    $ErrorActionPreference = 'SilentlyContinue'
    $PSDefaultParameterValues['Get-CimInstance:CimSession'] = New-CimSession

    $s = @{}
    $cpu = Get-CimInstance Win32_Processor | Select-Object -First 1
    $s.CpuName = ($cpu.Name -replace '\s+', ' ').Trim()
    $s.Cores = $cpu.NumberOfCores; $s.Threads = $cpu.NumberOfLogicalProcessors; $s.MaxMHz = $cpu.MaxClockSpeed
    $s.L2 = $cpu.L2CacheSize; $s.L3 = $cpu.L3CacheSize
    # Toutes les cartes graphiques (PC fixe avec carte dediee + puce integree, etc.)
    $gpus = @(Get-CimInstance Win32_VideoController | Where-Object { $_.Name -notmatch 'Basic Display|Remote|Virtual|Parsec|Meta' })
    $s.Gpus = @($gpus | ForEach-Object { "$($_.Name) · pilote $($_.DriverVersion)" })
    $main = $gpus | Where-Object { $_.CurrentHorizontalResolution } | Select-Object -First 1
    if (-not $main) { $main = $gpus | Select-Object -First 1 }
    $s.GpuName = ($gpus | ForEach-Object Name) -join ' + '; $s.GpuDriver = $main.DriverVersion
    $s.Screen = "$($main.CurrentHorizontalResolution) x $($main.CurrentVerticalResolution) à $($main.CurrentRefreshRate) Hz"
    $cs = Get-CimInstance Win32_ComputerSystem
    $s.Model = "$($cs.Manufacturer) $($cs.Model)"
    $board = Get-CimInstance Win32_BaseBoard | Select-Object -First 1
    $s.Board = ("$($board.Manufacturer) $($board.Product)").Trim()
    # Type de PC : portable si boitier portable ou batterie presente
    $chassis = @((Get-CimInstance Win32_SystemEnclosure | Select-Object -First 1).ChassisTypes)
    $hasBat = [bool](Get-CimInstance Win32_Battery | Select-Object -First 1)
    $s.IsLaptop = $hasBat -or (@($chassis | Where-Object { $_ -in 8, 9, 10, 11, 12, 14, 18, 21, 30, 31, 32 }).Count -gt 0)
    $s.Bios = "$((Get-CimInstance Win32_BIOS).SMBIOSBIOSVersion)"
    $os = Get-CimInstance Win32_OperatingSystem
    $s.Windows = "$($os.Caption) (build $($os.BuildNumber))"
    $mods = @(Get-CimInstance Win32_PhysicalMemory)
    $slots = (Get-CimInstance Win32_PhysicalMemoryArray | Measure-Object MemoryDevices -Sum).Sum
    $s.RamModules = (($mods | ForEach-Object { "$([int]($_.Capacity/1GB)) Go" }) -join ' + ') + " à $($mods[0].Speed) MHz"
    $s.RamSlots = "$($mods.Count) sur $slots utilisés"
    $s.DiskMap = @{}; $s.BatDesign = $null
    $sync.Static = $s

    $prevCpu = @{}; $prevT = [DateTime]::Now; $loop = 0; $diskRel = @{}; $slowBat = @{}
    $nCores = [Environment]::ProcessorCount
    while ($sync.Run) {
        $t0 = [DateTime]::Now
        if ($loop -eq 1) {
            $phys = @{}; foreach ($p in Get-PhysicalDisk) { $phys["$($p.DeviceId)"] = $p }
            $map = @{}
            foreach ($part in Get-Partition | Where-Object DriveLetter) {
                $pd = $phys["$($part.DiskNumber)"]
                $map["$($part.DriveLetter):"] = @{ Num = "$($part.DiskNumber)"; Type = "$($pd.MediaType)"; Model = $pd.FriendlyName; Health = "$($pd.HealthStatus)" }
            }
            $s.DiskMap = $map
            $st = Get-CimInstance -Namespace root\wmi -ClassName BatteryStaticData | Select-Object -First 1
            if ($st.DesignedCapacity) { $s.BatDesign = [double]$st.DesignedCapacity }
            if (-not $s.BatDesign) {
                $f = Join-Path $env:TEMP 'pcboost_battery.xml'
                powercfg /batteryreport /xml /output $f 2>$null | Out-Null
                if (Test-Path $f) {
                    [xml]$x = Get-Content $f
                    $b = $x.SelectSingleNode("//*[local-name()='Battery']")
                    if ($b.DesignCapacity) { $s.BatDesign = [double]$b.DesignCapacity }
                    Remove-Item $f -Force
                }
            }
        }
        $d = @{ Seq = $loop }
        $os = Get-CimInstance Win32_OperatingSystem
        $d.Uptime = (Get-Date) - $os.LastBootUpTime
        $pm = Get-CimInstance Win32_PerfFormattedData_PerfOS_Memory
        $d.RamCache = ([double]$pm.StandbyCacheCoreBytes + $pm.StandbyCacheNormalPriorityBytes + $pm.StandbyCacheReserveBytes) / 1GB
        $d.Commit = [double]$pm.CommittedBytes / 1GB
        $d.RamCompressed = (Get-Process -Name 'Memory Compression').WorkingSet64 / 1MB

        if ($loop % 10 -eq 0) {
            $slowBat.Full = [double](Get-CimInstance -Namespace root\wmi -ClassName BatteryFullChargedCapacity | Select-Object -First 1).FullChargedCapacity
            $slowBat.Cycles = (Get-CimInstance -Namespace root\wmi -ClassName BatteryCycleCount | Select-Object -First 1).CycleCount
        }
        $d.BatFull = $slowBat.Full; $d.BatCycles = $slowBat.Cycles

        $net = Get-CimInstance Win32_PerfFormattedData_Tcpip_NetworkInterface
        $d.NetDown = [double]($net | Measure-Object BytesReceivedPersec -Sum).Sum
        $d.NetUp = [double]($net | Measure-Object BytesSentPersec -Sum).Sum

        # Temperature du processeur : LibreHardwareMonitor / OpenHardwareMonitor s'ils tournent, sinon ACPI
        $d.CpuTemp = $null; $d.LhmGpuTemp = $null; $d.TempSrc = $null
        foreach ($ns in 'root\LibreHardwareMonitor', 'root\OpenHardwareMonitor') {
            $t = @(Get-CimInstance -Namespace $ns -ClassName Sensor -Filter "SensorType='Temperature'")
            if ($t.Count) {
                $c = $t | Where-Object Identifier -match 'cpu' | Measure-Object Value -Maximum
                $g = $t | Where-Object Identifier -match 'gpu' | Measure-Object Value -Maximum
                if ($c.Count) { $d.CpuTemp = [double]$c.Maximum }; if ($g.Count) { $d.LhmGpuTemp = [double]$g.Maximum }
                $d.TempSrc = $ns.Split('\')[1]; break
            }
        }
        if ($null -eq $d.CpuTemp) {
            $tz = Get-CimInstance -Namespace root\wmi -ClassName MSAcpi_ThermalZoneTemperature | Measure-Object CurrentTemperature -Maximum
            if ($tz.Count -and $tz.Maximum) { $d.CpuTemp = $tz.Maximum / 10 - 273.15; $d.TempSrc = 'ACPI' }
        }

        if ($sync.IsAdmin -and ($loop % 15 -eq 1)) {
            foreach ($pd in Get-PhysicalDisk) {
                $r = $pd | Get-StorageReliabilityCounter
                $diskRel["$($pd.DeviceId)"] = @{ Temp = $r.Temperature; Wear = $r.Wear; Hours = $r.PowerOnHours }
            }
        }

        $perf = @(Get-CimInstance Win32_PerfFormattedData_PerfDisk_PhysicalDisk | Where-Object Name -ne '_Total')
        $d.Disks = @(foreach ($ld in Get-CimInstance Win32_LogicalDisk -Filter 'DriveType=3') {
                if ($ld.Size -lt 1GB) { continue }
                $info = $s.DiskMap[$ld.DeviceID]
                $pf = $perf | Where-Object { $_.Name -match [regex]::Escape($ld.DeviceID) } | Select-Object -First 1
                $rel = $null; if ($info) { $rel = $diskRel[$info.Num] }
                [pscustomobject]@{
                    Letter = $ld.DeviceID; Type = $(if ($info) { $info.Type } else { '' }); Model = $info.Model; Health = $info.Health
                    SizeGB = $ld.Size / 1GB; FreeGB = $ld.FreeSpace / 1GB; UsedPct = 100 - ($ld.FreeSpace / $ld.Size * 100)
                    Act = $(if ($pf) { 100 - [double]$pf.PercentIdleTime } else { 0 })
                    Read = $(if ($pf) { [double]$pf.DiskReadBytesPersec } else { 0 }); Write = $(if ($pf) { [double]$pf.DiskWriteBytesPersec } else { 0 })
                    Temp = $(if ($rel -and $rel.Temp) { [double]$rel.Temp } else { $null })
                    Wear = $(if ($rel) { $rel.Wear } else { $null }); Hours = $(if ($rel) { $rel.Hours } else { $null })
                }
            })

        $now = [DateTime]::Now; $el = [math]::Max(0.1, ($now - $prevT).TotalSeconds); $prevT = $now
        $newPrev = @{}; $rows = @{}
        $procs = Get-Process
        $d.ProcCount = $procs.Count
        foreach ($pr in $procs) {
            if ($pr.Id -eq 0) { continue }
            $t = $pr.TotalProcessorTime.TotalSeconds; $c = 0
            if ($null -ne $t) { if ($prevCpu.ContainsKey($pr.Id)) { $c = [math]::Max(0, ($t - $prevCpu[$pr.Id]) / $el / $nCores * 100) }; $newPrev[$pr.Id] = $t }
            $n = $pr.ProcessName
            if (-not $rows.ContainsKey($n)) { $rows[$n] = @{ Cpu = 0.0; Ram = 0.0; Count = 0 } }
            $rows[$n].Cpu += $c; $rows[$n].Ram += $pr.WorkingSet64; $rows[$n].Count++
        }
        $prevCpu = $newPrev
        $d.Procs = @($rows.GetEnumerator() | ForEach-Object { [pscustomobject]@{ Name = $_.Key; Cpu = $_.Value.Cpu; Ram = $_.Value.Ram; Count = $_.Value.Count } } |
            Sort-Object @{e = { $_.Cpu }; Descending = $true }, @{e = { $_.Ram }; Descending = $true } | Select-Object -First 15 | ForEach-Object {
                [pscustomobject]@{
                    Name = $_.Name; Label = $(if ($_.Count -gt 1) { "$($_.Name)  ($($_.Count))" } else { $_.Name })
                    CpuTxt = ("{0:N1} %" -f $_.Cpu); RamTxt = ("{0:N0} Mo" -f ($_.Ram / 1MB))
                }
            })

        $sync.Slow = $d
        $loop++
        $wait = 2000 - ([DateTime]::Now - $t0).TotalMilliseconds
        if ($wait -gt 50) { Start-Sleep -Milliseconds ([int]$wait) }
    }
}

# ---------------------------------------------------------------- Actions d'optimisation (arriere-plan)
$ActionLib = @'
$ErrorActionPreference = 'SilentlyContinue'
function Log($m) { $sync.Log.Enqueue($m) }
function Get-FreeMB { [int]((Get-CimInstance Win32_OperatingSystem).FreePhysicalMemory / 1KB) }
function Get-DiskFree { (Get-PSDrive C).Free }
function Clear-TempFiles {
    $before = Get-DiskFree
    $paths = @($env:TEMP, "$env:LOCALAPPDATA\Temp", "$env:LOCALAPPDATA\Microsoft\Windows\INetCache", "$env:LOCALAPPDATA\D3DSCache", "$env:LOCALAPPDATA\AMD\DxCache", "$env:LOCALAPPDATA\CrashDumps")
    if ($sync.IsAdmin) { $paths += "$env:windir\Temp", "$env:windir\SoftwareDistribution\Download" }
    foreach ($p in ($paths | Select-Object -Unique)) { if (Test-Path $p) { Get-ChildItem $p -Force | Remove-Item -Recurse -Force } }
    $freed = (Get-DiskFree) - $before
    Log ("Fichiers temporaires : {0:N0} Mo libérés sur C:" -f ([math]::Max(0, $freed) / 1MB))
}
function Clear-Ram {
    if (-not ('PCBoost.Mem' -as [type])) {
        Add-Type -Namespace PCBoost -Name Mem -MemberDefinition '[DllImport("psapi.dll")] public static extern bool EmptyWorkingSet(System.IntPtr h);'
    }
    $b = Get-FreeMB; $n = 0
    foreach ($p in Get-Process) { try { if ([PCBoost.Mem]::EmptyWorkingSet($p.Handle)) { $n++ } } catch {} }
    Start-Sleep -Seconds 1
    Log ("Mémoire : {0:N0} Mo rendus disponibles ({1} processus allégés)" -f ([math]::Max(0, (Get-FreeMB) - $b)), $n)
}
function Clear-Dns { ipconfig /flushdns | Out-Null; Log "Cache DNS vidé" }
function Set-PerfPlan {
    $line = powercfg /list | Where-Object { $_ -match 'Performance|High performance|Hautes performances' } | Select-Object -First 1
    if ($line -match '([0-9a-fA-F-]{36})') { powercfg /setactive $Matches[1]; Log "Mode d'alimentation : Performance" }
}
function Get-Verified($url, $sha, $dest) {
    [Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::SystemDefault   # TLS 1.3 si possible, sinon 1.2
    Invoke-WebRequest $url -OutFile $dest -UseBasicParsing -Headers @{ 'User-Agent' = 'PCBoost' } -ErrorAction Stop
    $h = (Get-FileHash $dest -Algorithm SHA256).Hash.ToLower()
    if ($h -ne $sha.ToLower()) { Remove-Item $dest -Force; throw 'le fichier reçu ne correspond pas au fichier officiel' }
}
function Install-PresentMon {
    # PresentMon 2.6.0 (Intel, licence MIT) : version fixee et empreinte verifiee
    $url = 'https://github.com/GameTechDev/PresentMon/releases/download/v2.6.0/PresentMon-2.6.0-x64.exe'
    $sha = 'b2a706bc6ad475749e3b7e3409263aa1e6906d45bdcf993f6dbc0f660188f1af'
    Log 'Téléchargement du module FPS (PresentMon 2.6.0, 1 Mo)…'
    try {
        New-Item -ItemType Directory -Path (Split-Path $sync.FpsExe) -Force | Out-Null
        Get-Verified $url $sha $sync.FpsExe
        Log 'Module FPS installé. Les FPS s''affichent pendant le Mode Jeu, en mode administrateur.'
    } catch { Log "Installation du module FPS impossible : $($_.Exception.Message)" }
}
function Get-UpdateFile {
    # Mise a jour : l'empreinte publiee par GitHub doit correspondre au fichier telecharge
    $dest = Join-Path $env:TEMP 'PCBoost-Setup-maj.exe'
    try {
        if (-not ($sync.UpdateDigest -match '^sha256:([0-9a-f]{64})$')) { throw 'empreinte de la mise à jour absente' }
        Get-Verified $sync.UpdateUrl $Matches[1] $dest
        $sync.UpdateFile = $dest
        Log 'Mise à jour téléchargée et vérifiée.'
    } catch { Log "Téléchargement de la mise à jour impossible : $($_.Exception.Message)" }
}
function Install-Lhm {
    # Version fixee et empreinte verifiee : seul ce fichier officiel est accepte
    $url = 'https://github.com/LibreHardwareMonitor/LibreHardwareMonitor/releases/download/v0.9.6/LibreHardwareMonitor.zip'
    $sha = '086d9f1b5a99e643edc2cfaaac16051685b551e4c5ac0b32a57c58c0e529c001'
    $dest = Join-Path $sync.DataDir 'Capteurs'
    $zip = Join-Path $env:TEMP 'pcboost_lhm.zip'
    Log 'Téléchargement du module de capteurs (LibreHardwareMonitor 0.9.6, 6 Mo)…'
    try {
        [Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::SystemDefault   # TLS 1.3 si possible, sinon 1.2
        Invoke-WebRequest $url -OutFile $zip -UseBasicParsing -ErrorAction Stop
        $h = (Get-FileHash $zip -Algorithm SHA256).Hash.ToLower()
        if ($h -ne $sha) { Log 'Le fichier reçu ne correspond pas au fichier officiel : installation annulée.'; return }
        New-Item -ItemType Directory -Path $dest -Force | Out-Null
        Expand-Archive $zip -DestinationPath $dest -Force
        Log "Module de capteurs installé dans $dest. Redémarrer PC Boost pour l'utiliser."
        $sync.LhmInstalled = $true
    } catch { Log "Téléchargement impossible : $($_.Exception.Message)" }
    finally { Remove-Item $zip -Force -ErrorAction SilentlyContinue }
}
'@

function Start-Action([string]$Code) {
    if ($sync.Busy) { return }
    $sync.Busy = $true
    $rs = [runspacefactory]::CreateRunspace(); $rs.ApartmentState = 'STA'; $rs.Open()
    $rs.SessionStateProxy.SetVariable('sync', $sync)
    $ps = [powershell]::Create(); $ps.Runspace = $rs
    [void]$ps.AddScript($ActionLib + "`ntry {`n" + $Code + "`n} finally { `$sync.Busy = `$false }")
    [void]$ps.BeginInvoke()
}

# ---------------------------------------------------------------- Capteurs toutes marques via LibreHardwareMonitor
# Processeur Intel / AMD (temperature, puissance), cartes graphiques NVIDIA / AMD / Intel (temperature, charge,
# puissance, ventilateur), carte mere (temperatures, ventilateurs). Processeur et carte mere : mode administrateur
# et pilote PawnIO. Cartes graphiques : fonctionne aussi en mode standard.
$LhmCollector = {
    $ErrorActionPreference = 'SilentlyContinue'
    $sync.Lhm = @{ State = 'loading' }
    # Journal du module de capteurs (remis a zero a chaque ouverture de PC Boost)
    $journal = Join-Path $sync.DataDir 'Journaux\capteurs-journal.txt'
    New-Item -ItemType Directory -Path (Split-Path $journal) -Force | Out-Null
    Set-Content $journal "PC Boost - module de capteurs - $(Get-Date) - administrateur : $($sync.IsAdmin)" -Encoding UTF8
    $script:nbErreurs = 0
    function Journal($m) { if ($script:nbErreurs -lt 50) { Add-Content $journal "$(Get-Date -Format HH:mm:ss) $m" -Encoding UTF8 } }
    try { [void][Reflection.Assembly]::LoadFrom((Join-Path $sync.LhmDir 'LibreHardwareMonitorLib.dll')) }
    catch { Journal "Chargement impossible : $($_.Exception.Message)"; $sync.Lhm = @{ State = 'error'; Error = "$($_.Exception.Message)" }; return }

    # Ouverture avec nouvelles tentatives : une erreur passagere au demarrage ne doit pas tout bloquer
    $c = $null
    for ($essai = 1; $essai -le 5 -and $sync.Run -and -not $c; $essai++) {
        try {
            $x = New-Object LibreHardwareMonitor.Hardware.Computer
            $x.IsCpuEnabled = $true; $x.IsGpuEnabled = $true
            $x.IsMotherboardEnabled = $sync.IsAdmin; $x.IsControllerEnabled = $sync.IsAdmin
            $x.Open(); $c = $x
            Journal ("Ouvert (essai $essai) : " + ((@($c.Hardware) | ForEach-Object { "[$($_.HardwareType)] $($_.Name)" }) -join ', '))
        } catch {
            $script:nbErreurs++; Journal "Ouverture, essai $essai : $($_.Exception.Message)"
            Start-Sleep -Seconds 3
        }
    }
    if (-not $c) { $sync.Lhm = @{ State = 'error'; Error = 'Le module de capteurs ne répond pas (voir Journaux\capteurs-journal.txt).' }; return }

    $tour = 0
    while ($sync.Run) {
        $tour++
        try {
            $d = @{ State = 'ok'; CpuTemp = $null; CpuPower = $null; CoreMax = $null; Gpus = @(); Fans = @(); Board = @() }
            foreach ($top in $c.Hardware) {
                try { $top.Update(); foreach ($sub in $top.SubHardware) { $sub.Update() } }
                catch { $script:nbErreurs++; Journal "Lecture de $($top.Name) : $($_.Exception.Message)"; continue }
                $type = "$($top.HardwareType)"
                if ($type -eq 'Cpu') {
                    $temps = @($top.Sensors | Where-Object { "$($_.SensorType)" -eq 'Temperature' -and $_.Value -gt 0 -and $_.Value -lt 130 })
                    $main = @($temps | Where-Object { $_.Name -match 'Tctl|Tdie|Package|Core Max' })
                    if (-not $main.Count) { $main = $temps }
                    if ($main.Count) { $d.CpuTemp = [double]($main | Measure-Object Value -Maximum).Maximum }
                    $pw = $top.Sensors | Where-Object { "$($_.SensorType)" -eq 'Power' -and $_.Name -match '^(CPU )?Package$' -and $_.Value -gt 0 } | Select-Object -First 1
                    if ($pw) { $d.CpuPower = [double]$pw.Value }
                    $ck = @($top.Sensors | Where-Object { "$($_.SensorType)" -eq 'Clock' -and $_.Name -match '^(CPU )?Core #\d+$' -and $_.Value -gt 0 })
                    if ($ck.Count) { $d.CoreMax = [double]($ck | Measure-Object Value -Maximum).Maximum }
                }
                elseif ($type -like 'Gpu*') {
                    $g = @{ Name = "$($top.Name)" -replace '\s*\(TM\)|\(R\)', ''; Temp = $null; Hot = $null; Load = $null; Power = $null; Fan = $null }
                    foreach ($s in $top.Sensors) {
                        $v = $s.Value; if ($null -eq $v -or $v -le 0) { continue }
                        switch ("$($s.SensorType)") {
                            'Temperature' { if ($s.Name -match 'Hot ?Spot|Junction') { $g.Hot = [double]$v } elseif ($null -eq $g.Temp -and $v -lt 130) { $g.Temp = [double]$v } }
                            'Load' { if ($s.Name -match 'GPU Core|D3D 3D') { if ($null -eq $g.Load -or $v -gt $g.Load) { $g.Load = [double]$v } } }
                            'Power' { if ($null -eq $g.Power -or $v -gt $g.Power) { $g.Power = [double]$v } }
                            'Fan' { $g.Fan = [double]$v }
                        }
                    }
                    $d.Gpus += , $g
                }
                else {
                    foreach ($h in @($top) + @($top.SubHardware)) {
                        foreach ($s in $h.Sensors) {
                            $v = $s.Value; if ($null -eq $v -or $v -le 0) { continue }
                            $t = "$($s.SensorType)"
                            if ($t -eq 'Fan') { $d.Fans += , @{ Name = "$($s.Name)"; Rpm = [double]$v } }
                            elseif ($t -eq 'Temperature' -and $v -lt 120 -and $type -in 'Motherboard', 'SuperIO', 'EmbeddedController') { $d.Board += , @{ Name = "$($s.Name)"; Temp = [double]$v } }
                        }
                    }
                }
            }
            $sync.Lhm = $d
            if ($tour -eq 5) {
                Journal ("Après 5 s : processeur {0} °C, {1} W, {2} carte(s) graphique(s), {3} ventilateur(s)" -f $d.CpuTemp, $d.CpuPower, @($d.Gpus).Count, @($d.Fans).Count)
                if ($null -eq $d.CpuTemp) {
                    foreach ($h in @($c.Hardware | Where-Object { "$($_.HardwareType)" -eq 'Cpu' })) {
                        Journal ("Capteurs du processeur : " + ((@($h.Sensors) | Where-Object { "$($_.SensorType)" -eq 'Temperature' } | ForEach-Object { "$($_.Name)=$($_.Value)" }) -join ', '))
                    }
                }
            }
        } catch { $script:nbErreurs++; Journal "Tour $tour : $($_.Exception.Message)" }
        Start-Sleep -Milliseconds 1000
    }
    try { $c.Close() } catch { }
}

function Start-Collector($code) {
    $rs = [runspacefactory]::CreateRunspace(); $rs.Open()
    $rs.SessionStateProxy.SetVariable('sync', $sync)
    $ps = [powershell]::Create(); $ps.Runspace = $rs
    [void]$ps.AddScript($code); [void]$ps.BeginInvoke()
}
