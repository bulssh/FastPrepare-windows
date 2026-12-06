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

    It 'apply avec un fichier de plan absent : code 2, invalidPlan, ni contexte ni relevé' {
        Mock @M Get-MachineSnapshot { throw 'ne doit pas être relevé' }
        Mock @M New-AppContext { throw 'ne doit pas être créé' }
        $outcome = Invoke-CliCommand -Root (Get-RepoRoot) -Action 'apply' -Parameter @{ PlanFile = (Join-Path $TestDrive 'absent.json') }
        $outcome.ExitCode | Should -Be 2
        $outcome.Envelope.error.code | Should -Be 'invalidPlan'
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

    It 'étape 3 : actions exécutables par la CLI, vérifications en ordre = plan applicable, sans blocage' {
        $plan = (& $script:Plan).Envelope.result
        $plan.canApply | Should -BeTrue
        @($plan.actions | ForEach-Object { $_.cliStatus } | Sort-Object -Unique) -join ',' | Should -Be 'executable'
        @($plan.blockers).Count | Should -Be 0
    }

    It 'mode réel : une action pas encore disponible en mode réel bloque' {
        $script:TestContextValue.Mode = 'Real'
        Mock @M New-ExecutionPlan {
            [pscustomobject]@{ Actions = @([pscustomobject]@{ Index = 1; StepId = 'export-inventory'; StepNumber = 1; Section = 10; Interactive = $false; RealModeAvailable = $false; Parameters = @{ Kind = 'ExportInventory' } }); Warnings = @(); StepCount = 19 }
        }
        $plan = (& $script:Plan).Envelope.result
        $plan.canApply | Should -BeFalse
        (@($plan.blockers) -join ' | ') | Should -Match 'pas disponible en mode réel'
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
        $text | Should -Match 'Applicable : oui'
        $text | Should -Match 'empreinte [0-9a-f]{64}'
    }
}

