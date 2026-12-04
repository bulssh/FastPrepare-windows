<#
    OneDrive : état du dossier, désinstallation, démarrage automatique pour les nouveaux profils.
#>

function Get-OneDriveFolderInfo {
    <# Dossier OneDrive d'un profil : { Path, Exists, FileCount }. #>
    [CmdletBinding()]
    param([Parameter(Mandatory)][string]$ProfilePath)

    $path = Join-Path $ProfilePath 'OneDrive'
    $exists = Test-Path -LiteralPath $path -PathType Container
    $count = 0
    if ($exists) {
        $count = @(Get-ChildItem -LiteralPath $path -Recurse -File -Force -ErrorAction SilentlyContinue).Count
    }
    return [pscustomobject]@{ Path = $path; Exists = $exists; FileCount = $count }
}

function Get-OneDriveSetupPath {
    <#
        Désinstalleurs OneDrive présents, dans l'ordre où les essayer : { Path, Kind, Arguments }.
          Machine : installation pour tous (Program Files), « /uninstall /allusers » ;
          User    : installation de la session (LocalAppData), « /uninstall » ;
          System  : installateur fourni avec Windows (System32, SysWOW64), en dernier recours.
        Version la plus récente d'abord quand plusieurs dossiers de version coexistent.
    #>
    [CmdletBinding()]
    param()
    $machine = Join-Path ([Environment]::GetFolderPath('ProgramFiles')) 'Microsoft OneDrive'
    foreach ($file in @(Get-ChildItem -Path (Join-Path $machine '*\OneDriveSetup.exe') -ErrorAction SilentlyContinue | Sort-Object -Property FullName -Descending)) {
        [pscustomobject]@{ Path = $file.FullName; Kind = 'Machine'; Arguments = '/uninstall /allusers' }
    }
    $user = Join-Path ([Environment]::GetFolderPath('LocalApplicationData')) 'Microsoft\OneDrive'
    foreach ($file in @(Get-ChildItem -Path (Join-Path $user '*\OneDriveSetup.exe') -ErrorAction SilentlyContinue | Sort-Object -Property FullName -Descending)) {
        [pscustomobject]@{ Path = $file.FullName; Kind = 'User'; Arguments = '/uninstall' }
    }
    $windows = [Environment]::GetFolderPath('Windows')
    foreach ($path in @((Join-Path $windows 'System32\OneDriveSetup.exe'), (Join-Path $windows 'SysWOW64\OneDriveSetup.exe'))) {
        if (Test-Path -LiteralPath $path -PathType Leaf) { [pscustomobject]@{ Path = $path; Kind = 'System'; Arguments = '/uninstall' } }
    }
}

function Uninstall-OneDrive {
    <#
        Retire le client OneDrive avec le désinstalleur de SON installation : pour tous
        (Program Files, /allusers) ou de la session (LocalAppData) ; celui de Windows (System32)
        seulement si le client est encore là après. Chaque exécutable est vérifié juste avant son
        lancement (un premier désinstalleur peut avoir supprimé le suivant, journal réel du 23/11),
        et l'on s'arrête dès que le client a disparu (Get-OneDriveClientState). Un échec n'arrête
        pas les essais suivants (journal réel du 02/12 : System32 en échec, Program Files jamais essayé).
        Client absent = déjà désinstallé. Erreur si le client reste après tous les essais.
        Renvoie { Changed, Uninstaller }.
    #>
    [CmdletBinding()]
    param($Log)
    if (-not (Get-OneDriveClientState).Present) { return [pscustomobject]@{ Changed = $false; Uninstaller = $null } }
    [void](Stop-ProcessByName -Name 'OneDrive')
    $problems = New-Object System.Collections.Generic.List[string]
    foreach ($setup in @(Get-OneDriveSetupPath)) {
        if (-not (Test-Path -LiteralPath $setup.Path -PathType Leaf)) { continue }
        try {
            [void](Invoke-ExternalProcess -FilePath $setup.Path -ArgumentList $setup.Arguments -TimeoutMinutes 15 -Log $Log)
        } catch {
            $problems.Add(('{0} : {1}' -f $setup.Path, $_.Exception.Message))
            if ($Log) { Write-RunLog -Log $Log -Level ATTN -Message ('OneDrive : {0} ; essai du désinstalleur suivant' -f $_.Exception.Message) }
        }
        if (-not (Get-OneDriveClientState).Present) {
            if ($Log) { Write-RunLog -Log $Log -Message ('OneDrive retiré par {0} {1}' -f $setup.Path, $setup.Arguments) }
            return [pscustomobject]@{ Changed = $true; Uninstaller = $setup.Path }
        }
    }
    $state = Get-OneDriveClientState
    if ($state.Present) {
        $detail = if ($problems.Count) { ' ; ' + ($problems -join ' ; ') } else { '' }
        throw ('OneDrive toujours installé ({0}){1}' -f ($state.Reasons -join ', '), $detail)
    }
    return [pscustomobject]@{ Changed = $true; Uninstaller = $null }
}

