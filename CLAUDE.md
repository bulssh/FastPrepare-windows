# CLAUDE.md — reprise du projet dans Claude Code

Ce fichier est lu au début de chaque session Claude Code. Il résume tout ce qu'il faut savoir pour
continuer le projet sans l'historique des conversations précédentes. Les détails sont dans
`docs/architecture_plan.md` (plan, décisions DEC1 à DEC40, journal des itérations), `docs/recette.md`
(recettes manuelles) et `docs/CONTRIBUTING.md` (règles de code). En cas de doute, ces documents font foi.

## Le projet

Outil **universel** de préparation de postes Windows 11, lancé depuis une clé USB par un technicien :
interface WPF en Windows PowerShell 5.1, composants natifs uniquement (winget autorisé), **mode réel
par défaut** depuis le 17 novembre 2026 (DEC6, après les recettes en mode réel), `Lancer.cmd -Simulation`
pour un essai à blanc. Il ne cite aucun client ni aucune entreprise : aucun nom de client dans le
code, la documentation, les profils d'exemple ou les messages.

Le dépôt a été repris à neuf (un seul commit de départ) à partir d'une base existante. Il est
**totalement indépendant** de tout autre dépôt : ne jamais ajouter d'autre `remote`, ne jamais citer ni
contacter un autre dépôt, ne jamais réintroduire d'ancien historique.

## Façon de travailler avec Yanis (propriétaire du projet)

- Répondre en **français**.
- **Une étape à la fois** ; ne rien supposer sans lui demander. Pour une décision qui peut aller dans
  les deux sens, poser la question avant d'agir.
- Il est l'**exécutant** : quand une action doit être faite par lui (dans la VM, sur GitHub, sur son
  poste), lui donner l'instruction exacte et attendre son retour.
- Dans tout tableau récapitulatif, mettre les **liens directement dans le tableau**.
- Dire clairement ce qui a été vérifié et ce qui ne l'a pas été.

## Règles de fond (ne pas les assouplir sans son accord)

