<#
    Étape 18 — Applications au démarrage désactivées (point C2, DEC40).
    Comme le Gestionnaire des tâches : seule la valeur StartupApproved est écrite ; la valeur Run
    et le raccourci du dossier Démarrage restent en place (réactivables depuis Windows).
#>

Register-Step -Id 'disable-startup-apps' -Section 2 -Title 'Applications au démarrage' -Plan {
    param($Selection, $Snapshot, $Context)
    foreach ($app in @($Selection.StartupApps.Items)) {
        if ($null -eq $app) { continue }
        if (-not $app.Enabled) { continue }
        New-StepAction -Label ('Démarrage : désactiver {0} (StartupApproved, rien n''est supprimé)' -f (Format-StartupAppLabel -App $app)) -Parameters @{
            Kind        = 'DisableStartupApp'
            Name        = [string]$app.Name
            ApprovedKey = [string]$app.ApprovedKey
            ValueName   = [string]$app.ValueName
        }
    }
} -Invoke {
    param($Action, $Context)
    $p = $Action.Parameters
    $result = Disable-StartupApp -ApprovedKey $p.ApprovedKey -ValueName $p.ValueName
    if (-not $result.Changed) { Write-RunLog -Log $Context.Log -Message ('{0} : déjà désactivée au démarrage' -f $p.Name) }
}