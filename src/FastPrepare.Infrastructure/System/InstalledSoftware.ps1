<#
    Lecture des logiciels installés, comme le Panneau de configuration. Aucune décision ici :
    la stratégie de désinstallation est choisie par FastPrepare.Core (Resolve-UninstallStrategy).
#>

# Les mêmes clés que « Programmes et fonctionnalités » : machine 64 et 32 bits, utilisateur 64 et 32 bits.
$script:UninstallRegistryPaths = @(
    'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall\*',
    'HKLM:\SOFTWARE\WOW6432Node\Microsoft\Windows\CurrentVersion\Uninstall\*',
    'HKCU:\SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall\*',
    'HKCU:\SOFTWARE\WOW6432Node\Microsoft\Windows\CurrentVersion\Uninstall\*'
)

# La signature « Nullsoft » figure dans l'en-tête de l'exécutable NSIS : inutile de lire le fichier entier.
$script:NsisProbeBytes = 512KB

function Get-UninstallEntry {
    <#
        Entrées de désinstallation affichées par « Programmes et fonctionnalités » : un nom affiché,
        une commande de désinstallation (ou une inscription Windows Installer), sans composants
        système, mises à jour, correctifs ni sous-composants. Dédoublonnées par nom + version + portée
        (poste ou utilisateur) : une même application inscrite pour le poste et pour l'utilisateur
        reste deux lignes, comme dans Windows (point C1, décembre 2026).
    #>
    [CmdletBinding()]
    param()

    $seen = @{}
    $entries = New-Object System.Collections.Generic.List[object]
    foreach ($entry in (Get-ItemProperty -Path $script:UninstallRegistryPaths -ErrorAction SilentlyContinue)) {
        # Nom localisé (« @C:\Windows\System32\mstsc.exe,-4000 ») : Windows l'affiche à la place de
        # DisplayName, ou à défaut de DisplayName (Connexion Bureau à distance sous Windows 11).
        if ($entry.PSObject.Properties['DisplayName_Localized'] -and $entry.DisplayName_Localized) {
            $localized = Resolve-IndirectString -Value ([string]$entry.DisplayName_Localized)
            if ($localized) { $entry | Add-Member -NotePropertyName DisplayName -NotePropertyValue $localized -Force }
        }
        if (-not (Test-UninstallEntryVisible -Entry $entry)) { continue }
        $scope = if ([string]$entry.PSPath -match 'HKEY_CURRENT_USER') { 'utilisateur' } else { 'poste' }
        $key = '{0}|{1}|{2}' -f $entry.DisplayName, $entry.DisplayVersion, $scope
        if ($seen.ContainsKey($key)) { continue }
        $seen[$key] = $true
        $entries.Add($entry)
    }
    return $entries.ToArray()
}

function Resolve-IndirectString {
    <#
        Texte d'une ressource indirecte « @fichier,-id » (SHLoadIndirectString de shlwapi.dll, la
        fonction qu'utilise Windows). Valeur directe rendue telle quelle ; $null si illisible.
    #>
    [CmdletBinding()]
    [OutputType([string])]
    param([AllowEmptyString()][string]$Value)
    if (-not $Value.StartsWith('@')) { return $Value }
    if (-not ('FastPrepare.IndirectString' -as [type])) {
        Add-Type -Namespace FastPrepare -Name IndirectString -MemberDefinition @'
[DllImport("shlwapi.dll", CharSet = CharSet.Unicode, ExactSpelling = true)]
public static extern int SHLoadIndirectString(string pszSource, System.Text.StringBuilder pszOutBuf, int cchOutBuf, System.IntPtr ppvReserved);
'@
    }
    $buffer = New-Object System.Text.StringBuilder 1024
    $hr = [FastPrepare.IndirectString]::SHLoadIndirectString([Environment]::ExpandEnvironmentVariables($Value), $buffer, $buffer.Capacity, [IntPtr]::Zero)
    if ($hr -ne 0) { return $null }
    return $buffer.ToString()
}

function Test-UninstallEntryVisible {
    <# Mêmes filtres que « Programmes et fonctionnalités » pour une entrée de la clé Uninstall. #>
    [CmdletBinding()]
    [OutputType([bool])]
    param([Parameter(Mandatory)]$Entry)
    $read = { param($name) if ($Entry.PSObject.Properties[$name]) { $Entry.$name } else { $null } }
    if (-not [string](& $read 'DisplayName')) { return $false }
    if ([string](& $read 'SystemComponent') -eq '1') { return $false }
    if ((& $read 'ParentKeyName') -or (& $read 'ParentDisplayName')) { return $false }
    if ([string](& $read 'ReleaseType') -match 'Update|Hotfix') { return $false }
    # Sans commande de désinstallation, Windows ne l'affiche pas (sauf produit Windows Installer).
    if (-not [string](& $read 'UninstallString') -and [string](& $read 'WindowsInstaller') -ne '1') { return $false }
    return $true
}

function Get-ExecutableProbe {
    <# Examine un désinstalleur : { Path, Exists, IsNsis }. Ne lit que l'en-tête du fichier. #>
    [CmdletBinding()]
    param([Parameter(Mandatory)][string]$Path)

    $result = [pscustomobject]@{ Path = $Path; Exists = $false; IsNsis = $false }
    if (-not (Test-Path -LiteralPath $Path -PathType Leaf)) { return $result }
    $result.Exists = $true

    $stream = $null
    try {
        $stream = [System.IO.File]::Open($Path, [System.IO.FileMode]::Open, [System.IO.FileAccess]::Read, [System.IO.FileShare]::ReadWrite)
        $length = [int][Math]::Min($stream.Length, $script:NsisProbeBytes)
        $buffer = New-Object byte[] $length
        $read = $stream.Read($buffer, 0, $length)
        $text = [System.Text.Encoding]::ASCII.GetString($buffer, 0, $read)
        $result.IsNsis = ($text.IndexOf('Nullsoft', [System.StringComparison]::Ordinal) -ge 0)
    } catch {
        $result.IsNsis = $false
    } finally {
        if ($stream) { $stream.Dispose() }
    }
    return $result
}

