<#
    Demande v1 de la CLI (DEC41) : validation stricte, normalisation, sélection, empreinte. Règles pures.
#>
BeforeAll {
    . (Join-Path $PSScriptRoot '..\TestHelpers.ps1')
    Import-FastPrepareModule Core, Infrastructure
    $script:Catalog = @((Read-SoftwareCatalog -Path (Join-Path (Get-RepoRoot) 'tests\Fixtures\software.cli.json')).Entries)
    function Test-Request([string]$Text) { ConvertFrom-CliRequestText -Text $Text -Catalog $script:Catalog }
}

Describe 'ConvertFrom-CliRequestText : demandes valides' {
    It '7-Zip et Firefox, dans le désordre : normalisés dans l''ordre du catalogue' {
        $parsed = Test-Request '{ "schemaVersion": 1, "installSoftware": ["mozilla-firefox", "7-zip"] }'
        @($parsed.Errors).Count | Should -Be 0
        $parsed.Request.schemaVersion | Should -Be 1
        @($parsed.Request.installSoftware) -join ',' | Should -Be '7-zip,mozilla-firefox'
        @($parsed.Request.Keys) -join ',' | Should -Be 'schemaVersion,installSoftware'
    }

    It 'sans installSoftware, ou liste vide : demande vide valide (rien n''est activé par défaut)' {
        @((Test-Request '{ "schemaVersion": 1 }').Request.installSoftware).Count | Should -Be 0
        @((Test-Request '{ "schemaVersion": 1, "installSoftware": [] }').Request.installSoftware).Count | Should -Be 0
        @((Test-Request '{ "schemaVersion": 1, "installSoftware": ["7-zip"] }').Request.installSoftware) -join ',' | Should -Be '7-zip'
    }
}

Describe 'ConvertFrom-CliRequestText : demandes refusées' {
    It '<Name>' -ForEach @(
        @{ Name = 'texte vide'; Text = '   '; Pattern = 'vide' }
        @{ Name = 'JSON invalide'; Text = '{ "schemaVersion": 1, '; Pattern = 'JSON invalide' }
        @{ Name = 'tableau à la racine'; Text = '[1]'; Pattern = 'objet JSON' }
        @{ Name = 'champ inconnu (commande libre)'; Text = '{ "schemaVersion": 1, "command": "format C:" }'; Pattern = "Champ inconnu : 'command'" }
        @{ Name = 'casse d''un champ'; Text = '{ "schemaVersion": 1, "InstallSoftware": ["7-zip"] }'; Pattern = "Champ inconnu : 'InstallSoftware'" }
        @{ Name = 'schemaVersion absent'; Text = '{ "installSoftware": [] }'; Pattern = 'schemaVersion manquant' }
        @{ Name = 'schemaVersion texte'; Text = '{ "schemaVersion": "1" }'; Pattern = 'schemaVersion : 1 attendu' }
        @{ Name = 'schemaVersion 2'; Text = '{ "schemaVersion": 2 }'; Pattern = 'schemaVersion : 1 attendu' }
        @{ Name = 'schemaVersion décimal'; Text = '{ "schemaVersion": 1.0 }'; Pattern = 'schemaVersion : 1 attendu' }
        @{ Name = 'installSoftware texte'; Text = '{ "schemaVersion": 1, "installSoftware": "7-zip" }'; Pattern = 'liste d''identifiants' }
        @{ Name = 'identifiant non texte'; Text = '{ "schemaVersion": 1, "installSoftware": [7] }'; Pattern = 'texte non vide' }
        @{ Name = 'identifiant vide'; Text = '{ "schemaVersion": 1, "installSoftware": [" "] }'; Pattern = 'texte non vide' }
        @{ Name = 'identifiant en double'; Text = '{ "schemaVersion": 1, "installSoftware": ["7-zip", "7-zip"] }'; Pattern = "'7-zip' demandé deux fois" }
        @{ Name = 'identifiant inconnu'; Text = '{ "schemaVersion": 1, "installSoftware": ["notepad-plus"] }'; Pattern = "'notepad-plus' absent du catalogue" }
        @{ Name = 'casse d''un identifiant'; Text = '{ "schemaVersion": 1, "installSoftware": ["7-Zip"] }'; Pattern = "'7-Zip' absent du catalogue" }
        @{ Name = 'URL brute'; Text = '{ "schemaVersion": 1, "installSoftware": ["https://exemple.test/setup.exe"] }'; Pattern = 'absent du catalogue' }
        @{ Name = 'champ en double'; Text = '{ "schemaVersion": 1, "installSoftware": ["7-zip"], "installSoftware": ["mozilla-firefox"] }'; Pattern = "'installSoftware' écrit deux fois" }
    ) {
        $parsed = Test-Request $Text
        $parsed.Request | Should -BeNullOrEmpty
        (@($parsed.Errors) -join ' | ') | Should -Match $Pattern
    }

    It 'toutes les erreurs sont rapportées ensemble' {
        $parsed = Test-Request '{ "schemaVersion": 3, "installSoftware": ["inconnu", "7-zip", "7-zip"], "x": 1 }'
        @($parsed.Errors).Count | Should -Be 4
    }
}

Describe 'Get-JsonDuplicateKey' {
    It 'même clé dans deux objets différents : pas un doublon ; accolades et guillemets dans les textes ignorés' {
        @(Get-JsonDuplicateKey -Text '{ "a": { "b": 1 }, "c": { "b": 2 }, "d": "x { \"a\": 1 }" }').Count | Should -Be 0
        @(Get-JsonDuplicateKey -Text '{ "a": [ { "b": 1, "b": 2 } ] }') -join ',' | Should -Be 'b'
    }
}

Describe 'ConvertTo-CliSelection' {
    It 'seuls les logiciels demandés : le reste de la sélection reste vide (pas de valeur par défaut)' {
        $request = (Test-Request '{ "schemaVersion": 1, "installSoftware": ["7-zip"] }').Request
        $selection = ConvertTo-CliSelection -Request $request
        @($selection.ExtraSoftware.Ids) -join ',' | Should -Be '7-zip'
        $selection.ExtraSoftware.Ids = @()
        (ConvertTo-Json -InputObject $selection -Depth 6) | Should -Be (ConvertTo-Json -InputObject (New-Selection) -Depth 6)
    }
}

Describe 'Get-CliFingerprint' {
    It 'déterministe, sensible au moindre changement, hexadécimal de 64 caractères' {
        $a = Get-CliFingerprint -Element ([ordered]@{ request = @('7-zip'); mode = 'Real' })
        $a | Should -Match '^[0-9a-f]{64}$'
        Get-CliFingerprint -Element ([ordered]@{ request = @('7-zip'); mode = 'Real' }) | Should -Be $a
        Get-CliFingerprint -Element ([ordered]@{ request = @('7-zip'); mode = 'Simulation' }) | Should -Not -Be $a
    }
}
