# FastPrepare — Plan d'architecture cible de l'outil de préparation de poste

- **Version** : 1.4 — itérations 0 à 7 livrées (toutes les étapes du cahier en mode réel) ; itération 8 : création d'une session locale ; itération 9 : catalogue des logiciels modifiable depuis l'onglet « Réglages », avec test sans téléchargement ; itération 10 : source winget vérifiée au démarrage et réparée une fois automatiquement ; itération 11 : réparation complète de la source winget, sans intervention (installation de son paquet de données) ; itération 12 : alignement sur le cahier des charges du 14 novembre 2026 (renommage hors outil, rappels, logiciels de base) ; recette sur postes de test en attente
- **Date** : 2026-11-14
- **Portée** : tout le dépôt (`Lancer.cmd`, `Preparation.ps1`, `config.json`, `logos/`, `logs/`)
- **Sources** : [`Preparation.ps1`](../Preparation.ps1) (état « Étape 1 : interface + détections, bouton Lancer en simulation ») · [`config.json`](../config.json) · [`Lancer.cmd`](../Lancer.cmd) · `Cahier_des_charges__Outil_de_preparation_de_poste.pdf` (9 novembre 2026, maquette validée le 10 novembre 2026) · journaux d'exécution réels dans `logs/`

> **État au 2026-11-10** : les itérations du cahier (0 à 7) sont livrées ; l'itération 8 ajoute la création d'une session locale (§3.3, DEC14 à DEC16), l'itération 9 le catalogue des logiciels modifiable depuis l'interface (DEC17 à DEC19) ; chaque itération du §9 se termine par un paragraphe « État » qui décrit le code réellement livré et ses écarts avec la cible. Les §4 à §8 restent la description de référence.

> Ce document est une **vue d'ensemble** : fichiers, responsabilités, noms des fonctions et ce qu'elles font. Il ne contient volontairement **aucun code**. Il décrivait au départ une **cible** : l'outil actuel tient dans un seul script de 1017 lignes écrit d'un trait, il doit devenir un ensemble de modules PowerShell à responsabilité unique, testables, et où l'ajout d'une étape, d'une marque ou d'un logiciel se fait sans toucher au reste. Les §2 et §3 décrivent l'existant et ses écarts ; les §4 à §8 la cible ; le §9 l'ordre de livraison ; le §10 les recettes d'extension ; le §11 les décisions.

---

## Sommaire

