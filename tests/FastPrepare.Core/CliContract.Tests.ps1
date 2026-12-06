<#
    Contrat de la CLI (DEC41) : paramètres, enveloppe, capacités, aide et rendu texte. Règles pures.
#>
BeforeAll {
    . (Join-Path $PSScriptRoot '..\TestHelpers.ps1')
    Import-FastPrepareModule Core
}

Describe 'Get-CliArgumentError' {
    It 'action manquante, inconnue, argument en trop, format inconnu : refusés' {
        Get-CliArgumentError -Action '' | Should -Match 'Action manquant'
        Get-CliArgumentError -Action 'installer' | Should -Match "Action inconnue : 'installer'"
        Get-CliArgumentError -Action 'help' -Unknown @('-Foo', 'bar') | Should -Match 'non reconnu.*-Foo bar'
        Get-CliArgumentError -Action 'help' -Format 'Xml' | Should -Match 'Format inconnu'
    }

    It 'paramètre sans objet pour l''action, paramètre obligatoire absent, -Simulation avec -Real' {
        Get-CliArgumentError -Action 'inspect' -Supplied @('RequestFile') | Should -Match '-RequestFile sans objet'
        Get-CliArgumentError -Action 'plan' -Supplied @() | Should -Match '-RequestFile obligatoire'
        Get-CliArgumentError -Action 'status' -Supplied @('Format') | Should -Match '-RunId obligatoire'
        Get-CliArgumentError -Action 'apply' -Supplied @('PlanFile', 'Simulation', 'Real') | Should -Match 'incompatibles'
    }

    It 'appels valides : aucune erreur (casse du format et de l''action ignorée)' {
        Get-CliArgumentError -Action 'help' | Should -BeNullOrEmpty
        Get-CliArgumentError -Action 'INSPECT' -Format 'json' -Supplied @('Format') | Should -BeNullOrEmpty
        Get-CliArgumentError -Action 'plan' -Supplied @('RequestFile', 'OutFile', 'Format') -Format 'Text' | Should -BeNullOrEmpty
        Get-CliArgumentError -Action 'apply' -Supplied @('PlanFile', 'Simulation') | Should -BeNullOrEmpty
    }
}

Describe 'New-CliEnvelope' {
    It 'réussite : status ok, error null, nom d''action normalisé' {
        $envelope = New-CliEnvelope -Action 'Help' -Result @{ a = 1 }
        $envelope.schemaVersion | Should -Be 1
        $envelope.action | Should -Be 'help'
        $envelope.status | Should -Be 'ok'
        $envelope.error | Should -BeNullOrEmpty
        @($envelope.warnings).Count | Should -Be 0
        @($envelope.Keys) -join ',' | Should -Be 'schemaVersion,action,status,warnings,error,result'
    }

    It 'planId et runId : ajoutés à l''enveloppe seulement s''ils sont fournis' {
        (New-CliEnvelope -Action 'plan' -Result @{} -PlanId 'p-1').planId | Should -Be 'p-1'
        @((New-CliEnvelope -Action 'plan' -Result @{}).Keys) | Should -Not -Contain 'planId'
        (New-CliEnvelope -Action 'status' -Result @{} -RunId 'r-1').runId | Should -Be 'r-1'
    }

    It 'erreur : status error, { code, message }, aucun résultat' {
        $envelope = New-CliEnvelope -Action 'xyz' -ErrorCode 'invalidArguments' -ErrorMessage 'non'
        $envelope.status | Should -Be 'error'
        $envelope.error.code | Should -Be 'invalidArguments'
        $envelope.error.message | Should -Be 'non'
        $envelope.result | Should -BeNullOrEmpty
        $envelope.action | Should -Be 'xyz'
    }
}

Describe 'Codes de sortie' {
    It '0 réussi, 2 invalide, 3 refusé, 4 incomplet, 5 interne' {
        Get-CliExitCode -Name Success | Should -Be 0
        Get-CliExitCode -Name Invalid | Should -Be 2
        Get-CliExitCode -Name Refused | Should -Be 3
        Get-CliExitCode -Name Incomplete | Should -Be 4
        Get-CliExitCode -Name Internal | Should -Be 5
    }
}

