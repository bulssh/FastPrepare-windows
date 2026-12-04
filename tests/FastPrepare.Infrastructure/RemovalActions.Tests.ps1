<#
    Adaptateurs de suppression : jamais exécutés pour de vrai sur le poste. Les commandes Windows
    sont remplacées par des simulacres ; seule la suppression de dossier est réelle, et toujours
    dans le dossier de test de Pester ($TestDrive).
#>
BeforeAll {
    . (Join-Path $PSScriptRoot '..\TestHelpers.ps1')
    Import-FastPrepareModule Core, Infrastructure
    $m = @{ ModuleName = 'FastPrepare.Infrastructure' }
    $sid = 'S-1-5-21-1111111111-2222222222-3333333333-1002'
}

Describe 'Remove-GuardedFolder (suppressions réelles, dans $TestDrive)' {
    BeforeEach {
        $root = Join-Path $TestDrive ('Users-' + [guid]::NewGuid().ToString('N'))
        $current = Join-Path $root 'technicien'
        $oneDrive = Join-Path $current 'OneDrive'
        New-Item -ItemType Directory -Path (Join-Path $oneDrive 'Documents') -Force | Out-Null
        Set-Content -LiteralPath (Join-Path $oneDrive 'Documents\a.txt') -Value 'x'
        New-Item -ItemType Directory -Path (Join-Path $root 'Default\OneDrive') -Force | Out-Null
    }

    It 'supprime le dossier OneDrive du profil connecté' {
        (Remove-GuardedFolder -Path $oneDrive -ProfilesRoot $root -CurrentProfile $current -AllowInsideProfile).Changed | Should -BeTrue
        $oneDrive | Should -Not -Exist
        $current | Should -Exist
    }
    It 'dossier déjà absent : sans effet' {
        (Remove-GuardedFolder -Path (Join-Path $current 'Absent') -ProfilesRoot $root -CurrentProfile $current -AllowInsideProfile).Changed | Should -BeFalse
    }
    It 'refuse <Why>, sans rien supprimer' -ForEach @(
        @{ Why = 'le profil connecté entier'; Target = { $current } }
        @{ Why = 'le dossier des profils'; Target = { $root } }
        @{ Why = 'un dossier du profil Default'; Target = { Join-Path $root 'Default\OneDrive' } }
        @{ Why = 'une évasion par ..'; Target = { Join-Path $oneDrive '..\..\..' } }
    ) {
        $path = & $Target
        { Remove-GuardedFolder -Path $path -ProfilesRoot $root -CurrentProfile $current -AllowInsideProfile } | Should -Throw '*garde de chemin*'
        $oneDrive | Should -Exist
        (Join-Path $root 'Default\OneDrive') | Should -Exist
    }
}

Describe 'Remove-LocalAccountWithProfile' {
    It 'supprime le profil puis le compte' {
        Mock @m Get-CimInstance { [pscustomobject]@{ Loaded = $false; LocalPath = 'C:\Users\ancien' } }
        Mock @m Remove-CimInstance { } -RemoveParameterType InputObject
        Mock @m Test-Path { $false }
        Mock @m Get-LocalUser { [pscustomobject]@{ Name = 'ancien' } }
        Mock @m Remove-LocalUser { }
        $result = Remove-LocalAccountWithProfile -Sid $sid
        $result.ProfileRemoved | Should -BeTrue
        $result.AccountRemoved | Should -BeTrue
        Should -Invoke @m Remove-LocalUser -Times 1 -ParameterFilter { [string]$SID -eq $sid }
    }
    It 'profil chargé (session ouverte) : refus, rien supprimé' {
        Mock @m Get-CimInstance { [pscustomobject]@{ Loaded = $true; LocalPath = 'C:\Users\ancien' } }
        Mock @m Remove-CimInstance { } -RemoveParameterType InputObject
        Mock @m Remove-LocalUser { }
        { Remove-LocalAccountWithProfile -Sid $sid } | Should -Throw '*chargé*'
        Should -Invoke @m Remove-CimInstance -Times 0
        Should -Invoke @m Remove-LocalUser -Times 0
    }
    It 'compte et profil déjà absents : succès sans action' {
        Mock @m Get-CimInstance { $null }
        Mock @m Get-LocalUser { throw 'introuvable' }
        Mock @m Remove-LocalUser { }
        $result = Remove-LocalAccountWithProfile -Sid $sid
        $result.AccountRemoved | Should -BeFalse
        Should -Invoke @m Remove-LocalUser -Times 0
    }
    It 'refuse un SID qui n''est pas celui d''un compte local (<Sid>)' -ForEach @(@{ Sid = 'S-1-5-18' }, @{ Sid = 'n''importe quoi' }) {
        { Remove-LocalAccountWithProfile -Sid $Sid } | Should -Throw '*SID*'
    }
}

