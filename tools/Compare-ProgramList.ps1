<#
    Recette (lecture seule) : compare la liste des logiciels relevée par l'outil avec celle de
    « Programmes et fonctionnalités » (appwiz.cpl), lue par l'espace de noms Shell de Windows.
    À lancer dans la session ouverte du poste de test (l'espace de noms Shell suit l'utilisateur
    connecté). Ne modifie rien. Écrit le résultat dans -ResultPath et à l'écran ; code de sortie 1
    s'il reste un écart.

    Usage : powershell -NoProfile -STA -ExecutionPolicy Bypass -File tools\Compare-ProgramList.ps1
#>
[CmdletBinding()]
param([string]$ResultPath)

$ErrorActionPreference = 'Stop'
$root = Split-Path -Parent $PSScriptRoot
if (-not $ResultPath) { $ResultPath = Join-Path $root 'comparaison-programmes.txt' }
Import-Module -Name (Join-Path $root 'src\FastPrepare.Core\FastPrepare.Core.psd1') -Force
Import-Module -Name (Join-Path $root 'src\FastPrepare.Infrastructure\FastPrepare.Infrastructure.psd1') -Force

$tool = @(Get-UninstallEntry | ForEach-Object { [string]$_.DisplayName } | Sort-Object)

# « Panneau de configuration › Programmes › Programmes et fonctionnalités ».
$shell = New-Object -ComObject Shell.Application
$folder = $shell.NameSpace('::{26EE0668-A00A-44D7-9371-BEB064C98683}\8\::{7B81BE6A-CE2B-4676-A29E-EB907A5126C5}')
$windows = @()
if ($folder) { $windows = @($folder.Items() | ForEach-Object { [string]$_.Name } | Sort-Object) }

$onlyTool = @($tool | Where-Object { $windows -notcontains $_ })
$onlyWindows = @($windows | Where-Object { $tool -notcontains $_ })

$report = New-Object System.Collections.Generic.List[string]
$report.Add(('Outil : {0} entrée(s) ; Programmes et fonctionnalités : {1} entrée(s)' -f $tool.Count, $windows.Count))
$report.Add(('Seulement dans l''outil : {0}' -f $onlyTool.Count))
foreach ($name in $onlyTool) { $report.Add('  + ' + $name) }
$report.Add(('Seulement dans Programmes et fonctionnalités : {0}' -f $onlyWindows.Count))
foreach ($name in $onlyWindows) { $report.Add('  - ' + $name) }
$report.Add($(if ($onlyTool.Count + $onlyWindows.Count -eq 0 -and $windows.Count -gt 0) { 'IDENTIQUES' } else { 'ÉCARTS À EXPLIQUER' }))
[System.IO.File]::WriteAllLines($ResultPath, $report.ToArray(), (New-Object System.Text.UTF8Encoding($true)))
$report | ForEach-Object { Write-Output $_ }
exit $(if ($onlyTool.Count + $onlyWindows.Count -eq 0 -and $windows.Count -gt 0) { 0 } else { 1 })
