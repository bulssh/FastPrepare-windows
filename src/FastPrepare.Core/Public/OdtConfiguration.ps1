<#
    XML de l'Office Deployment Tool (cahier des charges, section 6).
    XML universel : 64 bits (configurable), langue MatchOS, une ExcludeApp par application
    décochée, aucune ligne Teams, aucune clé, aucun nom d'organisation. Fonctions pures.
#>

function Test-OfficeMsiProduct {
    <#
        Vrai pour un produit Office installé par MSI (2010, 2013, 2016) d'après son entrée de
        désinstallation. Code produit Office : {BRMMmmmm-PPPP-LLLL-p000-D000000FF1CE} (MM = version
        majeure : 14, 15 ou 16). Ne comptent pas : les entrées système (SystemComponent = 1,
        invisibles dans « Programmes et fonctionnalités »), et les composants inscrits par Office
        Click-to-Run lui-même (« … Click-to-Run Extensibility / Licensing / Localization Component »).
    #>
    [CmdletBinding()]
    [OutputType([bool])]
    param(
        [AllowEmptyString()][AllowNull()][string]$ProductCode,
        [AllowEmptyString()][AllowNull()][string]$DisplayName,
        [AllowEmptyString()][AllowNull()][string]$DisplayVersion,
        $SystemComponent
    )
    $match = [regex]::Match([string]$ProductCode, '^\{[0-9A-Fa-f]{2}(?<major>[0-9A-Fa-f]{2})[0-9A-Fa-f]{4}-[0-9A-Fa-f]{4}-[0-9A-Fa-f]{4}-[0-9A-Fa-f]{4}-0000000FF1CE\}$')
    if (-not $match.Success) { return $false }
    if ($null -ne $SystemComponent -and [string]$SystemComponent -eq '1') { return $false }
    if ([string]$DisplayName -match '(?i)Click-to-Run|ClickToRun') { return $false }
    if (-not ([string]$DisplayName).Trim()) { return $false }
    $major = $match.Groups['major'].Value
    if ([string]$DisplayVersion -match '^(\d+)\.') { $major = $Matches[1] }
    return (@('14', '15', '16') -contains $major)
}

function Format-OfficeMsiProduct {
    <# Liste lisible des produits Office MSI : « Nom {code} ; … », ou « entrée non précisée ». #>
    [CmdletBinding()]
    [OutputType([string])]
    param([AllowEmptyCollection()][AllowNull()][object[]]$Product)
    $items = @($Product | Where-Object { $_ } | ForEach-Object { '{0} {1}' -f $_.DisplayName, $_.ProductCode })
    if ($items.Count -eq 0) { return 'entrée non précisée' }
    return ($items -join ' ; ')
}

function Get-OfficeEdition {
    <# Édition de config.Office.Editions dont la clé est -Key ; erreur si elle n'existe pas. #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)]$OfficeConfig,
        [Parameter(Mandatory)][string]$Key
    )
    foreach ($edition in @($OfficeConfig.Editions)) {
        if ($edition.Key -eq $Key) { return $edition }
    }
    throw "Édition Office inconnue : '$Key'."
}

function Test-OfficeEditionHasNoTeamsVariant {
    <# Vrai si l'édition propose une variante « sans Teams » (EEE). #>
    [CmdletBinding()]
    [OutputType([bool])]
    param([Parameter(Mandatory)]$Edition)
    return [bool]($Edition.PSObject.Properties['NoTeamsProductId'] -and $Edition.NoTeamsProductId)
}

function Get-OfficeProductId {
    <# ID produit ODT de l'édition, variante sans Teams si demandée. #>
    [CmdletBinding()]
    [OutputType([string])]
    param(
        [Parameter(Mandatory)]$Edition,
        [switch]$WithoutTeams
    )
    if (-not $WithoutTeams) { return [string]$Edition.ProductId }
    if (-not (Test-OfficeEditionHasNoTeamsVariant -Edition $Edition)) {
        throw "L'édition '$($Edition.Key)' ne propose pas de variante sans Teams."
    }
    return [string]$Edition.NoTeamsProductId
}

function Get-ExcludedOfficeApp {
    <# Identifiants ExcludeApp : applications facultatives (config.Office.OptionalApps) non incluses, dans l'ordre de la configuration. #>
    [CmdletBinding()]
    [OutputType([string[]])]
    param(
        [AllowEmptyCollection()][object[]]$OptionalApp,
        [AllowEmptyCollection()][string[]]$IncludedId
    )
    $included = @($IncludedId)
    return @(@($OptionalApp) | Where-Object { $_ -and ($included -notcontains $_.Id) } | ForEach-Object { [string]$_.Id })
}