Describe 'Remove-AppxEverywhere' {
    It 'retire le paquet pour tous les utilisateurs et le paquet provisionné' {
        Mock @m Get-AppxPackage { [pscustomobject]@{ PackageFullName = 'Microsoft.OutlookForWindows_1.0_x64__8wekyb3d8bbwe' } }
        Mock @m Remove-AppxPackage { }
        Mock @m Get-AppxProvisionedPackage { @([pscustomobject]@{ DisplayName = 'Microsoft.OutlookForWindows'; PackageName = 'Microsoft.OutlookForWindows_1.0_neutral' }, [pscustomobject]@{ DisplayName = 'Autre'; PackageName = 'Autre_1' }) }
        Mock @m Remove-AppxProvisionedPackage { }
        $result = Remove-AppxEverywhere -Name 'Microsoft.OutlookForWindows'
        @($result.Provisioned) | Should -Be @('Microsoft.OutlookForWindows_1.0_neutral')
        Should -Invoke @m Remove-AppxPackage -Times 1 -ParameterFilter { $AllUsers }
        Should -Invoke @m Remove-AppxProvisionedPackage -Times 1 -ParameterFilter { $PackageName -eq 'Microsoft.OutlookForWindows_1.0_neutral' }
    }
    It 'rien d''installé : succès sans retrait' {
        Mock @m Get-AppxPackage { }
        Mock @m Get-AppxProvisionedPackage { }
        Mock @m Remove-AppxPackage { }
        $result = Remove-AppxEverywhere -Name 'MSTeams'
        @($result.Installed).Count | Should -Be 0
        Should -Invoke @m Remove-AppxPackage -Times 0
    }
    It 'refuse un nom de paquet avec des jokers ou des espaces' {
        { Remove-AppxEverywhere -Name '*' } | Should -Throw
        { Remove-AppxEverywhere -Name 'a b' } | Should -Throw
    }
}

Describe 'ODT' {
    It 'setup.exe présent : pas de téléchargement, signature vérifiée' {
        $folder = Join-Path $TestDrive 'ODT1'
        New-Item -ItemType Directory -Path $folder | Out-Null
        Set-Content -LiteralPath (Join-Path $folder 'setup.exe') -Value 'x'
        Mock @m Save-RemoteFile { }
        Mock @m Assert-TrustedExecutable { }
        Initialize-OdtFolder -Folder $folder -SetupUrl 'https://exemple.test/setup.exe' | Should -Be (Join-Path $folder 'setup.exe')
        Should -Invoke @m Save-RemoteFile -Times 0
        Should -Invoke @m Assert-TrustedExecutable -Times 1 -ParameterFilter { $ExpectedSigner -eq 'Microsoft' }
    }
    It 'setup.exe absent : téléchargé depuis le lien de la configuration' {
        $folder = Join-Path $TestDrive 'ODT2'
        Mock @m Save-RemoteFile { }
        Mock @m Assert-TrustedExecutable { }
        [void](Initialize-OdtFolder -Folder $folder -SetupUrl 'https://exemple.test/setup.exe')
        Should -Invoke @m Save-RemoteFile -Times 1 -ParameterFilter { $Url -eq 'https://exemple.test/setup.exe' }
    }
    It 'Invoke-Odt : XML écrit à côté de setup.exe, puis setup.exe /configure' {
        $folder = Join-Path $TestDrive 'ODT3'
        New-Item -ItemType Directory -Path $folder | Out-Null
        Mock @m Invoke-ExternalProcess { [pscustomobject]@{ ExitCode = 0; RebootRequired = $false } }
        $result = Invoke-Odt -SetupPath (Join-Path $folder 'setup.exe') -Xml '<Configuration />' -Name 'suppression'
        $result.ConfigurationPath | Should -Exist
        Get-Content -LiteralPath $result.ConfigurationPath -Raw | Should -Be '<Configuration />'
        Should -Invoke @m Invoke-ExternalProcess -Times 1 -ParameterFilter { $ArgumentList -eq ('/configure "{0}"' -f $result.ConfigurationPath) }
    }
    It 'Invoke-Odt : applications Office ouvertes citées au journal avant leur fermeture forcée (DEC34)' {
        $folder = Join-Path $TestDrive 'ODT4'
        New-Item -ItemType Directory -Path $folder | Out-Null
        Mock @m Invoke-ExternalProcess { [pscustomobject]@{ ExitCode = 0; RebootRequired = $false } }
        Mock @m Get-Process { @([pscustomobject]@{ ProcessName = 'EXCEL' }, [pscustomobject]@{ ProcessName = 'WINWORD' }, [pscustomobject]@{ ProcessName = 'WINWORD' }) }
        $log = New-RunLog -Folder (Join-Path $TestDrive 'logs') -FallbackFolder (Join-Path $TestDrive 'repli') -HostName 'PC-TEST' -Stamp ([guid]::NewGuid().ToString('N'))
        [void](Invoke-Odt -SetupPath (Join-Path $folder 'setup.exe') -Xml '<Configuration />' -Name 'installation' -Log $log)
        ((Receive-RunLogEntry -Log $log) | Where-Object Level -EQ 'ATTN').Line -join "`n" | Should -Match 'fermées par ODT sans enregistrer : Word, Excel$'
    }
}

