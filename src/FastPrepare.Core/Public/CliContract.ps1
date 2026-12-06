<#
    Contrat de l'interface en ligne de commande (FastPrepare.Cli.ps1, DEC41) : actions, paramètres,
    codes de sortie, enveloppe JSON, demande v1 et matrice des capacités. Fonctions pures : le
    contrat est la seule source de l'aide (action help) et des contrôles de paramètres.
#>

$script:CliContractVersion = 1

# Actions du contrat. Available : câblée dans cette version (sinon refusée avec le code 2).
$script:CliActions = @(
    [ordered]@{ Name = 'help'; Available = $true; RequiresAdministrator = $false; ReadsMachine = $false
        Parameters = @('Format'); Required = @()
        Description = "Contrat de la CLI : actions, paramètres, codes de sortie, schéma de la demande, capacités. Ni droits administrateur, ni relevé du poste, ni journal."
        Example = 'powershell.exe -NoProfile -NonInteractive -File .\FastPrepare.Cli.ps1 -Action help -Format Json' }
    [ordered]@{ Name = 'inspect'; Available = $true; RequiresAdministrator = $false; ReadsMachine = $true
        Parameters = @('Format'); Required = @()
        Description = "Relevé du poste en lecture seule (rien n'est installé, réparé ni modifié) : identité, état de chaque partie du relevé, catalogue des logiciels, capacités. Écrit le journal habituel sur la clé. Certaines parties demandent les droits administrateur : leur état le dit."
        Example = 'powershell.exe -NoProfile -NonInteractive -File .\FastPrepare.Cli.ps1 -Action inspect -Format Json' }
    [ordered]@{ Name = 'plan'; Available = $true; RequiresAdministrator = $false; ReadsMachine = $true
        Parameters = @('RequestFile', 'OutFile', 'Format', 'Simulation', 'Real'); Required = @('RequestFile')
        Description = "Valide une demande, relève le poste en lecture seule, construit le plan ordonné avec le moteur de la fenêtre et indique ce qui bloque son exécution (canApply, blockers). Une vérification en échec bloque, une vérification à surveiller avertit. Le fichier produit (-OutFile) se soumet à apply ; valable 4 heures, sur ce poste, dans ce mode. Rien n'est installé ni réparé."
        Example = 'powershell.exe -NoProfile -NonInteractive -File .\FastPrepare.Cli.ps1 -Action plan -RequestFile .\demande.json -OutFile .\plan.json -Format Json' }
    [ordered]@{ Name = 'apply'; Available = $true; RequiresAdministrator = $true; ReadsMachine = $true
        Parameters = @('PlanFile', 'Format', 'Simulation', 'Real'); Required = @('PlanFile')
        Description = "Relit le plan (entrée non fiable), relève le poste et reconstruit le plan avec les règles courantes : mode, expiration, poste, empreinte et blocages contrôlés avant toute modification (code 3 sinon). En mode réel : droits administrateur, verrou commun avec la fenêtre, dossier des journaux de la clé inscriptible, puis confirmation du technicien dans sa console (taper oui ; sans console interactive : code 3). Exécute le plan reconstruit, écrit l'état sur la clé à chaque action et renvoie le bilan et un runId. Simulation : ni confirmation, ni droits, ni verrou. Jamais de redémarrage automatique."
        Example = 'powershell.exe -NoProfile -File .\FastPrepare.Cli.ps1 -Action apply -PlanFile .\plan.json -Format Text' }
    [ordered]@{ Name = 'status'; Available = $true; RequiresAdministrator = $false; ReadsMachine = $false
        Parameters = @('RunId', 'Format'); Required = @('RunId')
        Description = "Dernier état enregistré d'une exécution (fichier de la clé, dossier des journaux) : terminée (completed), en cours (running), interrompue (interrupted) ou fin inconnue (unknown), avec l'état de chaque action. Code 0 dès que l'état est lu, quel que soit le résultat de l'exécution."
        Example = 'powershell.exe -NoProfile -NonInteractive -File .\FastPrepare.Cli.ps1 -Action status -RunId <id> -Format Json' }
)

