<#
    Cartes réseau physiques et test de connexion internet.
    Le test est asynchrone (HttpClient) : l'appelant le démarre puis vient lire le résultat,
    sans jamais bloquer le fil de l'interface. Aucun minuteur ici.
#>

function Get-PhysicalAdapter {
    <# Cartes réseau physiques { Name, Description, Mac, Ipv6Enabled }, triées par nom. #>
    [CmdletBinding()]
    param()

    foreach ($adapter in @(Get-NetAdapter -Physical -ErrorAction SilentlyContinue | Sort-Object -Property Name)) {
        $binding = Get-NetAdapterBinding -Name $adapter.Name -ComponentID 'ms_tcpip6' -ErrorAction SilentlyContinue
        [pscustomobject]@{
            PSTypeName  = 'FastPrepare.NetworkAdapter'
            Name        = [string]$adapter.Name
            Description = [string]$adapter.InterfaceDescription
            Mac         = [string]$adapter.MacAddress
            Ipv6Enabled = [bool]($binding -and $binding.Enabled)
        }
    }
}

function Disable-AdapterIpv6 {
    <#
        Désactive IPv6 (liaison ms_tcpip6) sur une carte réseau, puis vérifie le résultat.
        Sans effet si IPv6 y est déjà désactivé. Renvoie { Changed }.
    #>
    [CmdletBinding()]
    param([Parameter(Mandatory)][string]$Name)

    $binding = Get-NetAdapterBinding -Name $Name -ComponentID 'ms_tcpip6' -ErrorAction Stop
    if (-not $binding.Enabled) { return [pscustomobject]@{ Changed = $false } }
    Disable-NetAdapterBinding -Name $Name -ComponentID 'ms_tcpip6' -ErrorAction Stop
    if ((Get-NetAdapterBinding -Name $Name -ComponentID 'ms_tcpip6' -ErrorAction Stop).Enabled) {
        throw "IPv6 toujours actif sur la carte '$Name' après désactivation."
    }
    return [pscustomobject]@{ Changed = $true }
}

function New-ConnectivityProbe {
    <# Prépare une sonde de connexion réutilisable : { Client, Url, Expected, Task }. #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)][string]$Url,
        [Parameter(Mandatory)][string]$Expected,
        [Parameter(Mandatory)][int]$TimeoutSeconds
    )
    $client = New-Object System.Net.Http.HttpClient
    $client.Timeout = [TimeSpan]::FromSeconds($TimeoutSeconds)
    return [pscustomobject]@{
        PSTypeName = 'FastPrepare.ConnectivityProbe'
        Client     = $client
        Url        = $Url
        Expected   = $Expected
        Task       = $null
    }
}

function Start-ConnectivityCheck {
    <# Lance une requête asynchrone (sans effet si une requête est déjà en cours). #>
    [CmdletBinding()]
    param([Parameter(Mandatory)]$Probe)
    if ($null -eq $Probe.Task) {
        $Probe.Task = $Probe.Client.GetStringAsync($Probe.Url)
    }
}

function Read-ConnectivityResult {
    <# 'Pending' tant que la requête est en cours ; sinon 'Ok' ou 'Failed' (et la sonde est prête à relancer). #>
    [CmdletBinding()]
    [OutputType([string])]
    param([Parameter(Mandatory)]$Probe)

    $task = $Probe.Task
    if ($null -eq $task) { return 'Failed' }
    if (-not $task.IsCompleted) { return 'Pending' }

    $ok = $false
    if ($task.Status -eq [System.Threading.Tasks.TaskStatus]::RanToCompletion) {
        $ok = ([string]$task.Result).Contains($Probe.Expected)
    }
    $Probe.Task = $null
    if ($ok) { return 'Ok' }
    return 'Failed'
}

function Close-ConnectivityProbe {
    <# Libère le client HTTP de la sonde. #>
    [CmdletBinding()]
    param([Parameter(Mandatory)]$Probe)
    if ($Probe.Client) { $Probe.Client.Dispose() }
}

# --- Sondes en lecture seule de la page Vérifications (point E1, décembre 2026) ---

function Test-InternetOnce {
    <# Une requête vers l'adresse de test de la connexion : vrai si la réponse contient le texte attendu. #>
    [CmdletBinding()]
    [OutputType([bool])]
    param([Parameter(Mandatory)][string]$Url, [Parameter(Mandatory)][string]$Expected, [int]$TimeoutSeconds = 10)
    $probe = New-ConnectivityProbe -Url $Url -Expected $Expected -TimeoutSeconds $TimeoutSeconds
    try {
        Start-ConnectivityCheck -Probe $probe
        try { [void]$probe.Task.Wait([TimeSpan]::FromSeconds($TimeoutSeconds + 1)) } catch { Write-Verbose $_.Exception.Message }
        return ((Read-ConnectivityResult -Probe $probe) -eq 'Ok')
    } finally {
        Close-ConnectivityProbe -Probe $probe
    }
}

function Resolve-HostAddress {
    <# Adresses IP d'un nom (DNS) ; liste vide si le nom ne se résout pas. #>
    [CmdletBinding()]
    [OutputType([string[]])]
    param([Parameter(Mandatory)][string]$HostName)
    try { return @([System.Net.Dns]::GetHostAddresses($HostName) | ForEach-Object { $_.IPAddressToString }) } catch { return @() }
}

function Test-TcpPort {
    <# Vrai si une connexion TCP s'ouvre vers -HostName:-Port dans le délai (rien n'est envoyé). #>
    [CmdletBinding()]
    [OutputType([bool])]
    param([Parameter(Mandatory)][string]$HostName, [Parameter(Mandatory)][int]$Port, [int]$TimeoutMilliseconds = 3000)
    $client = New-Object System.Net.Sockets.TcpClient
    try {
        $task = $client.ConnectAsync($HostName, $Port)
        return ($task.Wait($TimeoutMilliseconds) -and $client.Connected)
    } catch {
        return $false
    } finally {
        $client.Dispose()
    }
}

function Test-HostPing {
    <# Vrai si l'hôte répond au ping (ICMP) dans le délai. #>
    [CmdletBinding()]
    [OutputType([bool])]
    param([Parameter(Mandatory)][string]$HostName, [int]$TimeoutMilliseconds = 2000)
    $ping = New-Object System.Net.NetworkInformation.Ping
    try { return ($ping.Send($HostName, $TimeoutMilliseconds).Status -eq [System.Net.NetworkInformation.IPStatus]::Success) } catch { return $false } finally { $ping.Dispose() }
}

function Test-SharePath {
    <# Vrai si le partage réseau répond (Test-Path, lecture seule, avec le compte qui exécute l'outil). #>
    [CmdletBinding()]
    [OutputType([bool])]
    param([Parameter(Mandatory)][string]$Path)
    try { return [bool](Test-Path -LiteralPath $Path -ErrorAction Stop) } catch { return $false }
}

function Get-SystemDriveFreeSpace {
    <# Espace libre du lecteur système, en octets. #>
    [CmdletBinding()]
    [OutputType([long])]
    param([string]$Drive = $env:SystemDrive)
    return [long](New-Object System.IO.DriveInfo($Drive)).AvailableFreeSpace
}
