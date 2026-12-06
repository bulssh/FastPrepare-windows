<#
    Interface en ligne de commande (DEC41) : répartition des actions et projection des résultats
    publics. Le point d'entrée FastPrepare.Cli.ps1 ne fait que lire la ligne de commande, appeler
    Invoke-CliCommand et écrire la réponse ; aucun objet interne n'est sérialisé tel quel (ni
    contexte, ni paramètres d'action, ni exception).
#>

function Invoke-CliCommand {
    <#
        Exécute une action de la CLI. Ne lève jamais d'erreur : renvoie
        { ExitCode, Format, Envelope, Diagnostics } (Diagnostics : lignes pour stderr).
        -Parameter : paramètres fournis (nom → valeur), hors Action et Format.
        -Unknown : arguments non reconnus de la ligne de commande.
        -Progress : appelé avec une ligne de texte pendant apply (avancement, pour stderr).
    #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)][string]$Root,
        [AllowEmptyString()][AllowNull()][string]$Action,
        [AllowEmptyString()][AllowNull()][string]$Format,
        [hashtable]$Parameter = @{},
        [AllowEmptyCollection()][string[]]$Unknown = @(),
        [scriptblock]$Progress
    )

    $diagnostics = New-Object System.Collections.Generic.List[string]
    $outputFormat = if ([string]$Format -eq 'Text') { 'Text' } else { 'Json' }
    $supplied = @($Parameter.Keys | ForEach-Object { [string]$_ })
    if ($Format) { $supplied += 'Format' }

    $argumentError = Get-CliArgumentError -Action $Action -Format $Format -Supplied $supplied -Unknown $Unknown
    if ($argumentError) {
        $diagnostics.Add($argumentError)
        return New-CliOutcome -ExitCode (Get-CliExitCode -Name Invalid) -Format $outputFormat -Diagnostics $diagnostics -Envelope (
            New-CliEnvelope -Action $Action -ErrorCode 'invalidArguments' -ErrorMessage $argumentError)
    }
    $definition = Get-CliActionDefinition -Name $Action
    if (-not $definition.Available) {
        $message = "L'action {0} est prévue par le contrat mais pas encore disponible dans cette version (voir -Action help)." -f $definition.Name
        $diagnostics.Add($message)
        return New-CliOutcome -ExitCode (Get-CliExitCode -Name Invalid) -Format $outputFormat -Diagnostics $diagnostics -Envelope (
            New-CliEnvelope -Action $definition.Name -ErrorCode 'notAvailable' -ErrorMessage $message)
    }

    $context = $null
    # apply et status y déposent leur contexte : le journal reste utilisable en cas de défaillance.
    $holder = @{ Context = $null }
    try {
        switch ($definition.Name) {
            'help' {
                $contract = Get-CliContract -Capability @(Get-CliStepCapability)
                return New-CliOutcome -ExitCode (Get-CliExitCode -Name Success) -Format $outputFormat -Diagnostics $diagnostics -Envelope (
                    New-CliEnvelope -Action 'help' -Result $contract)
            }
            'inspect' {
                $context = New-CliContext -Root $Root -Diagnostics $diagnostics
                Write-RunLog -Log $context.Log -Message 'CLI : inspect (relevé du poste en lecture seule)'
                $snapshot = Get-MachineSnapshot -Context $context
                $inspection = ConvertTo-CliInspection -Snapshot $snapshot -Context $context -IsAdministrator (Test-Administrator)
                Write-RunLog -Log $context.Log -Level OK -Message 'CLI : relevé terminé'
                return New-CliOutcome -ExitCode (Get-CliExitCode -Name Success) -Format $outputFormat -Diagnostics $diagnostics -Envelope (
                    New-CliEnvelope -Action 'inspect' -Result $inspection)
            }
            'plan' {
                $invalid = {
                    param($code, $message)
                    $diagnostics.Add($message)
                    if ($context) { Write-RunLog -Log $context.Log -Level ATTN -Message ('CLI : demande refusée : {0}' -f $message) }
                    New-CliOutcome -ExitCode (Get-CliExitCode -Name Invalid) -Format $outputFormat -Diagnostics $diagnostics -Envelope (
                        New-CliEnvelope -Action 'plan' -ErrorCode $code -ErrorMessage $message)
                }
                $requestFile = Read-CliInputFile -Path ([string]$Parameter.RequestFile) -Label 'Demande'
                if ($requestFile.Error) { return (& $invalid 'invalidRequest' $requestFile.Error) }
                $outPath = $null
                if ($Parameter.ContainsKey('OutFile')) {
                    $outPath = Resolve-CliPath -Path ([string]$Parameter.OutFile)
                    $folder = if ($outPath) { Split-Path -Parent $outPath } else { $null }
                    if (-not $outPath -or -not $folder -or -not (Test-Path -LiteralPath $folder -PathType Container)) {
                        return (& $invalid 'invalidArguments' ("-OutFile : dossier introuvable ({0})." -f $Parameter.OutFile))
                    }
                }

                $context = New-CliContext -Root $Root -Diagnostics $diagnostics -RequestedMode (Get-CliRequestedMode -Parameter $Parameter)
                Write-RunLog -Log $context.Log -Message ('CLI : plan (demande {0})' -f $requestFile.Path)
                $parsed = ConvertFrom-CliRequestText -Text $requestFile.Text -Catalog @($context.SoftwareCatalog)
                if (@($parsed.Errors).Count -gt 0) { return (& $invalid 'invalidRequest' ('Demande refusée : ' + (@($parsed.Errors) -join ' ; '))) }

                $snapshot = Get-MachineSnapshot -Context $context
                $document = New-CliPlanDocument -Request $parsed.Request -Snapshot $snapshot -Context $context -Root $Root
                if ($outPath) {
                    $json = ConvertTo-Json -InputObject $document -Depth 12
                    [System.IO.File]::WriteAllText($outPath, $json + "`r`n", (New-Object System.Text.UTF8Encoding($false)))
                    $document.planFile = $outPath
                    $diagnostics.Add(('Plan écrit : {0}' -f $outPath))
                }
                Write-RunLog -Log $context.Log -Level $(if ($document.canApply) { 'OK' } else { 'ATTN' }) -Message (
                    'CLI : plan {0} : {1} action(s), applicable : {2}{3}' -f $document.planId, @($document.actions).Count, $(if ($document.canApply) { 'oui' } else { 'non' }),
                    $(if ($outPath) { ', écrit dans ' + $outPath } else { '' }))
                foreach ($blocker in @($document.blockers)) { Write-RunLog -Log $context.Log -Level ATTN -Message ('CLI : blocage : {0}' -f $blocker) }
                return New-CliOutcome -ExitCode (Get-CliExitCode -Name Success) -Format $outputFormat -Diagnostics $diagnostics -Envelope (
                    New-CliEnvelope -Action 'plan' -Result $document -Warnings @($document.warnings) -PlanId $document.planId)
            }
            'apply' {
                return (Invoke-CliApply -Root $Root -Parameter $Parameter -Format $outputFormat -Diagnostics $diagnostics -Progress $Progress -Holder $holder)
            }
            'status' {
                return (Invoke-CliStatus -Root $Root -Parameter $Parameter -Format $outputFormat -Diagnostics $diagnostics -Holder $holder)
            }
        }
    } catch {
        # Détail au journal et sur stderr ; la réponse ne porte qu'un message public.
        if (-not $context -and $holder.Context) { $context = $holder.Context }
        $detail = $_.Exception.Message
        $diagnostics.Add(('Défaillance interne : {0}' -f $detail))
        if ($context) { Write-RunLog -Log $context.Log -Level ERREUR -Message ('CLI : défaillance interne ({0}) : {1}' -f $definition.Name, $detail) }
        $public = if ($context) { 'Défaillance interne : détail dans le journal ({0}) et sur stderr.' -f $context.Log.FilePath } else { 'Défaillance interne : détail sur stderr.' }
        return New-CliOutcome -ExitCode (Get-CliExitCode -Name Internal) -Format $outputFormat -Diagnostics $diagnostics -Envelope (
            New-CliEnvelope -Action $definition.Name -ErrorCode 'internal' -ErrorMessage $public)
    }
}

