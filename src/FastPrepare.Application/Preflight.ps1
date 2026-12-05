<#
    Page « Vérifications » (point E1, décembre 2026) : une vérification par ressource dont la
    préparation aura besoin, selon ce qui est coché. Aucune ne modifie le poste (lecture et
    requêtes réseau seulement). Un échec avertit sans bloquer Lancer (décision du 24/11).
    Chaque vérification a une clé : si la saisie change, la clé change et le résultat devient périmé.
#>

function New-PreflightCheck {
    param([string]$Id, [string]$Title, [string]$PageId, [string]$Key, [hashtable]$Parameters)
    return [pscustomobject]@{ PSTypeName = 'FastPrepare.PreflightCheck'; Id = $Id; Title = $Title; PageId = $PageId; Key = $Key; Parameters = $Parameters }
}

function Get-PreflightCheck {
    <# Vérifications utiles pour la sélection : { Id, Title, PageId (page à modifier), Key, Parameters }. #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)]$Selection,
        [Parameter(Mandatory)]$Context
    )
    $config = $Context.Config
    New-PreflightCheck -Id 'internet' -Title 'Connexion internet' -PageId 'poste' -Key 'internet' -Parameters @{ Kind = 'Internet' }
    New-PreflightCheck -Id 'disk' -Title 'Espace disque libre' -PageId 'disque' -Key 'disk' -Parameters @{ Kind = 'Disk' }

    $needsWinget = @($Selection.ExtraSoftware.Ids).Count -gt 0
    if ($Selection.VendorUtility.Key) {
        $utility = $config.Utilities.($Selection.VendorUtility.Key)
        if ($utility -and @($utility.Install | Where-Object { $_.Type -eq 'winget' }).Count -gt 0) { $needsWinget = $true }
        foreach ($item in @($utility.Install | Where-Object { $_.Type -eq 'download' -and $_.Url })) {
            New-PreflightCheck -Id ('utility-' + $item.FileName) -Title ('Lien de l''utilitaire constructeur ({0})' -f $item.FileName) -PageId 'installations' `
                -Key ('utility|' + $item.Url) -Parameters @{ Kind = 'Link'; Url = [string]$item.Url; DisplayUrl = (Format-SafeUrl -Url ([string]$item.Url)); Installer = $false }
        }
    }
    if ($needsWinget) {
        New-PreflightCheck -Id 'winget' -Title 'Source winget' -PageId 'installations' -Key 'winget' -Parameters @{ Kind = 'Winget' }
    }
    if ($Selection.Office.EditionKey) {
        New-PreflightCheck -Id 'odt' -Title 'Outil de déploiement d''Office' -PageId 'installations' -Key ('odt|' + $config.Office.OdtSetupUrl) `
            -Parameters @{ Kind = 'Link'; Url = [string]$config.Office.OdtSetupUrl; DisplayUrl = (Format-SafeUrl -Url ([string]$config.Office.OdtSetupUrl)); Installer = $false }
    }
    foreach ($agent in @(@{ Kind = 'Rmm'; Url = $Selection.Agents.RmmUrl; Title = 'Lien de l''agent RMM' }, @{ Kind = 'Antivirus'; Url = $Selection.Agents.AntivirusUrl; Title = 'Lien de l''antivirus' })) {
        if (-not ([string]$agent.Url).Trim()) { continue }
        $installer = Resolve-LinkInstaller -Kind $agent.Kind -Url $agent.Url
        $display = if ($installer.DisplayUrl) { $installer.DisplayUrl } else { Format-SafeUrl -Url ([string]$agent.Url) }
        New-PreflightCheck -Id ('agent-' + $agent.Kind) -Title $agent.Title -PageId 'installations' -Key ('agent|' + $agent.Kind + '|' + $agent.Url) `
            -Parameters @{ Kind = 'Link'; Url = ([string]$agent.Url).Trim(); DisplayUrl = $display; Installer = $true; Error = $installer.Error }
    }
    if ($Selection.DomainJoin.Domain) {
        $length = if ($Selection.DomainJoin.Password) { $Selection.DomainJoin.Password.Length } else { 0 }
        New-PreflightCheck -Id 'domain' -Title ('Domaine {0} (DNS et compte)' -f $Selection.DomainJoin.Domain) -PageId 'comptes' `
            -Key ('domain|{0}|{1}|{2}' -f $Selection.DomainJoin.Domain, $Selection.DomainJoin.Account, $length) `
            -Parameters @{ Kind = 'Domain'; Domain = [string]$Selection.DomainJoin.Domain; Account = [string]$Selection.DomainJoin.Account }
    }
    foreach ($drive in @($Selection.NetworkDrives.Items)) {
        if (-not $drive) { continue }
        New-PreflightCheck -Id ('drive-' + $drive.Letter) -Title ('Lecteur réseau {0}: {1}' -f $drive.Letter, $drive.Path) -PageId 'systeme' -Key ('drive|' + $drive.Path) `
            -Parameters @{ Kind = 'Share'; Path = [string]$drive.Path }
    }
    foreach ($printer in @($Selection.Printers.Items)) {
        if (-not $printer) { continue }
        New-PreflightCheck -Id ('printer-' + $printer.Name) -Title ('Imprimante {0} ({1})' -f $printer.Name, $printer.Address) -PageId 'systeme' -Key ('printer|' + $printer.Address) `
            -Parameters @{ Kind = 'Printer'; Address = [string]$printer.Address }
    }
}

function Invoke-PreflightCheck {
    <#
        Exécute une vérification, en lecture seule. Renvoie { Status ('Ok' | 'Warning' | 'Error'),
        Lines = @({ Level, Text }) }. -Password : mot de passe du domaine (SecureString), jamais lu en clair.
    #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)]$Check,
        [Parameter(Mandatory)]$Context,
        [AllowNull()][System.Security.SecureString]$Password
    )
    $lines = New-Object System.Collections.Generic.List[object]
    $add = { param($level, $text) $lines.Add([pscustomobject]@{ Level = $level; Text = $text }) }
    $p = $Check.Parameters
    try {
        switch ($p.Kind) {
            'Internet' {
                $connectivity = $Context.Config.Connectivity
                if (Test-InternetOnce -Url $connectivity.TestUrl -Expected $connectivity.Expected -TimeoutSeconds ([int]$connectivity.TimeoutSeconds)) { & $add 'OK' 'Internet joignable' }
                else { & $add 'ERREUR' 'Pas de réponse du site de test : vérifier le câble, le Wi-Fi ou le proxy' }
            }
            'Disk' {
                $free = Get-SystemDriveFreeSpace
                $text = '{0:N1} Go libres sur le lecteur système' -f ($free / 1GB)
                if ($free -lt 15GB) { & $add 'ATTN' ($text + ' (Office et les mises à jour en demandent souvent davantage)') } else { & $add 'OK' $text }
            }
            'Winget' {
                if (-not (Test-Winget)) { & $add 'ATTN' 'winget introuvable : il sera réenregistré avant les installations' }
                else {
                    $source = Test-WingetSource -Source 'winget'
                    if ($source.Ready) { & $add 'OK' 'Source winget accessible' } else { & $add 'ATTN' $source.Error }
                }
            }
            'Link' {
                if ($p.ContainsKey('Error') -and $p.Error) { & $add 'ERREUR' ('Lien refusé : {0}' -f $p.Error) }
                else {
                    $head = Test-RemoteFile -Url $p.Url
                    if ($head.StatusCode -ne 200) { & $add 'ERREUR' ('{0} répond {1} au lieu de 200' -f $p.DisplayUrl, $head.StatusCode) }
                    elseif ([string]$head.ContentType -match '^text/html') { & $add 'ERREUR' ('{0} : le lien mène à une page web, pas à un installateur' -f $p.DisplayUrl) }
                    else {
                        $size = if ($head.ContentLength) { '{0:N1} Mo' -f ($head.ContentLength / 1MB) } else { 'taille non annoncée' }
                        & $add 'OK' ('{0} joignable ({1})' -f $p.DisplayUrl, $size)
                    }
                }
            }
            'Domain' {
                $result = Test-DomainJoinSetting -Domain $p.Domain -Account $p.Account -Password $Password
                foreach ($line in @($result.Lines)) { & $add $line.Level $line.Text }
            }
            'Share' {
                $server = ([string]$p.Path).TrimStart('\').Split('\')[0]
                $addresses = @(Resolve-HostAddress -HostName $server)
                if ($addresses.Count -eq 0) { & $add 'ERREUR' ('{0} : nom introuvable (DNS)' -f $server) }
                elseif (-not (Test-TcpPort -HostName $server -Port 445)) { & $add 'ERREUR' ('{0} ({1}) : partage de fichiers (port 445) injoignable' -f $server, $addresses[0]) }
                elseif (Test-SharePath -Path $p.Path) { & $add 'OK' ('{0} accessible' -f $p.Path) }
                else { & $add 'ATTN' ('{0} : serveur joignable, partage non lisible avec le compte du technicien (droits de l''utilisateur à vérifier)' -f $p.Path) }
            }
            'Printer' {
                $reachable = Test-HostPing -HostName $p.Address
                $port = Test-TcpPort -HostName $p.Address -Port 9100
                if ($port) { & $add 'OK' ('{0} : impression réseau (port 9100) joignable' -f $p.Address) }
                elseif ($reachable) { & $add 'ATTN' ('{0} répond au ping, mais pas le port d''impression 9100' -f $p.Address) }
                else { & $add 'ERREUR' ('{0} : imprimante injoignable (ni ping, ni port 9100)' -f $p.Address) }
            }
            default { & $add 'ERREUR' ('vérification inconnue : {0}' -f $p.Kind) }
        }
    } catch {
        & $add 'ERREUR' ('Vérification impossible : {0}' -f $_.Exception.Message)
    }
    $levels = @($lines | ForEach-Object { $_.Level })
    $status = if ($levels -contains 'ERREUR') { 'Error' } elseif ($levels -contains 'ATTN') { 'Warning' } else { 'Ok' }
    return [pscustomobject]@{ Key = [string]$Check.Key; Status = $status; Lines = $lines.ToArray() }
}

function Start-PreflightCheck {
    <# Lance une vérification dans un runspace (réseau et DNS peuvent mettre plusieurs secondes à répondre). #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)]$Check,
        [Parameter(Mandatory)]$Context,
        [AllowNull()][System.Security.SecureString]$Password
    )
    return Start-BackgroundWork -Name ('verification-' + $Check.Id) -ModulePath $Context.ModulePaths -Argument @($Check, $Context, $Password) -ScriptBlock {
        param($Check, $Context, [System.Security.SecureString]$Password)
        Invoke-PreflightCheck -Check $Check -Context $Context -Password $Password
    }
}
