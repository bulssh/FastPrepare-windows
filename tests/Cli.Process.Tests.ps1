<#
    CLI (DEC41) lancée dans un vrai processus powershell.exe, sans bureau ni invite : stdout et
    stderr capturés séparément, code de sortie lu. Seules les actions qui ne lisent pas le poste
    sont lancées ici (help, erreurs de ligne de commande) : inspect se vérifie dans la VM.
#>
BeforeDiscovery {
    $script:OnWindows = ($PSVersionTable.PSVersion.Major -lt 6) -or $IsWindows
}

Describe 'FastPrepare.Cli.ps1 dans un processus non interactif' -Skip:(-not $script:OnWindows) {
    BeforeAll {
        $script:Root = (Resolve-Path (Join-Path $PSScriptRoot '..')).Path
        $script:PowerShell = Join-Path $env:SystemRoot 'System32\WindowsPowerShell\v1.0\powershell.exe'

        function Invoke-CliProcess {
            param([string]$Script, [string[]]$Argument)
            $quoted = @($Argument | ForEach-Object { if ($_ -match '\s') { '"{0}"' -f $_ } else { $_ } })
            $info = New-Object System.Diagnostics.ProcessStartInfo
            $info.FileName = $script:PowerShell
            $info.Arguments = ('-NoProfile -NonInteractive -ExecutionPolicy Bypass -File "{0}" {1}' -f $Script, ($quoted -join ' '))
            $info.UseShellExecute = $false
            $info.CreateNoWindow = $true
            $info.RedirectStandardOutput = $true
            $info.RedirectStandardError = $true
            $info.StandardOutputEncoding = New-Object System.Text.UTF8Encoding($false)
            $info.StandardErrorEncoding = New-Object System.Text.UTF8Encoding($false)
            $process = [System.Diagnostics.Process]::Start($info)
            $errorTask = $process.StandardError.ReadToEndAsync()
            $out = $process.StandardOutput.ReadToEnd()
            if (-not $process.WaitForExit(120000)) { $process.Kill(); throw 'CLI trop longue' }
            return [pscustomobject]@{ ExitCode = $process.ExitCode; Out = $out; Err = $errorTask.Result }
        }
        $script:Cli = Join-Path $script:Root 'FastPrepare.Cli.ps1'
    }

    It 'help -Format Json : code 0, un seul document JSON sur stdout, stderr vide' {
        $run = Invoke-CliProcess -Script $script:Cli -Argument @('-Action', 'help', '-Format', 'Json')
        $run.ExitCode | Should -Be 0
        $run.Err.Trim() | Should -BeNullOrEmpty
        @($run.Out.Trim() -split "`n").Count | Should -Be 1
        $document = $run.Out | ConvertFrom-Json
        $document.schemaVersion | Should -Be 1
        $document.status | Should -Be 'ok'
        @($document.result.actions | ForEach-Object { $_.name }) -join ',' | Should -Be 'help,inspect,plan,apply,status'
        @($document.result.actions | Where-Object { $_.available } | ForEach-Object { $_.name }) -join ',' | Should -Be 'help,inspect,plan'
        $document.result.request.example.installSoftware[0] | Should -Be '7-zip'
    }

    It 'help -Format Text : accents intacts (UTF-8)' {
        $run = Invoke-CliProcess -Script $script:Cli -Argument @('-Action', 'help', '-Format', 'Text')
        $run.ExitCode | Should -Be 0
        $run.Out | Should -Match 'Défaillance interne'
        $run.Out | Should -Match 'paramètres'
    }

    It 'action inconnue : code 2, JSON d''erreur sur stdout, diagnostic sur stderr' {
        $run = Invoke-CliProcess -Script $script:Cli -Argument @('-Action', 'réinstaller')
        $run.ExitCode | Should -Be 2
        $document = $run.Out | ConvertFrom-Json
        $document.status | Should -Be 'error'
        $document.error.code | Should -Be 'invalidArguments'
        $document.error.message | Should -Match "'réinstaller'"
        $run.Err | Should -Match 'réinstaller'
    }

    It 'argument non reconnu et action non disponible : code 2, JSON d''erreur' {
        $unknown = Invoke-CliProcess -Script $script:Cli -Argument @('-Action', 'help', '-Commande', 'format C:')
        $unknown.ExitCode | Should -Be 2
        ($unknown.Out | ConvertFrom-Json).error.message | Should -Match '-Commande'
        $later = Invoke-CliProcess -Script $script:Cli -Argument @('-Action', 'status', '-RunId', 'abc')
        $later.ExitCode | Should -Be 2
        ($later.Out | ConvertFrom-Json).error.code | Should -Be 'notAvailable'
    }

    It 'depuis un chemin avec espaces et accents (copie de clé) : help répond' {
        $key = Join-Path $TestDrive 'Clé USB\Outils FastPrepare'
        New-Item -ItemType Directory -Path $key -Force | Out-Null
        Copy-Item -LiteralPath $script:Cli -Destination $key
        Copy-Item -LiteralPath (Join-Path $script:Root 'src') -Destination $key -Recurse
        $run = Invoke-CliProcess -Script (Join-Path $key 'FastPrepare.Cli.ps1') -Argument @('-Action', 'help')
        $run.ExitCode | Should -Be 0
        ($run.Out | ConvertFrom-Json).status | Should -Be 'ok'
    }

    It 'plan : JSON invalide ou fichier absent = code 2, JSON d''erreur accentué, aucun relevé (copie de l''outil)' {
        $copy = Join-Path $TestDrive 'copie plan'
        New-Item -ItemType Directory -Path $copy -Force | Out-Null
        foreach ($item in 'FastPrepare.Cli.ps1', 'config.json', 'software.json', 'src') { Copy-Item -LiteralPath (Join-Path $script:Root $item) -Destination $copy -Recurse }
        $request = Join-Path $copy 'demande invalide.json'
        [System.IO.File]::WriteAllText($request, '{ "schemaVersion": 1, "installSoftware": [ ')
        $run = Invoke-CliProcess -Script (Join-Path $copy 'FastPrepare.Cli.ps1') -Argument @('-Action', 'plan', '-RequestFile', $request)
        $run.ExitCode | Should -Be 2
        @($run.Out.Trim() -split "`n").Count | Should -Be 1
        $document = $run.Out | ConvertFrom-Json
        $document.error.code | Should -Be 'invalidRequest'
        $document.error.message | Should -Match 'Demande refusée : Demande illisible'
        $run.Err | Should -Match 'Journal :'
        $journal = @(Get-ChildItem -LiteralPath (Join-Path $copy 'logs') -Filter 'Journal_*.log')
        $journal.Count | Should -Be 1
        Get-Content -LiteralPath $journal[0].FullName -Raw -Encoding UTF8 | Should -Not -Match 'logiciels détectés'

        $missing = Invoke-CliProcess -Script (Join-Path $copy 'FastPrepare.Cli.ps1') -Argument @('-Action', 'plan', '-RequestFile', (Join-Path $copy 'absente.json'), '-Format', 'Text')
        $missing.ExitCode | Should -Be 2
        $missing.Out | Should -Match 'ERREUR \(invalidRequest\) : Demande : fichier introuvable'
    }

    It 'modules introuvables : code 5, JSON d''erreur minimal, détail sur stderr' {
        $bare = Join-Path $TestDrive 'sans-modules'
        New-Item -ItemType Directory -Path $bare -Force | Out-Null
        Copy-Item -LiteralPath $script:Cli -Destination $bare
        $run = Invoke-CliProcess -Script (Join-Path $bare 'FastPrepare.Cli.ps1') -Argument @('-Action', 'help')
        $run.ExitCode | Should -Be 5
        $document = $run.Out | ConvertFrom-Json
        $document.error.code | Should -Be 'internal'
        $run.Err | Should -Match 'Défaillance interne'
    }
}