function New-CliOutcome {
    param([int]$ExitCode, [string]$Format, $Envelope, $Diagnostics)
    return [pscustomobject]@{
        PSTypeName  = 'FastPrepare.CliOutcome'
        ExitCode    = $ExitCode
        Format      = $Format
        Envelope    = $Envelope
        Diagnostics = @($Diagnostics.ToArray())
    }
}

function New-CliContext {
    <#
        Contexte de la CLI : config.json et catalogue de la clé, journal habituel sur la clé
        (décision du 06/12 : la CLI écrit son journal comme la fenêtre). Les avertissements de la
        configuration vont au journal.
    #>
    param([Parameter(Mandatory)][string]$Root, $Diagnostics, [string]$RequestedMode)
    $loaded = Read-AppConfig -Path (Join-Path $Root 'config.json')
    $arguments = @{ Root = $Root; Config = $loaded.Config }
    if ($RequestedMode) { $arguments.RequestedMode = $RequestedMode }
    $context = New-AppContext @arguments
    foreach ($warning in @($loaded.Warnings)) { Write-RunLog -Log $context.Log -Level ATTN -Message "Configuration : $warning" }
    if ($null -ne $Diagnostics) { $Diagnostics.Add(('Journal : {0}' -f $context.Log.FilePath)) }
    return $context
}

function Get-CliStepCapability {
    <# Matrice des capacités, d'après l'ordre d'exécution et le registre des étapes. #>
    $steps = foreach ($id in (Get-StepOrder)) {
        $step = Get-RegisteredStep -Id $id
        [pscustomobject]@{ Id = $step.Id; Title = $step.Title; Section = $step.Section }
    }
    return @(Get-CliCapability -Step @($steps))
}

