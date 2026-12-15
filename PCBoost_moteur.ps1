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
        $d.GpuPct = [math]::Min(100, [double]($eng | Where-Object Name -like '*engtype_3D' | Measure-Object UtilizationPercentage -Sum).Sum)
        $d.GpuVideo = [math]::Min(100, [double]($eng | Where-Object Name -like '*engtype_Video*' | Measure-Object UtilizationPercentage -Sum).Sum)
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
    $gpu = Get-CimInstance Win32_VideoController | Select-Object -First 1
    $s.GpuName = $gpu.Name; $s.GpuDriver = $gpu.DriverVersion
    $s.Screen = "$($gpu.CurrentHorizontalResolution) x $($gpu.CurrentVerticalResolution) à $($gpu.CurrentRefreshRate) Hz"
    $cs = Get-CimInstance Win32_ComputerSystem
    $s.Model = "$($cs.Manufacturer) $($cs.Model)"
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

# ---------------------------------------------------------------- Capteurs du processeur via LibreHardwareMonitor (mode administrateur + pilote PawnIO)
$LhmCollector = {
    $ErrorActionPreference = 'SilentlyContinue'
    $st = @{ State = 'loading' }
    $sync.Lhm = $st
    try {
        [void][Reflection.Assembly]::LoadFrom((Join-Path $sync.LhmDir 'LibreHardwareMonitorLib.dll'))
        $c = New-Object LibreHardwareMonitor.Hardware.Computer
        $c.IsCpuEnabled = $true
        $c.Open()
        $cpu = $c.Hardware | Where-Object { "$($_.HardwareType)" -eq 'Cpu' } | Select-Object -First 1
        if (-not $cpu) { $sync.Lhm = @{ State = 'nocpu' }; return }
        while ($sync.Run) {
            $cpu.Update()
            $d = @{ State = 'ok'; CpuTemp = $null; CpuPower = $null; CoreMax = $null }
            foreach ($s in $cpu.Sensors) {
                $v = $s.Value
                if ($null -eq $v) { continue }
                $t = "$($s.SensorType)"
                if ($t -eq 'Temperature' -and $s.Name -match 'Tctl|Tdie|Package') { if ($v -gt 0 -and ($null -eq $d.CpuTemp -or $v -gt $d.CpuTemp)) { $d.CpuTemp = [double]$v } }
                elseif ($t -eq 'Power' -and $s.Name -eq 'Package' -and $v -gt 0) { $d.CpuPower = [double]$v }
                elseif ($t -eq 'Clock' -and $s.Name -match '^Core #\d+$' -and $v -gt 0) { if ($null -eq $d.CoreMax -or $v -gt $d.CoreMax) { $d.CoreMax = [double]$v } }
            }
            if ($null -eq $d.CpuTemp) { $d.State = 'nodriver' }
            $sync.Lhm = $d
            Start-Sleep -Milliseconds 1000
        }
        $c.Close()
    } catch { $sync.Lhm = @{ State = 'error'; Error = "$($_.Exception.Message)" } }
}

function Start-Collector($code) {
    $rs = [runspacefactory]::CreateRunspace(); $rs.Open()
    $rs.SessionStateProxy.SetVariable('sync', $sync)
    $ps = [powershell]::Create(); $ps.Runspace = $rs
    [void]$ps.AddScript($code); [void]$ps.BeginInvoke()
}