$script:CliParameters = @(
    [ordered]@{ Name = 'Action'; Type = 'string'; Description = 'help, inspect, plan, apply ou status (obligatoire).' }
    [ordered]@{ Name = 'Format'; Type = 'string'; Description = 'Json (défaut : un seul document JSON UTF-8 sur stdout) ou Text (lecture humaine).' }
    [ordered]@{ Name = 'RequestFile'; Type = 'path'; Description = 'Demande JSON (plan).' }
    [ordered]@{ Name = 'OutFile'; Type = 'path'; Description = 'Fichier où écrire le plan (plan, facultatif).' }
    [ordered]@{ Name = 'PlanFile'; Type = 'path'; Description = 'Plan produit par plan (apply).' }
    [ordered]@{ Name = 'RunId'; Type = 'string'; Description = 'Identifiant renvoyé par apply (status).' }
    [ordered]@{ Name = 'Simulation'; Type = 'switch'; Description = 'plan et apply : essai à blanc, rien n''est modifié (le plan retient son mode ; apply refuse un plan fait dans l''autre mode).' }
    [ordered]@{ Name = 'Real'; Type = 'switch'; Description = 'plan et apply : mode réel (défaut : Execution.DefaultMode de config.json, comme la fenêtre).' }
)

$script:CliExitCodes = [ordered]@{
    Success    = 0
    Invalid    = 2
    Refused    = 3
    Incomplete = 4
    Internal   = 5
}

# Liste et non table ordonnée : une table [ordered] indexée par un entier renvoie l'élément à cette position.
$script:CliExitMeanings = @(
    @{ Code = 0; Meaning = "Commande réussie. Pour apply : toutes les actions demandées ont un résultat confirmé." }
    @{ Code = 2; Meaning = "Commande, paramètres ou données d'entrée invalides (dont une action prévue mais pas encore disponible)." }
    @{ Code = 3; Meaning = "Exécution refusée avant toute modification : droits insuffisants, prérequis bloquant, plan périmé ou confirmation absente." }
    @{ Code = 4; Meaning = "Exécution incomplète : au moins une action a échoué, est bloquée, se poursuit en arrière-plan ou est à vérifier." }
    @{ Code = 5; Meaning = "Défaillance interne, ou résultat illisible (détail dans le journal et sur stderr)." }
)

