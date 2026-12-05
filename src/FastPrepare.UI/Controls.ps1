<#
    Fabriques des contrôles générés depuis la configuration ou le relevé du poste
    (cards, lignes de logiciels, cases à cocher) et comportements communs.
#>

function New-SelectableCard {
    <#
        Card sélectionnable (ToggleButton au style « Card ») : titre, sous-titre et logo facultatifs.
        Le logo n'est affiché que si le fichier existe et se charge.
    #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)][string]$Key,
        [Parameter(Mandatory)][string]$Title,
        [string]$Subtitle,
        [string]$LogoPath,
        [switch]$IsLast,
        $Log
    )

    $card = [System.Windows.Controls.Primitives.ToggleButton]::new()
    $card.Style = Get-ThemeResource -Key 'Card'
    $card.Tag = $Key
    if ($IsLast) { $card.Margin = [System.Windows.Thickness]::new(0) }

    $panel = [System.Windows.Controls.StackPanel]::new()

    if ($LogoPath -and (Test-Path -LiteralPath $LogoPath -PathType Leaf)) {
        try {
            $bitmap = [System.Windows.Media.Imaging.BitmapImage]::new()
            $bitmap.BeginInit()
            $bitmap.CacheOption = [System.Windows.Media.Imaging.BitmapCacheOption]::OnLoad
            $bitmap.UriSource = [System.Uri]::new($LogoPath)
            $bitmap.EndInit()
            $image = [System.Windows.Controls.Image]::new()
            $image.Height = 40
            $image.Margin = [System.Windows.Thickness]::new(0, 0, 0, 6)
            $image.Source = $bitmap
            [void]$panel.Children.Add($image)
        } catch {
            if ($Log) { Write-RunLog -Log $Log -Level DEBUG -Message "Logo non chargé ($LogoPath) : $($_.Exception.Message)" }
        }
    }

    $titleBlock = [System.Windows.Controls.TextBlock]::new()
    $titleBlock.Text = $Title
    $titleBlock.FontWeight = [System.Windows.FontWeights]::SemiBold
    $titleBlock.TextWrapping = [System.Windows.TextWrapping]::Wrap
    $titleBlock.TextAlignment = [System.Windows.TextAlignment]::Center
    $titleBlock.HorizontalAlignment = [System.Windows.HorizontalAlignment]::Center
    [void]$panel.Children.Add($titleBlock)

    if ($Subtitle) {
        $subtitleBlock = [System.Windows.Controls.TextBlock]::new()
        $subtitleBlock.Text = $Subtitle
        $subtitleBlock.Style = Get-ThemeResource -Key 'Hint'
        $subtitleBlock.TextAlignment = [System.Windows.TextAlignment]::Center
        [void]$panel.Children.Add($subtitleBlock)
    }

    $card.Content = $panel
    return $card
}

function New-SoftwareRow {
    <#
        Ligne de la liste des logiciels installés : case (nom), éditeur, désinstallation silencieuse.
        Renvoie { Element, CheckBox } ; la case porte le logiciel dans Tag.
    #>
    [CmdletBinding()]
    param([Parameter(Mandatory)]$Software)

    $grid = [System.Windows.Controls.Grid]::new()
    foreach ($width in @('*', 170, 96)) {
        $column = [System.Windows.Controls.ColumnDefinition]::new()
        if ($width -eq '*') { $column.Width = [System.Windows.GridLength]::new(1, [System.Windows.GridUnitType]::Star) }
        else { $column.Width = [System.Windows.GridLength]::new($width) }
        $grid.ColumnDefinitions.Add($column)
    }

    $label = [System.Windows.Controls.TextBlock]::new()
    $label.Text = $Software.Name
    $label.TextTrimming = [System.Windows.TextTrimming]::CharacterEllipsis
    $check = [System.Windows.Controls.CheckBox]::new()
    $check.Content = $label
    $check.Tag = $Software
    $check.Margin = [System.Windows.Thickness]::new(10, 5, 8, 5)
    $check.ToolTip = if ($Software.Command) { '{0} : {1}' -f $Software.Method, $Software.Command } else { $Software.Method }
    [System.Windows.Controls.Grid]::SetColumn($check, 0)

    $publisher = [System.Windows.Controls.TextBlock]::new()
    $publisher.Text = $Software.Publisher
    $publisher.Foreground = Get-ThemeResource -Key 'TextSecondaryBrush'
    $publisher.TextTrimming = [System.Windows.TextTrimming]::CharacterEllipsis
    $publisher.VerticalAlignment = [System.Windows.VerticalAlignment]::Center
    $publisher.Margin = [System.Windows.Thickness]::new(0, 0, 8, 0)
    [System.Windows.Controls.Grid]::SetColumn($publisher, 1)

    $mark = [System.Windows.Controls.TextBlock]::new()
    $mark.FontWeight = [System.Windows.FontWeights]::SemiBold
    $mark.VerticalAlignment = [System.Windows.VerticalAlignment]::Center
    $managedBy = if ($Software.PSObject.Properties['ManagedBy']) { [string]$Software.ManagedBy } else { '' }
    if ($managedBy) {
        # Une seule action par logiciel : retiré par la tuile « Applications Microsoft ».
        $check.IsEnabled = $false
        $check.ToolTip = 'Retiré par la case « {0} » de la tuile Applications Microsoft' -f $managedBy
        $mark.Text = '→ ' + $managedBy
        $mark.FontWeight = [System.Windows.FontWeights]::Normal
        $mark.TextTrimming = [System.Windows.TextTrimming]::CharacterEllipsis
        $mark.Foreground = Get-ThemeResource -Key 'TextSecondaryBrush'
    } elseif ($Software.Silent) {
        $mark.Text = '✓ Oui'
        $mark.Foreground = Get-ThemeResource -Key 'SuccessBrush'
    } else {
        $mark.Text = '⚠ Non'
        $mark.Foreground = Get-ThemeResource -Key 'WarningBrush'
    }
    [System.Windows.Controls.Grid]::SetColumn($mark, 2)

    [void]$grid.Children.Add($check)
    [void]$grid.Children.Add($publisher)
    [void]$grid.Children.Add($mark)

    $border = [System.Windows.Controls.Border]::new()
    $border.BorderBrush = Get-ThemeResource -Key 'BorderSubtleBrush'
    $border.BorderThickness = [System.Windows.Thickness]::new(0, 1, 0, 0)
    $border.Child = $grid
    return [pscustomobject]@{ Element = $border; CheckBox = $check }
}

