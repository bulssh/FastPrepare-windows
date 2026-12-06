<#
    Exécution par la CLI (DEC41, étape 3) : lecture d'un plan fourni à apply (entrée non fiable),
    motifs de refus avant toute modification, état des actions et verdict d'une exécution, lecture
    de l'état par status. Fonctions pures : fichiers, horloge et processus sont lus par les autres
    couches et passés en paramètres.
#>

# Résultats du moteur (Invoke-ExecutionPlan) → état public d'une action.
$script:CliActionStatuses = @{
    Simulated = 'simulated'
    Succeeded = 'succeeded'
    Launched  = 'launched'
    Review    = 'review'
    Failed    = 'failed'
    Skipped   = 'skipped'
}

# Format des dates de la CLI (UTC).
$script:CliDateFormat = 'yyyy-MM-ddTHH:mm:ssZ'

function Test-CliRunId {
    <# Vrai si -RunId a la forme d'un identifiant d'exécution (GUID) : rien d'autre n'est cherché sur la clé. #>
    [CmdletBinding()]
    [OutputType([bool])]
    param([AllowEmptyString()][AllowNull()][string]$RunId)
    return ([string]$RunId -match '^[0-9a-fA-F]{8}-([0-9a-fA-F]{4}-){3}[0-9a-fA-F]{12}$')
}

function ConvertFrom-CliDate {
    <# Date de la CLI (yyyy-MM-ddTHH:mm:ssZ) → DateTime UTC ; $null si le texte n'a pas ce format. #>
    [CmdletBinding()]
    param([AllowEmptyString()][AllowNull()][string]$Text)
    $parsed = [DateTime]::MinValue
    $styles = [System.Globalization.DateTimeStyles]::AdjustToUniversal -bor [System.Globalization.DateTimeStyles]::AssumeUniversal
    if ([DateTime]::TryParseExact([string]$Text, $script:CliDateFormat, [System.Globalization.CultureInfo]::InvariantCulture, $styles, [ref]$parsed)) { return $parsed }
    return $null
}

