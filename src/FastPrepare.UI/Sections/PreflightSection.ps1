<#
    Page « Vérifications » (point E1, décembre 2026) : une tuile par vérification utile à la
    sélection (FastPrepare.Application, Get-PreflightCheck), avec son état, Tester et Modifier,
    plus « Tout tester » (dans le pied). Les tests tournent en arrière-plan ; un résultat dont la clé ne correspond
    plus à la saisie redevient « non testé ». Ne bloque jamais Lancer (décision du 24/11).
#>

Register-UiSection -Id 'preflight' -Number 17 -Page 'verifications' -Column Left -XamlFile 'Sections\Preflight.xaml' -Initialize {
    param($Section, $Context)
    $Section.State.Checks = @()
    $Section.State.Signature = $null
    $Section.State.Results = @{}
    $Section.State.Passwords = @{}
} -Refresh {
    param($Section, $Selection)
    if (-not $script:Context) { return }
    $checks = @(Get-PreflightCheck -Selection $Selection -Context $script:Context)
    $signature = (@($checks | ForEach-Object { $_.Key }) -join "`n")
    if ($signature -eq $Section.State.Signature) { return }
    $Section.State.Checks = $checks
    $Section.State.Signature = $signature
    # Résultats dont la saisie a changé : périmés, oubliés.
    $keys = @($checks | ForEach-Object { $_.Key })
    foreach ($key in @($Section.State.Results.Keys)) { if ($keys -notcontains $key) { $Section.State.Results.Remove($key) } }
    Update-PreflightView
}

# « Tout tester » : dans le pied de la fenêtre, en bas à droite, comme Suivant et Lancer.
Register-UiPageAction -PageId 'verifications' -Label 'Tout tester' -IconId 'action:test' -Action { Start-AllPreflightTest }

function Get-PreflightSummary {
    <# Résumé pour le récapitulatif et la confirmation de Lancer : $null si tout est vert. #>
    $section = Get-UiSection -Id 'preflight'
    $checks = @($section.State.Checks)
    if ($checks.Count -eq 0) { return $null }
    $failed = @($checks | Where-Object { $section.State.Results.ContainsKey($_.Key) -and $section.State.Results[$_.Key].Status -eq 'Error' }).Count
    $warning = @($checks | Where-Object { $section.State.Results.ContainsKey($_.Key) -and $section.State.Results[$_.Key].Status -eq 'Warning' }).Count
    $untested = @($checks | Where-Object { -not $section.State.Results.ContainsKey($_.Key) -or $section.State.Results[$_.Key].Status -eq 'Testing' }).Count
    if ($failed + $warning + $untested -eq 0) { return $null }
    $parts = @()
    if ($failed) { $parts += '{0} en échec' -f $failed }
    if ($warning) { $parts += '{0} à surveiller' -f $warning }
    if ($untested) { $parts += '{0} non lancée(s)' -f $untested }
    return ('Vérifications : {0} (page Vérifications)' -f ($parts -join ', '))
}

