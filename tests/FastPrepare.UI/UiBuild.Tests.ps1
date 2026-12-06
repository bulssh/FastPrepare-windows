<#
    Construction réelle de la fenêtre (WPF), sans l'afficher : tous les fichiers XAML sont chargés,
    chaque section est initialisée, chaque page est affichée, un profil entreprise fait
    l'aller-retour. Tests propres à Windows (ignorés ailleurs) : ce sont les premiers à lancer
    sur un poste Windows, car l'interface a été écrite sans pouvoir être affichée.
#>
BeforeDiscovery {
    $script:OnWindows = ($PSVersionTable.PSVersion.Major -lt 6) -or $IsWindows
}

Describe 'Fenêtre principale (construction WPF)' -Skip:(-not $script:OnWindows) {
    BeforeAll {
        . (Join-Path $PSScriptRoot '..\TestHelpers.ps1')
        Import-FastPrepareModule Core, Infrastructure, Application, UI
        $script:BuildContext = New-TestContext -Folder $TestDrive
        $script:BuildSnapshot = New-TestSnapshot
        $script:BuildError = $null
        try {
            InModuleScope FastPrepare.UI -Parameters @{ Context = $script:BuildContext } {
                param($Context)
                $script:TestWindow = New-MainWindow -Context $Context
            }
        } catch {
            $script:BuildError = $_
        }
    }

    It 'se construit sans erreur (XAML, thème, sections, profils)' {
        $script:BuildError | Should -BeNullOrEmpty
        InModuleScope FastPrepare.UI { $script:TestWindow | Should -BeOfType [System.Windows.Window] }
    }

    It 'chaque section a reçu son fragment et ses contrôles' {
        InModuleScope FastPrepare.UI {
            foreach ($section in (Get-UiSection)) {
                $section.Controls | Should -Not -BeNullOrEmpty -Because "section $($section.Id)"
                if ($section.XamlFile) { $section.Root | Should -Not -BeNullOrEmpty -Because "section $($section.Id)" }
            }
        }
    }

    It 'chaque page s''affiche ; une seule est visible à la fois' {
        InModuleScope FastPrepare.UI {
            foreach ($id in @($script:Pages.Keys)) {
                { Show-WizardPage -Id $id } | Should -Not -Throw -Because "page $id"
                $visible = @($script:Pages.Values | Where-Object { $_.Root.Visibility -eq 'Visible' })
                $visible.Count | Should -Be 1
                $visible[0].Page.Id | Should -Be $id
                $script:Shell.Controls.TxtPageTitle.Text | Should -Be $script:Pages[$id].Page.Title
            }
        }
    }

    It 'lancement en échec avant le démarrage du travail : formulaire déverrouillé (audit BUG-010)' {
        InModuleScope FastPrepare.UI -Parameters @{ Snapshot = $script:BuildSnapshot } {
            param($Snapshot)
            $script:Snapshot = $Snapshot
            Mock New-ExecutionPlan { [pscustomobject]@{ Actions = @(); Warnings = @(); StepCount = 18 } }
            Mock Start-ExecutionPlan { throw 'ouverture du runspace impossible' }
            { Invoke-Launch } | Should -Throw '*runspace*'
            $script:Running | Should -BeFalse
            [string]$script:Shell.Controls.PbRun.Visibility | Should -Be 'Collapsed'
            [string]$script:Shell.Controls.BdRunBanner.Visibility | Should -Be 'Collapsed'
            $script:LaunchSelection | Should -BeNullOrEmpty
        }
    }

    It 'verrou commun avec la CLI (DEC41) : en mode réel, Lancer est refusé si un apply tourne ; verrou rendu en cas d''abandon' {
        InModuleScope FastPrepare.UI -Parameters @{ Snapshot = $script:BuildSnapshot } {
            param($Snapshot)
            $script:Snapshot = $Snapshot
            $savedMode = $script:Context.Mode
            try {
                $script:Context.Mode = 'Real'
                Mock New-ExecutionPlan { [pscustomobject]@{ Actions = @(); Warnings = @(); StepCount = 18 } }
                Mock Show-LaunchMessage { if ($Button -eq 'YesNo') { 'Yes' } else { 'OK' } }
                Mock Start-ExecutionPlan { throw 'ouverture du runspace impossible' }
                Mock Exit-PreparationLock { }

                # Verrou déjà pris (apply en cours) : message, rien n'est lancé.
                Mock Enter-PreparationLock { [pscustomobject]@{ Acquired = $false; Abandoned = $false; Mutex = $null } }
                Invoke-Launch
                Should -Invoke Start-ExecutionPlan -Times 0
                Should -Invoke Show-LaunchMessage -Times 1 -ParameterFilter { $Button -eq 'OK' -and $Text -match 'déjà en cours' }
                $script:PreparationLock | Should -BeNullOrEmpty
                $script:Running | Should -BeFalse

                # Verrou libre, lancement en échec avant le travail : verrou rendu.
                Mock Enter-PreparationLock { [pscustomobject]@{ Acquired = $true; Abandoned = $false; Mutex = 'verrou de test' } }
                { Invoke-Launch } | Should -Throw '*runspace*'
                Should -Invoke Exit-PreparationLock -Times 1
                $script:PreparationLock | Should -BeNullOrEmpty

                # Confirmation refusée : le verrou n'est même pas demandé.
                Mock Show-LaunchMessage { 'No' }
                Mock Enter-PreparationLock { throw 'verrou demandé sans confirmation' }
                { Invoke-Launch } | Should -Not -Throw
            } finally {
                $script:Context.Mode = $savedMode
            }
        }
    }

    It 'parité fenêtre et CLI (DEC41) : mêmes logiciels cochés et même demande = mêmes actions, même ordre' {
        $catalog = @((Read-SoftwareCatalog -Path (Join-Path (Get-RepoRoot) 'tests\Fixtures\software.cli.json')).Entries)
        InModuleScope FastPrepare.UI -Parameters @{ Catalog = $catalog; Snapshot = (New-TestSnapshot) } {
            param($Catalog, $Snapshot)
            $saved = $script:Context.SoftwareCatalog
            $section = Get-UiSection -Id 'software'
            try {
                $script:Context.SoftwareCatalog = $Catalog
                Update-SoftwareCheckList -Section $section -Context $script:Context -KeepState:$false
                foreach ($check in $section.State.Checks) { $check.IsChecked = @('mozilla-firefox', '7-zip') -contains [string]$check.Tag }
                $uiPlan = New-ExecutionPlan -Selection (Get-CurrentSelection) -Snapshot $Snapshot -Context $script:Context

                $request = (ConvertFrom-CliRequestText -Text '{ "schemaVersion": 1, "installSoftware": ["mozilla-firefox", "7-zip"] }' -Catalog $Catalog).Request
                $cliPlan = New-ExecutionPlan -Selection (ConvertTo-CliSelection -Request $request) -Snapshot $Snapshot -Context $script:Context

                $describe = { param($plan) @($plan.Actions | Where-Object { $_.StepId -eq 'install-software' } | ForEach-Object { '{0}|{1}|{2}' -f $_.StepNumber, $_.Parameters.Software.Id, $_.Label }) -join "`n" }
                (& $describe $cliPlan) | Should -Be (& $describe $uiPlan)
                @($cliPlan.Actions | Where-Object { $_.StepId -eq 'install-software' }).Count | Should -Be 2
                # Seule la demande compte côté CLI : aucune autre action (le relevé de test a déjà exporté l'inventaire).
                @($cliPlan.Actions | Where-Object { $_.StepId -ne 'install-software' }).Count | Should -Be 0
            } finally {
                $script:Context.SoftwareCatalog = $saved
                Update-SoftwareCheckList -Section $section -Context $script:Context -KeepState:$false
            }
        }
    }

    It 'menu latéral en 1280 × 720 : toutes les entrées visibles sans défiler, mémo de config.json compris' {
        $configPath = Join-Path $PSScriptRoot '..\..\config.json'
        $reminders = @((Get-Content -LiteralPath $configPath -Raw -Encoding UTF8 | ConvertFrom-Json).ManualReminders)
        InModuleScope FastPrepare.UI -Parameters @{ Reminders = $reminders } {
            param($Reminders)
            $shell = $script:Shell.Controls
            Set-MemoText -TextBlock $shell.TxtMemo -Reminder $Reminders
            $shell.TxtPoste.Text = 'Poste détecté : fabricant — modèle de test'
            $shell.TxtOs.Text = 'Windows 11 Professionnel 26H2'
            $shell.TxtProfileHint.Text = 'Profil « Entreprise de test » appliqué. Mots de passe à saisir.'
            # Zone cliente d'une fenêtre de 1280 × 720 (barre de titre déduite), largeur du menu : 250.
            $side = $script:TestWindow.Content.Children[0]
            $side.Measure([System.Windows.Size]::new(250, 681))
            $side.Arrange([System.Windows.Rect]::new(0, 0, 250, 681))
            $side.UpdateLayout()
            $scroller = $shell.PnlNav.Parent.Parent
            $scroller | Should -BeOfType [System.Windows.Controls.ScrollViewer]
            $scroller.ExtentHeight | Should -BeLessOrEqual $scroller.ViewportHeight
        }
    }

    It 'mémo des actions manuelles dans le menu latéral, plus dans le Récapitulatif (B3)' {
        InModuleScope FastPrepare.UI {
            $memo = $script:Shell.Controls.TxtMemo
            $memo.Inlines.Count | Should -BeGreaterThan 0
            $parent = $memo
            $inRecap = $false
            while ($parent) {
                if ($parent -eq $script:Shell.Controls.PageRecap) { $inRecap = $true }
                $parent = [System.Windows.LogicalTreeHelper]::GetParent($parent)
            }
            $inRecap | Should -BeFalse
        }
    }
    It 'Comptes : sessions présentes affichées, motif de refus sous le champ concerné (D1, D2)' {
        InModuleScope FastPrepare.UI -Parameters @{ Snapshot = $script:BuildSnapshot } {
            param($Snapshot)
            Complete-MachineView -Snapshot $Snapshot
            (Get-UiSection -Id 'existing-accounts').Controls.PnlExistingAccounts.Children.Count | Should -Be 3
            $section = Get-UiSection -Id 'new-local-account'
            $c = $section.Controls
            $c.TxtNewName.Text = 'nom/invalide'
            Update-NewLocalAccountView
            [string]$c.TxtErrName.Visibility | Should -Be 'Visible'
            [string]$c.TxtErrPassword.Visibility | Should -Be 'Collapsed'
            $c.TxtNewName.Text = 'valide'
            Update-NewLocalAccountView
            [string]$c.TxtErrName.Visibility | Should -Be 'Collapsed'
            [string]$c.TxtErrPassword.Visibility | Should -Be 'Visible'
            $c.TxtNewName.Text = ''
            Update-NewLocalAccountView
        }
    }
    It 'bandeau d''exécution : pendant l''exécution, rappel si une mise à jour continue en arrière-plan, masqué sinon (F1)' {
        InModuleScope FastPrepare.UI {
            $shell = $script:Shell.Controls
            Set-ExecutionLock -Locked $true
            Set-RunProgress -Current 2 -Total 5 -Label 'Windows Update : recherche'
            [string]$shell.BdRunBanner.Visibility | Should -Be 'Visible'
            $shell.TxtRunBanner.Text | Should -Match 'Application des correctifs en cours — action 2 / 5 : Windows Update'
            Set-ExecutionLock -Locked $false
            Complete-RunBanner -Result @([pscustomobject]@{ Outcome = 'Succeeded' }, [pscustomobject]@{ Outcome = 'Launched' })
            [string]$shell.BdRunBanner.Visibility | Should -Be 'Visible'
            $shell.TxtRunBanner.Text | Should -Match 'encore en cours en arrière-plan'
            Complete-RunBanner -Result @([pscustomobject]@{ Outcome = 'Succeeded' })
            [string]$shell.BdRunBanner.Visibility | Should -Be 'Collapsed'
        }
    }
    It 'icônes : chaque tuile et chaque entrée du menu commencent par leur glyphe de Segoe Fluent Icons (G1)' {
        InModuleScope FastPrepare.UI {
            # L'analyse de disque (outil plein écran) n'a pas de titre de tuile : son icône est dans le menu.
            foreach ($section in @(Get-UiSection | Where-Object { $_.XamlFile -and $_.Id -ne 'disk-usage' })) {
                $title = Find-SectionTitle -Root $section.Root
                $title | Should -Not -BeNullOrEmpty -Because "section $($section.Id)"
                $glyph = Get-UiIcon -Id $section.Id
                $glyph | Should -Not -BeNullOrEmpty -Because "section $($section.Id) sans icône"
                @($title.Inlines)[0].Text | Should -Be $glyph
            }
            foreach ($entry in $script:Pages.Values) {
                @($entry.Nav.Content.Inlines)[0].Text | Should -Be (Get-UiIcon -Id ('page:' + $entry.Page.Id))
            }
        }
    }
    It 'Vérifications : une tuile par vérification utile, résumé non lancé, Modifier mène à la page (E1)' {
        InModuleScope FastPrepare.UI {
            $section = Get-UiSection -Id 'preflight'
            $selection = New-Selection
            $selection.Printers.Items = @(New-IpPrinterRequest -Name 'Accueil' -Address '192.0.2.10' -InfPath 'C:\Drivers\x.inf' -DriverName 'Modèle')
            Invoke-UiSectionCallback -Section $section -Name Refresh -Arguments @($selection) | Out-Null
            $section.Controls.PnlChecks.Children.Count | Should -Be 3
            Get-PreflightSummary | Should -Match '3 non lancée'
            $section.State.Results[$section.State.Checks[-1].Key] = [pscustomobject]@{ Status = 'Error'; Lines = @([pscustomobject]@{ Level = 'ERREUR'; Text = 'injoignable' }) }
            Update-PreflightView
            Get-PreflightSummary | Should -Match '1 en échec, 2 non lancée'
            $selection.Printers.Items = @(New-IpPrinterRequest -Name 'Accueil' -Address '192.0.2.11' -InfPath 'C:\Drivers\x.inf' -DriverName 'Modèle')
            Invoke-UiSectionCallback -Section $section -Name Refresh -Arguments @($selection) | Out-Null
            Get-PreflightSummary | Should -Match '^Vérifications : 3 non lancée'
        }
    }
    It 'Suivant et Précédent suivent le parcours' {
        InModuleScope FastPrepare.UI {
            Show-WizardPage -Id 'poste'
            [string]$script:Shell.Controls.BtnPrev.Visibility | Should -Be 'Collapsed'
            $script:Shell.Controls.BtnNext.Content | Should -Be 'Suivant →'
            Show-WizardPage -Id 'systeme'
            $script:Shell.Controls.BtnNext.Content | Should -Be 'Suivant →'
            Show-WizardPage -Id 'verifications'
            $script:Shell.Controls.BtnNext.Content | Should -Be 'Récapitulatif →'
            # « Tout tester » : dans le pied, à côté de Suivant, seulement sur la page Vérifications.
            [string]$script:Shell.Controls.BtnPageAction.Visibility | Should -Be 'Visible'
            @($script:Shell.Controls.BtnPageAction.Content.Inlines)[-1].Text | Should -Be 'Tout tester'
            [string]$script:Shell.Controls.BtnGo.Visibility | Should -Be 'Collapsed'
            Show-WizardPage -Id 'recap'
            [string]$script:Shell.Controls.BtnNext.Visibility | Should -Be 'Collapsed'
            [string]$script:Shell.Controls.BtnPrev.Visibility | Should -Be 'Visible'
            [string]$script:Shell.Controls.BtnGo.Visibility | Should -Be 'Visible'
            [string]$script:Shell.Controls.BtnPageAction.Visibility | Should -Be 'Collapsed'
            Show-WizardPage -Id 'poste'
            [string]$script:Shell.Controls.BtnPageAction.Visibility | Should -Be 'Collapsed'
            [string]$script:Shell.Controls.BtnGo.Visibility | Should -Be 'Collapsed'
        }
    }

    It 'la sélection de départ se construit et ne demande rien de plus que les cases par défaut' {
        InModuleScope FastPrepare.UI {
            $selection = Get-CurrentSelection
            try {
                @($selection.NewLocalAccounts.Items).Count | Should -Be 0
                @($selection.NetworkDrives.Items).Count | Should -Be 0
                @($selection.Printers.Items).Count | Should -Be 0
                $selection.DomainJoin.Domain | Should -BeNullOrEmpty
                $selection.Agents.RmmUrl | Should -BeNullOrEmpty
            } finally {
                Clear-SelectionSecret -Selection $selection
            }
        }
    }

    It 'profil entreprise : appliqué puis relu à l''identique, sans mot de passe' {
        InModuleScope FastPrepare.UI {
            $source = New-CompanyProfile -Name 'Client de test'
            $source.MicrosoftApps.Teams = $true
            $source.WindowsUpdate = $false
            $source.Agents.RmmUrl = 'https://app.ninjarmm.example/agent.msi'
            $source.LocalAccounts = @([pscustomobject]@{ Name = 'accueil'; FullName = 'Accueil'; Description = 'Poste accueil'; Administrator = $false; PasswordNeverExpires = $true; MustChangePassword = $false; CannotChangePassword = $true; Disabled = $false })
            $source.NetworkDrives = @([pscustomobject]@{ Letter = 'P'; Path = '\\srv\Commun'; Label = 'Commun' })
            $source.Printers = @([pscustomobject]@{ Name = 'Accueil'; Address = '192.168.1.50'; InfPath = 'C:\Drivers\pilote.inf'; DriverName = 'Marque PCL6' })
            $source.Domain.Domain = 'entreprise.local'
            $source.Domain.Account = 'adm-jonction'

            Set-UiProfile -CompanyProfile (ConvertTo-CompanyProfile -InputObject $source)
            # Une section qui échoue à l'application du profil l'écrit au journal : rien ne doit y figurer.
            # Le fichier du journal n'existe que si quelque chose y a été écrit.
            $errors = @()
            if (Test-Path -LiteralPath $script:Context.Log.FilePath) {
                $errors = @([System.IO.File]::ReadAllLines($script:Context.Log.FilePath) | Where-Object { $_ -match 'ERREUR' })
            }
            $errors | Should -BeNullOrEmpty
            $read = Get-UiProfile -Name 'Client de test'

            $read.MicrosoftApps.Teams | Should -BeTrue
            $read.WindowsUpdate | Should -BeFalse
            $read.Agents.RmmUrl | Should -Be 'https://app.ninjarmm.example/agent.msi'
            $read.LocalAccounts[0].Name | Should -Be 'accueil'
            $read.LocalAccounts[0].CannotChangePassword | Should -BeTrue
            $read.NetworkDrives[0].Path | Should -Be '\\srv\Commun'
            $read.Printers[0].DriverName | Should -Be 'Marque PCL6'
            $read.Domain.Account | Should -Be 'adm-jonction'
            ($read | ConvertTo-Json -Depth 6) | Should -Not -Match '(?i)"password"\s*:'
        }
    }

    It 'session et domaine d''un profil sans mot de passe : lancement bloqué, page signalée' {
        InModuleScope FastPrepare.UI {
            $problems = @(Get-UiProblem)
            ($problems | ForEach-Object { $_.Message }) -join ' | ' | Should -Match 'mot de passe à saisir'
            ($problems | ForEach-Object { $_.PageId }) | Should -Contain 'comptes'
            Update-WizardNavigation -Problem $problems
            (@($script:Pages['comptes'].Nav.Content.Inlines) | ForEach-Object { $_.Text }) -join '' | Should -Match '⚠'
        }
    }

    It 'page Profils entreprise : création à partir des réglages actuels, profil appliqué, doublon refusé' {
        InModuleScope FastPrepare.UI {
            $section = Get-UiSection -Id 'company-profiles'
            $section.Controls.TxtProfileName.Text = 'Entreprise de test'
            Invoke-CompanyProfileSave -Name $section.Controls.TxtProfileName.Text
            $section.Controls.TxtProfileName.Text | Should -BeNullOrEmpty
            $section.Controls.TxtProfilesMessage.Text | Should -Match 'Entreprise de test.*créé'
            # Listé et coché « appliqué » sur la page, choisi dans le sélecteur du menu latéral.
            $radios = @($section.Controls.PnlProfiles.Children)
            $radios.Count | Should -Be 1
            [string]$radios[0].Content | Should -Match 'appliqué'
            $radios[0].IsChecked | Should -BeTrue
            $section.Controls.BtnProfileUpdate.IsEnabled | Should -BeTrue
            [string]$script:Shell.Controls.CmbProfile.SelectedItem.Content | Should -Be 'Entreprise de test'
            # Même nom : refusé avec un message, rien n'est remplacé sans passer par « mettre à jour ».
            { Invoke-CompanyProfileSave -Name 'entreprise de test' } | Should -Throw '*existe déjà*'
            $section.Controls.TxtProfilesMessage.Text | Should -Match 'existe déjà'
            { Invoke-CompanyProfileSave -Name '   ' } | Should -Throw '*nom*'
        }
    }

    It 'le menu latéral ne fait que choisir : pas de saisie de nom ni de bouton Enregistrer ou Nouveau' {
        InModuleScope FastPrepare.UI {
            $script:Shell.Controls.CmbProfile.IsEditable | Should -BeFalse
            $script:Shell.Controls.ContainsKey('BtnProfileSave') | Should -BeFalse
            $script:Shell.Controls.ContainsKey('BtnProfileNew') | Should -BeFalse
            [string]$script:Shell.Controls.CmbProfile.Items[0].Content | Should -Match 'Aucun profil'
        }
    }

    It '« Aucun profil » dans le sélecteur : les étapes reviennent à leur état de départ' {
        InModuleScope FastPrepare.UI {
            $script:Shell.Controls.CmbProfile.SelectedIndex = 0
            $script:AppliedProfileName | Should -BeNullOrEmpty
            $read = Get-UiProfile
            @($read.LocalAccounts).Count | Should -Be 0
            @($read.NetworkDrives).Count | Should -Be 0
            $read.Domain.Domain | Should -BeNullOrEmpty
            ($read | ConvertTo-Json -Depth 6) | Should -Be ($script:DefaultProfile | ConvertTo-Json -Depth 6)
        }
    }

    It 'relevé du poste : l''affichage ne lève pas d''erreur' {
        InModuleScope FastPrepare.UI -Parameters @{ Snapshot = $script:BuildSnapshot } {
            param($Snapshot)
            { Complete-MachineView -Snapshot $Snapshot } | Should -Not -Throw
        }
    }

    It 'logiciel retiré par la tuile Applications Microsoft : visible, non cochable, ni par « Tout cocher »' {
        InModuleScope FastPrepare.UI -Parameters @{ Snapshot = $script:BuildSnapshot } {
            param($Snapshot)
            $snapshot = $Snapshot.PSObject.Copy()
            $snapshot.Software = @(
                [pscustomobject]@{ Name = 'Microsoft 365 Apps for business - fr-fr'; Version = '16'; Publisher = 'Microsoft Corporation'; Silent = $false; Method = 'Assistant'; Command = 'OfficeClickToRun.exe'; UserScope = $false; ManagedBy = 'Office Click-to-Run' }
                [pscustomobject]@{ Name = 'Logiciel d''exemple'; Version = '1'; Publisher = 'Exemple'; Silent = $true; Method = 'MSI'; Command = 'msiexec.exe /x {11111111-2222-3333-4444-555555555555}'; UserScope = $false; ManagedBy = $null }
            )
            Complete-MachineView -Snapshot $snapshot
            $section = Get-UiSection -Id 'installed-software'
            $checks = $section.State.Checks.ToArray()
            $checks.Count | Should -Be 2
            $checks[0].IsEnabled | Should -BeFalse
            $section.Controls.ChkAllApps.IsChecked = $true
            $section.Controls.ChkAllApps.RaiseEvent([System.Windows.RoutedEventArgs]::new([System.Windows.Controls.Primitives.ButtonBase]::ClickEvent))
            $checks[0].IsChecked | Should -BeFalse
            $checks[1].IsChecked | Should -BeTrue
            $selection = New-Selection
            Invoke-UiSectionCallback -Section $section -Name GetSelection -Arguments @($selection) | Out-Null
            @($selection.Software.Items).Name | Should -Be @('Logiciel d''exemple')
            Complete-MachineView -Snapshot $Snapshot
        }
    }

    AfterAll {
        if ($script:OnWindows) {
            InModuleScope FastPrepare.UI {
                foreach ($section in (Get-UiSection)) {
                    try { Invoke-UiSectionCallback -Section $section -Name Dispose | Out-Null } catch { Write-Verbose $_.Exception.Message }
                }
            }
        }
    }
}
