<#
    Étapes de désinstallation (itération 4) en mode réel, adaptateurs remplacés par des simulacres.
#>
BeforeAll {
    . (Join-Path $PSScriptRoot '..\TestHelpers.ps1')
    Import-FastPrepareModule Core, Infrastructure, Application
    $m = @{ ModuleName = 'FastPrepare.Application' }
    $profiles = [pscustomobject]@{ Root = 'C:\Users'; Current = 'C:\Users\technicien'; Default = 'C:\Users\Default' }
}

Describe 'Mode réel — désinstallations' {
    BeforeEach {
        Mock @m Get-ProfileLocation { $profiles }
        Mock @m Get-CurrentUserSid { 'S-1-5-21-1-2-3-1001' }
        Mock @m Remove-LocalAccountWithProfile { [pscustomobject]@{ AccountRemoved = $true; ProfileRemoved = $true; LeftoverFolder = $null } }
        Mock @m Initialize-OdtFolder { 'C:\ODT\setup.exe' }
        Mock @m Invoke-Odt { [pscustomobject]@{ RebootRequired = $false; ConfigurationPath = 'C:\ODT\c.xml' } }
        # Office présent avant ODT, absent après (contrôle qui suit la suppression).
        $script:officeChecks = 0
        Mock @m Get-InstalledOfficeKind { $script:officeChecks++; $present = $script:officeChecks -eq 1; [pscustomobject]@{ ClickToRun = $present; Msi = $present } }
        Mock @m Get-OfficeClickToRunProduct { @() }
        Mock @m Remove-AppxEverywhere { [pscustomobject]@{ Installed = @('x'); Provisioned = @() } }
        Mock @m Get-MsiProductCodeByName { '{11111111-2222-3333-4444-555555555555}' }
        Mock @m Uninstall-MsiProduct { [pscustomobject]@{ RebootRequired = $false } }
        Mock @m Remove-GuardedFolder { [pscustomobject]@{ Changed = $true } }
        Mock @m Stop-ProcessByName { 0 }
        Mock @m Uninstall-OneDrive { [pscustomobject]@{ Changed = $true } }
        Mock @m Remove-DefaultProfileOneDriveRun { [pscustomobject]@{ Changed = $true } }
        Mock @m Get-OneDriveClientState { [pscustomobject]@{ Present = $false; Reasons = @() } }
        Mock @m Start-Sleep { }
        Mock @m Invoke-UninstallCommand { [pscustomobject]@{ RebootRequired = $false; ExitCode = 0; MissingPath = $null } }
        # Jamais le registre du poste de test : le logiciel est présent avant sa désinstallation.
        Mock @m Test-UninstallEntryPresent { $true }
        Mock @m Wait-UninstallEntryRemoval { $true }
        $context = New-TestContext -Folder $TestDrive -Mode Real
    }

    It 'sections 2 à 4 cochées : toutes les actions réussissent, dans l''ordre du cahier' {
        $selection = New-Selection
        $selection.LocalAccounts.Items = @((New-TestSnapshot).LocalAccounts.Removable)
        foreach ($p in 'OfficeClickToRun', 'OfficeMsi', 'OutlookClassic', 'OutlookNew', 'OneNote', 'Teams', 'OneDrive', 'OneDriveFolder') { $selection.MicrosoftApps.$p = $true }
        $selection.Software.Items = @(
            [pscustomobject]@{ Name = 'Assistant'; Version = '2'; Silent = $false; Method = 'Assistant'; Command = 'C:\A\setup.exe /remove' }
            [pscustomobject]@{ Name = 'Muet'; Version = '1'; Silent = $true; Method = 'MSI'; Command = 'msiexec.exe /x {GUID} /qn /norestart' }
        )
        $plan = New-ExecutionPlan -Selection $selection -Snapshot (New-TestSnapshot) -Context $context
        $results = Invoke-ExecutionPlan -Plan $plan -Context $context

        @($results | Where-Object Outcome -NE 'Succeeded') | Should -BeNullOrEmpty
        Should -Invoke @m Remove-LocalAccountWithProfile -Times 1 -ParameterFilter { $Sid -eq 'S-1-5-21-1-2-3-1002' }
        Should -Invoke @m Invoke-Odt -Times 1 -ParameterFilter { $Xml -match 'Remove All="TRUE"' -and $Xml -match 'RemoveMSI' }
        Should -Invoke @m Remove-AppxEverywhere -Times 4    # nouvel Outlook, OneNote, MSTeams, MicrosoftTeams
        Should -Invoke @m Uninstall-MsiProduct -Times 1
        Should -Invoke @m Remove-GuardedFolder -Times 1 -ParameterFilter { $Path -eq 'C:\Users\technicien\AppData\Local\Microsoft\Teams' -and $AllowInsideProfile }
        Should -Invoke @m Remove-GuardedFolder -Times 1 -ParameterFilter { $Path -eq 'C:\Users\technicien\OneDrive' -and $AllowInsideProfile }
        Should -Invoke @m Remove-DefaultProfileOneDriveRun -Times 1 -ParameterFilter { $DefaultProfilePath -eq 'C:\Users\Default' }
        Should -Invoke @m Invoke-UninstallCommand -Times 1 -ParameterFilter { $Command -like 'msiexec*' -and -not $Interactive }
        Should -Invoke @m Invoke-UninstallCommand -Times 1 -ParameterFilter { $Command -like 'C:\A\setup.exe*' -and $Interactive }
    }

    It 'OneDrive : désinstallation en échec, dossier conservé ; les autres actions continuent (audit BUG-003)' {
        Mock @m Uninstall-OneDrive { throw '« OneDriveSetup.exe » : code de sortie 1' }
        Mock @m Get-OneDriveClientState { [pscustomobject]@{ Present = $true; Reasons = @('client installé : C:\Users\technicien\AppData\Local\Microsoft\OneDrive\OneDrive.exe') } }
        $selection = New-Selection
        $selection.MicrosoftApps.OneDrive = $true; $selection.MicrosoftApps.OneDriveFolder = $true
        $results = @(Invoke-ExecutionPlan -Plan (New-ExecutionPlan -Selection $selection -Snapshot (New-TestSnapshot) -Context $context) -Context $context)
        $results.Count | Should -Be 3
        $results[0].Outcome | Should -Be 'Failed'
        $results[1].Outcome | Should -Be 'Succeeded'      # clé Run du profil Default, indépendante
        $results[2].Outcome | Should -Be 'Failed'
        $results[2].Error | Should -Match 'OneDrive encore présent.*dossier conservé'
        Should -Invoke @m Remove-GuardedFolder -Times 0
    }

    It 'OneDrive : client parti après un court délai, dossier supprimé' {
        $script:clientChecks = 0
        Mock @m Get-OneDriveClientState { $script:clientChecks++; [pscustomobject]@{ Present = ($script:clientChecks -lt 3); Reasons = @('1 processus OneDrive en cours') } }
        $selection = New-Selection
        $selection.MicrosoftApps.OneDrive = $true; $selection.MicrosoftApps.OneDriveFolder = $true
        $results = @(Invoke-ExecutionPlan -Plan (New-ExecutionPlan -Selection $selection -Snapshot (New-TestSnapshot) -Context $context) -Context $context)
        @($results | Where-Object Outcome -NE 'Succeeded') | Should -BeNullOrEmpty
        Should -Invoke @m Remove-GuardedFolder -Times 1
    }

    It 'Office absent du poste : l''outil de déploiement n''est ni téléchargé ni lancé, l''action réussit' {
        Mock @m Get-InstalledOfficeKind { [pscustomobject]@{ ClickToRun = $false; Msi = $false } }
        $selection = New-Selection
        $selection.MicrosoftApps.OfficeClickToRun = $true
        $selection.MicrosoftApps.OfficeMsi = $true
        $plan = New-ExecutionPlan -Selection $selection -Snapshot (New-TestSnapshot) -Context $context
        $results = Invoke-ExecutionPlan -Plan $plan -Context $context
        @($results | Where-Object Outcome -NE 'Succeeded') | Should -BeNullOrEmpty
        Should -Invoke @m Initialize-OdtFolder -Times 0
        Should -Invoke @m Invoke-Odt -Times 0
        ([System.IO.File]::ReadAllText($context.Log.FilePath)) | Should -Match 'Office : déjà absent'
    }

    It 'Office Click-to-Run encore présent après ODT : échec explicite' {
        Mock @m Get-InstalledOfficeKind { [pscustomobject]@{ ClickToRun = $true; Msi = $false } }
        Mock @m Get-OfficeClickToRunProduct { @('O365BusinessRetail') }
        $selection = New-Selection
        $selection.MicrosoftApps.OfficeClickToRun = $true
        $results = Invoke-ExecutionPlan -Plan (New-ExecutionPlan -Selection $selection -Snapshot (New-TestSnapshot) -Context $context) -Context $context
        $results[0].Outcome | Should -Be 'Failed'
        $results[0].Error | Should -Match 'encore présent \(O365BusinessRetail\)'
    }

    It 'Office MSI encore inscrit après ODT : action en échec, redémarrage gardé au bilan (audit BUG-023)' {
        Mock @m Get-InstalledOfficeKind { [pscustomobject]@{ ClickToRun = $false; Msi = $true; MsiProducts = @([pscustomobject]@{ DisplayName = 'Microsoft Office Professionnel Plus 2016'; ProductCode = '{90160000-0011-0000-0000-0000000FF1CE}' }) } }
        $selection = New-Selection
        $selection.MicrosoftApps.OfficeMsi = $true
        $results = Invoke-ExecutionPlan -Plan (New-ExecutionPlan -Selection $selection -Snapshot (New-TestSnapshot) -Context $context) -Context $context
        $results[0].Outcome | Should -Be 'Failed'
        $results[0].Error | Should -Match 'Office MSI encore inscrit sur le poste \(Microsoft Office Professionnel Plus 2016 \{90160000-0011.*redémarrage final'
        $results[0].RebootRequired | Should -BeTrue
        Should -Invoke @m Invoke-Odt -Times 1 -ParameterFilter { $Xml -match 'RemoveMSI' -and $Xml -notmatch 'Remove All' }
        ([System.IO.File]::ReadAllText($context.Log.FilePath)) | Should -Not -Match 'suppression vérifiée'
    }

    It 'Office MSI coché avec une installation d''Office : retrait annoncé et fait par l''installation, aucune action à part (audit BUG-023)' {
        $selection = New-Selection
        $selection.MicrosoftApps.OfficeMsi = $true
        $selection.Office.EditionKey = 'O365'
        $plan = New-ExecutionPlan -Selection $selection -Snapshot (New-TestSnapshot) -Context $context
        @($plan.Actions | Where-Object StepId -EQ 'remove-microsoft-apps').Count | Should -Be 0
        $install = $plan.Actions | Where-Object StepId -EQ 'install-office'
        $install.Parameters.Xml | Should -Match '<RemoveMSI />'
        $install.Label | Should -Match 'retire aussi Office MSI'
    }

    It 'ODT : applications Office ouvertes annoncées au récapitulatif' {
        $selection = New-Selection
        $selection.MicrosoftApps.OfficeClickToRun = $true
        $selection.Office.EditionKey = 'O365'
        $plan = New-ExecutionPlan -Selection $selection -Snapshot (New-TestSnapshot) -Context $context
        foreach ($action in @($plan.Actions | Where-Object { $_.StepId -in 'remove-microsoft-apps', 'install-office' })) {
            $action.Label | Should -Match 'fermées sans enregistrer'
        }
    }

    It 'seul Office MSI présent, seule la suppression Click-to-Run demandée : rien à faire' {
        Mock @m Get-InstalledOfficeKind { [pscustomobject]@{ ClickToRun = $false; Msi = $true; MsiProducts = @([pscustomobject]@{ DisplayName = 'Microsoft Office Professionnel Plus 2016'; ProductCode = '{90160000-0011-0000-0000-0000000FF1CE}' }) } }
        $selection = New-Selection
        $selection.MicrosoftApps.OfficeClickToRun = $true
        $plan = New-ExecutionPlan -Selection $selection -Snapshot (New-TestSnapshot) -Context $context
        [void](Invoke-ExecutionPlan -Plan $plan -Context $context)
        Should -Invoke @m Invoke-Odt -Times 0
    }

    It 'compte devenu protégé au moment d''exécuter (session ouverte entre-temps) : refus' {
        Mock @m Get-CurrentUserSid { 'S-1-5-21-1-2-3-1002' }
        $selection = New-Selection
        $selection.LocalAccounts.Items = @((New-TestSnapshot).LocalAccounts.Removable)
        $plan = New-ExecutionPlan -Selection $selection -Snapshot (New-TestSnapshot) -Context $context
        $results = Invoke-ExecutionPlan -Plan $plan -Context $context
        $results[0].Outcome | Should -Be 'Failed'
        $results[0].Error | Should -Match 'protégé'
        Should -Invoke @m Remove-LocalAccountWithProfile -Times 0
    }

    It 'profil hors du dossier des profils : refus par la garde de chemin' {
        $snapshot = New-TestSnapshot
        $snapshot.LocalAccounts.Removable[0].ProfilePath = 'C:\Windows'
        $selection = New-Selection
        $selection.LocalAccounts.Items = @($snapshot.LocalAccounts.Removable)
        $plan = New-ExecutionPlan -Selection $selection -Snapshot $snapshot -Context $context
        $results = Invoke-ExecutionPlan -Plan $plan -Context $context
        $results[0].Error | Should -Match 'garde de chemin'
        Should -Invoke @m Remove-LocalAccountWithProfile -Times 0
    }

    It 'logiciel encore présent après l''assistant (annulé) : échec signalé' {
        Mock @m Wait-UninstallEntryRemoval { $false }
        $selection = New-Selection
        $selection.Software.Items = @([pscustomobject]@{ Name = 'Tenace'; Version = '1'; Silent = $false; Method = 'Assistant'; Command = 'C:\T\u.exe' })
        $plan = New-ExecutionPlan -Selection $selection -Snapshot (New-TestSnapshot) -Context $context
        $results = Invoke-ExecutionPlan -Plan $plan -Context $context
        $results[0].Outcome | Should -Be 'Failed'
        $results[0].Error | Should -Match 'toujours présent'
    }

    It 'Teams Machine-Wide Installer absent : succès, rien désinstallé' {
        Mock @m Get-MsiProductCodeByName { }
        $selection = New-Selection
        $selection.MicrosoftApps.Teams = $true
        $plan = New-ExecutionPlan -Selection $selection -Snapshot (New-TestSnapshot) -Context $context
        $results = Invoke-ExecutionPlan -Plan $plan -Context $context
        @($results | Where-Object Outcome -NE 'Succeeded') | Should -BeNullOrEmpty
        Should -Invoke @m Uninstall-MsiProduct -Times 0
    }

    It 'déjà retiré par une action précédente : rien n''est lancé, action réussie (journal réel du 02/12)' {
        Mock @m Test-UninstallEntryPresent { $false }
        $selection = New-Selection
        $selection.Software.Items = @([pscustomobject]@{ Name = 'Service de maintenance d''exemple'; Version = '1'; Silent = $true; Method = 'NSIS'; Command = '"C:\Program Files (x86)\Exemple\uninstall.exe" /S' })
        $results = @(Invoke-ExecutionPlan -Plan (New-ExecutionPlan -Selection $selection -Snapshot (New-TestSnapshot) -Context $context) -Context $context)
        $results[0].Outcome | Should -Be 'Succeeded'
        Should -Invoke @m Invoke-UninstallCommand -Times 0
        ([System.IO.File]::ReadAllText($context.Log.FilePath)) | Should -Match 'déjà désinstallé par une action précédente'
    }

    It 'entrée orpheline (programme de désinstallation absent) : à vérifier, sans attente' {
        Mock @m Invoke-UninstallCommand { [pscustomobject]@{ RebootRequired = $false; ExitCode = $null; MissingPath = 'C:\Program Files (x86)\agent-exemple\uninstall.exe' } }
        $selection = New-Selection
        $selection.Software.Items = @([pscustomobject]@{ Name = 'Agent RMM d''exemple'; Version = '5'; Silent = $false; Method = 'Assistant'; Command = '"C:\Program Files (x86)\agent-exemple\uninstall.exe"' })
        $results = @(Invoke-ExecutionPlan -Plan (New-ExecutionPlan -Selection $selection -Snapshot (New-TestSnapshot) -Context $context) -Context $context)
        $results[0].Outcome | Should -Be 'Review'
        $results[0].Error | Should -Match 'entrée orpheline.*agent-exemple'
        Should -Invoke @m Wait-UninstallEntryRemoval -Times 0
        $text = [System.IO.File]::ReadAllText($context.Log.FilePath)
        $text | Should -Match 'Rapport final — 0 action\(s\) réussie\(s\), 0 en échec, 1 à vérifier'
        $text | Should -Match 'À vérifier : .*entrée orpheline'
    }

    It 'msiexec 1605 : entrée encore là = à vérifier ; entrée disparue = réussi ; jamais d''attente' {
        Mock @m Invoke-UninstallCommand { [pscustomobject]@{ RebootRequired = $false; ExitCode = 1605; MissingPath = $null } }
        $selection = New-Selection
        $selection.Software.Items = @([pscustomobject]@{ Name = 'Complément d''exemple'; Version = '1'; Silent = $true; Method = 'MSI'; Command = 'msiexec.exe /x {11111111-2222-3333-4444-555555555555} /qn /norestart' })
        $results = @(Invoke-ExecutionPlan -Plan (New-ExecutionPlan -Selection $selection -Snapshot (New-TestSnapshot) -Context $context) -Context $context)
        $results[0].Outcome | Should -Be 'Review'
        $results[0].Error | Should -Match 'non inscrit pour ce compte \(msiexec 1605\)'
        $script:presence = 0
        Mock @m Test-UninstallEntryPresent { $script:presence++; $script:presence -eq 1 }
        $results = @(Invoke-ExecutionPlan -Plan (New-ExecutionPlan -Selection $selection -Snapshot (New-TestSnapshot) -Context $context) -Context $context)
        $results[0].Outcome | Should -Be 'Succeeded'
        Should -Invoke @m Wait-UninstallEntryRemoval -Times 0
    }

    It 'une seule action par logiciel : Office, Teams, OneDrive de la liste ne sont jamais désinstallés ici' {
        $selection = New-Selection
        $selection.Software.Items = @(
            [pscustomobject]@{ Name = 'Microsoft 365 Apps for business - fr-fr'; Version = '16'; Silent = $false; Method = 'Assistant'; Command = '"C:\Program Files\Common Files\Microsoft Shared\ClickToRun\OfficeClickToRun.exe" scenario=install productstoremove=O365BusinessRetail.16_fr-fr_x-none' }
            [pscustomobject]@{ Name = 'Microsoft Teams'; Version = '1'; Silent = $false; Method = 'Assistant'; Command = '"C:\Users\t\AppData\Local\Microsoft\Teams\Update.exe" --uninstall -s' }
            [pscustomobject]@{ Name = 'Microsoft OneDrive'; Version = '25'; Silent = $false; Method = 'Assistant'; Command = '"C:\Program Files\Microsoft OneDrive\25.0\OneDriveSetup.exe" /uninstall /allusers' }
        )
        $plan = New-ExecutionPlan -Selection $selection -Snapshot (New-TestSnapshot) -Context $context
        @($plan.Actions).Count | Should -Be 0
        @($plan.Warnings).Count | Should -Be 3
        ($plan.Warnings -join "`n") | Should -Match 'Office Click-to-Run'
    }

    It 'logiciel sans commande de désinstallation : avertissement, pas d''action' {
        $selection = New-Selection
        $selection.Software.Items = @([pscustomobject]@{ Name = 'Orphelin'; Version = '1'; Silent = $false; Method = 'Aucune commande'; Command = $null })
        $plan = New-ExecutionPlan -Selection $selection -Snapshot (New-TestSnapshot) -Context $context
        @($plan.Actions).Count | Should -Be 0
        ($plan.Warnings -join "`n") | Should -Match 'Orphelin'
    }
}
