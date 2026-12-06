<#
    CLI (DEC41) : répartition des actions, projection publique du relevé, erreurs. Le relevé, le
    contexte et les droits sont simulés : aucun test ne lit ni ne modifie le poste qui l'exécute.
#>
BeforeAll {
    . (Join-Path $PSScriptRoot '..\TestHelpers.ps1')
    Import-FastPrepareModule Core, Infrastructure, Application
    $script:M = @{ ModuleName = 'FastPrepare.Application' }
}

Describe 'Invoke-CliCommand : help' {
    It 'contrat complet, sans configuration, sans relevé, sans contexte ; code 0' {
        Mock @M Read-AppConfig { throw 'ne doit pas être lu' }
        Mock @M New-AppContext { throw 'ne doit pas être créé' }
        Mock @M Get-MachineSnapshot { throw 'ne doit pas être relevé' }
        $outcome = Invoke-CliCommand -Root (Get-RepoRoot) -Action 'help'
        $outcome.ExitCode | Should -Be 0
        $outcome.Format | Should -Be 'Json'
        $outcome.Envelope.status | Should -Be 'ok'
        $capabilities = @($outcome.Envelope.result.capabilities)
        $capabilities.Count | Should -Be @(Get-StepOrder).Count
        @($capabilities | ForEach-Object { $_.step }) -join ',' | Should -Be (@(Get-StepOrder) -join ',')
        @($capabilities | Where-Object { $_.status -ne 'unsupported' }).Count | Should -Be 0
        Should -Invoke @M Get-MachineSnapshot -Times 0
        Should -Invoke @M Read-AppConfig -Times 0
    }

    It 'format Text demandé : retenu dans la réponse' {
        (Invoke-CliCommand -Root (Get-RepoRoot) -Action 'help' -Format 'Text').Format | Should -Be 'Text'
    }
}

Describe 'Invoke-CliCommand : erreurs de ligne de commande' {
    It 'action inconnue, argument en trop : code 2, enveloppe d''erreur, diagnostic' {
        $outcome = Invoke-CliCommand -Root (Get-RepoRoot) -Action 'formater'
        $outcome.ExitCode | Should -Be 2
        $outcome.Envelope.error.code | Should -Be 'invalidArguments'
        @($outcome.Diagnostics) -join ' ' | Should -Match 'formater'
        (Invoke-CliCommand -Root (Get-RepoRoot) -Action 'help' -Unknown @('-Foo')).ExitCode | Should -Be 2
    }

    It 'action prévue mais pas encore câblée : code 2, notAvailable, aucun relevé' {
        Mock @M Get-MachineSnapshot { throw 'ne doit pas être relevé' }
        $outcome = Invoke-CliCommand -Root (Get-RepoRoot) -Action 'plan' -Parameter @{ RequestFile = 'demande.json' }
        $outcome.ExitCode | Should -Be 2
        $outcome.Envelope.error.code | Should -Be 'notAvailable'
        Should -Invoke @M Get-MachineSnapshot -Times 0
    }
}

