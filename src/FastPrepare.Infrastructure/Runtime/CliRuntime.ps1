<#
    Accès système de l'exécution par la CLI (DEC41, étape 3) et du verrou commun avec la fenêtre :
    verrou de préparation (mutex nommé : rien n'est écrit sur le poste), console du technicien
    (confirmation), fichier d'état d'une exécution sur la clé (écriture résistante à
    l'interruption), identité d'un processus (status).
#>

# Verrou commun à la fenêtre et à la CLI (décision du 06/12) : objet du noyau, disparaît avec le processus.
$script:PreparationLockName = 'Global\FastPrepare.Preparation'

# Taille maximale d'un fichier d'état relu par status.
$script:CliStateMaxBytes = 1048576

function Enter-PreparationLock {
    <#
        Prend le verrou de préparation sans attendre. Renvoie { Acquired, Abandoned, Mutex } :
        Acquired = $false si une autre préparation (fenêtre ou CLI) l'a déjà ; Abandoned = $true si
        le processus précédent s'est arrêté sans le rendre (le verrou est alors pris quand même).
        À rendre par Exit-PreparationLock, depuis le même fil d'exécution.
    #>
    [CmdletBinding()]
    param()
    $mutex = New-Object System.Threading.Mutex($false, $script:PreparationLockName)
    $acquired = $false
    $abandoned = $false
    try {
        $acquired = $mutex.WaitOne(0)
    } catch [System.Threading.AbandonedMutexException] {
        $acquired = $true
        $abandoned = $true
    }
    if (-not $acquired) { $mutex.Dispose(); $mutex = $null }
    return [pscustomobject]@{ Acquired = $acquired; Abandoned = $abandoned; Mutex = $mutex }
}

function Exit-PreparationLock {
    <# Rend le verrou pris par Enter-PreparationLock (sans effet s'il n'a pas été pris). #>
    [CmdletBinding()]
    param($Lock)
    if (-not $Lock -or -not $Lock.Acquired -or -not $Lock.Mutex) { return }
    try { $Lock.Mutex.ReleaseMutex() } catch [System.ApplicationException] { $null = $_ }
    $Lock.Mutex.Dispose()
    $Lock.Mutex = $null
    $Lock.Acquired = $false
}

function Test-CliInteractiveConsole {
    <#
        Vrai si le technicien peut confirmer dans sa console : session interactive, ni -NonInteractive
        sur la ligne de commande de powershell.exe, ni entrée, ni sortie d'erreur redirigées (le plan
        à confirmer s'affiche sur stderr).
    #>
    [CmdletBinding()]
    [OutputType([bool])]
    param()
    if (-not [Environment]::UserInteractive) { return $false }
    if ([Console]::IsInputRedirected -or [Console]::IsErrorRedirected) { return $false }
    $arguments = @([Environment]::GetCommandLineArgs())
    for ($i = 1; $i -lt $arguments.Count; $i++) {
        $argument = [string]$arguments[$i]
        # Les arguments qui suivent -File ou -Command appartiennent au script.
        if ($argument -match '^[-/](f|file|c|command|e|ec|enc|encodedcommand)$') { break }
        if ($argument -match '^[-/]noni') { return $false }
    }
    return $true
}

function Read-CliConfirmation {
    <# Affiche -Prompt sur la sortie d'erreur (stdout reste au JSON) et renvoie la ligne tapée, ou $null. #>
    [CmdletBinding()]
    param([Parameter(Mandatory)][string]$Prompt)
    [Console]::Error.Write($Prompt)
    return [Console]::In.ReadLine()
}

function Write-CliStateFile {
    <#
        Écrit l'état d'une exécution (UTF-8 sans BOM) : fichier temporaire écrit jusqu'au disque,
        puis remplacement du fichier d'état. Une interruption laisse l'ancien état ou le nouveau,
        jamais un fichier à moitié écrit.
    #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)][string]$Path,
        [Parameter(Mandatory)][string]$Text
    )
    $folder = Split-Path -Parent $Path
    if (-not (Test-Path -LiteralPath $folder -PathType Container)) { New-Item -ItemType Directory -Path $folder -Force | Out-Null }
    $temporary = $Path + '.tmp'
    $bytes = (New-Object System.Text.UTF8Encoding($false)).GetBytes($Text)
    $stream = New-Object System.IO.FileStream($temporary, [System.IO.FileMode]::Create, [System.IO.FileAccess]::Write, [System.IO.FileShare]::None, 4096, [System.IO.FileOptions]::WriteThrough)
    try {
        $stream.Write($bytes, 0, $bytes.Length)
        $stream.Flush($true)
    } finally {
        $stream.Dispose()
    }
    if (-not (Test-Path -LiteralPath $Path -PathType Leaf)) {
        [System.IO.File]::Move($temporary, $Path)
        return
    }
    try {
        [System.IO.File]::Replace($temporary, $Path, $null)
    } catch {
        # Système de fichiers sans remplacement atomique (certaines clés FAT) : copie puis suppression.
        [System.IO.File]::Copy($temporary, $Path, $true)
        [System.IO.File]::Delete($temporary)
    }
}

function Read-CliStateFile {
    <# Texte d'un fichier d'état ; $null s'il n'existe pas. Lève une erreur s'il est illisible ou trop gros. #>
    [CmdletBinding()]
    param([Parameter(Mandatory)][string]$Path)
    if (-not (Test-Path -LiteralPath $Path -PathType Leaf)) { return $null }
    $length = (Get-Item -LiteralPath $Path).Length
    if ($length -gt $script:CliStateMaxBytes) { throw ('fichier d''état trop volumineux ({0} octets)' -f $length) }
    $bytes = [System.IO.File]::ReadAllBytes($Path)
    return (New-Object System.Text.UTF8Encoding($false, $true)).GetString($bytes)
}

function Protect-CliStandardOutput {
    <#
        Pendant apply, la sortie standard du processus est réservée au document de réponse : les
        programmes lancés sans capture (installateurs) héritent de la sortie standard du processus.
        Renvoie le flux de la sortie standard d'origine (à utiliser pour la réponse), puis fait
        pointer la sortie standard du processus sur sa sortie d'erreur : tout le reste y part.
    #>
    [CmdletBinding()]
    param()
    if (-not ('FastPrepare.CliStdHandle' -as [type])) {
        Add-Type -Namespace 'FastPrepare' -Name 'CliStdHandle' -MemberDefinition @'
[System.Runtime.InteropServices.DllImport("kernel32.dll", SetLastError = true)]
public static extern System.IntPtr GetStdHandle(int nStdHandle);
[System.Runtime.InteropServices.DllImport("kernel32.dll", SetLastError = true)]
public static extern bool SetStdHandle(int nStdHandle, System.IntPtr hHandle);
'@
    }
    $original = [Console]::OpenStandardOutput()
    $errorHandle = [FastPrepare.CliStdHandle]::GetStdHandle(-12)
    if (-not [FastPrepare.CliStdHandle]::SetStdHandle(-11, $errorHandle)) {
        throw ('sortie standard non protégée (SetStdHandle : erreur {0})' -f [System.Runtime.InteropServices.Marshal]::GetLastWin32Error())
    }
    return $original
}

function Get-CurrentProcessIdentity {
    <# Identité du processus courant : { Id, StartTicks } (heure de démarrage UTC, pour status). #>
    [CmdletBinding()]
    param()
    $process = Get-Process -Id $PID
    return [pscustomobject]@{ Id = [int]$process.Id; StartTicks = [long]$process.StartTime.ToUniversalTime().Ticks }
}

function Test-ProcessIdentity {
    <#
        Le processus -Id démarré à -StartTicks tourne-t-il encore ? $true, $false (arrêté, ou
        numéro repris par un autre processus), $null si l'heure de démarrage n'est pas lisible.
    #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)][int]$Id,
        [Parameter(Mandatory)][long]$StartTicks
    )
    $process = Get-Process -Id $Id -ErrorAction SilentlyContinue
    if (-not $process) { return $false }
    try {
        return ([long]$process.StartTime.ToUniversalTime().Ticks -eq $StartTicks)
    } catch {
        return $null
    }
}