# Codes d'erreur (error.code de l'enveloppe) : liste complète, vérifiée par les tests contre le code.
# Ce qu'un agent doit faire est dans le sens : refaire le plan, attendre, ou laisser la main au technicien.
$script:CliErrorCodes = @(
    @{ Code = 'invalidArguments'; Exit = 2; Actions = 'toutes'; Meaning = 'Ligne de commande invalide : action ou format inconnu, paramètre manquant, en trop ou sans objet, -RunId qui n''est pas un GUID, dossier de -OutFile absent.' }
    @{ Code = 'notAvailable'; Exit = 2; Actions = 'toutes'; Meaning = 'Action prévue au contrat mais pas encore disponible dans cette version.' }
    @{ Code = 'invalidRequest'; Exit = 2; Actions = 'plan'; Meaning = 'Demande illisible, trop grosse, mal formée ou refusée (propriété, type ou identifiant inconnu, doublon) : corriger la demande.' }
    @{ Code = 'invalidPlan'; Exit = 2; Actions = 'apply'; Meaning = 'Fichier de plan absent, illisible ou mal formé : refaire plan.' }
    @{ Code = 'unknownRunId'; Exit = 2; Actions = 'status'; Meaning = 'Aucune exécution de ce numéro dans le dossier des journaux de la clé.' }
    @{ Code = 'modeMismatch'; Exit = 3; Actions = 'apply'; Meaning = 'Plan construit dans l''autre mode (Simulation ou Real) : relancer apply dans le mode du plan, ou refaire plan.' }
    @{ Code = 'planExpired'; Exit = 3; Actions = 'apply'; Meaning = 'Plan de plus de 4 heures : refaire inspect puis plan.' }
    @{ Code = 'planRejected'; Exit = 3; Actions = 'apply'; Meaning = 'La demande du plan n''est plus acceptée par le catalogue actuel : refaire inspect puis plan.' }
    @{ Code = 'notAdministrator'; Exit = 3; Actions = 'apply'; Meaning = 'Mode réel sans droits administrateur : console ouverte avec « Exécuter en tant qu''administrateur ».' }
    @{ Code = 'stateUnavailable'; Exit = 3; Actions = 'apply'; Meaning = 'Mode réel : dossier des journaux de la clé non inscriptible (clé en lecture seule), état de l''exécution impossible à écrire.' }
    @{ Code = 'busy'; Exit = 3; Actions = 'apply'; Meaning = 'Une préparation est déjà en cours sur le poste (fenêtre FastPrepare ou autre apply) : attendre sa fin.' }
    @{ Code = 'targetMismatch'; Exit = 3; Actions = 'apply'; Meaning = 'Plan construit pour un autre poste (nom, numéro de série, fabricant ou modèle).' }
    @{ Code = 'planStale'; Exit = 3; Actions = 'apply'; Meaning = 'Le poste, config.json, le catalogue ou les actions ont changé depuis le plan (empreinte différente) : refaire inspect puis plan.' }
    @{ Code = 'blocked'; Exit = 3; Actions = 'apply'; Meaning = 'Plan reconstruit non applicable : une vérification préalable est en échec (motifs dans le message).' }
    @{ Code = 'confirmationUnavailable'; Exit = 3; Actions = 'apply'; Meaning = 'Mode réel sans console interactive du poste (-NonInteractive, entrée redirigée, session SSH) : le technicien lance apply lui-même.' }
    @{ Code = 'confirmationRefused'; Exit = 3; Actions = 'apply'; Meaning = 'Le technicien n''a pas tapé oui : rien n''est lancé.' }
    @{ Code = 'stateUnreadable'; Exit = 5; Actions = 'status'; Meaning = 'État de l''exécution illisible ou incohérent.' }
    @{ Code = 'internal'; Exit = 5; Actions = 'toutes'; Meaning = 'Défaillance interne : détail dans le journal et sur stderr.' }
)

# Capacités par étape (identifiant de StepOrder.ps1). Seules les étapes réellement câblées dans la
# CLI y figurent ; toute autre étape est « unsupported » (à faire depuis la fenêtre).
# export-inventory : action ajoutée d'office par le moteur quand l'inventaire n'a pas été exporté
# au relevé (DEC10 ; la CLI n'exporte rien au relevé), sans champ de demande.
# Étape 3 : les deux sont exécutables (résultat vérifiable, ni assistant, ni session, ni secret).
$script:CliStepSupport = @{
    'export-inventory' = @{ Status = 'executable'; RequestField = $null }
    'install-software' = @{ Status = 'executable'; RequestField = 'installSoftware' }
}

# Durée de validité d'un plan (décision du 06/12) : au-delà, apply demande de refaire le plan.
$script:CliPlanLifetimeHours = 4

function Get-CliPlanLifetime {
    <# Durée de validité d'un plan de la CLI. #>
    [CmdletBinding()]
    [OutputType([TimeSpan])]
    param()
    return [TimeSpan]::FromHours($script:CliPlanLifetimeHours)
}

function Get-CliStepStatus {
    <# Statut CLI d'une étape : plannable, executable, interactionRequired ou unsupported. #>
    [CmdletBinding()]
    [OutputType([string])]
    param([Parameter(Mandatory)][string]$StepId)
    $support = $script:CliStepSupport[$StepId]
    if ($support) { return [string]$support.Status }
    return 'unsupported'
}

