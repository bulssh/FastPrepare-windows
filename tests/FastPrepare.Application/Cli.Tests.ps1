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
        @($capabilities | Where-Object { $_.status -ne 'unsupported' } | ForEach-Object { $_.step }) -join ',' | Should -Be 'export-inventory,install-software'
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
        $outcome = Invoke-CliCommand -Root (Get-RepoRoot) -Action 'apply' -Parameter @{ PlanFile = 'plan.json' }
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

Describe 'Invoke-CliCommand : plan' {
    BeforeEach {
        $script:TestContextValue = New-TestContext -Folder $TestDrive
        $script:TestContextValue.SoftwareCatalog = @((Read-SoftwareCatalog -Path (Join-Path (Get-RepoRoot) 'tests\Fixtures\software.cli.json')).Entries)
        Mock @M Read-AppConfig { [pscustomobject]@{ Config = (Get-TestConfig); Warnings = @() } }
        Mock @M New-AppContext { $script:TestContextValue }
        # Relevé de la CLI : aucun export d'inventaire au relevé.
        Mock @M Get-MachineSnapshot { $snapshot = New-TestSnapshot; $snapshot.InventoryExport = $null; $snapshot }
        Mock @M Invoke-PreflightCheck { [pscustomobject]@{ Key = $Check.Key; Status = 'Ok'; Lines = @([pscustomobject]@{ Level = 'OK'; Text = 'ok' }) } }
        # Points de mutation : aucun ne doit être atteint par plan.
        foreach ($name in 'Install-WingetPackage', 'Assert-WingetAvailable', 'Invoke-ExternalProcess', 'Save-RemoteFile', 'Test-WingetSource', 'Invoke-ExecutionPlan', 'Start-ExecutionPlan', 'Export-MachineInventory') {
            Mock @M $name { throw 'mutation interdite pendant plan' }
        }
        $script:RequestPath = Join-Path $TestDrive 'demande.json'
        Set-Content -LiteralPath $script:RequestPath -Encoding UTF8 -Value '{ "schemaVersion": 1, "installSoftware": ["7-zip", "mozilla-firefox"] }'
        $script:Plan = { param([hashtable]$Extra = @{}) $p = @{ RequestFile = $script:RequestPath }; foreach ($k in $Extra.Keys) { $p[$k] = $Extra[$k] }; Invoke-CliCommand -Root (Get-RepoRoot) -Action 'plan' -Parameter $p }
    }

    It 'critère de l''étape 2 : 7-Zip et Firefox = deux installations, plus l''inventaire justifié par le moteur ; rien d''exécuté' {
        $outcome = & $script:Plan
        $outcome.ExitCode | Should -Be 0
        $plan = $outcome.Envelope.result
        $outcome.Envelope.planId | Should -Be $plan.planId
        @($plan.actions | ForEach-Object { $_.stepId }) -join ',' | Should -Be 'export-inventory,install-software,install-software'
        @($plan.actions | Where-Object { $_.stepId -eq 'install-software' } | ForEach-Object { $_.softwareId }) -join ',' | Should -Be '7-zip,mozilla-firefox'
        @($plan.actions)[1].target | Should -Be '7-Zip (winget)'
        @(@($plan.actions)[1].prerequisites) -join ',' | Should -Be 'internet,winget'
        @($plan.actions | ForEach-Object { $_.index }) -join ',' | Should -Be '1,2,3'
        @($plan.actions | Where-Object { $_.requiresIntervention }).Count | Should -Be 0
        foreach ($name in 'Install-WingetPackage', 'Assert-WingetAvailable', 'Invoke-ExternalProcess', 'Save-RemoteFile', 'Test-WingetSource', 'Invoke-ExecutionPlan', 'Export-MachineInventory') {
            Should -Invoke @M $name -Times 0
        }
    }

    It 'capacité indisponible signalée : canApply faux tant que l''exécution par la CLI n''est pas câblée' {
        $plan = (& $script:Plan).Envelope.result
        $plan.canApply | Should -BeFalse
        @($plan.actions | ForEach-Object { $_.cliStatus } | Sort-Object -Unique) -join ',' | Should -Be 'plannable'
        (@($plan.blockers) -join ' | ') | Should -Match 'install-software .*pas encore disponible.*2 action'
        (@($plan.blockers) -join ' | ') | Should -Match 'export-inventory'
    }

    It 'document : poste, mode, demande normalisée, validité de 4 heures, empreinte' {
        $plan = (& $script:Plan).Envelope.result
        $plan.kind | Should -Be 'FastPrepare.CliPlan'
        $plan.target.serialNumber | Should -Be 'SN0000TEST'
        $plan.mode | Should -Be 'Simulation'
        @($plan.request.installSoftware) -join ',' | Should -Be '7-zip,mozilla-firefox'
        ([datetime]::Parse($plan.expiresAt).ToUniversalTime() - [datetime]::Parse($plan.createdAt).ToUniversalTime()).TotalHours | Should -Be 4
        $plan.fingerprint | Should -Match '^[0-9a-f]{64}$'
    }

    It 'empreinte : identique pour la même demande (planId différent), change avec la demande, le mode ou le poste' {
        $first = (& $script:Plan).Envelope.result
        $second = (& $script:Plan).Envelope.result
        $second.planId | Should -Not -Be $first.planId
        $second.fingerprint | Should -Be $first.fingerprint
        Set-Content -LiteralPath $script:RequestPath -Encoding UTF8 -Value '{ "schemaVersion": 1, "installSoftware": ["7-zip"] }'
        (& $script:Plan).Envelope.result.fingerprint | Should -Not -Be $first.fingerprint
        Set-Content -LiteralPath $script:RequestPath -Encoding UTF8 -Value '{ "schemaVersion": 1, "installSoftware": ["7-zip", "mozilla-firefox"] }'
        $script:TestContextValue.Mode = 'Real'
        (& $script:Plan).Envelope.result.fingerprint | Should -Not -Be $first.fingerprint
        $script:TestContextValue.Mode = 'Simulation'
        Mock @M Get-MachineSnapshot { $snapshot = New-TestSnapshot; $snapshot.InventoryExport = $null; $snapshot.Identity.Serial = 'AUTRE-POSTE'; $snapshot }
        (& $script:Plan).Envelope.result.fingerprint | Should -Not -Be $first.fingerprint
    }

    It '-OutFile : plan écrit en UTF-8 sans BOM, relisible, même empreinte ; chemin rendu dans la réponse' {
        $out = Join-Path $TestDrive 'plan.json'
        $outcome = & $script:Plan @{ OutFile = $out }
        $outcome.ExitCode | Should -Be 0
        $outcome.Envelope.result.planFile | Should -Be $out
        $bytes = [System.IO.File]::ReadAllBytes($out)
        $bytes[0] | Should -Be ([byte][char]'{')
        $written = [System.IO.File]::ReadAllText($out) | ConvertFrom-Json
        $written.fingerprint | Should -Be $outcome.Envelope.result.fingerprint
        $written.planId | Should -Be $outcome.Envelope.planId
        $written.planFile | Should -BeNullOrEmpty
    }

    It 'vérification en échec : blocage ; vérification à surveiller : avertissement' {
        Mock @M Invoke-PreflightCheck {
            if ($Check.Id -eq 'internet') { [pscustomobject]@{ Key = 'internet'; Status = 'Error'; Lines = @([pscustomobject]@{ Level = 'ERREUR'; Text = 'Pas de réponse du site de test' }) } }
            else { [pscustomobject]@{ Key = $Check.Key; Status = 'Warning'; Lines = @([pscustomobject]@{ Level = 'ATTN'; Text = '9,0 Go libres' }) } }
        }
        $outcome = & $script:Plan
        $outcome.ExitCode | Should -Be 0
        (@($outcome.Envelope.result.blockers) -join ' | ') | Should -Match 'Connexion internet.*en échec : Pas de réponse'
        (@($outcome.Envelope.warnings) -join ' | ') | Should -Match 'Espace disque.*9,0 Go'
        @($outcome.Envelope.result.checks | ForEach-Object { $_.id }) | Should -Contain 'winget'
    }

    It 'source winget : état repris du relevé, jamais sondée une seconde fois' {
        Mock @M Get-MachineSnapshot { $snapshot = New-TestSnapshot; $snapshot.InventoryExport = $null; $snapshot.WingetSourceReady = $false; $snapshot }
        $outcome = & $script:Plan
        ($outcome.Envelope.result.checks | Where-Object { $_.id -eq 'winget' }).status | Should -Be 'warning'
        Should -Invoke @M Test-WingetSource -Times 0
        Should -Invoke @M Invoke-PreflightCheck -Times 0 -ParameterFilter { $Check.Id -eq 'winget' }
    }

    It '-Simulation et -Real : mode transmis au contexte' {
        & $script:Plan @{ Real = $true } | Out-Null
        Should -Invoke @M New-AppContext -Times 1 -ParameterFilter { $RequestedMode -eq 'Real' }
        & $script:Plan @{ Simulation = $true } | Out-Null
        Should -Invoke @M New-AppContext -Times 1 -ParameterFilter { $RequestedMode -eq 'Simulation' }
    }

    It 'logiciel par lien direct : cible publique, aucune URL dans la réponse ni dans le fichier' {
        Set-Content -LiteralPath $script:RequestPath -Encoding UTF8 -Value '{ "schemaVersion": 1, "installSoftware": ["outil-exemple"] }'
        $out = Join-Path $TestDrive 'plan-lien.json'
        $outcome = & $script:Plan @{ OutFile = $out }
        (@($outcome.Envelope.result.actions) | Where-Object { $_.stepId -eq 'install-software' }).target | Should -Be 'Outil d''exemple (téléchargement direct)'
        ConvertTo-Json -InputObject $outcome.Envelope -Depth 12 | Should -Not -Match 'exemple\.test|https?://'
        [System.IO.File]::ReadAllText($out) | Should -Not -Match 'exemple\.test|https?://'
    }

    It 'demande invalide : code 2, motifs détaillés, aucun relevé du poste' {
        Set-Content -LiteralPath $script:RequestPath -Encoding UTF8 -Value '{ "schemaVersion": 1, "installSoftware": ["7-zip", "inconnu"], "script": "x" }'
        $outcome = & $script:Plan
        $outcome.ExitCode | Should -Be 2
        $outcome.Envelope.error.code | Should -Be 'invalidRequest'
        $outcome.Envelope.error.message | Should -Match "'inconnu' absent du catalogue"
        $outcome.Envelope.error.message | Should -Match "Champ inconnu : 'script'"
        Should -Invoke @M Get-MachineSnapshot -Times 0
        Get-Content -LiteralPath $script:TestContextValue.Log.FilePath -Raw -Encoding UTF8 | Should -Match 'CLI : demande refusée'
    }

    It 'fichier de demande absent, trop gros ou non UTF-8 : code 2 avant tout contexte' {
        $missing = Invoke-CliCommand -Root (Get-RepoRoot) -Action 'plan' -Parameter @{ RequestFile = (Join-Path $TestDrive 'absent.json') }
        $missing.ExitCode | Should -Be 2
        $missing.Envelope.error.message | Should -Match 'introuvable'
        $big = Join-Path $TestDrive 'gros.json'
        [System.IO.File]::WriteAllText($big, ('{ "schemaVersion": 1, "x": "' + ('a' * 70000) + '" }'))
        (Invoke-CliCommand -Root (Get-RepoRoot) -Action 'plan' -Parameter @{ RequestFile = $big }).Envelope.error.message | Should -Match 'trop volumineux'
        $latin = Join-Path $TestDrive 'latin1.json'
        [System.IO.File]::WriteAllBytes($latin, [byte[]](0x7B, 0x22, 0xE9, 0x22, 0x7D))
        (Invoke-CliCommand -Root (Get-RepoRoot) -Action 'plan' -Parameter @{ RequestFile = $latin }).Envelope.error.message | Should -Match 'UTF-8 attendu'
        Should -Invoke @M New-AppContext -Times 0
    }

    It '-OutFile dans un dossier absent : code 2, aucun relevé' {
        $outcome = & $script:Plan @{ OutFile = (Join-Path $TestDrive 'absent\plan.json') }
        $outcome.ExitCode | Should -Be 2
        $outcome.Envelope.error.message | Should -Match 'dossier introuvable'
        Should -Invoke @M Get-MachineSnapshot -Times 0
    }

    It 'format Text : actions, blocages et empreinte lisibles' {
        $outcome = & $script:Plan @{}
        $text = Format-CliText -Envelope $outcome.Envelope
        $text | Should -Match 'Actions \(3\)'
        $text | Should -Match '7-Zip \(winget\)'
        $text | Should -Match 'Applicable : non'
        $text | Should -Match 'empreinte [0-9a-f]{64}'
    }
}