Describe 'Invoke-CliCommand : apply' {
    BeforeEach {
        $script:TestContextValue = New-TestContext -Folder $TestDrive
        $script:TestContextValue.SoftwareCatalog = @((Read-SoftwareCatalog -Path (Join-Path (Get-RepoRoot) 'tests\Fixtures\software.cli.json')).Entries)
        # Le dossier de test est commun aux tests du bloc : états des exécutions précédentes retirés.
        Remove-Item -LiteralPath (Join-Path $script:TestContextValue.Log.Folder 'cli') -Recurse -Force -ErrorAction SilentlyContinue
        Mock @M Read-AppConfig { [pscustomobject]@{ Config = (Get-TestConfig); Warnings = @() } }
        Mock @M New-AppContext { $script:TestContextValue }
        Mock @M Get-MachineSnapshot { $snapshot = New-TestSnapshot; $snapshot.InventoryExport = $null; $snapshot }
        Mock @M Invoke-PreflightCheck { [pscustomobject]@{ Key = $Check.Key; Status = 'Ok'; Lines = @([pscustomobject]@{ Level = 'OK'; Text = 'ok' }) } }
        # Aucun point de mutation réel : le moteur réel n'est jamais atteint en mode réel (simulé ci-dessous).
        foreach ($name in 'Install-WingetPackage', 'Assert-WingetAvailable', 'Invoke-ExternalProcess', 'Save-RemoteFile', 'Test-WingetSource', 'Start-ExecutionPlan', 'Export-MachineInventory') {
            Mock @M $name { throw 'mutation interdite dans les tests' }
        }
        Mock @M Test-Administrator { $true }
        Mock @M Test-CliInteractiveConsole { $true }
        Mock @M Read-CliConfirmation { 'oui' }
        Mock @M Enter-PreparationLock { [pscustomobject]@{ Acquired = $true; Abandoned = $false; Mutex = 'verrou de test' } }
        Mock @M Exit-PreparationLock { }
        Mock @M Get-CurrentProcessIdentity { [pscustomobject]@{ Id = 4242; StartTicks = 638000000000000000 } }
        # Moteur remplacé (le moteur réel n'est jamais appelé ici) : chaque action suit -OnActionEvent
        # et prend le résultat prévu ; en simulation, toujours « Simulated » comme le vrai moteur.
        $script:Outcomes = @{}
        Mock @M Invoke-ExecutionPlan {
            foreach ($action in @($Plan.Actions)) {
                if ($OnActionEvent) { & $OnActionEvent 'start' $action $null }
                $outcome = if ($Context.Mode -eq 'Simulation') { 'Simulated' } elseif ($script:Outcomes.ContainsKey([int]$action.Index)) { $script:Outcomes[[int]$action.Index] } else { 'Succeeded' }
                $result = [pscustomobject]@{ Action = $action; Outcome = $outcome; Error = $(if ($outcome -eq 'Failed') { 'Téléchargement impossible : https://telechargement.exemple.test/x.exe (404)' } else { $null }); RebootRequired = ($outcome -eq 'Succeeded' -and $action.Index -eq 2); Duration = [TimeSpan]::Zero }
                if ($OnActionEvent) { & $OnActionEvent 'end' $action $result }
                $result
            }
        }
        $script:RequestPath = Join-Path $TestDrive 'demande.json'
        Set-Content -LiteralPath $script:RequestPath -Encoding UTF8 -Value '{ "schemaVersion": 1, "installSoftware": ["7-zip", "mozilla-firefox"] }'
        $script:PlanPath = Join-Path $TestDrive 'plan.json'
        $script:NewPlan = {
            param([string]$Mode = 'Real')
            $script:TestContextValue.Mode = $Mode
            $made = Invoke-CliCommand -Root (Get-RepoRoot) -Action 'plan' -Parameter @{ RequestFile = $script:RequestPath; OutFile = $script:PlanPath }
            $made.ExitCode | Should -Be 0
            $made.Envelope.result.canApply | Should -BeTrue
        }
        $script:Apply = { param([hashtable]$Extra = @{}) $p = @{ PlanFile = $script:PlanPath }; foreach ($k in $Extra.Keys) { $p[$k] = $Extra[$k] }; Invoke-CliCommand -Root (Get-RepoRoot) -Action 'apply' -Parameter $p }
        $script:EditPlan = {
            param([scriptblock]$Change)
            $document = [System.IO.File]::ReadAllText($script:PlanPath) | ConvertFrom-Json
            & $Change $document
            [System.IO.File]::WriteAllText($script:PlanPath, (ConvertTo-Json -InputObject $document -Depth 12))
        }
    }

    It 'mode réel, tout réussit : confirmation, verrou pris et rendu, état écrit sur la clé, code 0, relu par status' {
        & $script:NewPlan
        $outcome = & $script:Apply
        $outcome.ExitCode | Should -Be 0
        $envelope = $outcome.Envelope
        $envelope.runId | Should -Match '^[0-9a-f-]{36}$'
        $run = $envelope.result
        $run.runState | Should -Be 'completed'
        $run.outcome | Should -Be 'succeeded'
        @($run.actions | ForEach-Object { $_.status }) -join ',' | Should -Be 'succeeded,succeeded,succeeded'
        $run.rebootRequired | Should -BeTrue
        $run.rebootStarted | Should -BeFalse
        $run.stateFile | Should -Be (Join-Path $script:TestContextValue.Log.Folder ('cli\{0}.json' -f $envelope.runId))
        Should -Invoke @M Read-CliConfirmation -Times 1 -ParameterFilter { $Prompt -match 'Taper oui' -and $Prompt -match '7-Zip \(winget\)' }
        # Le technicien relit le numéro du plan qu'il a dans son fichier, pas celui du plan reconstruit.
        $filePlanId = ([System.IO.File]::ReadAllText($script:PlanPath) | ConvertFrom-Json).planId
        $envelope.planId | Should -Be $filePlanId
        Should -Invoke @M Read-CliConfirmation -Times 1 -ParameterFilter { $Prompt -match [regex]::Escape($filePlanId) }
        Should -Invoke @M Enter-PreparationLock -Times 1
        Should -Invoke @M Exit-PreparationLock -Times 1
        $state =[System.IO.File]::ReadAllText($run.stateFile) | ConvertFrom-Json
        $state.runState | Should -Be 'completed'
        $state.process.id | Should -Be 4242

        Mock @M Test-ProcessIdentity { throw 'pas de vérification pour une exécution terminée' }
        $status = Invoke-CliCommand -Root (Get-RepoRoot) -Action 'status' -Parameter @{ RunId = $envelope.runId }
        $status.ExitCode | Should -Be 0
        $status.Envelope.runId | Should -Be $envelope.runId
        $status.Envelope.result.runState | Should -Be 'completed'
        $status.Envelope.result.outcome | Should -Be 'succeeded'
        @($status.Envelope.result.actions).Count | Should -Be 3
        ConvertTo-Json -InputObject $status.Envelope -Depth 12 | Should -Not -Match 'startTicks|4242'
    }

    It 'état écrit au début et à la fin de chaque action, avancement publié' {
        & $script:NewPlan
        $script:Seen = New-Object System.Collections.Generic.List[string]
        Mock @M Write-CliStateFile { $script:Seen.Add((($Text | ConvertFrom-Json).actions | ForEach-Object { $_.status }) -join ',') }
        $lines = New-Object System.Collections.Generic.List[string]
        $outcome = Invoke-CliCommand -Root (Get-RepoRoot) -Action 'apply' -Parameter @{ PlanFile = $script:PlanPath } -Progress { param($line) $lines.Add($line) }
        $outcome.ExitCode | Should -Be 0
        @($script:Seen) -join ' | ' | Should -Be 'pending,pending,pending | running,pending,pending | succeeded,pending,pending | succeeded,running,pending | succeeded,succeeded,pending | succeeded,succeeded,running | succeeded,succeeded,succeeded | succeeded,succeeded,succeeded'
        $lines.Count | Should -Be 6
        $lines[1] | Should -Match '^Action 1/3 : succeeded'
    }

    It 'échec, lancée sans suivi, à vérifier : code 4, motifs publics (liens masqués)' {
        & $script:NewPlan
        $script:Outcomes = @{ 1 = 'Launched'; 2 = 'Failed'; 3 = 'Review' }
        $outcome = & $script:Apply
        $outcome.ExitCode | Should -Be 4
        $run = $outcome.Envelope.result
        $run.outcome | Should -Be 'incomplete'
        @($run.actions | ForEach-Object { $_.status }) -join ',' | Should -Be 'launched,failed,review'
        @($run.actions)[0].detail | Should -Match 'fin non vérifiée'
        @($run.actions)[1].detail | Should -Be 'Téléchargement impossible : [lien masqué] (404)'
        $run.counts.failed | Should -Be 1
        ConvertTo-Json -InputObject $outcome.Envelope -Depth 12 | Should -Not -Match 'exemple\.test'
        [System.IO.File]::ReadAllText($run.stateFile) | Should -Not -Match 'exemple\.test'
    }

    It 'simulation : ni confirmation, ni droits, ni verrou ; moteur en simulation ; code 0' {
        & $script:NewPlan -Mode 'Simulation'
        Mock @M Test-Administrator { $false }
        $outcome = & $script:Apply @{ Simulation = $true }
        $outcome.ExitCode | Should -Be 0 -Because (@($outcome.Diagnostics) -join ' | ')
        @($outcome.Envelope.result.actions | ForEach-Object { $_.status }) -join ',' | Should -Be 'simulated,simulated,simulated'
        Should -Invoke @M Read-CliConfirmation -Times 0
        Should -Invoke @M Enter-PreparationLock -Times 0
        Should -Invoke @M Test-Administrator -Times 0 -Scope It
        Should -Invoke @M Invoke-ExecutionPlan -Times 1 -Scope It -ParameterFilter { $Context.Mode -eq 'Simulation' }
    }

    It '<Code> (<Cause>) : refus avant toute modification, code 3, moteur jamais appelé' -ForEach @(
        @{ Code = 'modeMismatch'; Cause = 'plan de simulation, apply réel'; Setup = { & $script:NewPlan -Mode 'Simulation'; $script:TestContextValue.Mode = 'Real' } }
        @{ Code = 'planExpired'; Cause = 'plan périmé'; Setup = { & $script:NewPlan; & $script:EditPlan { param($d) $d.expiresAt = '2020-01-01T00:00:00Z' } } }
        @{ Code = 'planRejected'; Cause = 'logiciel retiré du catalogue'; Setup = { & $script:NewPlan; & $script:EditPlan { param($d) $d.request.installSoftware = @('7-zip', 'logiciel-retire') } } }
        @{ Code = 'planStale'; Cause = 'demande falsifiée dans le fichier'; Setup = { & $script:NewPlan; & $script:EditPlan { param($d) $d.request.installSoftware = @('7-zip') } } }
        @{ Code = 'planStale'; Cause = 'entrée du catalogue modifiée depuis le plan'; Setup = { & $script:NewPlan; @($script:TestContextValue.SoftwareCatalog | Where-Object { $_.Id -eq '7-zip' })[0].Install.Id = '7zip.7zip.Autre' } }
        @{ Code = 'targetMismatch'; Cause = 'autre poste'; Setup = { & $script:NewPlan; Mock @M Get-MachineSnapshot { $s = New-TestSnapshot; $s.InventoryExport = $null; $s.Identity.Serial = 'AUTRE-POSTE'; $s } } }
        @{ Code = 'blocked'; Cause = 'vérification préalable en échec'; Setup = { & $script:NewPlan; Mock @M Invoke-PreflightCheck { [pscustomobject]@{ Key = $Check.Key; Status = 'Error'; Lines = @([pscustomobject]@{ Level = 'ERREUR'; Text = 'Pas de réponse' }) } } } }
        @{ Code = 'notAdministrator'; Cause = 'sans droits'; Setup = { & $script:NewPlan; Mock @M Test-Administrator { $false } } }
        @{ Code = 'busy'; Cause = 'autre préparation en cours'; Setup = { & $script:NewPlan; Mock @M Enter-PreparationLock { [pscustomobject]@{ Acquired = $false; Abandoned = $false; Mutex = $null } } } }
        @{ Code = 'confirmationUnavailable'; Cause = 'pas de console'; Setup = { & $script:NewPlan; Mock @M Test-CliInteractiveConsole { $false } } }
        @{ Code = 'confirmationRefused'; Cause = 'réponse non'; Setup = { & $script:NewPlan; Mock @M Read-CliConfirmation { 'non' } } }
        @{ Code = 'stateUnavailable'; Cause = 'clé en lecture seule'; Setup = { & $script:NewPlan; $script:TestContextValue.Log.IsFallback = $true } }
    ) {
        . $Setup
        $outcome = & $script:Apply
        $outcome.ExitCode | Should -Be 3
        $outcome.Envelope.error.code | Should -Be $Code
        $outcome.Envelope.result | Should -BeNullOrEmpty
        Should -Invoke @M Invoke-ExecutionPlan -Times 0 -Scope It
        Test-Path -LiteralPath (Join-Path $script:TestContextValue.Log.Folder 'cli') | Should -BeFalse
        Get-Content -LiteralPath $script:TestContextValue.Log.FilePath -Raw -Encoding UTF8 | Should -Match ('apply refusé \({0}\)' -f $Code)
    }

    It 'confidentialité : un secret fictif du catalogue (lien, arguments, override) n''apparaît dans aucune sortie ni aucun fichier public' {
        $marker = 'SECRET-FICTIF-4242'
        $script:TestContextValue.Mode = 'Real'
        $catalog =$script:TestContextValue.SoftwareCatalog
        @($catalog | Where-Object { $_.Id -eq '7-zip' })[0].Install.Override = "/S /LICENCE=$marker"
        $tool = @($catalog | Where-Object { $_.Id -eq 'outil-exemple' })[0]
        $tool.Install.Url = "https://telechargement.exemple.test/outil/setup.msi?jeton=$marker"
        $tool.Install.Arguments = "/qn CLE=$marker"
        Set-Content -LiteralPath $script:RequestPath -Encoding UTF8 -Value '{ "schemaVersion": 1, "installSoftware": ["7-zip", "outil-exemple"] }'
        # Le moteur remonte une erreur qui cite le lien complet, jeton compris.
        Mock @M Invoke-ExecutionPlan {
            foreach ($action in @($Plan.Actions)) {
                if ($OnActionEvent) { & $OnActionEvent 'start' $action $null }
                $failed = ($action.Index -eq 3)
                $result = [pscustomobject]@{ Action = $action; Outcome = $(if ($failed) { 'Failed' } else { 'Succeeded' }); Error = $(if ($failed) { 'Téléchargement impossible : https://telechargement.exemple.test/outil/setup.msi?jeton=SECRET-FICTIF-4242 (403)' } else { $null }); RebootRequired = $false; Duration = [TimeSpan]::Zero }
                if ($OnActionEvent) { & $OnActionEvent 'end' $action $result }
                $result
            }
        }
        $progress = New-Object System.Collections.Generic.List[string]
        $published = New-Object System.Collections.Generic.List[string]

        $inspect = Invoke-CliCommand -Root (Get-RepoRoot) -Action 'inspect'
        $plan = Invoke-CliCommand -Root (Get-RepoRoot) -Action 'plan' -Parameter @{ RequestFile = $script:RequestPath; OutFile = $script:PlanPath }
        $plan.Envelope.result.canApply | Should -BeTrue
        $apply = Invoke-CliCommand -Root (Get-RepoRoot) -Action 'apply' -Parameter @{ PlanFile = $script:PlanPath } -Progress { param($line) $progress.Add([string]$line) }
        $apply.ExitCode | Should -Be 4
        @($apply.Envelope.result.actions)[2].status | Should -Be 'failed'
        $status = Invoke-CliCommand -Root (Get-RepoRoot) -Action 'status' -Parameter @{ RunId = $apply.Envelope.runId }
        $status.ExitCode | Should -Be 0

        foreach ($outcome in $inspect, $plan, $apply, $status) {
            $published.Add((ConvertTo-Json -InputObject $outcome.Envelope -Depth 12))
            $published.Add((Format-CliText -Envelope $outcome.Envelope))
            $published.Add((@($outcome.Diagnostics) -join "`n"))
        }
        $published.Add([System.IO.File]::ReadAllText($script:PlanPath))
        $published.Add([System.IO.File]::ReadAllText($apply.Envelope.result.stateFile))
        $published.Add(($progress.ToArray() -join "`n"))
        Should -Invoke @M Read-CliConfirmation -Times 1 -ParameterFilter { $script:ShownPrompt = $Prompt; $true }
        $published.Add([string]$script:ShownPrompt)
        # Le secret a bien circulé jusqu'au moteur (paramètres internes des actions) : il n'est que filtré.
        Should -Invoke @M Invoke-ExecutionPlan -Times 1 -Scope It -ParameterFilter { (ConvertTo-Json -InputObject @($Plan.Actions | ForEach-Object { $_.Parameters }) -Depth 8) -match 'SECRET-FICTIF-4242' }
        foreach ($text in $published) { $text | Should -Not -Match $marker }
        @($apply.Envelope.result.actions)[2].detail | Should -Be 'Téléchargement impossible : [lien masqué] (403)'
    }

    It 'verrou rendu même si le relevé échoue ; défaillance : code 5' {
        & $script:NewPlan
        Mock @M Get-MachineSnapshot { throw 'relevé impossible' }
        $outcome = & $script:Apply
        $outcome.ExitCode | Should -Be 5
        Should -Invoke @M Exit-PreparationLock -Times 1
    }

    It 'plan illisible ou falsifié dans sa forme : code 2, invalidPlan, aucun contexte' {
        [System.IO.File]::WriteAllText($script:PlanPath, '{ "kind": "FastPrepare.CliPlan", "contractVersion": 1 }')
        $outcome = & $script:Apply
        $outcome.ExitCode | Should -Be 2
        $outcome.Envelope.error.code | Should -Be 'invalidPlan'
        $outcome.Envelope.error.message | Should -Match 'planId'
        Should -Invoke @M New-AppContext -Times 0 -Scope It
    }
}