function ConvertTo-CliInspection {
    <#
        Projection publique du relevé (action inspect) : champs choisis un à un. Ni adresses MAC, ni
        chemins de profils, ni commandes de désinstallation, ni URL du catalogue.
        Chaque partie : status 'available', 'partial' ou 'unknown', avec un motif public.
    #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)]$Snapshot,
        [Parameter(Mandatory)]$Context,
        [bool]$IsAdministrator
    )
    $rightsHint = if ($IsAdministrator) { 'détail dans le journal' } else { 'droits administrateur probablement requis : relancer depuis une console administrateur' }
    $parts = New-Object System.Collections.Generic.List[object]
    $recorded = @()
    if ($Snapshot.PSObject.Properties['Parts']) { $recorded = @($Snapshot.Parts) }
    foreach ($part in $recorded) {
        $status = 'available'
        $reason = $null
        if (-not $part.Available) {
            $status = 'unknown'
            $reason = 'lecture impossible ({0})' -f $rightsHint
        } elseif ($part.Id -eq 'bitlocker' -and -not $Snapshot.BitLocker.Available) {
            $status = 'unknown'
            $reason = 'état BitLocker non lisible ({0})' -f $rightsHint
        } elseif ($part.Id -eq 'identity' -and -not ([string]$Snapshot.Identity.Serial).Trim()) {
            $status = 'partial'
            $reason = 'numéro de série non lu'
        } elseif ($part.Id -eq 'wingetSource' -and -not $Snapshot.WingetSourceReady) {
            $status = 'partial'
            $reason = 'source winget inutilisable en l''état : les installations winget échoueraient (aucune réparation au relevé)'
        }
        $parts.Add([ordered]@{ id = [string]$part.Id; label = [string]$part.Name; status = $status; reason = $reason })
    }
    if (-not $Snapshot.WingetAvailable -and -not @($recorded | Where-Object { $_.Id -eq 'wingetSource' })) {
        $parts.Add([ordered]@{ id = 'wingetSource'; label = 'source winget'; status = 'unknown'; reason = 'winget absent : il serait réenregistré avant une installation' })
    }

    $bitLocker = Format-BitLockerState -Available ([bool]$Snapshot.BitLocker.Available) -ConversionStatus $Snapshot.BitLocker.ConversionStatus -ProtectionStatus $Snapshot.BitLocker.ProtectionStatus -Reason $null
    $catalog = foreach ($entry in @($Context.SoftwareCatalog)) {
        [ordered]@{
            id          = [string]$entry.Id
            label       = [string]$entry.Label
            installType = [string]$entry.Install.Type
            requestField = 'installSoftware'
        }
    }
    return [ordered]@{
        machine      = [ordered]@{
            hostName     = [string]$Snapshot.Identity.HostName
            manufacturer = [string]$Snapshot.Identity.Manufacturer
            model        = [string]$Snapshot.Identity.Model
            serialNumber = [string]$Snapshot.Identity.Serial
            os           = [string]$Snapshot.Identity.OsLabel
        }
        session      = [ordered]@{
            isAdministrator = $IsAdministrator
            # Mode que prendrait apply sans -Simulation ni -Real (même règle que la fenêtre).
            defaultMode     = [string]$Context.Mode
        }
        parts        = @($parts.ToArray())
        winget       = [ordered]@{ available = [bool]$Snapshot.WingetAvailable; sourceReady = [bool]$Snapshot.WingetSourceReady }
        bitLocker    = [ordered]@{ readable = [bool]$Snapshot.BitLocker.Available; state = $bitLocker.Text }
        counts       = [ordered]@{
            installedSoftware = @($Snapshot.Software).Count
            removableAccounts = @($Snapshot.LocalAccounts.Removable).Count
            startupApps       = @($Snapshot.StartupApps).Count
        }
        catalog      = @($catalog)
        capabilities = @(Get-CliStepCapability)
    }
}

# Taille maximale d'un fichier lu par la CLI (demande, plan) : 64 Kio suffisent largement.
$script:CliMaxInputBytes = 65536

function Resolve-CliPath {
    <# Chemin complet, relatif au dossier courant de PowerShell ; $null si le chemin est inutilisable. #>
    param([string]$Path)
    if (-not ([string]$Path).Trim()) { return $null }
    try { return $ExecutionContext.SessionState.Path.GetUnresolvedProviderPathFromPSPath($Path) } catch { return $null }
}

function Read-CliInputFile {
    <#
        Lit un fichier d'entrée de la CLI : existence, taille bornée, UTF-8 valide (BOM accepté).
        Renvoie { Path, Text, Error } ; Error = message public si le fichier est inutilisable.
    #>
    param([string]$Path, [string]$Label)
    $full = Resolve-CliPath -Path $Path
    $fail = { param($message) [pscustomobject]@{ Path = $full; Text = $null; Error = $message } }
    if (-not $full -or -not (Test-Path -LiteralPath $full -PathType Leaf)) { return (& $fail ('{0} : fichier introuvable ({1}).' -f $Label, $Path)) }
    $length = (Get-Item -LiteralPath $full).Length
    if ($length -gt $script:CliMaxInputBytes) { return (& $fail ('{0} : fichier trop volumineux ({1} octets, {2} au plus).' -f $Label, $length, $script:CliMaxInputBytes)) }
    try {
        $bytes = [System.IO.File]::ReadAllBytes($full)
        $offset = if ($bytes.Length -ge 3 -and $bytes[0] -eq 0xEF -and $bytes[1] -eq 0xBB -and $bytes[2] -eq 0xBF) { 3 } else { 0 }
        $text = (New-Object System.Text.UTF8Encoding($false, $true)).GetString($bytes, $offset, $bytes.Length - $offset)
    } catch {
        return (& $fail ('{0} : fichier illisible (UTF-8 attendu).' -f $Label))
    }
    return [pscustomobject]@{ Path = $full; Text = $text; Error = $null }
}

function Get-CliRequestedMode {
    <# Mode demandé sur la ligne de commande (-Simulation, -Real), sinon $null (règle de la fenêtre). #>
    param([hashtable]$Parameter)
    if ($Parameter.ContainsKey('Simulation') -and $Parameter.Simulation) { return 'Simulation' }
    if ($Parameter.ContainsKey('Real') -and $Parameter.Real) { return 'Real' }
    return $null
}

