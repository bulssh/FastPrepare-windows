<#
    Format de l'inventaire N/S + adresses MAC (cahier des charges, section 10). Fonctions pures.
#>

# Largeur minimale des libellés : celle de « Constructeur », le plus long de l'en-tête du fichier.
$script:InventoryLabelWidth = 12

function Format-InventoryLine {
    <# « Libellé : valeur », libellé complété à -Width caractères (même forme dans tout l'inventaire). #>
    param([string]$Label, [AllowEmptyString()][AllowNull()][string]$Value, [int]$Width)
    return ('{0} : {1}' -f $Label.PadRight($Width), $Value)
}

function Format-InventoryText {
    <#
        Bloc aligné affiché dans la fenêtre et copié dans le presse-papiers : « N/S : … » puis une
        ligne « MAC <carte> : … » par carte, au même format que l'en-tête du fichier exporté.
    #>
    [CmdletBinding()]
    [OutputType([string])]
    param(
        [AllowEmptyString()][AllowNull()][string]$Serial,
        [AllowEmptyCollection()][object[]]$Adapter
    )
    $pairs = New-Object System.Collections.Generic.List[object]
    $pairs.Add(@('N/S', $Serial))
    foreach ($nic in @($Adapter)) {
        if ($null -eq $nic) { continue }
        $pairs.Add(@(('MAC {0}' -f $nic.Name), [string]$nic.Mac))
    }
    $width = [Math]::Max($script:InventoryLabelWidth, (@($pairs | ForEach-Object { $_[0].Length }) | Measure-Object -Maximum).Maximum)
    return (@($pairs | ForEach-Object { Format-InventoryLine -Label $_[0] -Value $_[1] -Width $width }) -join "`r`n")
}

function Format-InventoryExport {
    <# Lignes du fichier d'inventaire exporté : en-tête puis bloc, tous alignés sur le même « : ». #>
    [CmdletBinding()]
    [OutputType([string[]])]
    param(
        [Parameter(Mandatory)]$Identity,
        [AllowEmptyString()][string]$InventoryText,
        [Parameter(Mandatory)][datetime]$Date
    )
    # Largeur du bloc (position de son premier « : »), pour aligner l'en-tête dessus.
    $width = $script:InventoryLabelWidth
    $first = ([string]$InventoryText -split "`r?`n")[0]
    $colon = $first.IndexOf(' : ')
    if ($colon -gt $width) { $width = $colon }
    return @(
        (Format-InventoryLine -Label 'Date' -Value $Date.ToString('dd/MM/yyyy HH:mm') -Width $width),
        (Format-InventoryLine -Label "Nom d'hôte" -Value $Identity.HostName -Width $width),
        (Format-InventoryLine -Label 'Constructeur' -Value $Identity.Manufacturer -Width $width),
        (Format-InventoryLine -Label 'Modèle' -Value $Identity.Model -Width $width),
        $InventoryText
    )
}

function ConvertTo-SafeFileName {
    <# Caractères hors [A-Za-z0-9_-] remplacés par « _ » ; valeur vide → INCONNU. #>
    [CmdletBinding()]
    [OutputType([string])]
    param([AllowEmptyString()][AllowNull()][string]$Value)
    if ([string]::IsNullOrWhiteSpace($Value)) { return 'INCONNU' }
    return ($Value.Trim() -replace '[^A-Za-z0-9_-]', '_')
}