Describe 'Invoke-CliCommand : status' {
    BeforeEach {
        $script:TestContextValue = New-TestContext -Folder $TestDrive
        Remove-Item -LiteralPath (Join-Path $script:TestContextValue.Log.Folder 'cli') -Recurse -Force -ErrorAction SilentlyContinue
        Mock @M Read-AppConfig { [pscustomobject]@{ Config = (Get-TestConfig); Warnings = @() } }
        Mock @M New-AppContext { $script:TestContextValue }
        Mock @M Get-MachineSnapshot { throw 'status ne relève pas le poste' }
        $script:RunId = '0f8fad5b-d9cb-469f-a165-70867728950e'
        $script:WriteState = {
            param([string]$RunState, [string[]]$Statuses)
            $actions = @(for ($i = 0; $i -lt $Statuses.Count; $i++) { [ordered]@{ index = $i + 1; stepId = 'install-software'; target = 'Logiciel {0}' -f ($i + 1); softwareId = 'x'; status = $Statuses[$i]; startedAt = $null; endedAt = $null; rebootRequired = $false; detail = $null } })
            $state = [ordered]@{ kind = 'FastPrepare.CliRun'; runId = $script:RunId; planId = 'p-1'; mode = 'Real'; target = [ordered]@{ hostName = 'PC-TEST'; serialNumber = 'SN0000TEST' }
                runState = $RunState; outcome = $null; startedAt = '2026-12-06T10:00:00Z'; updatedAt = '2026-12-06T10:01:00Z'; endedAt = $null
                actions = $actions; rebootRequired = $false; journal = 'Journal.log'; process = [ordered]@{ id = 4242; startTicks = 1 } }
            $folder = Join-Path $script:TestContextValue.Log.Folder 'cli'
            New-Item -ItemType Directory -Path $folder -Force | Out-Null
            [System.IO.File]::WriteAllText((Join-Path $folder ($script:RunId + '.json')), (ConvertTo-Json -InputObject $state -Depth 8))
        }
    }

    It 'processus arrêté sans état final : interrupted, l''action en cours passe en unknown, code 0' {
        & $script:WriteState 'running' @('succeeded', 'running', 'pending')
        Mock @M Test-ProcessIdentity { $false }
        $outcome = Invoke-CliCommand -Root (Get-RepoRoot) -Action 'status' -Parameter @{ RunId = $script:RunId }
        $outcome.ExitCode | Should -Be 0
        $result = $outcome.Envelope.result
        $result.runState | Should -Be 'interrupted'
        @($result.actions | ForEach-Object { $_.status }) -join ',' | Should -Be 'succeeded,unknown,pending'
        $result.note | Should -Match 'refaire inspect et plan'
        Should -Invoke @M Test-ProcessIdentity -Times 1 -ParameterFilter { $Id -eq 4242 -and $StartTicks -eq 1 }
    }

    It 'processus toujours là : running ; non vérifiable : unknown' {
        & $script:WriteState 'running' @('running')
        Mock @M Test-ProcessIdentity { $true }
        (Invoke-CliCommand -Root (Get-RepoRoot) -Action 'status' -Parameter @{ RunId = $script:RunId }).Envelope.result.runState | Should -Be 'running'
        Mock @M Test-ProcessIdentity { $null }
        (Invoke-CliCommand -Root (Get-RepoRoot) -Action 'status' -Parameter @{ RunId = $script:RunId }).Envelope.result.runState | Should -Be 'unknown'
    }

    It 'identifiant qui n''est pas un GUID : code 2 sans rien lire ; exécution inconnue : code 2 ; état illisible : code 5' {
        $bad = Invoke-CliCommand -Root (Get-RepoRoot) -Action 'status' -Parameter @{ RunId = '..\..\config' }
        $bad.ExitCode | Should -Be 2
        $bad.Envelope.error.code | Should -Be 'invalidArguments'
        Should -Invoke @M New-AppContext -Times 0 -Scope It
        $unknown = Invoke-CliCommand -Root (Get-RepoRoot) -Action 'status' -Parameter @{ RunId = $script:RunId }
        $unknown.ExitCode | Should -Be 2
        $unknown.Envelope.error.code | Should -Be 'unknownRunId'
        & $script:WriteState 'running' @('running')
        [System.IO.File]::WriteAllText((Join-Path $script:TestContextValue.Log.Folder ('cli\{0}.json' -f $script:RunId)), '{ tronqué')
        $broken = Invoke-CliCommand -Root (Get-RepoRoot) -Action 'status' -Parameter @{ RunId = $script:RunId }
        $broken.ExitCode | Should -Be 5
        $broken.Envelope.error.code | Should -Be 'stateUnreadable'
    }
}