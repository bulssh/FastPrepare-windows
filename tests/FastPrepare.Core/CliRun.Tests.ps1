<#
    Exécution par la CLI (DEC41, étape 3) : lecture d'un plan soumis à apply, motifs de refus,
    états des actions, verdict, état relu par status. Règles pures.
#>
BeforeAll {
    . (Join-Path $PSScriptRoot '..\TestHelpers.ps1')
    Import-FastPrepareModule Core
    $script:Fingerprint = 'a' * 64
    function New-PlanText {
        param([hashtable]$Change = @{}, [string[]]$Remove = @())
        $plan = [ordered]@{
            kind            = 'FastPrepare.CliPlan'
            contractVersion = 1
            planId          = '0f8fad5b-d9cb-469f-a165-70867728950e'
            createdAt       = '2026-12-06T10:00:00Z'
            expiresAt       = '2026-12-06T14:00:00Z'
            mode            = 'Real'
            target          = [ordered]@{ hostName = 'PC-TEST'; manufacturer = 'Dell Inc.'; model = 'Latitude'; serialNumber = 'SN0000TEST' }
            request         = [ordered]@{ schemaVersion = 1; installSoftware = @('7-zip') }
            actions         = @([ordered]@{ index = 1; stepId = 'install-software' })
            fingerprint     = $script:Fingerprint
        }
        foreach ($key in $Change.Keys) { $plan[$key] = $Change[$key] }
        foreach ($key in $Remove) { $plan.Remove($key) }
        return (ConvertTo-Json -InputObject $plan -Depth 6)
    }
    function New-FreshDocument {
        param([hashtable]$Change = @{})
        $fresh = [ordered]@{
            target      = [ordered]@{ hostName = 'PC-TEST'; manufacturer = 'Dell Inc.'; model = 'Latitude'; serialNumber = 'SN0000TEST' }
            fingerprint = $script:Fingerprint
            canApply    = $true
            blockers    = @()
        }
        foreach ($key in $Change.Keys) { $fresh[$key] = $Change[$key] }
        return $fresh
    }
    $script:Now = [datetime]::SpecifyKind([datetime]'2026-12-06T12:00:00', 'Utc')
}

Describe 'ConvertFrom-CliPlanText' {
    It 'plan valide : champs de comparaison repris, expiration en UTC, demande en texte JSON' {
        $parsed = ConvertFrom-CliPlanText -Text (New-PlanText)
        @($parsed.Errors).Count | Should -Be 0
        $parsed.Plan.PlanId | Should -Be '0f8fad5b-d9cb-469f-a165-70867728950e'
        $parsed.Plan.ExpiresAt.Kind | Should -Be 'Utc'
        $parsed.Plan.ExpiresAt.Hour | Should -Be 14
        $parsed.Plan.Mode | Should -Be 'Real'
        $parsed.Plan.Target.serialNumber | Should -Be 'SN0000TEST'
        ($parsed.Plan.RequestText | ConvertFrom-Json).installSoftware[0] | Should -Be '7-zip'
        $parsed.Plan.PSObject.Properties.Name | Should -Not -Contain 'Actions'
    }

    It '<Name> : refusé' -ForEach @(
        @{ Name = 'texte vide'; Text = ' '; Pattern = 'Plan vide' }
        @{ Name = 'JSON invalide'; Text = '{ "kind": '; Pattern = 'JSON invalide' }
        @{ Name = 'tableau'; Text = '[1]'; Pattern = 'objet JSON' }
        @{ Name = 'demande au lieu d''un plan'; Text = '{ "schemaVersion": 1, "installSoftware": [] }'; Pattern = 'pas un plan FastPrepare' }
    ) {
        $parsed = ConvertFrom-CliPlanText -Text $Text
        $parsed.Plan | Should -BeNullOrEmpty
        (@($parsed.Errors) -join ' | ') | Should -Match $Pattern
    }

    It 'champs falsifiés ou manquants : chaque motif est donné' {
        $text = New-PlanText -Change @{ contractVersion = 2; planId = 'pas-un-guid'; expiresAt = 'demain'; mode = 'real'; fingerprint = 'ABC' } -Remove 'target', 'request'
        $errors = @((ConvertFrom-CliPlanText -Text $text).Errors) -join ' | '
        foreach ($pattern in 'contrat v1', 'planId', 'expiresAt', 'mode', 'empreinte', 'target', 'request') { $errors | Should -Match $pattern }
    }

    It 'clé en double : plan ambigu' {
        $text = (New-PlanText) -replace '"mode":\s*"Real"', '"mode": "Real", "mode": "Simulation"'
        (@((ConvertFrom-CliPlanText -Text $text).Errors) -join ' | ') | Should -Match "'mode' écrit deux fois"
    }
}