function Get-CliActionTarget {
    <#
        Cible publique d'une action : construite à partir de champs choisis, jamais à partir du
        libellé interne (qui peut citer une commande ou une URL).
        Renvoie { Target, Prerequisites }.
    #>
    param([Parameter(Mandatory)]$Action, [Parameter(Mandatory)]$Step)
    $kind = if ($Action.Parameters -and $Action.Parameters.ContainsKey('Kind')) { [string]$Action.Parameters.Kind } else { '' }
    switch ($kind) {
        'InstallSoftware' {
            $software = $Action.Parameters.Software
            $type = [string]$software.Install.Type
            $how = if ($type -eq 'winget') { 'winget' } else { 'téléchargement direct' }
            $prerequisites = if ($type -eq 'winget') { @('internet', 'winget') } else { @('internet') }
            return [pscustomobject]@{ Target = ('{0} ({1})' -f $software.Label, $how); SoftwareId = [string]$software.Id; Prerequisites = $prerequisites }
        }
        'ExportInventory' {
            return [pscustomobject]@{ Target = 'Inventaire N/S + MAC (dossier des journaux)'; SoftwareId = $null; Prerequisites = @('dossier des journaux accessible en écriture') }
        }
        default { return [pscustomobject]@{ Target = [string]$Step.Title; SoftwareId = $null; Prerequisites = @() } }
    }
}

function Get-CliPlanCheck {
    <#
        Vérifications de la page Vérifications pour la sélection, en lecture seule et en délai borné
        (Invoke-PreflightCheck). La source winget n'est pas sondée une seconde fois : son état vient
        du relevé. Renvoie des { id, title, status ('ok' | 'warning' | 'error'), lines }.
    #>
    param([Parameter(Mandatory)]$Selection, [Parameter(Mandatory)]$Snapshot, [Parameter(Mandatory)]$Context)
    foreach ($check in @(Get-PreflightCheck -Selection $Selection -Context $Context)) {
        if ($check.Id -eq 'winget') {
            if (-not $Snapshot.WingetAvailable) { $status = 'warning'; $lines = @('winget introuvable : il sera réenregistré avant les installations') }
            elseif (-not $Snapshot.WingetSourceReady) { $status = 'warning'; $lines = @('source winget inutilisable en l''état : réparée avant les installations (DEC21)') }
            else { $status = 'ok'; $lines = @('Source winget accessible (relevé)') }
        } else {
            $result = Invoke-PreflightCheck -Check $check -Context $Context
            $status = switch ([string]$result.Status) { 'Ok' { 'ok' } 'Warning' { 'warning' } default { 'error' } }
            $lines = @(@($result.Lines) | ForEach-Object { [string]$_.Text })
        }
        [ordered]@{ id = [string]$check.Id; title = [string]$check.Title; status = $status; lines = @($lines) }
    }
}

function New-CliPlanDocument {
    <#
        Plan de la CLI (action plan) : demande normalisée, poste visé, mode, actions du moteur
        (New-ExecutionPlan, même plan que la fenêtre), vérifications, blocages, empreinte.
        Bloquent : une action que la CLI ne sait pas exécuter, une action indisponible en mode réel,
        une vérification en échec (décision du 06/12). Une vérification à surveiller avertit.
        Empreinte : contrat, mode, poste, demande, config.json, entrées du catalogue demandées et
        actions ; jamais planId, dates, chemin du journal ni résultats des vérifications (volatils).
    #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)]$Request,
        [Parameter(Mandatory)]$Snapshot,
        [Parameter(Mandatory)]$Context,
        [Parameter(Mandatory)][string]$Root
    )
    return (New-CliExecutionPlan -Request $Request -Snapshot $Snapshot -Context $Context -Root $Root).Document
}

