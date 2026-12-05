<#
    Section 1 — Rappel : renommage du poste.
    L'outil ne renomme pas le poste (DEC22) : la section affiche le nom actuel et signale un nom
    attribué automatiquement par Windows (FastPrepare.Core, Test-DefaultComputerName). Elle ne
    contribue pas à la sélection et ne bloque jamais Lancer : c'est un rappel, pas une contrainte.
#>

Register-UiSection -Id 'computer-name' -Number 1 -Page 'poste' -Column Left -XamlFile 'Sections\ComputerName.xaml' -OnSnapshot {
    param($Section, $Snapshot, $Context)
    $c = $Section.Controls
    $name = [string]$Snapshot.Identity.HostName
    $c.TxtComputerName.Text = $name
    if (Test-DefaultComputerName -Name $name) {
        $c.BdDefaultName.Visibility = 'Visible'
        $c.TxtComputerNameHint.Text = "Le poste porte encore le nom donné par Windows. Le renommer à la main (Paramètres › Système › Informations système › Renommer ce PC), redémarrer, puis relancer l'outil."
        $c.TxtComputerNameHint.Foreground = Get-ThemeResource -Key 'WarningBrush'
    } else {
        $c.BdDefaultName.Visibility = 'Collapsed'
        $c.TxtComputerNameHint.Text = "Le renommage se fait à la main, avant l'outil, suivi d'un redémarrage. L'outil ne renomme pas le poste."
        $c.TxtComputerNameHint.Foreground = Get-ThemeResource -Key 'TextSecondaryBrush'
    }

    # Convention de nommage du client (config.json, ComputerName.Pattern) : vert si respectée, orange sinon.
    $pattern = ''
    $example = ''
    if ($Context.Config.PSObject.Properties['ComputerName'] -and $Context.Config.ComputerName) {
        $pattern = [string]$Context.Config.ComputerName.Pattern
        if ($Context.Config.ComputerName.PSObject.Properties['Example']) { $example = [string]$Context.Config.ComputerName.Example }
    }
    $conform = Test-ComputerNameConvention -Name $name -Pattern $pattern
    if ($null -eq $conform) {
        $c.BdConvention.Visibility = 'Collapsed'
    } else {
        $c.BdConvention.Visibility = 'Visible'
        if ($conform) {
            $c.TxtConvention.Text = 'Conforme à la convention'
            $c.BdConvention.Background = Get-ThemeResource -Key 'SuccessLightBrush'
            $c.TxtConvention.Foreground = Get-ThemeResource -Key 'SuccessBrush'
        } else {
            $c.TxtConvention.Text = if ($example) { 'Hors convention (attendu : {0})' -f $example } else { 'Hors convention de nommage' }
            $c.BdConvention.Background = Get-ThemeResource -Key 'WarningLightBrush'
            $c.TxtConvention.Foreground = Get-ThemeResource -Key 'WarningBrush'
        }
        $c.BdConvention.ToolTip = 'Convention (config.json) : ' + $pattern
    }

    # BitLocker (lecture seule) : chiffré en vert, non chiffré ou en cours en orange, inconnu en gris.
    $bit = $Snapshot.BitLocker
    $state = Format-BitLockerState -Available ([bool]$bit.Available) -ConversionStatus $bit.ConversionStatus -ProtectionStatus $bit.ProtectionStatus -Reason ([string]$bit.Reason)
    $c.TxtBitLocker.Text = $state.Text
    switch ($state.Level) {
        'OK' { $c.BdBitLocker.Background = Get-ThemeResource -Key 'SuccessLightBrush'; $c.TxtBitLocker.Foreground = Get-ThemeResource -Key 'SuccessBrush' }
        'ATTN' { $c.BdBitLocker.Background = Get-ThemeResource -Key 'WarningLightBrush'; $c.TxtBitLocker.Foreground = Get-ThemeResource -Key 'WarningBrush' }
        default { $c.BdBitLocker.Background = Get-ThemeResource -Key 'BorderSubtleBrush'; $c.TxtBitLocker.Foreground = Get-ThemeResource -Key 'TextSecondaryBrush' }
    }
}
