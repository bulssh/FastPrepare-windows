<#
    Applications au démarrage (point C2, décembre 2026) : lecture des mêmes sources que l'onglet
    « Applications de démarrage » du Gestionnaire des tâches, et désactivation comme lui, en
    écrivant seulement la valeur StartupApproved (DEC40). Rien n'est supprimé : ni la valeur Run,
    ni le raccourci du dossier Démarrage. Portée (décision du 24/11) : tout le poste, plus la
    session ouverte (sa ruche HKEY_USERS\<SID> et son dossier Démarrage).
#>

function Get-StartupApp {
    <#
        Applications au démarrage : { Name, Command, Kind (Run | Run32 | StartupFolder), Scope
        (Machine | User), ApprovedKey, ValueName, Enabled }. -UserSid et -UserProfilePath : la
        session ouverte (Get-InteractiveUser) ; sans eux, seulement le poste.
    #>
    [CmdletBinding()]
    param(
        [string]$UserSid,
        [string]$UserProfilePath
    )
    $sources = New-Object System.Collections.Generic.List[object]
    $sources.Add(@{ Path = 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Run'; Kind = 'Run'; Scope = 'Machine'; Root = 'HKLM:' })
    $sources.Add(@{ Path = 'HKLM:\SOFTWARE\WOW6432Node\Microsoft\Windows\CurrentVersion\Run'; Kind = 'Run32'; Scope = 'Machine'; Root = 'HKLM:' })
    $sources.Add(@{ Folder = [Environment]::GetFolderPath('CommonStartup'); Kind = 'StartupFolder'; Scope = 'Machine'; Root = 'HKLM:' })
    if ($UserSid) {
        $userRoot = 'Registry::HKEY_USERS\{0}' -f $UserSid
        $sources.Add(@{ Path = "$userRoot\Software\Microsoft\Windows\CurrentVersion\Run"; Kind = 'Run'; Scope = 'User'; Root = $userRoot })
        if ($UserProfilePath) {
            $sources.Add(@{ Folder = (Join-Path $UserProfilePath 'AppData\Roaming\Microsoft\Windows\Start Menu\Programs\Startup'); Kind = 'StartupFolder'; Scope = 'User'; Root = $userRoot })
        }
    }

    foreach ($source in $sources) {
        $approvedKey = Join-Path $source.Root (Get-StartupApprovedLocation -Kind $source.Kind)
        $approved = Get-ItemProperty -LiteralPath $approvedKey -ErrorAction SilentlyContinue
        $items = @()
        if ($source.ContainsKey('Path')) {
            $values = Get-ItemProperty -LiteralPath $source.Path -ErrorAction SilentlyContinue
            if ($values) {
                $items = @($values.PSObject.Properties | Where-Object { $_.Name -notlike 'PS*' } | ForEach-Object { @{ Name = $_.Name; Command = [string]$_.Value } })
            }
        } elseif ($source.Folder -and (Test-Path -LiteralPath $source.Folder -PathType Container)) {
            $items = @(Get-ChildItem -LiteralPath $source.Folder -File -ErrorAction SilentlyContinue | Where-Object { $_.Name -ne 'desktop.ini' } |
                    ForEach-Object { @{ Name = $_.Name; Command = $_.FullName } })
        }
        foreach ($item in $items) {
            $state = $null
            if ($approved -and $approved.PSObject.Properties[$item.Name]) { $state = [byte[]]$approved.($item.Name) }
            [pscustomobject]@{
                PSTypeName  = 'FastPrepare.StartupApp'
                # Raccourci du dossier Démarrage : nom sans « .lnk » ; valeur Run : nom tel quel.
                Name        = $(if ($source.Kind -eq 'StartupFolder') { [System.IO.Path]::GetFileNameWithoutExtension($item.Name) } else { $item.Name })
                ValueName   = $item.Name
                Command     = $item.Command
                Kind        = $source.Kind
                Scope       = $source.Scope
                ApprovedKey = $approvedKey
                Enabled     = (Test-StartupApprovedEnabled -Value $state)
            }
        }
    }
}

function Disable-StartupApp {
    <#
        Désactive une application au démarrage comme le Gestionnaire des tâches : écrit la valeur
        « désactivée » dans sa clé StartupApproved (créée au besoin), puis relit l'état. Ne supprime
        rien. Renvoie { Changed } ; erreur si l'état relu n'est pas « désactivée ».
    #>
    [CmdletBinding(SupportsShouldProcess)]
    param(
        [Parameter(Mandatory)][string]$ApprovedKey,
        [Parameter(Mandatory)][string]$ValueName
    )
    $current = Get-ItemProperty -LiteralPath $ApprovedKey -ErrorAction SilentlyContinue
    $before = if ($current -and $current.PSObject.Properties[$ValueName]) { [byte[]]$current.$ValueName } else { $null }
    if (-not (Test-StartupApprovedEnabled -Value $before)) { return [pscustomobject]@{ Changed = $false } }
    if (-not $PSCmdlet.ShouldProcess("$ApprovedKey\$ValueName", 'Désactivation au démarrage')) { return [pscustomobject]@{ Changed = $false } }
    if (-not (Test-Path -LiteralPath $ApprovedKey)) { New-Item -Path $ApprovedKey -Force | Out-Null }
    $value = New-StartupApprovedDisabledValue -Now (Get-Date)
    Set-ItemProperty -LiteralPath $ApprovedKey -Name $ValueName -Value $value -Type Binary -ErrorAction Stop
    $after = [byte[]](Get-ItemProperty -LiteralPath $ApprovedKey -ErrorAction Stop).$ValueName
    if (Test-StartupApprovedEnabled -Value $after) { throw "désactivation non constatée : $ValueName" }
    return [pscustomobject]@{ Changed = $true }
}

function Get-UserProfilePath {
    <# Dossier du profil d'un compte (Win32_UserProfile), ou $null. #>
    [CmdletBinding()]
    [OutputType([string])]
    param([Parameter(Mandatory)][string]$Sid)
    $userProfile = Get-CimInstance -ClassName Win32_UserProfile -Filter ("SID='{0}'" -f $Sid) -ErrorAction SilentlyContinue | Select-Object -First 1
    if ($userProfile) { return [string]$userProfile.LocalPath }
    return $null
}
