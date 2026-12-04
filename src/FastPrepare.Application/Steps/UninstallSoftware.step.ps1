<#
    Étape 5 — Désinstallation des logiciels cochés (section 2).
    Silencieux d'abord, assistants en dernier dans l'étape (Get-UninstallOrder, FastPrepare.Core) ;
    les assistants sont ensuite placés en tête de toute l'exécution (DEC39, New-ExecutionPlan).
    Juste avant chaque désinstallation, l'entrée est relue : une action précédente (Office, Teams,
    OneDrive, un autre désinstalleur) peut déjà avoir retiré le logiciel (journaux réels du 02/12).
#>

Register-Step -Id 'uninstall-software' -Section 2 -Title 'Désinstallation des logiciels' -Plan {
    param($Selection, $Snapshot, $Context)
    foreach ($app in (Get-UninstallOrder -Software @($Selection.Software.Items))) {
        # Une seule action par logiciel : ce que retire la tuile « Applications Microsoft » n'est
        # jamais désinstallé ici (sélection venue d'un profil ou d'un ancien relevé).
        $managedBy = if ($app.PSObject.Properties['ManagedBy'] -and $app.ManagedBy) { [string]$app.ManagedBy } else { Get-SoftwareManagedBy -Name ([string]$app.Name) -Command ([string]$app.Command) }
        if ($managedBy) {
            New-PlanWarning -Message ("{0} : retiré par la case « {1} » de la tuile Applications Microsoft, pas par la liste des logiciels." -f $app.Name, $managedBy)
            continue
        }
        $parameters = @{
            Kind      = 'Uninstall'
            Name      = [string]$app.Name
            Version   = [string]$app.Version
            Method    = [string]$app.Method
            Command   = [string]$app.Command
            Silent    = [bool]$app.Silent
            UserScope = [bool]($app.PSObject.Properties['UserScope'] -and $app.UserScope)
        }
        if (-not $app.Command) {
            New-PlanWarning -Message ("{0} : aucune commande de désinstallation connue, à retirer à la main." -f $app.Name)
            continue
        }
        if ($app.Silent) {
            New-StepAction -Label ('Désinstallation silencieuse ({0}) : {1} → {2}' -f $app.Method, $app.Name, $app.Command) -Parameters $parameters
        } else {
            New-StepAction -Label ('Désinstallation avec assistant : {0} → {1}' -f $app.Name, $app.Command) -Parameters $parameters -Interactive
        }
    }
} -Invoke {
    param($Action, $Context)
    $p = $Action.Parameters
    $log = $Context.Log
    # Déjà retiré (par une action précédente ou à la main) : rien à lancer.
    if (-not (Test-UninstallEntryPresent -DisplayName $p.Name -DisplayVersion $p.Version)) {
        Write-RunLog -Log $log -Message ('{0} : déjà désinstallé par une action précédente' -f $p.Name)
        return
    }
    if (-not $p.Silent) {
        $scope = if ($p.UserScope) { ' (logiciel installé pour une seule session : désinstallation lancée fenêtre visible, à surveiller)' } else { '' }
        Write-RunLog -Log $log -Level ATTN -Message ("Assistant de désinstallation de {0}{1} : suivez-le à l'écran, l'outil attend sa fermeture." -f $p.Name, $scope)
    }
    $result = Invoke-UninstallCommand -Command $p.Command -Interactive:(-not $p.Silent) -Log $log
    if ($result.MissingPath) {
        # Entrée orpheline : à vérifier, ni réussite ni échec (décision du 04/12).
        return [pscustomobject]@{ Review = ('{0} : entrée orpheline, programme de désinstallation introuvable ({1}) ; à retirer depuis Paramètres › Applications' -f $p.Name, $result.MissingPath) }
    }
    if ($result.ExitCode -eq 1605) {
        # msiexec 1605 : produit non inscrit pour ce compte. Entrée disparue = déjà retiré ;
        # entrée encore là = installé pour un autre utilisateur ou entrée orpheline. Pas d'attente.
        if (Test-UninstallEntryPresent -DisplayName $p.Name -DisplayVersion $p.Version) {
            return [pscustomobject]@{ Review = ('{0} : produit non inscrit pour ce compte (msiexec 1605), entrée toujours présente : installé pour un autre utilisateur ou entrée orpheline ; à vérifier dans Paramètres › Applications' -f $p.Name) }
        }
        Write-RunLog -Log $log -Message ('{0} : déjà désinstallé (msiexec 1605)' -f $p.Name)
        return
    }
    # Certains désinstalleurs (NSIS) rendent la main avant d'avoir fini : on vérifie la disparition.
    if (-not (Wait-UninstallEntryRemoval -DisplayName $p.Name -DisplayVersion $p.Version -TimeoutSeconds 120)) {
        throw 'toujours présent dans la liste des programmes après la désinstallation (assistant annulé ?)'
    }
    [pscustomobject]@{ RebootRequired = $result.RebootRequired }
}