Describe 'OneDrive' {
    It 'état du client : client installé ou processus actif = présent ; l''installateur de Windows ne compte pas' {
        Mock @m Test-Path { $LiteralPath -like '*\AppData\Local\Microsoft\OneDrive\OneDrive.exe' -or $LiteralPath -like '*AppData*Microsoft\OneDrive\OneDrive.exe' }
        Mock @m Get-Process { @() }
        $state = Get-OneDriveClientState
        $state.Present | Should -BeTrue
        $state.Reasons[0] | Should -Match 'client installé'
        Mock @m Test-Path { $false }
        Mock @m Get-Process { @([pscustomobject]@{ Id = 42 }) } -ParameterFilter { $Name -eq 'OneDrive' }
        (Get-OneDriveClientState).Reasons | Should -Be '1 processus OneDrive en cours'
        Mock @m Get-Process { @() } -ParameterFilter { $Name -eq 'OneDrive' }
        (Get-OneDriveClientState).Present | Should -BeFalse
    }

    It 'installation pour tous : son désinstalleur /allusers d''abord ; une fois le client parti, plus rien n''est lancé (journal réel du 02/12)' {
        Mock @m Get-OneDriveSetupPath { @(
                [pscustomobject]@{ Path = 'C:\Program Files\Microsoft OneDrive\25.0\OneDriveSetup.exe'; Kind = 'Machine'; Arguments = '/uninstall /allusers' }
                [pscustomobject]@{ Path = 'C:\Windows\System32\OneDriveSetup.exe'; Kind = 'System'; Arguments = '/uninstall' }) }
        Mock @m Test-Path { $true } -ParameterFilter { $LiteralPath -like '*OneDriveSetup.exe' }
        Mock @m Stop-ProcessByName { 0 }
        $script:clientChecks = 0
        Mock @m Get-OneDriveClientState { $script:clientChecks++; [pscustomobject]@{ Present = ($script:clientChecks -eq 1); Reasons = @('client installé') } }
        Mock @m Invoke-ExternalProcess { [pscustomobject]@{ ExitCode = 0; RebootRequired = $false } }
        $result = Uninstall-OneDrive
        $result.Changed | Should -BeTrue
        $result.Uninstaller | Should -BeLike '*Program Files*'
        Should -Invoke @m Invoke-ExternalProcess -Times 1 -ParameterFilter { $FilePath -like '*Program Files*' -and $ArgumentList -eq '/uninstall /allusers' }
        Should -Invoke @m Invoke-ExternalProcess -Times 0 -ParameterFilter { $FilePath -like '*System32*' }
    }
    It 'un désinstalleur en échec n''arrête pas les suivants' {
        Mock @m Get-OneDriveSetupPath { @(
                [pscustomobject]@{ Path = 'C:\Program Files\Microsoft OneDrive\25.0\OneDriveSetup.exe'; Kind = 'Machine'; Arguments = '/uninstall /allusers' }
                [pscustomobject]@{ Path = 'C:\Windows\System32\OneDriveSetup.exe'; Kind = 'System'; Arguments = '/uninstall' }) }
        Mock @m Test-Path { $true } -ParameterFilter { $LiteralPath -like '*OneDriveSetup.exe' }
        Mock @m Stop-ProcessByName { 0 }
        $script:clientChecks = 0
        Mock @m Get-OneDriveClientState { $script:clientChecks++; [pscustomobject]@{ Present = ($script:clientChecks -lt 3); Reasons = @('client installé') } }
        Mock @m Invoke-ExternalProcess { throw '« OneDriveSetup.exe » : code de sortie -2147219813' } -ParameterFilter { $FilePath -like '*Program Files*' }
        Mock @m Invoke-ExternalProcess { [pscustomobject]@{ ExitCode = 0; RebootRequired = $false } } -ParameterFilter { $FilePath -like '*System32*' }
        (Uninstall-OneDrive).Uninstaller | Should -BeLike '*System32*'
    }
    It 'désinstalleur supprimé par le précédent : jamais lancé (journal réel du 23/11)' {
        Mock @m Get-OneDriveSetupPath { @(
                [pscustomobject]@{ Path = 'C:\Users\t\AppData\Local\Microsoft\OneDrive\25.0\OneDriveSetup.exe'; Kind = 'User'; Arguments = '/uninstall' }
                [pscustomobject]@{ Path = 'C:\Windows\System32\OneDriveSetup.exe'; Kind = 'System'; Arguments = '/uninstall' }) }
        Mock @m Test-Path { $false } -ParameterFilter { $LiteralPath -like '*AppData*OneDriveSetup.exe' }
        Mock @m Test-Path { $true } -ParameterFilter { $LiteralPath -like '*System32*' }
        Mock @m Stop-ProcessByName { 0 }
        $script:clientChecks = 0
        Mock @m Get-OneDriveClientState { $script:clientChecks++; [pscustomobject]@{ Present = ($script:clientChecks -eq 1); Reasons = @('client installé') } }
        Mock @m Invoke-ExternalProcess { [pscustomobject]@{ ExitCode = 0; RebootRequired = $false } }
        [void](Uninstall-OneDrive)
        Should -Invoke @m Invoke-ExternalProcess -Times 0 -ParameterFilter { $FilePath -like '*AppData*' }
        Should -Invoke @m Invoke-ExternalProcess -Times 1 -ParameterFilter { $FilePath -like '*System32*' }
    }
    It 'client absent : déjà désinstallé, rien n''est lancé' {
        Mock @m Get-OneDriveClientState { [pscustomobject]@{ Present = $false; Reasons = @() } }
        Mock @m Invoke-ExternalProcess { }
        (Uninstall-OneDrive).Changed | Should -BeFalse
        Should -Invoke @m Invoke-ExternalProcess -Times 0
    }
    It 'client toujours là après tous les essais : erreur qui cite les échecs' {
        Mock @m Get-OneDriveSetupPath { @([pscustomobject]@{ Path = 'C:\Windows\System32\OneDriveSetup.exe'; Kind = 'System'; Arguments = '/uninstall' }) }
        Mock @m Test-Path { $true } -ParameterFilter { $LiteralPath -like '*OneDriveSetup.exe' }
        Mock @m Stop-ProcessByName { 0 }
        Mock @m Get-OneDriveClientState { [pscustomobject]@{ Present = $true; Reasons = @('client installé : C:\Program Files\Microsoft OneDrive\OneDrive.exe') } }
        Mock @m Invoke-ExternalProcess { throw 'code de sortie 1' }
        { Uninstall-OneDrive } | Should -Throw '*OneDrive toujours installé*code de sortie 1*'
    }
    It 'profil par défaut : la ruche est déchargée même si la suppression échoue' {
        $default = Join-Path $TestDrive 'Default'
        New-Item -ItemType Directory -Path $default | Out-Null
        Set-Content -LiteralPath (Join-Path $default 'NTUSER.DAT') -Value 'x'
        Mock @m Invoke-ExternalProcess { [pscustomobject]@{ ExitCode = 0; RebootRequired = $false } }
        # Simulacre par défaut exigé par les versions récentes de Pester : les autres chemins testés existent.
        Mock @m Test-Path { $true }
        Mock @m Test-Path { $true } -ParameterFilter { $LiteralPath -like 'Registry::*' }
        Mock @m Get-ItemProperty { [pscustomobject]@{ OneDriveSetup = 'x' } }
        Mock @m Remove-ItemProperty { throw 'accès refusé' }
        { Remove-DefaultProfileOneDriveRun -DefaultProfilePath $default } | Should -Throw '*accès refusé*'
        Should -Invoke @m Invoke-ExternalProcess -Times 1 -ParameterFilter { $ArgumentList -like 'load HKU\FastPrepareDefault*' }
        Should -Invoke @m Invoke-ExternalProcess -Times 1 -ParameterFilter { $ArgumentList -eq 'unload HKU\FastPrepareDefault' }
    }
}

