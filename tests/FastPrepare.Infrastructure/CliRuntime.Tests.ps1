<#
    Accès système de l'exécution par la CLI (DEC41) : verrou de préparation, fichier d'état,
    identité d'un processus. Le verrou est testé sous un nom propre au test (jamais celui de
    l'outil) ; les fichiers sont écrits dans le dossier de test.
#>
BeforeAll {
    . (Join-Path $PSScriptRoot '..\TestHelpers.ps1')
    Import-FastPrepareModule Core, Infrastructure
}

Describe 'Enter-PreparationLock / Exit-PreparationLock' {
    It 'pris une fois, refusé à un second fil tant qu''il est tenu, repris une fois rendu' {
        InModuleScope FastPrepare.Infrastructure {
            $saved = $script:PreparationLockName
            $script:PreparationLockName = 'Local\FastPrepare.Test.{0}' -f [guid]::NewGuid().ToString('N')
            try {
                $first = Enter-PreparationLock
                $first.Acquired | Should -BeTrue
                $first.Abandoned | Should -BeFalse
                # Un mutex est réentrant pour son propriétaire : la tentative concurrente vient d'un autre
                # fil (nouvel espace d'exécution PowerShell, sur son propre fil).
                $other = [powershell]::Create()
                try {
                    [void]$other.AddScript('param($n) $m = New-Object System.Threading.Mutex($false, $n); try { $m.WaitOne(0) } finally { $m.Dispose() }').AddArgument($script:PreparationLockName)
                    @($other.Invoke())[0] | Should -BeFalse
                } finally {
                    $other.Dispose()
                }
                Exit-PreparationLock -Lock $first
                $first.Acquired | Should -BeFalse
                $again = Enter-PreparationLock
                $again.Acquired | Should -BeTrue
                Exit-PreparationLock -Lock $again
                { Exit-PreparationLock -Lock $again } | Should -Not -Throw
                { Exit-PreparationLock -Lock $null } | Should -Not -Throw
            } finally {
                $script:PreparationLockName = $saved
            }
        }
    }
}

Describe 'Write-CliStateFile / Read-CliStateFile' {
    It 'création du dossier, remplacement complet, UTF-8 sans BOM, aucun fichier temporaire laissé' {
        $path = Join-Path $TestDrive 'logs\cli\etat.json'
        Write-CliStateFile -Path $path -Text '{ "runState": "running", "cible": "Éditeur" }'
        Write-CliStateFile -Path $path -Text '{ "runState": "completed" }'
        Read-CliStateFile -Path $path | Should -Be '{ "runState": "completed" }'
        [System.IO.File]::ReadAllBytes($path)[0] | Should -Be ([byte][char]'{')
        Test-Path -LiteralPath ($path + '.tmp') | Should -BeFalse
        Write-CliStateFile -Path $path -Text '{ "cible": "Éditeur" }'
        Read-CliStateFile -Path $path | Should -Match 'Éditeur'
    }

    It 'fichier absent : $null ; fichier trop gros ou non UTF-8 : erreur' {
        Read-CliStateFile -Path (Join-Path $TestDrive 'absent.json') | Should -BeNullOrEmpty
        $latin = Join-Path $TestDrive 'latin1.json'
        [System.IO.File]::WriteAllBytes($latin, [byte[]](0x7B, 0x22, 0xE9, 0x22, 0x7D))
        { Read-CliStateFile -Path $latin } | Should -Throw
        $big = Join-Path $TestDrive 'gros.json'
        [System.IO.File]::WriteAllText($big, ('a' * 1048577))
        { Read-CliStateFile -Path $big } | Should -Throw '*volumineux*'
    }
}

Describe 'Identité d''un processus (status)' {
    It 'processus courant reconnu ; heure de démarrage différente ou numéro libre : arrêté' {
        $identity = Get-CurrentProcessIdentity
        $identity.Id | Should -Be $PID
        Test-ProcessIdentity -Id $identity.Id -StartTicks $identity.StartTicks | Should -BeTrue
        Test-ProcessIdentity -Id $identity.Id -StartTicks ($identity.StartTicks - 1) | Should -BeFalse
        Test-ProcessIdentity -Id 2147483646 -StartTicks 1 | Should -BeFalse
    }
}