function Update-PreflightView {
    <# Reconstruit les tuiles : état, titre, lignes de résultat, Tester, Modifier. #>
    $section = Get-UiSection -Id 'preflight'
    $panel = $section.Controls.PnlChecks
    $panel.Children.Clear()
    foreach ($check in @($section.State.Checks)) {
        $result = if ($section.State.Results.ContainsKey($check.Key)) { $section.State.Results[$check.Key] } else { $null }
        $status = if ($result) { [string]$result.Status } else { 'Untested' }
        $style = switch ($status) {
            'Ok' { @{ Icon = 'state:ok'; Brush = 'SuccessBrush'; Text = 'OK' } }
            'Warning' { @{ Icon = 'state:warning'; Brush = 'WarningBrush'; Text = 'À surveiller' } }
            'Error' { @{ Icon = 'state:error'; Brush = 'ErrorBrush'; Text = 'Échec' } }
            'Testing' { @{ Icon = 'state:untested'; Brush = 'TextSecondaryBrush'; Text = 'Test en cours…' } }
            default { @{ Icon = 'state:untested'; Brush = 'TextSecondaryBrush'; Text = 'Non testé' } }
        }
        $tile = [System.Windows.Controls.Border]::new()
        $tile.BorderBrush = Get-ThemeResource -Key 'BorderBrush'
        $tile.BorderThickness = [System.Windows.Thickness]::new(1)
        $tile.CornerRadius = [System.Windows.CornerRadius]::new(4)
        $tile.Padding = [System.Windows.Thickness]::new(10, 6, 10, 6)
        $tile.Margin = [System.Windows.Thickness]::new(0, 0, 0, 6)
        $stack = [System.Windows.Controls.StackPanel]::new()
        $row = [System.Windows.Controls.DockPanel]::new()
        foreach ($definition in @(@{ Text = 'Modifier'; Icon = 'action:edit'; Test = $false }, @{ Text = 'Tester'; Icon = 'action:test'; Test = $true })) {
            $button = [System.Windows.Controls.Button]::new()
            $button.Content = Set-IconText -TextBlock ([System.Windows.Controls.TextBlock]::new()) -Glyph (Get-UiIcon -Id $definition.Icon) -Text $definition.Text
            $button.Style = Get-ThemeResource -Key 'Secondary'
            $button.Height = 28
            $button.Padding = [System.Windows.Thickness]::new(10, 0, 10, 0)
            $button.MinWidth = 90
            $button.Margin = [System.Windows.Thickness]::new(6, 0, 0, 0)
            [System.Windows.Controls.DockPanel]::SetDock($button, [System.Windows.Controls.Dock]::Right)
            if ($definition.Test) {
                $button.Tag = $check.Key
                $button.IsEnabled = ($status -ne 'Testing')
                $button.Add_Click({ param($source, $clickArgs) Invoke-UiAction -Name 'vérification' -Action { Start-PreflightTest -Key ([string]$source.Tag) } })
            } else {
                $button.Tag = $check.PageId
                $button.Add_Click({ param($source, $clickArgs) Invoke-UiAction -Name 'modifier' -Action { Show-WizardPage -Id ([string]$source.Tag) } })
            }
            [void]$row.Children.Add($button)
        }
        $title = [System.Windows.Controls.TextBlock]::new()
        [void](Set-IconText -TextBlock $title -Glyph (Get-UiIcon -Id $style.Icon) -Text ('{0} — {1}' -f $check.Title, $style.Text))
        $title.FontWeight = [System.Windows.FontWeights]::SemiBold
        $title.Foreground = Get-ThemeResource -Key $style.Brush
        $title.TextWrapping = [System.Windows.TextWrapping]::Wrap
        $title.VerticalAlignment = [System.Windows.VerticalAlignment]::Center
        [void]$row.Children.Add($title)
        [void]$stack.Children.Add($row)
        if ($result -and $result.Lines) { foreach ($line in @($result.Lines)) { [void]$stack.Children.Add((New-SoftwareTestLine -Level $line.Level -Text $line.Text)) } }
        $tile.Child = $stack
        [void]$panel.Children.Add($tile)
    }
    $summary = Get-PreflightSummary
    $section.Controls.TxtPreflightSummary.Text = if ($summary) { $summary } elseif (@($section.State.Checks).Count) { 'Toutes les vérifications sont au vert.' } else { '' }
}

function Start-PreflightTest {
    <# Lance une vérification en arrière-plan ; son résultat n'est gardé que si la saisie n'a pas changé entre-temps. #>
    param([Parameter(Mandatory)][string]$Key)
    $section = Get-UiSection -Id 'preflight'
    $check = @($section.State.Checks | Where-Object { $_.Key -eq $Key }) | Select-Object -First 1
    if (-not $check) { return }
    if ($section.State.Results.ContainsKey($Key) -and $section.State.Results[$Key].Status -eq 'Testing') { return }
    $password = $null
    if ($check.Parameters.Kind -eq 'Domain') {
        $password = Get-DomainJoinPasswordCopy   # copie gardée le temps du test, libérée à la fin
    }
    $section.State.Results[$Key] = [pscustomobject]@{ Status = 'Testing'; Lines = @() }
    Update-PreflightView
    try {
        $work = Start-PreflightCheck -Check $check -Context $script:Context -Password $password
    } catch {
        if ($password) { $password.Dispose() }
        $section.State.Results[$Key] = [pscustomobject]@{ Status = 'Error'; Lines = @([pscustomobject]@{ Level = 'ERREUR'; Text = "Test impossible : $($_.Exception.Message)" }) }
        Update-PreflightView
        return
    }
    if ($password) { $section.State.Passwords[$Key] = $password }
    # Rappels sans fermeture (le travail rend sa clé) ; l'échec porte la clé dans son texte.
    $onFailed = [scriptblock]::Create(("param(`$message) Complete-PreflightTest -Key '{0}' -Result ([pscustomobject]@{{ Status = 'Error'; Lines = @([pscustomobject]@{{ Level = 'ERREUR'; Text = ('Test interrompu : ' + `$message) }}) }})" -f $Key.Replace("'", "''")))
    Register-UiBackgroundWork -Work $work -OnCompleted {
        param($result)
        $outcome = @($result) | Select-Object -Last 1
        Complete-PreflightTest -Key ([string]$outcome.Key) -Result $outcome
    } -OnFailed $onFailed
}

function Complete-PreflightTest {
    param([string]$Key, $Result)
    $section = Get-UiSection -Id 'preflight'
    if ($section.State.Passwords.ContainsKey($Key)) { $section.State.Passwords[$Key].Dispose(); $section.State.Passwords.Remove($Key) }
    # Saisie modifiée pendant le test : la clé n'existe plus, le résultat est périmé et ignoré.
    if (@($section.State.Checks | ForEach-Object { $_.Key }) -contains $Key) { $section.State.Results[$Key] = $Result }
    Update-PreflightView
}

function Start-AllPreflightTest {
    <# « Tout tester » : lance chaque vérification qui n'est pas déjà en cours. #>
    $section = Get-UiSection -Id 'preflight'
    foreach ($check in @($section.State.Checks)) { Start-PreflightTest -Key $check.Key }
}