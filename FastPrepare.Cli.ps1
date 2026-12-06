#Requires -Version 5.1
<#
    Interface en ligne de commande de FastPrepare (DEC41), à côté de la fenêtre (Lancer.cmd) :
    mêmes modules, même catalogue, même plan et même moteur. Pensée pour un agent ou un script.

    Usage : powershell.exe -NoProfile -NonInteractive -File .\FastPrepare.Cli.ps1 -Action <action> [-Format Json|Text] ...
      -Action help    : contrat complet (actions, paramètres, codes de sortie, demande, capacités).
      -Action inspect : relevé du poste en lecture seule.
      -Action plan    : plan d'une demande (-RequestFile), en lecture seule.
      -Action apply   : exécution d'un plan (-PlanFile) après confirmation du technicien (mode réel).
      -Action status  : état d'une exécution (-RunId).
    Format Json (défaut) : un seul document JSON UTF-8 sur stdout, même en cas d'erreur traitée ;
    diagnostics sur stderr. Codes de sortie : 0 réussi, 2 invalide, 3 refusé, 4 incomplet, 5 interne.

    Ce fichier ne contient que la lecture de la ligne de commande et l'écriture de la réponse ;
    la logique est dans FastPrepare.Application (Cli.ps1) et FastPrepare.Core (CliContract.ps1).
    Pas de [CmdletBinding()] : un argument inconnu arrive dans $args et donne une erreur JSON
    (code 2) au lieu d'une erreur de PowerShell.
#>
param(
    [string]$Action,
    [string]$Format,
    [string]$RequestFile,
    [string]$OutFile,
    [string]$PlanFile,
    [string]$RunId,
    [switch]$Simulation,
    [switch]$Real
)

$ErrorActionPreference = 'Stop'
$ProgressPreference = 'SilentlyContinue'
$WarningPreference = 'SilentlyContinue'
$InformationPreference = 'SilentlyContinue'
$VerbosePreference = 'SilentlyContinue'

$cliEncoding = New-Object System.Text.UTF8Encoding($false)
# Lu avant toute protection de la sortie standard (Protect-CliStandardOutput la fait pointer sur stderr).
$cliOutputRedirected = [Console]::IsOutputRedirected
$cliOutputStream = $null

function Write-CliOutput {
    <# Écrit un texte sur stdout ou stderr : octets UTF-8 si le flux est redirigé, sinon via la console. #>
    param([string]$Text, [switch]$ToError)
    if (-not $Text) { return }
    $redirected = if ($ToError) { [Console]::IsErrorRedirected } else { $cliOutputRedirected }
    if ($redirected) {
        $stream = if ($ToError) { [Console]::OpenStandardError() } elseif ($cliOutputStream) { $cliOutputStream } else { [Console]::OpenStandardOutput() }
        $bytes = $cliEncoding.GetBytes($Text + "`r`n")
        $stream.Write($bytes, 0, $bytes.Length)
        $stream.Flush()
    } elseif ($ToError) {
        [Console]::Error.WriteLine($Text)
    } else {
        [Console]::Out.WriteLine($Text)
    }
}

$exitCode = 5
$unknown = @($args | ForEach-Object { [string]$_ })
try {
    # Modules par chemin absolu, sans FastPrepare.UI (aucun WPF). Flux annexes écartés : seul le JSON sort sur stdout.
    foreach ($module in 'FastPrepare.Core', 'FastPrepare.Infrastructure', 'FastPrepare.Application') {
        Import-Module -Name (Join-Path $PSScriptRoot "src\$module\$module.psd1") -Force -DisableNameChecking 3>$null 4>$null 5>$null 6>$null
    }

    # apply lance des installateurs : leur sortie ne doit pas se mêler au JSON (elle part sur stderr).
    if ($cliOutputRedirected -and ([string]$Action).Trim() -eq 'apply') { $cliOutputStream = Protect-CliStandardOutput }

    $supplied = @{}
    foreach ($name in 'RequestFile', 'OutFile', 'PlanFile', 'RunId') {
        if ($PSBoundParameters.ContainsKey($name)) { $supplied[$name] = $PSBoundParameters[$name] }
    }
    foreach ($name in 'Simulation', 'Real') {
        if ($PSBoundParameters.ContainsKey($name)) { $supplied[$name] = [bool]$PSBoundParameters[$name] }
    }

    # Avancement d'apply sur stderr, au fil de l'exécution (stdout reste au seul document de réponse).
    $progress = { param($line) Write-CliOutput -Text $line -ToError }
    $outcome = @(Invoke-CliCommand -Root $PSScriptRoot -Action $Action -Format $Format -Parameter $supplied -Unknown $unknown -Progress $progress 3>$null 4>$null 5>$null 6>$null |
            Where-Object { $_ -and $_.PSObject.TypeNames -contains 'FastPrepare.CliOutcome' }) | Select-Object -Last 1
    if (-not $outcome) { throw 'aucune réponse de Invoke-CliCommand' }

    foreach ($line in @($outcome.Diagnostics)) { Write-CliOutput -Text $line -ToError }
    if ($outcome.Format -eq 'Text') {
        Write-CliOutput -Text (Format-CliText -Envelope $outcome.Envelope)
    } else {
        Write-CliOutput -Text (ConvertTo-Json -InputObject $outcome.Envelope -Depth 12 -Compress)
    }
    $exitCode = $outcome.ExitCode
} catch {
    # Échec avant toute réponse (module introuvable…) : enveloppe minimale construite ici.
    Write-CliOutput -Text ('Défaillance interne : {0}' -f $_.Exception.Message) -ToError
    $envelope = [ordered]@{
        schemaVersion = 1
        action        = [string]$Action
        status        = 'error'
        warnings      = @()
        error         = [ordered]@{ code = 'internal'; message = 'Défaillance interne : détail sur stderr.' }
        result        = $null
    }
    if ($Format -eq 'Text') { Write-CliOutput -Text 'ERREUR (internal) : Défaillance interne : détail sur stderr.' }
    else { Write-CliOutput -Text (ConvertTo-Json -InputObject $envelope -Depth 4 -Compress) }
    $exitCode = 5
}
exit $exitCode
