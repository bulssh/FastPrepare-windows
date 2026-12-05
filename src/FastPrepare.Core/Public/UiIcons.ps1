<#
    Icônes de l'interface (point G1, décembre 2026) : glyphes de la police Segoe Fluent Icons,
    fournie avec Windows 11 (repli Segoe MDL2 Assets). Aucune image dans le dépôt. Codes relevés
    dans la documentation Microsoft de la police. Une seule table pour les pages et les tuiles.
    Fonctions pures.
#>

$script:UiIconCodes = @{
    # Pages du parcours et hors parcours
    'page:poste'         = 0xE977   # PC1
    'page:nettoyage'     = 0xEA99   # Broom
    'page:comptes'       = 0xE716   # People
    'page:installations' = 0xE896   # Download
    'page:systeme'       = 0xE713   # Settings
    'page:verifications' = 0xE9D9   # Diagnostic
    'page:recap'         = 0xF0B5   # ChecklistMirrored
    'page:profils'       = 0xE821   # Work
    'page:catalogue'     = 0xE719   # Shop
    'page:disque'        = 0xEDA2   # HardDrive
    # Tuiles (identifiant de section)
    'computer-name'             = 0xE977   # PC1
    'inventory'                 = 0xE8EC   # Tag
    'installed-software'        = 0xE74D   # Delete
    'microsoft-apps'            = 0xED35   # Apps
    'startup-apps'              = 0xE7E8   # PowerButton
    'local-accounts'            = 0xE8F8   # BlockContact
    'existing-accounts'         = 0xE716   # People
    'new-local-account'         = 0xE8FA   # AddFriend
    'domain-join'               = 0xE968   # Network (pas d'icône Active Directory dans la police)
    'vendor-utility'            = 0xE90F   # Repair
    'office'                    = 0xE7B8   # Package (pas de logo Office dans la police)
    'software'                  = 0xE71D   # AllApps
    'agents'                    = 0xE772   # Devices
    'updates'                   = 0xF0C5   # WindowsUpdate
    'system-settings'           = 0xE713   # Settings
    'network-drives'            = 0xE8CE   # MapDrive
    'printers'                  = 0xEDA5   # NetworkPrinter
    'company-profiles'          = 0xE821   # Work
    'software-catalog-settings' = 0xE719   # Shop
    'disk-usage'                = 0xEDA2   # HardDrive
    'preflight'                 = 0xE9D9   # Diagnostic
    # États : glyphes autonomes (les StatusCircle* sont des pièces à superposer, illisibles seules).
    'state:ok'                  = 0xE73E   # CheckMark
    'state:warning'             = 0xE7BA   # Warning
    'state:error'               = 0xEA39   # ErrorBadge
    'state:untested'            = 0xE946   # Info
    'action:test'               = 0xE768   # Play
    'action:edit'               = 0xE70F   # Edit
}

function Get-UiIcon {
    <# Glyphe (un caractère) d'une page (« page:<id> ») ou d'une tuile (id de section), ou $null. #>
    [CmdletBinding()]
    [OutputType([string])]
    param([Parameter(Mandatory)][string]$Id)
    if (-not $script:UiIconCodes.ContainsKey($Id)) { return $null }
    return [string][char]$script:UiIconCodes[$Id]
}

function Get-UiIconId {
    <# Identifiants qui ont une icône (contrôle par les tests). #>
    [CmdletBinding()]
    [OutputType([string[]])]
    param()
    return @($script:UiIconCodes.Keys | Sort-Object)
}