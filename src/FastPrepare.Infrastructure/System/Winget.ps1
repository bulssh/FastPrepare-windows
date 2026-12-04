<#
    winget (« Programme d'installation d'application »).
    Cahier des charges : vérifié au démarrage, réenregistré si absent
    (Add-AppxPackage -RegisterByFamilyName), sinon installé depuis un paquet .msixbundle de la clé.
    Tous les appels à winget passent par Invoke-Winget, qui répare une fois une source inutilisable
    (itération 10, DEC20).
#>

# Codes de sortie de winget traités comme un succès : paquet déjà installé, pas de mise à jour applicable.
$script:WingetAlreadyInstalledCodes = @(0x8A150061, 0x8A15002B)
# Codes de sortie de winget signalant un redémarrage nécessaire.
$script:WingetRebootCodes = @(0x8A150109, 3010, 1641)
# « Aucun paquet ne correspond » (APPINSTALLER_CLI_ERROR_NO_APPLICATIONS_FOUND, 0x8A150014).
$script:WingetNoPackageFound = -1978335212
# « Données requises par la source manquantes » (APPINSTALLER_CLI_ERROR_SOURCE_DATA_MISSING, 0x8A15000F) :
# source jamais initialisée ou abîmée pour le compte qui exécute l'outil.
$script:WingetSourceDataMissing = -1978335217
# Terme recherché pour vérifier qu'une source s'ouvre : il ne correspond à aucun paquet.
$script:WingetSourceProbeQuery = 'fastprepare-sonde-source'

# Sens des codes de sortie de winget, traduits du tableau officiel « Return codes » du dépôt
# microsoft/winget-cli (doc/windows/package-manager/winget/returnCodes.md), jamais devinés (DEC29).
# Clé : code signé sur 32 bits, tel que le rend le processus.
$script:WingetExitCodeMessages = @{
    -1978335231 = 'erreur interne de winget'                                       # 0x8A150001
    -1978335230 = 'arguments de ligne de commande non valides'                     # 0x8A150002
    -1978335226 = 'échec de l''exécution de l''installateur (ShellExecute)'       # 0x8A150006
    -1978335224 = 'téléchargement de l''installateur impossible'                   # 0x8A150008
    -1978335217 = 'données requises par la source manquantes'                      # 0x8A15000F
    -1978335216 = 'aucun installateur du paquet ne convient à ce système'          # 0x8A150010
    -1978335215 = 'l''empreinte de l''installateur ne correspond pas au manifeste' # 0x8A150011
    -1978335212 = 'aucun paquet trouvé'                                            # 0x8A150014
    -1978335207 = 'droits d''administrateur nécessaires'                           # 0x8A150019
    -1978335174 = 'opération bloquée par une stratégie de groupe'                  # 0x8A15003A
    -1978334975 = 'application en cours d''exécution : la fermer puis réessayer'   # 0x8A150101
    -1978334974 = 'une autre installation est déjà en cours'                       # 0x8A150102
    -1978334973 = 'fichier en cours d''utilisation'                                # 0x8A150103
    -1978334972 = 'dépendance manquante sur ce poste'                              # 0x8A150104
    -1978334971 = 'disque plein'                                                   # 0x8A150105
    -1978334970 = 'mémoire insuffisante'                                           # 0x8A150106
    -1978334969 = 'connexion internet nécessaire'                                  # 0x8A150107
    -1978334968 = 'erreur de l''installateur (contacter l''éditeur)'               # 0x8A150108
    -1978334966 = 'installation impossible avant un redémarrage'                   # 0x8A15010A
    -1978334964 = 'installation annulée'                                           # 0x8A15010C
    -1978334963 = 'une autre version est déjà installée'                           # 0x8A15010D
    -1978334962 = 'une version plus récente est déjà installée'                    # 0x8A15010E
    -1978334961 = 'installation bloquée par les stratégies de l''organisation'     # 0x8A15010F
    -1978334960 = 'installation des dépendances du paquet impossible'              # 0x8A150110
    -1978334957 = 'paquet non pris en charge par ce système'                       # 0x8A150113
}
# Échecs passagers (tableau officiel) : un seul nouvel essai après une attente. Téléchargement
# impossible, autre installation en cours, pas de réseau ; et installateur « 1618 » (Windows
# Installer : une autre installation est en cours) quand winget le cite dans sa sortie.
$script:WingetTransientCodes = @(-1978335224, -1978334974, -1978334969)
$script:InstallerTransientCodes = @(1618)
$script:WingetRetryDelaySeconds = 60

