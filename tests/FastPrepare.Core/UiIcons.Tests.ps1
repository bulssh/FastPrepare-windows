BeforeAll {
    . (Join-Path $PSScriptRoot '..\TestHelpers.ps1')
    Import-FastPrepareModule Core
}

Describe 'Icônes (G1)' {
    It 'chaque page du parcours et hors parcours a une icône' {
        foreach ($page in (Get-WizardPage)) { Get-UiIcon -Id ('page:' + $page.Id) | Should -Not -BeNullOrEmpty -Because $page.Id }
    }
    It 'glyphes dans la zone privée des polices d''icônes (U+E000 à U+F8FF)' {
        foreach ($id in (Get-UiIconId)) {
            $code = [int][char](Get-UiIcon -Id $id)
            $code | Should -BeGreaterOrEqual 0xE000
            $code | Should -BeLessOrEqual 0xF8FF
        }
    }
    It 'identifiant inconnu : pas d''icône' {
        Get-UiIcon -Id 'inconnue' | Should -BeNullOrEmpty
    }
}