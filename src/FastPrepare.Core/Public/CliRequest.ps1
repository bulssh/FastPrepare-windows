<#
    Demande de la CLI, version 1 (DEC41) : validation stricte et conversion en sélection du moteur.
    On part d'une sélection vide : un champ absent n'active rien. Seuls des identifiants du
    catalogue sont acceptés (ni commande, ni script, ni argument d'installateur, ni URL).
    Fonctions pures : le texte de la demande est lu par FastPrepare.Application.
#>

$script:CliRequestFields = @('schemaVersion', 'installSoftware')

function Get-JsonDuplicateKey {
    <#
        Clés en double dans un même objet JSON (ConvertFrom-Json de Windows PowerShell 5.1 garde la
        dernière valeur sans rien dire : une demande ainsi écrite est ambiguë). Renvoie les clés.
    #>
    [CmdletBinding()]
    [OutputType([string[]])]
    param([Parameter(Mandatory)][AllowEmptyString()][string]$Text)
    $duplicates = New-Object System.Collections.Generic.List[string]
    $stack = New-Object System.Collections.Generic.Stack[object]
    $i = 0
    while ($i -lt $Text.Length) {
        $char = $Text[$i]
        if ($char -eq '"') {
            $builder = New-Object System.Text.StringBuilder
            $i++
            while ($i -lt $Text.Length -and $Text[$i] -ne '"') {
                if ($Text[$i] -eq '\' -and $i + 1 -lt $Text.Length) { [void]$builder.Append($Text[$i]); $i++ }
                [void]$builder.Append($Text[$i])
                $i++
            }
            $j = $i + 1
            while ($j -lt $Text.Length -and [char]::IsWhiteSpace($Text[$j])) { $j++ }
            if ($j -lt $Text.Length -and $Text[$j] -eq ':' -and $stack.Count -gt 0 -and $stack.Peek() -is [System.Collections.Generic.HashSet[string]]) {
                $key = $builder.ToString()
                if (-not $stack.Peek().Add($key)) { $duplicates.Add($key) }
            }
        } elseif ($char -eq '{') {
            $stack.Push((New-Object 'System.Collections.Generic.HashSet[string]' ([System.StringComparer]::Ordinal)))
        } elseif ($char -eq '[') {
            $stack.Push('tableau')
        } elseif (($char -eq '}' -or $char -eq ']') -and $stack.Count -gt 0) {
            [void]$stack.Pop()
        }
        $i++
    }
    return $duplicates.ToArray()
}

function ConvertFrom-CliRequestText {
    <#
        Valide le texte d'une demande v1 contre le catalogue. Renvoie { Request, Errors } :
        Request = demande normalisée ([ordered] : schemaVersion, installSoftware dans l'ordre du
        catalogue), ou $null si Errors n'est pas vide. Identifiant en double = erreur (jamais de
        dédoublonnage silencieux). Casse exacte des noms de champs et des identifiants.
    #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)][AllowEmptyString()][string]$Text,
        [AllowEmptyCollection()][object[]]$Catalog = @()
    )
    $errors = New-Object System.Collections.Generic.List[string]
    $result = { param($request) [pscustomobject]@{ Request = $(if ($errors.Count -eq 0) { $request } else { $null }); Errors = $errors.ToArray() } }

    if (-not $Text.Trim()) { $errors.Add('Demande vide.'); return (& $result $null) }
    try {
        $document = ConvertFrom-Json -InputObject $Text -ErrorAction Stop
    } catch {
        $errors.Add('Demande illisible : JSON invalide.')
        return (& $result $null)
    }
    if ($document -isnot [System.Management.Automation.PSCustomObject]) {
        $errors.Add('La demande doit être un objet JSON ({ "schemaVersion": 1, ... }).')
        return (& $result $null)
    }
    foreach ($key in @(Get-JsonDuplicateKey -Text $Text)) { $errors.Add(("Champ '{0}' écrit deux fois : demande ambiguë." -f $key)) }

    $names = @($document.PSObject.Properties | ForEach-Object { $_.Name })
    foreach ($name in $names) {
        if (-not ($script:CliRequestFields | Where-Object { $_ -ceq $name })) {
            $errors.Add(("Champ inconnu : '{0}'. Champs de la demande v1 : {1}." -f $name, ($script:CliRequestFields -join ', ')))
        }
    }

    if (-not ($names | Where-Object { $_ -ceq 'schemaVersion' })) {
        $errors.Add('Champ schemaVersion manquant (1 attendu).')
    } else {
        $version = $document.schemaVersion
        if (-not ($version -is [int] -or $version -is [long]) -or [long]$version -ne 1) {
            $errors.Add(("schemaVersion : 1 attendu (nombre entier), reçu '{0}'." -f $version))
        }
    }

    $wanted = @()
    if ($names | Where-Object { $_ -ceq 'installSoftware' }) {
        $value = $document.installSoftware
        if ($value -isnot [array]) {
            $errors.Add('installSoftware : liste d''identifiants attendue (["7-zip", ...]).')
        } else {
            $known = @(@($Catalog) | ForEach-Object { [string]$_.Id })
            $seen = New-Object 'System.Collections.Generic.HashSet[string]' ([System.StringComparer]::Ordinal)
            foreach ($item in $value) {
                if ($item -isnot [string] -or -not $item.Trim()) {
                    $errors.Add(("installSoftware : identifiant texte non vide attendu, reçu '{0}'." -f $item))
                    continue
                }
                if (-not $seen.Add($item)) { $errors.Add(("installSoftware : '{0}' demandé deux fois." -f $item)); continue }
                if (-not ($known | Where-Object { $_ -ceq $item })) {
                    $errors.Add(("installSoftware : '{0}' absent du catalogue (identifiants : inspect, result.catalog[].id)." -f $item))
                    continue
                }
                $wanted += $item
            }
        }
    }

    $ordered = @(@($Catalog) | Where-Object { $wanted -ccontains [string]$_.Id } | ForEach-Object { [string]$_.Id })
    return (& $result ([ordered]@{ schemaVersion = 1; installSoftware = @($ordered) }))
}

function ConvertTo-CliSelection {
    <# Sélection du moteur à partir d'une demande normalisée : tout le reste reste décoché. #>
    [CmdletBinding()]
    param([Parameter(Mandatory)]$Request)
    $selection = New-Selection
    $selection.ExtraSoftware.Ids = @($Request.installSoftware | ForEach-Object { [string]$_ })
    return $selection
}

function Get-CliFingerprint {
    <#
        Empreinte SHA-256 (hexadécimal, minuscules) d'une représentation déterministe : JSON
        compact des éléments fournis, dans l'ordre de leurs clés ([ordered]) et de leurs listes.
    #>
    [CmdletBinding()]
    [OutputType([string])]
    param([Parameter(Mandatory)]$Element)
    $canonical = ConvertTo-Json -InputObject $Element -Depth 20 -Compress
    $sha = [System.Security.Cryptography.SHA256]::Create()
    try {
        $bytes = $sha.ComputeHash((New-Object System.Text.UTF8Encoding($false)).GetBytes($canonical))
    } finally {
        $sha.Dispose()
    }
    return (-join ($bytes | ForEach-Object { $_.ToString('x2') }))
}