function Test-Winget {
    <# Vrai si winget.exe est disponible pour le compte courant. #>
    [CmdletBinding()]
    [OutputType([bool])]
    param()
    return [bool](Get-Command -Name 'winget.exe' -ErrorAction SilentlyContinue)
}

function Assert-WingetAvailable {
    <#
        Garantit la présence de winget : déjà présent → rien ; sinon réenregistrement du paquet
        système (-FamilyName) ; sinon installation du paquet hors ligne (-OfflineBundle, avec les
        dépendances .appx/.msix du même dossier). Erreur explicite si rien ne fonctionne.
    #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)][string]$FamilyName,
        [Parameter(Mandatory)][string]$OfflineBundle,
        $Log
    )
    if (Test-Winget) { return }

    if ($Log) { Write-RunLog -Log $Log -Level ATTN -Message 'winget absent : réenregistrement du Programme d''installation d''application' }
    try {
        Add-AppxPackage -RegisterByFamilyName -MainPackage $FamilyName -ErrorAction Stop
    } catch {
        if ($Log) { Write-RunLog -Log $Log -Level DEBUG -Message "Réenregistrement impossible : $($_.Exception.Message)" }
    }
    if (Test-Winget) {
        if ($Log) { Write-RunLog -Log $Log -Level OK -Message 'winget réenregistré' }
        return
    }

    if (-not (Test-Path -LiteralPath $OfflineBundle -PathType Leaf)) {
        throw "winget introuvable et paquet hors ligne absent : $OfflineBundle"
    }
    if ($Log) { Write-RunLog -Log $Log -Level ATTN -Message "Installation de winget depuis la clé : $OfflineBundle" }
    $dependencies = @(Get-ChildItem -LiteralPath (Split-Path -Path $OfflineBundle -Parent) -File |
            Where-Object { $_.Extension -in '.appx', '.msix' -and $_.FullName -ne $OfflineBundle } |
            ForEach-Object { $_.FullName })
    if ($dependencies.Count -gt 0) { Add-AppxPackage -Path $OfflineBundle -DependencyPath $dependencies -ErrorAction Stop }
    else { Add-AppxPackage -Path $OfflineBundle -ErrorAction Stop }

    if (-not (Test-Winget)) { throw 'winget toujours introuvable après installation du paquet hors ligne.' }
    if ($Log) { Write-RunLog -Log $Log -Level OK -Message 'winget installé depuis la clé' }
}

