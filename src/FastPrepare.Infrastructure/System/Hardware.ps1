<#
    Identité matérielle et logicielle du poste.
#>

function Get-MachineIdentity {
    <# Constructeur, modèle, numéro de série, libellé de Windows et nom d'hôte actuel. #>
    [CmdletBinding()]
    param()

    $cs = Get-CimInstance -ClassName Win32_ComputerSystem -ErrorAction SilentlyContinue
    $bios = Get-CimInstance -ClassName Win32_BIOS -ErrorAction SilentlyContinue
    $os = Get-CimInstance -ClassName Win32_OperatingSystem -ErrorAction SilentlyContinue
    $currentVersion = Get-ItemProperty -Path 'HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion' -ErrorAction SilentlyContinue

    $osLabel = ('{0} {1}' -f $os.Caption, $currentVersion.DisplayVersion) -replace '^Microsoft\s+', ''
    return [pscustomobject]@{
        PSTypeName   = 'FastPrepare.MachineIdentity'
        Manufacturer = ([string]$cs.Manufacturer).Trim()
        Model        = ([string]$cs.Model).Trim()
        Serial       = ([string]$bios.SerialNumber).Trim()
        OsLabel      = $osLabel.Trim()
        HostName     = $env:COMPUTERNAME
    }
}

function Get-BitLockerState {
    <#
        État BitLocker du lecteur système, en lecture seule (aucune action) : classe CIM
        Win32_EncryptableVolume (espace root\cimv2\Security\MicrosoftVolumeEncryption, droits
        d'administrateur requis, absente des éditions sans BitLocker).
        Renvoie { Available, ConversionStatus, ProtectionStatus, Reason }.
    #>
    [CmdletBinding()]
    param([string]$Drive = $env:SystemDrive)
    $state = [pscustomobject]@{ Available = $false; ConversionStatus = $null; ProtectionStatus = $null; Reason = $null }
    try {
        $volume = Get-CimInstance -Namespace 'root\cimv2\Security\MicrosoftVolumeEncryption' -ClassName 'Win32_EncryptableVolume' -Filter ("DriveLetter = '{0}'" -f $Drive) -ErrorAction Stop | Select-Object -First 1
        if (-not $volume) { $state.Reason = 'volume système introuvable'; return $state }
        $conversion = Invoke-CimMethod -InputObject $volume -MethodName 'GetConversionStatus' -ErrorAction Stop
        $state.ConversionStatus = [int]$conversion.ConversionStatus
        $state.ProtectionStatus = [int]$volume.ProtectionStatus
        $state.Available = $true
    } catch {
        $state.Reason = 'BitLocker non lisible sur ce poste : ' + $_.Exception.Message
    }
    return $state
}
