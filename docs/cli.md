# Ligne de commande FastPrepare : référence pour un agent

`FastPrepare.Cli.ps1` se trouve à la racine de la clé, à côté de `Lancer.cmd`. Il pilote le même
outil que la fenêtre (mêmes modules, même catalogue, même plan, même moteur), sans interface
graphique. Il tourne sous **Windows PowerShell 5.1** (`powershell.exe`).

La source de vérité du contrat est la commande `help` : elle liste les actions, les paramètres, les
codes de sortie, les codes d'erreur, le format de la demande et ce que la CLI sait faire étape par
étape. Ce document l'explique ; en cas d'écart, `help` fait foi.

## Parcours

| Étape | Qui | Commande | Effet sur le poste |
|---|---|---|---|
| 1. Découvrir le contrat | agent | `-Action help` | aucun (ni relevé, ni journal) |
| 2. Relever le poste | agent | `-Action inspect` | lecture seule ; journal sur la clé |
| 3. Écrire la demande | agent | fichier JSON (voir plus bas) | aucun |
| 4. Construire le plan | agent | `-Action plan -RequestFile … -OutFile …` | lecture seule ; journal sur la clé |
| 5. Exécuter | **technicien**, dans une console administrateur du poste | `-Action apply -PlanFile …` | installations ; état écrit sur la clé |
| 6. Relire le résultat | agent ou technicien | `-Action status -RunId …` | aucun ; journal sur la clé |

```powershell
powershell.exe -NoProfile -NonInteractive -File .\FastPrepare.Cli.ps1 -Action help -Format Json
powershell.exe -NoProfile -NonInteractive -File .\FastPrepare.Cli.ps1 -Action inspect -Format Json
powershell.exe -NoProfile -NonInteractive -File .\FastPrepare.Cli.ps1 -Action plan -RequestFile .\demande.json -OutFile .\plan.json -Format Json
powershell.exe -NoProfile -File .\FastPrepare.Cli.ps1 -Action apply -PlanFile .\plan.json -Format Text
powershell.exe -NoProfile -NonInteractive -File .\FastPrepare.Cli.ps1 -Action status -RunId <runId> -Format Json
```

`apply` en mode réel ne s'exécute que si le technicien tape `oui` dans une console **du poste**
(pas de `-NonInteractive`, entrée non redirigée, pas de session SSH) ; sinon il refuse (code 3,
`confirmationUnavailable`) sans rien lancer. Un agent prépare donc le plan ; le technicien relit le
plan affiché et le lance. Cette confirmation n'est pas une séparation de privilèges : un agent qui
aurait la même console administrateur pourrait taper `oui` lui-même. Une exécution autonome devra
être autorisée par un lanceur ou un service distinct (pas dans cette version).

`-Simulation` (pour `plan` et `apply`) fait un essai à blanc : rien n'est modifié, ni confirmation,
ni droits, ni verrou. Sans `-Simulation` ni `-Real`, le mode est celui de `config.json`
(`Execution.DefaultMode`), comme pour la fenêtre. Un plan retient son mode : `apply` refuse un plan
fait dans l'autre mode.

## Sorties

En `-Format Json` (défaut), la sortie standard porte **un seul document JSON UTF-8**, sur une ligne,
même en cas d'erreur traitée. L'avancement et les diagnostics vont sur la sortie d'erreur, jamais sur
la sortie standard (la sortie d'un installateur lancé par `apply` y est aussi détournée).
`-Format Text` donne la même réponse en lecture humaine.

Enveloppe de toute réponse :

| Champ | Contenu |
|---|---|
| `schemaVersion` | version du contrat (1) |
| `action` | action demandée |
| `status` | `ok` ou `error` : réussite de **l'appel**, pas de la préparation (voir `result`) |
| `warnings` | liste de textes |
| `error` | `null`, ou `{ code, message }` (message public, jamais une exception brute) |
| `result` | données de l'action (`null` en cas d'erreur) |
| `planId` | `plan` et `apply` : identifiant du plan |
| `runId` | `apply` et `status` : identifiant de l'exécution |

Codes de sortie :