function Install-WingetPackage {
    <#
        winget install --id <Id> --exact --source <Source> --silent (accords acceptés, sans interaction),
        avec --override si fourni. « Déjà installé » est un succès. Renvoie { RebootRequired, AlreadyInstalled }.
    #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)][string]$Id,
        [Parameter(Mandatory)][string]$Source,
        [AllowEmptyString()][string]$Override,
        [AllowEmptyString()][string]$Version,
        [int]$TimeoutMinutes = 60,
        # Réparation de la source (Get-WingetSourceRepair, FastPrepare.Application) ; facultative.
        $SourceRepair,
        $Log
    )

    $arguments = Get-WingetInstallArgument -Id $Id -Source $Source -Override $Override -Version $Version
    for ($attempt = 1; ; $attempt++) {
        try {
            # Sortie capturée : en cas d'échec, ses dernières lignes et le code de l'installateur
            # vont au journal (journal réel du 02/12 : code seul, cause inconnue).
            $result = Invoke-Winget -ArgumentList $arguments -TimeoutMinutes $TimeoutMinutes -CaptureOutput `
                -SuccessExitCode (@(0) + $script:WingetAlreadyInstalledCodes) -RebootExitCode $script:WingetRebootCodes -SourceRepair $SourceRepair -Log $Log
            return [pscustomobject]@{
                RebootRequired   = $result.RebootRequired
                AlreadyInstalled = ($script:WingetAlreadyInstalledCodes -contains $result.ExitCode)
            }
        } catch {
            $failure = $_.Exception
            $output = [string]$failure.Data['Output']
            $installerCode = Get-WingetInstallerExitCode -Output $output
            $tail = @(Get-WingetOutputTail -Output $output)
            if ($Log -and $tail.Count) { foreach ($line in $tail) { Write-RunLog -Log $Log -Level DEBUG -Message ('winget : ' + $line) } }
            $message = $failure.Message
            if ($null -ne $installerCode) { $message += (' ; code de l''installateur : {0}' -f $installerCode) }
            $transient = ($script:WingetTransientCodes -contains $failure.Data['ExitCode']) -or ($null -ne $installerCode -and $script:InstallerTransientCodes -contains $installerCode)
            if ($attempt -eq 1 -and $transient) {
                if ($Log) { Write-RunLog -Log $Log -Level ATTN -Message ('{0} : échec passager ({1}), nouvel essai dans {2} s' -f $Id, $message, $script:WingetRetryDelaySeconds) }
                Start-Sleep -Seconds $script:WingetRetryDelaySeconds
                continue
            }
            throw $message
        }
    }
}

function Get-WingetInstallerExitCode {
    <# Code de sortie de l'installateur cité par winget dans sa sortie (« exit code: 1618 », « code de sortie : 1618 »), ou $null. #>
    [CmdletBinding()]
    param([AllowEmptyString()][AllowNull()][string]$Output)
    $match = [regex]::Match([string]$Output, '(?i)(?:exit code|code de sortie)\s*:?\s*(-?\d+)')
    if ($match.Success) { return [int64]$match.Groups[1].Value }
    return $null
}

function Get-WingetOutputTail {
    <# Dernières lignes utiles de la sortie de winget (sans barres de progression ni indicateur tournant). #>
    [CmdletBinding()]
    [OutputType([string])]
    param([AllowEmptyString()][AllowNull()][string]$Output, [int]$Count = 6)
    $lines = @(([string]$Output -split "`r?`n") | ForEach-Object { $_.Trim() } | Where-Object {
            $_ -and $_ -notmatch '^[\s\-\\|/█▒░■□\d.%KMGBk/s]*$' -and $_ -notmatch '[█▒░]'
        })
    return @($lines | Select-Object -Last $Count)
}

function Get-WingetInstallArgument {
    <# Ligne d'arguments de winget install (fonction séparée pour être vérifiée par les tests). #>
    [CmdletBinding()]
    [OutputType([string])]
    param(
        [Parameter(Mandatory)][string]$Id,
        [Parameter(Mandatory)][string]$Source,
        [AllowEmptyString()][string]$Override,
        [AllowEmptyString()][string]$Version
    )
    if ($Id -match '[\s"]' -or $Source -match '[\s"]') { throw "Identifiant ou source winget invalide : '$Id' / '$Source'." }
    if ($Version -and $Version -notmatch '^[0-9][0-9A-Za-z.\-]*$') { throw "Version winget invalide : '$Version'." }
    $arguments = 'install --id {0} --exact --source {1} --silent --accept-package-agreements --accept-source-agreements --disable-interactivity' -f $Id, $Source
    if ($Version) { $arguments += " --version $Version" }
    if ($Override) {
        if ($Override.Contains('"')) { throw "Option --override invalide (guillemet) : $Override" }
        $arguments += ' --override "{0}"' -f $Override
    }
    return $arguments
}

function Get-WingetPackageVersion {
    <#
        Version qu'installerait winget pour ce paquet (winget show). Nécessaire pour choisir le runtime
        .NET de Dell Command Update avant de l'installer. Analyse tolérante à la langue de winget.
    #>
    [CmdletBinding()]
    [OutputType([string])]
    param(
        [Parameter(Mandatory)][string]$Id,
        [Parameter(Mandatory)][string]$Source,
        # Réparation de la source (Get-WingetSourceRepair, FastPrepare.Application) ; facultative.
        $SourceRepair,
        $Log
    )
    if ($Id -match '[\s"]' -or $Source -match '[\s"]') { throw "Identifiant ou source winget invalide : '$Id' / '$Source'." }
    $result = Invoke-Winget -ArgumentList ('show --id {0} --exact --source {1} --accept-source-agreements --disable-interactivity' -f $Id, $Source) `
        -CaptureOutput -TimeoutMinutes 5 -SourceRepair $SourceRepair -Log $Log
    return (ConvertFrom-WingetShowOutput -Output $result.Output)
}

function ConvertFrom-WingetShowOutput {
    <# Extrait la version de la sortie de « winget show » (« Version: 5.7.0 » ou « Version : 5.7.0 »). #>
    [CmdletBinding()]
    [OutputType([string])]
    param([AllowEmptyString()][string]$Output)
    $match = [regex]::Match([string]$Output, '(?m)^\s*Version\s*:\s*([0-9][0-9A-Za-z.\-]*)\s*$')
    if (-not $match.Success) { throw 'Version introuvable dans la sortie de « winget show ».' }
    return $match.Groups[1].Value
}

function Get-WingetPackageInfo {
    <#
        Nom et version d'un paquet par « winget show » : ne télécharge ni n'installe rien
        (test du catalogue des logiciels, DEC18). Renvoie { Name, Version }.
    #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)][string]$Id,
        [Parameter(Mandatory)][string]$Source,
        # Réparation de la source (Get-WingetSourceRepair, FastPrepare.Application) ; facultative.
        $SourceRepair,
        # Lecture seule : aucune réparation de la source (test du catalogue).
        [switch]$NoRepair,
        $Log
    )
    if ($Id -match '[\s"]' -or $Source -match '[\s"]') { throw "Identifiant ou source winget invalide : '$Id' / '$Source'." }
    $result = Invoke-Winget -ArgumentList ('show --id {0} --exact --source {1} --accept-source-agreements --disable-interactivity' -f $Id, $Source) `
        -SuccessExitCode @(0, $script:WingetNoPackageFound) -CaptureOutput -TimeoutMinutes 5 -SourceRepair $SourceRepair -NoRepair:$NoRepair -Log $Log
    if ($result.ExitCode -eq $script:WingetNoPackageFound) { throw "paquet « $Id » introuvable dans la source « $Source »" }
    return (ConvertFrom-WingetShowDetail -Output $result.Output -Id $Id)
}

function ConvertFrom-WingetShowDetail {
    <#
        Nom et version dans la sortie de « winget show » : première ligne « Trouvé <nom> [<id>] »
        (« Found » en anglais) et ligne « Version: … ». Tolérant à la langue de winget.
        winget écrit d'abord une animation (« - », « \ », « | », « / ») que seul un retour
        chariot sépare de la suite : la sortie est découpée sur les retours chariot comme sur
        les sauts de ligne, et le premier mot doit commencer par une lettre.
    #>
    [CmdletBinding()]
    param([AllowEmptyString()][string]$Output, [Parameter(Mandatory)][string]$Id)
    $pattern = '^\s*\p{{L}}\S*\s+(.+?)\s+\[{0}\]\s*$' -f [regex]::Escape($Id)
    $name = ''
    foreach ($segment in ([string]$Output -split '[\r\n\x08]+')) {
        $nameMatch = [regex]::Match($segment, $pattern)
        if ($nameMatch.Success) { $name = $nameMatch.Groups[1].Value; break }
    }
    return [pscustomobject]@{
        Name    = $name
        Version = (ConvertFrom-WingetShowOutput -Output $Output)
    }
}

function Test-WingetSource {
    <#
        Vérifie qu'une source winget s'ouvre pour le compte courant, sans rien télécharger : une
        recherche sans résultat (« aucun paquet ») prouve que la source répond. Lecture seule :
        une source inutilisable n'est pas réparée ici (Invoke-Winget -NoRepair), mais à
        l'installation réelle. Renvoie { Ready, Error }.
    #>
    [CmdletBinding()]
    param(
        [ValidatePattern('^[A-Za-z0-9-]+$')][string]$Source = 'winget',
        $Log
    )
    try {
        [void](Invoke-Winget -ArgumentList ('search --query {0} --source {1} --accept-source-agreements --disable-interactivity' -f $script:WingetSourceProbeQuery, $Source) `
                -SuccessExitCode @(0, $script:WingetNoPackageFound) -CaptureOutput -TimeoutMinutes 3 -NoRepair -Log $Log)
        return [pscustomobject]@{ Ready = $true; Error = $null }
    } catch {
        return [pscustomobject]@{ Ready = $false; Error = $_.Exception.Message }
    }
}