Describe 'Get-CliApplyRefusal' {
    BeforeAll { $script:Plan = (ConvertFrom-CliPlanText -Text (New-PlanText)).Plan }

    It 'plan conforme, avant et après le relevé : aucun refus' {
        Get-CliApplyRefusal -Plan $script:Plan -Mode 'Real' -Now $script:Now | Should -BeNullOrEmpty
        Get-CliApplyRefusal -Plan $script:Plan -Mode 'Real' -Now $script:Now -Fresh (New-FreshDocument) | Should -BeNullOrEmpty
    }

    It '<Code> : <Name>' -ForEach @(
        @{ Name = 'apply dans l''autre mode'; Code = 'modeMismatch'; Mode = 'Simulation'; Hour = 12; Fresh = $null; Pattern = 'mode Real, apply lancé en mode Simulation' }
        @{ Name = 'plan de plus de 4 heures'; Code = 'planExpired'; Mode = 'Real'; Hour = 15; Fresh = $null; Pattern = 'expiré.*refaire' }
        @{ Name = 'autre poste'; Code = 'targetMismatch'; Mode = 'Real'; Hour = 12; Fresh = @{ target = [ordered]@{ hostName = 'PC-TEST'; manufacturer = 'Dell Inc.'; model = 'Latitude'; serialNumber = 'AUTRE' } }; Pattern = 'serialNumber.*AUTRE' }
        @{ Name = 'configuration ou catalogue modifiés'; Code = 'planStale'; Mode = 'Real'; Hour = 12; Fresh = @{ fingerprint = ('b' * 64) }; Pattern = 'empreinte différente' }
        @{ Name = 'vérification en échec au moment d''apply'; Code = 'blocked'; Mode = 'Real'; Hour = 12; Fresh = @{ canApply = $false; blockers = @('Vérification « Connexion internet » en échec') }; Pattern = 'Connexion internet' }
    ) {
        $now = [datetime]::SpecifyKind((Get-Date -Year 2026 -Month 12 -Day 6 -Hour $Hour -Minute 0 -Second 1), 'Utc')
        $fresh = if ($null -ne $Fresh) { New-FreshDocument -Change $Fresh } else { $null }
        $refusal = Get-CliApplyRefusal -Plan $script:Plan -Mode $Mode -Now $now -Fresh $fresh
        $refusal.Code | Should -Be $Code
        $refusal.Message | Should -Match $Pattern
    }
}

Describe 'États et verdict' {
    It 'résultats du moteur → états publics' {
        @('Simulated', 'Succeeded', 'Launched', 'Review', 'Failed', 'Skipped', 'Autre', '') | ForEach-Object { ConvertTo-CliActionStatus -Outcome $_ } |
            Should -Be @('simulated', 'succeeded', 'launched', 'review', 'failed', 'skipped', 'unknown', 'unknown')
    }

    It 'verdict : succeeded seulement si chaque action a un résultat confirmé (code 0), sinon incomplete (code 4)' {
        Get-CliRunVerdict -Status @('succeeded', 'succeeded') | Should -Be 'succeeded'
        Get-CliRunVerdict -Status @('simulated') | Should -Be 'succeeded'
        Get-CliRunVerdict -Status @() | Should -Be 'succeeded'
        foreach ($status in 'failed', 'launched', 'review', 'skipped', 'unknown', 'pending') {
            Get-CliRunVerdict -Status @('succeeded', $status) | Should -Be 'incomplete' -Because $status
        }
    }

    It 'comptes par état' {
        $counts = Get-CliRunCount -Status @('succeeded', 'failed', 'succeeded', 'pending')
        $counts.succeeded | Should -Be 2
        $counts.failed | Should -Be 1
        $counts.pending | Should -Be 1
        $counts.launched | Should -Be 0
    }
}

Describe 'Resolve-CliRunState' {
    It '<Expected> : état <Recorded>, processus <Alive>' -ForEach @(
        @{ Recorded = 'completed'; Alive = $null; Expected = 'completed' }
        @{ Recorded = 'running'; Alive = $true; Expected = 'running' }
        @{ Recorded = 'running'; Alive = $false; Expected = 'interrupted' }
        @{ Recorded = 'running'; Alive = $null; Expected = 'unknown' }
        @{ Recorded = 'n''importe'; Alive = $null; Expected = 'unknown' }
    ) {
        $resolved = Resolve-CliRunState -RecordedState $Recorded -ProcessAlive $Alive
        $resolved.RunState | Should -Be $Expected
        if (@('interrupted', 'unknown') -contains $Expected) { $resolved.Note | Should -Match 'refaire inspect et plan' }
    }
}

Describe 'Test-CliRunId et Protect-CliPublicText' {
    It 'seul un GUID est accepté (aucun chemin)' {
        Test-CliRunId -RunId '0f8fad5b-d9cb-469f-a165-70867728950e' | Should -BeTrue
        foreach ($bad in '', '..\..\config', '0f8fad5b-d9cb-469f-a165-70867728950e\..\x', 'abc') { Test-CliRunId -RunId $bad | Should -BeFalse -Because $bad }
    }

    It 'liens masqués dans un message public' {
        Protect-CliPublicText -Text 'Téléchargement impossible : https://telechargement.exemple.test/setup.exe?jeton=SECRET (404)' |
            Should -Be 'Téléchargement impossible : [lien masqué] (404)'
        Protect-CliPublicText -Text $null | Should -BeNullOrEmpty
    }
}