Describe 'Get-CliCapability' {
    It 'une ligne par étape, dans l''ordre ; seules les étapes câblées sont annoncées' {
        $steps = @(
            [pscustomobject]@{ Id = 'export-inventory'; Title = 'Inventaire'; Section = 10 }
            [pscustomobject]@{ Id = 'remove-onedrive'; Title = 'OneDrive'; Section = 3 }
            [pscustomobject]@{ Id = 'install-software'; Title = 'Logiciels'; Section = 8 }
        )
        $capabilities = @(Get-CliCapability -Step $steps)
        $capabilities.Count | Should -Be 3
        $capabilities[0].rank | Should -Be 1
        $capabilities[0].status | Should -Be 'executable'
        $capabilities[0].requestField | Should -BeNullOrEmpty
        $capabilities[1].status | Should -Be 'unsupported'
        $capabilities[2].step | Should -Be 'install-software'
        $capabilities[2].section | Should -Be 8
        $capabilities[2].status | Should -Be 'executable'
        $capabilities[2].requestField | Should -Be 'installSoftware'
        Get-CliStepStatus -StepId 'join-domain' | Should -Be 'unsupported'
    }

    It 'plan valable 4 heures (décision du 06/12)' {
        (Get-CliPlanLifetime).TotalHours | Should -Be 4
    }
}

Describe 'Get-CliContract' {
    BeforeAll { $script:Contract = Get-CliContract -Capability @([ordered]@{ rank = 1; step = 'export-inventory'; status = 'unsupported' }) }

    It 'les cinq actions du contrat, toutes disponibles depuis l''étape 3 ; apply demande les droits administrateur' {
        @($script:Contract.actions | ForEach-Object { $_.name }) -join ',' | Should -Be 'help,inspect,plan,apply,status'
        @($script:Contract.actions | Where-Object { $_.available } | ForEach-Object { $_.name }) -join ',' | Should -Be 'help,inspect,plan,apply,status'
        ($script:Contract.actions | Where-Object { $_.name -eq 'help' }).requiresAdministrator | Should -BeFalse
        ($script:Contract.actions | Where-Object { $_.name -eq 'apply' }).requiresAdministrator | Should -BeTrue
    }

    It 'codes de sortie, enveloppe, demande v1 avec exemple, statuts de capacité' {
        @($script:Contract.exitCodes | ForEach-Object { $_.code }) -join ',' | Should -Be '0,2,3,4,5'
        ($script:Contract.exitCodes | Where-Object { $_.code -eq 2 }).meaning | Should -Match 'invalides'
        ($script:Contract.exitCodes | Where-Object { $_.code -eq 5 }).meaning | Should -Match '^Défaillance interne'
        @($script:Contract.envelope.Keys) -join ',' | Should -Be 'schemaVersion,action,status,warnings,error,result,planId,runId'
        $script:Contract.request.schemaVersion | Should -Be 1
        @($script:Contract.request.fields | ForEach-Object { $_.name }) | Should -Contain 'installSoftware'
        @($script:Contract.request.example.installSoftware) -join ',' | Should -Be '7-zip,mozilla-firefox'
        @($script:Contract.capabilityStatuses | ForEach-Object { $_.status }) -join ',' | Should -Be 'plannable,executable,interactionRequired,unsupported'
        @($script:Contract.capabilities).Count | Should -Be 1
    }

    It 'codes d''erreur : chacun une fois, avec son code de sortie ; aucun code émis par la CLI n''y manque' {
        $listed = @($script:Contract.errorCodes | ForEach-Object { $_.code })
        @($listed | Sort-Object -Unique).Count | Should -Be $listed.Count
        foreach ($entry in @($script:Contract.errorCodes)) {
            @(2, 3, 5) | Should -Contain $entry.exitCode -Because $entry.code
            $entry.meaning | Should -Not -BeNullOrEmpty
        }
        ($script:Contract.errorCodes | Where-Object { $_.code -eq 'planStale' }).exitCode | Should -Be 3
        ($script:Contract.errorCodes | Where-Object { $_.code -eq 'unknownRunId' }).exitCode | Should -Be 2
        # Codes réellement émis : relevés dans le code de la CLI (enveloppe d'erreur, refus, échecs).
        $root = Get-RepoRoot
        $sources = @('FastPrepare.Cli.ps1', 'src\FastPrepare.Application\Cli.ps1', 'src\FastPrepare.Core\Public\CliRun.ps1') |
            ForEach-Object { [System.IO.File]::ReadAllText((Join-Path $root $_)) }
        $pattern = "(?:-ErrorCode|&\s*\`$(?:invalid|refuse)|&\s*\`$(?:stop|fail)\s+'\w+'|\bcode\s*=)\s*'(\w+)'"
        $emitted = @([regex]::Matches(($sources -join "`n"), $pattern) | ForEach-Object { $_.Groups[1].Value } | Sort-Object -Unique)
        $emitted.Count | Should -BeGreaterThan 15
        foreach ($code in $emitted) { $listed | Should -Contain $code -Because "code émis par la CLI : $code" }
        # Et réciproquement : aucun code annoncé qui ne serait jamais émis.
        foreach ($code in $listed) { $emitted | Should -Contain $code -Because "code annoncé par help : $code" }
    }

    It 'sérialisable en JSON et relisible (profondeur suffisante)' {
        $json = ConvertTo-Json -InputObject (New-CliEnvelope -Action 'help' -Result $script:Contract) -Depth 12
        $back = $json | ConvertFrom-Json
        $back.result.request.example.installSoftware[1] | Should -Be 'mozilla-firefox'
        $back.result.actions[0].parameters[0] | Should -Be 'Format'
    }
}