function Invoke-Winget {
    <#
        Point de passage unique vers winget (par Invoke-ExternalProcess). Source inutilisable
        (0x8A15000F), réparations automatiques, chacune suivie d'un nouvel essai :
          1. « winget source update » ;
          2. installation du paquet de données de la source (Install-WingetSourcePackage), si
             -SourceRepair le désigne (DEC21).
        Si l'erreur persiste : message lisible avec la commande de réparation manuelle. Jamais
        de « winget source reset --force » automatique : il supprime aussi les sources ajoutées
        par une organisation (DEC20).
    #>
    param(
        [Parameter(Mandatory)][string]$ArgumentList,
        [int[]]$SuccessExitCode = @(0),
        [int[]]$RebootExitCode = @(3010, 1641),
        [switch]$CaptureOutput,
        [int]$TimeoutMinutes = 60,
        $SourceRepair,
        # Lecture seule (relevé, test du catalogue) : aucune réparation, la source est seulement
        # déclarée inutilisable (audit BUG-001 : la simulation ne modifie rien).
        [switch]$NoRepair,
        $Log
    )
    $wingetPath = (Get-Command -Name 'winget.exe' -ErrorAction Stop).Source
    $call = @{
        FilePath        = $wingetPath
        ArgumentList    = $ArgumentList
        SuccessExitCode = @($SuccessExitCode) + $script:WingetSourceDataMissing
        RebootExitCode  = $RebootExitCode
        CaptureOutput   = [bool]$CaptureOutput
        TimeoutMinutes  = $TimeoutMinutes
        ExitCodeMessage = $script:WingetExitCodeMessages
        Log             = $Log
    }
    $result = Invoke-ExternalProcess @call
    if ($result.ExitCode -ne $script:WingetSourceDataMissing) { return $result }

    $account = [Environment]::UserName
    if ($NoRepair) {
        throw ("source winget inutilisable pour le compte « {0} » (0x8A15000F : données requises par la source manquantes) ; " +
            "elle sera réparée au lancement réel avant les installations. Sinon, dans une invite de commandes administrateur ouverte avec ce compte : " +
            "winget source reset --force, puis winget source update.") -f $account
    }
    # 1. Mise à jour des sources.
    if ($Log) { Write-RunLog -Log $Log -Level ATTN -Message "Source winget inutilisable pour le compte « $account » (0x8A15000F) : mise à jour des sources (winget source update) puis nouvel essai" }
    try {
        [void](Invoke-ExternalProcess -FilePath $wingetPath -ArgumentList 'source update --disable-interactivity' -CaptureOutput -TimeoutMinutes 5 -Log $Log)
    } catch {
        if ($Log) { Write-RunLog -Log $Log -Level DEBUG -Message "winget source update : $($_.Exception.Message)" }
    }
    $result = Invoke-ExternalProcess @call
    if ($result.ExitCode -ne $script:WingetSourceDataMissing) {
        if ($Log) { Write-RunLog -Log $Log -Level OK -Message 'Source winget réparée par la mise à jour' }
        return $result
    }

    # 2. Installation du paquet de données de la source.
    $packageProblem = $null
    if ($SourceRepair -and $SourceRepair.PackageUrl) {
        try {
            Install-WingetSourcePackage -SourceRepair $SourceRepair -Log $Log
            $result = Invoke-ExternalProcess @call
            if ($result.ExitCode -ne $script:WingetSourceDataMissing) {
                if ($Log) { Write-RunLog -Log $Log -Level OK -Message 'Source winget réparée par l''installation de son paquet de données' }
                return $result
            }
            $packageProblem = 'paquet installé, source toujours inutilisable'
        } catch {
            $packageProblem = $_.Exception.Message
            if ($Log) { Write-RunLog -Log $Log -Level ATTN -Message "Installation du paquet de la source winget impossible : $packageProblem" }
        }
    } else {
        $packageProblem = 'non tentée (Winget.SourcePackage absent de config.json)'
    }

    $message = ("source winget inutilisable pour le compte « {0} » (0x8A15000F : données requises par la source manquantes), " +
        "malgré la mise à jour des sources (installation de son paquet de données : {1}). " +
        "À réparer dans une invite de commandes administrateur ouverte avec ce compte : winget source reset --force, puis winget source update.") -f $account, $packageProblem
    throw $message
}