$script:CliCapabilityStatuses = [ordered]@{
    plannable           = 'Planifiable par la CLI (plan), exécution non encore câblée.'
    executable          = 'Planifiable et exécutable par la CLI sans assistant.'
    interactionRequired = 'Prise en charge, mais demande une intervention à l''écran pendant l''exécution.'
    unsupported         = 'Pas prise en charge par la CLI dans cette version : utiliser la fenêtre (Lancer.cmd).'
}

function Get-CliExitCode {
    <# Code de sortie par nom : Success 0, Invalid 2, Refused 3, Incomplete 4, Internal 5. #>
    [CmdletBinding()]
    [OutputType([int])]
    param([Parameter(Mandatory)][ValidateSet('Success', 'Invalid', 'Refused', 'Incomplete', 'Internal')][string]$Name)
    return [int]$script:CliExitCodes[$Name]
}

function Get-CliActionDefinition {
    <# Définition d'une action du contrat (casse ignorée) ; $null si l'action est inconnue. #>
    [CmdletBinding()]
    param([AllowEmptyString()][AllowNull()][string]$Name)
    foreach ($definition in $script:CliActions) {
        if ($definition.Name -eq ([string]$Name).Trim()) { return $definition }
    }
    return $null
}

function Get-CliArgumentError {
    <#
        Contrôle de la ligne de commande : action connue, format reconnu, paramètres permis et
        obligatoires pour l'action, aucun argument en trop. Renvoie le message d'erreur, ou $null.
        -Supplied : noms des paramètres fournis (hors Action) ; -Unknown : arguments non reconnus.
    #>
    [CmdletBinding()]
    [OutputType([string])]
    param(
        [AllowEmptyString()][AllowNull()][string]$Action,
        [AllowEmptyString()][AllowNull()][string]$Format,
        [AllowEmptyCollection()][string[]]$Supplied = @(),
        [AllowEmptyCollection()][string[]]$Unknown = @()
    )
    $names = @($script:CliActions | ForEach-Object { $_.Name })
    if (-not ([string]$Action).Trim()) { return ('Paramètre -Action manquant : {0}.' -f ($names -join ', ')) }
    $definition = Get-CliActionDefinition -Name $Action
    if (-not $definition) { return ("Action inconnue : '{0}'. Actions : {1}." -f $Action, ($names -join ', ')) }
    if (@($Unknown).Count -gt 0) { return ('Argument(s) non reconnu(s) : {0}. Voir -Action help.' -f (@($Unknown) -join ' ')) }
    if ($Format -and @('Json', 'Text') -notcontains $Format) { return ("Format inconnu : '{0}' (Json ou Text)." -f $Format) }
    foreach ($name in @($Supplied)) {
        if ($name -eq 'Format') { continue }
        if (@($definition.Parameters) -notcontains $name) { return ("Paramètre -{0} sans objet pour l'action {1}." -f $name, $definition.Name) }
    }
    foreach ($name in @($definition.Required)) {
        if (@($Supplied) -notcontains $name) { return ("Paramètre -{0} obligatoire pour l'action {1}." -f $name, $definition.Name) }
    }
    if (@($Supplied) -contains 'Simulation' -and @($Supplied) -contains 'Real') { return 'Les paramètres -Simulation et -Real sont incompatibles.' }
    return $null
}

function New-CliEnvelope {
    <#
        Enveloppe de toute réponse : { schemaVersion, action, status ('ok' | 'error'), warnings,
        error ($null ou { code, message }), result }. Les champs planId et runId s'ajoutent selon
        l'action. Message d'erreur public uniquement : jamais une exception brute.
    #>
    [CmdletBinding()]
    param(
        [AllowEmptyString()][AllowNull()][string]$Action,
        $Result = $null,
        [AllowEmptyCollection()][string[]]$Warnings = @(),
        [string]$ErrorCode,
        [string]$ErrorMessage,
        # Identifiant du plan (plan) ou de l'exécution (apply, status), ajouté à l'enveloppe.
        [string]$PlanId,
        [string]$RunId
    )
    $errorObject = $null
    if ($ErrorCode) { $errorObject = [ordered]@{ code = $ErrorCode; message = $ErrorMessage } }
    $definition = Get-CliActionDefinition -Name $Action
    $envelope = [ordered]@{
        schemaVersion = $script:CliContractVersion
        action        = $(if ($definition) { $definition.Name } else { [string]$Action })
        status        = $(if ($errorObject) { 'error' } else { 'ok' })
        warnings      = @($Warnings)
        error         = $errorObject
        result        = $Result
    }
    if ($PlanId) { $envelope.planId = $PlanId }
    if ($RunId) { $envelope.runId = $RunId }
    return $envelope
}

