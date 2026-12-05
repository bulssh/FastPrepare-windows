<#
    Page « Profils entreprise » (décembre 2026) : liste des profils de la clé, mise à jour du profil
    sélectionné et création d'un profil, à partir des réglages actuels des étapes. Le menu latéral
    ne fait que choisir un profil. Enregistrement : Save-UiProfile (MainWindow.ps1), règles et
    fichiers dans FastPrepare.Application (CompanyProfiles.ps1). Jamais de mot de passe.
    Section de réglages : ne contribue pas à la Selection, ne bloque jamais Lancer, n'écrit rien
    dans un profil (pas d'ExportProfile).
#>

Register-UiSection -Id 'company-profiles' -Number 101 -Page 'profils' -Column Left -XamlFile 'Sections\CompanyProfiles.xaml' -Initialize {
    param($Section, $Context)
    $c = $Section.Controls
    $Section.State.Applied = $null
    $Section.State.Selected = $null   # nom du profil sélectionné dans la liste de la page
    $c.TxtProfilesIntro.Text = ("Un profil enregistre les réglages des étapes pour une entreprise, sur la clé ({0}). " +
        "Il se choisit dans le menu latéral ; il se crée et se met à jour ici seulement.") -f $Context.Paths.Profiles

    $c.TxtProfileName.Add_TextChanged({ Invoke-UiAction -Name 'nom du profil' -Action { Set-CompanyProfileMessage -Text '' } })
    $c.BtnProfileUpdate.Add_Click({
            Invoke-UiAction -Name 'mise à jour du profil' -Action {
                $selected = (Get-UiSection -Id 'company-profiles').State.Selected
                if ($selected) { Invoke-CompanyProfileSave -Name $selected -Replace }
            }
        })
    $c.BtnProfileCreate.Add_Click({
            Invoke-UiAction -Name 'création du profil' -Action {
                Invoke-CompanyProfileSave -Name ([string](Get-UiSection -Id 'company-profiles').Controls.TxtProfileName.Text)
            }
        })
    Update-CompanyProfileView
} -Refresh {
    param($Section, $Selection)
    # Profil choisi dans le menu latéral : la marque « appliqué » suit.
    if ($Section.State.Applied -ne $script:AppliedProfileName) { Update-CompanyProfileView }
}

function Update-CompanyProfileView {
    <#
        Relit les profils de la clé : un bouton radio par profil (pas de liste défilante dans une
        tuile), « appliqué » sur celui du menu latéral ; la sélection est gardée si le profil existe encore.
    #>
    $section = Get-UiSection -Id 'company-profiles'
    $c = $section.Controls
    $section.State.Applied = $script:AppliedProfileName
    $c.PnlProfiles.Children.Clear()
    $entries = @(Get-CompanyProfileList -Context $script:Context)
    $names = @($entries | ForEach-Object { [string]$_.Name })
    if ($section.State.Selected -and $names -notcontains $section.State.Selected) { $section.State.Selected = $null }
    foreach ($entry in $entries) {
        $radio = [System.Windows.Controls.RadioButton]::new()
        $radio.GroupName = 'CompanyProfiles'
        $radio.Tag = [string]$entry.Name
        $radio.Margin = [System.Windows.Thickness]::new(0, 3, 0, 3)
        $applied = ($script:AppliedProfileName -and [string]::Equals($entry.Name, $script:AppliedProfileName, [System.StringComparison]::OrdinalIgnoreCase))
        $radio.Content = if ($applied) { '{0}   — appliqué' -f $entry.Name } else { [string]$entry.Name }
        if ($applied) { $radio.FontWeight = [System.Windows.FontWeights]::SemiBold }
        $radio.IsChecked = ($section.State.Selected -and [string]::Equals($entry.Name, $section.State.Selected, [System.StringComparison]::OrdinalIgnoreCase))
        # Le profil visé est lu sur le bouton cliqué (Tag) : aucune fermeture à conserver.
        $radio.Add_Checked({
                param($source, $checkedArgs)
                Invoke-UiAction -Name 'liste des profils' -Action {
                    (Get-UiSection -Id 'company-profiles').State.Selected = [string]$source.Tag
                    Update-CompanyProfileButton
                }
            })
        [void]$c.PnlProfiles.Children.Add($radio)
    }
    $c.TxtProfilesEmpty.Visibility = if ($entries.Count -eq 0) { 'Visible' } else { 'Collapsed' }
    Update-CompanyProfileButton
}

function Update-CompanyProfileButton {
    <# « Enregistrer les réglages actuels dans ce profil » : actif seulement quand un profil est sélectionné dans la liste. #>
    $section = Get-UiSection -Id 'company-profiles'
    $c = $section.Controls
    $selected = $section.State.Selected
    $c.BtnProfileUpdate.IsEnabled = [bool]$selected
    $c.TxtProfileUpdateHint.Text = if ($selected) {
        'Remplace le contenu de « {0} » par les réglages actuels des étapes (confirmation demandée).' -f $selected
    } else {
        'Sélectionner un profil dans la liste.'
    }
}
function Set-CompanyProfileMessage {
    param([AllowEmptyString()][string]$Text, [switch]$IsError)
    $message = (Get-UiSection -Id 'company-profiles').Controls.TxtProfilesMessage
    $message.Text = $Text
    $message.Foreground = Get-ThemeResource -Key $(if ($IsError) { 'ErrorBrush' } else { 'SuccessBrush' })
}

function Invoke-CompanyProfileSave {
    <# Création (nom saisi) ou mise à jour (-Replace, profil sélectionné) ; le message dit ce qui a été fait ou pourquoi c'est refusé. #>
    param([Parameter(Mandatory)][AllowEmptyString()][string]$Name, [switch]$Replace)
    try {
        $saved = Save-UiProfile -Name $Name -Replace:$Replace
    } catch {
        Set-CompanyProfileMessage -Text $_.Exception.Message -IsError
        throw
    }
    if (-not $saved) { return }
    $section = Get-UiSection -Id 'company-profiles'
    if (-not $Replace) { $section.Controls.TxtProfileName.Text = '' }
    $section.State.Selected = [string]$saved.Name
    Update-CompanyProfileView
    $verb = if ($Replace) { 'mis à jour' } else { 'créé' }
    Set-CompanyProfileMessage -Text ('Profil « {0} » {1} sur la clé, sans mot de passe, et appliqué.' -f $saved.Name, $verb)
}
