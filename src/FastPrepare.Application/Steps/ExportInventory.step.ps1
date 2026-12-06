<#
    Étape 1 — Relevé et export des N/S et MAC (section 10).
    L'inventaire est exporté au démarrage (décision DEC10) : l'étape ne produit une action que
    si cet export a échoué (clé momentanément inaccessible, par exemple).
#>

Register-Step -Id 'export-inventory' -Section 10 -Title 'Export de l''inventaire N/S + MAC' -Plan {
    param($Selection, $Snapshot, $Context)
    $export = $Snapshot.InventoryExport
    if ($export -and $export.Path) { return }
    # Relevé sans export (CLI : rien n'est écrit au relevé) ou export en échec au démarrage (fenêtre).
    $label = if ($null -eq $export) { 'Inventaire N/S + MAC : export dans le dossier des journaux' } else { 'Inventaire N/S + MAC : nouvel essai d''export (échec au démarrage)' }
    New-StepAction -Label $label -Parameters @{
        Kind          = 'ExportInventory'
        Identity      = $Snapshot.Identity
        InventoryText = [string]$Snapshot.InventoryText
    }
} -Invoke {
    param($Action, $Context)
    $inventory = [pscustomobject]@{ Identity = $Action.Parameters.Identity; InventoryText = $Action.Parameters.InventoryText }
    $export = Export-MachineInventory -Snapshot $inventory -Context $Context
    if ($export.Error) { throw "export de l'inventaire impossible : $($export.Error)" }
}