function Get-OneDriveClientState {
    <#
        OneDrive encore présent pour le compte qui exécute l'outil : client installé (OneDrive.exe
        par utilisateur ou pour tous) et processus en cours. L'installateur OneDriveSetup.exe de
        Windows n'est pas compté : il reste après la désinstallation.
        Renvoie { Present, Reasons }. Sert de garde avant de supprimer le dossier OneDrive (audit BUG-003).
    #>
    [CmdletBinding()]
    param()
    $reasons = New-Object System.Collections.Generic.List[string]
    $clients = @(
        (Join-Path ([Environment]::GetFolderPath('LocalApplicationData')) 'Microsoft\OneDrive\OneDrive.exe'),
        (Join-Path ([Environment]::GetFolderPath('ProgramFiles')) 'Microsoft OneDrive\OneDrive.exe')
    )
    foreach ($client in $clients) {
        if (Test-Path -LiteralPath $client -PathType Leaf) { $reasons.Add("client installé : $client") }
    }
    $running = @(Get-Process -Name 'OneDrive' -ErrorAction SilentlyContinue)
    if ($running.Count -gt 0) { $reasons.Add(('{0} processus OneDrive en cours' -f $running.Count)) }
    return [pscustomobject]@{ Present = ($reasons.Count -gt 0); Reasons = $reasons.ToArray() }
}

function Remove-DefaultProfileOneDriveRun {
    <#
        Retire la valeur Run\OneDriveSetup du profil par défaut (sinon OneDrive se réinstalle à
        chaque nouveau profil). La ruche est toujours déchargée, même en cas d'erreur.
        Renvoie { Changed }.
    #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)][string]$DefaultProfilePath,
        $Log
    )
    $hive = Join-Path $DefaultProfilePath 'NTUSER.DAT'
    if (-not (Test-Path -LiteralPath $hive -PathType Leaf)) { throw "Ruche du profil par défaut introuvable : $hive" }

    $reg = Get-SystemExecutablePath -Name 'reg.exe'
    $mount = 'HKU\FastPrepareDefault'
    [void](Invoke-ExternalProcess -FilePath $reg -ArgumentList ('load {0} "{1}"' -f $mount, $hive) -TimeoutMinutes 2 -Log $Log)
    $changed = $false
    try {
        $runKey = 'Registry::HKEY_USERS\FastPrepareDefault\Software\Microsoft\Windows\CurrentVersion\Run'
        if ((Test-Path -LiteralPath $runKey) -and $null -ne (Get-ItemProperty -LiteralPath $runKey -Name 'OneDriveSetup' -ErrorAction SilentlyContinue)) {
            Remove-ItemProperty -LiteralPath $runKey -Name 'OneDriveSetup' -ErrorAction Stop
            $changed = $true
        }
    } finally {
        # Libère les poignées PowerShell sur la ruche avant de la décharger.
        [GC]::Collect()
        [GC]::WaitForPendingFinalizers()
        [void](Invoke-ExternalProcess -FilePath $reg -ArgumentList "unload $mount" -TimeoutMinutes 2 -Log $Log)
    }
    return [pscustomobject]@{ Changed = $changed }
}
