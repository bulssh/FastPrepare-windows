<#
    Applications au démarrage (C2, DEC40) : relevé et désactivation simulés, jamais le vrai registre.
#>
BeforeAll {
    . (Join-Path $PSScriptRoot '..\TestHelpers.ps1')
    Import-FastPrepareModule Core, Infrastructure, Application
    $m = @{ ModuleName = 'FastPrepare.Application' }
    $i = @{ ModuleName = 'FastPrepare.Infrastructure' }
    function New-StartupTestApp([string]$Name, [bool]$Enabled = $true) {
        [pscustomobject]@{ Name = $Name; ValueName = $Name; Command = "C:\Exemple\$Name.exe"; Kind = 'Run'; Scope = 'Machine'; ApprovedKey = 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Explorer\StartupApproved\Run'; Enabled = $Enabled }
    }
}

Describe 'Étape « disable-startup-apps »' {
    It 'une action par application cochée et encore activée, avant la jonction au domaine' {
        $context = New-TestContext -Folder $TestDrive
        $selection = New-Selection
        $selection.StartupApps.Items = @((New-StartupTestApp 'Outil'), (New-StartupTestApp 'Ancien' -Enabled $false))
        $plan = New-ExecutionPlan -Selection $selection -Snapshot (New-TestSnapshot) -Context $context
        $actions = @($plan.Actions | Where-Object StepId -EQ 'disable-startup-apps')
        $actions.Count | Should -Be 1
        $actions[0].Label | Should -Match 'désactiver Outil \(pour tous les utilisateurs, clé Run\).*rien n''est supprimé'
        $actions[0].StepNumber | Should -Be 18
    }
    It 'mode réel : seule la valeur StartupApproved est écrite' {
        Mock @m Disable-StartupApp { [pscustomobject]@{ Changed = $true } }
        $context = New-TestContext -Folder $TestDrive -Mode Real
        $selection = New-Selection
        $selection.StartupApps.Items = @(New-StartupTestApp 'Outil')
        $results = Invoke-ExecutionPlan -Plan (New-ExecutionPlan -Selection $selection -Snapshot (New-TestSnapshot) -Context $context) -Context $context
        $results[0].Outcome | Should -Be 'Succeeded'
        Should -Invoke @m Disable-StartupApp -Times 1 -ParameterFilter { $ValueName -eq 'Outil' -and $ApprovedKey -like '*StartupApproved\Run' }
    }
}

Describe 'Disable-StartupApp (registre simulé)' {
    It 'écrit la valeur « désactivée » puis la relit ; déjà désactivée : rien' {
        $script:written = $null
        Mock @i Get-ItemProperty { if ($script:written) { [pscustomobject]@{ Outil = $script:written } } else { [pscustomobject]@{ Autre = [byte[]](2, 0) } } }
        Mock @i Test-Path { $true }
        Mock @i Set-ItemProperty { $script:written = [byte[]]$Value }
        Mock @i Remove-ItemProperty { throw 'rien ne doit être supprimé' }
        (Disable-StartupApp -ApprovedKey 'HKLM:\Exemple' -ValueName 'Outil').Changed | Should -BeTrue
        $script:written[0] | Should -Be 3
        Should -Invoke @i Set-ItemProperty -Times 1 -ParameterFilter { $Type -eq 'Binary' -and $Name -eq 'Outil' }
        (Disable-StartupApp -ApprovedKey 'HKLM:\Exemple' -ValueName 'Outil').Changed | Should -BeFalse
    }
}

Describe 'Get-StartupApp (registre et dossiers simulés)' {
    It 'clés Run du poste, état lu dans StartupApproved' {
        Mock @i Get-ItemProperty {
            switch -Wildcard ($LiteralPath) {
                'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Run' { [pscustomobject]@{ Outil = 'C:\Exemple\outil.exe'; Ancien = 'C:\Exemple\ancien.exe' } }
                '*StartupApproved\Run' { [pscustomobject]@{ Ancien = [byte[]](3, 0, 0, 0) } }
                default { $null }
            }
        }
        Mock @i Test-Path { $false }
        $apps = @(Get-StartupApp)
        $apps.Count | Should -Be 2
        ($apps | Where-Object Name -EQ 'Outil').Enabled | Should -BeTrue
        ($apps | Where-Object Name -EQ 'Ancien').Enabled | Should -BeFalse
        ($apps | Where-Object Name -EQ 'Outil').Scope | Should -Be 'Machine'
    }
}