BeforeAll {
    . (Join-Path $PSScriptRoot '..\TestHelpers.ps1')
    Import-FastPrepareModule Core
}

Describe 'Test-DefaultComputerName (rappel du renommage)' {
    It '<Name> : nom attribué par Windows' -ForEach @(
        @{ Name = 'DESKTOP-7Q4K2LM' }
        @{ Name = 'LAPTOP-AB12CD34' }
        @{ Name = 'desktop-7q4k2lm' }
    ) {
        Test-DefaultComputerName -Name $Name | Should -BeTrue
    }

    It '<Name> : poste déjà renommé' -ForEach @(
        @{ Name = 'PC-0042' }
        @{ Name = 'ACCUEIL-01' }
        @{ Name = 'DESKTOP-01' }
        @{ Name = 'DESKTOPS-7Q4K2LM' }
        @{ Name = '' }
    ) {
        Test-DefaultComputerName -Name $Name | Should -BeFalse
    }
}

Describe 'Test-ComputerNameConvention (B2)' {
    It '<Name> : <Expected>' -ForEach @(
        @{ Name = 'LP-ID00001'; Expected = $true }
        @{ Name = 'ID00001'; Expected = $true }
        @{ Name = 'lp-id00001'; Expected = $true }
        @{ Name = 'LP-ID0001'; Expected = $false }
        @{ Name = 'LP-ID000012'; Expected = $false }
        @{ Name = 'DESKTOP-ABC1234'; Expected = $false }
        @{ Name = ''; Expected = $false }
    ) {
        Test-ComputerNameConvention -Name $Name -Pattern '^(LP-)?ID\d{5}$' | Should -Be $Expected
    }
    It 'sans convention configurée : $null (aucun badge)' {
        Test-ComputerNameConvention -Name 'POSTE1' -Pattern '' | Should -BeNullOrEmpty
    }
}

Describe 'Format-BitLockerState (B1)' {
    It '<Conversion>/<Protection> : <Text> (<Level>)' -ForEach @(
        @{ Conversion = 1; Protection = 1; Text = 'Chiffré, protection active'; Level = 'OK' }
        @{ Conversion = 1; Protection = 0; Text = 'Chiffré, protection suspendue'; Level = 'ATTN' }
        @{ Conversion = 0; Protection = 0; Text = 'Non chiffré'; Level = 'ATTN' }
        @{ Conversion = 2; Protection = 0; Text = 'Chiffrement en cours'; Level = 'ATTN' }
    ) {
        $state = Format-BitLockerState -Available $true -ConversionStatus $Conversion -ProtectionStatus $Protection
        $state.Text | Should -Be $Text
        $state.Level | Should -Be $Level
    }
    It 'illisible : « état inconnu », jamais « non chiffré »' {
        $state = Format-BitLockerState -Available $false -ConversionStatus $null -ProtectionStatus $null -Reason 'classe absente'
        $state.Text | Should -Be 'État inconnu (classe absente)'
        $state.Level | Should -Be 'INFO'
    }
}