Describe 'Désinstallation de logiciels' {
    BeforeEach {
        Mock @m Invoke-ExternalProcess { [pscustomobject]@{ ExitCode = 0; RebootRequired = $false } }
        # Jamais le disque du poste qui exécute les tests : les programmes de désinstallation « existent ».
        Mock @m Test-Path { $true } -ParameterFilter { $LiteralPath -like 'C:\*' }
    }

    It 'MSI : msiexec de System32, produit déjà absent (1605) accepté' {
        [void](Invoke-UninstallCommand -Command 'msiexec.exe /x {11111111-2222-3333-4444-555555555555} /qn /norestart')
        Should -Invoke @m Invoke-ExternalProcess -Times 1 -ParameterFilter { $FilePath -like '*\System32\msiexec.exe' -and $ArgumentList -eq '/x {11111111-2222-3333-4444-555555555555} /qn /norestart' -and $SuccessExitCode -contains 1605 }
    }
    It 'exécutable entre guillemets : chemin et arguments séparés' {
        [void](Invoke-UninstallCommand -Command '"C:\Program Files\App\unins000.exe" /VERYSILENT')
        Should -Invoke @m Invoke-ExternalProcess -Times 1 -ParameterFilter { $FilePath -eq 'C:\Program Files\App\unins000.exe' -and $ArgumentList -eq '/VERYSILENT' -and -not $Interactive }
    }
    It 'assistant : fenêtre affichée' {
        [void](Invoke-UninstallCommand -Command 'C:\F\setup.exe /remove' -Interactive)
        Should -Invoke @m Invoke-ExternalProcess -Times 1 -ParameterFilter { $Interactive }
    }
    It 'programme de désinstallation absent : rien n''est lancé, chemin rendu (entrée orpheline ou déjà retirée)' {
        Mock @m Test-Path { $false } -ParameterFilter { $LiteralPath -like 'C:\*' }
        $result = Invoke-UninstallCommand -Command '"C:\Program Files (x86)\agent-exemple\uninstall.exe" /S'
        $result.MissingPath | Should -Be 'C:\Program Files (x86)\agent-exemple\uninstall.exe'
        Should -Invoke @m Invoke-ExternalProcess -Times 0
    }
    It 'msiexec 1605 : code rendu à l''appelant' {
        Mock @m Invoke-ExternalProcess { [pscustomobject]@{ ExitCode = 1605; RebootRequired = $false } }
        (Invoke-UninstallCommand -Command 'msiexec.exe /x {11111111-2222-3333-4444-555555555555} /qn').ExitCode | Should -Be 1605
    }
    It 'commande non analysable : rien n''est lancé, à faire à la main (audit SEC-001)' {
        Mock @m Split-CommandLine { throw 'guillemets non fermés' }
        { Invoke-UninstallCommand -Command '"C:\F\setup.exe /remove' } | Should -Throw '*non analysable, non lancée*Paramètres › Applications*'
        Should -Invoke @m Invoke-ExternalProcess -Times 0
    }
    It 'Uninstall-MsiProduct refuse un code produit mal formé' {
        { Uninstall-MsiProduct -ProductCode 'abc' } | Should -Throw
    }
    It 'Wait-UninstallEntryRemoval : vrai dès que l''entrée a disparu, faux après le délai' {
        Mock @m Get-UninstallEntry { }
        Wait-UninstallEntryRemoval -DisplayName 'App' -TimeoutSeconds 1 -PollSeconds 1 | Should -BeTrue
        Mock @m Get-UninstallEntry { [pscustomobject]@{ DisplayName = 'App'; DisplayVersion = '1.0' } }
        Wait-UninstallEntryRemoval -DisplayName 'App' -DisplayVersion '1.0' -TimeoutSeconds 1 -PollSeconds 1 | Should -BeFalse
        Wait-UninstallEntryRemoval -DisplayName 'App' -DisplayVersion '2.0' -TimeoutSeconds 1 -PollSeconds 1 | Should -BeTrue
    }
}