function Get-CliCapability {
    <#
        Matrice des capacités : une ligne par étape d'exécution (-Step : objets { Id, Title,
        Section } dans l'ordre d'exécution), avec son statut CLI et le champ de demande qui la pilote.
        N'annonce une capacité que si elle est câblée (table $script:CliStepSupport).
    #>
    [CmdletBinding()]
    param([Parameter(Mandatory)][AllowEmptyCollection()][object[]]$Step)
    $rank = 0
    foreach ($item in @($Step)) {
        $rank++
        $support = $script:CliStepSupport[[string]$item.Id]
        [ordered]@{
            rank         = $rank
            step         = [string]$item.Id
            title        = [string]$item.Title
            section      = [int]$item.Section
            status       = $(if ($support) { $support.Status } else { 'unsupported' })
            requestField = $(if ($support) { $support.RequestField } else { $null })
        }
    }
}

function Get-CliContract {
    <# Document de l'action help : contrat complet, sans lecture du poste ni de la configuration. #>
    [CmdletBinding()]
    param([AllowEmptyCollection()][object[]]$Capability = @())
    $actions = foreach ($definition in $script:CliActions) {
        [ordered]@{
            name                  = $definition.Name
            available             = $definition.Available
            requiresAdministrator = $definition.RequiresAdministrator
            readsMachine          = $definition.ReadsMachine
            parameters            = @($definition.Parameters)
            required              = @($definition.Required)
            description           = $definition.Description
            example               = $definition.Example
        }
    }
    $parameters = foreach ($parameter in $script:CliParameters) {
        [ordered]@{ name = $parameter.Name; type = $parameter.Type; description = $parameter.Description }
    }
    $exitCodes = foreach ($entry in $script:CliExitMeanings) { [ordered]@{ code = [int]$entry.Code; meaning = [string]$entry.Meaning } }
    $errorCodes = foreach ($entry in $script:CliErrorCodes) { [ordered]@{ code = [string]$entry.Code; exitCode = [int]$entry.Exit; actions = [string]$entry.Actions; meaning = [string]$entry.Meaning } }
    $statuses = foreach ($key in $script:CliCapabilityStatuses.Keys) { [ordered]@{ status = $key; meaning = $script:CliCapabilityStatuses[$key] } }
    return [ordered]@{
        contractVersion = $script:CliContractVersion
        entryPoint      = 'FastPrepare.Cli.ps1'
        shell           = 'Windows PowerShell 5.1 (powershell.exe)'
        defaultFormat   = 'Json'
        output          = 'Json : un seul document JSON UTF-8 sur stdout, y compris en cas d''erreur traitée ; diagnostics sur stderr. Text : lecture humaine.'
        envelope        = [ordered]@{
            schemaVersion = 'Version du contrat (entier).'
            action        = 'Action demandée.'
            status        = 'ok ou error : réussite de l''appel, pas du poste (voir result).'
            warnings      = 'Avertissements (liste de textes).'
            error         = 'null, ou { code, message } : message public, jamais une exception brute.'
            result        = 'Données de l''action (null en cas d''erreur).'
            planId        = 'plan : identifiant du plan construit.'
            runId         = 'apply et status : identifiant de l''exécution.'
        }
        actions         = @($actions)
        parameters      = @($parameters)
        exitCodes       = @($exitCodes)
        errorCodes      = @($errorCodes)
        request       = [ordered]@{
            schemaVersion = 1
            fields        = @(
                [ordered]@{ name = 'schemaVersion'; type = 'integer'; required = $true; description = 'Toujours 1.' }
                [ordered]@{ name = 'installSoftware'; type = 'string[]'; required = $false; description = 'Identifiants du catalogue à installer (inspect : result.catalog[].id).' }
            )
            rules         = @(
                'On part d''une sélection vide : un champ absent n''active rien (ni case de la fenêtre, ni logiciel coché par défaut, ni réglage de config.json).'
                'Validation stricte : propriété inconnue, type ou identifiant inconnu, identifiant en double = demande refusée (code 2).'
                'Ni commande libre, ni script, ni argument d''installateur, ni URL : seuls les identifiants du catalogue sont acceptés.'
            )
            example       = [ordered]@{ schemaVersion = 1; installSoftware = @('7-zip', 'mozilla-firefox') }
        }
        capabilityStatuses = @($statuses)
        capabilities    = @($Capability)
    }
}