Describe 'Invoke-CliCommand : inspect' {
    BeforeEach {
        $script:TestContextValue = New-TestContext -Folder $TestDrive
        Mock @M Read-AppConfig { [pscustomobject]@{ Config = (Get-TestConfig); Warnings = @('lien de test à renseigner') } }
        Mock @M New-AppContext { $script:TestContextValue }
        Mock @M Test-Administrator { $true }
        Mock @M Get-MachineSnapshot { New-TestSnapshot }
    }

    It 'relevé projeté : identité, mode par défaut, parties, winget, catalogue, capacités ; code 0' {
        $outcome = Invoke-CliCommand -Root (Get-RepoRoot) -Action 'inspect'
        $outcome.ExitCode | Should -Be 0
        $result = $outcome.Envelope.result
        $result.machine.hostName | Should -Be 'PC-TEST'
        $result.machine.serialNumber | Should -Be 'SN0000TEST'
        $result.session.isAdministrator | Should -BeTrue
        $result.session.defaultMode | Should -Be 'Simulation'
        @($result.parts | Where-Object { $_.status -ne 'available' }).Count | Should -Be 0
        $result.winget.sourceReady | Should -BeTrue
        $result.bitLocker.state | Should -Be 'Non chiffré'
        @($result.catalog | ForEach-Object { $_.id }) -join ',' | Should -Be (@($script:TestContextValue.SoftwareCatalog | ForEach-Object { $_.Id }) -join ',')
        @($result.catalog)[0].requestField | Should -Be 'installSoftware'
        @($result.capabilities).Count | Should -Be @(Get-StepOrder).Count
        @($outcome.Diagnostics) -join ' ' | Should -Match 'Journal :'
        Should -Invoke @M Get-MachineSnapshot -Times 1
    }

    It 'journal habituel : avertissements de la configuration et lignes de la CLI' {
        Invoke-CliCommand -Root (Get-RepoRoot) -Action 'inspect' | Out-Null
        $text = Get-Content -LiteralPath $script:TestContextValue.Log.FilePath -Raw -Encoding UTF8
        $text | Should -Match 'Configuration : lien de test à renseigner'
        $text | Should -Match 'CLI : inspect'
        $text | Should -Match 'CLI : relevé terminé'
    }

    It 'aucun champ interne : ni MAC, ni chemin de profil, ni URL du catalogue, ni objet de contexte' {
        $json = ConvertTo-Json -InputObject (Invoke-CliCommand -Root (Get-RepoRoot) -Action 'inspect').Envelope -Depth 12
        $json | Should -Not -Match '00-11-22-33-44-55'
        $json | Should -Not -Match 'technicien'
        $json | Should -Not -Match 'https?://'
        $json | Should -Not -Match 'ModulePaths|SoftwareCatalog|InventoryText'
    }

    It 'sans droits : partie illisible et BitLocker « unknown » avec le motif ; source winget « partial »' {
        Mock @M Test-Administrator { $false }
        Mock @M Get-MachineSnapshot {
            $snapshot = New-TestSnapshot
            $snapshot.BitLocker = [pscustomobject]@{ Available = $false; ConversionStatus = $null; ProtectionStatus = $null; Reason = 'Accès refusé' }
            $snapshot.WingetSourceReady = $false
            $snapshot.Parts = @(
                [pscustomobject]@{ Id = 'bitlocker'; Name = 'état BitLocker'; Available = $true }
                [pscustomobject]@{ Id = 'wingetSource'; Name = 'source winget'; Available = $true }
                [pscustomobject]@{ Id = 'localAccounts'; Name = 'liste des sessions locales'; Available = $false }
            )
            $snapshot
        }
        $result = (Invoke-CliCommand -Root (Get-RepoRoot) -Action 'inspect').Envelope.result
        $byId = @{}
        foreach ($part in @($result.parts)) { $byId[$part.id] = $part }
        $byId['bitlocker'].status | Should -Be 'unknown'
        $byId['bitlocker'].reason | Should -Match 'droits administrateur'
        $byId['localAccounts'].status | Should -Be 'unknown'
        $byId['localAccounts'].reason | Should -Match 'droits administrateur'
        $byId['wingetSource'].status | Should -Be 'partial'
        $result.bitLocker.readable | Should -BeFalse
        $result.bitLocker.state | Should -Not -Match 'Accès refusé'
    }

    It 'winget absent : la source est signalée « unknown »' {
        Mock @M Get-MachineSnapshot {
            $snapshot = New-TestSnapshot
            $snapshot.WingetAvailable = $false
            $snapshot.WingetSourceReady = $false
            $snapshot.Parts = @([pscustomobject]@{ Id = 'winget'; Name = 'détection de winget'; Available = $true })
            $snapshot
        }
        $result = (Invoke-CliCommand -Root (Get-RepoRoot) -Action 'inspect').Envelope.result
        $source = @($result.parts | Where-Object { $_.id -eq 'wingetSource' })
        $source.Count | Should -Be 1
        $source[0].status | Should -Be 'unknown'
        $result.winget.available | Should -BeFalse
    }

    It 'défaillance pendant le relevé : code 5, message public, détail au journal et sur stderr seulement' {
        Mock @M Get-MachineSnapshot { throw 'détail interne SECRET-FICTIF' }
        $outcome = Invoke-CliCommand -Root (Get-RepoRoot) -Action 'inspect'
        $outcome.ExitCode | Should -Be 5
        $outcome.Envelope.error.code | Should -Be 'internal'
        $outcome.Envelope.error.message | Should -Not -Match 'SECRET-FICTIF'
        $outcome.Envelope.error.message | Should -Match 'journal'
        @($outcome.Diagnostics) -join ' ' | Should -Match 'SECRET-FICTIF'
        Get-Content -LiteralPath $script:TestContextValue.Log.FilePath -Raw -Encoding UTF8 | Should -Match 'défaillance interne \(inspect\)'
    }

    It 'configuration illisible : code 5 sans journal, détail sur stderr' {
        Mock @M Read-AppConfig { throw 'config.json invalide' }
        $outcome = Invoke-CliCommand -Root (Get-RepoRoot) -Action 'inspect'
        $outcome.ExitCode | Should -Be 5
        $outcome.Envelope.error.message | Should -Match 'stderr'
        @($outcome.Diagnostics) -join ' ' | Should -Match 'config.json invalide'
    }
}

Describe 'Relevé : état de chaque partie (Invoke-SnapshotPart)' {
    It 'réussite : disponible, sortie de la partie écartée ; échec : indisponible et ERREUR au journal' {
        $context = New-TestContext -Folder $TestDrive
        InModuleScope FastPrepare.Application -Parameters @{ Log = $context.Log } {
            param($Log)
            $parts = New-Object System.Collections.Generic.List[object]
            $output = @(Invoke-SnapshotPart -Log $Log -Parts $parts -Id 'ok' -Name 'partie lue' -Action { 'valeur parasite' })
            Invoke-SnapshotPart -Log $Log -Parts $parts -Id 'ko' -Name 'partie illisible' -Action { throw 'refusé' }
            $output.Count | Should -Be 0
            $parts.Count | Should -Be 2
            $parts[0].Available | Should -BeTrue
            $parts[1].Id | Should -Be 'ko'
            $parts[1].Available | Should -BeFalse
            (@(Receive-RunLogEntry -Log $Log) | Where-Object { $_.Level -eq 'ERREUR' }).Line | Should -Match 'partie illisible'
        }
    }
}