function ConvertFrom-CliPlanText {
    <#
        Lit le texte d'un plan soumis à apply. Le fichier est une entrée non fiable : seuls les
        champs qui servent à le comparer au plan reconstruit sont repris (identifiant, expiration,
        mode, poste, demande, empreinte) ; ses actions ne sont jamais exécutées telles quelles.
        Renvoie { Plan, Errors } ; Plan = { PlanId, ExpiresAt, Mode, Target, RequestText,
        Fingerprint }, ou $null si Errors n'est pas vide.
    #>
    [CmdletBinding()]
    param([Parameter(Mandatory)][AllowEmptyString()][string]$Text)
    $errors = New-Object System.Collections.Generic.List[string]
    $result = { param($plan) [pscustomobject]@{ Plan = $(if ($errors.Count -eq 0) { $plan } else { $null }); Errors = $errors.ToArray() } }

    if (-not $Text.Trim()) { $errors.Add('Plan vide.'); return (& $result $null) }
    try {
        $document = ConvertFrom-Json -InputObject $Text -ErrorAction Stop
    } catch {
        $errors.Add('Plan illisible : JSON invalide.')
        return (& $result $null)
    }
    if ($document -isnot [System.Management.Automation.PSCustomObject]) {
        $errors.Add('Le plan doit être un objet JSON produit par -Action plan -OutFile.')
        return (& $result $null)
    }
    foreach ($key in @(Get-JsonDuplicateKey -Text $Text)) { $errors.Add(("Champ '{0}' écrit deux fois : plan ambigu." -f $key)) }
    $names = @($document.PSObject.Properties | ForEach-Object { $_.Name })
    $read = { param($name) if ($names | Where-Object { $_ -ceq $name }) { $document.$name } else { $null } }

    if ([string](& $read 'kind') -cne 'FastPrepare.CliPlan') {
        $errors.Add('Ce fichier n''est pas un plan FastPrepare (kind FastPrepare.CliPlan attendu) : le produire avec -Action plan -OutFile.')
        return (& $result $null)
    }
    $version = & $read 'contractVersion'
    if (-not ($version -is [int] -or $version -is [long]) -or [long]$version -ne $script:CliContractVersion) {
        $errors.Add(('Plan : contrat v{0} attendu, reçu « {1} » : refaire le plan avec cette version de l''outil.' -f $script:CliContractVersion, $version))
    }
    $planId = [string](& $read 'planId')
    $guid = [guid]::Empty
    if (-not [guid]::TryParse($planId, [ref]$guid)) { $errors.Add('Plan : planId absent ou invalide.') }
    $expiresAt = ConvertFrom-CliDate -Text ([string](& $read 'expiresAt'))
    if (-not $expiresAt) { $errors.Add(('Plan : expiresAt absent ou invalide ({0} attendu).' -f $script:CliDateFormat)) }
    $mode = [string](& $read 'mode')
    if (@('Simulation', 'Real') -cnotcontains $mode) { $errors.Add('Plan : mode absent ou invalide (Simulation ou Real).') }
    $fingerprint = [string](& $read 'fingerprint')
    if ($fingerprint -cnotmatch '^[0-9a-f]{64}$') { $errors.Add('Plan : empreinte absente ou invalide.') }
    $target = & $read 'target'
    if ($target -isnot [System.Management.Automation.PSCustomObject]) { $errors.Add('Plan : poste visé (target) absent.') }
    $request = & $read 'request'
    if ($request -isnot [System.Management.Automation.PSCustomObject]) { $errors.Add('Plan : demande (request) absente.') }
    if ($errors.Count -gt 0) { return (& $result $null) }

    return (& $result ([pscustomobject]@{
                PlanId      = $planId
                ExpiresAt   = $expiresAt
                Mode        = $mode
                Target      = [pscustomobject]@{
                    hostName     = [string]$target.hostName
                    manufacturer = [string]$target.manufacturer
                    model        = [string]$target.model
                    serialNumber = [string]$target.serialNumber
                }
                # La demande du plan est revalidée par ConvertFrom-CliRequestText avec le catalogue courant.
                RequestText = (ConvertTo-Json -InputObject $request -Depth 6 -Compress)
                Fingerprint = $fingerprint
            }))
}

function Get-CliApplyRefusal {
    <#
        Motif de refus d'apply avant toute modification, ou $null. Sans -Fresh : contrôles du
        fichier seul (mode, expiration). Avec -Fresh (plan reconstruit sur un relevé frais) :
        poste, empreinte (poste, configuration, catalogue, actions), blocages.
        Renvoie { Code, Message, Blockers }.
    #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)]$Plan,
        [Parameter(Mandatory)][string]$Mode,
        [Parameter(Mandatory)][DateTime]$Now,
        $Fresh
    )
    $refuse = { param($code, $message, $blockers) [pscustomobject]@{ Code = $code; Message = $message; Blockers = @($blockers) } }
    if ($Plan.Mode -cne $Mode) {
        return (& $refuse 'modeMismatch' ("Plan construit en mode {0}, apply lancé en mode {1} : relancer apply dans le mode du plan (-{0}) ou refaire le plan." -f $Plan.Mode, $Mode) @())
    }
    if ($Now.ToUniversalTime() -gt $Plan.ExpiresAt) {
        return (& $refuse 'planExpired' ("Plan expiré depuis le {0} (UTC) : refaire inspect puis plan." -f $Plan.ExpiresAt.ToString($script:CliDateFormat)) @())
    }
    if ($null -eq $Fresh) { return $null }

    foreach ($field in 'hostName', 'serialNumber', 'manufacturer', 'model') {
        if ([string]$Plan.Target.$field -cne [string]$Fresh.target.$field) {
            return (& $refuse 'targetMismatch' ("Plan construit pour un autre poste ({0} : « {1} » dans le plan, « {2} » sur ce poste) : refaire le plan sur ce poste." -f $field, $Plan.Target.$field, $Fresh.target.$field) @())
        }
    }
    if ($Plan.Fingerprint -cne [string]$Fresh.fingerprint) {
        return (& $refuse 'planStale' 'Le poste, config.json, le catalogue ou les actions ont changé depuis le plan (empreinte différente) : refaire inspect puis plan.' @())
    }
    if (-not $Fresh.canApply) {
        return (& $refuse 'blocked' ('Plan non applicable : {0}' -f (@($Fresh.blockers) -join ' ; ')) @($Fresh.blockers))
    }
    return $null
}