Describe 'Get-OfficeClickToRunProduct' {
    It 'liste les produits de la configuration Click-to-Run' {
        Mock -ModuleName FastPrepare.Infrastructure Get-ItemProperty { [pscustomobject]@{ ProductReleaseIds = 'O365BusinessRetail, ProjectProRetail' } }
        Get-OfficeClickToRunProduct | Should -Be @('O365BusinessRetail', 'ProjectProRetail')
    }
    It 'Office Click-to-Run absent : liste vide' {
        Mock -ModuleName FastPrepare.Infrastructure Get-ItemProperty { $null }
        @(Get-OfficeClickToRunProduct).Count | Should -Be 0
    }
}

Describe 'Get-OfficeMsiProduct (registre simulé)' {
    It 'composants de Click-to-Run ignorés, vrai produit MSI cité' {
        Mock -ModuleName FastPrepare.Infrastructure Get-ChildItem {
            if ($Path -like '*WOW6432Node*') { return @() }
            @(
                [pscustomobject]@{ PSChildName = '{90160000-008C-0000-1000-0000000FF1CE}'; PSPath = 'r1' }
                [pscustomobject]@{ PSChildName = '{90160000-0011-0000-0000-0000000FF1CE}'; PSPath = 'r2' }
                [pscustomobject]@{ PSChildName = '{11111111-2222-3333-4444-555555555555}'; PSPath = 'r3' }
            )
        }
        Mock -ModuleName FastPrepare.Infrastructure Get-ItemProperty {
            switch ($LiteralPath) {
                'r1' { [pscustomobject]@{ DisplayName = 'Office 16 Click-to-Run Extensibility Component'; DisplayVersion = '16.0.19029.20000' } }
                'r2' { [pscustomobject]@{ DisplayName = 'Microsoft Office Professionnel Plus 2016'; DisplayVersion = '16.0.4266.1001' } }
            }
        }
        $products = @(Get-OfficeMsiProduct)
        $products.Count | Should -Be 1
        $products[0].ProductCode | Should -Be '{90160000-0011-0000-0000-0000000FF1CE}'
        (Get-InstalledOfficeKind).MsiProducts[0].DisplayName | Should -Be 'Microsoft Office Professionnel Plus 2016'
    }
}

