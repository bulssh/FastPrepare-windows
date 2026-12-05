<#
    Applications au démarrage (point C2, décembre 2026) : tout le poste et la session ouverte.
    Cochée = désactivée par l'étape « disable-startup-apps » (DEC40) ; une application déjà
    désactivée est affichée grisée. Ne bloque jamais Lancer.
#>

Register-UiSection -Id 'startup-apps' -Number 16 -Page 'nettoyage' -Column Right -XamlFile 'Sections\StartupApps.xaml' -Initialize {
    param($Section, $Context)
    $Section.State.Checks = New-Object System.Collections.Generic.List[object]
} -OnSnapshot {
    param($Section, $Snapshot, $Context)
    $c = $Section.Controls
    $c.PnlStartup.Children.Clear()
    $Section.State.Checks.Clear()
    $apps = @()
    if ($Snapshot.PSObject.Properties['StartupApps']) { $apps = @($Snapshot.StartupApps) }
    foreach ($app in $apps) {
        $label = Format-StartupAppLabel -App $app
        if (-not $app.Enabled) { $label += ' — déjà désactivée' }
        $check = New-CheckItem -Content $label -Tag $app -Wrap
        $check.ToolTip = [string]$app.Command
        if (-not $app.Enabled) { $check.IsEnabled = $false }
        [void]$c.PnlStartup.Children.Add($check)
        $Section.State.Checks.Add($check)
    }
    if ($apps.Count -eq 0) { $c.TxtStartupNone.Text = 'Aucune application au démarrage.' }
    else { $c.TxtStartupNone.Visibility = 'Collapsed' }
} -GetSelection {
    param($Section, $Selection)
    $Selection.StartupApps.Items = @($Section.State.Checks | Where-Object { $_.IsChecked -and $_.IsEnabled } | ForEach-Object { $_.Tag })
}