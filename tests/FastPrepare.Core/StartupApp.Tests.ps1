BeforeAll {
    . (Join-Path $PSScriptRoot '..\TestHelpers.ps1')
    Import-FastPrepareModule Core
}

Describe 'Applications au démarrage : état StartupApproved (C2, DEC40)' {
    It 'valeur absente ou premier octet pair : activée ; impair : désactivée' {
        Test-StartupApprovedEnabled -Value $null | Should -BeTrue
        Test-StartupApprovedEnabled -Value ([byte[]](2, 0, 0, 0)) | Should -BeTrue
        Test-StartupApprovedEnabled -Value ([byte[]](6, 0, 0, 0)) | Should -BeTrue
        Test-StartupApprovedEnabled -Value ([byte[]](3, 0, 0, 0)) | Should -BeFalse
        Test-StartupApprovedEnabled -Value ([byte[]](7, 0, 0, 0)) | Should -BeFalse
    }
    It 'valeur « désactivée » : 03 00 00 00 puis l''heure, comme le Gestionnaire des tâches' {
        $now = [datetime]::new(2026, 12, 5, 12, 0, 0, [DateTimeKind]::Utc)
        $value = New-StartupApprovedDisabledValue -Now $now
        $value.Length | Should -Be 12
        @($value[0..3]) | Should -Be @(3, 0, 0, 0)
        [System.BitConverter]::ToInt64($value, 4) | Should -Be $now.ToFileTimeUtc()
        Test-StartupApprovedEnabled -Value $value | Should -BeFalse
    }
    It 'sous-clé selon la source' {
        Get-StartupApprovedLocation -Kind Run32 | Should -Be 'SOFTWARE\Microsoft\Windows\CurrentVersion\Explorer\StartupApproved\Run32'
    }
    It 'libellé : nom, portée, source' {
        Format-StartupAppLabel -App ([pscustomobject]@{ Name = 'Outil'; Scope = 'User'; Kind = 'StartupFolder' }) | Should -Be 'Outil (session ouverte, dossier Démarrage)'
    }
}