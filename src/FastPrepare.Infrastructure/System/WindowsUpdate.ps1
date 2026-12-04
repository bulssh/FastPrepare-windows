<#
    Windows Update (cahier des charges, section 7) : une passe complète par l'API Windows Update
    Agent (Microsoft.Update.Session) — recherche, téléchargement, installation. Jamais de
    redémarrage : le besoin est seulement signalé.
    La session COM est injectable (-Session) : la logique se teste sans toucher au vrai service.
#>

# Codes de résultat de l'API (OperationResultCode).
$script:WuResultCodes = @{ 0 = 'non démarré'; 1 = 'en cours'; 2 = 'réussi'; 3 = 'réussi avec erreurs'; 4 = 'échec'; 5 = 'interrompu' }

# Sens des codes d'erreur (HResult) d'une mise à jour, traduits de la référence Microsoft
# « Windows Update error reference » et des codes d'erreur système ; jamais devinés (DEC29).
# Clé : code hexadécimal en majuscules.
$script:WuErrorMessages = @{
    '0x80240016' = 'une autre installation est en cours ou un redémarrage obligatoire est en attente' # WU_E_INSTALL_NOT_ALLOWED
    '0x80242014' = 'l''opération d''après redémarrage de la mise à jour est encore en attente'          # WU_E_UH_POSTREBOOTSTILLPENDING
    '0x80070BC9' = 'redémarrage nécessaire pour annuler les modifications'                            # ERROR_FAIL_REBOOT_REQUIRED
    '0x8024200B' = 'l''installateur de la mise à jour a échoué'                                       # WU_E_UH_INSTALLERFAILURE
    '0x80242017' = 'la pile de maintenance doit d''abord être mise à jour'                            # WU_E_UH_NEW_SERVICING_STACK_REQUIRED
    '0x80240022' = 'échec pour toutes les mises à jour'                                               # WU_E_ALL_UPDATES_FAILED
    '0x8024001E' = 'service ou système en cours d''arrêt'                                             # WU_E_SERVICE_STOP
    '0x8024001F' = 'connexion réseau indisponible'                                                    # WU_E_NO_CONNECTION
}
# Échecs documentés comme « redémarrage requis d'abord » : à reprendre après le redémarrage final,
# sans mettre l'étape en échec (décision du 04/12, préparation réelle du 02/12).
$script:WuRebootFirstCodes = @('0x80240016', '0x80242014', '0x80070BC9')

function Format-WuErrorCode {
    <# « 0x80240016 (sens) » à partir du HResult d'une mise à jour ; sens omis s'il n'est pas documenté. #>
    param([int64]$HResult)
    $hex = '0x{0:X8}' -f ([int64]$HResult -band [int64]4294967295)
    $meaning = $script:WuErrorMessages[$hex]
    if ($meaning) { return ('{0} ({1})' -f $hex, $meaning) }
    return $hex
}