function New-CliExecutionPlan {
    <#
        Construit le plan de la CLI : { ExecutionPlan (plan du moteur, seul exécuté par apply),
        Document (projection publique, voir New-CliPlanDocument) }.
    #>
    param(
        [Parameter(Mandatory)]$Request,
        [Parameter(Mandatory)]$Snapshot,
        [Parameter(Mandatory)]$Context,
        [Parameter(Mandatory)][string]$Root
    )
    $selection = ConvertTo-CliSelection -Request $Request
    $plan = New-ExecutionPlan -Selection $selection -Snapshot $Snapshot -Context $Context
    $mode = [string]$Context.Mode

    $actions = foreach ($action in @($plan.Actions)) {
        $step = Get-RegisteredStep -Id $action.StepId
        $target = Get-CliActionTarget -Action $action -Step $step
        [ordered]@{
            index                = [int]$action.Index
            stepId               = [string]$action.StepId
            stepNumber           = [int]$action.StepNumber
            section              = [int]$action.Section
            title                = [string]$step.Title
            target               = $target.Target
            softwareId           = $target.SoftwareId
            prerequisites        = @($target.Prerequisites)
            requiresIntervention = [bool]$action.Interactive
            realModeAvailable    = [bool]$action.RealModeAvailable
            cliStatus            = (Get-CliStepStatus -StepId $action.StepId)
        }
    }
    $actions = @($actions)
    $checks = @(Get-CliPlanCheck -Selection $selection -Snapshot $Snapshot -Context $Context)

    $blockers = New-Object System.Collections.Generic.List[string]
    $warnings = New-Object System.Collections.Generic.List[string]
    foreach ($group in @($actions | Where-Object { $_.cliStatus -ne 'executable' } | Group-Object -Property { $_.stepId })) {
        $first = $group.Group[0]
        $blockers.Add(("Étape {0} ({1}) : exécution par la CLI pas encore disponible (statut {2}), {3} action(s)." -f $first.stepId, $first.title, $first.cliStatus, $group.Count))
    }
    if ($mode -eq 'Real') {
        foreach ($action in @($actions | Where-Object { -not $_.realModeAvailable })) {
            $blockers.Add(("Action {0} ({1}) : pas disponible en mode réel dans cette version." -f $action.index, $action.target))
        }
    }
    foreach ($check in $checks) {
        if ($check.status -eq 'error') { $blockers.Add(("Vérification « {0} » en échec : {1}" -f $check.title, (@($check.lines) -join ' ; '))) }
        elseif ($check.status -eq 'warning') { $warnings.Add(("Vérification « {0} » : {1}" -f $check.title, (@($check.lines) -join ' ; '))) }
    }
    foreach ($warning in @($plan.Warnings)) { $warnings.Add([string]$warning) }

    $target = [ordered]@{
        hostName     = [string]$Snapshot.Identity.HostName
        manufacturer = [string]$Snapshot.Identity.Manufacturer
        model        = [string]$Snapshot.Identity.Model
        serialNumber = [string]$Snapshot.Identity.Serial
    }
    $configPath = Join-Path $Root 'config.json'
    $configHash = if (Test-Path -LiteralPath $configPath -PathType Leaf) { (Get-FileHash -LiteralPath $configPath -Algorithm SHA256).Hash.ToLowerInvariant() } else { '' }
    $software = @(@($Context.SoftwareCatalog) | Where-Object { @($Request.installSoftware) -ccontains [string]$_.Id })
    $contractVersion = (Get-CliContract).contractVersion
    $fingerprint = Get-CliFingerprint -Element ([ordered]@{
            contractVersion = $contractVersion
            mode            = $mode
            target          = $target
            request         = $Request
            configSha256    = $configHash
            software        = @($software)
            actions         = @($actions | ForEach-Object { [ordered]@{ stepId = $_.stepId; stepNumber = $_.stepNumber; target = $_.target; softwareId = $_.softwareId; requiresIntervention = $_.requiresIntervention } })
        })

    $created = (Get-Date).ToUniversalTime()
    $document = [ordered]@{
        kind             = 'FastPrepare.CliPlan'
        contractVersion  = $contractVersion
        planId           = [guid]::NewGuid().ToString()
        createdAt        = $created.ToString('yyyy-MM-ddTHH:mm:ssZ')
        expiresAt        = $created.Add((Get-CliPlanLifetime)).ToString('yyyy-MM-ddTHH:mm:ssZ')
        mode             = $mode
        target           = $target
        request          = $Request
        actions          = $actions
        checks           = $checks
        blockers         = @($blockers.ToArray())
        canApply         = ($blockers.Count -eq 0)
        warnings         = @($warnings.ToArray())
        fingerprint      = $fingerprint
        fingerprintScope = @('contractVersion', 'mode', 'target', 'request', 'configSha256', 'software', 'actions')
        planFile         = $null
    }
    return [pscustomobject]@{ ExecutionPlan = $plan; Document = $document }
}

function Get-CliNow {
    <# Date courante UTC au format de la CLI. #>
    return (Get-Date).ToUniversalTime().ToString('yyyy-MM-ddTHH:mm:ssZ')
}

