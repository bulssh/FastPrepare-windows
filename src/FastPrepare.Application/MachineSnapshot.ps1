<#
    Relevé du poste : tout ce que la fenêtre affiche, calculé une fois.
    Chaque partie est protégée séparément : un échec de lecture n'empêche pas les autres.
    Exécuté en arrière-plan (Start-MachineSnapshot) : la fenêtre reste réactive pendant les
    requêtes WMI, la lecture du registre et le comptage du dossier OneDrive.
#>

function Start-MachineSnapshot {
    <#
        Lance en arrière-plan le relevé du poste puis l'export de l'inventaire.
        Renvoie le travail (FastPrepare.Infrastructure, Start-BackgroundWork) ; son résultat est
        le relevé, avec InventoryExport renseigné.
    #>
    [CmdletBinding()]
    param([Parameter(Mandatory)]$Context)

    return Start-BackgroundWork -Name 'releve-poste' -ModulePath $Context.ModulePaths -Argument @($Context) -ScriptBlock {
        param($Context)
        $snapshot = Get-MachineSnapshot -Context $Context
        $snapshot.InventoryExport = Export-MachineInventory -Snapshot $snapshot -Context $Context
        $snapshot
    }
}

function Get-MachineSnapshot {
    <#
        Renvoie { Identity, WingetAvailable, WingetSourceReady, Software, LocalAccounts { Removable, Excluded, Names },
        Adapters, OneDrive, SuggestedUtilityKey, InventoryText }.
    #>
    [CmdletBinding()]
    param([Parameter(Mandatory)]$Context)

    $log = $Context.Log
    $snapshot = [pscustomobject]@{
        PSTypeName          = 'FastPrepare.MachineSnapshot'
        Identity            = [pscustomobject]@{ Manufacturer = ''; Model = ''; Serial = ''; OsLabel = ''; HostName = $env:COMPUTERNAME }
        WingetAvailable     = $false
        WingetSourceReady   = $false
        Software            = @()
        LocalAccounts       = [pscustomobject]@{ Removable = @(); Excluded = @(); Names = @(); All = @() }
        Adapters            = @()
        OneDrive            = [pscustomobject]@{ Path = ''; Exists = $false; FileCount = 0 }
        Profiles            = $null
        SuggestedUtilityKey = $null
        InventoryText       = ''
        InventoryExport     = $null
        # État BitLocker du lecteur système (lecture seule) ; inconnu tant qu'il n'est pas lu.
        StartupApps         = @()
        BitLocker           = [pscustomobject]@{ Available = $false; ConversionStatus = $null; ProtectionStatus = $null; Reason = 'non relevé' }
        # État de chaque partie du relevé (lue ou non) : { Id, Name, Available } ; utilisé par la CLI (inspect).
        Parts               = @()
    }
    $parts = New-Object System.Collections.Generic.List[object]

    Invoke-SnapshotPart -Log $log -Parts $parts -Id 'identity' -Name 'identification du poste' -Action {
        $snapshot.Identity = Get-MachineIdentity
        Write-RunLog -Log $log -Message ('Poste : {0} {1}, N/S {2}' -f $snapshot.Identity.Manufacturer, $snapshot.Identity.Model, $snapshot.Identity.Serial)
    }

    Invoke-SnapshotPart -Log $log -Parts $parts -Id 'bitlocker' -Name 'état BitLocker' -Action {
        $snapshot.BitLocker = Get-BitLockerState
        $bitLocker = Format-BitLockerState -Available $snapshot.BitLocker.Available -ConversionStatus $snapshot.BitLocker.ConversionStatus -ProtectionStatus $snapshot.BitLocker.ProtectionStatus -Reason $snapshot.BitLocker.Reason
        Write-RunLog -Log $log -Message ('BitLocker (lecteur système) : {0}' -f $bitLocker.Text)
    }

    Invoke-SnapshotPart -Log $log -Parts $parts -Id 'winget' -Name 'détection de winget' -Action {
        $snapshot.WingetAvailable = Test-Winget
        if ($snapshot.WingetAvailable) { Write-RunLog -Log $log -Level OK -Message 'Winget détecté' }
        else { Write-RunLog -Log $log -Level ATTN -Message 'Winget introuvable : il sera réenregistré avant les installations' }
    }

    # Source utilisable pour le compte qui exécute l'outil (itération 10) : un problème est signalé
    # dès le démarrage plutôt que découvert pendant un test ou une installation.
    if ($snapshot.WingetAvailable) {
        Invoke-SnapshotPart -Log $log -Parts $parts -Id 'wingetSource' -Name 'source winget' -Action {
            # Lecture seule : aucune réparation au relevé, même en mode réel (audit BUG-001).
            $source = Test-WingetSource -Source 'winget' -Log $log
            $snapshot.WingetSourceReady = $source.Ready
            if ($source.Ready) { Write-RunLog -Log $log -Level OK -Message 'Source winget accessible' }
            else { Write-RunLog -Log $log -Level ATTN -Message ('Installations winget impossibles en l''état : {0}' -f $source.Error) }
        }
    }

    # Applications au démarrage (point C2) : tout le poste et la session ouverte.
    Invoke-SnapshotPart -Log $log -Parts $parts -Id 'startupApps' -Name 'applications au démarrage' -Action {
        $user = Get-InteractiveUser
        $profilePath = if ($user) { Get-UserProfilePath -Sid $user.Sid } else { $null }
        $snapshot.StartupApps = @(Get-StartupApp -UserSid $(if ($user) { $user.Sid } else { '' }) -UserProfilePath $profilePath | Sort-Object -Property Name)
    }
    Invoke-SnapshotPart -Log $log -Parts $parts -Id 'installedSoftware' -Name 'liste des logiciels' -Action {
        $snapshot.Software = @(Get-InstalledSoftwareView)
        $notSilent = @($snapshot.Software | Where-Object { -not $_.Silent }).Count
        Write-RunLog -Log $log -Message ('{0} logiciels détectés, dont {1} sans désinstallation silencieuse' -f $snapshot.Software.Count, $notSilent)
    }

    Invoke-SnapshotPart -Log $log -Parts $parts -Id 'localAccounts' -Name 'liste des sessions locales' -Action {
        $snapshot.LocalAccounts = Split-LocalAccount -Account @(Get-LocalAccount) -CurrentSid (Get-CurrentUserSid)
    }

    Invoke-SnapshotPart -Log $log -Parts $parts -Id 'networkAdapters' -Name 'liste des cartes réseau' -Action {
        $snapshot.Adapters = @(Get-PhysicalAdapter)
    }

    Invoke-SnapshotPart -Log $log -Parts $parts -Id 'profiles' -Name 'emplacement des profils' -Action {
        $snapshot.Profiles = Get-ProfileLocation
    }

    Invoke-SnapshotPart -Log $log -Parts $parts -Id 'oneDriveFolder' -Name 'dossier OneDrive' -Action {
        $snapshot.OneDrive = Get-OneDriveFolderInfo -ProfilePath $env:USERPROFILE
    }

    $snapshot.SuggestedUtilityKey = Resolve-UtilityKey -Manufacturer $snapshot.Identity.Manufacturer -Utilities $Context.Config.Utilities
    $snapshot.InventoryText = Format-InventoryText -Serial $snapshot.Identity.Serial -Adapter $snapshot.Adapters
    $snapshot.Parts = $parts.ToArray()
    return $snapshot
}

