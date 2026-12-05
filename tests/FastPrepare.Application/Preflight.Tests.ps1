<#
    Page « Vérifications » (E1) : vérifications choisies selon la sélection, exécutées avec des
    sondes simulées (aucun accès réseau, rien n'est modifié).
#>
BeforeAll {
    . (Join-Path $PSScriptRoot '..\TestHelpers.ps1')
    Import-FastPrepareModule Core, Infrastructure, Application
    $m = @{ ModuleName = 'FastPrepare.Application' }
}

Describe 'Get-PreflightCheck' {
    It 'sélection vide : connexion et espace disque seulement' {
        $context = New-TestContext -Folder $TestDrive
        @(Get-PreflightCheck -Selection (New-Selection) -Context $context | ForEach-Object Id) | Should -Be @('internet', 'disk')
    }
    It 'une vérification par ressource cochée, lien affiché sans jeton' {
        $context = New-TestContext -Folder $TestDrive
        $selection = New-Selection
        $selection.ExtraSoftware.Ids = @('7zip')
        $selection.Office.EditionKey = 'O365'
        $selection.Agents.RmmUrl = 'https://app.ninjarmm.example/agent/installer/SECRETAUDIT0123456789abcdef/client.msi'
        $selection.DomainJoin.Domain = 'exemple.local'; $selection.DomainJoin.Account = 'adm'
        $selection.NetworkDrives.Items = @(New-NetworkDriveRequest -Letter 'P' -Path '\\srv-exemple\Commun' -Label 'Commun')
        $selection.Printers.Items = @(New-IpPrinterRequest -Name 'Accueil' -Address '192.0.2.10' -InfPath 'C:\Drivers\x.inf' -DriverName 'Modèle')
        $checks = @(Get-PreflightCheck -Selection $selection -Context $context)
        @($checks | ForEach-Object Id) | Should -Be @('internet', 'disk', 'winget', 'odt', 'agent-Rmm', 'domain', 'drive-P', 'printer-Accueil')
        ($checks | Where-Object Id -EQ 'agent-Rmm').Parameters.DisplayUrl | Should -Not -Match 'SECRETAUDIT'
        ($checks | Where-Object Id -EQ 'drive-P').PageId | Should -Be 'systeme'
    }
    It 'saisie modifiée : clé différente (résultat périmé)' {
        $context = New-TestContext -Folder $TestDrive
        $a = New-Selection; $a.Printers.Items = @(New-IpPrinterRequest -Name 'P' -Address '192.0.2.10' -InfPath 'C:\x.inf' -DriverName 'M')
        $b = New-Selection; $b.Printers.Items = @(New-IpPrinterRequest -Name 'P' -Address '192.0.2.11' -InfPath 'C:\x.inf' -DriverName 'M')
        (@(Get-PreflightCheck -Selection $a -Context $context)[-1]).Key | Should -Not -Be (@(Get-PreflightCheck -Selection $b -Context $context)[-1]).Key
    }
}

Describe 'Invoke-PreflightCheck (sondes simulées)' {
    BeforeEach { $context = New-TestContext -Folder $TestDrive }
    It 'imprimante : port 9100 = OK ; ping seul = à surveiller ; rien = échec' {
        $check = [pscustomobject]@{ Key = 'printer|x'; Parameters = @{ Kind = 'Printer'; Address = '192.0.2.10' } }
        Mock @m Test-HostPing { $true }
        Mock @m Test-TcpPort { $true }
        (Invoke-PreflightCheck -Check $check -Context $context).Status | Should -Be 'Ok'
        Mock @m Test-TcpPort { $false }
        (Invoke-PreflightCheck -Check $check -Context $context).Status | Should -Be 'Warning'
        Mock @m Test-HostPing { $false }
        $result = Invoke-PreflightCheck -Check $check -Context $context
        $result.Status | Should -Be 'Error'
        $result.Key | Should -Be 'printer|x'
    }
    It 'lecteur réseau : DNS, port 445, puis partage' {
        $check = [pscustomobject]@{ Key = 'drive'; Parameters = @{ Kind = 'Share'; Path = '\\srv-exemple\Commun' } }
        Mock @m Resolve-HostAddress { @() }
        (Invoke-PreflightCheck -Check $check -Context $context).Lines[0].Text | Should -Match 'nom introuvable'
        Mock @m Resolve-HostAddress { @('192.0.2.5') }
        Mock @m Test-TcpPort { $true }
        Mock @m Test-SharePath { $true }
        (Invoke-PreflightCheck -Check $check -Context $context).Status | Should -Be 'Ok'
    }
    It 'lien : page web = échec, fichier = OK' {
        $check = [pscustomobject]@{ Key = 'agent'; Parameters = @{ Kind = 'Link'; Url = 'https://exemple.test/a.msi'; DisplayUrl = 'https://exemple.test/…'; Installer = $true; Error = $null } }
        Mock @m Test-RemoteFile { [pscustomobject]@{ StatusCode = 200; ContentType = 'text/html; charset=utf-8'; ContentLength = 1000; FinalUrl = 'https://exemple.test/a.msi' } }
        (Invoke-PreflightCheck -Check $check -Context $context).Lines[0].Text | Should -Match 'page web, pas à un installateur'
        Mock @m Test-RemoteFile { [pscustomobject]@{ StatusCode = 200; ContentType = 'application/octet-stream'; ContentLength = 5MB; FinalUrl = 'https://exemple.test/a.msi' } }
        (Invoke-PreflightCheck -Check $check -Context $context).Status | Should -Be 'Ok'
    }
    It 'erreur d''une sonde : échec lisible, jamais d''exception' {
        $check = [pscustomobject]@{ Key = 'disk'; Parameters = @{ Kind = 'Disk' } }
        Mock @m Get-SystemDriveFreeSpace { throw 'lecteur illisible' }
        $result = Invoke-PreflightCheck -Check $check -Context $context
        $result.Status | Should -Be 'Error'
        $result.Lines[0].Text | Should -Match 'lecteur illisible'
    }
}

Describe 'Vérifications en lecture seule (architecture)' {
    It 'Invoke-PreflightCheck n''appelle aucune commande qui modifie le poste' {
        $path = Join-Path (Get-RepoRoot) 'src\FastPrepare.Application\Preflight.ps1'
        $ast = [System.Management.Automation.Language.Parser]::ParseFile($path, [ref]$null, [ref]$null)
        $function = $ast.Find({ param($node) $node -is [System.Management.Automation.Language.FunctionDefinitionAst] -and $node.Name -eq 'Invoke-PreflightCheck' }, $true)
        $commands = @($function.FindAll({ param($node) $node -is [System.Management.Automation.Language.CommandAst] }, $true) | ForEach-Object { $_.GetCommandName() } | Where-Object { $_ })
        $commands.Count | Should -BeGreaterThan 5
        @($commands | Where-Object { $_ -match '^(Set|Remove|Add|Install|Uninstall|Disable|Enable|Register|Unregister|Start|Stop|Clear|Invoke-External|Invoke-Odt|Invoke-Winget|Save|Expand|Move|Copy|Rename|Join)-' }) | Should -BeNullOrEmpty
    }
}