| Code | Sens |
|---:|---|
| 0 | Commande réussie. Pour `apply` : toutes les actions ont un résultat confirmé. |
| 2 | Commande, paramètres ou données d'entrée invalides. |
| 3 | Exécution refusée avant toute modification. |
| 4 | Exécution incomplète : une action a échoué, se poursuit en arrière-plan ou est à vérifier. |
| 5 | Défaillance interne, ou état illisible (détail dans le journal et sur la sortie d'erreur). |

`status` renvoie 0 dès que l'état est lu, même si l'exécution relue a échoué ; `plan` renvoie 0 avec
`canApply: false` quand le plan est construit mais non applicable.

## Demande (version 1)

```json
{
  "schemaVersion": 1,
  "installSoftware": ["7-zip", "mozilla-firefox"]
}
```

| Champ | Type | Obligatoire | Sens |
|---|---|---|---|
| `schemaVersion` | entier | oui | toujours 1 |
| `installSoftware` | liste de textes | non | identifiants du catalogue (`inspect` : `result.catalog[].id`) |

- On part d'une sélection vide : un champ absent n'active rien (ni case de la fenêtre, ni logiciel
  coché par défaut, ni réglage de `config.json`).
- Validation stricte : propriété inconnue, type faux, identifiant inconnu ou en double = demande
  refusée (code 2, `invalidRequest`). Fichier limité à 64 Kio, en UTF-8.
- Ni commande libre, ni script, ni argument d'installateur, ni URL : seuls les identifiants du
  catalogue sont acceptés. L'ordre d'installation est celui du catalogue, pas celui de la demande.

## Résultats

**`inspect`** : `machine` (`hostName`, `manufacturer`, `model`, `serialNumber`, `os`), `session`
(`isAdministrator`, `defaultMode`), `parts` (une partie du relevé par entrée : `id`, `label`,
`status` = `available`, `partial` ou `unknown`, `reason`), `winget` (`available`, `sourceReady`),
`bitLocker` (`readable`, `state`), `counts`, `catalog` (`id`, `label`, `installType`,
`requestField`) et `capabilities` (une ligne par étape d'exécution : `rank`, `step`, `title`,
`section`, `status`, `requestField`). Statuts de capacité : `executable` (planifiable et exécutable
par la CLI), `plannable`, `interactionRequired`, `unsupported` (à faire depuis la fenêtre). Une partie
qui demande des droits administrateur le dit dans `reason`.

**`plan`** (et le fichier écrit par `-OutFile`) : `kind` (`FastPrepare.CliPlan`),
`contractVersion`, `planId`, `createdAt`, `expiresAt` (4 heures, UTC), `mode`, `target` (`hostName`,
`manufacturer`, `model`, `serialNumber`), `request` (demande normalisée), `actions` (dans l'ordre
d'exécution : `index`, `stepId`, `stepNumber`, `section`, `title`, `target`, `softwareId`,
`prerequisites`, `requiresIntervention`, `realModeAvailable`, `cliStatus`), `checks` (vérifications
de la page Vérifications : `id`, `title`, `status` = `ok`, `warning` ou `error`, `lines`),
`blockers`, `canApply`, `warnings`, `fingerprint` (SHA-256), `fingerprintScope` et `planFile`. Une
vérification en `error` bloque ; un `warning` est seulement signalé.

**`apply` et `status`** : `runId`, `planId`, `mode`, `target`, `runState` (`completed`, `running`,
`interrupted`, `unknown`), `note`, `outcome` (`succeeded` si chaque action est `succeeded` ou
`simulated`, sinon `incomplete`), `startedAt`, `updatedAt`, `endedAt`, `actions` (`index`, `stepId`,
`target`, `softwareId`, `status`, `startedAt`, `endedAt`, `rebootRequired`, `detail`), `counts`,
`rebootRequired`, `rebootStarted` (toujours faux : l'outil ne redémarre jamais), `journal` et
`stateFile`.

États d'une action : `pending`, `running`, `succeeded`, `failed`, `launched` (lancée, fin non
suivie : par exemple une mise à jour constructeur qui continue en arrière-plan), `review` (à
vérifier, avec le motif), `skipped`, `simulated`, `unknown` (fin inconnue après une interruption).
Les liens sont masqués dans `detail` (`[lien masqué]`).

## Codes d'erreur

| `error.code` | Sortie | Action | Que faire |
|---|---:|---|---|
| `invalidArguments` | 2 | toutes | corriger la ligne de commande (`help`) |
| `notAvailable` | 2 | toutes | action pas encore disponible dans cette version |
| `invalidRequest` | 2 | plan | corriger la demande (motifs dans le message) |
| `invalidPlan` | 2 | apply | refaire `plan` |
| `unknownRunId` | 2 | status | vérifier le `runId` (exécutions de cette clé seulement) |
| `modeMismatch` | 3 | apply | relancer dans le mode du plan, ou refaire `plan` |
| `planExpired` | 3 | apply | refaire `inspect` puis `plan` |
| `planRejected` | 3 | apply | le catalogue a changé : refaire `inspect` puis `plan` |
| `planStale` | 3 | apply | poste, `config.json`, catalogue ou actions changés : refaire `inspect` puis `plan` |
| `targetMismatch` | 3 | apply | plan d'un autre poste |
| `blocked` | 3 | apply | une vérification préalable est en échec : la corriger, puis refaire `plan` |
| `notAdministrator` | 3 | apply | console « Exécuter en tant qu'administrateur » |
| `stateUnavailable` | 3 | apply | clé en lecture seule : l'état ne pourrait pas être suivi |
| `busy` | 3 | apply | une autre préparation est en cours (fenêtre ou autre `apply`) : attendre |
| `confirmationUnavailable` | 3 | apply | le technicien lance `apply` lui-même dans une console du poste |
| `confirmationRefused` | 3 | apply | le technicien n'a pas tapé `oui` |
| `stateUnreadable` | 5 | status | état de l'exécution illisible : lire le journal |
| `internal` | 5 | toutes | détail dans le journal et sur la sortie d'erreur |

## Après une interruption

L'état de chaque exécution est écrit sur la clé (`logs\cli\<runId>.json`) avant la première action,
au début et à la fin de chaque action, puis à la fin. Si `status` répond `interrupted` (le processus
s'est arrêté sans état final) ou `unknown` (processus non vérifiable), l'action en cours a une fin
inconnue : un installateur a pu finir, échouer ou continuer. Avant de relancer : vérifier l'état réel
du poste (Programmes et fonctionnalités, journal indiqué par `journal`), puis refaire `inspect` et
`plan`. Ne jamais déduire un succès d'un processus lancé ou d'un délai écoulé.

## Ce que la CLI fait dans cette version

Installation des logiciels du catalogue (`installSoftware`) et export de l'inventaire (ajouté d'office
par le moteur quand il n'a pas été fait). Le reste (désinstallations avec assistant, comptes,
domaine, Office, utilitaire constructeur, agents RMM et antivirus, réglages système, lecteurs et
imprimantes) se fait depuis la fenêtre : la matrice `capabilities` le dit pour chaque étape.

## Vérifications

- Tests unitaires (`tests\FastPrepare.Core\Cli*.Tests.ps1`, `tests\FastPrepare.Application\Cli.Tests.ps1`) :
  contrat, demande, plan, refus avant exécution (tous les codes 3), bilans (succès, échec, lancée, à
  vérifier, interruption, redémarrage requis), relecture par `status`, confidentialité (un secret
  fictif du catalogue n'apparaît dans aucune sortie ni aucun fichier public). Aucun point de mutation
  réel n'est atteint.
- Processus réels sans bureau (`tests\Cli.Process.Tests.ps1`) : stdout et stderr séparés, codes de
  sortie, JSON invalide, accents, chemin avec espaces.
- Paquet de la clé (`tests\Package.Tests.ps1`) : construit par `tools\Build-Usb.ps1` dans un chemin
  avec espaces et accents ; `help` y répond et la fenêtre s'y construit.
- `tools\Invoke-VmCheck.ps1` (poste de test et intégration continue) : `help`, `inspect`, `plan`,
  demande cassée, `apply -Simulation` et `status` dans de vrais processus.
- Mode réel : recette dans la machine virtuelle de test, avec instantané restauré ensuite.
