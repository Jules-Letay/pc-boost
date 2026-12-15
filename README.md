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

**Jeu**
- **Mode Jeu** en un clic : mode d'alimentation Performance, priorité haute pour le jeu, fermeture des applications inutiles en arrière-plan, pause de Windows Update. Tout revient comme avant à la fin. Le jeu est détecté automatiquement (programme qui utilise le plus la carte graphique).
- **Panneau en jeu** : petit affichage toujours visible par-dessus le jeu (FPS, 1 % bas, charge et températures du processeur et de la carte graphique, mémoire), qui laisse passer les clics.
- **FPS** mesurés par [PresentMon](https://github.com/GameTechDev/PresentMon) (Intel, licence MIT), en mode administrateur.
- **Sessions de jeu** : résumé de chaque partie (durée, températures maximales et moyennes, FPS moyens, charge).

**Système**
- **Icône près de l'horloge** : la surveillance continue quand la fenêtre est fermée ; températures visibles au survol.
- **Notifications Windows** en cas de surchauffe du processeur ou de la carte graphique, de mémoire pleine ou à la fin d'une session de jeu.
- **Programmes au démarrage** : liste avec éditeur et mémoire utilisée, activation ou désactivation en un clic.
- **Espace disque** : plus gros dossiers et fichiers, avec un bouton pour les ouvrir dans l'Explorateur (rien n'est supprimé automatiquement).
- **Rapport à envoyer** : fichier sur le Bureau avec le matériel, les capteurs, les tests et les journaux, pour obtenir de l'aide.
- **Mises à jour automatiques** : PC Boost signale les nouvelles versions publiées sur GitHub et les installe en un clic (fichier vérifié par son empreinte SHA-256).
- **Optimisation** : fichiers temporaires, mémoire, cache DNS, mode d'alimentation, applications en arrière-plan.
- **Programmes** : les plus gourmands en processeur et en mémoire, avec fermeture protégée.
- **Informations système** : processeur, mémoire, carte graphique, disques, batterie, rapport copiable.

| Moniteur | Test de stabilité | Thème clair |
|---|---|---|
| ![Moniteur](assets/captures/moniteur.png) | ![Test de stabilité](assets/captures/test-stabilite.png) | ![Thème clair](assets/captures/theme-clair.png) |

## Compatibilité

Windows 10 et 11 en 64 bits, PC portables et PC fixes, toutes marques.

| | Sans module | Avec le module de capteurs |
|---|---|---|
| Charge processeur, mémoire, disques, réseau, tests | Oui | Oui |
| Charge des cartes graphiques (chaque carte séparément) | Oui | Oui |
| Température processeur Intel / AMD | Selon le PC | Oui (mode administrateur + PawnIO) |
| Température cartes graphiques AMD | Oui | Oui |
| Température, puissance et ventilateur des cartes NVIDIA / Intel | Non | Oui |
| Ventilateurs et températures de la carte mère (PC fixe) | Non | Oui (mode administrateur + PawnIO) |
| Batterie (PC portable) | Oui | Oui |

Sur un PC fixe, la carte « Batterie » du tableau de bord est remplacée par « Ventilateurs et consommation ».

## Installation

1. Télécharger **`PCBoost-Setup.exe`** depuis la page [Releases](../../releases).
2. Le lancer et accepter la demande d'autorisation de Windows (une seule fois). Windows SmartScreen peut afficher un avertissement car l'installateur n'est pas signé : cliquer sur « Informations complémentaires », puis « Exécuter quand même ».
3. Laisser les options cochées et cliquer sur **Installer**.

L'installateur, en une fois :
- installe PC Boost dans `%LOCALAPPDATA%\PC Boost` et crée les raccourcis (menu Démarrer, Bureau) ;
- télécharge le module de capteurs [LibreHardwareMonitor](https://github.com/LibreHardwareMonitor/LibreHardwareMonitor) et le pilote [PawnIO](https://github.com/namazso/PawnIO.Setup) depuis leurs pages officielles, avec vérification de l'empreinte SHA-256 ;
- règle PC Boost pour s'ouvrir à chaque démarrage, en mode administrateur sans demande de confirmation, pour que toutes les températures s'affichent.

Désinstallation : Paramètres Windows → Applications → PC Boost → Désinstaller.

**Version portable** : `PCBoost.exe` se lance sans installation (module de capteurs à installer depuis la page Paramètres de l'app).

### Installer le module de capteurs plus tard

Si l'option n'a pas été cochée à l'installation :

1. Dans PC Boost, page **Paramètres → Module de capteurs**, cliquer sur « Installer le module de capteurs ». Le fichier officiel de [LibreHardwareMonitor](https://github.com/LibreHardwareMonitor/LibreHardwareMonitor) 0.9.6 est téléchargé et vérifié (empreinte SHA-256).
2. Pour le processeur et la carte mère : cliquer sur « Télécharger le pilote PawnIO », installer `PawnIO_setup.exe`.
3. Redémarrer PC Boost et cliquer sur « Passer en administrateur ».

La température de la puce graphique AMD Radeon est lue directement dans le pilote AMD, sans rien installer.

## Construire l'exe

Aucun outil à installer : le compilateur C# fourni avec Windows suffit.

```powershell
powershell -STA -ExecutionPolicy Bypass -File outils\construire.ps1
```

Le script crée `dist\PCBoost.exe` (l'application) et `dist\PCBoost-Setup.exe` (l'installateur, source dans `installateur/`). Le logo se régénère avec `outils\creer-logo.ps1`.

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
