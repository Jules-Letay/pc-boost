# Construit dist\PCBoost.exe : un seul fichier qui contient toute l'application.
# Usage : powershell -STA -ExecutionPolicy Bypass -File outils\construire.ps1
# Necessite seulement Windows (compilateur C# du .NET Framework 4, present sur tous les PC Windows 10/11).

$ErrorActionPreference = 'Stop'
$root = Split-Path -Parent $PSScriptRoot
Set-Location $root

# Version lue dans PCBoost.ps1
$version = ([regex]::Match((Get-Content 'PCBoost.ps1' -Raw), "\`$AppVersion = '([\d.]+)'")).Groups[1].Value
if (-not $version) { throw 'Version introuvable dans PCBoost.ps1' }

# Logo (genere s'il manque)
if (-not (Test-Path 'assets\logo.ico')) { & "$PSScriptRoot\creer-logo.ps1" }

$csc = Join-Path $env:windir 'Microsoft.NET\Framework64\v4.0.30319\csc.exe'
if (-not (Test-Path $csc)) { $csc = Join-Path $env:windir 'Microsoft.NET\Framework\v4.0.30319\csc.exe' }
New-Item -ItemType Directory -Path 'dist', 'obj' -Force | Out-Null

@"
using System.Reflection;
[assembly: AssemblyTitle("PC Boost")]
[assembly: AssemblyProduct("PC Boost")]
[assembly: AssemblyDescription("Surveillance, tests et optimisation du PC")]
[assembly: AssemblyVersion("$version.0")]
[assembly: AssemblyFileVersion("$version.0")]
"@ | Set-Content 'obj\Version.cs' -Encoding UTF8

$files = 'PCBoost.ps1', 'PCBoost_moteur.ps1', 'PCBoost_pages.ps1', 'PCBoost_graphes.ps1', 'PCBoost_jeu.ps1', 'PCBoost_outils.ps1', 'PCBoost.xaml', 'assets\logo.ico', 'assets\logo.png'
$res = $files | ForEach-Object { "/resource:$_,$($_.Replace('\', '/'))" }

& $csc /nologo /target:winexe /platform:anycpu /optimize+ /utf8output `
    /win32icon:assets\logo.ico /out:dist\PCBoost.exe /r:System.Windows.Forms.dll @res lanceur\Lanceur.cs obj\Version.cs
if ($LASTEXITCODE -ne 0) { throw "Échec de la compilation ($LASTEXITCODE)" }
$exe = Get-Item 'dist\PCBoost.exe'
"PCBoost.exe $version construit : {0:N0} Ko" -f ($exe.Length / 1KB)

# Installateur : contient PCBoost.exe et le logo, demande les droits administrateur
@"
using System.Reflection;
[assembly: System.Runtime.Versioning.TargetFramework(".NETFramework,Version=v4.8", FrameworkDisplayName = ".NET Framework 4.8")]
[assembly: AssemblyTitle("Installation de PC Boost")]
[assembly: AssemblyProduct("PC Boost")]
[assembly: AssemblyCompany("Jules Letay")]
[assembly: AssemblyDescription("Installation de PC Boost")]
[assembly: AssemblyVersion("$version.0")]
[assembly: AssemblyFileVersion("$version.0")]
"@ | Set-Content 'obj\VersionSetup.cs' -Encoding UTF8
& $csc /nologo /target:winexe /platform:anycpu /optimize+ /utf8output `
    /win32icon:assets\logo.ico /win32manifest:installateur\setup.manifest /out:dist\PCBoost-Setup.exe `
    /r:System.Windows.Forms.dll /r:System.Drawing.dll /r:System.Management.dll /r:System.IO.Compression.dll /r:System.IO.Compression.FileSystem.dll `
    '/resource:dist\PCBoost.exe,PCBoost.exe' '/resource:assets\logo.ico,logo.ico' '/resource:assets\logo.png,logo.png' `
    installateur\Installateur.cs obj\VersionSetup.cs
if ($LASTEXITCODE -ne 0) { throw "Échec de la compilation de l'installateur ($LASTEXITCODE)" }
"PCBoost-Setup.exe $version construit : {0:N0} Ko" -f ((Get-Item 'dist\PCBoost-Setup.exe').Length / 1KB)
