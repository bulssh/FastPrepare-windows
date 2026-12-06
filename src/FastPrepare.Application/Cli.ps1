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
    #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)][string]$Root,
        [AllowEmptyString()][AllowNull()][string]$Action,
        [AllowEmptyString()][AllowNull()][string]$Format,
        [hashtable]$Parameter = @{},
        [AllowEmptyCollection()][string[]]$Unknown = @()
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
        }
    } catch {
        # Détail au journal et sur stderr ; la réponse ne porte qu'un message public.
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
    param([Parameter(Mandatory)][string]$Root, $Diagnostics)
    $loaded = Read-AppConfig -Path (Join-Path $Root 'config.json')
    $context = New-AppContext -Root $Root -Config $loaded.Config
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
