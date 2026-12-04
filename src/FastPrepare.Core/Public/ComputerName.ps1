<#
    Rappel du renommage du poste (étape Poste du cahier des charges).
    L'outil ne renomme pas le poste : le renommage se fait à la main, avant l'outil, suivi d'un
    redémarrage (le nouveau nom n'est effectif qu'après redémarrage, DEC22). Fonction pure.
#>

function Test-DefaultComputerName {
    <#
        Vrai si le nom est celui attribué automatiquement par Windows à l'installation
        (DESKTOP-XXXXXXX ou LAPTOP-XXXXXXXX) : le poste n'a donc pas encore été renommé.
    #>
    [CmdletBinding()]
    [OutputType([bool])]
    param(
        [AllowEmptyString()][AllowNull()][string]$Name
    )
    if ([string]::IsNullOrEmpty($Name)) { return $false }
    return ($Name -match '^(DESKTOP|LAPTOP)-[A-Z0-9]{7,8}$')
}

function Test-ComputerNameConvention {
    <#
        Le nom respecte-t-il la convention de nommage du client (expression de config.json,
        ComputerName.Pattern, écrite à la main) ? $true / $false ; $null sans convention configurée.
    #>
    [CmdletBinding()]
    param(
        [AllowEmptyString()][AllowNull()][string]$Name,
        [AllowEmptyString()][AllowNull()][string]$Pattern
    )
    if ([string]::IsNullOrWhiteSpace($Pattern)) { return $null }
    if ([string]::IsNullOrEmpty($Name)) { return $false }
    return [bool]([regex]::IsMatch($Name, $Pattern, [System.Text.RegularExpressions.RegexOptions]::IgnoreCase))
}

function Format-BitLockerState {
    <#
        État BitLocker du lecteur système, lisible : { Text, Level ('OK' | 'ATTN' | 'INFO') }.
        -ConversionStatus et -ProtectionStatus : valeurs de Win32_EncryptableVolume (documentation
        Microsoft) ; -Available faux = état inconnu (édition sans BitLocker, accès refusé…), jamais
        un faux « non chiffré ».
    #>
    [CmdletBinding()]
    param(
        [bool]$Available,
        $ConversionStatus,
        $ProtectionStatus,
        [AllowEmptyString()][AllowNull()][string]$Reason
    )
    if (-not $Available -or $null -eq $ConversionStatus) {
        $why = if ($Reason) { " ($Reason)" } else { '' }
        return [pscustomobject]@{ Text = "État inconnu$why"; Level = 'INFO' }
    }
    switch ([int]$ConversionStatus) {
        0 { return [pscustomobject]@{ Text = 'Non chiffré'; Level = 'ATTN' } }
        1 {
            if ([int]$ProtectionStatus -eq 1) { return [pscustomobject]@{ Text = 'Chiffré, protection active'; Level = 'OK' } }
            return [pscustomobject]@{ Text = 'Chiffré, protection suspendue'; Level = 'ATTN' }
        }
        2 { return [pscustomobject]@{ Text = 'Chiffrement en cours'; Level = 'ATTN' } }
        3 { return [pscustomobject]@{ Text = 'Déchiffrement en cours'; Level = 'ATTN' } }
        4 { return [pscustomobject]@{ Text = 'Chiffrement en pause'; Level = 'ATTN' } }
        5 { return [pscustomobject]@{ Text = 'Déchiffrement en pause'; Level = 'ATTN' } }
        default { return [pscustomobject]@{ Text = ('État inconnu (code {0})' -f $ConversionStatus); Level = 'INFO' } }
    }
}