function ConvertTo-CliActionStatus {
    <# Résultat du moteur (Succeeded, Failed…) → état public (succeeded, failed…) ; unknown sinon. #>
    [CmdletBinding()]
    [OutputType([string])]
    param([AllowEmptyString()][AllowNull()][string]$Outcome)
    if ($Outcome -and $script:CliActionStatuses.ContainsKey($Outcome)) { return $script:CliActionStatuses[$Outcome] }
    return 'unknown'
}

function Get-CliRunVerdict {
    <#
        Verdict d'une exécution terminée : succeeded si chaque action a un résultat confirmé
        (succeeded, ou simulated en simulation), sinon incomplete (échec, lancée sans suivi de fin,
        à vérifier, ignorée ou inconnue). Code de sortie : 0 ou 4.
    #>
    [CmdletBinding()]
    [OutputType([string])]
    param([AllowEmptyCollection()][string[]]$Status = @())
    foreach ($item in @($Status)) {
        if (@('succeeded', 'simulated') -cnotcontains $item) { return 'incomplete' }
    }
    return 'succeeded'
}

function Get-CliRunCount {
    <# Nombre d'actions par état (succeeded, failed, launched, review, skipped, simulated, pending, running, unknown). #>
    [CmdletBinding()]
    param([AllowEmptyCollection()][string[]]$Status = @())
    $counts = [ordered]@{}
    foreach ($name in 'succeeded', 'failed', 'launched', 'review', 'skipped', 'simulated', 'pending', 'running', 'unknown') {
        $counts[$name] = @(@($Status) | Where-Object { $_ -ceq $name }).Count
    }
    return $counts
}

function Resolve-CliRunState {
    <#
        État d'une exécution relue par status. -RecordedState : runState écrit (running ou
        completed) ; -ProcessAlive : le processus qui l'a écrite tourne encore ($true), est arrêté
        ($false) ou ne peut pas être vérifié ($null).
        Renvoie { RunState ('completed' | 'running' | 'interrupted' | 'unknown'), Note }.
        Un processus arrêté sans état final = interrompue : l'action en cours a une fin inconnue.
    #>
    [CmdletBinding()]
    param(
        [AllowEmptyString()][AllowNull()][string]$RecordedState,
        [AllowNull()]$ProcessAlive
    )
    $verify = 'Avant de relancer : vérifier l''état réel du poste (Programmes et fonctionnalités, journal de l''exécution), puis refaire inspect et plan.'
    if ($RecordedState -ceq 'completed') { return [pscustomobject]@{ RunState = 'completed'; Note = 'Exécution terminée.' } }
    if ($RecordedState -cne 'running') { return [pscustomobject]@{ RunState = 'unknown'; Note = ('État enregistré illisible. ' + $verify) } }
    if ($ProcessAlive -eq $true) { return [pscustomobject]@{ RunState = 'running'; Note = 'Exécution en cours : relire status plus tard.' } }
    if ($ProcessAlive -eq $false) {
        return [pscustomobject]@{ RunState = 'interrupted'; Note = ('Exécution interrompue (processus arrêté sans état final) : l''action en cours a une fin inconnue. ' + $verify) }
    }
    return [pscustomobject]@{ RunState = 'unknown'; Note = ('Fin inconnue : le processus de l''exécution ne peut pas être vérifié. ' + $verify) }
}

function Protect-CliPublicText {
    <# Texte d'erreur rendu public : liens masqués (un message d'échec peut citer une URL d'installateur). #>
    [CmdletBinding()]
    [OutputType([string])]
    param([AllowEmptyString()][AllowNull()][string]$Text)
    if (-not $Text) { return $Text }
    return ($Text -replace '(?i)\b(https?|ftp)://\S+', '[lien masqué]')
}