function New-OdtInstallXml {
    <#
        Fichier configuration.xml d'installation (texte indenté de deux espaces, sans déclaration XML).
        -FallbackLanguage : langue installée si celle de Windows n'est pas proposée par Office
        (attribut Fallback, recommandé par Microsoft avec MatchOS).
        -RemoveMsi : <RemoveMSI/>, retrait des Office MSI 2007 à 2016 avant l'installation, la forme
        documentée par Microsoft (le retrait MSI y est décrit au sein d'une installation).
    #>
    [CmdletBinding()]
    [OutputType([string])]
    param(
        [Parameter(Mandatory)][string]$ProductId,
        [Parameter(Mandatory)][string]$Channel,
        [AllowEmptyCollection()][string[]]$ExcludedApp = @(),
        [string]$Architecture = '64',
        [string]$Language = 'MatchOS',
        [string]$FallbackLanguage = 'en-us',
        [switch]$RemoveMsi
    )

    return (Invoke-OdtXmlWriter -Body {
            param($writer)
            $writer.WriteStartElement('Add')
            $writer.WriteAttributeString('OfficeClientEdition', $Architecture)
            $writer.WriteAttributeString('Channel', $Channel)
            $writer.WriteStartElement('Product')
            $writer.WriteAttributeString('ID', $ProductId)
            $writer.WriteStartElement('Language')
            $writer.WriteAttributeString('ID', $Language)
            if ($Language -eq 'MatchOS' -and $FallbackLanguage) { $writer.WriteAttributeString('Fallback', $FallbackLanguage) }
            $writer.WriteEndElement()
            foreach ($app in @($ExcludedApp)) {
                if (-not $app) { continue }
                $writer.WriteStartElement('ExcludeApp')
                $writer.WriteAttributeString('ID', $app)
                $writer.WriteEndElement()
            }
            $writer.WriteEndElement()   # Product
            $writer.WriteEndElement()   # Add

            $writer.WriteStartElement('Updates')
            $writer.WriteAttributeString('Enabled', 'TRUE')
            $writer.WriteEndElement()

            if ($RemoveMsi) {
                $writer.WriteStartElement('RemoveMSI')
                $writer.WriteEndElement()
            }
        })
}

function New-OdtRemoveXml {
    <#
        Fichier configuration.xml de suppression (section 3) :
        -RemoveClickToRun → <Remove All="TRUE"/> (toutes éditions et langues, OneNote C2R compris) ;
        -RemoveMsi        → <RemoveMSI/> (Office MSI 2010 à 2016).
    #>
    [CmdletBinding()]
    [OutputType([string])]
    param(
        [switch]$RemoveClickToRun,
        [switch]$RemoveMsi
    )
    if (-not $RemoveClickToRun -and -not $RemoveMsi) { throw 'Suppression ODT : rien à supprimer.' }

    return (Invoke-OdtXmlWriter -Body {
            param($writer)
            if ($RemoveClickToRun) {
                $writer.WriteStartElement('Remove')
                $writer.WriteAttributeString('All', 'TRUE')
                $writer.WriteEndElement()
            }
            if ($RemoveMsi) {
                $writer.WriteStartElement('RemoveMSI')
                $writer.WriteEndElement()
            }
        })
}

function Invoke-OdtXmlWriter {
    <#
        Construit un document <Configuration> par System.Xml (échappement garanti) : -Body écrit les
        éléments propres à l'opération, puis les réglages communs (affichage silencieux, EULA
        acceptée, fermeture forcée des applications) sont ajoutés.
    #>
    param([scriptblock]$Body)

    $settings = New-Object System.Xml.XmlWriterSettings
    $settings.Indent = $true
    $settings.IndentChars = '  '
    $settings.NewLineChars = "`r`n"
    $settings.OmitXmlDeclaration = $true

    $buffer = New-Object System.Text.StringBuilder
    $writer = [System.Xml.XmlWriter]::Create($buffer, $settings)
    try {
        $writer.WriteStartElement('Configuration')
        & $Body $writer

        $writer.WriteStartElement('Display')
        $writer.WriteAttributeString('Level', 'None')
        $writer.WriteAttributeString('AcceptEULA', 'TRUE')
        $writer.WriteEndElement()

        $writer.WriteStartElement('Property')
        $writer.WriteAttributeString('Name', 'FORCEAPPSHUTDOWN')
        $writer.WriteAttributeString('Value', 'TRUE')
        $writer.WriteEndElement()

        $writer.WriteEndElement()   # Configuration
    } finally {
        $writer.Close()
    }
    return $buffer.ToString()
}
