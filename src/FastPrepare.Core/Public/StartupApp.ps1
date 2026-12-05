<#
    Applications au démarrage (point C2, décembre 2026), comme l'onglet « Applications de
    démarrage » du Gestionnaire des tâches. Windows garde l'état activé / désactivé de chaque
    entrée dans une valeur binaire des clés « StartupApproved » : premier octet pair (02, 06)
    = activée, impair (03, 07) = désactivée, suivi de l'heure de la désactivation (FILETIME).
    Valeur absente = activée. Désactiver = écrire cette valeur, sans rien supprimer (DEC40).
    Fonctions pures.
#>

function Test-StartupApprovedEnabled {
    <# Vrai si l'entrée est activée d'après sa valeur StartupApproved (absente ou vide = activée). #>
    [CmdletBinding()]
    [OutputType([bool])]
    param([AllowNull()][AllowEmptyCollection()][byte[]]$Value)
    if ($null -eq $Value -or $Value.Length -eq 0) { return $true }
    return (($Value[0] -band 1) -eq 0)
}

function New-StartupApprovedDisabledValue {
    <# Valeur « désactivée » écrite par le Gestionnaire des tâches : 03 00 00 00 puis l'heure (FILETIME, UTC). #>
    [CmdletBinding()]
    [OutputType([byte[]])]
    param([Parameter(Mandatory)][datetime]$Now)
    $value = New-Object byte[] 12
    $value[0] = 3
    [System.BitConverter]::GetBytes($Now.ToFileTimeUtc()).CopyTo($value, 4)
    return , $value
}

function Get-StartupApprovedLocation {
    <#
        Sous-clé StartupApproved qui garde l'état d'une entrée, selon sa source :
        Run (clé Run 64 bits), Run32 (clé Run 32 bits), StartupFolder (dossier Démarrage).
    #>
    [CmdletBinding()]
    [OutputType([string])]
    param([Parameter(Mandatory)][ValidateSet('Run', 'Run32', 'StartupFolder')][string]$Kind)
    return ('SOFTWARE\Microsoft\Windows\CurrentVersion\Explorer\StartupApproved\{0}' -f $Kind)
}

function Format-StartupAppLabel {
    <# Libellé d'une application au démarrage : « Nom (pour tous / session de X, clé Run 32 bits) ». #>
    [CmdletBinding()]
    [OutputType([string])]
    param([Parameter(Mandatory)]$App)
    $scope = if ($App.Scope -eq 'Machine') { 'pour tous les utilisateurs' } else { 'session ouverte' }
    $source = switch ($App.Kind) { 'Run' { 'clé Run' } 'Run32' { 'clé Run 32 bits' } default { 'dossier Démarrage' } }
    return ('{0} ({1}, {2})' -f $App.Name, $scope, $source)
}
