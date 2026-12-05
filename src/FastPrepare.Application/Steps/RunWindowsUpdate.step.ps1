<#
    Étape 12 — Windows Update, une passe complète (section 7). Jamais de redémarrage automatique.
#>

Register-Step -Id 'run-windows-update' -Section 7 -Title 'Windows Update' -Plan {
    param($Selection, $Snapshot, $Context)
    if (-not $Selection.Updates.WindowsUpdate) { return }
    New-StepAction -Label 'Windows Update : recherche, téléchargement et installation (API Microsoft.Update.Session)' -Parameters @{ Kind = 'WindowsUpdate' }
} -Invoke {
    param($Action, $Context)
    $log = $Context.Log
    $pass = Invoke-WindowsUpdatePass -Log $log
    if ($pass.Remaining -gt 0) {
        # Une seule passe (cahier, question QO3) : on signale sans relancer.
        Write-RunLog -Log $log -Level ATTN -Message ('Windows Update : {0} mise(s) à jour encore disponible(s) après cette passe (relancer Windows Update après redémarrage)' -f $pass.Remaining)
    }
    # À reprendre après le redémarrage final (code documenté « redémarrage requis d'abord ») : pas un échec.
    $deferred = if ($pass.PSObject.Properties['Deferred']) { @($pass.Deferred) } else { @() }
    if ($deferred.Count -gt 0) {
        Write-RunLog -Log $log -Level ATTN -Message ('Windows Update : {0} mise(s) à jour à reprendre après le redémarrage final : {1}' -f $deferred.Count, ($deferred -join ' ; '))
    }
    $rebootRequired = [bool]$pass.RebootRequired -or $deferred.Count -gt 0
    $problems = @()
    if (@($pass.Failed).Count -gt 0) { $problems += ('{0} en échec : {1}' -f @($pass.Failed).Count, (@($pass.Failed) -join ' ; ')) }
    if (@($pass.Partial).Count -gt 0) { $problems += ('{0} installée(s) avec erreurs : {1}' -f @($pass.Partial).Count, (@($pass.Partial) -join ' ; ')) }
    if ($problems.Count -gt 0) {
        # Le redémarrage demandé par les mises à jour installées reste au bilan (audit BUG-013).
        throw (New-StepFailure -RebootRequired:$rebootRequired -Message ('Windows Update, {0} réussie(s) sur {1} trouvée(s) ; {2}' -f $pass.Installed, $pass.Found, ($problems -join ' ; ')))
    }
    Write-RunLog -Log $log -Message ('Windows Update : {0} installée(s) sur {1} trouvée(s)' -f $pass.Installed, $pass.Found)
    [pscustomobject]@{ RebootRequired = $rebootRequired }
}