- **Jamais de redémarrage automatique** (ni dans l'outil, ni par un installateur : `/norestart`).
- **Mots de passe** : saisis à chaque préparation, en `SecureString` de bout en bout ; jamais écrits
  sur la clé, dans un profil, dans le journal ni dans un fichier (DEC15, DEC27). La lecture d'un mot
  de passe en clair est interdite (`tests/Architecture.Tests.ps1`).
- **Renommage du poste** : fait à la main avant l'outil ; l'outil n'affiche qu'un rappel (DEC22).
- **À la main, hors outil** : BitLocker, connexion du compte 365, redémarrage final.
- **Échec d'une étape** : écrit au journal, l'exécution continue avec les suivantes.
- **Coupure d'internet** : `ERREUR` seulement au-delà de `Connectivity.GraceSeconds` (DEC28).
- **Codes de sortie des utilitaires constructeur** : sens dans `Update.ExitCodeMessages`, seulement
  d'après la documentation de l'éditeur (DEC29).
- **Jonction au domaine** : toujours la dernière action, sans redémarrage, pas de champ OU (DEC26).
- **Lecteurs réseau** : mappage persistant écrit dans la ruche de l'utilisateur de la session
  ouverte ; **aucun script ni tâche planifiée laissés sur le poste** (DEC25).
- `config.json` est écrit à la main, jamais par l'outil (DEC17) ; les profils `profils\*.json` sont
  écrits par l'outil, sans mot de passe (DEC27). `profils\` n'est pas versionné (liens RMM et
  antivirus propres à un client).
- Office : ODT dans `C:\ODT`, XML généré à la volée. Utilitaires constructeur : Dell, HP, Lenovo,
  Fujitsu uniquement. Logiciels de base : Adobe Reader, Chrome, Firefox (fr), 7-Zip (Claude retiré :
  son paquet ne s'installe que pour la session du technicien, DEC30).

## Architecture en bref

Quatre modules dans `src/` (couches vérifiées par les tests) : `FastPrepare.Core` (règles pures),
`FastPrepare.Infrastructure` (seul accès au système), `FastPrepare.Application` (étapes, plan,
moteur), `FastPrepare.UI` (WPF : coquille `MainWindow`, une section par fragment XAML).
Le parcours de l'interface est décrit dans `Core/Public/Wizard.ps1` : Poste, Nettoyage, Comptes et
domaine, Installations, Système et réseau, Vérifications, Récapitulatif, puis hors parcours :
Profils entreprise (création et mise à jour ; le menu latéral ne fait que choisir), Catalogue
logiciels et Analyse de disque (outil en lecture seule, itération 19). Une action = un bouton,
toujours en bas à droite (pied de la fenêtre : Suivant, « Tout tester », Lancer).
À côté de la fenêtre, `FastPrepare.Cli.ps1` (DEC41) : même chaîne (relevé, plan, moteur) sans WPF,
contrat dans `Core/Public/CliContract.ps1`, répartition dans `Application/Cli.ps1`, référence
pour un agent dans `docs/cli.md` (à tenir à jour avec `help`).
19 étapes d'exécution, ordre dans `Application/StepOrder.ps1`. Recettes pour ajouter une étape, une
section, un logiciel : `docs/architecture_plan.md` §10.

## Commandes

| Commande | Rôle |
|---|---|
| `tools\Invoke-Lint.ps1` | PSScriptAnalyzer + encodages (doit être sans constat) |
| `tools\Invoke-TestsCi.ps1` | Tous les tests, un processus par fichier, délai maximal (méthode recommandée) |
| `tools\Invoke-Tests.ps1` | Tous les tests dans un seul processus |
| `tools\Invoke-VmCheck.ps1` | Sur un poste de test : relevé réel en lecture, simulation complète, construction de la fenêtre, ligne de commande dans de vrais processus ; écrit `resultat-vm.txt` |
| `FastPrepare.Cli.ps1 -Action help` | Ligne de commande (DEC41) : contrat JSON ; `inspect` relève le poste et `plan -RequestFile` construit le plan, en lecture seule ; `apply -PlanFile` l'exécute après contrôles et confirmation (`oui`, mode réel), `status -RunId` relit l'état écrit sur la clé ; verrou commun avec la fenêtre |
| `Lancer.cmd -Simulation` | L'outil, sans rien modifier (**toujours ce mode-là hors VM** : sans paramètre, l'outil s'ouvre en mode réel) |

L'intégration continue (`.github/workflows/ci.yml`, Windows PowerShell 5.1) lance les trois premières
à chaque envoi sur `main`. État au 6 décembre 2026 : 2 348 tests, lint sans constat, vérification sans
fenêtre réussie sur le poste de développement. Pour compter les tests, additionner les lignes
`TOTAL passed=` affichées par `Invoke-TestsCi.ps1`, pas les fichiers de `tools\out` : des fichiers de
tests de même nom dans plusieurs dossiers y écrasent leur résultat.

## Pièges déjà rencontrés

- Sous 5.1, `@($liste)` sur une `System.Collections.Generic.List[object]` lève « Argument types do not
  match » : utiliser `.ToArray()`.
- PowerShell ne distingue pas la casse des variables : une variable locale `$account` écrase le
  paramètre `$Account`. Nommer différemment.
- **Un test ne doit jamais agir sur le poste qui l'exécute** : tout appel système est simulé (un test
  lançait autrefois une vraie recherche Windows Update). En cas de doute, lancer les tests dans la VM.
- **Ni dépendre de ce qui y est installé** : un test qui lit le vrai registre passe sur un poste avec
  Office et échoue sur la machine de l'intégration continue (constaté avec `Get-InstalledOfficeKind`).
  Simuler aussi les fonctions de détection, et regarder l'onglet Actions après chaque envoi.
- Modules en `StrictMode` : un simulacre auquel manque une propriété lue par le code casse le test ;
  compléter les simulacres (`New-TestSnapshot`) à chaque nouvelle propriété.
- `0xFFFFFFFF` vaut -1 (Int32) : écrire `[int64]4294967295`. Simuler `Invoke-CimMethod` demande une
  vraie `CimInstance` (`New-CimInstance -ClientOnly`).
- Encodages : `.ps1/.psm1/.psd1` en UTF-8 **avec BOM** et CRLF ; `.xaml/.json/.md` en CRLF sans BOM.
- WPF ne s'affiche pas à travers SSH (pas de bureau) : la construction de la fenêtre se teste avec
  `New-MainWindow` (sans affichage) ; l'affichage réel se vérifie dans la console de la VM.

## Machine virtuelle de test

- Windows 11, accessible en SSH depuis le poste de Yanis : `admin@192.168.56.103` (réseau privé hôte
  VirtualBox). **Le mot de passe n'est jamais écrit dans le dépôt ni dans un fichier** : le demander à
  Yanis ou passer à une authentification par clé.
- Elle a été montée rapidement : Yanis a demandé de la **sécuriser si besoin**. Proposer (et faire
  après son accord) : authentification SSH par clé, mot de passe changé, connexion par mot de passe
  désactivée, SSH limité au réseau privé hôte.
- Avant tout test en **mode réel**, prendre un instantané VirtualBox (`VBoxManage snapshot`) et le
  restaurer ensuite. Ne jamais lancer le mode réel ailleurs que dans la VM.

## Suite du travail (dans l'ordre, une étape à la fois)

Fait au 17 novembre 2026 : vérification dans la VM, sécurisation, recette d'affichage en simulation,
analyse de disque (itération 19), recettes en mode réel des 16 et 17 novembre (toutes les étapes sauf
RMM et antivirus), passage du mode par défaut en réel, `actions/checkout` en v5.

Aussi au 17 novembre 2026 : Lenovo par Commercial Vantage, paquet Enterprise (DEC31, Thin Installer
abandonné), option `SessionOnly` du
catalogue et Claude retiré (DEC30), branches GitHub inutiles supprimées (seule `main` reste),
cahier des charges et maquette (artefacts claude.ai de Yanis) mis à jour jusqu'à DEC30.

Décembre 2026 : retours de deux préparations réelles sur postes Lenovo et d'interface, lots A à G
(DEC39, DEC40, page Vérifications, icônes natives, applications au démarrage ; détail dans
`docs/architecture_plan.md`, cases restantes dans `docs/recette.md`). Les journaux réels restent hors
dépôt (noms de clients, N/S, MAC) : rien de nominatif dans le code, les tests ni la doc.

Le laboratoire de Yanis n'a **ni poste de marque, ni console RMM, ni antivirus** : ces points ne
peuvent pas être vérifiés avant les premières préparations réelles.

1. Premières préparations réelles : confirmer les éditeurs des signatures (outils constructeur DEC38,
   agents RMM et antivirus DEC37), relever au journal les codes de sortie des utilitaires (QO4), le
   chemin de `ducmd.exe`, les options silencieuses RMM et antivirus, l'installation et la mise à jour
   Lenovo (DEC31 : SU Helper ne fait que lancer la session, qui continue en arrière-plan).

## Commits

Conventional Commits en français, une branche par sujet fusionnée dans `main`. Lint et tests verts
avant chaque envoi.