Describe 'Get-UninstallEntry : mêmes entrées que « Programmes et fonctionnalités » (C1)' {
    It 'filtres de Windows, quatre clés lues, doublons gardés seulement s''ils changent de portée' {
        Mock @m Get-ItemProperty {
            $machine = 'Microsoft.PowerShell.Core\Registry::HKEY_LOCAL_MACHINE\SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall\x'
            $user = 'Microsoft.PowerShell.Core\Registry::HKEY_CURRENT_USER\SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall\x'
            @(
                [pscustomobject]@{ PSPath = $machine; DisplayName = 'Visible'; DisplayVersion = '1'; UninstallString = 'C:\a\u.exe' }
                [pscustomobject]@{ PSPath = $machine; DisplayName = 'Composant système'; UninstallString = 'C:\b\u.exe'; SystemComponent = 1 }
                [pscustomobject]@{ PSPath = $machine; DisplayName = 'Mise à jour'; UninstallString = 'C:\c\u.exe'; ReleaseType = 'Security Update' }
                [pscustomobject]@{ PSPath = $machine; DisplayName = 'Sous-composant'; UninstallString = 'C:\d\u.exe'; ParentKeyName = 'Parent' }
                [pscustomobject]@{ PSPath = $machine; DisplayName = 'Sans commande'; DisplayVersion = '1' }
                [pscustomobject]@{ PSPath = $machine; DisplayName = 'Produit MSI'; DisplayVersion = '2'; WindowsInstaller = 1 }
                [pscustomobject]@{ PSPath = $machine; DisplayName = 'Visible'; DisplayVersion = '1'; UninstallString = 'C:\a\u.exe' }
                [pscustomobject]@{ PSPath = $user; DisplayName = 'Visible'; DisplayVersion = '1'; UninstallString = 'C:\Users\t\a\u.exe' }
                [pscustomobject]@{ PSPath = $machine; DisplayName = ''; UninstallString = 'C:\e\u.exe' }
            )
        }
        $names = @(Get-UninstallEntry | ForEach-Object { $_.DisplayName })
        $names | Should -Be @('Visible', 'Produit MSI', 'Visible')
        Should -Invoke @m Get-ItemProperty -Times 1 -ParameterFilter { @($Path) -contains 'HKCU:\SOFTWARE\WOW6432Node\Microsoft\Windows\CurrentVersion\Uninstall\*' }
    }
    It 'nom localisé (DisplayName_Localized) résolu comme le fait Windows' {
        Mock @m Get-ItemProperty { @([pscustomobject]@{ PSPath = 'Microsoft.PowerShell.Core\Registry::HKEY_LOCAL_MACHINE\x'; DisplayName_Localized = '@C:\Windows\System32\mstsc.exe,-4000'; UninstallString = '"C:\Windows\System32\mstsc.exe" /uninstall' }) }
        Mock @m Resolve-IndirectString { 'Connexion Bureau à distance' }
        @(Get-UninstallEntry).DisplayName | Should -Be 'Connexion Bureau à distance'
    }
    It 'Resolve-IndirectString : valeur directe rendue telle quelle' {
        Resolve-IndirectString -Value 'Nom direct' | Should -Be 'Nom direct'
    }
}