function Invoke-CliApply {
    <#
        Action apply. Le plan fourni est une entrée non fiable : sa demande est revalidée avec le
        catalogue courant, le poste est relevé de nouveau et le plan reconstruit par le moteur ;
        seul ce plan reconstruit est confirmé puis exécuté. Tout refus a lieu avant la moindre
        modification (code 3). Mode réel : droits administrateur, dossier des journaux de la clé
        inscriptible, verrou commun avec la fenêtre, confirmation dans la console du technicien.
        L'état est écrit sur la clé (logs\cli\<runId>.json) avant l'exécution, au début et à la fin
        de chaque action, puis à la fin. Jamais de redémarrage automatique.
    #>
    param(
        [Parameter(Mandatory)][string]$Root,
        [hashtable]$Parameter,
        [string]$Format,
        $Diagnostics,
        [scriptblock]$Progress,
        [hashtable]$Holder
    )
    $planId = $null
    $warnings = New-Object System.Collections.Generic.List[string]
    $stop = {
        param($exitName, $code, $message)
        $Diagnostics.Add($message)
        if ($Holder.Context) { Write-RunLog -Log $Holder.Context.Log -Level ATTN -Message ('CLI : apply refusé ({0}) : {1}' -f $code, $message) }
        New-CliOutcome -ExitCode (Get-CliExitCode -Name $exitName) -Format $Format -Diagnostics $Diagnostics -Envelope (
            New-CliEnvelope -Action 'apply' -ErrorCode $code -ErrorMessage $message -Warnings @($warnings.ToArray()) -PlanId $planId)
    }

    $planFile = Read-CliInputFile -Path ([string]$Parameter.PlanFile) -Label 'Plan'
    if ($planFile.Error) { return (& $stop 'Invalid' 'invalidPlan' $planFile.Error) }
    $parsedPlan = ConvertFrom-CliPlanText -Text $planFile.Text
    if (@($parsedPlan.Errors).Count -gt 0) { return (& $stop 'Invalid' 'invalidPlan' ('Plan refusé : ' + (@($parsedPlan.Errors) -join ' ; '))) }
    $plan = $parsedPlan.Plan
    $planId = $plan.PlanId

    $context = New-CliContext -Root $Root -Diagnostics $Diagnostics -RequestedMode (Get-CliRequestedMode -Parameter $Parameter)
    $Holder.Context = $context
    $real = ($context.Mode -eq 'Real')
    Write-RunLog -Log $context.Log -Message ('CLI : apply du plan {0} ({1}), mode {2}' -f $planId, $planFile.Path, $context.Mode)

    $refusal = Get-CliApplyRefusal -Plan $plan -Mode ([string]$context.Mode) -Now (Get-Date)
    if ($refusal) { return (& $stop 'Refused' $refusal.Code $refusal.Message) }
    $request = ConvertFrom-CliRequestText -Text $plan.RequestText -Catalog @($context.SoftwareCatalog)
    if (@($request.Errors).Count -gt 0) {
        return (& $stop 'Refused' 'planRejected' ('Demande du plan refusée avec le catalogue actuel : {0} : refaire le plan.' -f (@($request.Errors) -join ' ; ')))
    }

    $lock = $null
    if ($real) {
        if (-not (Test-Administrator)) {
            return (& $stop 'Refused' 'notAdministrator' 'Mode réel : droits administrateur requis (console ouverte avec « Exécuter en tant qu''administrateur »). Rien n''est lancé.')
        }
        if ($context.Log.IsFallback) {
            return (& $stop 'Refused' 'stateUnavailable' ('Dossier des journaux de la clé non inscriptible ({0}) : l''état de l''exécution ne peut pas y être écrit. Rien n''est lancé.' -f $context.Log.RequestedFolder))
        }
        $lock = Enter-PreparationLock
        if (-not $lock.Acquired) {
            return (& $stop 'Refused' 'busy' 'Une préparation est déjà en cours sur ce poste (fenêtre FastPrepare ou autre apply) : attendre sa fin. Rien n''est lancé.')
        }
        if ($lock.Abandoned) {
            $message = 'Verrou de préparation repris : une préparation précédente s''est arrêtée sans le rendre (arrêt brutal).'
            $warnings.Add($message)
            Write-RunLog -Log $context.Log -Level ATTN -Message ('CLI : ' + $message)
        }
    }
    try {
        $snapshot = Get-MachineSnapshot -Context $context
        $built = New-CliExecutionPlan -Request $request.Request -Snapshot $snapshot -Context $context -Root $Root
        $fresh = $built.Document
        $refusal = Get-CliApplyRefusal -Plan $plan -Mode ([string]$context.Mode) -Now (Get-Date) -Fresh $fresh
        if ($refusal) { return (& $stop 'Refused' $refusal.Code $refusal.Message) }
        foreach ($warning in @($fresh.warnings)) { $warnings.Add([string]$warning) }

        if ($real) {
            if (-not (Test-CliInteractiveConsole)) {
                return (& $stop 'Refused' 'confirmationUnavailable' 'Mode réel : la confirmation du technicien demande une console interactive (apply sans -NonInteractive, entrée et sortie d''erreur non redirigées). Rien n''est lancé.')
            }
            # Numéro et échéance du fichier relu par le technicien (le plan reconstruit a la même empreinte).
            $fresh['planId'] = $planId
            $fresh['expiresAt'] = $plan.ExpiresAt.ToString('yyyy-MM-ddTHH:mm:ssZ')
            $shown = Format-CliText -Envelope (New-CliEnvelope -Action 'plan' -Result $fresh -Warnings @($fresh.warnings))
            $prompt = "`r`n{0}`r`n`r`nPlan du fichier, revérifié sur ce poste à l'instant. Mode réel, aucun redémarrage automatique.`r`nTaper oui pour lancer (toute autre réponse annule) : " -f $shown
            Write-RunLog -Log $context.Log -Message ('CLI : confirmation demandée au technicien ({0} action(s))' -f @($fresh.actions).Count)
            $answer = Read-CliConfirmation -Prompt $prompt
            if (([string]$answer).Trim() -ne 'oui') { return (& $stop 'Refused' 'confirmationRefused' 'Confirmation refusée par le technicien : rien n''est lancé.') }
            Write-RunLog -Log $context.Log -Level OK -Message 'CLI : plan confirmé par le technicien dans sa console'
        }

        $runId = [guid]::NewGuid().ToString()
        $statePath = Join-Path (Join-Path $context.Log.Folder 'cli') ($runId + '.json')
        $state = New-CliRunState -RunId $runId -PlanId $planId -Document $fresh -Context $context -StatePath $statePath
        try {
            Save-CliRunState -State $state -Path $statePath
        } catch {
            return (& $stop 'Refused' 'stateUnavailable' ('État de l''exécution impossible à écrire sur la clé ({0}) : rien n''est lancé.' -f $_.Exception.Message))
        }
        $Diagnostics.Add(('Exécution {0} : état dans {1}' -f $runId, $statePath))
        Write-RunLog -Log $context.Log -Message ('CLI : exécution {0}, état dans {1}' -f $runId, $statePath)

        $tracker = @{ State = $state; Path = $statePath; Progress = $Progress; Total = @($state.actions).Count }
        $null = Invoke-ExecutionPlan -Plan $built.ExecutionPlan -Context $context -OnActionEvent {
            param($eventName, $eventAction, $eventResult)
            Update-CliRunAction -Tracker $tracker -Name $eventName -Action $eventAction -Result $eventResult
        }

        $statuses = @($state.actions | ForEach-Object { [string]$_.status })
        $state.runState = 'completed'
        $state.outcome = Get-CliRunVerdict -Status $statuses
        $state.endedAt = Get-CliNow
        $state.updatedAt = $state.endedAt
        $state.counts = Get-CliRunCount -Status $statuses
        $state.rebootRequired = [bool](@($state.actions | Where-Object { $_.rebootRequired }).Count)
        Save-CliRunState -State $state -Path $statePath
        Write-RunLog -Log $context.Log -Level $(if ($state.outcome -eq 'succeeded') { 'OK' } else { 'ATTN' }) -Message ('CLI : exécution {0} terminée : {1}' -f $runId, $state.outcome)

        $result = ConvertTo-CliRunResult -State $state -RunState 'completed' -Note 'Exécution terminée.' -StateFile $statePath
        $exitName = if ($state.outcome -eq 'succeeded') { 'Success' } else { 'Incomplete' }
        return New-CliOutcome -ExitCode (Get-CliExitCode -Name $exitName) -Format $Format -Diagnostics $Diagnostics -Envelope (
            New-CliEnvelope -Action 'apply' -Result $result -Warnings @($warnings.ToArray()) -PlanId $planId -RunId $runId)
    } finally {
        if ($lock) { Exit-PreparationLock -Lock $lock }
    }
}

