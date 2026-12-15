<p align="center">
  <img src="assets/logo.png" width="128" alt="Logo PC Boost">
</p>

<h1 align="center">PC Boost</h1>

<p align="center">
  Surveillance des capteurs, tests de stabilité et optimisation pour Windows 10 et 11.<br>
  Interface inspirée des outils de diagnostic comme OCCT, thème sombre ou clair.
</p>

<p align="center">
  <img src="assets/captures/tableau-de-bord.png" width="860" alt="Tableau de bord">
</p>

## Fonctions

**Surveillance**
- **Tableau de bord** : jauges (charge du processeur, température, mémoire, carte graphique), graphiques des 2 dernières minutes, batterie, stockage, alertes.
- **Moniteur** : choisir les capteurs à suivre, chacun avec son graphique en direct, son minimum, son maximum et sa moyenne.
- **Capteurs** : tableau complet (actuel, minimum, maximum, moyenne) et enregistrement dans un fichier CSV.
- **Barre d'état** avec alertes de température et de mémoire, seuils réglables.

**Tests et banc d'essai** (avec historique)
- **Stabilité du processeur** : pleine charge avec vérification de chaque calcul, arrêt automatique en cas de surchauffe, de batterie faible ou d'erreur.
- **Mémoire** : écriture et vérification de motifs pour détecter une barrette défectueuse.
- **Vitesse du disque** : écriture et lecture sans le cache de Windows, lecture aléatoire 4 Ko (IOPS).
- **Score du processeur** : un cœur et tous les cœurs, pour comparer avant et après une optimisation.

**Système**
- **Optimisation** : fichiers temporaires, mémoire, cache DNS, mode d'alimentation, applications en arrière-plan.
- **Programmes** : les plus gourmands en processeur et en mémoire, avec fermeture protégée.
- **Informations système** : processeur, mémoire, carte graphique, disques, batterie, rapport copiable.

| Moniteur | Test de stabilité | Thème clair |
|---|---|---|
| ![Moniteur](assets/captures/moniteur.png) | ![Test de stabilité](assets/captures/test-stabilite.png) | ![Thème clair](assets/captures/theme-clair.png) |

## Installation

1. Télécharger **`PCBoost.exe`** depuis la page [Releases](../../releases).
2. Le lancer. Au premier démarrage, Windows SmartScreen peut afficher un avertissement car l'exe n'est pas signé : cliquer sur « Informations complémentaires », puis « Exécuter quand même ».

Les réglages et les journaux sont enregistrés dans `%LOCALAPPDATA%\PC Boost`.

### Température du processeur (facultatif)

Sur beaucoup de PC portables, Windows ne transmet pas la température du processeur. Pour l'afficher :

1. Télécharger [LibreHardwareMonitor](https://github.com/LibreHardwareMonitor/LibreHardwareMonitor/releases) (`LibreHardwareMonitor.zip`) et le décompresser dans un dossier `Capteurs`, à côté de `PCBoost.exe` ou dans `%LOCALAPPDATA%\PC Boost\Capteurs`.
2. Installer le pilote [PawnIO](https://github.com/namazso/PawnIO.Setup/releases) (`PawnIO_setup.exe`).
3. Dans PC Boost, cliquer sur « Passer en administrateur ».

La température de la puce graphique AMD Radeon est lue directement dans le pilote AMD, sans rien installer.

## Construire l'exe

Aucun outil à installer : le compilateur C# fourni avec Windows suffit.

```powershell
powershell -STA -ExecutionPolicy Bypass -File outils\construire.ps1
```

L'exe est créé dans `dist\PCBoost.exe`. Le logo se régénère avec `outils\creer-logo.ps1`.

## Organisation du code

| Fichier | Rôle |
|---|---|
| `PCBoost.ps1` | Cœur : thème, capteurs, moniteur, mise à jour de l'affichage |
| `PCBoost_pages.ps1` | Pages : tests, optimisation, programmes, système, paramètres |
| `PCBoost_graphes.ps1` | Graphiques à plusieurs courbes et jauges |
| `PCBoost_moteur.ps1` | Lecture des capteurs, tests (code natif C#), actions d'optimisation |
| `PCBoost.xaml` | Mise en page de l'interface (WPF) |
| `lanceur/Lanceur.cs` | Lanceur `.exe` qui contient et démarre l'application |
| `outils/` | Construction de l'exe et génération du logo |

L'application peut aussi se lancer sans exe : `powershell -STA -ExecutionPolicy Bypass -File PCBoost.ps1`.