function Invoke-WindowsUpdatePass {
    <#
        Recherche les mises à jour non installées et non masquées, accepte leurs contrats, télécharge
        puis installe en mode silencieux forcé (ForceQuiet), journalise chaque mise à jour.
        Aucune mise à jour n'est écartée d'office : constaté sur poste réel, les pilotes se déclarent
        souvent « peut demander une saisie » (CanRequestUserInput) alors qu'ils s'installent sans
        intervention ; une mise à jour qui exigerait vraiment une saisie échoue et est signalée.
        Renvoie { Found, Installed, Partial (titres « réussi avec erreurs »), Deferred (titres à reprendre
        après redémarrage, avec leur code), Failed (titres, avec leur code), RebootRequired, Remaining }.
        Remaining : mises à jour encore disponibles après la passe (une seule passe, question QO3).
    #>
    [CmdletBinding()]
    param(
        $Session,
        [string]$Criteria = 'IsInstalled=0 and IsHidden=0',
        $Log
    )
    if (-not $Session) { $Session = New-Object -ComObject 'Microsoft.Update.Session' }
    $Session.ClientApplicationID = 'FastPrepare'

    $result = [pscustomobject]@{ Found = 0; Installed = 0; Partial = @(); Deferred = @(); Failed = @(); RebootRequired = $false; Remaining = 0 }

    Write-WuLog -Log $Log -Message 'Windows Update : recherche des mises à jour…'
    $updates = @(Get-WuUpdate -Session $Session -Criteria $Criteria)
    $result.Found = $updates.Count
    if ($updates.Count -eq 0) {
        Write-WuLog -Log $Log -Message 'Windows Update : aucune mise à jour disponible'
        return $result
    }

    $toInstall = New-UpdateCollection
    foreach ($update in $updates) {
        if (-not $update.EulaAccepted) { $update.AcceptEula() }
        [void]$toInstall.Add($update)
    }
    if ($toInstall.Count -eq 0) { return $result }

    Write-WuLog -Log $Log -Message ('Windows Update : téléchargement de {0} mise(s) à jour…' -f $toInstall.Count)
    $downloader = $Session.CreateUpdateDownloader()
    $downloader.Updates = $toInstall
    [void]$downloader.Download()

    $downloaded = New-UpdateCollection
    foreach ($update in $toInstall) {
        if ($update.IsDownloaded) { [void]$downloaded.Add($update) }
        else {
            $result.Failed += [string]$update.Title
            Write-WuLog -Log $Log -Level ERREUR -Message ('Windows Update : téléchargement impossible : {0}' -f $update.Title)
        }
    }

    if ($downloaded.Count -gt 0) {
        Write-WuLog -Log $Log -Message ('Windows Update : installation de {0} mise(s) à jour…' -f $downloaded.Count)
        $installer = $Session.CreateUpdateInstaller()
        # Aucune fenêtre ni invite pendant l'installation (IUpdateInstaller2).
        if ($installer.PSObject.Properties['ForceQuiet']) { $installer.ForceQuiet = $true }
        if ($installer.PSObject.Properties['AllowSourcePrompts']) { $installer.AllowSourcePrompts = $false }
        $installer.Updates = $downloaded
        $installation = $installer.Install()
        $index = 0
        foreach ($update in $downloaded) {
            $updateResult = $installation.GetUpdateResult($index)
            $code = [int]$updateResult.ResultCode
            $meaning = $script:WuResultCodes[$code]
            # Code d'erreur et redémarrage propres à chaque mise à jour (IUpdateInstallationResult).
            $hresult = if ($updateResult.PSObject.Properties['HResult']) { [int64]$updateResult.HResult } else { 0 }
            $needsReboot = [bool]($updateResult.PSObject.Properties['RebootRequired'] -and $updateResult.RebootRequired)
            $errorText = if ($hresult -ne 0) { Format-WuErrorCode -HResult $hresult } else { '' }
            $hex = '0x{0:X8}' -f ($hresult -band [int64]4294967295)
            if ($code -eq 2) {
                $result.Installed++
                $state = if ($needsReboot) { 'réussi, redémarrage nécessaire' } else { $meaning }
                Write-WuLog -Log $Log -Level OK -Message ('Windows Update : {0} ({1})' -f $update.Title, $state)
            } elseif ($code -eq 3) {
                # « Réussi avec erreurs » : installée en partie, jamais comptée comme réussie (audit BUG-013).
                $result.Partial += [string]$update.Title
                Write-WuLog -Log $Log -Level ATTN -Message ('Windows Update : {0} — {1}{2}' -f $update.Title, $meaning, $(if ($errorText) { ' ' + $errorText } else { '' }))
            } elseif ($hresult -ne 0 -and $script:WuRebootFirstCodes -contains $hex) {
                # Un redémarrage est d'abord nécessaire (souvent des pilotes après une mise à jour de
                # fonctionnalité) : à reprendre après le redémarrage final, pas un échec (décision du 04/12).
                $result.Deferred += ('{0} ({1})' -f $update.Title, $hex)
                Write-WuLog -Log $Log -Level ATTN -Message ('Windows Update : {0} — à reprendre après le redémarrage final : {1}' -f $update.Title, $errorText)
            } else {
                $result.Failed += $(if ($errorText) { '{0} ({1})' -f $update.Title, $hex } else { [string]$update.Title })
                Write-WuLog -Log $Log -Level ERREUR -Message ('Windows Update : {0} — {1}{2}' -f $update.Title, $meaning, $(if ($errorText) { ' ' + $errorText } else { '' }))
            }
            $index++
        }
        $result.RebootRequired = [bool]$installation.RebootRequired
    }

    $result.Remaining = @(Get-WuUpdate -Session $Session -Criteria $Criteria).Count
    return $result
}

function Get-WuUpdate {
    <# Mises à jour correspondant au critère (énumération de la collection COM). #>
    param($Session, [string]$Criteria)
    $searcher = $Session.CreateUpdateSearcher()
    $search = $searcher.Search($Criteria)
    foreach ($update in $search.Updates) { $update }
}

function New-UpdateCollection {
    <#
        Collection de mises à jour de l'API (remplacée par une liste dans les tests).
        -NoEnumerate : sinon PowerShell énumère la collection COM, et une collection vide devient $null.
    #>
    Write-Output -NoEnumerate -InputObject (New-Object -ComObject 'Microsoft.Update.UpdateColl')
}

function Write-WuLog {
    param($Log, [string]$Message, [string]$Level = 'INFO')
    if ($Log) { Write-RunLog -Log $Log -Level $Level -Message $Message }
}