function Install-WingetSourcePackage {
    <#
        Télécharge le paquet de données de la source winget (-SourceRepair.PackageUrl), exige une
        signature valide émise pour -SourceRepair.ExpectedSigner, l'installe pour le compte
        courant puis supprime le fichier. Erreur explicite à chaque étape.
    #>
    param(
        [Parameter(Mandatory)]$SourceRepair,
        $Log
    )
    if (-not $SourceRepair.ExpectedSigner) { throw 'éditeur attendu du paquet de la source absent : installation refusée' }
    $folder = [string]$SourceRepair.Folder
    $path = Join-Path $folder 'source.msix'
    if ($Log) { Write-RunLog -Log $Log -Level ATTN -Message ("Installation du paquet de données de la source winget ({0}, signature « {1} » vérifiée avant installation)" -f $SourceRepair.PackageUrl, $SourceRepair.ExpectedSigner) }
    try {
        [void](Save-RemoteFile -Url $SourceRepair.PackageUrl -Destination $path -Log $Log)
        Assert-TrustedExecutable -Path $path -ExpectedSigner ([string]$SourceRepair.ExpectedSigner)
        Add-AppxPackage -Path $path -ErrorAction Stop
    } finally {
        if (Test-Path -LiteralPath $path) { Remove-Item -LiteralPath $path -Force -ErrorAction SilentlyContinue }
    }
}