Describe 'Format-CliText' {
    It 'aide : actions, codes de sortie, demande' {
        $text = Format-CliText -Envelope (New-CliEnvelope -Action 'help' -Result (Get-CliContract))
        $text | Should -Match 'contrat v1'
        $text | Should -Match 'apply — '
        $text | Should -Not -Match '\[pas encore disponible\]'
        $text | Should -Match '5 : Défaillance interne'
        $text | Should -Match 'Codes d''erreur'
        $text | Should -Match 'planStale\s+3\s+apply'
        $text | Should -Match 'installSoftware'
    }

    It 'bilan (apply, status) : état, actions, redémarrage jamais lancé, commande de relecture' {
        $run = [ordered]@{
            runId = '11111111-2222-3333-4444-555555555555'; planId = 'p-1'; mode = 'Real'
            target = [ordered]@{ hostName = 'PC-TEST'; serialNumber = 'SN0000TEST' }
            runState = 'completed'; note = 'Exécution terminée.'; outcome = 'incomplete'
            startedAt = '2026-12-06T10:00:00Z'; endedAt = '2026-12-06T10:05:00Z'
            actions = @(
                [ordered]@{ index = 1; status = 'succeeded'; target = '7-Zip (winget)'; detail = $null }
                [ordered]@{ index = 2; status = 'failed'; target = 'Mozilla Firefox (winget)'; detail = 'code de sortie 1' }
            )
            rebootRequired = $true; stateFile = 'E:\logs\cli\x.json'; journal = 'E:\logs\Journal.log'
        }
        $text = Format-CliText -Envelope (New-CliEnvelope -Action 'apply' -Result $run -RunId $run.runId)
        $text | Should -Match 'Exécution 11111111-2222-3333-4444-555555555555 — plan p-1, mode Real'
        $text | Should -Match 'État : completed'
        $text | Should -Match 'Résultat : incomplet'
        $text | Should -Match '2\. failed\s+Mozilla Firefox \(winget\) — code de sortie 1'
        $text | Should -Match 'Redémarrage nécessaire : oui \(jamais lancé par l''outil\)'
        $text | Should -Match '-Action status -RunId 11111111'
    }

    It 'erreur : code et message' {
        Format-CliText -Envelope (New-CliEnvelope -Action 'xyz' -ErrorCode 'invalidArguments' -ErrorMessage 'Action inconnue') |
            Should -Be 'ERREUR (invalidArguments) : Action inconnue'
    }
}