function Format-CliText {
    <# Rendu lisible (format Text) d'une enveloppe : aide, relevé, ou erreur. #>
    [CmdletBinding()]
    [OutputType([string])]
    param([Parameter(Mandatory)]$Envelope)
    $lines = New-Object System.Collections.Generic.List[string]
    if ($Envelope.error) {
        $lines.Add(('ERREUR ({0}) : {1}' -f $Envelope.error.code, $Envelope.error.message))
    } elseif ($Envelope.action -eq 'help') {
        $contract = $Envelope.result
        $lines.Add(('FastPrepare — interface en ligne de commande (contrat v{0})' -f $contract.contractVersion))
        $lines.Add('')
        $lines.Add('Actions :')
        foreach ($action in @($contract.actions)) {
            $state = if ($action.available) { '' } else { ' [pas encore disponible]' }
            $lines.Add(('  {0}{1} — {2}' -f $action.name, $state, $action.description))
            $lines.Add(('      {0}' -f $action.example))
        }
        $lines.Add('')
        $lines.Add('Paramètres :')
        foreach ($parameter in @($contract.parameters)) { $lines.Add(('  -{0} : {1}' -f $parameter.name, $parameter.description)) }
        $lines.Add('')
        $lines.Add('Codes de sortie :')
        foreach ($code in @($contract.exitCodes)) { $lines.Add(('  {0} : {1}' -f $code.code, $code.meaning)) }
        $lines.Add('')
        $lines.Add('Codes d''erreur (error.code) :')
        foreach ($code in @($contract.errorCodes)) { $lines.Add(('  {0,-24} {1}  {2} — {3}' -f $code.code, $code.exitCode, $code.actions, $code.meaning)) }
        $lines.Add('')
        $lines.Add('Demande v1 (fichier JSON) :')
        foreach ($field in @($contract.request.fields)) { $lines.Add(('  {0} ({1}) : {2}' -f $field.name, $field.type, $field.description)) }
        foreach ($rule in @($contract.request.rules)) { $lines.Add(('  - {0}' -f $rule)) }
    } elseif ($Envelope.action -eq 'inspect') {
        $inspection = $Envelope.result
        $machine = $inspection.machine
        $lines.Add(('Poste : {0} — {1} {2}, N/S {3}' -f $machine.hostName, $machine.manufacturer, $machine.model, $machine.serialNumber))
        $lines.Add(('Système : {0}' -f $machine.os))
        $lines.Add(('Droits administrateur : {0}' -f $(if ($inspection.session.isAdministrator) { 'oui' } else { 'non' })))
        $lines.Add(('Mode d''exécution par défaut : {0}' -f $inspection.session.defaultMode))
        $lines.Add('')
        $lines.Add('Relevé :')
        foreach ($part in @($inspection.parts)) {
            $reason = if ($part.reason) { ' — ' + $part.reason } else { '' }
            $lines.Add(('  {0,-12} {1}{2}' -f $part.status, $part.label, $reason))
        }
        $lines.Add('')
        $lines.Add('Catalogue (demande : installSoftware) :')
        foreach ($entry in @($inspection.catalog)) { $lines.Add(('  {0,-20} {1}' -f $entry.id, $entry.label)) }
        $lines.Add('')
        $lines.Add('Capacités de la CLI :')
        foreach ($capability in @($inspection.capabilities)) { $lines.Add(('  {0:00}. {1,-24} {2}' -f $capability.rank, $capability.step, $capability.status)) }
    } elseif ($Envelope.action -eq 'plan') {
        $plan = $Envelope.result
        $lines.Add(('Plan {0} — poste {1} ({2} {3}, N/S {4}), mode {5}' -f $plan.planId, $plan.target.hostName, $plan.target.manufacturer, $plan.target.model, $plan.target.serialNumber, $plan.mode))
        $lines.Add(('Valable jusqu''au {0} (UTC) — empreinte {1}' -f $plan.expiresAt, $plan.fingerprint))
        $lines.Add('')
        $lines.Add(('Actions ({0}) :' -f @($plan.actions).Count))
        foreach ($action in @($plan.actions)) {
            $lines.Add(('  {0}. [étape {1:00} · {2}] {3} — CLI : {4}' -f $action.index, $action.stepNumber, $action.stepId, $action.target, $action.cliStatus))
        }
        $lines.Add('')
        $lines.Add('Vérifications :')
        foreach ($check in @($plan.checks)) { $lines.Add(('  {0,-8} {1} : {2}' -f $check.status, $check.title, (@($check.lines) -join ' ; '))) }
        $lines.Add('')
        if ($plan.canApply) { $lines.Add('Applicable : oui') }
        else {
            $lines.Add('Applicable : non')
            foreach ($blocker in @($plan.blockers)) { $lines.Add(('  - {0}' -f $blocker)) }
        }
        if ($plan.planFile) { $lines.Add(('Fichier du plan : {0}' -f $plan.planFile)) }
    } elseif (@('apply', 'status') -contains $Envelope.action) {
        $run = $Envelope.result
        $lines.Add(('Exécution {0} — plan {1}, mode {2}, poste {3} (N/S {4})' -f $run.runId, $run.planId, $run.mode, $run.target.hostName, $run.target.serialNumber))
        $lines.Add(('Début {0}{1} (UTC)' -f $run.startedAt, $(if ($run.endedAt) { ', fin ' + $run.endedAt } else { '' })))
        $lines.Add(('État : {0} — {1}' -f $run.runState, $run.note))
        if ($run.outcome) {
            $verdict = if ($run.outcome -eq 'succeeded') { 'toutes les actions ont un résultat confirmé' } else { 'incomplet (échec, lancée sans suivi de fin, à vérifier ou ignorée)' }
            $lines.Add(('Résultat : {0}' -f $verdict))
        }
        $lines.Add('')
        $lines.Add(('Actions ({0}) :' -f @($run.actions).Count))
        foreach ($action in @($run.actions)) {
            $detail = if ($action.detail) { ' — ' + $action.detail } else { '' }
            $lines.Add(('  {0}. {1,-10} {2}{3}' -f $action.index, $action.status, $action.target, $detail))
        }
        $lines.Add('')
        $lines.Add(('Redémarrage nécessaire : {0} (jamais lancé par l''outil)' -f $(if ($run.rebootRequired) { 'oui' } else { 'non' })))
        if ($run.stateFile) { $lines.Add(('État enregistré : {0}' -f $run.stateFile)) }
        if ($run.journal) { $lines.Add(('Journal : {0}' -f $run.journal)) }
        $lines.Add(('Relire : powershell.exe -NoProfile -NonInteractive -File .\FastPrepare.Cli.ps1 -Action status -RunId {0}' -f $run.runId))
    }
    foreach ($warning in @($Envelope.warnings)) { $lines.Add(('ATTENTION : {0}' -f $warning)) }
    return ($lines.ToArray() -join "`r`n")
}