1. [Principes directeurs](#1-principes-directeurs)
2. [État des lieux de l'existant](#2-état-des-lieux-de-lexistant)
3. [Écarts au cahier des charges et évolution de `config.json`](#3-écarts-au-cahier-des-charges-et-évolution-de-configjson)
4. [Arborescence cible](#4-arborescence-cible)
5. [Détail par fichier](#5-détail-par-fichier)
6. [Où vit chaque règle (source unique)](#6-où-vit-chaque-règle-source-unique)
7. [Sécurité et robustesse](#7-sécurité-et-robustesse)
8. [Journal — contrat de traçabilité](#8-journal--contrat-de-traçabilité)
9. [Ordre de développement — itérations](#9-ordre-de-développement--itérations)
10. [Recettes d'extension — ajouter une fonctionnalité](#10-recettes-dextension--ajouter-une-fonctionnalité)
11. [Décisions](#11-décisions)

---

## 1. Principes directeurs

| Principe | Traduction concrète dans cet outil |
|---|---|
| **KISS** | Uniquement des composants fournis avec Windows 11 (contrainte du cahier) : Windows PowerShell 5.1, WPF, BITS, winget. **Aucun module tiers à l'exécution** sur la clé. Quatre modules PowerShell (`.psm1`) par couche, pas plus. Pas de classes PowerShell (§11, DEC1) : des objets `[pscustomobject]` nommés par `PSTypeName` et fabriqués par une fonction `New-*`. Pas de bus d'événements : une file de messages unique entre le moteur et la fenêtre. |
| **Une responsabilité par fichier** | Un fichier = une règle métier, un adaptateur système, une étape d'exécution ou une section d'interface. Aucun fichier ne mélange XAML, accès système et règle de gestion (c'est exactement le défaut de `Preparation.ps1`). Un fichier dépassant ~250 lignes est un signal de découpage. |
| **DRY** | Chaque règle (nom attribué par Windows, stratégie de désinstallation, comptes protégés, XML ODT, ordre d'exécution, correspondance DCU → .NET…) a **un seul** fichier propriétaire (§6). La simulation et l'exécution réelle passent **par le même plan** : la simulation n'est pas une deuxième implémentation qui décrit ce que ferait la première. |
| **Données hors du code** | Règle du cahier : « Liens : jamais dans le code. Une version qui change = une ligne à modifier dans `config.json` ». Étendue : marques, éditions Office, logiciels de la section 8, motifs de détection du constructeur, rappels manuels et durées d'alimentation sont des **données** de `config.json`. Les cards de l'interface sont **générées** depuis la configuration, plus écrites en dur dans le XAML. |
| **Indépendant de l'organisation** | L'outil s'applique à n'importe quel parc : aucun nom de client, de domaine, de tenant, de préfixe de nom d'hôte ni de choix propre à une organisation dans le code, l'interface ou les noms de fichiers. Tout ce qui varie d'un parc à l'autre (marques, éditions et licences Office, logiciels, durées d'alimentation, rappels manuels) est une donnée de `config.json` ; adapter l'outil à un nouveau parc = livrer un autre `config.json`, jamais modifier `src/`. `Architecture.Tests` le contrôle (aucune URL ni nom d'organisation dans `src/`). |
| **Cœur pur, bords impurs** | Les décisions (nom attribué par Windows, commande de désinstallation silencieuse, XML ODT, runtime .NET requis, présélection de la marque, ordre des actions) sont des **fonctions pures** de `FastPrepare.Core` : aucune lecture de registre, de WMI, de fichier ni de contrôle WPF. Elles se testent avec Pester sur n'importe quel poste, y compris sans droits administrateur. Les accès au système vivent dans `FastPrepare.Infrastructure`, derrière des fonctions fines que les tests remplacent par des `Mock`. |
| **Sécurisé par défaut** | Mode **simulation par défaut** tant que le moteur réel n'est pas recetté (§11, DEC6). Aucun `Invoke-Expression`. Un processus externe se lance par un point de passage unique, avec chemin d'exécutable et arguments séparés. Tout exécutable téléchargé est vérifié (signature Authenticode, empreinte si connue) avant d'être lancé. Toute suppression de dossier passe une garde de chemin. Jamais de redémarrage automatique (cahier). |
| **Fenêtre toujours réactive** | Exigence du cahier. Le thread de l'interface ne fait **que** de l'affichage. Détections, téléchargements anticipés et exécution du plan tournent dans un *runspace* d'arrière-plan ; ils publient leurs messages dans une file que la fenêtre vide sur un minuteur. |
| **Échec isolé** | Exigence validée du cahier : « Si une étape échoue, l'outil la note en rouge dans le journal et passe à la suivante. » Le moteur capture l'erreur **d'une action**, la journalise et continue ; une étape n'arrête jamais l'exécution des suivantes. Le rapport final récapitule réussites, échecs et actions manuelles. |
| **Observable par le journal** | Le journal est la seule trace laissée au technicien et au support (le poste est ensuite redémarré). Chaque action journalise son début, sa commande effective, son code de sortie et sa durée (§8). |

**Compatibilité** : cible unique Windows 11, Windows PowerShell **5.1** (pas PowerShell 7 : absent d'une installation neuve). Tout le code doit rester compatible 5.1 : pas d'opérateur ternaire, pas de `??`, pas de `ForEach-Object -Parallel`, pas de `Test-Json`.

**Encodage** : tous les `.ps1`, `.psm1`, `.psd1` sont enregistrés en **UTF-8 avec BOM** (sans BOM, PowerShell 5.1 lit le fichier en ANSI et casse les accents des messages ; l'existant respecte déjà cette règle). Les `.cmd` sont en **CRLF** (un `.cmd` en LF peut mal interpréter les étiquettes et les blocs). `.editorconfig` et `.gitattributes` portent ces deux règles ; l'outil de lint les vérifie (§5.9).

**Conventions** : verbes PowerShell approuvés (`Get-Verb`), noms de fonctions au singulier, paramètres nommés explicites, messages utilisateur en français, identifiants de code en anglais. Un test Pester `*.Tests.ps1` par fichier de `Core` et par étape, sous `tests/` en miroir de `src/`.

---

## 2. État des lieux de l'existant

### 2.1 Ce qui est solide et conservé (sur le fond, déplacé sur la forme)

| Élément | Emplacement actuel | Pourquoi on le garde |
|---|---|---|
| Lanceur avec élévation | `Lancer.cmd` | Conforme au cahier : demande les droits administrateur, contourne la politique d'exécution pour le seul processus, force `-STA` requis par WPF. |
| Vérification des droits au démarrage | `Preparation.ps1:16-21` | Échec immédiat et lisible si l'outil est lancé sans élévation. |
| Repli du journal sur `%TEMP%` si la clé est en lecture seule | `Preparation.ps1:32-42` | Bon réflexe ; il manque seulement la mention de ce repli dans le rapport final (§3, E7). |
| Détection de la stratégie de désinstallation | `Get-UninstallPlan`, `Preparation.ps1:484-515` | Couvre exactement le tableau du cahier (QuietUninstallString, MSI par GUID, Inno Setup `unins000.exe`, NSIS par signature « Nullsoft », sinon assistant). Devient une fonction pure de `Core` (la lecture du fichier exécutable reste dans `Infrastructure`). |
| Filtre des logiciels « comme le Panneau de configuration » | `Get-InstalledSoftware`, `:517-543` | Les bons critères (`SystemComponent`, `ParentKeyName`, `ReleaseType`, dédoublonnage nom + version, trois ruches). |
| Comptes exclus d'office | `Get-RemovableLocalUsers`, `:545-564` | RID 500, 501, 503, 504 et compte connecté : correspond mot pour mot au cahier. Repli `Win32_UserAccount` si `Get-LocalUser` est indisponible. |
| Validation du nom d'hôte | `Test-HostName`, `:748-751` | 15 caractères, lettres, chiffres, tiret, pas uniquement des chiffres, pas de tiret en début ou fin. |
| Génération du XML ODT | `Get-OfficePlan`, `:791-814` | Contenu juste (64 bits, `MatchOS`, `ExcludeApp`, aucune ligne Teams, aucune clé). Seul le couplage à l'interface pose problème (D5). |
| Test de connexion non bloquant | `:969-992` | `HttpClient.GetStringAsync` sondé par un `DispatcherTimer` : n'immobilise pas la fenêtre. Le principe est conservé, encapsulé (§5.7). |
| Charte visuelle | XAML `:47-418` | Maquette validée le 10/11/2026 : styles `Section`, `H2`, `Card`, `Pill`, `Primary`, pastilles de couleur. Conservée à l'identique, extraite dans des fichiers XAML. |
| Format du journal et de l'inventaire | `Write-Log`, `:438-460` ; `:686-708` | `HH:mm:ss [NIVEAU] message`, niveaux `INFO/OK/ERREUR/ATTN/SIMU`, fichiers `Journal_<hôte>_<horodatage>.log` et `Inventaire_<N/S>_<horodatage>.txt`. Le format est un contrat (§8). |

### 2.2 Dette à résorber dès l'itération 0

| # | Constat | Emplacement | Correction cible |
|---|---|---|---|
| D1 | **Monolithe** : XAML (370 lignes), détections, règles d'interface, simulation et gestionnaires d'événements dans un seul fichier. Toute évolution touche ce fichier ; aucune partie ne se teste isolément. | `Preparation.ps1` | Découpage en quatre modules (`Core`, `Infrastructure`, `Application`, `UI`) et fichiers XAML séparés (§4). `Preparation.ps1` ne garde que l'ordre de démarrage. |
| D2 | **La simulation est une seconde implémentation** : `Invoke-Simulation` réécrit, sous forme de chaînes, ce que devrait faire le moteur ; l'ordre d'exécution du cahier est codé en dur dans des numéros de message (« 3. », « 5. »…). Le moteur réel devra tout réécrire et les deux divergeront. | `Invoke-Simulation`, `:847-910` | Un **plan d'exécution** unique (liste ordonnée d'actions) construit par les étapes ; le moteur l'exécute en mode `Simulation` (journalise chaque action) ou `Real` (l'exécute). L'ordre vit dans un seul fichier, `StepOrder.ps1`. |
| D3 | **Ajouter une marque = quatre endroits** : ToggleButton en dur dans le XAML, tableau des logos `@('dell','ImgDell')…`, `switch -Regex` de présélection, entrée de `config.json`. | `:299-326`, `:711-724`, `:727-732` | Cards **générées** depuis `config.Utilities` (libellé, sous-titre, logo, motif de constructeur). Ajouter une marque = un bloc dans `config.json` + un logo (§10.2). |
| D4 | **Éditions Office en dur dans le script** (`ProductId`, `Channel`) alors que ce sont des données qui évoluent avec les licences Microsoft ; même chose pour les quatre cards Office du XAML. | `$script:OfficeEditions`, `:741-746` ; XAML `:336-347` | `config.Office.Editions` ; cards générées (§3, C5). |
| D5 | **Règle métier couplée aux contrôles WPF** : `Get-OfficePlan` lit directement `$UI.PillNoTeams.IsChecked` et les cases d'inclusion ; `Update-LaunchState` lit `$UI.ChkHost`. Rien n'est testable sans fenêtre. | `:791-814`, `:753-760` | L'interface produit un objet **Selection** (données pures) ; `Core` en déduit le XML (`New-OdtInstallXml`) et `Application` le plan. |
| D6 | **État global diffus** : une quinzaine de variables `$script:` (`NetOk`, `NetKnown`, `Manufacturer`, `Serial`, `Adapters`, `InventoryText`, `OneDriveFolder`, `AppChecks`…) lues et écrites partout. | tout le fichier | Un objet **Context** (configuration, chemins, mode, journal) et un objet **MachineSnapshot** (résultat des détections) passés explicitement en paramètre. L'état propre à l'interface reste dans le module `UI`. |
| D7 | **Détections sur le thread de l'interface** : lecture complète (jusqu'à 10 Mo) de chaque désinstalleur pour y chercher « Nullsoft », comptage récursif du dossier OneDrive, requêtes WMI. La fenêtre gèle au démarrage et gèlera pendant les installations. Contraire au cahier (« Fenêtre réactive »). | `Test-NsisUninstaller` `:474-482`, `:680`, `Initialize-Detections` | Détections et exécution dans un runspace d'arrière-plan (`BackgroundRunner`) ; la signature NSIS est cherchée dans les 512 premiers Ko seulement (la chaîne figure dans l'en-tête de l'archive). |
| D8 | **Le journal dépend de la fenêtre** : `Write-Log` écrit dans `$UI.RtbLog`. Inutilisable avant la création de la fenêtre et depuis un runspace (le moteur réel ne pourrait pas journaliser). | `Write-Log`, `:438-460` | `Logging` dans `Infrastructure` : écriture fichier + publication dans une file thread-safe ; la vue du journal (`LogView`) vide la file côté interface. |
| D9 | **Commandes constructeur en chaînes shell** : `"%ProgramFiles%\Dell\…\dcu-cli.exe" /applyUpdates -reboot=disable` mêle chemin, variables d'environnement et arguments ; l'exécuter demanderait `cmd /c` ou `Invoke-Expression`. | `config.json` `UpdateCommand` | Configuration structurée `FilePath` + `Arguments` (§3, C3) ; lancement par `Invoke-ExternalProcess` uniquement. |
| D10 | **Erreurs avalées** : `catch { }` sur l'écriture du journal et le chargement des logos ; `$ErrorActionPreference = 'Continue'` global. Un échec silencieux est impossible à diagnostiquer après redémarrage. | `:11`, `:444`, `:722` | `$ErrorActionPreference = 'Stop'` dans chaque module, erreurs capturées **au niveau de l'action** par le moteur et journalisées ; échec d'écriture du journal fichier signalé une fois dans la fenêtre. |
| D11 | **Constantes magiques** : délai de 5 s codé en dur après une erreur de test réseau (alors que l'intervalle est en configuration), délai HTTP de 4 s, plage de RID exclus, largeurs de colonnes. | `:990`, `:970`, `:560` | Délais dans `config.Connectivity` ; RID protégés dans `Core/LocalAccountPolicy.ps1` (règle unique). |
| D12 | **Rappels manuels écrits deux fois**, avec des listes différentes : le mémo de la fenêtre et le message final du journal. | XAML `:410-411`, `:909` | `config.ManualReminders`, lu par le mémo et par le rapport final. |
| D13 | **Mode simulation codé en dur** (`$script:Simulation = $true`), sans moyen de le changer sans éditer le script. | `:9` | Mode porté par le `Context`, issu de `config.Execution.DefaultMode` et surchargé par `Lancer.cmd -Real` (§5.1). |
| D14 | **Ni tests, ni analyse statique, ni procédure de livraison sur clé** : la clé reçoit ce qu'il y a dans le dossier, journaux de test compris. | — | `tests/` (Pester 5, poste de développement uniquement), `tools/Invoke-Lint.ps1` (PSScriptAnalyzer), `tools/Build-Usb.ps1` (copie du seul nécessaire). |
| D15 | **Lanceur dépendant du `PATH`** : `powershell.exe` est résolu par le `PATH` ; aucun argument n'est transmis au script. | `Lancer.cmd` | Chemin absolu `%SystemRoot%\System32\WindowsPowerShell\v1.0\powershell.exe` ; arguments transmis (`%*`). |

---

## 3. Écarts au cahier des charges et évolution de `config.json`

### 3.1 Écarts fonctionnels

L'existant est volontairement une « étape 1 ». La confrontation au cahier fait apparaître les écarts suivants ; chacun a son itération au §9.

| # | Exigence du cahier | État actuel | Cible |
|---|---|---|---|
| E1 | Moteur d'exécution des 14 étapes. | Simulation textuelle uniquement. | Étapes réelles derrière le même plan (it. 3 à 7). |
| E2 | Winget « vérifié au démarrage, réenregistré si absent (`Add-AppxPackage -RegisterByFamilyName`), sinon installé depuis un paquet `.msixbundle` sur la clé ». | Seulement détecté et journalisé. | `Infrastructure/System/Winget.ps1` : `Assert-Winget` (détection → réenregistrement → paquet hors ligne `packages/`). |
| E3 | Utilitaire constructeur : « Téléchargement lancé dès le clic, dépendances comprises ». | Message « téléchargement anticipé simulé ». | `Application/Prefetch.ps1` : téléchargement en arrière-plan dans le cache, réutilisé par l'étape 06. |
| E4 | « Fenêtre réactive. » | Détections synchrones (D7). | Runspace d'arrière-plan (it. 1). |
| E5 | Dell : runtime .NET **par plage** (« 8.0.8 à 8.0.25 pour la 5.7.0, 10.0.8 ou plus pour la 5.7.1 »). | `config.json` ne porte qu'une `Version` exacte, vide pour la 5.7.1. | `MinVersion` / `MaxVersion` par entrée (C4) ; choix par `Core/DotNetRequirement.ps1`. |
| E6 | Lenovo : **deux** outils — Commercial Vantage (msstore, pour le technicien) **et** Thin Installer (lien direct, MàJ automatique). | Un seul `WingetId` ; `ThinInstallerUrl` vide. | Liste `Install` d'éléments typés (`winget` ou `download`) par marque (C2). |
| E7 | « Journal : affiché en direct dans la fenêtre et copié sur la clé. » | Écrit directement sur la clé, ou dans `%TEMP%` si elle est en lecture seule, sans le dire à la fin. | Rapport final : emplacement du journal ; si repli sur `%TEMP%`, tentative de copie sur la clé en fin d'exécution et avertissement `ATTN`. |
| E8 | Adobe Reader : options silencieuses `-sfx_nu /sAll /rs /msi`. | Absentes. | `Override` dans l'entrée du catalogue logiciel (C6). |
| E9 | Point en attente : alimentation sur secteur **et** batterie, ou secteur seulement ? | Les deux, en dur dans le libellé. | Booléen `Power.ApplyOnBattery` (C7) ; libellé de la case calculé. Décision au §11, DEC9. |
| E10 | « Les téléchargements et installations tournent en arrière-plan. » | Sans objet (rien n'est exécuté). | Le plan entier s'exécute dans le runspace ; la fenêtre affiche la progression (« étape 5/13 »). |

### 3.2 Évolutions de `config.json` (version 2)

Le fichier reste **unique et à la racine** (contrat du cahier, et le technicien sait où le trouver). Il gagne un numéro de version vérifié au démarrage : une configuration d'un autre format est refusée avec un message qui dit quoi corriger, plutôt que d'échouer au milieu d'une exécution.

| # | Changement | Raison |
|---|---|---|
| C1 | `ConfigVersion: 2` en tête ; regroupement de `InternetTest*` sous `Connectivity` (`TestUrl`, `Expected`, `IntervalSeconds`, `TimeoutSeconds`, `RetrySeconds` ; `GraceSeconds` ajouté le 17 novembre 2026, DEC28). | Validation au démarrage (`Assert-AppConfig`) ; fin des constantes magiques (D11). |
| C2 | `Utilities.<clé>` : ajout de `Label`, `Subtitle`, `Logo`, `ManufacturerPattern` (expression régulière sur `Win32_ComputerSystem.Manufacturer`) ; `WingetId`/`WingetSource`/`ThinInstallerUrl` remplacés par une liste **`Install`** d'éléments `{ Type: "winget", Id, Source }` ou `{ Type: "download", Url, Sha256, FileName, Arguments, ExpectedSigner }`. | Cards générées (D3) ; Lenovo à deux outils (E6) ; un téléchargement direct est vérifié avant d'être lancé (§7). |
| C3 | `UpdateCommand` (chaîne) remplacé par **`Update`** `{ FilePath, Arguments, SuccessExitCodes }`. `FilePath` accepte les variables `%ProgramFiles%`, `%ProgramFiles(x86)%`, `%OdtFolder%`, résolues par une fonction unique. | Plus de chaîne shell (D9) ; codes de sortie « succès avec redémarrage requis » propres à chaque outil (DCU renvoie 1 ou 5 selon les cas). |
| C4 | `Utilities.dell.DotNet[]` : `{ DcuVersion, WingetId, MinVersion, MaxVersion }`. | Plages du cahier (E5). |
| C5 | `Office.Editions[]` : `{ Key, Label, ProductId, Channel, NoTeamsProductId? }` ; `Office.Architecture: "64"`, `Office.Language: "MatchOS"`, `Office.OptionalApps[]` : `{ Id: "OutlookForWindows", Label: "Nouvel Outlook" }`, `{ Id: "Outlook", … }`, `{ Id: "OneDrive", … }`. | D4 ; une édition avec choix Teams se reconnaît à la présence de `NoTeamsProductId` (la pastille Avec / Sans Teams n'est affichée que pour elle). |
| C6 | `Adobe` remplacé par un catalogue **`Software[]`** : `{ Id, Label, WingetId, Source, Override, DefaultChecked }`. | Section 8 générée : ajouter un logiciel = une entrée (§10.3). |
| C7 | `Power.ApplyOnBattery` (booléen). | E9. |
| C8 | `ManualReminders[]` (liste de libellés). | D12. |
| C9 | `Execution` : `DefaultMode` (`"Simulation"` ou `"Real"`), `CacheFolder` (`%ProgramData%\FastPrepare\cache`). `Winget` : `FamilyName`, `OfflineBundle` (chemin relatif à la racine de la clé). `Logging` : `Folder` (`logs`). | D13, E2, E3. |
| C10 | `NewLocalAccount` (**facultatif**, ajouté à l'itération 8) : `{ Administrator, PasswordNeverExpires, MustChangePassword }`, valeurs **par défaut** des cases de la section 11. `ConfigVersion` reste `2` : sans ce bloc, l'outil prend « utilisateur standard, mot de passe qui n'expire pas ». `PasswordNeverExpires` et `MustChangePassword` ne peuvent pas être vrais ensemble (Windows ignorerait le second). Aucun nom de compte ni mot de passe dans la configuration : ils sont saisis à chaque préparation. | F1 ; DEC15. |
| C11 | **`ConfigVersion: 3`** (itération 9) : `Software[]` quitte `config.json` pour un fichier **`software.json`** à la racine (`{ CatalogVersion: 1, Software: [ … ] }`), désigné par la clé `SoftwareCatalog` (chemin relatif à la racine). Chaque logiciel : `{ Id, Label, DefaultChecked, Install }`, où `Install` est `{ Type: "winget", Id, Source, Override }` ou `{ Type: "download", Url, FileName, Arguments, Sha256, ExpectedSigner }` — le même modèle d'élément que les utilitaires constructeurs (C2). Une configuration en version 2 est refusée avec la consigne de migration. | F2 ; DEC17. |

**Ce qui reste hors configuration** : les règles elles-mêmes (comptes protégés, format du nom d'hôte, stratégies de désinstallation, ordre d'exécution). Elles viennent du cahier, pas de l'exploitation ; les rendre configurables multiplierait les cas à tester sans besoin exprimé.

### 3.3 Fonctionnalités ajoutées après le cahier

Chaque fonctionnalité nouvelle suit les recettes du §10 : elle ajoute des fichiers et une ligne dans `StepOrder.ps1`, sans modifier le comportement des étapes du cahier.

| # | Besoin | Cible | Itération |
|---|---|---|---|
| F1 | Créer une session locale pour l'utilisateur final : nom de session, nom complet, mot de passe (saisi deux fois), administrateur du poste ou utilisateur standard, mot de passe qui n'expire jamais **ou** à changer à la première ouverture de session. | Section d'interface 11 « Créer une session locale » (colonne gauche, sous la section 4) ; étape `create-local-account` (rang 14, après le renommage, DEC14) ; règles de saisie dans `Core/LocalAccountCreation.ps1` ; création dans `Infrastructure/System/LocalAccounts.ps1` (`New-LocalAccount`). Mot de passe en `SecureString` de bout en bout, jamais journalisé (DEC15). | 8 |
| F2 | Ajouter, modifier et retirer les logiciels proposés en section 8 **depuis l'interface**, par paquet winget ou par lien direct, et **tester** chaque entrée sans rien télécharger ni installer, pour ne pas découvrir une erreur pendant une exécution réelle. Prévoir un emplacement pour les réglages futurs. | Onglet **« Réglages »** dans la fenêtre (les réglages sont des sections d'interface de colonne `Settings`, §5.8) ; page « Catalogue des logiciels » ; catalogue dans `software.json` (C11, DEC17) ; règles d'une entrée dans `Core/SoftwareCatalog.ps1` ; lecture, validation et écriture atomique dans `Infrastructure/Config/SoftwareCatalog.ps1` ; test par `winget show` ou requête d'en-tête HTTP (DEC18). | 9 |

---

## 4. Arborescence cible

Légende : ✅ existant conservé · ♻️ existant à modifier · 🆕 à créer · 🚚 déplacé · 🗑️ à supprimer.
Chaque fichier de `Core` et chaque étape a son `*.Tests.ps1` dans `tests/`, en miroir ; ils ne sont pas répétés dans l'arbre.

```text
📦FastPrepare
 ┣ 📂docs 🆕
 ┃ ┣ 📜architecture_plan.md 🆕 (ce document)
 ┃ ┣ 📜CONTRIBUTING.md 🆕
 ┃ ┣ 📜recette.md 🆕
 ┃ ┗ 📜Cahier_des_charges__Outil_de_preparation_de_poste.pdf (local, non versionné : *.pdf ignoré par Git)
 ┣ 📂src 🆕
 ┃ ┣ 📂FastPrepare.Core                      (pur : ni système, ni WPF)
 ┃ ┃ ┣ 📂Public
 ┃ ┃ ┃ ┣ 📜CommandLine.ps1
 ┃ ┃ ┃ ┣ 📜DotNetRequirement.ps1
 ┃ ┃ ┃ ┣ 📜ComputerName.ps1
 ┃ ┃ ┃ ┣ 📜Inventory.ps1
 ┃ ┃ ┃ ┣ 📜LocalAccountCreation.ps1 (it. 8)
 ┃ ┃ ┃ ┣ 📜LocalAccountPolicy.ps1
 ┃ ┃ ┃ ┣ 📜ManufacturerMatch.ps1
 ┃ ┃ ┃ ┣ 📜OdtConfiguration.ps1
 ┃ ┃ ┃ ┣ 📜PathGuard.ps1
 ┃ ┃ ┃ ┣ 📜Selection.ps1
 ┃ ┃ ┃ ┣ 📜SoftwareCatalog.ps1 (it. 9)
 ┃ ┃ ┃ ┗ 📜UninstallStrategy.ps1
 ┃ ┃ ┣ 📜FastPrepare.Core.psd1
 ┃ ┃ ┗ 📜FastPrepare.Core.psm1
 ┃ ┣ 📂FastPrepare.Infrastructure            (adaptateurs Windows)
 ┃ ┃ ┣ 📂Config
 ┃ ┃ ┃ ┣ 📜AppConfig.ps1
 ┃ ┃ ┃ ┗ 📜SoftwareCatalog.ps1 (it. 9)
 ┃ ┃ ┣ 📂Logging
 ┃ ┃ ┃ ┗ 📜RunLog.ps1
 ┃ ┃ ┣ 📂Runtime
 ┃ ┃ ┃ ┣ 📜BackgroundRunner.ps1
 ┃ ┃ ┃ ┗ 📜Privilege.ps1
 ┃ ┃ ┣ 📂System
 ┃ ┃ ┃ ┣ 📜Appx.ps1
 ┃ ┃ ┃ ┣ 📜Download.ps1
 ┃ ┃ ┃ ┣ 📜Hardware.ps1
 ┃ ┃ ┃ ┣ 📜InstalledSoftware.ps1
 ┃ ┃ ┃ ┣ 📜LocalAccounts.ps1
 ┃ ┃ ┃ ┣ 📜Network.ps1
 ┃ ┃ ┃ ┣ 📜Odt.ps1
 ┃ ┃ ┃ ┣ 📜OneDrive.ps1
 ┃ ┃ ┃ ┣ 📜Power.ps1
 ┃ ┃ ┃ ┣ 📜Process.ps1
 ┃ ┃ ┃ ┣ 📜Winget.ps1
 ┃ ┃ ┃ ┗ 📜WindowsUpdate.ps1
 ┃ ┃ ┣ 📜FastPrepare.Infrastructure.psd1
 ┃ ┃ ┗ 📜FastPrepare.Infrastructure.psm1
 ┃ ┣ 📂FastPrepare.Application               (cas d'usage : détections, plan, moteur)
 ┃ ┃ ┣ 📂Steps
 ┃ ┃ ┃ ┣ 📜ExportInventory.step.ps1
 ┃ ┃ ┃ ┣ 📜RemoveLocalAccounts.step.ps1
 ┃ ┃ ┃ ┣ 📜RemoveMicrosoftApps.step.ps1
 ┃ ┃ ┃ ┣ 📜RemoveOneDrive.step.ps1
 ┃ ┃ ┃ ┣ 📜UninstallSoftware.step.ps1
 ┃ ┃ ┃ ┣ 📜InstallVendorUtility.step.ps1
 ┃ ┃ ┃ ┣ 📜InstallOffice.step.ps1
 ┃ ┃ ┃ ┣ 📜InstallSoftware.step.ps1
 ┃ ┃ ┃ ┣ 📜DisableIpv6.step.ps1
 ┃ ┃ ┃ ┣ 📜SetPowerPlan.step.ps1
 ┃ ┃ ┃ ┣ 📜UpdateVendorUtility.step.ps1
 ┃ ┃ ┃ ┣ 📜RunWindowsUpdate.step.ps1
 ┃ ┃ ┃ ┗ 📜CreateLocalAccount.step.ps1 (it. 8)
 ┃ ┃ ┣ 📜AppContext.ps1
 ┃ ┃ ┣ 📜ExecutionEngine.ps1
 ┃ ┃ ┣ 📜ExecutionPlan.ps1
 ┃ ┃ ┣ 📜FinalReport.ps1
 ┃ ┃ ┣ 📜InventoryExport.ps1 (export au démarrage, réutilisé par ExportInventory.step)
 ┃ ┃ ┣ 📜MachineSnapshot.ps1
 ┃ ┃ ┣ 📜Prefetch.ps1
 ┃ ┃ ┣ 📜SoftwareCatalog.ps1 (it. 9 : modification et test du catalogue)
 ┃ ┃ ┣ 📜StepOrder.ps1
 ┃ ┃ ┣ 📜StepRegistry.ps1
 ┃ ┃ ┣ 📜FastPrepare.Application.psd1
 ┃ ┃ ┗ 📜FastPrepare.Application.psm1
 ┃ ┗ 📂FastPrepare.UI                        (WPF uniquement)
 ┃ ┃ ┣ 📂Sections
 ┃ ┃ ┃ ┣ 📜ConnectivitySection.ps1          (0)
 ┃ ┃ ┃ ┣ 📜ComputerNameSection.ps1          (1)
 ┃ ┃ ┃ ┣ 📜InstalledSoftwareSection.ps1     (2)
 ┃ ┃ ┃ ┣ 📜MicrosoftAppsSection.ps1         (3)
 ┃ ┃ ┃ ┣ 📜LocalAccountsSection.ps1         (4)
 ┃ ┃ ┃ ┣ 📜VendorUtilitySection.ps1         (5)
 ┃ ┃ ┃ ┣ 📜OfficeSection.ps1                (6)
 ┃ ┃ ┃ ┣ 📜UpdatesSection.ps1               (7)
 ┃ ┃ ┃ ┣ 📜SoftwareSection.ps1              (8)
 ┃ ┃ ┃ ┣ 📜SystemSettingsSection.ps1        (9)
 ┃ ┃ ┃ ┣ 📜InventorySection.ps1             (10)
 ┃ ┃ ┃ ┣ 📜NewLocalAccountSection.ps1       (11, it. 8)
 ┃ ┃ ┃ ┗ 📜SoftwareCatalogSettingsSection.ps1 (onglet Réglages, it. 9)
 ┃ ┃ ┣ 📂Xaml
 ┃ ┃ ┃ ┣ 📂Sections
 ┃ ┃ ┃ ┃ ┗ 📜<une par section>.xaml
 ┃ ┃ ┃ ┣ 📜MainWindow.xaml
 ┃ ┃ ┃ ┗ 📜Theme.xaml
 ┃ ┃ ┣ 📜Controls.ps1
 ┃ ┃ ┣ 📜LogView.ps1
 ┃ ┃ ┣ 📜MainWindow.ps1
 ┃ ┃ ┣ 📜SectionRegistry.ps1
 ┃ ┃ ┣ 📜UiPump.ps1
 ┃ ┃ ┣ 📜XamlLoader.ps1
 ┃ ┃ ┣ 📜FastPrepare.UI.psd1
 ┃ ┃ ┗ 📜FastPrepare.UI.psm1
 ┣ 📂tests 🆕
 ┃ ┣ 📂FastPrepare.Core
 ┃ ┣ 📂FastPrepare.Infrastructure
 ┃ ┣ 📂FastPrepare.Application
 ┃ ┣ 📂Fixtures
 ┃ ┃ ┣ 📜config.valid.json
 ┃ ┃ ┣ 📜registry-uninstall-entries.json
 ┃ ┃ ┗ 📜selection.full.json
 ┃ ┣ 📜Architecture.Tests.ps1
 ┃ ┗ 📜TestHelpers.ps1
 ┣ 📂tools 🆕
 ┃ ┣ 📜Build-Usb.ps1
 ┃ ┣ 📜Invoke-Lint.ps1
 ┃ ┣ 📜Invoke-Tests.ps1
 ┃ ┗ 📜PSScriptAnalyzerSettings.psd1
 ┣ 📂packages 🆕 (ignoré par Git — .msixbundle winget hors ligne)
 ┣ 📂logos ✅
 ┃ ┗ 📜LISEZMOI.txt ♻️
 ┣ 📂logs (ignoré par Git)
 ┣ 📜.editorconfig 🆕
 ┣ 📜.gitattributes 🆕
 ┣ 📜.gitignore 🆕
 ┣ 📜config.json ♻️ (version 3 depuis l'itération 9)
 ┣ 📜software.json (it. 9 : catalogue de la section 8, modifié par l'onglet Réglages)
 ┣ 📜Lancer.cmd ♻️
 ┣ 📜Preparation.ps1 ♻️ (point d'entrée mince)
 ┗ 📜README.md 🆕
```

### 4.1 Graphe de dépendances des modules

Une flèche = « importe / appelle ». **Aucun cycle** ; une couche ne connaît jamais celle du dessus. Le test `tests/Architecture.Tests.ps1` le vérifie (§5.10).

```text
Preparation.ps1 ──► FastPrepare.UI ──► FastPrepare.Application ──► FastPrepare.Infrastructure
                                              │                              │
                                              └──────────► FastPrepare.Core ◄┘ (types et règles pures)

Runspace d'arrière-plan : Application + Infrastructure + Core   (jamais UI)
Thread de l'interface    : UI (+ Application pour construire le plan, lire le snapshot)
```

| Module | Peut appeler | Ne doit jamais |
|---|---|---|
| `Core` | rien | lire le registre, WMI, un fichier, le réseau, une variable `$script:` partagée, un type WPF |
| `Infrastructure` | `Core` | connaître une section d'interface, une étape, la `Selection` |
| `Application` | `Core`, `Infrastructure` | référencer un type WPF (`System.Windows.*`) |
| `UI` | `Application`, `Core` (validation instantanée des saisies) | appeler `Infrastructure/System/*` directement, lancer un processus, écrire un fichier |

### 4.2 Modèle d'exécution (fils et messages)

```text
┌──────────── Thread UI (STA) ─────────────┐        ┌──────── Runspace d'arrière-plan (MTA) ───────┐
│ MainWindow  ── Selection ──► ExecutionPlan│        │                                               │
│     │                          │          │ Start  │  Get-MachineSnapshot   (au démarrage)         │
│     │                          └──────────┼───────►│  Start-Prefetch        (clic sur une card)    │
│     │                                     │        │  Invoke-ExecutionPlan  (bouton Lancer)        │
│ UiPump (DispatcherTimer 200 ms) ◄─────────┼────────┤  Write-RunLog ─► file ConcurrentQueue          │
│   ├─ LogView.Add-LogLine                  │ file   │                └─► fichier journal (UTF-8)    │
│   ├─ progression « étape n / N »          │        │  résultat final ─► Get-BackgroundResult        │
│   └─ fin de tâche ► callback de section   │        │                                               │
└───────────────────────────────────────────┘        └───────────────────────────────────────────────┘
```

- **Un seul runspace d'exécution à la fois** pour le plan (deux exécutions concurrentes sont impossibles : le bouton Lancer est désactivé pendant l'exécution). Les détections et le téléchargement anticipé utilisent des runspaces distincts, courts, issus du même `BackgroundRunner`.
- Le runspace importe les trois modules non-UI **par chemin** depuis la racine de la clé ; il reçoit le `Context` (sans élément WPF) et la file de messages.
- La fermeture de la fenêtre pendant une exécution demande confirmation ; si elle est confirmée, le runspace est arrêté proprement après l'action en cours et le journal note l'interruption.

---

## 5. Détail par fichier

Format : **fichier** — responsabilité unique, puis ses fonctions publiques. Les fonctions privées utiles à la compréhension sont mentionnées. *Pur* = sans effet de bord, testable sans Windows particulier.

### 5.1 Démarrage

**`Lancer.cmd`** ♻️ — Obtient l'élévation et lance le point d'entrée ; aucune logique métier.
- Vérifie l'élévation (`net session`), sinon se relance par `Start-Process -Verb RunAs` en **transmettant les arguments** (`%*`).
- Lance `%SystemRoot%\System32\WindowsPowerShell\v1.0\powershell.exe -NoProfile -ExecutionPolicy Bypass -STA -File "%~dp0Preparation.ps1" %*` : chemin absolu (pas de résolution par le `PATH`, et jamais `pwsh`).
- `pause` si le code de sortie est non nul, pour que le technicien lise l'erreur.
- Usage : `Lancer.cmd` (mode par défaut de la configuration) ou `Lancer.cmd -Real` / `Lancer.cmd -Simulation`.

**`Preparation.ps1`** ♻️ — Point d'entrée : ne contient que l'ordre de démarrage (~50 lignes).
- `param([switch]$Real, [switch]$Simulation)` — surcharge du mode ; les deux ensemble sont refusés.
- Séquence : `Assert-Administrator` → import des quatre modules par chemin relatif à `$PSScriptRoot` → `Read-AppConfig` → `New-AppContext` (crée le journal) → `Start-MainWindow -Context`. Toute exception non capturée est montrée dans une `MessageBox`, journalisée si le journal existe déjà, puis code de sortie 1.
- Aucune fonction n'y est définie.

**`README.md`** 🆕 — Pour le technicien : préparer la clé (`tools/Build-Usb.ps1`), lancer, lire le journal, modifier une version dans `config.json`. Pour le développeur : renvoi vers `docs/CONTRIBUTING.md` et ce plan.

**`docs/CONTRIBUTING.md`** 🆕 — Conventions du §1 (encodage, compatibilité 5.1, verbes, nommage), lancement des tests et du lint, procédure de revue (une règle touchée = son test mis à jour, cf. §6).

**`docs/recette.md`** 🆕 — Liste de contrôle manuelle sur poste réel, par marque (Dell, HP, Lenovo, Fujitsu) et par édition Office : ce que l'interface doit montrer, ce que le journal doit contenir, état attendu du poste après redémarrage. Seule preuve possible pour l'interface WPF et les effets système réels.

### 5.2 `FastPrepare.Core` — règles pures

**`FastPrepare.Core.psm1` / `.psd1`** 🆕 — Charge `Public/*.ps1` et exporte leurs fonctions ; `PowerShellVersion = '5.1'`, `FunctionsToExport` explicite (pas de `*`). Même modèle pour les trois autres modules.

**`Public/ComputerName.ps1`** (it. 12, remplace `HostName.ps1`) — Rappel du renommage (section 1). *Pur.*
- `Test-DefaultComputerName -Name` — vrai si le nom est celui attribué automatiquement par Windows (`DESKTOP-` ou `LAPTOP-` suivi de 7 ou 8 lettres et chiffres) : le poste n'a pas encore été renommé. L'outil ne renomme plus le poste (DEC22).

**`Public/UninstallStrategy.ps1`** 🆕 — Tableau « Désinstallation silencieuse » du cahier. *Pur* : reçoit l'entrée de registre **et** le résultat de la sonde de fichier, ne lit rien lui-même.
- `Resolve-UninstallStrategy -Entry -ExecutableProbe` — renvoie `{ Silent, Method, FilePath, Arguments, RawCommand }` selon l'ordre : `QuietUninstallString` → MSI (GUID de `PSChildName` ou de la chaîne) → `msiexec.exe /x {GUID} /qn /norestart` → Inno Setup (`unins###.exe`) → `/VERYSILENT /SUPPRESSMSGBOXES /NORESTART` → NSIS (`ExecutableProbe.IsNsis`) → `/S` → sinon assistant (`Silent = $false`).
- `Get-UninstallExecutable -UninstallString` — extrait le chemin de l'exécutable (guillemets ou premier `.exe`) ; utilisé par la sonde d'`Infrastructure` pour savoir quel fichier examiner.
- `Get-UninstallOrder -Software` — silencieux d'abord, assistants en dernier, ordre alphabétique stable dans chaque groupe (cahier, ordre d'exécution n° 5).

**`Public/CommandLine.ps1`** 🆕 — Découpe une ligne de commande Windows. *Pur.*
- `Split-CommandLine -CommandLine` — renvoie `{ FilePath, Arguments }` en respectant les guillemets ; échec explicite si la ligne n'est pas analysable (la ligne est alors exécutée par `cmd.exe /c`, journalisée comme telle — §11, DEC8).
- `Expand-ConfigPath -Path -Variables` — remplace `%ProgramFiles%`, `%ProgramFiles(x86)%`, `%OdtFolder%`, `%CacheFolder%` à partir d'une table fournie par l'appelant (pas de lecture de l'environnement ici).

**`Public/LocalAccountPolicy.ps1`** 🆕 — Comptes que l'outil ne supprime jamais (cahier, section 4). *Pur.*
- `Test-ProtectedAccount -Sid -CurrentSid` — vrai pour les RID 500 (Administrateur intégré), 501 (Invité), 503 (DefaultAccount), 504 (WDAGUtilityAccount) et pour le compte connecté.
- `Split-LocalAccount -Account -CurrentSid` — renvoie `{ Removable, Excluded, Names }` ; `Excluded` porte le motif (« connecté », « intégré ») ; `Names` liste tous les comptes locaux (contrôle des doublons à la création, it. 8).

**`Public/LocalAccountCreation.ps1`** (it. 8) — Règles de saisie d'une session à créer (F1). *Pur* : reçoit les noms existants et le nom du poste, ne lit rien lui-même.
- `Get-LocalAccountNameError -Name -ExistingName -ComputerName` — motif lisible du refus ou `$null` : vide, plus de 20 caractères (limite Windows), caractère interdit (`" / \ [ ] : ; | = , + * ? < > @`), uniquement des points ou des espaces, point final, nom déjà pris par un compte local (comparaison insensible à la casse), nom identique au nom du poste (actuel ou futur).
- `Get-LocalAccountPasswordError -Password -Confirmation` — reçoit deux `SecureString` : vide, plus de 127 caractères, confirmation différente. La comparaison se fait en mémoire non managée (`SecureStringToBSTR`, puis `ZeroFreeBSTR` en `finally`) : **aucune chaîne en clair n'est créée**. La politique de mots de passe du poste (longueur, complexité) n'est pas lue ici : Windows la vérifie à la création, et son refus est journalisé en `ERREUR` (DEC15).
- `Get-LocalAccountGroupSid -Administrator` — SID **bien connus** des groupes : `S-1-5-32-545` (Utilisateurs) toujours, plus `S-1-5-32-544` (Administrateurs) si demandé. Par SID et non par nom : « Administrateurs » / « Administrators » selon la langue de Windows.

**`Public/SoftwareCatalog.ps1`** (it. 9) — Règles d'une entrée du catalogue de la section 8 (F2). *Pur* : source unique des règles, appelée par la validation du fichier **et** par le formulaire de l'onglet Réglages.
- `ConvertTo-SoftwareEntry -InputObject` — entrée normalisée `{ Id, Label, DefaultChecked, Install { Type, Id, Source, Override, Url, FileName, Arguments, Sha256, ExpectedSigner } }` : propriétés absentes complétées, textes nettoyés des espaces, empreinte en majuscules ; ce qui est écrit dans `software.json` ne contient que les champs du type choisi.
- `Get-SoftwareEntryError -Entry -ExistingId` — liste des problèmes, chacun préfixé de son champ (« Identifiant winget : espace interdit ») : libellé vide ou de plus de 80 caractères ; identifiant interne `^[a-z0-9-]+$` et unique ; **winget** : identifiant sans espace ni guillemet, source `winget` ou `msstore`, options d'installation sans guillemet (elles sont passées entre guillemets à `--override`) ; **lien direct** : lien `https://`, nom de fichier `.exe` ou `.msi` sans chemin, éditeur attendu **obligatoire** (signature vérifiée avant de lancer), empreinte vide ou 64 caractères hexadécimaux.
- `New-SoftwareId -Label -ExistingId` — identifiant interne déduit du libellé (« 7-Zip » → `7-zip`, accents retirés), suffixé `-2`, `-3`… s'il est déjà pris.
- `Format-SoftwareInstallCommand -Entry` — commande lisible affichée dans le formulaire, le plan et le journal (« winget install --id 7zip.7zip --source winget --silent », « téléchargement de <lien> → <fichier> /S, signature <éditeur> vérifiée »).

**`Public/PathGuard.ps1`** 🆕 — Garde avant toute suppression récursive. *Pur.*
- `Test-SafeProfilePath -Path -ProfilesRoot -CurrentProfile` — vrai seulement si le chemin est **strictement sous** le dossier des profils (`C:\Users`), n'est ni ce dossier lui-même, ni `Default`, `Default User`, `Public`, `All Users`, ni le profil connecté. Utilisée pour les profils supprimés (section 4) et pour le dossier OneDrive (section 3).
- `Test-SafeChildPath -Path -Root` — vrai si le chemin normalisé reste sous la racine (pas de `..`) ; utilisée pour le cache et `C:\ODT`.

**`Public/OdtConfiguration.ps1`** 🆕 — Tout le XML ODT, installation et suppression. *Pur.*
- `Get-OfficeProductId -Edition -WithoutTeams` — `ProductId` ou `NoTeamsProductId` de l'édition ; erreur si « sans Teams » est demandé pour une édition qui ne le propose pas.
- `New-OdtInstallXml -Edition -WithoutTeams -ExcludedApps -Architecture -Language` — XML universel du cahier : `OfficeClientEdition`, `Channel`, `Product ID`, `Language ID="MatchOS"`, un `ExcludeApp` par application décochée, `Updates Enabled`, `Display Level="None" AcceptEULA="TRUE"`, `FORCEAPPSHUTDOWN`. **Aucune ligne Teams, aucune clé, aucun nom d'organisation.** Construit par `System.Xml` (échappement garanti), pas par concaténation.
- `New-OdtRemoveXml -RemoveClickToRun -RemoveMsi -Products` — `<Remove All="TRUE"/>` et/ou `<RemoveMSI/>`, ou suppression ciblée d'un produit (OneNote seul).
- `Get-ExcludedOfficeApp -OptionalApp -IncludedId` — liste des `ExcludeApp` à partir des cases cochées.

**`Public/DotNetRequirement.ps1`** 🆕 — Correspondance version DCU → runtime .NET (cahier, « Dell et .NET »). *Pur.*
- `Select-DotNetRequirement -ToolVersion -Requirements` — renvoie l'entrée dont `DcuVersion` correspond (égalité de version, ou plus grande version connue inférieure ou égale si la version exacte est absente, avec avertissement), ou `$null`.
- `Test-VersionInRange -Version -MinVersion -MaxVersion` — bornes incluses, borne vide = ouverte ; comparaison par `[version]`, jamais par chaîne.

**`Public/ManufacturerMatch.ps1`** 🆕 — Présélection de la card constructeur. *Pur.*
- `Resolve-UtilityKey -Manufacturer -Utilities` — première clé dont `ManufacturerPattern` correspond (insensible à la casse) ; `$null` sinon (aucune card présélectionnée).

**`Public/Inventory.ps1`** 🆕 — Format de l'inventaire N/S + MAC (section 10). *Pur.*
- `Format-InventoryText -Serial -Adapters` — bloc aligné affiché dans la fenêtre et copié dans le presse-papiers.
- `Format-InventoryExport -Snapshot -Date` — contenu du fichier exporté (date, nom d'hôte, constructeur, modèle, puis le bloc ci-dessus).
- `ConvertTo-SafeFileName -Value` — caractères hors `[A-Za-z0-9_-]` remplacés par `_` ; valeur vide → `INCONNU`.

**`Public/Selection.ps1`** 🆕 — Schéma de ce que le technicien a coché. *Pur.* C'est **le contrat entre l'interface et le plan**.
- `New-Selection` — objet vide typé `FastPrepare.Selection` avec une propriété par section : `HostName { Enabled, Name }`, `Software { Items[] }`, `MicrosoftApps { OfficeC2R, OfficeMsi, OutlookClassic, OutlookNew, OneNote, Teams, OneDrive, OneDriveFolder }`, `LocalAccounts { Sids[] }`, `VendorUtility { Key, RunUpdate }`, `Office { EditionKey, WithoutTeams, IncludedApps[] }`, `Updates { WindowsUpdate }`, `ExtraSoftware { Ids[] }`, `SystemSettings { Ipv6DisabledAdapters[], Power }`, et depuis l'itération 8 `NewLocalAccount { Enabled, Name, FullName, Password (SecureString), Administrator, PasswordNeverExpires, MustChangePassword }`.
- `Test-Selection -Selection -Snapshot -SoftwareCatalog` — cohérence (les logiciels cochés en section 8 sont cherchés dans le catalogue fourni, plus dans la configuration, depuis l'itération 9) : un SID choisi existe et n'est pas protégé, une édition existe, « dossier OneDrive » implique « OneDrive »… ; renvoie la liste des incohérences. Appelée avant de construire le plan (défense en profondeur : l'interface ne devrait pas les permettre). Pour la session à créer : nom valide (`Get-LocalAccountNameError`, avec les noms existants **moins** les sessions cochées pour suppression, qui sont supprimées avant), mot de passe présent et d'au plus 127 caractères, pas les deux options d'expiration à la fois.
- `Clear-SelectionSecret -Selection` (it. 8) — libère (`Dispose`) le mot de passe porté par la sélection ; appelée par la fenêtre après chaque rafraîchissement et à la fin d'une exécution. Les actions du plan référencent le même objet : il est libéré aussi.

### 5.3 `FastPrepare.Infrastructure/Config` et `Logging`

**`Config/AppConfig.ps1`** 🆕 — Lecture et validation de `config.json`.
- `Read-AppConfig -Path` — lit en UTF-8, convertit, appelle `Assert-AppConfig` ; erreur claire si le fichier est absent ou n'est pas du JSON valide (message affiché par `Preparation.ps1`).
- `Assert-AppConfig -Config` — vérifie `ConfigVersion = 3` (2 jusqu'à l'itération 8), la présence et le type des clés obligatoires (C1 à C9), les URL en `https://` (sauf `Connectivity.TestUrl`, imposée en `http` par Microsoft), l'unicité des clés de marques, d'éditions et de logiciels ; lève **une** erreur qui liste tous les problèmes, chacun avec son chemin (`Utilities.lenovo.Install[1].Url : vide`).

**`Config/SoftwareCatalog.ps1`** (it. 9) — Le fichier `software.json`.
- `Read-SoftwareCatalog -Path` — lit en UTF-8 et valide ; fichier absent → catalogue **vide** avec avertissement (la section 8 est simplement vide) ; JSON invalide ou entrée refusée → erreur au démarrage, comme `config.json`. Renvoie `{ Entries, Path, Warnings }`.
- `Assert-SoftwareCatalog -Catalog` — `CatalogVersion = 1`, liste `Software`, chaque entrée par `Get-SoftwareEntryError` (Core), identifiants uniques ; une erreur unique qui liste tous les problèmes (`Software[2] — Lien : https:// attendu`).
- `Save-SoftwareCatalog -Path -Entries` — **écriture atomique** : fichier temporaire dans le même dossier, puis `[IO.File]::Replace` qui garde l'ancienne version en `software.json.bak` ; JSON indenté sur deux espaces (lisible et comparable dans un diff, contrairement à la sortie de `ConvertTo-Json` en 5.1) ; clé en lecture seule → erreur explicite « catalogue non enregistré ».

**`Logging/RunLog.ps1`** 🆕 — Journal d'une exécution, utilisable depuis n'importe quel fil.
- `New-RunLog -Folder -FallbackFolder -HostName -Stamp` — choisit le dossier (sonde d'écriture sur la clé, repli sur `%TEMP%\FastPrepare` comme aujourd'hui), crée le fichier `Journal_<hôte>_<horodatage>.log` en UTF-8 avec BOM et une `ConcurrentQueue` ; renvoie `{ FilePath, Queue, IsFallback }`.
- `Write-RunLog -Log -Message -Level -StepId` — niveaux `INFO`, `OK`, `ERREUR`, `ATTN`, `SIMU`, `DEBUG` (fichier seulement) ; écrit la ligne (§8), la publie dans la file. Un échec d'écriture fichier est publié **une fois** en `ATTN` dans la file, puis l'écriture fichier est suspendue (plus d'échec silencieux).
- `Copy-RunLogToDrive -Log -Destination` — copie finale vers la clé si le journal était en repli (E7).

### 5.4 `FastPrepare.Infrastructure/Runtime`

**`Runtime/Privilege.ps1`** 🆕
- `Assert-Administrator` — lève une erreur explicite si le jeton courant n'est pas administrateur (texte repris de l'existant : « Utilisez Lancer.cmd »).

**`Runtime/BackgroundRunner.ps1`** 🆕 — Seul endroit qui crée des runspaces.
- `Start-BackgroundWork -Name -ScriptBlock -Arguments -ModulePaths -Queue` — runspace MTA avec `InitialSessionState` qui importe les modules donnés, lance le bloc de façon asynchrone, renvoie un descripteur `{ Name, PowerShell, AsyncResult, StartedAt }`.
- `Test-BackgroundWorkCompleted -Work` / `Receive-BackgroundWork -Work` — résultat ou erreur (les erreurs du flux `Error` sont converties en messages `ERREUR` dans la file) ; libère le runspace.
- `Stop-BackgroundWork -Work` — arrêt demandé à la fermeture de la fenêtre.

### 5.5 `FastPrepare.Infrastructure/System` — adaptateurs Windows

Règle commune : chaque fonction fait **une** opération système, renvoie un objet simple, laisse remonter les erreurs (`-ErrorAction Stop`) ; elle ne journalise pas elle-même la décision métier, seulement l'opération technique (commande, code de sortie).

**`System/Process.ps1`** 🆕 — **Point de passage unique** vers un processus externe.
- `Invoke-ExternalProcess -FilePath -Arguments -WorkingDirectory -TimeoutMinutes -SuccessExitCodes -Log -StepId` — `Start-Process -PassThru -Wait` (ou attente bornée), journalise la commande effective en `DEBUG`, le code de sortie et la durée ; renvoie `{ ExitCode, Succeeded, RebootRequired, Duration }`. Codes MSI connus traduits (`0` succès, `3010` succès + redémarrage requis, `1605` produit absent → succès idempotent, `1618` autre installation en cours → erreur explicite).
- ~~`Invoke-CmdLine`~~ — repli `cmd.exe /c` retiré le 18 novembre 2026 (DEC36) : une `UninstallString` non analysable n'est plus lancée.

**`System/Download.ps1`** 🆕 — Téléchargements.
- `Save-RemoteFile -Url -Destination -Sha256 -Log` — BITS (`Start-BitsTransfer`, cahier), repli `HttpClient` si BITS échoue ; vérifie l'empreinte SHA-256 si elle est fournie ; fichier écrit sous un nom temporaire puis renommé (pas de fichier partiel réutilisé par erreur).
- `Assert-TrustedExecutable -Path -ExpectedSigner` — `Get-AuthenticodeSignature` : statut `Valid` exigé, sujet du certificat conforme à `ExpectedSigner` si renseigné ; sinon erreur, le fichier n'est pas lancé (§7).
- `Test-RemoteFile -Url` (it. 9) — requête `HEAD` (repli : `GET` dont seuls les en-têtes sont lus, la connexion est fermée avant le corps) : `{ StatusCode, ContentType, ContentLength, FinalUrl }`. Lien `https://` exigé, redirections suivies ; ne télécharge pas le fichier.

**`System/Winget.ps1`** 🆕 — winget (cahier : vérifié au démarrage, réenregistré, sinon paquet de la clé).
- `Test-Winget` — `winget.exe` résolu et `winget --version` répond.
- `Assert-Winget -FamilyName -OfflineBundle -Log` — si absent : `Add-AppxPackage -RegisterByFamilyName -MainPackage <FamilyName>` ; si toujours absent : `Add-AppxPackage -Path <OfflineBundle>` (dépendances VCLibs/UI.Xaml du dossier `packages/` comprises) ; erreur explicite si rien ne fonctionne.
- `Install-WingetPackage -Id -Source -Version -Override -Log` — `winget install --id <Id> --exact --source <Source> --silent --accept-package-agreements --accept-source-agreements [--version] [--override]` via `Invoke-ExternalProcess` ; code « déjà installé » traité comme un succès.
- `Get-WingetPackageVersion -Id -Source` — version proposée par winget (`winget show --id … --exact`), nécessaire au choix du runtime .NET de Dell ; analyse tolérante à la langue de sortie (recherche de la ligne par motif `Version`/`Version :`).
- `Get-WingetPackageInfo -Id -Source` (it. 9) — `{ Name, Version }` du paquet par `winget show` : **ne télécharge ni n'installe rien**. Paquet introuvable (`0x8A150014`) → erreur « paquet introuvable dans la source <source> ». Utilisée par le test du catalogue.
- (it. 10) **Tous les appels à winget** (`show`, `install`) passent par une fonction privée `Invoke-Winget` : si winget répond `0x8A15000F` (« données requises par la source manquantes », source jamais initialisée ou abîmée pour le compte qui exécute l'outil), elle lance **une fois** `winget source update`, puis réessaie ; si l'erreur persiste, message lisible qui nomme le compte et donne les commandes de réparation (`winget source reset --force`, `winget source update`), **sans les lancer** (DEC20).
- (it. 11) **Seconde réparation automatique** : si `winget source update` ne suffit pas, `Install-WingetSourcePackage` télécharge le paquet de données de la source (`source.msix`, lien `Winget.SourcePackage.Url` de `config.json`), vérifie sa signature (`Winget.SourcePackage.ExpectedSigner`, « CN=Microsoft Corporation »), l'installe pour le compte courant (`Add-AppxPackage`), le supprime du cache, puis nouvel essai (DEC21). Les fonctions winget reçoivent ces paramètres par `-SourceRepair` (objet construit par `Get-WingetSourceRepair -Context`, `Application/AppContext.ps1`) : un runspace d'arrière-plan n'hérite d'aucun état de module.
- `Test-WingetSource -Source` (it. 10) — la source s'ouvre-t-elle ? Recherche d'un terme qui ne correspond à aucun paquet (`winget search`) : « aucun résultat » prouve que la source répond, sans télécharger d'installateur. Même réparation automatique unique que ci-dessus. Renvoie `{ Ready, Error }`.
- `Save-WingetPackage -Id -Source -Destination` — `winget download` vers le cache (téléchargement anticipé ; non disponible pour la source `msstore`, cf. DEC11).

**`System/Hardware.ps1`** 🆕
- `Get-MachineIdentity` — constructeur, modèle (`Win32_ComputerSystem`), numéro de série (`Win32_BIOS`), libellé et `DisplayVersion` de Windows, nom d'hôte actuel.

**`System/InstalledSoftware.ps1`** 🆕
- `Get-UninstallEntry` — lecture des trois ruches avec les filtres existants (`SystemComponent`, `ParentKeyName`, `ReleaseType`, dédoublonnage) ; renvoie les entrées brutes (pas de décision).
- `Get-ExecutableProbe -Path` — `{ Exists, IsNsis }` : `IsNsis` cherche « Nullsoft » dans les **512 premiers Ko** du fichier (et non le fichier entier jusqu'à 10 Mo).
- `Get-MsiProductCodeByName -DisplayNamePattern` — GUID d'un produit MSI par son nom (Teams Machine-Wide Installer).

**`System/LocalAccounts.ps1`** 🆕
- `Get-LocalAccount` — `{ Name, Sid, ProfilePath }` via `Get-LocalUser` + `Win32_UserProfile`, repli `Win32_UserAccount` (existant).
- `Remove-LocalAccountWithProfile -Sid -ProfilePath` — supprime le profil par l'instance `Win32_UserProfile` (`Remove-CimInstance`, qui nettoie aussi la clé `ProfileList`), puis le compte (`Remove-LocalUser`) ; idempotent (compte déjà absent = succès).
- `New-LocalAccount -Name -FullName -Password -GroupSid -PasswordNeverExpires -MustChangePassword -Log` (it. 8) — refuse un compte déjà existant ; `New-LocalUser` (compte sans date d'expiration, mot de passe en `SecureString`) ; ajout à chaque groupe par SID (`Add-LocalGroupMember -SID`, indispensable : `New-LocalUser` n'ajoute pas le compte au groupe Utilisateurs, sans lequel l'ouverture de session est refusée) ; « changer à la première ouverture » par `net.exe user <nom> /logonpasswordchg:yes` via `Invoke-ExternalProcess`. **Atomique** : si une étape après la création échoue, le compte est retiré et l'erreur remonte (DEC16). Renvoie `{ Name, Sid }`. Le profil, lui, est créé par Windows à la première ouverture de session.

**`System/Network.ps1`** 🆕
- `Get-PhysicalAdapter` — `{ Name, Description, Mac, Ipv6Enabled }` (existant).
- `Disable-AdapterIpv6 -Name` — `Disable-NetAdapterBinding -ComponentID ms_tcpip6`.
- `New-ConnectivityProbe -Url -Expected -TimeoutSeconds` / `Start-ConnectivityCheck` / `Read-ConnectivityResult` — encapsulent le `HttpClient` asynchrone existant ; aucun minuteur ici (le minuteur appartient à l'interface).

**`System/Appx.ps1`** 🆕
- `Remove-AppxEverywhere -Name` — `Remove-AppxPackage -AllUsers` puis `Remove-AppxProvisionedPackage -Online` pour le même nom ; renvoie ce qui a été retiré ; rien à retirer = succès.

**`System/Odt.ps1`** 🆕 — Office Deployment Tool, partagé par les étapes 03 et 07.
- `Initialize-OdtFolder -Folder -SetupUrl -Log` — crée `C:\ODT`, télécharge `setup.exe` (une fois par exécution), vérifie la signature Microsoft.
- `Invoke-Odt -Folder -Xml -Log -StepId` — écrit `configuration-<horodatage>.xml` et lance `setup.exe /configure` ; le XML est aussi recopié dans le journal (cahier : traçabilité de ce qui a été installé).

**`System/OneDrive.ps1`** 🆕
- `Get-OneDriveFolderInfo -ProfilePath` — `{ Path, Exists, FileCount }` (comptage en arrière-plan, D7).
- `Uninstall-OneDrive` — `OneDriveSetup.exe /uninstall` (System32 puis SysWOW64), variante `/allusers` si installé pour tous.
- `Remove-DefaultProfileOneDriveRun` — charge la ruche du profil `Default` (`reg load`), retire la valeur `Run\OneDriveSetup`, décharge **toujours** la ruche (bloc `finally`).

**`System/Power.ps1`** 🆕
- `Set-PowerTimeout -MonitorMinutes -StandbyMinutes -IncludeBattery` — `powercfg /change monitor-timeout-ac|dc`, `standby-timeout-ac|dc`.

**`System/WindowsUpdate.ps1`** 🆕
- `Invoke-WindowsUpdatePass -Log` — une passe complète par l'API `Microsoft.Update.Session` (recherche `IsInstalled=0 and IsHidden=0`, téléchargement, installation) ; journalise chaque mise à jour et le drapeau « redémarrage requis » ; **ne redémarre jamais**.

### 5.6 `FastPrepare.Application` — détections, plan et moteur

**`AppContext.ps1`** 🆕 — Remplace les variables `$script:` globales (D6).
- `New-AppContext -Root -Config -Mode` — renvoie `{ Root, Config, Mode ('Simulation'|'Real'), Paths { Logs, Logos, Packages, OdtFolder, Cache, SoftwareCatalog }, SoftwareCatalog, Log, Stamp, ModulePaths }`. `SoftwareCatalog` (it. 9) : entrées lues dans `software.json`, remplacées quand l'onglet Réglages enregistre. Résout le mode : paramètre de ligne de commande > `Execution.DefaultMode`. Le mode est **lu par le moteur seul** (règle §6).

**`MachineSnapshot.ps1`** 🆕 — Tout ce que la fenêtre affiche sur le poste, calculé une fois en arrière-plan.
- `Get-MachineSnapshot -Context` — assemble `Identity` (`Get-MachineIdentity`), `WingetAvailable`, `Software` (entrées + `Resolve-UninstallStrategy` par entrée), `LocalAccounts` (`Split-LocalAccount`), `Adapters`, `OneDrive` (`Get-OneDriveFolderInfo`), `SuggestedUtilityKey` (`Resolve-UtilityKey`), `InventoryText` ; journalise les mêmes lignes qu'aujourd'hui (« 32 logiciels détectés, dont 11 sans désinstallation silencieuse »). Chaque partie est protégée séparément : un échec WMI ne vide pas la liste des logiciels.

**`StepRegistry.ps1`** 🆕 — Catalogue des étapes.
- `Register-Step -Id -Section -Title -Plan -Invoke` — enregistre un descripteur. **Contrat d'une étape** :
  - `Plan` : bloc `param($Selection, $Snapshot, $Context)` qui renvoie zéro, une ou plusieurs **actions** `{ StepId, Label, Parameters, Interactive }` ; aucun effet de bord ; zéro action = étape non cochée.
  - `Invoke` : bloc `param($Action, $Context)` qui exécute **une** action par les fonctions d'`Infrastructure` ; lève une erreur en cas d'échec ; ne teste jamais le mode simulation.
- `Get-RegisteredStep` — descripteurs dans l'ordre de `StepOrder.ps1`.
- `Assert-StepCatalog` — chaque étape enregistrée figure exactement une fois dans `StepOrder`, et réciproquement ; appelé au chargement du module (une étape oubliée échoue au démarrage, pas en production).

**`StepOrder.ps1`** 🆕 — **Ordre d'exécution du cahier, à un seul endroit.**
- `Get-StepOrder` — liste ordonnée des identifiants : `export-inventory` (1), `remove-local-accounts` (2), `remove-microsoft-apps` (3), `remove-onedrive` (4), `uninstall-software` (5), `install-vendor-utility` (6), `install-office` (7), `install-software` (8), `disable-ipv6` (9), `set-power-plan` (10), `update-vendor-utility` (11), `run-windows-update` (12), puis `create-local-account` (13, ajoutée à l'itération 8, DEC14). `rename-computer` a été retirée à l'itération 12 (DEC22). Le rapport final n'est pas une étape : c'est la conclusion du moteur.

**`ExecutionPlan.ps1`** 🆕
- `New-ExecutionPlan -Selection -Snapshot -Context` — `Test-Selection`, puis appelle le `Plan` de chaque étape dans l'ordre, numérote les actions et renvoie `{ Actions[], Warnings[] }`. **Même plan pour la simulation et l'exécution réelle.**
- `Format-ExecutionPlanSummary -Plan` — « 13 actions, dont 2 désinstallations avec assistant » : affiché dans la boîte de confirmation avant une exécution réelle.

**`ExecutionEngine.ps1`** 🆕 — Exécute un plan ; seul fichier qui connaît le mode.
- `Invoke-ExecutionPlan -Plan -Context` — pour chaque action : journalise `[ETAPE n/N]`, puis
  - en **Simulation** : journalise le `Label` de l'action en `SIMU` (ou `ATTN` si `Interactive`) ;
  - en **Real** : appelle le `Invoke` de l'étape dans un `try` ; succès → `OK` avec durée ; erreur → `ERREUR` (message + commande + code de sortie) et **passage à l'action suivante** (cahier).
  Publie la progression ; renvoie les résultats `{ Action, Outcome ('Succeeded'|'Failed'|'Simulated'), Error, RebootRequired, Duration }`.
- `Start-ExecutionPlan -Plan -Context` — lance `Invoke-ExecutionPlan` dans le runspace (`Start-BackgroundWork`) ; appelée par l'interface.

**`FinalReport.ps1`** 🆕 — Étape 14 du cahier.
- `Write-FinalReport -Results -Context` — compte réussites, échecs (rappelés un par un), actions simulées ; signale « redémarrage requis » si une action l'a indiqué ; rappelle `config.ManualReminders` ; donne l'emplacement du journal et de l'inventaire ; appelle `Copy-RunLogToDrive` si le journal était en repli.

**`SoftwareCatalog.ps1`** (it. 9) — Modification et test du catalogue, sans aucun type WPF (l'onglet Réglages n'en est que l'affichage).
- `Set-SoftwareCatalogEntry -Context -Entry -PreviousId` — ajoute ou remplace une entrée : `ConvertTo-SoftwareEntry`, `Get-SoftwareEntryError` (refus si problème), `Save-SoftwareCatalog`, puis mise à jour de `Context.SoftwareCatalog` ; journalisé (« Catalogue des logiciels : 7-Zip ajouté »).
- `Remove-SoftwareCatalogEntry -Context -Id` — retire une entrée, même écriture atomique.
- `Test-SoftwareCatalogEntry -Entry -Context` — **test sans téléchargement ni installation** (DEC18) : règles de saisie, puis winget présent et `Get-WingetPackageInfo` (nom et version trouvés), ou `Test-RemoteFile` (code HTTP 200, type de contenu qui n'est pas une page web, taille). Renvoie `{ Succeeded, Lines[] { Level, Text } }` ; rappelle ce qui ne peut être vérifié qu'à l'installation (signature, empreinte, options silencieuses).
- `Start-SoftwareCatalogTest -Entry -Context` — le même test dans un runspace (`Start-BackgroundWork`) : la fenêtre reste réactive pendant `winget show`.

**`Prefetch.ps1`** 🆕 — Téléchargement anticipé dès le clic sur une card (E3).
- `Start-Prefetch -UtilityKey -Context` — en arrière-plan : version proposée par winget, runtime .NET correspondant, puis `Save-WingetPackage` / `Save-RemoteFile` de chaque élément `Install` dans `Cache\<clé>` ; un nouveau clic annule le précédent.
- `Get-PrefetchedItem -UtilityKey -ItemIndex -Context` — chemin du fichier en cache s'il est complet et vérifié, sinon `$null` (l'étape 06 installera alors en ligne).

### 5.7 `FastPrepare.Application/Steps` — une étape par fichier

Chaque fichier appelle `Register-Step` une fois. Le tableau donne, pour chacune, ce que `Plan` produit et ce que `Invoke` exécute.

| Fichier | Section | `Plan` (actions produites) | `Invoke` (fonctions appelées) |
|---|---|---|---|
| `ExportInventory.step.ps1` | 10 | Une action si l'inventaire n'a pas déjà été exporté au démarrage. | `Format-InventoryExport` + écriture `Inventaire_<N/S>_<horodatage>.txt` dans le dossier du journal. |
| `RemoveLocalAccounts.step.ps1` | 4 | Une action par SID coché (libellé : nom + chemin du profil). | Revérifie `Test-ProtectedAccount` **et** `Test-SafeProfilePath`, puis `Remove-LocalAccountWithProfile`. |
| `RemoveMicrosoftApps.step.ps1` | 3 | Une action ODT de suppression (C2R et/ou MSI réunis dans un même XML) ; une action par Appx (nouvel Outlook, OneNote, MSTeams, MicrosoftTeams) ; une action Teams classique (MSI Machine-Wide + dossiers locaux). « Outlook classique » seul : action d'information (retiré avec la suite, QO1 au §11). | `Initialize-OdtFolder` + `Invoke-Odt` (`New-OdtRemoveXml`) ; `Remove-AppxEverywhere` ; `Get-MsiProductCodeByName` + `Invoke-ExternalProcess msiexec /x`. |
| `RemoveOneDrive.step.ps1` | 3 | Désinstallation ; retrait de la clé `Run` du profil Default ; suppression du dossier si cochée (libellé : nombre de fichiers). | `Uninstall-OneDrive`, `Remove-DefaultProfileOneDriveRun`, `Test-SafeProfilePath` puis `Remove-Item -Recurse`. |
| `UninstallSoftware.step.ps1` | 2 | Une action par logiciel coché, triées par `Get-UninstallOrder` ; `Interactive = $true` pour les assistants. | `Invoke-ExternalProcess` (silencieux) ; assistant : lancement et attente de sa fermeture, avertissement `ATTN` préalable dans le journal. |
| `InstallVendorUtility.step.ps1` | 5 | Dépendance .NET si requise (`Select-DotNetRequirement` sur la version annoncée par winget), puis un élément par entrée `Install`. | `Assert-Winget` ; `Install-WingetPackage` ; `Get-PrefetchedItem` ou `Save-RemoteFile` + `Assert-TrustedExecutable` + `Invoke-ExternalProcess`. |
| `InstallOffice.step.ps1` | 6 | Une action (libellé : édition, ID produit, exclusions ; XML complet en paramètre). | `Initialize-OdtFolder`, `Invoke-Odt` (`New-OdtInstallXml`). |
| `InstallSoftware.step.ps1` | 8 | Une action par logiciel coché du catalogue `Context.SoftwareCatalog` (it. 9) ; l'entrée est **recopiée dans l'action**, l'exécution ne dépend pas d'une modification ultérieure du catalogue. Libellé : `Format-SoftwareInstallCommand`. | winget : `Assert-Winget`, `Install-WingetPackage` (avec `Override`). Lien direct : `Save-RemoteFile` vers `Cache\software\<id>` (empreinte si renseignée), `Assert-TrustedExecutable` (éditeur attendu), puis `Invoke-ExternalProcess` (`.exe` avec ses arguments, `.msi` par `msiexec.exe /i … /qn /norestart`). |
| `DisableIpv6.step.ps1` | 9 | Une action par carte cochée **dont IPv6 est encore actif**. | `Disable-AdapterIpv6`. |
| `SetPowerPlan.step.ps1` | 9 | Une action si cochée (libellé calculé depuis `config.Power`). | `Set-PowerTimeout`. |
| `UpdateVendorUtility.step.ps1` | 7 | Une action si une card est choisie et la case cochée. | `Expand-ConfigPath` sur `Update.FilePath`, `Invoke-ExternalProcess` avec `SuccessExitCodes`. |
| `RunWindowsUpdate.step.ps1` | 7 | Une action si cochée. | `Invoke-WindowsUpdatePass`. |
| `CreateLocalAccount.step.ps1` (it. 8) | 11 | Une action si cochée. Libellé : nom, nom complet, groupe, option d'expiration ; **jamais le mot de passe** (ni dans `Label`, ni dans `Details`). Le mot de passe voyage dans `Parameters`, que le moteur ne journalise pas. | Revalide le nom contre les comptes **relus sur le poste** (`Get-LocalAccount`) et le nom du poste, puis `New-LocalAccount` avec `Get-LocalAccountGroupSid`. |

### 5.8 `FastPrepare.UI` — fenêtre WPF

**`Xaml/Theme.xaml`** 🆕 — `ResourceDictionary` : couleurs nommées (`AccentBrush #005FB8`, `SuccessBrush`, `ErrorBrush`, `WarnBrush`…) et styles `Section`, `H2`, `Sub`, `Hint`, `Tech`, `Card`, `Pill`, `Primary` repris tels quels de l'existant. Les couleurs ne sont plus recopiées en dur dans le code (`Get-Brush '#0F7B0F'` disparaît au profit des ressources nommées).

**`Xaml/MainWindow.xaml`** 🆕 — Coquille : en-tête (pastille de connexion, poste, OS, bandeau SIMULATION), pied (journal + bouton Lancer + progression), deux colonnes `StackPanel` vides (`ColLeft`, `ColRight`), mémo. Aucune section en dur. Depuis l'itération 9, le centre est un `TabControl` : onglet **« Préparation »** (les deux colonnes et le mémo) et onglet **« Réglages »** (`ColSettings`, vide) ; en-tête et pied restent visibles dans les deux onglets.

Depuis l'itération 13 (DEC23), la coquille est un parcours par étapes : menu latéral, zone de page, pied Précédent / Suivant ; les pages de saisie sont générées (`Initialize-WizardPage`), le récapitulatif (`PageRecap`) porte le journal et le bouton Lancer ; l'onglet « Réglages » est devenu la page « Catalogue logiciels ».

**`Xaml/Sections/*.xaml`** 🆕 — Un fragment par section (racine `Border Style="{StaticResource Section}"`). Les listes et cards dynamiques y sont des conteneurs vides (`PnlApps`, `PnlUtilities`, `PnlOfficeEditions`, `PnlSoftware`), remplis par le code.

**`XamlLoader.ps1`** 🆕
- `Initialize-WpfApplication -ThemePath` — crée l'objet `System.Windows.Application` s'il n'existe pas déjà (un seul par processus) et y fusionne `Theme.xaml` : les `StaticResource` des fragments chargés séparément se résolvent ainsi (§11, DEC4).
- `Import-Xaml -Path` — charge un fichier XAML (`XamlReader.Load`) et renvoie `{ Root, Controls }` où `Controls` est la table des éléments nommés (mécanisme `$UI` existant, généralisé à chaque fragment).

**`Controls.ps1`** 🆕 — Fabriques de contrôles générés (remplacent `Add-AppRow`, `New-GridColumn`, les cards en dur).
- `New-SelectableCard -Key -Title -Subtitle -LogoPath` — `ToggleButton` au style `Card`, logo affiché seulement si le fichier existe (échec de chargement journalisé en `DEBUG`, plus avalé).
- `New-SoftwareRow -Software` — ligne Nom / Éditeur / Silencieux avec info-bulle de la commande.
- `New-CheckItem -Content -Tag -IsChecked -IsEnabled` — case simple (sessions, cartes réseau, logiciels de la section 8).
- `Set-ExclusiveSelection -Cards -Source` — une seule card cochée par groupe, re-clic = désélection (comportement existant, écrit une fois au lieu de deux).

**`SectionRegistry.ps1`** 🆕 — Contrat des sections d'interface.
- `Register-UiSection -Id -Number -Column -XamlPath -Initialize -GetSelection -Validate -OnSnapshot` :
  - `Initialize(Controls, Context)` : branche les événements, génère les contrôles issus de la configuration ;
  - `OnSnapshot(Controls, Snapshot)` : remplit les listes quand les détections sont terminées ;
  - `GetSelection(Controls, Selection)` : écrit **sa** partie de la `Selection` ;
  - `Validate(Controls)` : `$null` ou un motif qui bloque Lancer (« session à créer : mot de passe vide »).
- `Get-UiSection [-Id]` — une section, ou toutes triées par numéro.
- (it. 9) Colonne **`Settings`** : la section est une page de l'onglet Réglages (numérotée à partir de 100, sans `GetSelection` ni `Validate` : un réglage ne bloque jamais Lancer). Rappel facultatif **`OnSettingsChanged(Section, Context)`** : appelé par `Publish-SettingsChanged` (`MainWindow.ps1`) quand un réglage enregistré change ce que d'autres sections affichent (ex. la section 8 régénère ses cases après une modification du catalogue, en conservant les cases cochées).

**`Sections/*.ps1`** 🆕 — Une section du cahier par fichier, chacun n'appelant que `Register-UiSection` :

| Fichier | Rôle propre |
|---|---|
| `ConnectivitySection.ps1` (0) | Pastille verte / rouge ; sonde `New-ConnectivityProbe` à l'intervalle configuré ; journalise seulement les **changements** d'état ; `Validate` bloque Lancer tant que la connexion n'est pas validée. |
| `ComputerNameSection.ps1` (1, it. 12) | Rappel : nom actuel, pastille « Nom par défaut de Windows » si `Test-DefaultComputerName`, consigne de renommage à la main avant l'outil. Ne contribue pas à la sélection, ne bloque jamais Lancer. |
| `InstalledSoftwareSection.ps1` (2) | Liste générée depuis `Snapshot.Software` ; « Tout cocher » ; légende ⚠. |
| `MicrosoftAppsSection.ps1` (3) | Cases et méthodes affichées ; « Dossier OneDrive » grisé tant que OneDrive est décoché ; nombre de fichiers. |
| `LocalAccountsSection.ps1` (4) | Comptes supprimables et liste des exclus avec motif. |
| `VendorUtilitySection.ps1` (5) | Cards générées depuis `config.Utilities` ; présélection `Snapshot.SuggestedUtilityKey` ; clic → `Start-Prefetch` ; état du téléchargement affiché sous les cards. |
| `OfficeSection.ps1` (6) | Cards générées depuis `config.Office.Editions` ; pastilles Avec / Sans Teams visibles seulement si l'édition a un `NoTeamsProductId` ; cases `OptionalApps`. |
| `UpdatesSection.ps1` (7) | « MàJ utilitaire » grisée sans card choisie (lit l'état de la section 5 par la `Selection`, pas par ses contrôles). |
| `SoftwareSection.ps1` (8) | Cases générées depuis `Context.SoftwareCatalog` (it. 9), info-bulle = commande d'installation ; régénérées par `OnSettingsChanged` ; catalogue vide → « Aucun logiciel : ajoutez-en dans l'onglet Réglages ». |
| `SoftwareCatalogSettingsSection.ps1` (Réglages, it. 9) | Liste des logiciels du catalogue ; formulaire (libellé, coché par défaut, type winget / lien direct et leurs champs) avec règles vérifiées à la saisie et aperçu de la commande ; boutons **Tester** (sans téléchargement ni installation, en arrière-plan, résultat ligne à ligne), **Enregistrer** (confirmation si l'entrée n'a pas été testée avec succès depuis sa dernière modification), **Nouveau**, **Retirer** (confirmation). Désactivée pendant une exécution. |
| `SystemSettingsSection.ps1` (9) | Une case par carte réseau ; case alimentation avec libellé calculé (`ApplyOnBattery`). |
| `InventorySection.ps1` (10) | Bloc N/S + MAC ; bouton Copier ; emplacement de l'export. |
| `NewLocalAccountSection.ps1` (11, it. 8) | Case « Créer une session locale » qui active le formulaire : nom de session, nom complet, mot de passe et confirmation (`PasswordBox` : le texte n'est jamais lu, seulement `SecurePassword`), « Administrateur du poste », « Le mot de passe n'expire jamais » et « Changer le mot de passe à la première ouverture » (exclusives). Défauts depuis `config.NewLocalAccount`. Motif du refus affiché sous le formulaire ; `Refresh` retient les sessions cochées pour suppression et le futur nom d'hôte (un nom libéré par la section 4 redevient disponible) ; `Validate` bloque Lancer. |

**`LogView.ps1`** 🆕
- `Add-LogLine -RichTextBox -Entry` — ajoute la ligne colorée selon le niveau (couleurs du thème), défile en bas ; limite l'affichage aux 5 000 dernières lignes (le fichier, lui, garde tout).

**`UiPump.ps1`** 🆕 — Le seul `DispatcherTimer` de l'application (la sonde réseau de la section 0 s'y enregistre par `Register-UiTickHandler`).
- `Start-UiPump -Context -Handlers` — toutes les 200 ms : vide la file du journal vers `LogView`, met à jour la progression, détecte la fin des travaux d'arrière-plan et appelle leur rappel (`OnSnapshot`, fin de préchargement, fin d'exécution).
- `Stop-UiPump`.

**`MainWindow.ps1`** 🆕 — Assemble la fenêtre ; aucune règle métier.
- `Start-MainWindow -Context` — `Initialize-WpfApplication`, charge la coquille, insère chaque fragment de section dans sa colonne, appelle les `Initialize`, lance `Get-MachineSnapshot` en arrière-plan, démarre la pompe, affiche la fenêtre.
- `Update-LaunchState` — Lancer actif si **toutes** les sections renvoient `Validate = $null` et qu'aucune exécution n'est en cours ; affiche le premier motif bloquant (remplace `Update-LaunchState` qui connaissait chaque contrôle).
- `Invoke-Launch` — construit la `Selection` (chaque `GetSelection`), le plan (`New-ExecutionPlan`) ; en mode réel, boîte de confirmation avec `Format-ExecutionPlanSummary` ; puis `Start-ExecutionPlan`, désactive le formulaire jusqu'à la fin.
- `Confirm-WindowClose` — confirmation si une exécution est en cours.

### 5.9 Outillage (poste de développement, jamais sur la clé)

**`tools/Invoke-Tests.ps1`** 🆕 — Lance Pester 5 sur `tests/` avec couverture de `src/FastPrepare.Core` et `src/FastPrepare.Application` ; échoue si un test échoue. Pester 5 est installé sur le poste de développement uniquement (Windows 11 n'embarque que Pester 3.4) — DEC5.

**`tools/Invoke-Lint.ps1`** 🆕 — PSScriptAnalyzer avec `PSScriptAnalyzerSettings.psd1` (règles par défaut + `PSUseCompatibleSyntax` cible 5.1, `PSAvoidUsingInvokeExpression`, `PSUseApprovedVerbs`, `PSAvoidGlobalVars`) ; vérifie aussi l'encodage (BOM UTF-8 sur `*.ps1|psm1|psd1`, CRLF sur `*.cmd`).

**`tools/Build-Usb.ps1`** 🆕 — `-Destination E:\` : lance tests et lint, puis copie **uniquement** `Lancer.cmd`, `Preparation.ps1`, `config.json`, `software.json` (it. 9), `src/`, `logos/`, `packages/` et un dossier `logs/` vide ; retire la marque de zone (`Unblock-File`) des scripts copiés ; écrit `VERSION.txt` (date, empreinte de `config.json`).

**`.editorconfig`**, **`.gitattributes`**, **`.gitignore`** 🆕 — Encodage et fins de ligne (§1) ; `logs/`, `packages/`, `*.log` ignorés.

### 5.10 Tests

Tests Pester sous `tests/`, en miroir de `src/`. `Core` est testé **sans mock** (fonctions pures) ; les étapes sont testées avec les fonctions d'`Infrastructure` remplacées par `Mock -ModuleName FastPrepare.Application`.

| Fichier de test | Ce qu'il prouve |
|---|---|
| `Core/ComputerName.Tests.ps1` | `DESKTOP-7Q4K2LM` et `LAPTOP-AB12CD34` reconnus (casse indifférente) ; `PC-0042`, `DESKTOP-01`, nom vide : non. |
| `Core/UninstallStrategy.Tests.ps1` | Les quatre lignes du tableau du cahier à partir de `Fixtures/registry-uninstall-entries.json` (QuietUninstallString prioritaire, MSI par `PSChildName` puis par chaîne `/I{GUID}`, `unins000.exe`, NSIS, assistant) ; `Get-UninstallOrder` met les assistants en dernier. |
| `Core/OdtConfiguration.Tests.ps1` | XML valide pour chaque édition de `config.valid.json` ; aucune balise contenant « Teams », « PIDKEY » ou « CompanyName » ; « Sans Teams » → `O365BusinessEEANoTeamsRetail` ; refus de « Sans Teams » pour LTSC ; une `ExcludeApp` par case décochée. |
| `Core/DotNetRequirement.Tests.ps1` | DCU 5.7.0 → .NET 8 dans [8.0.8 ; 8.0.25] ; 5.7.1 → .NET 10 ≥ 10.0.8 ; comparaison numérique (`8.0.9 < 8.0.25`). |
| `Core/LocalAccountPolicy.Tests.ps1` | RID 500/501/503/504 et compte connecté exclus ; RID 1001 supprimable. |
| `Core/LocalAccountCreation.Tests.ps1` (it. 8) | Chaque motif de refus du nom (longueur 20/21, caractères interdits, points, doublon insensible à la casse, nom du poste) ; mot de passe vide, trop long, confirmation différente, identique ; SID des groupes ; incohérences détectées par `Test-Selection` ; `Clear-SelectionSecret`. |
| `Core/PathGuard.Tests.ps1` | `C:\Users`, `C:\Users\Default`, `C:\Users\Public`, le profil connecté, `C:\Users\x\..\..\Windows` refusés ; `C:\Users\ancien` accepté. |
| `Core/ManufacturerMatch.Tests.ps1`, `Inventory.Tests.ps1`, `CommandLine.Tests.ps1`, `Selection.Tests.ps1` | Présélection (`Hewlett-Packard` → hp, `LENOVO` → lenovo, inconnu → aucune) ; format et nom de fichier sûr ; découpe des lignes avec guillemets ; incohérences de sélection détectées. |
| `Core/SoftwareCatalog.Tests.ps1` (it. 9) | Chaque règle d'une entrée winget et lien direct, identifiant déduit du libellé et rendu unique, normalisation (seuls les champs du type sont conservés), commande affichée. |
| `Infrastructure/SoftwareCatalog.Tests.ps1` (it. 9) | Lecture (fichier absent → vide + avertissement ; JSON invalide, version inconnue, doublon → erreur citant l'entrée), écriture atomique avec `.bak`, relecture identique, JSON indenté ; `Test-RemoteFile` et `Get-WingetPackageInfo` (sorties et codes simulés). |
| `Application/SoftwareCatalog.Tests.ps1` (it. 9) | Ajout, remplacement (changement d'identifiant), retrait, refus d'une entrée invalide sans écriture ; test winget et lien direct (adaptateurs simulés) : réussite, paquet introuvable, page web au lieu d'un fichier, winget absent ; **aucun appel d'installation ni de téléchargement** pendant un test. |
| `Infrastructure/AppConfig.Tests.ps1` | `config.valid.json` accepté ; chaque clé obligatoire retirée → erreur qui cite son chemin ; ancienne configuration (sans `ConfigVersion`) refusée avec un message explicite. |
| `Application/StepRegistry.Tests.ps1` | Chaque étape de `Steps/` est dans `StepOrder` et réciproquement ; aucun doublon. |
| `Application/ExecutionPlan.Tests.ps1` | Avec `Fixtures/selection.full.json`, les actions sortent **dans l'ordre du cahier** quelle que soit l'ordre des sections ; sélection vide → plan vide ; carte avec IPv6 déjà désactivé → pas d'action. |
| `Application/ExecutionEngine.Tests.ps1` | Simulation : aucun `Invoke` appelé, une ligne `SIMU` par action. Réel : une action qui lève une erreur est journalisée `ERREUR` et **les suivantes s'exécutent** ; résultats agrégés justes ; « redémarrage requis » propagé au rapport. |
| `Application/Steps/*.Tests.ps1` | Pour chaque étape : `Plan` produit les bonnes actions, `Invoke` appelle les bonnes fonctions d'`Infrastructure` avec les bons arguments (mocks) ; garde de chemin et comptes protégés revérifiés dans `Invoke`. Session créée (it. 8) : **le mot de passe n'apparaît ni dans le plan, ni dans le fichier journal**, en simulation comme en réel. |
| `Architecture.Tests.ps1` | Analyse statique des sources : aucun `System.Windows` hors `FastPrepare.UI` ; aucun `Get-CimInstance`, `Get-ItemProperty HKLM:`, `Start-Process` hors `Infrastructure` ; aucun `Invoke-Expression` ; aucune URL `http(s)://` dans `src/` (règle « liens jamais dans le code ») ; aucun fichier sans BOM. |

---

## 6. Où vit chaque règle (source unique)

Une règle n'est écrite qu'une fois ; les autres fichiers l'**appellent**. Toute revue peut vérifier qu'aucune n'est réimplémentée ailleurs. La colonne **Preuve** dit ce qui démontre que la règle tient ; une règle sans preuve n'est pas considérée comme livrée.

| Règle (référence du cahier) | Propriétaire unique | Appelée par | Preuve |
|---|---|---|---|
| Ordre d'exécution (« Ordre d'exécution », 1 à 13) | `Application/StepOrder.ps1` (`Get-StepOrder`) | `StepRegistry`, `ExecutionPlan` | `ExecutionPlan.Tests` ; `StepRegistry.Tests` |
| Échec d'une étape → journal rouge et suite | `Application/ExecutionEngine.ps1` (`Invoke-ExecutionPlan`) | toutes les étapes | `ExecutionEngine.Tests` (action en échec, suivantes exécutées) |
| Mode simulation | `AppContext` (résolution) + `ExecutionEngine` (seul lecteur) | — | `ExecutionEngine.Tests` ; `Architecture.Tests` (aucune étape ne lit `Context.Mode`) |
| Nom attribué par Windows (section 1) | `Core/ComputerName.ps1` | `ComputerNameSection` (rappel) | `ComputerName.Tests` |
| Stratégie de désinstallation (tableau « Désinstallation silencieuse ») | `Core/UninstallStrategy.ps1` (`Resolve-UninstallStrategy`) | `MachineSnapshot` | `UninstallStrategy.Tests` |
| Silencieux d'abord, assistants en dernier | `Core/UninstallStrategy.ps1` (`Get-UninstallOrder`) | `UninstallSoftware.step` | `UninstallStrategy.Tests` |
| Comptes exclus d'office (section 4) | `Core/LocalAccountPolicy.ps1` | `MachineSnapshot`, `RemoveLocalAccounts.step` (revalidation) | `LocalAccountPolicy.Tests` |
| Nom et mot de passe d'une session à créer (F1) | `Core/LocalAccountCreation.ps1` | `NewLocalAccountSection` (affichage), `Test-Selection`, `CreateLocalAccount.step` (revalidation) | `LocalAccountCreation.Tests` |
| Groupes d'une session créée (par SID) | `Core/LocalAccountCreation.ps1` (`Get-LocalAccountGroupSid`) | `CreateLocalAccount.step` | `LocalAccountCreation.Tests` |
| Mot de passe jamais en clair ni journalisé | `Core/LocalAccountCreation.ps1` (seule comparaison, en mémoire non managée) ; `SecureString` de la `PasswordBox` à `New-LocalUser` | `NewLocalAccountSection`, `CreateLocalAccount.step`, `New-LocalAccount` | `Architecture.Tests` (aucune conversion de `SecureString` en texte ailleurs) ; tests de l'étape (journal relu) |
| Suppression récursive sûre | `Core/PathGuard.ps1` | `RemoveLocalAccounts.step`, `RemoveOneDrive.step` | `PathGuard.Tests` ; tests des deux étapes |
| XML ODT (section 6) et suppression ODT (section 3) | `Core/OdtConfiguration.ps1` | `InstallOffice.step`, `RemoveMicrosoftApps.step`, `OfficeSection` (résumé) | `OdtConfiguration.Tests` |
| ID produit avec / sans Teams | `Core/OdtConfiguration.ps1` (`Get-OfficeProductId`) + données `config.Office.Editions` | `New-OdtInstallXml` | `OdtConfiguration.Tests` |
| Runtime .NET selon la version de DCU | `Core/DotNetRequirement.ps1` + données `Utilities.dell.DotNet` | `InstallVendorUtility.step`, `Prefetch` | `DotNetRequirement.Tests` |
| Présélection de la marque (section 5) | `Core/ManufacturerMatch.ps1` + `ManufacturerPattern` | `MachineSnapshot` | `ManufacturerMatch.Tests` |
| Une seule card par groupe | `UI/Controls.ps1` (`Set-ExclusiveSelection`) | `VendorUtilitySection`, `OfficeSection` | recette manuelle |
| Conditions d'activation de Lancer | `UI/MainWindow.ps1` (`Update-LaunchState`) à partir des `Validate` de section | toutes les sections | recette manuelle |
| Liens, versions, identifiants winget | `config.json` | étapes, `Prefetch` | `Architecture.Tests` (aucune URL dans `src/`) ; `AppConfig.Tests` |
| Validité de la configuration | `Infrastructure/Config/AppConfig.ps1` (`Assert-AppConfig`) | `Preparation.ps1` | `AppConfig.Tests` |
| Règles d'une entrée du catalogue logiciel (F2) | `Core/SoftwareCatalog.ps1` (`Get-SoftwareEntryError`) | `Assert-SoftwareCatalog` (fichier), `Set-SoftwareCatalogEntry` (enregistrement), onglet Réglages (saisie) | `SoftwareCatalog.Tests` (Core) |
| Écriture du catalogue | `Infrastructure/Config/SoftwareCatalog.ps1` (`Save-SoftwareCatalog`) | `Application/SoftwareCatalog.ps1` | `SoftwareCatalog.Tests` (Infrastructure) ; `Architecture.Tests` (l'outil n'écrit jamais `config.json`) |
| Test d'une entrée sans téléchargement | `Application/SoftwareCatalog.ps1` (`Test-SoftwareCatalogEntry`) | onglet Réglages | `SoftwareCatalog.Tests` (Application) |
| Lancement d'un processus externe | `Infrastructure/System/Process.ps1` | toutes les étapes | `Architecture.Tests` (aucun `Start-Process` ailleurs) |
| Codes de sortie MSI / outils constructeur | `Process.ps1` (MSI) + `Update.SuccessExitCodes` (outils) | étapes | `Process.Tests` |
| Téléchargement et vérification | `Infrastructure/System/Download.ps1` | `Odt`, `InstallVendorUtility.step`, `Prefetch` | `Download.Tests` (empreinte fausse → refus ; signature invalide → refus) |
| winget présent (contraintes du cahier) | `Infrastructure/System/Winget.ps1` (`Assert-Winget`) | étapes 06 et 08, `Prefetch` | `Winget.Tests` (mocks des trois cas) ; recette sur poste sans winget |
| Source winget utilisable, réparée une fois (it. 10) | `Infrastructure/System/Winget.ps1` (`Invoke-Winget`, `Test-WingetSource`) | tous les appels à winget ; `MachineSnapshot` (vérification au démarrage) | `WingetSource.Tests` ; recette « autre compte administrateur » |
| Format du journal | `Infrastructure/Logging/RunLog.ps1` | tous | `RunLog.Tests` |
| Format et nom de l'inventaire | `Core/Inventory.ps1` | `MachineSnapshot`, `ExportInventory.step`, `InventorySection` | `Inventory.Tests` |
| Rappels des actions manuelles | `config.ManualReminders` | mémo de la fenêtre, `FinalReport` | `FinalReport.Tests` |
| Jamais de redémarrage automatique | aucun appel à `Restart-Computer`, aucun `-Restart`, ODT et outils lancés avec leurs options « sans redémarrage » | — | `Architecture.Tests` (motifs interdits) ; recette |
| Création d'un runspace | `Infrastructure/Runtime/BackgroundRunner.ps1` | `MainWindow`, `Prefetch`, `ExecutionEngine` | `Architecture.Tests` |

---

## 7. Sécurité et robustesse

L'outil s'exécute **en administrateur** sur un poste qui sera remis à un utilisateur ; une erreur se paie en données perdues (profils, OneDrive) ou en poste compromis (exécutable piégé). Les mesures ci-dessous sont proportionnées à ce contexte.

### 7.1 Exécution de code

| Risque | Mesure | Fichier |
|---|---|---|
| Interprétation d'une chaîne comme du code | Aucun `Invoke-Expression`, aucun `cmd /c` sauf repli tracé pour une `UninstallString` non analysable ; exécutable et arguments toujours séparés. | `Process.ps1`, `CommandLine.ps1` ; `Architecture.Tests` |
| Lien ajouté au catalogue depuis l'interface (it. 9) | Mêmes garde-fous qu'un lien de `config.json` : `https://` exigé à la saisie et à la lecture, **éditeur attendu obligatoire** pour un lien direct (signature vérifiée avant tout lancement), empreinte SHA-256 facultative ; le test ne lance jamais rien. | `SoftwareCatalog.ps1` (Core), `InstallSoftware.step.ps1` |
| Catalogue corrompu par une écriture interrompue (clé retirée) | Écriture dans un fichier temporaire puis remplacement atomique, ancienne version gardée en `software.json.bak` ; un catalogue illisible est refusé au démarrage avec son chemin. | `Config/SoftwareCatalog.ps1` |
| Exécutable téléchargé falsifié (lien direct Thin Installer, `setup.exe` ODT) | HTTPS imposé par `Assert-AppConfig` ; `Assert-TrustedExecutable` (signature Authenticode `Valid` + éditeur attendu) ; empreinte SHA-256 si renseignée. | `Download.ps1`, `AppConfig.ps1` |
| Paquet winget usurpé | `--exact --source <source>` toujours précisés ; identifiants dans la configuration, relus à chaque changement de version (le cahier demande de les revérifier au moment de coder). | `Winget.ps1` |
| Résolution d'un mauvais `powershell.exe` | Chemin absolu dans `Lancer.cmd`. | `Lancer.cmd` |
| Politique d'exécution | `-ExecutionPolicy Bypass` limité au processus (aucune modification de la politique du poste). `Build-Usb` débloque les fichiers copiés. | `Lancer.cmd`, `Build-Usb.ps1` |
| Module chargé depuis un emplacement inattendu | Modules importés **par chemin absolu** calculé depuis `$PSScriptRoot`, jamais par nom (pas de recherche dans `PSModulePath`). | `Preparation.ps1`, `BackgroundRunner.ps1` |

### 7.2 Actions destructives

| Risque | Mesure | Fichier |
|---|---|---|
| Suppression du mauvais compte | Comptes protégés exclus à l'affichage **et** revérifiés juste avant suppression ; SID (et non nom) comme identifiant. | `LocalAccountPolicy.ps1`, `RemoveLocalAccounts.step.ps1` |
| Session créée par erreur, ou à moitié (it. 8) | Case décochée par défaut ; résumé du plan dans la confirmation du mode réel ; création atomique (compte retiré si l'ajout aux groupes échoue) ; un compte existant n'est jamais modifié (ni mot de passe réinitialisé, ni groupe changé). | `NewLocalAccountSection.ps1`, `LocalAccounts.ps1` |
| Fuite du mot de passe saisi (it. 8) | `SecureString` de bout en bout ; jamais dans un `Label`, un `Details`, un message d'erreur ni la ligne de commande de `net.exe` ; libéré après chaque rafraîchissement et après l'exécution (`Clear-SelectionSecret`). | `LocalAccountCreation.ps1`, `CreateLocalAccount.step.ps1`, `MainWindow.ps1` |
| Suppression récursive hors cible (`C:\Users`, profil connecté) | `Test-SafeProfilePath` avant tout `Remove-Item -Recurse`. | `PathGuard.ps1` |
| Ruche du profil Default restée chargée | Déchargement en `finally`. | `OneDrive.ps1` |
| Exécution réelle déclenchée par erreur | Mode simulation par défaut ; en mode réel, boîte de confirmation avec le résumé du plan ; bandeau permanent indiquant le mode. | `AppContext.ps1`, `MainWindow.ps1` |
| Deux exécutions simultanées | Bouton Lancer et formulaire désactivés pendant l'exécution. | `MainWindow.ps1` |

### 7.3 Données et traces

- Le journal ne contient **aucun secret** : le XML ODT n'a ni clé ni nom d'organisation (cahier), et le mot de passe d'une session créée (it. 8) n'y figure jamais : seuls le nom, le groupe et l'option d'expiration sont journalisés. Il contient des données d'inventaire (N/S, MAC, noms de comptes locaux supprimés) : la clé USB doit être traitée comme un support interne.
- Idempotence : relancer l'outil sur un poste déjà préparé ne doit rien casser (produit MSI absent `1605`, Appx absent, compte absent = succès).
- Une configuration invalide est refusée **au démarrage**, jamais découverte au milieu d'une exécution.

---

## 8. Journal — contrat de traçabilité

### 8.1 Contrat existant, conservé

| Élément | Valeur |
|---|---|
| Dossier | `logs\` à côté de `Preparation.ps1` ; repli `%TEMP%\FastPrepare` si la clé est en lecture seule (le dossier de repli actuel, `PreparationPoste`, est renommé). |
| Fichiers | `Journal_<NOM-HÔTE>_<yyyyMMdd-HHmmss>.log` ; `Inventaire_<N/S>_<yyyyMMdd-HHmmss>.txt` (même horodatage). |
| Encodage | UTF-8 avec BOM. |
| Ligne | `HH:mm:ss [NIVEAU] message` |
| Niveaux | `INFO` (gris), `OK` (vert), `ERREUR` (rouge), `ATTN` (jaune), `SIMU` (bleu). |

### 8.2 Ajouts

- Niveau **`DEBUG`**, écrit dans le fichier seulement : commandes effectives, codes de sortie, durées, sorties techniques utiles au support. La fenêtre reste lisible pour le technicien.
- Lignes d'étape : `HH:mm:ss [INFO] [ETAPE 5/13 · section 2] Désinstallation silencieuse (MSI) : <logiciel>` puis `[OK] … (12 s)` ou `[ERREUR] … : code de sortie 1603`. Le numéro d'étape (ordre du cahier) et le numéro de section (interface) sont distincts : les deux figurent, la confusion actuelle (« 3. » dans le journal pour la section 3 **et** pour l'étape 3) disparaît.
- En-tête du journal : version de l'outil (`VERSION.txt`), mode (`Simulation` / `Real`), empreinte de `config.json`, poste (constructeur, modèle, N/S, Windows).
- Rapport final (étape 14) : nombre d'actions réussies / échouées / simulées, rappel de chaque échec, « redémarrage requis », rappels manuels, emplacement du journal.

---

## 9. Ordre de développement — itérations

L'ordre suit les dépendances (§4.1) et le risque : on **restructure d'abord à comportement constant**, puis on ajoute le moteur réel en commençant par les actions réversibles et en finissant par les plus longues. Chaque itération est utilisable sur une clé et se termine par `tools/Invoke-Tests.ps1`, `tools/Invoke-Lint.ps1` verts et la partie concernée de `docs/recette.md` déroulée sur un poste réel.

### Itération 0 — Fondations, parité avec l'existant

- `git init`, `.editorconfig`, `.gitattributes`, `.gitignore`, `README.md`, `docs/CONTRIBUTING.md`, outillage `tools/`.
- Quatre modules et leurs manifestes ; `Preparation.ps1` réduit au démarrage ; `Lancer.cmd` (chemin absolu, arguments).
- `config.json` version 2 (C1 à C9) et `Assert-AppConfig`.
- `AppContext`, `RunLog` (fichier + file), `LogView`, `UiPump`.
- XAML extrait : `Theme.xaml`, `MainWindow.xaml`, un fragment par section ; `SectionRegistry` et les onze fichiers de section **à comportement identique** ; cards constructeur, Office et logiciels générées depuis la configuration.
- `tests/Architecture.Tests.ps1`.
- **Sortie** : la fenêtre est visuellement identique à la maquette validée ; aucune règle métier n'a changé.

**État : ✅ livrée le 2026-11-10** (branche `iteration-0`). Écarts avec le contenu prévu, tous assumés :

- **Règles déplacées dès cette itération** : `Core` contient déjà `HostName`, `UninstallStrategy`, `LocalAccountPolicy`, `OdtConfiguration`, `ManufacturerMatch`, `Inventory`, `Selection` et leurs tests. Les sections ne pouvaient pas garder les règles du prototype sans les recopier dans l'interface, ce qui aurait contredit le §1. Restent pour l'itération 1 : `CommandLine`, `PathGuard`, `DotNetRequirement` (sans utilisateur avant les itérations 4 et 5).
- **Fichiers transitoires dans `Application`** : `SelectionSimulation.ps1` (`Invoke-SelectionSimulation`) reproduit la simulation du prototype à partir de la `Selection` seule, sans contrôle WPF ; il disparaît à l'itération 2 au profit du plan unique. `InventoryExport.ps1` (`Export-MachineInventory`) sera repris par l'étape `ExportInventory.step.ps1`.
- **Relevé du poste encore synchrone** : `Get-MachineSnapshot` tourne sur le fil de l'interface, après l'affichage de la fenêtre (même ressenti que le prototype). Passage en arrière-plan : itération 1.
- **Noms au singulier** (convention du §1) : `Get-LocalAccount`, `Split-LocalAccount`, `Get-PhysicalAdapter`, `Get-UninstallEntry`, `Get-ExcludedOfficeApp`, `Get-UninstallOrder` (le verbe `Sort` n'est pas approuvé).
- **`Selection`** : `LocalAccounts.Items` et `Software.Items` portent les objets du relevé (pas seulement les SID) ; la case « MàJ utilitaire » est `Updates.VendorUtility`.
- **Contrat de section** : en plus de ceux du §5.8, deux rappels facultatifs, `Refresh` (réagir à la `Selection`, ex. section 7 qui suit la section 5) et `Dispose` (libérer la sonde réseau). Les gestionnaires d'événements retrouvent leur section par `Get-UiSection -Id` plutôt que par une fermeture (`GetNewClosure` perd l'accès aux fonctions privées du module) ; ils passent tous par `Invoke-UiAction`, qui journalise une erreur au lieu de fermer la fenêtre.
- **Mode réel** refusé au démarrage avec un message clair (`New-AppContext`) tant que le moteur n'existe pas.
- **Pester 5** : `tools/Invoke-Tests.ps1 -PesterPath` permet de l'utiliser sans l'installer (paquet extrait de la PowerShell Gallery).
- **`Architecture.Tests.ps1`** analyse les commandes réellement appelées (arbre syntaxique) et non le texte : les messages de simulation qui citent `Remove-LocalUser` ne sont pas des appels.
- **Vérifié** : 334 tests Pester verts, PSScriptAnalyzer sans avertissement ; fenêtre lancée sur un poste réel (Lenovo 20NR) avec clics simulés : présélection, sélection exclusive, licence sans Teams, blocage de Lancer par un nom d'hôte invalide, simulation dans l'ordre du cahier.

### Itération 1 — Règles pures et détections en arrière-plan

- `FastPrepare.Core` complet avec ses tests (HostName, UninstallStrategy, LocalAccountPolicy, PathGuard, OdtConfiguration, DotNetRequirement, ManufacturerMatch, Inventory, CommandLine, Selection).
- `BackgroundRunner`, adaptateurs de lecture (`Hardware`, `InstalledSoftware` avec sonde NSIS bornée, `LocalAccounts` lecture, `Network` lecture, `OneDrive` comptage), `MachineSnapshot`.
- Fenêtre affichée immédiatement, listes remplies à la fin des détections (indicateur « détection en cours… »).
- **Sortie** : E4 levé ; la fenêtre ne gèle plus au démarrage.

**État : ✅ livrée le 2026-11-10** (branche `iteration-1`). Écarts et constats :

- **`Core` complet** : `PathGuard` (`Test-SafeProfilePath`, avec `-AllowInsideProfile` pour un sous-dossier comme OneDrive, et `Test-SafeChildPath`), `CommandLine` (`Split-CommandLine`, `Expand-ConfigPath`, qui refuse une variable inconnue pour signaler une faute de frappe dans `config.json`), `DotNetRequirement` (`Test-VersionInRange`, `Select-DotNetRequirement`, qui renvoie `{ Requirement, IsExactMatch }` ; « 5.7.0 » couvre « 5.7.0.1234 »).
- **`BackgroundRunner`** : `Start-BackgroundWork`, `Test-BackgroundWorkCompleted`, `Receive-BackgroundWork`, `Stop-BackgroundWork`. Le bloc est transmis sous forme de texte (un scriptblock reste lié à son runspace d'origine) ; `$ErrorActionPreference = 'Stop'` est posé par l'état initial du runspace (deux `AddScript` formeraient un pipeline).
- **Journal partagé entre fils** : verrou (`SyncRoot`) autour de l'écriture du fichier, `File.AppendAllText` en UTF-8 avec BOM ; test de 600 écritures simultanées depuis deux fils, aucune perte.
- **Relevé du poste** : `Start-MachineSnapshot` (relevé et export d'inventaire dans un runspace) ; `Register-UiBackgroundWork` dans la pompe appelle le rappel sur le fil de l'interface à la fin du travail. Le contexte porte `ModulePaths` (modules non graphiques importés par le runspace).
- **Présélection constructeur** : elle n'écrase plus une card choisie par le technicien pendant la détection.
- **Bogue de PowerShell 5.1** rencontré : `@($liste)` sur une `List[object]` lève une `ArgumentException` dans le binder (« Les types des arguments ne correspondent pas »), ce qui fermait la fenêtre. Remplacé par `.ToArray()` ; le battement de la pompe est désormais entièrement protégé.
- **Mesuré** sur poste réel (Lenovo 20NR, 32 logiciels) : fenêtre affichée immédiatement, relevé prêt en 7 s ; le fil de l'interface reste réactif pendant tout le relevé (connexion validée pendant la détection). Il subsiste **un gel unique d'environ 0,6 s** au remplissage des sections, à la fin du relevé (construction des lignes de logiciels et première compilation des blocs de script). Un clic coûte ensuite ~30 ms. Piste si besoin : liste des logiciels en `ItemsControl` avec `DataTemplate` XAML au lieu de contrôles construits en code.
- **Vérifié** : 461 tests Pester verts (dont un test d'intégration du relevé réel en arrière-plan, marqué `Integration`), PSScriptAnalyzer sans avertissement, règle d'architecture « runspaces créés uniquement par `BackgroundRunner.ps1` ».

### Itération 2 — Plan unique, moteur en simulation

- `StepRegistry`, `StepOrder`, `ExecutionPlan`, `ExecutionEngine` (mode Simulation), `FinalReport`.
- Les treize fichiers d'étape avec leur `Plan` seulement (`Invoke` non implémenté → l'étape est refusée en mode réel avec un message clair).
- Suppression de `Invoke-Simulation`.
- **Sortie** : le journal de simulation contient les mêmes actions qu'aujourd'hui, dans l'ordre du cahier, produites par le plan ; D2 levé.

**État : ✅ livrée le 2026-11-10** (branche `iteration-2`). Écarts et précisions :

- **Contrat d'étape** (`StepRegistry.ps1`) : le `Plan` renvoie des actions (`New-StepAction -Label -Parameters -Details -Interactive`) et, au besoin, des avertissements (`New-PlanWarning`), journalisés en `ATTN` avant les actions. `Invoke` est facultatif : sans lui, l'action est refusée en mode réel (« pas encore disponible en mode réel », issue `NotImplemented`). Les paramètres d'une action ne contiennent que des données (vérifié par test), car le plan est construit sur le fil de l'interface et exécuté dans un runspace, qui a son propre catalogue d'étapes.
- **Chargement** : le module `Application` charge les fichiers communs, puis `Steps\*.step.ps1`, puis appelle `Assert-StepCatalog` : une étape absente de `StepOrder.ps1` (ou l'inverse) fait échouer l'import du module.
- **Moteur** : `Invoke-ExecutionPlan -StepCatalog` accepte un catalogue injecté (tests du comportement en échec sans toucher au système). `Start-ExecutionPlan` l'exécute en arrière-plan ; l'interface verrouille les deux colonnes et affiche « Exécution en cours… » jusqu'à la fin, et demande confirmation si l'on ferme la fenêtre pendant une exécution.
- **Étape 3 plus fine que la simulation du prototype** : un seul passage ODT de suppression (`New-OdtRemoveXml`, XML recopié dans le journal) pour Click-to-Run et MSI ; Teams en quatre actions (MSI Machine-Wide, dossier local, deux Appx). **QO1** : « Outlook classique » coché sans suppression d'Office produit un avertissement et aucune action. **OneNote** : seule l'application du Store est retirée par sa case ; la version Click-to-Run part avec « Office Click-to-Run » (avertissement sinon).
- **Étape 1** : aucune action quand l'inventaire a été exporté au démarrage (DEC10) ; le rapport final en donne l'emplacement.
- **`Test-Selection`** (Core) contrôle la cohérence avant la construction du plan ; une sélection incohérente est refusée.
- **Journal** : préfixe `[ETAPE 05/13 · section 2]` (contrat §8.2) ; rapport final avec bilan, échecs rappelés un par un, redémarrage nécessaire, inventaire, journal et rappels manuels.
- **Vérifié** : 623 tests Pester verts, PSScriptAnalyzer sans avertissement ; fenêtre réelle pilotée : 19 actions simulées dans l'ordre du cahier, formulaire verrouillé puis libéré.

### Itération 3 — Exécution réelle des actions réversibles

- `Process`, `Download`, `Winget` (dont `Assert-Winget` : E2), `Power`, `Network` (écriture).
- `Invoke` de `SetPowerPlan`, `DisableIpv6`, `InstallSoftware` (Adobe, E8), `RenameComputer`, `ExportInventory`.
- Mode réel activable (`Lancer.cmd -Real`), confirmation avant exécution.
- **Sortie** : première préparation réelle partielle sur poste de test.

**État : ✅ livrée le 2026-11-10** (branche `iteration-3`). Écarts et précisions :

- **Adaptateurs** : `Invoke-ExternalProcess` (`System.Diagnostics.Process`, exécutable et arguments séparés, `-SuccessExitCode`, `-RebootExitCode` 3010/1641, `-CaptureOutput`, `-Interactive`, signification des codes MSI dans le message d'erreur ; un délai dépassé laisse le processus en cours et le signale avec son PID plutôt que de le tuer) ; `Get-SystemExecutablePath` (System32, jamais le PATH) ; `Save-RemoteFile` (HTTPS imposé, BITS puis HttpClient, fichier `.partiel` renommé après vérification SHA-256) et `Assert-TrustedExecutable` ; `Assert-WingetAvailable` (réenregistrement par nom de famille, puis paquet hors ligne avec ses dépendances `.appx`/`.msix` du même dossier : **E2 levé**) ; `Install-WingetPackage` (« déjà installé » = succès, `--override` entre guillemets : **E8 levé**) ; `Set-PowerTimeout` (**E9** : batterie selon `ApplyOnBattery`) ; `Disable-AdapterIpv6` (vérifie le résultat) ; `Rename-LocalComputer` (`System/ComputerName.ps1`, sans effet si le nom est déjà le bon, jamais de `-Restart`).
- **Étapes réelles** : `export-inventory`, `install-software`, `disable-ipv6`, `set-power-plan`, `rename-computer`.
- **Mode réel activé** (`Lancer.cmd -Real`) avec bandeau rouge « MODE RÉEL » et confirmation. **Changement de comportement** : une action dont l'étape n'a pas encore d'`Invoke` est désormais **ignorée et signalée** (`ATTN`, issue `Skipped`), et non plus comptée en échec ; la confirmation annonce leur nombre et le rapport final les compte à part. Raison : avec les cases cochées par défaut, une exécution réelle aurait sinon produit une dizaine d'erreurs rouges sans rapport avec un vrai problème.
- **Codes de sortie de winget** traités comme succès : `0x8A150061` (déjà installé) et `0x8A15002B` (pas de mise à jour applicable) ; redémarrage : `0x8A150109`, 3010, 1641. À confirmer en recette.
- **Règles d'architecture ajoutées** : processus lancés uniquement par `Process.ps1` ; `Disable-NetAdapterBinding`, `Add-AppxPackage`, `Start-BitsTransfer`, `Get-AuthenticodeSignature` confinés à `Infrastructure`.
- **Vérifié** : 750 tests Pester verts. Les adaptateurs qui modifient le poste sont testés uniquement avec des simulacres ; `Invoke-ExternalProcess` est testé sur des commandes `cmd /c exit N` inoffensives, `Assert-TrustedExecutable` sur `notepad.exe`. Fenêtre ouverte en mode réel **sans lancer d'exécution** (bandeau, résumé de confirmation). **Aucune exécution réelle sur le poste de développement** : la première exécution réelle se fait en recette, sur un poste de test.

### Itération 4 — Désinstallations

- `LocalAccounts` (suppression), `Appx`, `OneDrive`, `Odt` (suppression), `InstalledSoftware` (code produit MSI).
- `Invoke` de `RemoveLocalAccounts`, `RemoveMicrosoftApps`, `RemoveOneDrive`, `UninstallSoftware` (silencieux puis assistants).
- **Sortie** : étapes 2 à 5 réelles ; recette sur un poste avec Office C2R, Office MSI 2016, Teams classique et nouveau, OneDrive peuplé, deux comptes locaux.

**État : ✅ livrée le 2026-11-10** (branche `iteration-4`). Écarts et précisions :

- **Emplacement des profils lu dans le registre** (`System/Profiles.ps1`, `Get-ProfileLocation` : racine `ProfilesDirectory`, profil courant, profil `Default`). Le relevé du poste le mémorise (`Snapshot.Profiles`) et chaque `Invoke` le relit juste avant de supprimer : la garde de chemin ne se fie jamais à une racine déduite du chemin à supprimer (l'étape OneDrive de l'itération 2 la déduisait encore, corrigé).
- **`Remove-GuardedFolder`** : seul point de suppression récursive, toujours derrière `Test-SafeProfilePath` ; testé sur de vrais dossiers dans le dossier de test de Pester.
- **Comptes** : `Remove-LocalAccountWithProfile` refuse un SID qui n'est pas celui d'un compte local (`S-1-5-21-…`) et un profil chargé (session ouverte) ; supprime l'instance `Win32_UserProfile` (dossier et clé `ProfileList`) puis le compte ; signale un dossier resté sur le disque. L'étape revérifie compte protégé et garde de chemin avec l'état relu sur le poste.
- **Programmes Microsoft** : ODT (`Initialize-OdtFolder` télécharge `setup.exe` si absent et vérifie la signature Microsoft à chaque fois ; `Invoke-Odt` écrit le XML à côté) ; `Remove-AppxEverywhere` (tous les utilisateurs + paquet provisionné, nom validé sans joker) ; Teams Machine-Wide par code produit MSI (`Get-MsiProductCodeByName`, `Uninstall-MsiProduct`, 1605 = déjà absent) ; dossier Teams classique du **profil connecté seulement** (QO2 tranchée provisoirement). Les applications concernées (`olk`, `ms-teams`, `Teams`, `OneDrive`) sont fermées avant retrait (`Stop-ProcessByName`).
- **OneDrive** : chaque installateur trouvé (System32, SysWOW64, Program Files avec `/allusers`, LocalAppData) ; clé `Run` du profil par défaut retirée en chargeant sa ruche, **toujours déchargée** même en cas d'erreur (testé). Les fichiers « à la demande » non téléchargés sont perdus avec le dossier : c'est le sens de la case, mais à rappeler en recette.
- **Logiciels** : `Invoke-UninstallCommand` (msiexec toujours pris dans System32, 1605 accepté ; assistant affiché et attendu ; repli `cmd.exe /c` retiré par DEC36 : commande non analysable = à faire à la main). **Ajout** : après la commande, `Wait-UninstallEntryRemoval` attend jusqu'à 2 min la disparition du logiciel de la liste (les désinstalleurs NSIS rendent la main avant d'avoir fini) ; s'il est toujours là (assistant annulé), l'action est en échec. Un logiciel sans commande de désinstallation produit un avertissement et aucune action.
- **Vérifié** : 805 tests Pester verts, PSScriptAnalyzer sans avertissement ; poste de développement intact après les tests (OneDrive, comptes, applications du Store, programmes). **Aucune exécution réelle sur le poste de développement.**

### Itération 5 — Utilitaires constructeurs

- `Prefetch` (E3), `Select-DotNetRequirement` branché (E5), éléments `Install` multiples (E6, Lenovo), `Update` structuré (D9).
- `Invoke` de `InstallVendorUtility` et `UpdateVendorUtility`.
- **Sortie** : recette sur un poste de chaque marque (Dell avec DCU 5.7.0 et 5.7.1, HP, Lenovo, Fujitsu).

**État : ✅ livrée le 2026-11-10** (branche `iteration-5`). Écarts et précisions :

- **Préchargement** (`Application/Prefetch.ps1`, E3) : en mode réel, le choix d'une card (clic ou présélection) lance `Start-Prefetch` en arrière-plan ; l'état s'affiche sous les cards (« préchargement en cours… », « préchargé », « installation par winget à l'exécution »). Sont préchargés : les éléments `download` (dans `Paths.Cache`, `%ProgramData%\FastPrepare\cache\<marque>`) et, pour Dell, la version proposée par winget et le runtime .NET correspondant. **En simulation, rien n'est téléchargé** (un fichier dans `%ProgramData%` serait déjà une modification du poste). Le cache est un simple dossier : aucun état partagé entre la fenêtre et le moteur. Décision **DEC13** : les paquets winget ne sont pas préchargés.
- **Dépendance .NET** (E5) : `Resolve-UtilityDotNetRequirement` (`winget show`, analyse tolérante à la langue de winget, puis `Select-DotNetRequirement`). Runtime déjà dans la plage → rien ; sinon `winget install --version <MaxVersion>` si la plage est bornée (DCU 5.7.0 → 8.0.25), puis vérification dans le registre (`Get-DotNetDesktopRuntimeVersion`). Un runtime plus récent de la même version majeure est signalé (`ATTN`) sans être désinstallé. Version d'outil absente de `config.json` → règle de la version inférieure la plus proche, signalée.
- **Éléments d'installation multiples** (E6) : Lenovo installe Commercial Vantage (`msstore`) **et** Thin Installer (lien direct, fichier préchargé réutilisé, signature `Lenovo` vérifiée au moment de lancer, arguments silencieux Inno Setup de `config.json`). Lien encore vide : l'élément est en échec explicite, les autres continuent.
- **Mise à jour** (D9) : `Expand-ConfigPath` avec `Paths.Variables` (`%ProgramFiles%`, `%ProgramFiles(x86)%`, `%ProgramData%`, `%OdtFolder%`, `%CacheFolder%`), puis `Find-InstalledExecutable` (chemin absolu vérifié, sinon PATH puis Program Files, Program Files (x86), `C:\SWSetup` sur trois niveaux). Nouveau champ facultatif **`Update.RebootExitCodes`**.
- **Codes de sortie dans `config.json`** (QO4, à confirmer en recette) : Dell `0, 500` (aucune mise à jour) / redémarrage `1, 5` ; HP `0, 256, 257` / `3010` ; Lenovo `0` / `3010` ; Fujitsu `0`. Chemins à confirmer : HP et Fujitsu par recherche (`HPImageAssistant.exe`, `ducmd.exe`) ; Lenovo `%ProgramFiles(x86)%\Lenovo\ThinInstaller\ThinInstaller.exe`.
- **Vérifié** : 859 tests Pester verts, PSScriptAnalyzer sans avertissement. Essai réel en **lecture seule** sur le poste de développement : fenêtre en mode réel sans exécution, clic sur Dell → vrai `winget show` (Dell Command Update 5.7.0 → runtime .NET 8, 8.0.8 à 8.0.25), rien écrit sur le poste.

### Itération 6 — Office

- `Invoke` de `InstallOffice` (quatre éditions, avec / sans Teams, exclusions).
- **Sortie** : recette des quatre éditions ; XML de chaque installation présent dans le journal.

**État : ✅ livrée le 2026-11-10** (branche `iteration-6`). Écarts et précisions :

- **`Invoke` de `install-office`** : `Initialize-OdtFolder` (réutilise le `setup.exe` téléchargé pour la suppression, signature Microsoft revérifiée), `Invoke-Odt -Name installation` (délai 120 min). Le XML est recopié en `INFO` dans le journal (affiché, pas seulement en `DEBUG`).
- **Vérification ajoutée** : `Get-OfficeClickToRunProduct` lit `ProductReleaseIds` de la configuration Click-to-Run ; un ODT terminé sans erreur mais sans l'ID produit attendu est un échec explicite (« absent, produits trouvés : … »). Format confirmé en lecture sur le poste de développement (`O365BusinessRetail`).
- **Ordre** : suppression (étape 3) puis installation (étape 7) dans la même exécution, deux passages ODT distincts (testé).
- **Test rendu indépendant de l'avancement** : le test des étapes ignorées en mode réel compare au nombre d'actions sans `Invoke` au lieu d'un nombre fixe.
- **Vérifié** : 870 tests Pester verts, PSScriptAnalyzer sans avertissement. Aucune installation réelle sur le poste de développement.

### Itération 7 — Windows Update, rapport final, livraison

- `WindowsUpdate`, `Invoke` de `RunWindowsUpdate`.
- Copie du journal en repli vers la clé (E7), progression « étape n / N », confirmation à la fermeture.
- `Build-Usb.ps1` finalisé ; `docs/recette.md` déroulée intégralement.
- **Sortie** : toutes les exigences du cahier couvertes ; `Execution.DefaultMode` peut passer à `Real` (DEC6).

**État : ✅ livrée le 2026-11-10** (branche `iteration-7`). Écarts et précisions :

- **Windows Update** (`System/WindowsUpdate.ps1`, `Invoke-WindowsUpdatePass`) : une passe par l'API Windows Update Agent (recherche `IsInstalled=0 and IsHidden=0`, contrats acceptés, téléchargement, installation, résultat par mise à jour). La session COM est injectable : la logique est testée avec une fausse session. **Constat sur poste réel** (recherche seule, en runspace MTA comme le moteur) : les 5 mises à jour trouvées, des pilotes, se déclaraient toutes « peut demander une saisie » ; les écarter, comme prévu au départ, aurait vidé l'étape. Aucune mise à jour n'est donc écartée : l'installeur est en mode silencieux forcé (`ForceQuiet`, `AllowSourcePrompts = $false`, propriétés vérifiées sur le vrai objet COM) et une mise à jour qui exigerait vraiment une saisie échoue et est signalée. **QO3** : une seule passe ; les mises à jour encore disponibles après la passe sont comptées et signalées (`ATTN`), sans relance. Mises à jour en échec : l'action est en échec avec leurs titres, le redémarrage nécessaire reste signalé.
- **Copie du journal sur la clé** (E7) : le journal retient le dossier demandé (`RequestedFolder`) ; en fin de rapport, s'il a fallu se replier sur `%TEMP%`, `Copy-RunLogToDrive` recopie journal et inventaire sur la clé si elle est redevenue accessible, sinon consigne de copie manuelle.
- **Avancement** (E10) : le moteur publie `Publish-RunProgress` (entrées `PROGRESS`, jamais écrites dans le fichier) ; la fenêtre affiche une barre et « Action n / N : … » sous Lancer.
- **`Build-Usb.ps1`** finalisé : refuse une destination dans le dépôt, valide `config.json` avant de copier et affiche ses avertissements, signale l'absence du paquet winget hors ligne, remplace `src\` en entier, conserve les journaux présents sur la clé (testé dans `tests/Tools.Tests.ps1`).
- **Toutes les étapes ont un `Invoke`** (test dédié) : plus aucune action « ignorée » en mode réel.
- **DEC6 appliquée telle quelle** : `Execution.DefaultMode` reste `Simulation` tant que la recette complète (`docs/recette.md`) n'a pas été déroulée sur postes de test ; le passage à `Real` est un changement d'une ligne dans `config.json`, à faire après la recette.
- **Vérifié** : 898 tests Pester verts, PSScriptAnalyzer sans avertissement ; recherche Windows Update réelle en lecture seule ; aucune installation sur le poste de développement.

### Itération 8 — Créer une session locale (F1)

Première fonctionnalité ajoutée après le cahier ; elle suit les recettes §10.1 (étape) et §10.5 (section) sans modifier les étapes existantes.

- `Core/LocalAccountCreation.ps1` : `Get-LocalAccountNameError`, `Get-LocalAccountPasswordError`, `Get-LocalAccountGroupSid` ; `Selection.ps1` : bloc `NewLocalAccount`, contrôles dans `Test-Selection`, `Clear-SelectionSecret` ; `LocalAccountPolicy.ps1` : `Split-LocalAccount` renvoie aussi `Names`.
- `Infrastructure/System/LocalAccounts.ps1` : `New-LocalAccount` (atomique, groupes par SID) ; `AppConfig.ps1` : bloc facultatif `NewLocalAccount` (C10).
- `Application/Steps/CreateLocalAccount.step.ps1` (`Plan` + `Invoke`) ; `StepOrder.ps1` : `create-local-account` au rang 14 (DEC14).
- `UI/Xaml/Sections/NewLocalAccount.xaml` et `UI/Sections/NewLocalAccountSection.ps1` (section 11) ; `MainWindow.ps1` libère le mot de passe après chaque rafraîchissement et en fin d'exécution.
- Tests : `LocalAccountCreation.Tests`, cas ajoutés à `AppConfig.Tests`, tests d'`New-LocalAccount` (mocks), de l'étape (journal relu : mot de passe absent), règle d'architecture « aucune conversion de `SecureString` en texte hors `LocalAccountCreation.ps1` ».
- `docs/recette.md` : section « Itération 8 ».
- **Sortie** : en mode réel, la session cochée est créée avec ses groupes et ses options ; le journal ne contient jamais le mot de passe ; une saisie invalide grise Lancer avec son motif.

**État : ✅ livrée le 2026-11-10** (branche `iteration-8`). Écarts et précisions :

- **`Format-LocalAccountSummary`** (Core) ajoutée : seule fabrique du libellé de la session (journal, confirmation). Elle ne reçoit pas le mot de passe, elle ne peut donc pas l'écrire.
- **SecureString libérée** : PowerShell masque l'exception d'une `SecureString` libérée (sa longueur devient `$null`) ; `Get-LocalAccountPasswordError` le détecte et l'étape échoue avec « mot de passe indisponible (déjà libéré) » au lieu de transmettre un objet inutilisable.
- **Groupes** : le membre est ajouté par son SID (`Add-LocalGroupMember -SID <groupe> -Member <SID du compte>`), sans dépendre de la langue de Windows ni du type d'objet renvoyé par `New-LocalUser`.
- **Nom du poste** : le plan transmet à l'action le nom actuel et le futur nom ; `Invoke` revalide avec les comptes relus sur le poste (`Get-LocalAccount`).
- **Fenêtre** : `Update-UiState` libère le mot de passe de chaque sélection instantanée ; `Invoke-Launch` garde la sélection lancée jusqu'à la fin de l'exécution, puis la libère (`Complete-Launch`), y compris en cas d'abandon ou d'erreur de construction du plan. `Validate` compare les deux saisies sur des copies libérées aussitôt.
- **Règles d'architecture ajoutées** : `New-LocalUser` et `Add-LocalGroupMember` réservés à `Infrastructure` ; aucune conversion de `SecureString` en texte (ni lecture de `PasswordBox.Password`) hors de `Core/LocalAccountCreation.ps1`, où chaque copie non managée est effacée.
- **Vérifié** : 1062 tests Pester verts, PSScriptAnalyzer sans avertissement ; essai de la fenêtre en simulation (saisies refusées puis acceptées, lancement, journal relu : mot de passe absent). Aucune session créée sur le poste de développement.

### Itération 9 — Catalogue des logiciels modifiable depuis l'interface (F2)

- `config.json` en version 3 : `Software[]` déplacé dans `software.json` (C11, DEC17) ; `Assert-AppConfig` refuse la version 2 avec la consigne de migration.
- `Core/SoftwareCatalog.ps1` (règles, normalisation, identifiant, commande affichée) ; `Test-Selection -SoftwareCatalog`.
- `Infrastructure/Config/SoftwareCatalog.ps1` (lecture, validation, écriture atomique) ; `Get-WingetPackageInfo` ; `Test-RemoteFile`.
- `Application/SoftwareCatalog.ps1` (modifier, retirer, tester, tester en arrière-plan) ; `AppContext` charge le catalogue ; `InstallSoftware.step.ps1` gère winget **et** lien direct.
- Interface : `TabControl` Préparation / Réglages, colonne `Settings` et rappel `OnSettingsChanged` dans `SectionRegistry`, page « Catalogue des logiciels », section 8 régénérée.
- `Build-Usb.ps1` copie `software.json` ; tests ; recette « Itération 9 ».
- **Sortie** : un technicien ajoute un logiciel depuis l'onglet Réglages, le teste sans rien télécharger ni installer, l'enregistre, et le retrouve en section 8 ; une exécution réelle l'installe.

**État : ✅ livrée le 2026-11-10** (branche `iteration-9`). Écarts et précisions :

- **Constat de départ** : les logiciels de la section 8 n'étaient pas écrits dans le code mais dans `config.json` (`Software[]`) ; le besoin réel était de les gérer sans éditer de JSON et de les vérifier avant une exécution réelle.
- **`Build-Usb.ps1`** conserve le `software.json` déjà présent sur la clé (il a pu être enrichi depuis l'onglet Réglages) ; `-ReplaceSoftwareCatalog` le remplace par celui du dépôt. QO6 est donc moins pressante : un catalogue modifié sur une clé n'est plus écrasé par une nouvelle préparation, mais il faut toujours le recopier dans le dépôt pour le partager.
- **Écriture** : `[IO.File]::Replace` avec repli copie + déplacement pour les systèmes de fichiers qui ne le permettent pas (clés FAT32) ; le catalogue est revalidé avant d'être écrit, un catalogue qui serait refusé à la relecture n'est jamais écrit.
- **Test** : une adresse finale redirigée n'est affichée que par son serveur (les liens signés de GitHub font plusieurs centaines de caractères) ; le résultat du test est journalisé (`OK`/`ERREUR`, détail en `DEBUG`).
- **Fenêtre** : la page suit l'état « testé » par révision du formulaire (toute modification invalide le test) ; Enregistrer est grisé tant qu'une règle de saisie n'est pas respectée ; la section 8 garde les cases cochées quand le catalogue change.
- **Règles d'architecture ajoutées** : `AppConfig.ps1` n'écrit jamais ; seul `Application/SoftwareCatalog.ps1` appelle `Save-SoftwareCatalog`.
- **Vérifié** : 1240 tests Pester verts, PSScriptAnalyzer sans avertissement ; essai de la fenêtre en simulation sur une copie du catalogue, avec le vrai winget et de vraies requêtes d'en-têtes (lecture seule) : paquet trouvé (7-Zip), paquet inexistant refusé, lien direct valide (1,6 Mo, après redirection), lien vers une page web refusé, enregistrement visible en section 8. Rien n'a été téléchargé ni installé sur le poste de développement.

### Itération 10 — Source winget vérifiée et réparée (correctif)

**Constat** (recette de l'itération 9, poste de développement) : lancé par `Lancer.cmd` avec les identifiants d'un **autre compte administrateur**, l'outil utilise le winget de ce compte. Sa source était inutilisable : `winget show` répondait `0x8A15000F` (« données requises par la source manquantes ») ; le test du catalogue affichait « code de sortie -1978335217 », illisible. `winget source update` lancé à la main ne suffisait pas. Une exécution réelle aurait échoué de la même façon sur **toutes** les installations winget (sections 5 et 8, runtime .NET de Dell). L'entrée testée était correcte : le même test passait dans la session du technicien.

- `Invoke-Winget` (privée) : point de passage unique vers winget ; sur `0x8A15000F`, `winget source update` une fois puis nouvel essai ; sinon message lisible avec les commandes de réparation.
- `Test-WingetSource` : vérification que la source s'ouvre, sans télécharger d'installateur.
- `MachineSnapshot` : après « winget détecté », vérification de la source (`WingetSourceReady`) ; `ATTN` explicite au démarrage si elle reste inutilisable, au lieu de le découvrir pendant un test ou une installation.
- Tests (`WingetSource.Tests`) ; recette : outil lancé avec un autre compte administrateur.
- **Sortie** : un problème de source winget est signalé dès le démarrage, réparé automatiquement quand une mise à jour suffit, et sinon expliqué avec les commandes à lancer.

**État : ✅ livrée le 2026-11-10** (branche `iteration-10`). Précisions :

- **Sonde** : `winget search --query fastprepare-sonde-source --source winget` ; mesurée sur le poste de développement avec une source saine : « aucun paquet » (`0x8A150014`) en 0,8 s, sans téléchargement. Le relevé du poste complet reste d'environ 5 s.
- **Tests indépendants du catalogue du dépôt** : `New-TestContext` lit désormais `tests/Fixtures/software.test.json` ; les tests échouaient dès qu'un logiciel était ajouté à `software.json`. La validité du `software.json` du dépôt reste testée à part.
- **Non reproduit sur le poste de développement** : la réparation elle-même (le compte administrateur concerné n'est pas accessible depuis la session de développement) ; elle est couverte par des tests à winget simulé et par la recette « Itération 10 ».
- **Vérifié** : 1250 tests Pester verts, PSScriptAnalyzer sans avertissement ; relevé réel (`Source winget accessible`) et test réel des trois logiciels du catalogue (Adobe Acrobat Reader, Microsoft Teams, Visual Studio Code : paquets trouvés), en simulation, sans téléchargement ni installation.

### Itération 11 — Réparation complète de la source winget, sans intervention

**Constat** (recette de l'itération 10) : sur le compte administrateur concerné, la réparation automatique par `winget source update` puis `winget source reset --force` lancé à la main n'ont rien changé ; le diagnostic a montré que le paquet de données de la source (`Microsoft.Winget.Source`) était **absent du compte**. Son installation à la main (`Add-AppxPackage -Path …/source.msix`) a tout réparé. Objectif : que FastPrepare le fasse seul.

- `config.json` : bloc facultatif `Winget.SourcePackage { Url, ExpectedSigner }` (`ConfigVersion` inchangée).
- `Infrastructure/System/Winget.ps1` : `Install-WingetSourcePackage` ; `Invoke-Winget` enchaîne mise à jour, puis installation du paquet, puis nouvel essai ; paramètre `-SourceRepair` sur les fonctions winget.
- `Application/AppContext.ps1` : `Get-WingetSourceRepair -Context` ; appelants (relevé, test du catalogue, préchargement, étapes 06 et 08) passent `-SourceRepair`.
- Tests ; recette « Itération 11 ».
- **Sortie** : sur un compte où la source winget est absente ou abîmée, l'outil la répare seul (journalisé) au démarrage, sans aucune commande à taper.

**État : ✅ livrée le 2026-11-10** (branche `iteration-11`). Précisions :

- **Signature vérifiée sur le vrai fichier** : `source.msix` téléchargé dans un dossier temporaire du poste de développement, puis supprimé sans être installé : 20,5 Mo, signature `Valid`, signataire `CN=Microsoft Corporation, O=Microsoft Corporation, …` ; `Get-AuthenticodeSignature` vérifie donc bien un paquet `.msix`, et l'éditeur attendu est fixé à `CN=Microsoft Corporation` (plus strict que « Microsoft »).
- **Fichier jamais conservé** : retéléchargé à chaque réparation (le paquet de la source change chaque jour) et supprimé dans un `finally`, signature refusée comprise.
- **Non exécuté sur le poste de développement** : l'installation elle-même (la source de la session de développement est saine, et le mode « test seulement » demandé exclut d'installer) ; couverte par des tests à winget et `Add-AppxPackage` simulés, et par la recette « Itération 11 », qui reproduit le défaut.
- **Vérifié** : 1259 tests Pester verts, PSScriptAnalyzer sans avertissement.

### Itération 12 — Alignement sur le cahier des charges du 14 novembre 2026

**Constat** : le cahier des charges a évolué depuis le 9 novembre (profils entreprise, jonction au domaine, agent RMM, antivirus, lecteurs réseau, imprimantes IP, comptes multiples, interface par étapes en 16:9). Cette itération applique les changements qui ne demandent pas de nouvelle fonction ; les autres suivent (feuille de route ci-dessous).

- **Renommage hors outil** (DEC22) : étape `rename-computer`, `Infrastructure/System/ComputerName.ps1` (`Rename-LocalComputer`) et `Core/Public/HostName.ps1` retirés ; `Selection.HostName` supprimé. Section 1 « Rappel : renommage du poste » (`ComputerNameSection.ps1`, `ComputerName.xaml`) : nom actuel, pastille si `Test-DefaultComputerName`. Le plan compte 13 étapes ; `create-local-account` passe au rang 13.
- **Rappels manuels** (`ManualReminders`) : « Renommage du poste puis redémarrage (avant l'outil) » remplace la réinitialisation ; « Connexion du compte 365 » remplace l'activation d'Office. RMM et antivirus restent dans la liste jusqu'à leur itération.
- **Logiciels de base** (`software.json`) : Adobe Acrobat Reader, Google Chrome, Mozilla Firefox (français), 7-Zip, Claude (non coché par défaut ; paquet winget en portée utilisateur, installé pour le compte qui exécute l'outil). *Claude retiré du catalogue le 17 novembre 2026 (DEC30).*
- **Sortie** : l'outil ne touche plus au nom du poste ; il signale un poste non renommé.

**État : livrée le 2026-11-14** (branche `iteration-12`). Vérifiée hors Windows (PowerShell 7.4, Pester 5.6, PSScriptAnalyzer 1.23) : analyse statique sans constat, aucun test en échec qui ne le soit déjà sur `main` (les échecs communs sont les tests propres à Windows : registre, WPF, comptes locaux). **Reste à faire sur un poste Windows** : `tools\Invoke-Lint.ps1`, `tools\Invoke-Tests.ps1` sous PowerShell 5.1, recette « Itération 12 ».

### Itération 13 — Interface par étapes, format 16:9

**Constat** : la fenêtre à deux colonnes et deux onglets ne tient pas sur un écran 16:9 sans défilement et ne guide pas le technicien ; le bouton Lancer est accessible avant que tout ait été relu.

- **Parcours** (DEC23) : `Core/Public/Wizard.ps1` — `Get-WizardPage` (Poste, Nettoyage, Comptes et domaine, Installations, Système et réseau, Récapitulatif ; « Catalogue logiciels » hors parcours), `Get-WizardNeighbor`, `Get-WizardNextLabel`. Fonctions pures, testées.
- **Coquille** (`MainWindow.xaml`, 1280 × 720) : menu latéral (connexion, poste, une entrée par page, « Vérifier et lancer », bandeau de mode), zone de page (titre, contenu, pied Précédent / Suivant). L'onglet « Réglages » devient la page « Catalogue logiciels ».
- **Pages** : construites par `MainWindow.ps1` (`Initialize-WizardPage`, `Show-WizardPage`) ; chaque section déclare sa page (`Register-UiSection -Page`, `-Column Left|Right`). Le contrat des sections est inchangé.
- **Récapitulatif** : seule page qui porte le journal et le bouton **Lancer**. Elle liste les points à corriger (tous les motifs `Validate`, plus seulement le premier) et les actions du plan (`New-ExecutionPlan`, le même que celui exécuté). Le menu latéral marque d'un ⚠ les pages qui portent un motif bloquant.
- **Titres des sections** : plus de numéro à l'écran (les numéros restent l'identifiant interne des sections et la référence au cahier).
- **Tests** : `tests/FastPrepare.Core/Wizard.Tests.ps1` ; `tests/FastPrepare.UI/UiStatic.Tests.ps1` (sans WPF : XAML bien formé, ressources du thème, contrôles nommés utilisés par le code, page de chaque section, un seul bouton Lancer).

**État : livrée le 2026-11-14** (branche `iteration-13`). Analyse statique et tests verts hors Windows ; **la fenêtre WPF n'a pas pu être affichée dans l'environnement de développement** : recette « Itération 13 » à dérouler sur un poste Windows avant fusion.

### Itération 15 — Plusieurs sessions locales

- **Sélection** : `Selection.NewLocalAccounts.Items` (objets `New-LocalAccountRequest`) remplace `Selection.NewLocalAccount`. Nouveaux champs : `Description` (48 caractères, limite de Windows), `CannotChangePassword`, `Disabled`.
- **Règles** (`Core`) : `Get-LocalAccountOptionError` — « à changer à la première ouverture » est incompatible avec « n'expire jamais » et avec « ne peut pas être changé » ; `Get-NewLocalAccountProblem` vérifie chaque session et refuse un nom demandé deux fois ; `Clear-SelectionSecret` libère chaque mot de passe.
- **Étape** `create-local-account` : une action par session, dans l'ordre de saisie ; l'échec d'une session n'empêche pas les suivantes.
- **Système** : `New-LocalAccount -Description -CannotChangePassword -Disabled` (`New-LocalUser -Description -UserMayNotChangePassword -Disabled`).
- **Interface** : formulaire (nom, nom complet, description, groupe Utilisateurs / Administrateurs, mot de passe et confirmation, quatre options) et liste « Sessions qui seront créées » avec Modifier / Retirer. Lancer est grisé tant qu'une session est saisie sans avoir été ajoutée. La section garde une copie `SecureString` par session, libérée au retrait et à la fermeture (DEC15 inchangée).

**État : livrée le 2026-11-14** (branche `iteration-15`), mêmes vérifications et mêmes réserves que l'itération 13. L'ordre de la feuille de route a été modifié : les profils entreprise (prévus en 14) sont faits **après** les itérations 15 à 18, parce qu'un profil pré-remplit aussi les sessions, le RMM, l'antivirus, les lecteurs, les imprimantes et le domaine — son format dépend d'eux.

### Itération 16 — Agent RMM et antivirus par lien

- **Règles** (`Core/Public/LinkInstaller.ps1`) : `Resolve-LinkInstaller -Kind Rmm|Antivirus -Url` reconnaît l'installateur à son lien et donne la commande silencieuse — RMM : `.msi` (NinjaOne) `msiexec /i … /qn /norestart`, `.exe` (Datto RMM, y compris son lien sans nom de fichier) lancé tel quel ; antivirus : Bitdefender `setupdownloader_[…].exe /bdparams /silent` (nom d'origine conservé, il porte l'identifiant de la société) ou `.msi /qn`, ESET `PROTECT_Installer_*.exe --silent --accepteula`, installateur en ligne ESET `--silent --acceptterms`. Un exécutable d'antivirus non reconnu est refusé : aucune commande silencieuse sûre.
- **Sélection** : `Selection.Agents.RmmUrl`, `.AntivirusUrl` (vide = rien). Le lien change d'un client à l'autre : il n'est pas dans `config.json` (il sera pré-rempli par le profil entreprise).
- **Étapes** `install-rmm-agent` (rang 14) et `install-antivirus` (rang 15), après les sessions locales ; code commun dans `Application/LinkInstaller.ps1`. Téléchargement HTTPS (`Save-RemoteInstaller`, nouveau : nom neutre pendant le transfert, puis nom d'origine), **signature Authenticode valide exigée** quel que soit l'éditeur (DEC24), lancement par `Invoke-ExternalProcess`.
- **Interface** : section « Agent RMM et antivirus » dans l'étape Installations ; la commande reconnue s'affiche sous le champ au fil de la saisie.
- **Rappels manuels** : RMM et antivirus retirés de `ManualReminders`.

**État : livrée le 2026-11-14** (branche `iteration-16`), mêmes vérifications et réserves. Les options silencieuses sont celles documentées par les éditeurs ; **à confirmer en recette avec un vrai lien de chaque console** (NinjaOne, Datto RMM, Bitdefender GravityZone, ESET PROTECT).

### Itération 17 — Lecteurs réseau et imprimantes IP

- **Lecteurs réseau** (DEC25) : `Core/Public/NetworkDrive.ps1` (règles : lettre D à Z libre, chemin `\\serveur\partage`, libellé de 32 caractères), `Infrastructure/System/NetworkDrives.ps1` — `Get-InteractiveUser` (propriétaire de l'Explorateur de la session où tourne l'outil), `Set-PersistentNetworkDrive` (valeurs `RemotePath`, `ProviderName`, `ProviderType`, `ConnectionType`, `DeferFlags`, `UserName` sous `HKU\<SID>\Network\<lettre>`, libellé dans `MountPoints2`). Étape `map-network-drives` (rang 16), une action par lecteur. Un lecteur déjà connecté au même chemin est laissé ; à un autre chemin, il n'est pas modifié (échec de l'action).
- **Imprimantes IP** : `Core/Public/IpPrinter.ps1` (règles, `Get-InfPrinterModel` : lecture des modèles d'un `.inf`), `Infrastructure/System/Printers.ps1` — `Get-PrinterDriverInf`, `Read-InfContent`, `Install-IpPrinter` (`pnputil /add-driver … /install`, `Add-PrinterDriver`, `Add-PrinterPort`, `Add-Printer` ; pilote et port réutilisés s'ils existent, imprimante existante jamais modifiée). Étape `add-ip-printers` (rang 17). Dossier des pilotes : `config.json`, `Printers.DriverFolder` (facultatif, `C:\Drivers` par défaut).
- **Interface** (étape « Système et réseau ») : sections « Lecteurs réseau » et « Imprimantes IP », formulaire puis liste avec « Retirer » (`New-RemovableRow`). Le modèle est proposé d'après le `.inf` choisi et reste modifiable à la main.

**État : livrée le 2026-11-14** (branche `iteration-17`), mêmes vérifications et réserves. Les tests du registre (`NetworkDrives.Tests.ps1`, ruche de test Pester) ne s'exécutent que sous Windows.

### Itération 18 — Jonction au domaine Active Directory

- **Règles** (`Core/Public/DomainJoin.ps1`) : `Get-DomainJoinError` (nom DNS complet du domaine, compte `utilisateur`, `DOMAINE\utilisateur` ou `utilisateur@domaine`, mot de passe présent), `Split-DomainAccount`, `Test-SameDomain`. Pas de champ d'unité d'organisation : le poste arrive dans le conteneur par défaut.
- **Sélection** : `Selection.DomainJoin` (`Domain`, `Account`, `Password` en `SecureString`) ; domaine vide = pas de jonction. `Clear-SelectionSecret` libère aussi ce mot de passe.
- **Système** (`Infrastructure/System/Domain.ps1`) : `Get-ComputerDomainState`, `Find-DomainController` (enregistrements SRV), `Test-DomainCredential` (ouverture de session LDAP signée, rien n'est modifié), `Join-ComputerToDomain` (`Add-Computer`, **sans redémarrage**).
- **Étape** `join-domain` : **rang 18, toujours la dernière** (DEC26). Poste déjà membre du même domaine : rien à faire ; d'un autre domaine : échec, poste non modifié. L'action signale un redémarrage à faire au rapport final.
- **Test** : bouton « Tester » (`Application/DomainJoin.ps1`, `Test-DomainJoinSetting` en arrière-plan) — domaine trouvé par le DNS du poste, compte accepté. Le droit de joindre un poste n'est vérifiable qu'à la jonction.
- **Règle d'architecture ajustée** : `System.Net.NetworkCredential` construit avec une `SecureString` est permis (c'est le seul moyen de vérifier un compte sans chaîne en clair) ; `GetNetworkCredential` et la lecture de `.Password` restent interdits.

**État : livrée le 2026-11-14** (branche `iteration-18`), mêmes vérifications et réserves. **Aucun domaine de test n'était disponible** : `Test-DomainCredential` et `Join-ComputerToDomain` n'ont été exercés que par des simulacres ; recette « Itération 18 » indispensable sur un poste et un domaine de test.

### Itération 14 — Profils entreprise (faite après les itérations 15 à 18)

- **Format** (`Core/Public/CompanyProfile.ps1`) : un fichier `profils\<nom>.json` par client — `ProfileVersion`, `Name`, programmes Microsoft à retirer, Office (édition, variante sans Teams, applications incluses), logiciels du catalogue cochés, Windows Update, alimentation, sessions locales (**sans mot de passe**), liens RMM et antivirus, lecteurs réseau, imprimantes IP, domaine et compte de jonction (**sans mot de passe**). Ce qui dépend du poste n'y est pas : logiciels à désinstaller, sessions à supprimer, utilitaire constructeur, cartes réseau.
- **Aucun mot de passe dans un profil** (DEC27) : `ConvertTo-CompanyProfile` ne recopie que des champs connus, dont aucun n'en porte ; elle est appliquée à l'écriture **et** à la lecture (un mot de passe ajouté à la main dans un fichier n'est jamais relu). Tests dédiés.
- **Fichiers** (`Infrastructure/Config/CompanyProfiles.ps1`) : `Get-CompanyProfileFile`, `Read-CompanyProfile`, `Save-CompanyProfile` (fichier temporaire puis remplacement, UTF-8 sans BOM). `config.json` reste écrit à la main (DEC17 inchangée) ; `Context.Paths.Profiles` = `profils\` à la racine de la clé ; `tools\Build-Usb.ps1` crée le dossier et ne le vide jamais.
- **Application** (`CompanyProfiles.ps1`) : `Get-CompanyProfileList` (un fichier illisible est signalé et ignoré), `Import-CompanyProfile`, `Export-CompanyProfile` (refus d'un profil incohérent ; même nom = remplacement ; deux noms qui donneraient le même fichier = refus).
- **Interface** : sélecteur « Profil entreprise » du menu latéral (liste modifiable), **Enregistrer** (l'état de la fenêtre devient le profil du nom saisi, confirmation avant remplacement) et **Nouveau** (étapes remises dans leur état de départ). *Décembre 2026 : remplacés par la page « Profils entreprise » ; le menu latéral ne fait plus que choisir.* Contrat des sections étendu : `ExportProfile` et `ImportProfile` (facultatifs). Les sessions d'un profil arrivent marquées « mot de passe à saisir » et Lancer reste grisé tant qu'il manque.

**État : livrée le 2026-11-14** (branche `iteration-14`), mêmes vérifications et réserves que l'itération 13.

### Itération 19 — Analyse de disque (page hors parcours)

**Besoin** : voir ce qui occupe le disque d'un poste sans installer d'outil tiers. La page reprend le fonctionnement des analyseurs de disque classiques (arborescence triée par taille, liste des types de fichiers, carte des tailles en tuiles, les trois vues liées), réécrit avec les composants natifs et aux couleurs de l'outil. Aucun code ni binaire tiers n'est embarqué.

- **Parcours** (`Core/Public/Wizard.ps1`) : nouveau genre de page `Tool` (outil en lecture seule, hors parcours, sa section occupe toute la page) et page `disque` ; `Test-WizardPageOnPath` distingue les pages du parcours Précédent / Suivant des pages à part (`Settings`, `Tool`).
- **Règles** (`Core/Public/DiskUsage.ps1`) : `Format-ByteSize`, `Format-DiskUsagePercent`, `Get-DiskUsageExtensionLabel`, `Get-DiskUsageColorIndex` (une couleur pour chacun des 14 types les plus volumineux, une couleur commune ensuite), `Get-TreemapLayout` (découpage « squarified » d'un rectangle en tuiles proportionnelles).
- **Système** (`Infrastructure/System/DiskUsage.ps1`) : `Get-FixedDrive`, `Read-DiskUsage` (parcours itératif, **lecture seule**, jonctions et liens non suivis, dossier illisible compté et ignoré, arrêt possible en cours de route) et `Show-PathInExplorer`. Un fichier d'au moins 1 Mo a son propre nœud ; les plus petits sont regroupés par extension dans leur dossier, ce qui borne la mémoire. Les tailles sont les tailles logiques des fichiers.
- **Application** (`DiskUsage.ps1`) : `Get-DiskUsage` et `Start-DiskUsageScan` (arrière-plan, avancement partagé), `Get-DiskUsageChild` (enfants d'un dossier triés à la demande), `New-DiskUsageTreemap`, `Find-DiskUsageTreemapRect`, `Open-DiskUsageLocation`.
- **Interface** (`Sections/DiskUsageSection.ps1`, `Xaml/Sections/DiskUsage.xaml`) : choix d'un disque ou d'un dossier saisi, Analyser / Arrêter, arborescence dépliable (200 éléments au plus par dossier), types de fichiers, carte dessinée en une image ; un clic sur la carte retrouve la tuile dans l'arborescence, la sélection d'un type entoure ses tuiles, « Ouvrir dans l'Explorateur ». La page ne contribue pas à la sélection et ne bloque jamais Lancer.

**État : livrée le 2026-11-16.** Lint et tests verts ; vérifiée à l'écran dans la machine virtuelle de test (disque de 48 Go, 195 000 fichiers : analyse en 12 à 20 s, les trois vues liées, arrêt, dossier saisi, ouverture dans l'Explorateur). L'Explorateur, non élevé, refuse les dossiers protégés de Windows : c'est son comportement normal.

### Recette en mode réel du 16 novembre 2026

Première exécution réelle complète, sur un poste de test Windows 11 et un domaine Active Directory de test, à partir d'un instantané restauré ensuite. 21 actions, **20 réussies, 1 en échec** ; aucun redémarrage automatique ; aucun mot de passe dans le journal.

| Fonction | Résultat constaté sur le poste |
|---|---|
| Nouvel Outlook, OneNote, Teams, OneDrive | « déjà absent » sur ce poste, sans erreur |
| Logiciels du catalogue (winget) | Adobe Acrobat Reader, Google Chrome, Mozilla Firefox, 7-Zip installés |
| IPv6 | désactivé sur les deux cartes |
| Alimentation | écran 5 min, veille 15 min, sur secteur et sur batterie |
| Sessions locales | deux sessions créées : groupes, nom complet, description, compte désactivé conformes |
| Lecteur réseau | valeurs écrites dans la ruche de l'utilisateur de la session ouverte ; aucune tâche planifiée laissée |
| Imprimante IP | pilote, port `IP_<adresse>` et imprimante créés |
| Jonction au domaine | bouton Tester : domaine trouvé, compte accepté ; jonction en dernière action ; après le redémarrage manuel, poste membre du domaine, canal sécurisé établi, objet ordinateur dans le conteneur par défaut |

- **Défaut corrigé** — suppression d'Office sur un poste sans Office : l'outil de déploiement d'Office échoue (code de sortie -1) au lieu de répondre « rien à retirer ». `Get-InstalledOfficeKind` (`Infrastructure/System/Odt.ps1`) détecte Office Click-to-Run et Office MSI ; l'étape `remove-microsoft-apps` n'appelle l'outil de déploiement que si ce qui est demandé est installé, sinon elle note « déjà absent ». Revérifié en mode réel sur le poste restauré.
- **Non couvert par cette recette** : Windows Update, installation et suppression d'un Office présent, utilitaires constructeur (pas de matériel de marque), agent RMM et antivirus (pas de lien de console), désinstallation de logiciels et suppression de sessions (rien à retirer sur ce poste), affichage du lecteur réseau à l'ouverture de session suivante, compte sans droit de jonction.

### Recette en mode réel du 17 novembre 2026

Fonctions non couvertes le 16 novembre, sur le même poste de test, à partir d'un instantané restauré ensuite. Deux exécutions : la première installe ce que la seconde retire. RMM et antivirus restent hors recette (pas de lien de console). Aucun redémarrage automatique.

| Exécution | Fonction | Résultat constaté sur le poste |
|---|---|---|
| A (18 actions, 17 réussies) | Retrait d'Office sur un poste sans Office | « déjà absent », sans appel à l'outil de déploiement (correctif du 16 novembre confirmé) |
| A | Utilitaire HP (winget) | installé dans `C:\SWSetup\HPImageAssistant\` |
| A | Office 365 Apps for Business (ODT) | installé, `O365BusinessRetail`, Word présent |
| A | 7-Zip, IPv6, alimentation | installé ; IPv6 désactivé sur les deux cartes ; écran 300 s, veille 900 s sur secteur et batterie |
| A | Mise à jour par l'utilitaire HP | **échec attendu**, code 16386 : le poste n'est pas un matériel HP |
| A | Windows Update | une mise à jour trouvée, téléchargée et installée, sans redémarrage |
| A | Session locale | créée, membre du groupe Utilisateurs, mot de passe qui n'expire jamais |
| B (13 actions, 12 réussies) | Suppression d'une session **avec son profil** | compte, dossier `C:\Users\<nom>` et entrée `ProfileList` supprimés |
| B | Retrait d'un Office présent | ODT code 0 en 230 s ; plus de produit Click-to-Run ni de Word |
| B | Programmes Microsoft, OneDrive (réinstallé par Office) | retirés |
| B | Désinstallation d'un logiciel (7-Zip, MSI) | `msiexec /x … /qn /norestart`, code 0 ; dossier et entrée de désinstallation absents |
| B | Utilitaire HP déjà présent, puis mise à jour | winget code 0 ; mise à jour en échec, **désormais expliquée** au journal (DEC29) |
| après B | Coupure d'internet de 20 s puis de 90 s | 20 s : une ligne `INFO`, aucune erreur ; 90 s : une seule `ERREUR` à 64 s, puis « rétablie après 91 s » (DEC28) |

- **Défauts corrigés** : coupures courtes d'internet écrites en `ERREUR` au démarrage ou à la reprise d'une mise en veille (DEC28) ; code de sortie de l'utilitaire constructeur donné sans explication (DEC29) ; libellé de la case Alimentation coupé dans une fenêtre étroite (il revient à la ligne).
- **Conclusion** : avec la recette du 16 novembre, toutes les étapes ont tourné en mode réel sauf l'agent RMM et l'antivirus. **Le mode par défaut passe en réel** (DEC6).
- **Reste à confirmer sur du matériel et des consoles réels** : codes de sortie des utilitaires sur des postes Dell, HP, Lenovo et Fujitsu (QO4) ; options silencieuses des agents RMM et des antivirus ; affichage du lecteur réseau à l'ouverture de session suivante. **Le laboratoire de test n'a ni poste de marque, ni console RMM, ni antivirus** (constat du 17 novembre 2026) : ces points se confirment lors des premières préparations réelles, journal à l'appui.
- **Lenovo** : Thin Installer cherche les mises à jour dans un **dépôt créé par Update Retriever** (fichier d'accompagnement de Lenovo) ; sans dépôt, la mise à jour n'aurait rien trouvé (QO7). Remplacé le même jour par Commercial Vantage, paquet Enterprise (DEC31) : lien officiel vérifié (HTTP 200, ≈ 657 Mo).

### Vérification des itérations 13 à 18

- `Start-MainWindow` est scindée : `New-MainWindow` construit la fenêtre sans l'afficher. `tests/FastPrepare.UI/UiBuild.Tests.ps1` (Windows uniquement) construit ainsi toute l'interface, affiche chaque page et fait faire l'aller-retour à un profil.
- `tools\Invoke-Tests.ps1` sort avec un code non nul si un test échoue ; `.github/workflows/ci.yml` lance l'analyse statique et les tests sous Windows PowerShell 5.1 à chaque envoi.
- État au 2026-11-15 : **analyse statique et tests verts sous Windows PowerShell 5.1** (GitHub Actions, `windows-latest`, `tools\Invoke-TestsCi.ps1` : un processus par fichier de tests, délai maximal). Cela couvre la construction complète de la fenêtre (`UiBuild.Tests.ps1`) et l'écriture du registre en ruche de test. Trois défauts révélés par cette première exécution sous Windows ont été corrigés : un test (`RealSteps`) lançait une vraie recherche Windows Update faute de simulacre ; un simulacre `Test-Path` sans cas par défaut ; `@(...)` sur une `List[object]`, qui lève « Argument types do not match » sous 5.1 (section des sessions locales). **Reste à faire à la main** : l'affichage réel de la fenêtre et les recettes en mode réel (`docs/recette.md`).

**Feuille de route décidée le 2026-11-14** (cahier des charges et maquette du jour) :

| Itération | Contenu |
|---|---|
| 13 (livrée) | Interface 16:9 (1280 × 720 points) : barre latérale à 6 étapes (Poste, Nettoyage, Comptes et domaine, Installations, Système et réseau, Récapitulatif), pied Précédent / Suivant, Récapitulatif seul point de lancement ; sections actuelles réparties dans les étapes |
| 14 (livrée, après 18) | Profils entreprise (`profils\*.json`) : choix dans l'en-tête, pré-remplissage, Enregistrer / Nouveau |
| 15 (livrée) | Comptes locaux multiples : description, « ne peut pas être changé », « compte désactivé » |
| 16 (livrée) | Agent RMM (NinjaOne `.msi`, Datto RMM `.exe`) et antivirus (Bitdefender, ESET) par lien |
| 17 (livrée) | Lecteurs réseau (session ouverte, persistants) et imprimantes IP (pilote `.inf` de `C:\Drivers`) |
| 18 (livrée) | Jonction au domaine AD (dernière étape) |

| Itération | Sections du cahier | Écarts / dettes levés | Modules principaux |
|---|---|---|---|
| 0 | toutes (affichage) | D1, D3, D4, D6, D8, D10–D15 | squelette des quatre modules, UI |
| 1 | 2, 4, 5, 9, 10 (détections) | D5, D7, E4 | Core, Infrastructure (lecture), MachineSnapshot |
| 2 | ordre d'exécution, 14 | D2 | Application (plan, moteur) |
| 3 | 1, 8, 9, 10 | E2, E8, E9 | Process, Download, Winget |
| 4 | 2, 3, 4 | — | désinstallations |
| 5 | 5, 7 (utilitaire) | D9, E3, E5, E6 | Prefetch, utilitaires |
| 6 | 6 | — | Office |
| 7 | 7 (WU), 14 | E1, E7, E10 | WindowsUpdate, livraison |
| 8 | 11 (hors cahier) | F1 | LocalAccountCreation, CreateLocalAccount.step, NewLocalAccountSection |
| 9 | 8 + onglet Réglages (hors cahier) | F2 | SoftwareCatalog (Core, Infrastructure, Application), onglet Réglages |
| 10 | 5, 8 (winget) | — (correctif, DEC20) | Winget (Infrastructure), MachineSnapshot |
| 11 | 5, 8 (winget) | — (correctif, DEC21) | Winget (Infrastructure), AppContext |
| 12 | 1, 8, rappels | — (alignement, DEC22) | ComputerName (Core), ComputerNameSection (UI), software.json |
| 13 | toutes (affichage) | — (ergonomie, DEC23) | Wizard (Core), MainWindow, SectionRegistry (UI) |
| 15 | 11 | — | LocalAccountCreation (Core), CreateLocalAccount.step, NewLocalAccountSection |
| 16 | 12 (hors cahier d'origine) | — (DEC24) | LinkInstaller (Core, Application), Download, AgentsSection |
| 14 | toutes les sections pré-remplissables | — (DEC27) | CompanyProfile (Core), CompanyProfiles (Infrastructure, Application), MainWindow, sections |
| 18 | 15 (hors cahier d'origine) | — (DEC26) | DomainJoin (Core, Application), Domain (Infrastructure), JoinDomain.step, DomainJoinSection |
| 17 | 13, 14 (hors cahier d'origine) | — (DEC25) | NetworkDrive, IpPrinter (Core), NetworkDrives, Printers (Infrastructure), deux étapes, deux sections |

### Audit externe du 18 novembre 2026 — lot 1

Audit statique du commit `5c87c52` (41 constats). Constats vérifiés dans le code, corrigés par lots.
Lot 1 (protection des données, vérifications fiables) :

| Constat | Correction |
|---|---|
| BUG-003 | Dossier OneDrive supprimé seulement si OneDrive a disparu (`Get-OneDriveClientState` : client installé ou processus actif). Sinon : action en échec, dossier conservé, les autres actions continuent. |
| BUG-001 | Relevé et test du catalogue en lecture seule : `Invoke-Winget -NoRepair`, ni `winget source update` ni paquet de source installé. La réparation reste faite à l'installation réelle (DEC20, DEC21). |
| BUG-022 | `Invoke-VmCheck.ps1` sort avec le code 1 si une phase échoue, si une action sort de la simulation ou si le journal contient une ligne `ERREUR` ; bilan « RÉUSSI / ÉCHEC » en fin de compte rendu. |
| BUG-010 | Lancement en échec avant la prise en charge du travail : formulaire déverrouillé. |
| DEC31 | Phrase corrigée : un délai dépassé n'arrête pas le processus (BUG-002, lot 2). |

Lot 2 (bilans fidèles, décisions du propriétaire du projet) :

| Constat | Correction |
|---|---|
| BUG-002 | DEC33 : processus arrêté avec ses enfants au délai, sauf la mise à jour constructeur, attendue jusqu'à sa fin ; lecture de la sortie bornée. |
| BUG-013 | Windows Update : « réussi avec erreurs » (code 3) n'est plus compté comme installé ; l'action est en échec. Le moteur garde `RebootRequired` d'une action en échec (`New-StepFailure`). |
| BUG-023 | Office MSI encore inscrit après ODT : action en échec (redémarrage gardé au bilan), plus jamais « suppression vérifiée ». Plus d'action « MSI confié à l'installation » réussie d'avance : l'installation l'annonce dans son libellé et échoue si le MSI reste inscrit. |
| BUG-015 | DEC34 : fermeture forcée gardée, annoncée au récapitulatif et au journal. |
| BUG-024 | DEC35 : la mise à jour Lenovo est « lancée » (`Launched`), jamais « réussie » ; rappelée au rapport final. |

Lot 3 (sécurité, décisions du propriétaire du projet) :

| Constat | Correction |
|---|---|
| SEC-003 | Liens et noms de fichier des agents masqués au récapitulatif, au journal et dans les erreurs (DEC37). |
| SEC-004 | Éditeurs attendus par type d'agent ; éditeur hors liste lancé avec un avertissement (DEC37). |
| SEC-002 | Outil constructeur cherché d'abord dans ses dossiers d'installation, signature de l'éditeur attendu vérifiée avant chaque mise à jour (DEC38). |
| SEC-001 | Plus de repli `cmd.exe /c` ; entrées HKCU désinstallées fenêtre affichée (DEC36). |

### Préparations réelles de décembre 2026 — lot A-1

Deux préparations réelles sur postes Lenovo (journaux hors dépôt) : faux échecs à l'étape 5
(logiciels déjà retirés par Office, Teams, OneDrive ou un autre désinstalleur), entrée orpheline,
msiexec 1605 suivi d'une attente inutile, assistants mêlés aux désinstallations silencieuses.
Correction : DEC39.

### Préparations réelles de décembre 2026 — lots A-2 à G

Suite des mêmes journaux (hors dépôt, rien de nominatif repris), puis retours d'interface du
propriétaire du projet. Une branche par lot, chaînées dans l'ordre ci-dessous.

| Lot | Correction ou ajout |
|---|---|
| A-2 OneDrive | Le désinstalleur de l'installation trouvée (Program Files `/allusers`, profil, System32 en dernier recours), existence vérifiée juste avant chaque lancement, essai suivant après un échec, arrêt dès que le client a disparu. |
| A-3 Office MSI | `Get-OfficeMsiProduct` : versions 14 à 16 seulement, sans `SystemComponent=1` ni composant Click-to-Run (faux « Office MSI encore inscrit » après une installation Click-to-Run) ; l'entrée est citée ; XML d'Office écrit une seule fois (DEBUG). |
| A-4 | `defaultuser0` sort des dossiers réservés (supprimable avec son profil) ; inventaire aligné « Libellé : valeur » ; lien qui mène à une page web refusé avant le contrôle de signature (en-tête `MZ` ou OLE attendu). |
| A-5 winget | Codes de retour traduits d'après la documentation officielle de winget ; fin de la sortie au journal en cas d'échec, code de l'installateur cité ; un seul nouvel essai après 60 s pour une cause passagère documentée (téléchargement, réseau, installateur 1618). |
| A-6 Windows Update | Code et « redémarrage nécessaire » de chaque mise à jour ; les codes documentés « redémarrage requis d'abord » (`0x80240016`, `0x80242014`, `0x80070BC9`) passent en « à reprendre après le redémarrage final », sans échec. |
| G-2 + B3 | Fenêtre agrandie si la zone de travail est ≤ 1366×768, plus de défilement dans les tuiles ; mémo « fait à la main » dans le menu latéral. |
| G-1 | Icônes natives (Segoe Fluent Icons, repli Segoe MDL2 Assets) devant les titres et dans le menu ; table unique `Core/Public/UiIcons.ps1`. Aucune image dans le dépôt. |
| B1-B2 | État BitLocker en lecture seule (« Inconnu » en cas d'erreur, jamais un faux « Non chiffré ») ; convention de nom `ComputerName.Pattern` dans `config.json`, badge vert ou orange. |
| C1 | Liste des logiciels identique à « Programmes et fonctionnalités » (4 emplacements Uninstall, entrées sans `UninstallString` écartées sauf `WindowsInstaller=1`, noms localisés résolus) ; contrôle en lecture seule `tools\Compare-ProgramList.ps1`. |
| C2 | Applications au démarrage, voir et désactiver (DEC40), étape `disable-startup-apps` au rang 18. |
| D1-D3 | Sessions présentes (groupe, activée, profil) ; motif d'erreur sous chaque champ ; bouton d'ajout pleine largeur. |
| E1 | Page « Vérifications » avant le récapitulatif : tests en lecture seule (internet, disque, winget, liens, domaine, lecteurs, imprimantes), en tâche de fond ; un résultat devient « non testé » si la saisie change ; un échec avertit sans bloquer Lancer. Test d'architecture : aucune écriture dans `Preflight.ps1`. |
| F1 | Bandeau pendant toute l'exécution (« vous pouvez laisser le poste » après les assistants), puis rappel Lenovo après le rapport final jusqu'à la fermeture de l'outil. |
| Menu latéral (6/12) | Entrées et espacements resserrés : les dix entrées tiennent en 1280 × 720 sans défiler (test de mesure avec le mémo de `config.json`). |
| Ergonomie (5/12) | Une action = un bouton, toujours en bas à droite : « Vérifier et lancer » retiré du menu latéral, « Tout tester » et « Lancer » dans le pied (Register-UiPageAction), bouton d'avancement « Récapitulatif → ». Profils entreprise : le menu latéral ne fait que choisir (« Aucun profil » = réglages par défaut) ; création et mise à jour sur la page « Profils entreprise », hors parcours (complète DEC27). |

### Interface en ligne de commande (DEC41) — étape 1 : help et inspect

- `FastPrepare.Cli.ps1` : lecture de la ligne de commande (sans `[CmdletBinding()]`, un argument
  inconnu donne une erreur JSON, code 2), écriture de la réponse (octets UTF-8 si le flux est
  redirigé), code de sortie ; enveloppe minimale si les modules sont introuvables (code 5).
- `help` : contrat complet (actions disponibles ou annoncées, paramètres, codes de sortie, demande
  v1, matrice des capacités par étape). Sans droits, sans configuration, sans relevé.
- `inspect` : `Get-MachineSnapshot` (lecture seule, sans export d'inventaire ni réparation winget),
  projeté champ par champ ; chaque partie du relevé est `available`, `partial` ou `unknown` avec un
  motif public (le relevé note désormais l'état de chaque partie : `Snapshot.Parts`). Ni MAC, ni
  chemin de profil, ni URL du catalogue.
- Capacités : toutes les étapes `unsupported` tant que `plan` n'est pas câblé (rien n'est annoncé
  sans être câblé).
- Tests : contrat (Core), répartition et projection avec relevé simulé (Application), vrai processus
  `powershell.exe -NonInteractive` pour `help` et les erreurs, y compris depuis un chemin avec
  espaces et accents. `inspect` dans un vrai processus : vérifié dans la VM.

### Interface en ligne de commande (DEC41) — étape 2 : plan

- Demande v1 (`Core/Public/CliRequest.ps1`) : objet JSON, champs `schemaVersion` (entier 1) et
  `installSoftware` (identifiants du catalogue), casse exacte ; champ inconnu, type faux, identifiant
  inconnu ou demandé deux fois, champ écrit deux fois (`Get-JsonDuplicateKey`, car `ConvertFrom-Json`
  de 5.1 garde la dernière valeur sans rien dire) : demande refusée, code 2, tous les motifs ensemble.
  Fichier lu en UTF-8 strict, 64 Kio au plus. Sélection construite à partir de `New-Selection` vide.
- `plan` : contexte dans le mode demandé (`-Simulation`, `-Real`, sinon la règle de la fenêtre),
  relevé en lecture seule, `New-ExecutionPlan` (même moteur que la fenêtre), vérifications de la page
  Vérifications en délai borné (source winget reprise du relevé, pas sondée deux fois).
  **Blocages** (décision du 06/12) : action que la CLI ne sait pas encore exécuter, action
  indisponible en mode réel, vérification en échec ; une vérification à surveiller avertit.
  Document : demande normalisée, poste, mode, actions (étape, cible publique, prérequis,
  intervention, statut CLI), vérifications, blocages, `canApply`, `planId`, validité **4 heures**
  (décision du 06/12), empreinte SHA-256 sur une représentation déterministe (contrat, mode, poste,
  demande, `config.json`, entrées du catalogue demandées, actions ; ni dates, ni planId, ni journal,
  ni résultats réseau). `-OutFile` : JSON UTF-8 sans BOM.
- Inventaire : sans export au relevé (cas de la CLI), le moteur ajoute l'action « Inventaire N/S +
  MAC : export dans le dossier des journaux » (DEC10), désormais libellée ainsi plutôt que « échec au
  démarrage ».
- Capacités : `export-inventory` et `install-software` passent à `plannable` ; tant que `apply`
  n'est pas câblé, tout plan est `canApply: false` avec le motif.
- Tests : demande (validations et normalisation), plan avec relevé simulé et points de mutation
  piégés (aucune installation, réparation winget ni exécution), empreinte stable et sensible,
  parité fenêtre et CLI (mêmes logiciels cochés et même demande = mêmes actions, même ordre), vrai
  processus sur une copie de l'outil (JSON invalide, fichier absent).

### Interface en ligne de commande (DEC41) — étape 3 : apply et status

Décisions de Yanis (06/12) : confirmation en tapant `oui` dans la console ; verrou commun pris par
la fenêtre pendant l'exécution réelle seulement ; clé en lecture seule = `apply` réel refusé
(l'état reste toujours sur la clé) ; `apply -Simulation` suit la règle de la fenêtre (ni
confirmation, ni droits, ni verrou).

- Plan soumis = entrée non fiable (`Core/Public/CliRun.ps1`, `ConvertFrom-CliPlanText`) : seuls
  l'identifiant, l'expiration, le mode, le poste, la demande et l'empreinte sont repris ; ses actions
  ne sont jamais exécutées. Fichier illisible ou mal formé : code 2 (`invalidPlan`).
- Refus avant toute modification, code 3 (`Get-CliApplyRefusal` et `Invoke-CliApply`), dans cet
  ordre : mode différent (`modeMismatch`), plan expiré (`planExpired`), demande refusée par le
  catalogue actuel (`planRejected`) ; en mode réel : droits (`notAdministrator`), dossier des
  journaux de la clé non inscriptible (`stateUnavailable`), verrou pris (`busy`). Puis relevé frais
  et plan reconstruit par le moteur : autre poste (`targetMismatch`), empreinte différente
  (`planStale`), blocage (`blocked`) ; en mode réel enfin : pas de console interactive
  (`confirmationUnavailable`) ou réponse autre que `oui` (`confirmationRefused`).
- Verrou commun (`Infrastructure/Runtime/CliRuntime.ps1`) : mutex nommé `Global\FastPrepare.Preparation`,
  rien d'écrit sur le poste, rendu par le fil qui l'a pris. La fenêtre le prend après la confirmation
  de Lancer (mode réel) et le rend à la fin ou à l'abandon (`Complete-Launch`) ; si un `apply`
  tourne, Lancer est refusé avec un message. Un verrou abandonné (arrêt brutal) est repris et signalé.
- État durable : `logs\cli\<runId>.json` sur la clé (dossier des journaux), écrit avant l'exécution,
  au début et à la fin de chaque action (`-OnActionEvent` du moteur, appel protégé), puis à la fin ;
  fichier temporaire écrit jusqu'au disque puis remplacement (copie si le système de fichiers ne
  sait pas remplacer). L'état porte l'identité du processus (numéro et heure de démarrage), jamais
  publiée.
- `status` : `-RunId` doit être un GUID (aucun autre fichier lisible par ce biais) ; `completed`,
  `running` (processus toujours là), `interrupted` (processus arrêté sans état final : l'action en
  cours passe en `unknown`) ou `unknown` (processus non vérifiable). Code 0 dès que l'état est lu ;
  exécution inconnue : code 2 ; état illisible : code 5.
- Bilan : état public par action (`succeeded`, `failed`, `launched`, `review`, `skipped`,
  `simulated`), motif public (liens masqués), `rebootRequired` et `rebootStarted` (toujours faux) ;
  code 0 si chaque action a un résultat confirmé, sinon 4.
- Sortie standard protégée pendant `apply` (`Protect-CliStandardOutput`) : un installateur lancé
  sans capture hérite de la sortie standard du processus ; elle pointe sur la sortie d'erreur, le
  JSON part sur le flux d'origine.
- Capacités : `export-inventory` et `install-software` passent à `executable` ; les autres étapes
  restent dans la fenêtre (assistants, session ouverte, secrets).
- Tests : règles pures (lecture du plan, refus, verdict, état relu), `apply` de bout en bout avec
  moteur remplacé (aucun point de mutation réel atteint) : réussite et relecture par `status`, état
  écrit à chaque étape, échec / lancée / à vérifier (code 4), simulation, onze refus (code 3, moteur
  jamais appelé, aucun état écrit), verrou rendu sur défaillance ; verrou sous un nom de test, écriture
  de l'état, identité de processus ; verrou côté fenêtre ; vrai processus (plan expiré, code 3 avant
  tout relevé ; exécution inconnue). Exécution réelle : vérifiée dans la VM.
- Invite de confirmation : le plan revérifié est affiché avec le numéro et l'échéance du fichier
  soumis (le technicien relit le plan qu'il a en main ; l'empreinte est la même, sinon `planStale`).
  La confirmation n'est possible que dans une console du poste : une session SSH n'est pas
  interactive pour Windows (`confirmationUnavailable`).
- Recette dans la VM (06/12, mode réel, instantané restauré ensuite) : apply non interactif
  (`confirmationUnavailable`), verrou tenu par un autre processus (`busy`), réponse `non`
  (`confirmationRefused`), apply réel confirmé (7-Zip installé, code 0), apply arrêté brutalement
  pendant une installation (`status` : `interrupted`, action en cours `unknown`), simulation
  (code 0) ; aucun fichier temporaire laissé.

### Interface en ligne de commande (DEC41) — étape 4 : livraison

- Paquet : `tools\Build-Usb.ps1` copiait déjà `FastPrepare.Cli.ps1` ; `tests\Package.Tests.ps1`
  construit le paquet dans un chemin avec espaces et accents, compare son `src\` à celui du dépôt,
  vérifie l'absence de tests et de documentation, lance `help` depuis le paquet (processus sans
  bureau) et y construit la fenêtre (sans affichage, en simulation).
- Contrat : `help` publie la liste des codes d'erreur (`errorCodes` : code, code de sortie, actions,
  conduite à tenir). Un test relève les codes émis dans le code de la CLI et vérifie qu'ils sont tous
  annoncés, et seulement eux.
- Tests ajoutés : refus `planStale` quand une entrée du catalogue change après le plan ; secret
  fictif (lien, arguments, override du catalogue, erreur du moteur) absent de toutes les sorties
  (JSON, texte, diagnostics, avancement, invite de confirmation) et des fichiers publics (plan,
  état), alors qu'il a bien circulé jusqu'au moteur.
- `tools\Invoke-VmCheck.ps1` : nouvelle phase « Ligne de commande », dans de vrais processus sans
  bureau : `help`, `inspect`, `plan` (simulation), demande cassée (code 2), `apply -Simulation` et
  `status` (ou refus `blocked` si le poste n'a pas de quoi appliquer le plan). Elle tourne aussi
  dans l'intégration continue.
- Documentation pour un agent : [docs/cli.md](cli.md) (parcours, enveloppe, demande, champs des
  résultats, codes d'erreur et conduite à tenir, reprise après une interruption, limites).

---

## 10. Recettes d'extension — ajouter une fonctionnalité

C'est le critère de réussite de cette architecture : chaque évolution prévisible touche **peu de fichiers, toujours les mêmes**, et ne modifie aucun fichier existant sans rapport.

### 10.1 Ajouter une étape d'exécution (ex. « désactiver le démarrage rapide »)

1. `src/FastPrepare.Infrastructure/System/<Domaine>.ps1` : la fonction système (`Disable-FastStartup`), si elle n'existe pas.
2. `src/FastPrepare.Application/Steps/DisableFastStartup.step.ps1` : `Register-Step` avec `Plan` et `Invoke`.
3. `src/FastPrepare.Application/StepOrder.ps1` : insérer l'identifiant à sa place.
4. `src/FastPrepare.Core/Public/Selection.ps1` : la propriété correspondante dans `New-Selection`.
5. Interface : une case dans la section existante concernée (fragment XAML + `GetSelection`), ou une nouvelle section (§10.5).
6. Tests : `Steps/DisableFastStartup.Tests.ps1`. `StepRegistry.Tests` échoue tant que l'étape 3 est oubliée.

### 10.2 Ajouter une marque (ex. Dynabook)

1. `config.json` : un bloc `Utilities.dynabook` (`Label`, `Subtitle`, `Logo`, `ManufacturerPattern`, `Install[]`, `Update`).
2. `logos/dynabook.png` (facultatif).
3. Aucun fichier de code modifié. La card apparaît, la présélection fonctionne, l'installation et la MàJ passent par les étapes 06 et 11. Seule exception : une dépendance conditionnelle à la version (comme .NET pour Dell) demande d'étendre `DotNetRequirement.ps1` en règle générique « dépendances par version ».

### 10.3 Ajouter un logiciel à la section 8 (ex. 7-Zip)

1. Onglet **Réglages** → « Catalogue des logiciels » → **Nouveau** : libellé, puis identifiant winget et source (ou lien direct, nom du fichier, arguments silencieux, éditeur attendu).
2. **Tester** : le paquet est trouvé (nom, version) ou le lien répond avec un fichier ; rien n'est téléchargé ni installé.
3. **Enregistrer** : `software.json` est réécrit sur la clé ; la case apparaît aussitôt en section 8.
4. Aucun fichier de code modifié, aucun fichier édité à la main (l'édition directe de `software.json` reste possible, il est validé au démarrage).

### 10.4 Ajouter une édition Office ou changer un canal

1. `config.json` : une entrée dans `Office.Editions[]` (avec `NoTeamsProductId` si une variante EEE existe).
2. Un cas dans `OdtConfiguration.Tests.ps1` si l'édition a une particularité.

### 10.5 Ajouter une section d'interface

1. `src/FastPrepare.UI/Xaml/Sections/<Nom>.xaml` : le fragment.
2. `src/FastPrepare.UI/Sections/<Nom>Section.ps1` : `Register-UiSection` (page du parcours `-Page`, colonne `-Column Left|Right`, numéro, `Initialize`, `GetSelection`, `Validate`, `OnSnapshot`).
3. Si la section affiche une détection : la propriété dans `MachineSnapshot.ps1` et l'adaptateur de lecture correspondant.
4. Si la section porte un réglage propre à un client : `ExportProfile` / `ImportProfile`, et le champ correspondant dans `Core/Public/CompanyProfile.ps1` (jamais un mot de passe, DEC27).
5. `MainWindow.ps1` n'est pas modifié.

### 10.6 Ajouter un réglage hors parcours (page « Catalogue logiciels », it. 9 et 13)

1. `src/FastPrepare.UI/Xaml/Sections/<Nom>Settings.xaml` et `src/FastPrepare.UI/Sections/<Nom>SettingsSection.ps1` : `Register-UiSection -Page 'catalogue' -Column Left -Number 1xx` (ou une nouvelle page de genre `Settings` dans `Get-WizardPage`).
2. Les données du réglage dans un fichier dédié à la racine de la clé, lu et écrit par un adaptateur de `Infrastructure/Config`, avec ses règles dans `Core` (modèle : le catalogue des logiciels). `config.json` reste écrit à la main et n'est jamais réécrit par l'outil (DEC17).
3. Si d'autres sections affichent ce réglage : leur rappel `OnSettingsChanged`, et `Publish-SettingsChanged` après l'enregistrement.

### 10.7 Ajouter un outil en lecture seule hors parcours (page « Analyse de disque », it. 19)

1. Une page de genre `Tool` dans `Get-WizardPage` : elle apparaît sous le catalogue dans le menu latéral et sa section occupe toute la hauteur.
2. La section (`Register-UiSection -Page '<page>' -Column Left -Number 11x`) sans `GetSelection` ni `Validate` : un outil ne participe pas au plan d'exécution.
3. Lecture du système dans `Infrastructure`, modèle dans `Application`, travail long en arrière-plan (`Start-BackgroundWork`) avec un état partagé pour l'avancement et l'arrêt.

### 10.8 Ce qui demande une décision avant d'être codé

Une règle qui change le **contrat** (format du journal, ordre d'exécution du cahier, comportement en cas d'échec, introduction d'un redémarrage) se décide d'abord dans ce document (§11) et dans le cahier des charges, puis se code.

---

## 11. Décisions

| # | Question | Décision | Itération |
|---|---|---|---|
| DEC1 | Classes PowerShell (`class`) pour les étapes et les objets métier ? | **Non.** En 5.1, une classe définie dans un module n'est visible qu'avec `using module` (chemin fixe en tête de fichier), ne se recharge pas sans redémarrer la session et passe mal entre runspaces. `[pscustomobject]` typés par `PSTypeName` et fonctions `New-*` à la place. | 0 |
| DEC2 | Modules (`.psm1` + manifeste) ou simples scripts dot-sourcés ? | **Modules.** Frontière d'export explicite (`FunctionsToExport`), import en une ligne dans le runspace d'arrière-plan (`InitialSessionState.ImportPSModule`), `Mock -ModuleName` dans Pester. Quatre modules par couche, pas un par fichier (KISS). | 0 |
| DEC3 | Arrière-plan : `Start-Job`, `ThreadJob`, runspace ? | **Runspace.** `Start-Job` lance un processus par tâche (lent, sérialise tout) ; `ThreadJob` n'est pas fourni avec Windows PowerShell 5.1. Un runspace est natif et partage la file de messages. | 1 |
| DEC4 | XAML : un seul fichier ou un fragment par section ? | **Un fragment par section** + `Theme.xaml` fusionné dans les ressources de l'objet `Application` créé au démarrage, pour que les `StaticResource` des fragments se résolvent. | 0 |
| DEC5 | Tests : quelle version de Pester ? | **Pester 5** sur le poste de développement uniquement ; jamais requis sur la clé. Windows 11 embarque Pester 3.4, dont la syntaxe est incompatible. | 0 |
| DEC6 | Mode par défaut. | **Simulation** jusqu'à la fin de l'itération 7 et de la recette complète ; puis `Execution.DefaultMode = "Real"`, la simulation restant disponible par `Lancer.cmd -Simulation`. **Appliquée le 17 novembre 2026**, après les recettes en mode réel des 16 et 17 novembre : le mode par défaut est **réel**. | 7 |
| DEC7 | Une configuration ou plusieurs (une par marque, un catalogue logiciel…) ? | **Un seul `config.json` à la racine** (contrat du cahier, un seul fichier à relire quand une version change). À reconsidérer au-delà d'une dizaine de marques ou de logiciels. | 0 |
| DEC8 | Exécution d'une `UninstallString` non analysable. | **Remplacée par DEC36.** Découpage par `Split-CommandLine` ; en cas d'échec, `cmd.exe /c` **tracé en `ATTN`**, jamais `Invoke-Expression`. Ces lignes viennent du registre du poste, écrites par des installateurs : leur forme n'est pas maîtrisée. | 4 |
| DEC9 | Alimentation : secteur et batterie, ou secteur seulement (point en attente du cahier) ? | **Paramètre `Power.ApplyOnBattery`, `true` par défaut** (comportement actuel). La réponse du cahier changera une valeur, pas le code. | 3 |
| DEC10 | Export de l'inventaire : au démarrage ou à l'étape 1 ? | **Au démarrage** (comportement actuel, utile même si le technicien ne lance rien) ; l'étape 1 ne réexporte que si l'export initial a échoué. | 2 |
| DEC11 | Téléchargement anticipé pour la source `msstore` (Lenovo Commercial Vantage). | `winget download` ne prend pas en charge `msstore` : pas de préchargement pour cet élément, installation en ligne à l'étape 06 ; le préchargement porte sur Thin Installer. *Remplacée par DEC31 : Lenovo n'utilise plus `msstore`.* | 5 |
| DEC12 | Interface : WPF ou WinForms (les deux sont permis par le cahier) ? | **WPF**, comme l'existant et la maquette validée. | — |
| DEC13 | Préchargement des paquets winget ? | **Non.** `winget install` ne réutilise pas un dossier produit par `winget download` ; réutiliser l'installateur téléchargé demanderait de connaître les options silencieuses de chacun. Le préchargement porte sur les liens directs et sur la résolution de la version et du runtime .NET. | 5 |
| DEC14 | Session créée : où dans l'ordre d'exécution ? | **En dernier (rang 14), après le renommage.** Les rangs 1 à 13 restent ceux du cahier (le journal `[ETAPE nn/14]` et le cahier gardent la même numérotation pour les étapes existantes). Aucune étape antérieure n'en dépend : la création ne fait qu'ajouter un compte, dont le profil n'existe qu'à la première ouverture de session ; venir après la suppression des sessions (rang 2) permet de recréer un nom libéré. Section d'interface **11** (et non une sous-partie de la section 4) : un fichier par responsabilité, numéros du cahier inchangés. | 8 |
| DEC15 | Mot de passe : comment le saisir, le transporter, le vérifier ? | **`SecureString` de bout en bout** : `PasswordBox.SecurePassword` → `Selection` → paramètres de l'action → `New-LocalUser -Password`. Jamais lu en clair, jamais dans un libellé, un détail ni la ligne de commande de `net.exe`, jamais dans `config.json`. Saisi deux fois ; seules la présence, la longueur (127 au plus) et l'égalité des deux saisies sont vérifiées avant l'exécution. La politique du poste (longueur, complexité) n'est pas relue : Windows l'applique à la création et son refus est une erreur explicite de l'étape. Options : administrateur ou standard ; « n'expire jamais » **ou** « à changer à la première ouverture » (exclusives). | 8 |
| DEC16 | Session existante, création partielle. | **Jamais de modification d'un compte existant** : nom déjà pris → saisie refusée dans la fenêtre, et l'étape revérifie sur le poste juste avant de créer. **Création atomique** : si l'ajout aux groupes ou l'option « à changer » échoue, le compte créé est retiré et l'étape est en échec ; jamais de compte à moitié configuré. | 8 |
| DEC17 | Catalogue des logiciels modifiable depuis l'interface : où le stocker ? | **Fichier dédié `software.json`**, désigné par `config.SoftwareCatalog` (révise DEC7 pour ce seul cas). `config.json` reste un fichier écrit à la main, jamais réécrit par l'outil : sa mise en forme, son ordre et ses blocs ne risquent rien. Le catalogue, lui, est réécrit par l'outil (écriture atomique, `.bak`). Même modèle d'élément `Install` que les utilitaires constructeurs (winget ou lien direct). `ConfigVersion` passe à 3 pour que l'ancienne clé `Software` soit refusée avec une consigne plutôt qu'ignorée. | 9 |
| DEC18 | « Tester sans télécharger ni installer » : que vérifier ? | **winget** : winget présent, `winget show --id <id> --exact --source <source>` trouve le paquet (nom et version affichés). **Lien direct** : requête d'en-têtes (`HEAD`, repli `GET` interrompu après les en-têtes) : réponse 200 après redirections, en `https`, type de contenu qui n'est pas une page web (`text/html` = lien vers une page de téléchargement, refusé), taille annoncée. **Non vérifiable sans télécharger**, et donc rappelé dans le résultat : signature et éditeur, empreinte, options silencieuses (elles le sont à l'installation, et une erreur y est explicite). Le test est journalisé. | 9 |
| DEC19 | Modifier le catalogue : dans quel mode, à quel moment ? | **Dans les deux modes** : le catalogue est sur la clé, pas sur le poste préparé ; la simulation garantit « aucune modification du poste », pas « aucune écriture sur la clé » (le journal y est déjà écrit). **Jamais pendant une exécution** (onglet désactivé, comme le formulaire). Enregistrer une entrée **non testée** (ou modifiée depuis son dernier test) est permis — un technicien hors ligne doit pouvoir préparer sa clé — mais demande confirmation. | 9 |
| DEC20 | Source winget inutilisable (`0x8A15000F`) : que fait l'outil ? | **Une réparation automatique, la plus légère** : `winget source update` puis un nouvel essai, au démarrage comme à chaque appel (elle ne fait que rafraîchir le catalogue de winget). **Jamais `winget source reset --force` automatiquement** : il supprime aussi les sources ajoutées par une organisation ; c'est au technicien de le décider, le message lui donne les commandes. Constat qui justifie de ne pas s'arrêter à la mise à jour dans le message : sur le poste de développement, `source update` seul n'a pas suffi. | 10 |
| DEC21 | `winget source update` ne suffit pas (constaté : paquet `Microsoft.Winget.Source` absent du compte administrateur, réparé à la main par `Add-AppxPackage … source.msix`) : FastPrepare doit-il le faire seul ? | **Oui, en seconde tentative automatique**, pour qu'aucune commande ne soit à taper : téléchargement HTTPS du paquet désigné dans `config.json` (lien jamais dans le code), **signature Authenticode valide et émise pour « CN=Microsoft Corporation » exigée** avant installation, installation pour le seul compte courant, fichier supprimé ensuite. Toujours **pas** de `winget source reset --force` automatique (il supprime les sources d'une organisation). Bloc `Winget.SourcePackage` facultatif : absent, la seconde tentative est sautée et le message le dit. | 11 |
| DEC22 | Le renommage du poste reste-t-il une étape de l'outil (cahier du 14 novembre 2026) ? | **Non.** Le nouveau nom n'est effectif qu'après redémarrage ; renommer dans la même passe que le reste laisse le RMM, l'inventaire et la future jonction au domaine voir l'ancien nom. Gérer un redémarrage au milieu de l'outil est hors de question (jamais de redémarrage, pas de reprise). Le renommage se fait à la main avant l'outil, suivi d'un redémarrage ; la section 1 devient un rappel qui signale un nom attribué par Windows. Étape `rename-computer`, `Rename-LocalComputer`, `Test-HostName` et `Get-HostNameError` retirés. | 12 |
| DEC23 | Comment présenter l'outil sur un écran 16:9 (maquette du 14 novembre 2026) ? | **Un parcours par étapes** : menu latéral à six pages, Précédent / Suivant, et un récapitulatif qui est le seul endroit d'où l'on lance. Le parcours est décrit dans `FastPrepare.Core` (testable sans WPF) ; les sections gardent leur contrat et déclarent seulement leur page. La navigation reste libre (aucune étape n'est verrouillée) : les motifs bloquants sont signalés dans le menu et listés au récapitulatif. |
| DEC24 | Lien d'agent RMM ou d'antivirus collé par le technicien : quel contrôle avant de lancer le fichier ? | **HTTPS obligatoire et signature Authenticode valide**, sans exiger un éditeur précis : le lien vient de la console du client et l'outil reste universel. Un fichier non signé ou à la signature invalide n'est jamais lancé. Le lien n'est écrit ni dans `config.json` ni dans le journal de débogage au-delà de la ligne d'action. |
| DEC25 | Comment connecter un lecteur réseau à l'utilisateur alors que l'outil tourne avec des droits élevés, parfois sous un autre compte ? | **En écrivant le mappage persistant dans la ruche de l'utilisateur de la session ouverte** (`HKU\<SID>\Network\<lettre>`), c'est-à-dire exactement ce que `net use /persistent:yes` y écrit quand un technicien le fait à la main dans la session. Windows reconnecte le lecteur à l'ouverture de session suivante (le redémarrage final est de toute façon manuel). **Aucun script de connexion, aucune tâche planifiée, aucun fichier laissé sur le poste.** Aucun identifiant n'est enregistré : le lecteur s'ouvre avec le compte de l'utilisateur. |
| DEC26 | Quand joindre le poste au domaine, et faut-il redémarrer ? | **En toute dernière action, sans redémarrage.** Toute la préparation se fait avec les comptes locaux ; la jonction (`Add-Computer`) n'est effective qu'au redémarrage final, que le technicien fait à la main comme tous les redémarrages. Le renommage du poste doit avoir été fait avant l'outil (DEC22) : le poste rejoint le domaine sous son nom définitif. Le mot de passe du compte de jonction est saisi à chaque préparation et n'est écrit nulle part. |
| DEC27 | Où enregistrer les réglages d'un client, et qu'y met-on ? | **Un fichier par client dans `profils\` sur la clé, écrit par l'outil** (Enregistrer / Nouveau), distinct de `config.json` qui décrit l'outil et reste écrit à la main (DEC17). **Jamais de mot de passe** : ni celui des sessions locales, ni celui du compte de jonction ; ils sont saisis à chaque préparation. La garantie est structurelle (liste blanche de champs à l'écriture et à la lecture), pas une convention. Les liens RMM et antivirus, propres au client, y sont enregistrés : la clé doit donc être gardée comme un support interne. |
| DEC28 | Une coupure d'internet est-elle toujours une erreur au journal ? | **Non : seulement si elle dure plus de `Connectivity.GraceSeconds` (60 s).** Constaté en recette : au démarrage du poste ou à la reprise après une mise en veille, la connexion met quelques secondes à revenir (5 et 25 s), ce qui écrivait une `ERREUR` trompeuse au rapport. Le début d'une coupure est noté en `INFO` ; au-delà du délai, une seule `ERREUR` « Pas de connexion internet depuis N s », pendant l'exécution comme avant ; au retour, « Connexion internet rétablie après N s ». La pastille passe au rouge et Lancer se grise dès le premier échec : on ne lance rien sans connexion. Règle pure `Get-ConnectivityLogEntry` (Core), testée sans réseau. |
| DEC29 | Code de sortie d'un utilitaire constructeur en échec : comment l'expliquer au technicien ? | **Par une table propre à chaque utilitaire dans `config.json`** (`Utilities.<clé>.Update.ExitCodeMessages`, facultative), passée à `Invoke-ExternalProcess` et prioritaire sur les codes Windows Installer connus. On n'y met que des codes relevés dans la documentation de l'éditeur, jamais un sens deviné. Seul HP Image Assistant en a une pour l'instant (constaté en recette : code 16386 sur un matériel non HP). |
| DEC30 | Logiciel dont l'installateur ne vise que la session qui l'exécute (paquet winget en portée utilisateur) : que faire ? | **Le dire partout où il apparaît** : champ `SessionOnly` d'une entrée de `software.json` (case « S'installe seulement pour la session qui lance l'outil » de la page Catalogue), libellé de l'étape Installations, commande du plan et du journal. L'outil est lancé par le technicien avec des droits d'administrateur : un tel logiciel atterrit dans **son** profil, jamais dans celui de l'utilisateur final, dont la session n'existe pas encore. **Claude** était dans ce cas : retiré du catalogue de départ sur décision du propriétaire du projet (inutile dans la session d'administration). |
| DEC31 | Lenovo : avec quoi installer et mettre à jour (QO7) ? | **Commercial Vantage, paquet Enterprise de Lenovo**, sur décision du propriétaire du projet. Thin Installer est abandonné (il exige un dépôt Update Retriever), la version Store aussi (Lenovo la déconseille en déploiement géré, et elle n'a pas de ligne de commande). Installation : le ZIP officiel (≈ 657 Mo, lien dans `config.json`) est **téléchargé sur le poste**, préchargé dès le choix de la carte, extrait, puis `VantageInstaller.exe Install -Vantage -SuHelper` est lancé après vérification de sa signature Lenovo (le ZIP lui-même n'est pas signé : HTTPS + signature de l'exécutable). Nouveau champ `Run` d'un élément `download` en `.zip` : l'exécutable à lancer dans l'archive. Mise à jour : `suhelper.exe -autoupdate -packagetype 1,2,3,4 -reboottype 0,3,5 -noreboot`, sans les paquets à redémarrage forcé ou à arrêt (types 1 et 4). **SU Helper ne fait que lancer la session** (codes 0 à 3 documentés par Lenovo) : les mises à jour continuent en arrière-plan dans Commercial Vantage ; un rappel `ATTN` (`Update.Notice`) demande d'attendre leur fin avant le redémarrage final. Non vérifiable sans poste Lenovo. Constaté le 17 novembre 2026 sur une machine virtuelle (pas un poste Lenovo) : le ZIP s'extrait (≈ 90 s, signature valide), mais `VantageInstaller.exe` tourne encore après 99 min sans rien installer. Au bout de `TimeoutMinutes` (60 min), l'installateur est désormais arrêté avec ses processus enfants et l'étape est notée en échec (DEC33) ; avant DEC33, il restait en cours. À revoir sur un vrai poste Lenovo. |
| DEC33 | Un processus dépasse son délai : que faire ? | **L'arrêter, sauf la mise à jour constructeur**, sur décision du propriétaire du projet (audit BUG-002). `Invoke-ExternalProcess -OnTimeout Kill` (défaut) : le processus et ses enfants sont arrêtés (`taskkill /T /F`), l'action est en échec. `-OnTimeout Wait` pour la mise à jour constructeur (pilotes, **BIOS**) : jamais arrêtée, l'outil l'écrit au journal (`ATTN`, rappel toutes les 30 min) et attend sa fin avant les étapes suivantes. Jamais deux installations en même temps. La lecture de la sortie d'un processus est bornée à 60 s après sa fin (un enfant peut la garder ouverte). |
| DEC34 | Office : ODT ferme les applications Office ouvertes (`FORCEAPPSHUTDOWN`), sans enregistrer. | **Garder la fermeture forcée et prévenir**, sur décision du propriétaire du projet (audit BUG-015) : le poste est en préparation, personne n'y travaille, et sans cette option ODT échoue si une application est ouverte. Le libellé des actions ODT (récapitulatif) l'annonce ; `Invoke-Odt` cite au journal (`ATTN`) les applications ouvertes juste avant de lancer ODT. |
| DEC35 | Mise à jour Lenovo : SU Helper lance la session puis rend la main ; comment la compter ? | **Action « lancée », jamais « réussie »**, sur décision du propriétaire du projet (audit BUG-024). La documentation de SU Helper nomme la classe WMI `Lenovo_Updates` (`root\Lenovo`) sans en décrire les propriétés, les états ni la fin de session : un suivi codé sur cette base serait deviné et invérifiable sans poste Lenovo. Rappeler SU Helper jusqu'à ne plus recevoir le code 2 (« session en cours ») a été écarté : une fois la session finie, l'appel en lancerait une nouvelle. `Update.Asynchronous: true` (avec un rappel `Update.Notice` obligatoire) : le moteur note l'action `Launched` (`ATTN` « lancé … fin non vérifiée par l'outil »), le rapport final la compte à part et la rappelle (« Lancée, fin à vérifier »). |
| DEC36 | Désinstallations : commande illisible, logiciel installé pour une seule session (audit SEC-001). | **Plus de repli `cmd.exe /c`** : une `UninstallString` que `Split-CommandLine` ne sait pas découper n'est pas lancée (action en échec, « à désinstaller à la main depuis Paramètres › Applications »). **Entrée HKCU** (commande modifiable sans droits d'administrateur) : jamais lancée en silence, mais fenêtre affichée comme un assistant, avec un `ATTN` qui le précise ; méthode affichée « …, installé pour une seule session » (décision du propriétaire du projet). |
| DEC37 | Agents RMM et antivirus : quel éditeur accepter (audit SEC-004) ? | **Liste d'éditeurs attendus dans `config.json`** (`Agents.Rmm.ExpectedSigners`, `Agents.Antivirus.ExpectedSigners`, comparés au sujet du certificat). La signature doit toujours être valide ; un éditeur hors liste est **lancé quand même avec un `ATTN`** qui le cite (décision du propriétaire du projet). Noms de départ (NinjaOne, NinjaRMM, Datto, Kaseya ; Bitdefender, ESET) à confirmer sur de vrais installateurs. Le lien et le nom de fichier, qui peuvent porter le jeton du client, ne sont jamais écrits en entier (audit SEC-003) : `Format-SafeUrl` (serveur seulement), `Format-SafeFileName` (crochets et longues suites masqués), `Invoke-ExternalProcess -DisplayName`, `Save-RemoteFile -DisplayUrl`, erreurs filtrées. |
| DEC38 | Outil constructeur lancé pour la mise à jour (audit SEC-002) : comment être sûr du binaire ? | Recherche dans les dossiers d'installation (Program Files, `C:\SWSetup`) **avant** le PATH ; **signature valide de l'éditeur attendu** (`Utilities.<clé>.Update.ExpectedSigner` : Dell, HP Inc, Lenovo, Fujitsu) vérifiée juste avant le lancement, sinon l'outil n'est pas lancé (action en échec). Noms à confirmer aux premières préparations sur de vrais postes. || DEC32 | Office : comment garantir la suppression et l'installation ? | **Contrôle après coup et RemoveMSI au bon endroit.** Microsoft ne documente `RemoveMSI` que dans un XML d'**installation** : quand Office MSI est à retirer et qu'une installation d'Office est prévue, le retrait est confié à l'XML d'installation (étape 7) ; sinon, l'XML de suppression le porte seul. Après l'ODT de suppression, l'outil relit le poste : Click-to-Run encore présent → étape en **échec** (produits cités) ; MSI encore inscrit → `ATTN` (retrait achevé au redémarrage final, ou à faire dans Paramètres › Applications). L'XML d'installation ajoute la langue de repli `en-us` à `MatchOS`. Vérifié par les tests seulement ; le retrait MSI n'a pas pu être essayé faute de support Office MSI. |
| DEC39 | Désinstallations : faux échecs en cascade, entrées orphelines, assistants qui retiennent le technicien (préparations réelles de décembre 2026). | **Relecture juste avant chaque désinstallation** : entrée disparue = « déjà désinstallé par une action précédente » (réussi). **Résultat « à vérifier »** (`Review`, compté à part au rapport final, ni réussi ni échec), sans attente de 2 min, pour une entrée orpheline (programme de désinstallation introuvable) ou un msiexec 1605 dont l'entrée reste (installé pour un autre utilisateur). **Une seule action par logiciel** : les entrées que retire la tuile Applications Microsoft (Office Click-to-Run et MSI, Teams classique et Machine-Wide, OneDrive ; `Get-SoftwareManagedBy`) restent visibles dans la liste, mais ne s'y cochent pas. **Assistants en tête de toute l'exécution** (rang affiché : étape 5), puis « vous pouvez laisser le poste » au journal. Décisions du propriétaire du projet. |
| DEC40 | Applications au démarrage (point C2, décembre 2026) : voir, et désactiver ? | **Voir et désactiver, comme le Gestionnaire des tâches**, sur décision du propriétaire du projet. Sources : clés `Run` du poste (64 et 32 bits), dossier Démarrage commun, et pour la session ouverte sa ruche `HKEY_USERS\<SID>` et son dossier Démarrage. Désactiver = écrire seulement la valeur `StartupApproved` (`03` + heure FILETIME), rien n'est supprimé, réactivable depuis Windows. Nouvelle étape `disable-startup-apps` (rang 18, la jonction au domaine passe au rang 19) ; l'état est relu après écriture. |
| DEC41 | Interface en ligne de commande pour un agent ou un script (décembre 2026) : comment l'ajouter sans dédoubler l'outil ? | **`FastPrepare.Cli.ps1` à la racine, à côté de `Lancer.cmd`**, mêmes modules (sans `FastPrepare.UI`), même catalogue, même plan et même moteur. Actions `help`, `inspect`, `plan`, `apply`, `status` ; format `Json` (défaut : un seul document UTF-8 sur stdout, diagnostics sur stderr) ou `Text` ; codes de sortie 0 réussi, 2 invalide, 3 refusé avant modification, 4 incomplet, 5 interne. Contrat dans `Core/Public/CliContract.ps1`, répartition et projection publique dans `Application/Cli.ps1` (jamais de contexte, de paramètre d'action ni d'exception sérialisés). Décisions du propriétaire du projet (6/12) : `apply` suit la règle de mode de la fenêtre (réel par défaut, `-Simulation`) ; état de chaque exécution sur la clé, avec les journaux (DEC25) ; verrou commun à la fenêtre et à la CLI ; `inspect`, `plan`, `apply` et `status` écrivent le journal habituel (`help` ne lit ni la configuration ni le poste, il n'en écrit pas). Livrée par étapes : 1. `help` et `inspect` ; 2. `plan` ; 3. `apply` et `status` ; 4. livraison. |
**Questions ouvertes** (à trancher avec le cahier des charges avant l'itération concernée) :

| # | Question | Itération |
|---|---|---|
| QO1 | « Outlook classique » coché **sans** « Office Click-to-Run » : faut-il retirer Outlook seul (ODT suppression ciblée) ? Aujourd'hui la case est purement informative (« retiré avec la suite Office »). | 4 |
| QO2 | Teams classique : supprimer le dossier `%LocalAppData%\Microsoft\Teams` du profil connecté seulement, ou de tous les profils restants ? **Provisoirement : profil connecté seulement** (itération 4). | 4 |
| QO3 | Windows Update : une passe suffit-elle si une mise à jour en exige une autre (pile de maintenance) ? Le cahier dit « une passe complète » : on journalise « des mises à jour restent disponibles » sans relancer. **Appliqué ainsi** (itération 7). | 7 |
| QO5 | Session créée : faut-il aussi la configurer en ouverture automatique, ou créer son profil d'avance ? **Non pour l'instant** (aucun besoin exprimé ; l'ouverture automatique stocke le mot de passe dans le registre). | 8 |
| QO6 | Catalogue logiciel : faut-il partager un même catalogue entre plusieurs clés (dossier réseau, dépôt) ou un catalogue par clé suffit-il ? **Un par clé pour l'instant** ; `Build-Usb.ps1` copie celui du dépôt. Attention : `Build-Usb` remplace le `software.json` de la clé par celui du dépôt — un catalogue modifié sur la clé doit d'abord être recopié dans le dépôt. | 9 |
| QO7 | Mise à jour Lenovo : Thin Installer demande un dépôt créé par Update Retriever. **Tranchée le 17 novembre 2026 : Commercial Vantage, paquet Enterprise téléchargé sur le poste (DEC31).** | 5 |
| QO4 | Préciser les codes de sortie de chaque outil constructeur considérés comme succès (`Update.SuccessExitCodes`) ou comme redémarrage nécessaire (`Update.RebootExitCodes`). **Valeurs provisoires dans `config.json`** (itération 5), à confirmer en recette. Recette du 17 novembre 2026 : HP Image Assistant s'installe par winget dans `C:\SWSetup\HPImageAssistant\` et renvoie 16386 sur un matériel non HP (DEC29) ; les codes de succès restent à confirmer **sur de vrais postes de chaque marque**. | 5 |
