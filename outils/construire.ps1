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

$files = 'PCBoost.ps1', 'PCBoost_moteur.ps1', 'PCBoost_pages.ps1', 'PCBoost_graphes.ps1', 'PCBoost.xaml', 'assets\logo.ico', 'assets\logo.png'
$res = $files | ForEach-Object { "/resource:$_,$($_.Replace('\', '/'))" }

& $csc /nologo /target:winexe /platform:anycpu /optimize+ /utf8output `
    /win32icon:assets\logo.ico /out:dist\PCBoost.exe /r:System.Windows.Forms.dll @res lanceur\Lanceur.cs obj\Version.cs
if ($LASTEXITCODE -ne 0) { throw "Échec de la compilation ($LASTEXITCODE)" }
$exe = Get-Item 'dist\PCBoost.exe'
"PCBoost.exe $version construit : {0:N0} Ko" -f ($exe.Length / 1KB)
