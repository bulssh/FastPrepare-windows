BeforeAll {
    . (Join-Path $PSScriptRoot '..\TestHelpers.ps1')
    Import-FastPrepareModule Core
    $office = (Get-TestConfig).Office
}

Describe 'Get-OfficeProductId (licences avec / sans Teams)' {
    It '365 avec Teams : O365BusinessRetail' {
        Get-OfficeProductId -Edition (Get-OfficeEdition -OfficeConfig $office -Key 'O365') | Should -Be 'O365BusinessRetail'
    }
    It '365 sans Teams : O365BusinessEEANoTeamsRetail' {
        Get-OfficeProductId -Edition (Get-OfficeEdition -OfficeConfig $office -Key 'O365') -WithoutTeams | Should -Be 'O365BusinessEEANoTeamsRetail'
    }
    It 'refuse « sans Teams » pour une édition qui ne le propose pas' {
        { Get-OfficeProductId -Edition (Get-OfficeEdition -OfficeConfig $office -Key 'LTSC2024') -WithoutTeams } | Should -Throw
    }
    It 'édition inconnue : erreur' {
        { Get-OfficeEdition -OfficeConfig $office -Key 'INCONNUE' } | Should -Throw
    }
}

Describe 'Get-ExcludedOfficeApp' {
    It 'une ExcludeApp par case décochée, dans l''ordre de la configuration' {
        Get-ExcludedOfficeApp -OptionalApp $office.OptionalApps -IncludedId @('Outlook') | Should -Be @('OutlookForWindows', 'OneDrive')
    }
    It 'toutes cochées : aucune exclusion' {
        @(Get-ExcludedOfficeApp -OptionalApp $office.OptionalApps -IncludedId @('OutlookForWindows', 'Outlook', 'OneDrive')).Count | Should -Be 0
    }
}

Describe 'New-OdtInstallXml (XML universel du cahier)' {
    It 'XML valide pour chaque édition, sans Teams, clé ni organisation' -ForEach @(
        @{ Key = 'O365' }, @{ Key = 'LTSC2024' }, @{ Key = 'STD2019' }, @{ Key = 'PP2019' }
    ) {
        $edition = Get-OfficeEdition -OfficeConfig $office -Key $Key
        $text = New-OdtInstallXml -ProductId $edition.ProductId -Channel $edition.Channel -ExcludedApp @('OneDrive')
        $xml = [xml]$text
        $xml.Configuration.Add.OfficeClientEdition | Should -Be '64'
        $xml.Configuration.Add.Channel | Should -Be $edition.Channel
        $xml.Configuration.Add.Product.ID | Should -Be $edition.ProductId
        $xml.Configuration.Add.Product.Language.ID | Should -Be 'MatchOS'
        $xml.Configuration.Add.Product.ExcludeApp.ID | Should -Be 'OneDrive'
        $xml.Configuration.Display.AcceptEULA | Should -Be 'TRUE'
        $text | Should -Not -Match 'Teams|PIDKEY|CompanyName'
    }
    It 'langue de Windows avec une langue de repli (Fallback), comme le recommande Microsoft' {
        $xml = [xml](New-OdtInstallXml -ProductId 'O365BusinessRetail' -Channel 'MonthlyEnterprise')
        $xml.Configuration.Add.Product.Language.Fallback | Should -Be 'en-us'
        ([xml](New-OdtInstallXml -ProductId 'X' -Channel 'Y' -Language 'fr-fr')).Configuration.Add.Product.Language.Fallback | Should -BeNullOrEmpty
    }
    It 'RemoveMSI seulement sur demande, au niveau de Configuration' {
        ([xml](New-OdtInstallXml -ProductId 'X' -Channel 'Y')).Configuration.SelectSingleNode('RemoveMSI') | Should -BeNullOrEmpty
        ([xml](New-OdtInstallXml -ProductId 'X' -Channel 'Y' -RemoveMsi)).Configuration.SelectSingleNode('RemoveMSI') | Should -Not -BeNullOrEmpty
    }
    It 'échappe les caractères spéciaux (construit par System.Xml)' {
        { [xml](New-OdtInstallXml -ProductId 'A&B<C' -Channel 'X') } | Should -Not -Throw
    }
}

Describe 'Test-OfficeMsiProduct (vrais produits Office MSI 2010-2016 seulement)' {
    It 'compte : <Name>' -ForEach @(
        @{ Name = 'Office 2016 Professionnel Plus'; Code = '{90160000-0011-0000-0000-0000000FF1CE}'; Version = '16.0.4266.1001'; System = $null }
        @{ Name = 'Office 2010 Standard'; Code = '{90140000-0012-0000-0000-0000000FF1CE}'; Version = '14.0.4763.1000'; System = 0 }
        @{ Name = 'Office 2013 Famille et Petite Entreprise'; Code = '{91150000-0013-0000-1000-0000000FF1CE}'; Version = ''; System = $null }
    ) {
        Test-OfficeMsiProduct -ProductCode $Code -DisplayName $Name -DisplayVersion $Version -SystemComponent $System | Should -BeTrue
    }
    It 'ne compte pas : <Why>' -ForEach @(
        @{ Why = 'composant de Click-to-Run (Extensibility)'; Name = 'Office 16 Click-to-Run Extensibility Component'; Code = '{90160000-008C-0000-1000-0000000FF1CE}'; Version = '16.0.19029.20000'; System = $null }
        @{ Why = 'composant de Click-to-Run (Licensing)'; Name = 'Office 16 Click-to-Run Licensing Component'; Code = '{90160000-008F-0000-1000-0000000FF1CE}'; Version = '16.0.19029.20000'; System = $null }
        @{ Why = 'composant de Click-to-Run (Localization)'; Name = 'Office 16 Click-to-Run Localization Component'; Code = '{90160000-008C-040C-1000-0000000FF1CE}'; Version = '16.0.19029.20000'; System = $null }
        @{ Why = 'entrée système (invisible dans Programmes et fonctionnalités)'; Name = 'Microsoft Office Proofing (French) 2016'; Code = '{90160000-001F-040C-0000-0000000FF1CE}'; Version = '16.0.4266.1001'; System = 1 }
        @{ Why = 'code d''un autre éditeur'; Name = 'Complément Office d''exemple'; Code = '{A7AB73A3-0000-0000-0000-6AEFFBDE4C91}'; Version = '1.0'; System = $null }
        @{ Why = 'Office 2007 (hors 2010-2016)'; Name = 'Microsoft Office Standard 2007'; Code = '{90120000-0012-0000-0000-0000000FF1CE}'; Version = '12.0.6612.1000'; System = $null }
        @{ Why = 'sans nom affiché'; Name = ''; Code = '{90160000-0011-0000-0000-0000000FF1CE}'; Version = '16.0'; System = $null }
    ) {
        Test-OfficeMsiProduct -ProductCode $Code -DisplayName $Name -DisplayVersion $Version -SystemComponent $System | Should -BeFalse
    }
    It 'liste lisible des produits cités dans les messages' {
        Format-OfficeMsiProduct -Product @([pscustomobject]@{ DisplayName = 'Office A'; ProductCode = '{1}' }, [pscustomobject]@{ DisplayName = 'Office B'; ProductCode = '{2}' }) | Should -Be 'Office A {1} ; Office B {2}'
        Format-OfficeMsiProduct -Product @() | Should -Be 'entrée non précisée'
    }
}
