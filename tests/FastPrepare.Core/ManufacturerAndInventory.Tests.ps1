BeforeAll {
    . (Join-Path $PSScriptRoot '..\TestHelpers.ps1')
    Import-FastPrepareModule Core
    $utilities = (Get-TestConfig).Utilities
}

Describe 'Resolve-UtilityKey (présélection, section 5)' {
    It '<Manufacturer> → <Expected>' -ForEach @(
        @{ Manufacturer = 'Dell Inc.'; Expected = 'dell' }
        @{ Manufacturer = 'HP'; Expected = 'hp' }
        @{ Manufacturer = 'Hewlett-Packard'; Expected = 'hp' }
        @{ Manufacturer = 'LENOVO'; Expected = 'lenovo' }
        @{ Manufacturer = 'FUJITSU CLIENT COMPUTING LIMITED'; Expected = 'fujitsu' }
    ) {
        Resolve-UtilityKey -Manufacturer $Manufacturer -Utilities $utilities | Should -Be $Expected
    }
    It 'constructeur inconnu ou vide : aucune présélection' {
        Resolve-UtilityKey -Manufacturer 'Microsoft Corporation' -Utilities $utilities | Should -BeNullOrEmpty
        Resolve-UtilityKey -Manufacturer '' -Utilities $utilities | Should -BeNullOrEmpty
    }
}

Describe 'Inventaire (section 10)' {
    It 'bloc « Libellé : valeur » : N/S puis une ligne MAC par carte, même forme que l''en-tête' {
        $adapters = @([pscustomobject]@{ Name = 'Ethernet'; Mac = '00-11-22-33-44-55' }, [pscustomobject]@{ Name = 'Wi-Fi'; Mac = '66-77-88-99-AA-BB' })
        $lines = (Format-InventoryText -Serial 'SN0000TEST' -Adapter $adapters) -split "`r`n"
        $lines[0] | Should -Be 'N/S          : SN0000TEST'
        $lines[1] | Should -Be 'MAC Ethernet : 00-11-22-33-44-55'
        $lines[2] | Should -Be 'MAC Wi-Fi    : 66-77-88-99-AA-BB'
    }
    It 'export : en-tête puis bloc, tous les « : » dans la même colonne' {
        $identity = [pscustomobject]@{ HostName = 'PC1'; Manufacturer = 'LENOVO'; Model = '20NR' }
        $text = Format-InventoryText -Serial 'SN0000TEST' -Adapter @([pscustomobject]@{ Name = 'Ethernet 2'; Mac = '00-11-22-33-44-55' })
        $content = @(Format-InventoryExport -Identity $identity -InventoryText $text -Date ([datetime]'2026-11-10 10:47'))
        $content[0] | Should -Be 'Date           : 10/11/2026 10:47'
        $lines = @($content[0..3]) + @($content[4] -split "`r`n")
        @($lines | ForEach-Object { $_.IndexOf(' : ') } | Sort-Object -Unique).Count | Should -Be 1
    }
    It 'nom de fichier sûr : <Value> → <Expected>' -ForEach @(
        @{ Value = 'SN0000TEST'; Expected = 'SN0000TEST' }
        @{ Value = 'AB C/D'; Expected = 'AB_C_D' }
        @{ Value = ''; Expected = 'INCONNU' }
        @{ Value = '   '; Expected = 'INCONNU' }
    ) {
        ConvertTo-SafeFileName -Value $Value | Should -Be $Expected
    }
}

Describe 'New-Selection' {
    It 'rien n''est coché par défaut' {
        $s = New-Selection
        $s.PSObject.Properties['HostName'] | Should -BeNullOrEmpty   # renommage hors outil (DEC22)
        $s.VendorUtility.Key | Should -BeNullOrEmpty
        $s.Office.EditionKey | Should -BeNullOrEmpty
        @($s.Software.Items).Count | Should -Be 0
        $s.MicrosoftApps.OneDrive | Should -BeFalse
    }
}
