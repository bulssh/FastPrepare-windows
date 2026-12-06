<#
    Paquet de la clé (tools\Build-Usb.ps1, DEC41 étape 4) : construit dans un dossier dont le chemin
    porte des espaces et des accents, il contient la fenêtre, la ligne de commande et leurs modules,
    sans tests ni documentation. Depuis ce paquet : help répond dans un processus sans bureau, et la
    fenêtre se construit (sans affichage, en simulation). Rien n'est lu ni modifié sur le poste.
#>
BeforeDiscovery {
    $script:OnWindows = ($PSVersionTable.PSVersion.Major -lt 6) -or $IsWindows
}

Describe 'Paquet de la clé (Build-Usb.ps1)' -Skip:(-not $script:OnWindows) {
    BeforeAll {
        $script:Root = (Resolve-Path (Join-Path $PSScriptRoot '..')).Path
        $script:PowerShell = Join-Path $env:SystemRoot 'System32\WindowsPowerShell\v1.0\powershell.exe'

        function Invoke-PowerShellProcess {
            param([string]$Script, [string[]]$Argument = @(), [switch]$Sta)
            $quoted = @($Argument | ForEach-Object { if ($_ -match '\s') { '"{0}"' -f $_ } else { $_ } })
            $info = New-Object System.Diagnostics.ProcessStartInfo
            $info.FileName = $script:PowerShell
            $apartment = if ($Sta) { '-STA ' } else { '' }
            $info.Arguments = ('-NoProfile -NonInteractive {0}-ExecutionPolicy Bypass -File "{1}" {2}' -f $apartment, $Script, ($quoted -join ' '))
            $info.UseShellExecute = $false
            $info.CreateNoWindow = $true
            $info.RedirectStandardOutput = $true
            $info.RedirectStandardError = $true
            $info.StandardOutputEncoding = New-Object System.Text.UTF8Encoding($false)
            $info.StandardErrorEncoding = New-Object System.Text.UTF8Encoding($false)
            $process = [System.Diagnostics.Process]::Start($info)
            $errorTask = $process.StandardError.ReadToEndAsync()
            $out = $process.StandardOutput.ReadToEnd()
            if (-not $process.WaitForExit(240000)) { $process.Kill(); throw 'processus trop long' }
            return [pscustomobject]@{ ExitCode = $process.ExitCode; Out = $out; Err = $errorTask.Result }
        }

        # Construction du paquet dans un processus à part (le script importe les modules).
        $script:Package = Join-Path $TestDrive 'Clé de test\FastPrepare préparation'
        $script:Build = Invoke-PowerShellProcess -Script (Join-Path $script:Root 'tools\Build-Usb.ps1') -Argument @('-Destination', $script:Package, '-SkipChecks')
    }

    It 'se construit sans erreur dans un chemin avec espaces et accents' {
        $script:Build.ExitCode | Should -Be 0 -Because $script:Build.Err
        # Write-Host écrit dans la page de code de la console : accents non comparés.
        $script:Build.Out | Should -Match 'Cl. pr.te : '
    }

    It 'contient la fenêtre, la ligne de commande, la configuration, le catalogue et tous les modules ; ni tests, ni documentation, ni outils' {
        foreach ($item in 'Lancer.cmd', 'Preparation.ps1', 'FastPrepare.Cli.ps1', 'config.json', 'software.json', 'VERSION.txt') {
            Test-Path -LiteralPath (Join-Path $script:Package $item) -PathType Leaf | Should -BeTrue -Because $item
        }
        foreach ($folder in 'logs', 'profils', 'src') {
            Test-Path -LiteralPath (Join-Path $script:Package $folder) -PathType Container | Should -BeTrue -Because $folder
        }
        foreach ($absent in 'tests', 'docs', 'tools', '.github', 'CLAUDE.md', 'README.md') {
            Test-Path -LiteralPath (Join-Path $script:Package $absent) | Should -BeFalse -Because $absent
        }
        # src\ du paquet = src\ du dépôt, fichier pour fichier.
        $repoFiles = @(Get-ChildItem -LiteralPath (Join-Path $script:Root 'src') -Recurse -File | ForEach-Object { $_.FullName.Substring($script:Root.Length) } | Sort-Object)
        $packageFiles = @(Get-ChildItem -LiteralPath (Join-Path $script:Package 'src') -Recurse -File | ForEach-Object { $_.FullName.Substring($script:Package.Length) } | Sort-Object)
        $packageFiles -join '|' | Should -Be ($repoFiles -join '|')
        foreach ($module in 'FastPrepare.Core', 'FastPrepare.Infrastructure', 'FastPrepare.Application', 'FastPrepare.UI') {
            Test-Path -LiteralPath (Join-Path $script:Package "src\$module\$module.psd1") -PathType Leaf | Should -BeTrue -Because $module
        }
    }

    It 'ligne de commande depuis le paquet : help répond (processus sans bureau, JSON seul sur stdout)' {
        $run = Invoke-PowerShellProcess -Script (Join-Path $script:Package 'FastPrepare.Cli.ps1') -Argument @('-Action', 'help', '-Format', 'Json')
        $run.ExitCode | Should -Be 0
        $run.Err.Trim() | Should -BeNullOrEmpty
        @($run.Out.Trim() -split "`n").Count | Should -Be 1
        $document = $run.Out | ConvertFrom-Json
        $document.status | Should -Be 'ok'
        @($document.result.actions | ForEach-Object { $_.name }) -join ',' | Should -Be 'help,inspect,plan,apply,status'
        @($document.result.errorCodes).Count | Should -BeGreaterThan 15
    }

    It 'fenêtre depuis le paquet : modules, configuration et construction complète (sans affichage, simulation)' {
        $probe = Join-Path $TestDrive 'construire fenêtre.ps1'
        $text = @'
param([string]$PackageRoot)
$ErrorActionPreference = 'Stop'
Add-Type -AssemblyName PresentationFramework
foreach ($module in 'FastPrepare.Core', 'FastPrepare.Infrastructure', 'FastPrepare.Application', 'FastPrepare.UI') {
    Import-Module -Name (Join-Path $PackageRoot "src\$module\$module.psd1") -Force
}
$loaded = Read-AppConfig -Path (Join-Path $PackageRoot 'config.json')
$context = New-AppContext -Root $PackageRoot -Config $loaded.Config -RequestedMode 'Simulation'
$window = & (Get-Module -Name FastPrepare.UI) { param($Context) New-MainWindow -Context $Context } $context
'FENETRE {0} ; mode {1} ; journal dans le paquet : {2}' -f $window.GetType().Name, $context.Mode, $context.Log.FilePath.StartsWith($PackageRoot)
'@
        [System.IO.File]::WriteAllText($probe, $text, (New-Object System.Text.UTF8Encoding($true)))
        $run = Invoke-PowerShellProcess -Script $probe -Argument @('-PackageRoot', $script:Package) -Sta
        $run.ExitCode | Should -Be 0 -Because $run.Err
        $run.Out | Should -Match 'FENETRE MainWindow|FENETRE Window'
        $run.Out | Should -Match 'mode Simulation'
        $run.Out | Should -Match 'journal dans le paquet : True'
    }
}