function New-CliRunState {
    <# État initial d'une exécution : toutes les actions du plan reconstruit en attente (pending). #>
    param($RunId, $PlanId, $Document, $Context, $StatePath)
    $identity = Get-CurrentProcessIdentity
    $now = Get-CliNow
    $actions = foreach ($action in @($Document.actions)) {
        [ordered]@{
            index          = [int]$action.index
            stepId         = [string]$action.stepId
            target         = [string]$action.target
            softwareId     = $action.softwareId
            status         = 'pending'
            startedAt      = $null
            endedAt        = $null
            rebootRequired = $false
            detail         = $null
        }
    }
    $actions = @($actions)
    return [ordered]@{
        kind            = 'FastPrepare.CliRun'
        contractVersion = $Document.contractVersion
        runId           = $RunId
        planId          = $PlanId
        fingerprint     = $Document.fingerprint
        mode            = [string]$Context.Mode
        target          = $Document.target
        runState        = 'running'
        outcome         = $null
        startedAt       = $now
        updatedAt       = $now
        endedAt         = $null
        actions         = $actions
        counts          = (Get-CliRunCount -Status @($actions | ForEach-Object { $_.status }))
        rebootRequired  = $false
        # Jamais lancé par l'outil : le redémarrage reste à faire à la main.
        rebootStarted   = $false
        journal         = [string]$Context.Log.FilePath
        process         = [ordered]@{ id = $identity.Id; startTicks = $identity.StartTicks }
    }
}

function Save-CliRunState {
    <# Écrit l'état d'une exécution (JSON) sur la clé. #>
    param([Parameter(Mandatory)]$State, [Parameter(Mandatory)][string]$Path)
    Write-CliStateFile -Path $Path -Text ((ConvertTo-Json -InputObject $State -Depth 8) + "`r`n")
}

function Update-CliRunAction {
    <# Suivi d'une action (début ou fin) : état mis à jour, écrit sur la clé, avancement publié. #>
    param([hashtable]$Tracker, [string]$Name, $Action, $Result)
    $entry = @($Tracker.State.actions | Where-Object { $_.index -eq [int]$Action.Index }) | Select-Object -First 1
    if ($null -eq $entry) { return }
    $now = Get-CliNow
    if ($Name -eq 'start') {
        $entry.status = 'running'
        $entry.startedAt = $now
        $line = 'Action {0}/{1} : {2}…' -f $entry.index, $Tracker.Total, $entry.target
    } else {
        $entry.status = ConvertTo-CliActionStatus -Outcome ([string]$Result.Outcome)
        $entry.endedAt = $now
        $entry.rebootRequired = [bool]$Result.RebootRequired
        $entry.detail = switch ($entry.status) {
            'launched' { 'lancée, se poursuit en arrière-plan : fin non vérifiée par l''outil' }
            { @('failed', 'review', 'skipped') -contains $_ } { Protect-CliPublicText -Text ([string]$Result.Error) }
            default { $null }
        }
        $line = 'Action {0}/{1} : {2}{3}' -f $entry.index, $Tracker.Total, $entry.status, $(if ($entry.detail) { ' — ' + $entry.detail } else { '' })
    }
    $Tracker.State.updatedAt = $now
    $Tracker.State.counts = Get-CliRunCount -Status @($Tracker.State.actions | ForEach-Object { [string]$_.status })
    Save-CliRunState -State $Tracker.State -Path $Tracker.Path
    if ($Tracker.Progress) { & $Tracker.Progress $line }
}

