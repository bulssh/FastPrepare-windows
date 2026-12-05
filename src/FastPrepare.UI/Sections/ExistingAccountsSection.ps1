<#
    Sessions locales déjà présentes sur le poste (point D1, décembre 2026) : lecture seule.
    Nom, groupe (Administrateurs / Utilisateurs, reconnus par leur SID), activée ou non, profil.
    Ne contribue pas à la sélection et ne bloque jamais Lancer.
#>

Register-UiSection -Id 'existing-accounts' -Number 10 -Page 'comptes' -Column Left -XamlFile 'Sections\ExistingAccounts.xaml' -OnSnapshot {
    param($Section, $Snapshot, $Context)
    $c = $Section.Controls
    $c.PnlExistingAccounts.Children.Clear()
    $accounts = @()
    if ($Snapshot.LocalAccounts.PSObject.Properties['All']) { $accounts = @($Snapshot.LocalAccounts.All | Sort-Object -Property Name) }
    foreach ($account in $accounts) {
        $grid = [System.Windows.Controls.Grid]::new()
        foreach ($width in @('*', 130, 90)) {
            $column = [System.Windows.Controls.ColumnDefinition]::new()
            if ($width -eq '*') { $column.Width = [System.Windows.GridLength]::new(1, [System.Windows.GridUnitType]::Star) }
            else { $column.Width = [System.Windows.GridLength]::new($width) }
            $grid.ColumnDefinitions.Add($column)
        }
        $cells = @(
            @{ Text = $(if ($account.ProfilePath) { '{0}  ({1})' -f $account.Name, $account.ProfilePath } else { [string]$account.Name }); Column = 0; Margin = 10 }
            @{ Text = $(if ($account.Group) { [string]$account.Group } else { '—' }); Column = 1; Margin = 0 }
            @{ Text = $(if ($account.Enabled) { 'Activée' } else { 'Désactivée' }); Column = 2; Margin = 0 }
        )
        foreach ($cell in $cells) {
            $text = [System.Windows.Controls.TextBlock]::new()
            $text.Text = $cell.Text
            $text.TextTrimming = [System.Windows.TextTrimming]::CharacterEllipsis
            $text.Margin = [System.Windows.Thickness]::new($cell.Margin, 5, 8, 5)
            if ($cell.Column -eq 2 -and -not $account.Enabled) { $text.Foreground = Get-ThemeResource -Key 'TextSecondaryBrush' }
            [System.Windows.Controls.Grid]::SetColumn($text, $cell.Column)
            [void]$grid.Children.Add($text)
        }
        $border = [System.Windows.Controls.Border]::new()
        $border.BorderBrush = Get-ThemeResource -Key 'BorderSubtleBrush'
        $border.BorderThickness = [System.Windows.Thickness]::new(0, 1, 0, 0)
        $border.Child = $grid
        [void]$c.PnlExistingAccounts.Children.Add($border)
    }
    if ($accounts.Count -eq 0) { $c.TxtExistingLoading.Text = 'Aucune session locale relevée.' }
    else { $c.TxtExistingLoading.Visibility = 'Collapsed' }
}