function New-CheckItem {
    <# Case à cocher simple, l'objet associé dans Tag. -Wrap : le libellé revient à la ligne au lieu d'être coupé. #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)][string]$Content,
        $Tag,
        [bool]$IsChecked = $false,
        [System.Windows.Thickness]$Margin,
        [switch]$Wrap
    )
    $check = [System.Windows.Controls.CheckBox]::new()
    if ($Wrap) {
        $label = [System.Windows.Controls.TextBlock]::new()
        $label.TextWrapping = [System.Windows.TextWrapping]::Wrap
        $label.Text = $Content
        $check.Content = $label
    } else {
        $check.Content = $Content
    }
    $check.Tag = $Tag
    $check.IsChecked = $IsChecked
    if ($PSBoundParameters.ContainsKey('Margin')) { $check.Margin = $Margin }
    return $check
}

function New-RemovableRow {
    <#
        Ligne d'une liste saisie par le technicien (lecteurs réseau, imprimantes) : texte et bouton
        « Retirer ». -OnRemove reçoit -Item au clic.
    #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)][string]$Text,
        [Parameter(Mandatory)]$Item,
        [Parameter(Mandatory)][scriptblock]$OnRemove
    )
    $row = [System.Windows.Controls.DockPanel]::new()
    $row.Margin = [System.Windows.Thickness]::new(10, 5, 10, 5)

    $button = [System.Windows.Controls.Button]::new()
    $button.Content = 'Retirer'
    $button.Style = Get-ThemeResource -Key 'Secondary'
    $button.Height = 26
    $button.Width = 74
    $button.Margin = [System.Windows.Thickness]::new(6, 0, 0, 0)
    $button.Tag = [pscustomobject]@{ Item = $Item; OnRemove = $OnRemove }
    [System.Windows.Controls.DockPanel]::SetDock($button, [System.Windows.Controls.Dock]::Right)
    $button.Add_Click({
            param($source, $clickArgs)
            Invoke-UiAction -Name 'retrait d''une ligne' -Action { & $source.Tag.OnRemove $source.Tag.Item }
        })
    [void]$row.Children.Add($button)

    $label = [System.Windows.Controls.TextBlock]::new()
    $label.Text = $Text
    $label.TextWrapping = [System.Windows.TextWrapping]::Wrap
    $label.VerticalAlignment = [System.Windows.VerticalAlignment]::Center
    [void]$row.Children.Add($label)
    return $row
}

function Set-ExclusiveSelection {
    <# Une seule card cochée par groupe : décoche les autres. Re-cliquer une card la désélectionne. #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)][object[]]$Card,
        [Parameter(Mandatory)]$Source
    )
    foreach ($other in $Card) {
        if (-not [object]::ReferenceEquals($other, $Source)) { $other.IsChecked = $false }
    }
}

function Get-CheckedCardKey {
    <# Clé (Tag) de la card cochée du groupe, ou $null. #>
    [CmdletBinding()]
    [OutputType([string])]
    param([AllowEmptyCollection()][object[]]$Card)
    foreach ($item in @($Card)) {
        if ($item.IsChecked) { return [string]$item.Tag }
    }
    return $null
}

function Set-IconText {
    <#
        Remplace le texte d'un TextBlock par une icône (glyphe de la police d'icônes, point G1) suivie
        du texte. Sans icône, le texte seul. Renvoie le TextBlock.
    #>
    param([Parameter(Mandatory)][System.Windows.Controls.TextBlock]$TextBlock, [AllowEmptyString()][AllowNull()][string]$Glyph, [Parameter(Mandatory)][AllowEmptyString()][string]$Text)
    $TextBlock.Inlines.Clear()
    if ($Glyph) {
        $icon = New-Object System.Windows.Documents.Run($Glyph)
        $icon.FontFamily = Get-ThemeResource -Key 'IconFont'
        $icon.FontWeight = [System.Windows.FontWeights]::Normal
        $icon.BaselineAlignment = [System.Windows.BaselineAlignment]::Center
        $TextBlock.Inlines.Add($icon)
        $TextBlock.Inlines.Add((New-Object System.Windows.Documents.Run('  ')))
    }
    $TextBlock.Inlines.Add((New-Object System.Windows.Documents.Run($Text)))
    return $TextBlock
}

function Find-SectionTitle {
    <# Premier TextBlock de style H2 d'un fragment de section (son titre), ou $null. #>
    param([Parameter(Mandatory)]$Root)
    $h2 = Get-ThemeResource -Key 'H2'
    $queue = New-Object System.Collections.Generic.Queue[object]
    $queue.Enqueue($Root)
    while ($queue.Count -gt 0) {
        $node = $queue.Dequeue()
        if ($node -is [System.Windows.Controls.TextBlock] -and $node.Style -eq $h2) { return $node }
        if ($node -is [System.Windows.DependencyObject]) {
            foreach ($child in [System.Windows.LogicalTreeHelper]::GetChildren($node)) { $queue.Enqueue($child) }
        }
    }
    return $null
}