function ConvertTo-CliRunResult {
    <#
        Projection publique d'un état d'exécution (apply, status) : sans l'identité du processus.
        Exécution interrompue ou de fin inconnue : l'action en cours passe en unknown.
    #>
    param([Parameter(Mandatory)]$State, [string]$RunState, [string]$Note, [string]$StateFile)
    $openEnded = @('interrupted', 'unknown') -contains $RunState
    $actions = foreach ($action in @($State.actions)) {
        $status = [string]$action.status
        if ($openEnded -and $status -eq 'running') { $status = 'unknown' }
        [ordered]@{
            index          = [int]$action.index
            stepId         = [string]$action.stepId
            target         = [string]$action.target
            softwareId     = $action.softwareId
            status         = $status
            startedAt      = $action.startedAt
            endedAt        = $action.endedAt
            rebootRequired = [bool]$action.rebootRequired
            detail         = $action.detail
        }
    }
    $actions = @($actions)
    return [ordered]@{
        runId          = [string]$State.runId
        planId         = [string]$State.planId
        mode           = [string]$State.mode
        target         = [ordered]@{
            hostName     = [string]$State.target.hostName
            manufacturer = [string]$State.target.manufacturer
            model        = [string]$State.target.model
            serialNumber = [string]$State.target.serialNumber
        }
        runState       = $RunState
        note           = $Note
        outcome        = $State.outcome
        startedAt      = $State.startedAt
        updatedAt      = $State.updatedAt
        endedAt        = $State.endedAt
        actions        = $actions
        counts         = (Get-CliRunCount -Status @($actions | ForEach-Object { $_.status }))
        rebootRequired = [bool]$State.rebootRequired -or [bool](@($actions | Where-Object { $_.rebootRequired }).Count)
        rebootStarted  = $false
        journal        = [string]$State.journal
        stateFile      = $StateFile
    }
}

function Invoke-CliStatus {
    <#
        Action status : relit l'état d'une exécution sur la clé (dossier des journaux, sous-dossier
        cli) et dit si elle est terminée, en cours, interrompue ou de fin inconnue. Seul un GUID est
        accepté comme -RunId : aucun autre fichier ne peut être lu par ce biais.
    #>
    param(
        [Parameter(Mandatory)][string]$Root,
        [hashtable]$Parameter,
        [string]$Format,
        $Diagnostics,
        [hashtable]$Holder
    )
    $runId = ([string]$Parameter.RunId).Trim()
    $fail = {
        param($exitName, $code, $message)
        $Diagnostics.Add($message)
        if ($Holder.Context) { Write-RunLog -Log $Holder.Context.Log -Level ATTN -Message ('CLI : status : {0}' -f $message) }
        New-CliOutcome -ExitCode (Get-CliExitCode -Name $exitName) -Format $Format -Diagnostics $Diagnostics -Envelope (
            New-CliEnvelope -Action 'status' -ErrorCode $code -ErrorMessage $message -RunId $(if (Test-CliRunId -RunId $runId) { $runId } else { $null }))
    }
    if (-not (Test-CliRunId -RunId $runId)) { return (& $fail 'Invalid' 'invalidArguments' '-RunId : identifiant d''exécution attendu (GUID renvoyé par apply).') }

    $context = New-CliContext -Root $Root -Diagnostics $Diagnostics
    $Holder.Context = $context
    Write-RunLog -Log $context.Log -Message ('CLI : status de l''exécution {0}' -f $runId)

    $folders = @(@($context.Log.RequestedFolder, $context.Log.Folder) | Where-Object { $_ } | Select-Object -Unique)
    $path = $null
    $text = $null
    foreach ($folder in $folders) {
        $candidate = Join-Path (Join-Path $folder 'cli') ($runId + '.json')
        try {
            $text = Read-CliStateFile -Path $candidate
        } catch {
            return (& $fail 'Internal' 'stateUnreadable' ('État de l''exécution illisible ({0}).' -f $candidate))
        }
        if ($null -ne $text) { $path = $candidate; break }
    }
    if ($null -eq $text) { return (& $fail 'Invalid' 'unknownRunId' ('Aucune exécution {0} dans le dossier des journaux ({1}).' -f $runId, ($folders -join ', '))) }

    $state = $null
    try { $state = ConvertFrom-Json -InputObject $text -ErrorAction Stop } catch { $state = $null }
    if (-not $state -or [string]$state.kind -cne 'FastPrepare.CliRun' -or [string]$state.runId -ne $runId) {
        return (& $fail 'Internal' 'stateUnreadable' ('État de l''exécution illisible ou incohérent ({0}).' -f $path))
    }
    $alive = $null
    if ([string]$state.runState -eq 'running' -and $state.process) {
        $alive = Test-ProcessIdentity -Id ([int]$state.process.id) -StartTicks ([long]$state.process.startTicks)
    }
    $resolved = Resolve-CliRunState -RecordedState ([string]$state.runState) -ProcessAlive $alive
    $result = ConvertTo-CliRunResult -State $state -RunState $resolved.RunState -Note $resolved.Note -StateFile $path
    Write-RunLog -Log $context.Log -Message ('CLI : exécution {0} : {1}' -f $runId, $resolved.RunState)
    return New-CliOutcome -ExitCode (Get-CliExitCode -Name Success) -Format $Format -Diagnostics $Diagnostics -Envelope (
        New-CliEnvelope -Action 'status' -Result $result -PlanId ([string]$state.planId) -RunId $runId)
}