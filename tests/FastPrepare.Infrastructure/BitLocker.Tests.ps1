BeforeAll {
    . (Join-Path $PSScriptRoot '..\TestHelpers.ps1')
    Import-FastPrepareModule Infrastructure
}

Describe 'Get-BitLockerState (CIM simulé, jamais le vrai poste)' {
    It 'lit l''état de conversion et de protection du lecteur système' {
        # Instance en mémoire seulement (-ClientOnly) : aucun accès au vrai poste.
        Mock -ModuleName FastPrepare.Infrastructure Get-CimInstance { New-CimInstance -ClassName 'Win32_EncryptableVolume' -Namespace 'root\cimv2\Security\MicrosoftVolumeEncryption' -ClientOnly -Property @{ DriveLetter = 'C:'; ProtectionStatus = [uint32]1 } }
        Mock -ModuleName FastPrepare.Infrastructure Invoke-CimMethod { [pscustomobject]@{ ConversionStatus = 1 } }
        $state = Get-BitLockerState -Drive 'C:'
        $state.Available | Should -BeTrue
        $state.ConversionStatus | Should -Be 1
        $state.ProtectionStatus | Should -Be 1
        Should -Invoke -ModuleName FastPrepare.Infrastructure Get-CimInstance -Times 1 -ParameterFilter { $Namespace -eq 'root\cimv2\Security\MicrosoftVolumeEncryption' -and $Filter -eq "DriveLetter = 'C:'" }
    }
    It 'classe absente ou accès refusé : indisponible avec le motif, pas « non chiffré »' {
        Mock -ModuleName FastPrepare.Infrastructure Get-CimInstance { throw 'Classe non valide' }
        $state = Get-BitLockerState -Drive 'C:'
        $state.Available | Should -BeFalse
        $state.ConversionStatus | Should -BeNullOrEmpty
        $state.Reason | Should -Match 'Classe non valide'
    }
}