Describe 'Get-LocalAccount : groupe et état (D1, comptes simulés)' {
    It 'groupe reconnu par le SID du groupe intégré, activée ou non, profil' {
        Mock @m Get-CimInstance { @([pscustomobject]@{ SID = 'S-1-5-21-1-2-3-1001'; LocalPath = 'C:\Users\technicien' }) } -ParameterFilter { $ClassName -eq 'Win32_UserProfile' }
        Mock @m Get-LocalUser { @(
                [pscustomobject]@{ Name = 'technicien'; SID = [pscustomobject]@{ Value = 'S-1-5-21-1-2-3-1001' }; Enabled = $true }
                [pscustomobject]@{ Name = 'Invité'; SID = [pscustomobject]@{ Value = 'S-1-5-21-1-2-3-501' }; Enabled = $false }
                [pscustomobject]@{ Name = 'accueil'; SID = [pscustomobject]@{ Value = 'S-1-5-21-1-2-3-1003' }; Enabled = $true }) }
        Mock @m Get-LocalGroupMemberSid { @('S-1-5-21-1-2-3-1001') } -ParameterFilter { $GroupSid -eq 'S-1-5-32-544' }
        Mock @m Get-LocalGroupMemberSid { @('S-1-5-21-1-2-3-1003') } -ParameterFilter { $GroupSid -eq 'S-1-5-32-545' }
        $accounts = @(Get-LocalAccount)
        ($accounts | Where-Object Name -EQ 'technicien').Group | Should -Be 'Administrateurs'
        ($accounts | Where-Object Name -EQ 'technicien').ProfilePath | Should -Be 'C:\Users\technicien'
        ($accounts | Where-Object Name -EQ 'accueil').Group | Should -Be 'Utilisateurs'
        ($accounts | Where-Object Name -EQ 'Invité').Enabled | Should -BeFalse
        ($accounts | Where-Object Name -EQ 'Invité').Group | Should -Be ''
    }
}