function Get-MsiProductCodeByName {
    <# Codes produit MSI des entrées de désinstallation dont le nom affiché est exactement -DisplayName. #>
    [CmdletBinding()]
    [OutputType([string[]])]
    param([Parameter(Mandatory)][string]$DisplayName)
    $codes = foreach ($entry in (Get-ItemProperty -Path $script:UninstallRegistryPaths -ErrorAction SilentlyContinue)) {
        if ([string]$entry.DisplayName -ne $DisplayName) { continue }
        $code = Get-UninstallMsiProductCode -Entry $entry
        if ($code) { $code }
    }
    return @($codes | Sort-Object -Unique)
}

function Uninstall-MsiProduct {
    <# msiexec /x {GUID} /qn /norestart ; produit déjà absent (1605) = succès. Renvoie { RebootRequired }. #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)][ValidatePattern('^\{[0-9A-Fa-f-]{36}\}$')][string]$ProductCode,
        $Log
    )
    $result = Invoke-ExternalProcess -FilePath (Get-SystemExecutablePath -Name 'msiexec.exe') -ArgumentList ('/x {0} /qn /norestart' -f $ProductCode) `
        -SuccessExitCode 0, 1605 -TimeoutMinutes 60 -Log $Log
    return [pscustomobject]@{ RebootRequired = $result.RebootRequired }
}

function Invoke-UninstallCommand {
    <#
        Exécute la commande de désinstallation choisie par Resolve-UninstallStrategy (FastPrepare.Core).
        msiexec est toujours pris dans System32 ; une commande non analysable n'est pas lancée
        (erreur : à faire à la main ; audit SEC-001, DEC36). -Interactive : l'assistant de
        l'application est affiché et attendu.
        Programme de désinstallation absent : rien n'est lancé, MissingPath le donne (entrée
        orpheline, ou déjà retirée par une action précédente : à l'appelant de trancher).
        Renvoie { RebootRequired, ExitCode, MissingPath }.
    #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)][string]$Command,
        [switch]$Interactive,
        $Log
    )
    $timeout = if ($Interactive) { 120 } else { 60 }
    try {
        $parsed = Split-CommandLine -CommandLine $Command
    } catch {
        # Plus de repli cmd.exe /c (audit SEC-001) : une ligne illisible n'est jamais confiée à un shell administrateur.
        throw ('commande de désinstallation non analysable, non lancée : à désinstaller à la main depuis Paramètres › Applications ({0})' -f $_.Exception.Message)
    }

    $filePath = $parsed.FilePath
    $successCodes = @(0)
    if ([System.IO.Path]::GetFileName($filePath) -match '^(?i)msiexec(\.exe)?$') {
        $filePath = Get-SystemExecutablePath -Name 'msiexec.exe'
        # 1605 : produit non inscrit pour ce compte ; l'appelant regarde si l'entrée est encore là.
        $successCodes = @(0, 1605)
    } elseif ([System.IO.Path]::IsPathRooted($filePath) -and -not (Test-Path -LiteralPath $filePath -PathType Leaf)) {
        return [pscustomobject]@{ RebootRequired = $false; ExitCode = $null; MissingPath = $filePath }
    }
    $result = Invoke-ExternalProcess -FilePath $filePath -ArgumentList $parsed.Arguments -SuccessExitCode $successCodes -Interactive:$Interactive -TimeoutMinutes $timeout -Log $Log
    return [pscustomobject]@{ RebootRequired = $result.RebootRequired; ExitCode = $result.ExitCode; MissingPath = $null }
}

function Test-UninstallEntryPresent {
    <# Vrai si le logiciel figure encore dans les entrées de désinstallation (nom exact, version si donnée). #>
    [CmdletBinding()]
    [OutputType([bool])]
    param(
        [Parameter(Mandatory)][string]$DisplayName,
        [AllowEmptyString()][string]$DisplayVersion
    )
    return (@(Get-UninstallEntry | Where-Object { $_.DisplayName -eq $DisplayName -and (-not $DisplayVersion -or [string]$_.DisplayVersion -eq $DisplayVersion) }).Count -gt 0)
}

function Wait-UninstallEntryRemoval {
    <#
        Attend que le logiciel disparaisse de la liste des programmes installés (certains
        désinstalleurs, NSIS notamment, rendent la main avant d'avoir fini). Vrai s'il a disparu.
    #>
    [CmdletBinding()]
    [OutputType([bool])]
    param(
        [Parameter(Mandatory)][string]$DisplayName,
        [AllowEmptyString()][string]$DisplayVersion = '',
        [int]$TimeoutSeconds = 120,
        [int]$PollSeconds = 2
    )
    $deadline = (Get-Date).AddSeconds($TimeoutSeconds)
    do {
        $present = @(Get-UninstallEntry | Where-Object { $_.DisplayName -eq $DisplayName -and (-not $DisplayVersion -or [string]$_.DisplayVersion -eq $DisplayVersion) })
        if ($present.Count -eq 0) { return $true }
        if ((Get-Date) -ge $deadline) { return $false }
        Start-Sleep -Seconds $PollSeconds
    } while ($true)
}