function Get-InstalledSoftwareView {
    <# Logiciels installés avec leur stratégie de désinstallation, triés par nom. #>
    $items = foreach ($entry in (Get-UninstallEntry)) {
        $target = Get-UninstallProbeTarget -Entry $entry
        $probe = if ($target) { Get-ExecutableProbe -Path $target } else { $null }
        $strategy = Resolve-UninstallStrategy -Entry $entry -ExecutableProbe $probe
        # Entrée de la seule session (HKCU) : sa commande est modifiable sans droits d'administrateur ;
        # elle n'est donc jamais lancée en silence, mais fenêtre affichée (audit SEC-001, DEC36).
        $userScope = [string]$entry.PSPath -match 'HKEY_CURRENT_USER'
        $silent = [bool]$strategy.Silent -and -not $userScope
        $method = if ($userScope) { '{0}, installé pour une seule session' -f $strategy.Method } else { $strategy.Method }
        [pscustomobject]@{
            PSTypeName = 'FastPrepare.InstalledSoftware'
            Name       = [string]$entry.DisplayName
            Version    = [string]$entry.DisplayVersion
            Publisher  = [string]$entry.Publisher
            Silent     = $silent
            Method     = $method
            Command    = $strategy.Command
            UserScope  = [bool]$userScope
            # Retiré par une case de la tuile « Applications Microsoft » : visible, jamais coché ici.
            ManagedBy  = Get-SoftwareManagedBy -Name ([string]$entry.DisplayName) -Command ([string]$entry.UninstallString)
        }
    }
    return @($items | Sort-Object -Property Name)
}

function Invoke-SnapshotPart {
    <# Exécute une partie du relevé ; un échec est écrit au journal et noté dans -Parts (Available = $false). #>
    param($Log, $Parts, [string]$Id, [string]$Name, [scriptblock]$Action)
    $available = $true
    try {
        $null = & $Action
    } catch {
        $available = $false
        Write-RunLog -Log $Log -Level ERREUR -Message ("Détection impossible ({0}) : {1}" -f $Name, $_.Exception.Message)
    }
    if ($null -ne $Parts) { $Parts.Add([pscustomobject]@{ Id = $Id; Name = $Name; Available = $available }) }
}
