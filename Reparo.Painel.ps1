#requires -Version 5.1

# Dot-sourced by the main window. The job and its source belong to this window.
$script:pcRepairPanel = $null

function Test-PCRepairBusy {
    return $null -ne $script:pcRepairPanel -and $null -ne $script:pcRepairPanel.Job
}

function Get-PCRepairFormUri([string]$Text) {
    $uri = $null
    if ([uri]::TryCreate($Text.Trim(), [UriKind]::Absolute, [ref]$uri) -and
        $uri.Scheme -eq 'https' -and $uri.Host -and !$uri.UserInfo -and !$uri.Fragment -and
        $uri.IsWellFormedOriginalString()) {
        return $uri
    }
}

function Update-PCRepairControls {
    $panel = $script:pcRepairPanel
    if (!$panel) { return }
    $controls = $panel.Controls
    $idle = !(Test-PCRepairBusy) -and !(& $panel.IsMainBusy)
    $imageMode = $controls.RepairOnlineImage.IsChecked -eq $true
    $hasSource = $null -ne $panel.Source
    $controls.RepairCheck.IsEnabled = $idle
    $controls.RepairScan.IsEnabled = $idle
    $controls.RepairWindowsUpdate.IsEnabled = $idle
    $controls.RepairOnlineImage.IsEnabled = $idle
    $controls.RepairUri.IsEnabled = $idle -and !$hasSource
    $controls.RepairHash.IsEnabled = $controls.RepairUri.IsEnabled
    $controls.RepairFormat.IsEnabled = $controls.RepairUri.IsEnabled
    $controls.RepairRequirements.IsEnabled = $idle -and $imageMode
    $uri = Get-PCRepairFormUri $controls.RepairUri.Text
    $hash = $controls.RepairHash.Text.Trim()
    $hashValid = $hash -match '\A[0-9a-fA-F]{64}\z'
    $hint = if ($controls.RepairUri.Text -and !$uri) { 'Use um link HTTPS completo, sem usuário, senha ou fragmento (#).' }
        elseif ($hash -and !$hashValid) { 'Copie os 64 caracteres do SHA-256, apenas números de 0 a 9 e letras de A a F.' }
        else { '' }
    $controls.RepairInputHint.Text = $hint
    $controls.RepairInputHint.Visibility = if ($hint) { 'Visible' } else { 'Collapsed' }
    $controls.RepairDownload.IsEnabled = $idle -and !$hasSource -and $imageMode -and $hashValid -and $null -ne $uri
    $controls.RepairImageForm.Visibility = if ($imageMode) { 'Visible' } else { 'Collapsed' }
    $controls.RepairUpdateHint.Visibility = if ($imageMode) { 'Collapsed' } else { 'Visible' }
    $controls.RepairAcquire.Visibility = if ($hasSource) { 'Collapsed' } else { 'Visible' }
    $controls.RepairSourceDetails.Visibility = if ($hasSource) { 'Visible' } else { 'Collapsed' }
    $controls.RepairDiscard.Visibility = if ($hasSource) { 'Visible' } else { 'Collapsed' }
    $controls.RepairEditions.Visibility = if ($hasSource) { 'Visible' } else { 'Collapsed' }
    $controls.RepairDiscard.IsEnabled = $idle
    $controls.RepairIndex.IsEnabled = $idle -and $hasSource -and $controls.RepairIndex.Items.Count -gt 0
    $selected = $controls.RepairIndex.SelectedItem
    $controls.RepairRun.IsEnabled = $idle -and (!$imageMode -or ($hasSource -and $selected -and $selected.Compatible))
    $downloading = (Test-PCRepairBusy) -and $panel.Mode -eq 'Download'
    $controls.RepairCancelDownload.Visibility = if ($downloading) { 'Visible' } else { 'Collapsed' }
    $controls.RepairCancelDownload.IsEnabled = $downloading -and !$panel.CancelRequested
    $controls.RepairProgress.Visibility = if (Test-PCRepairBusy) { 'Visible' } else { 'Collapsed' }
}

function Set-PCRepairFeedback([string]$Message, [bool]$Attention = $false) {
    $controls = $script:pcRepairPanel.Controls
    if ($controls.RepairNotice.PSObject.Methods['SetResourceReference']) {
        $brush = if ($Attention) { 'PCRepairWarning' } else { 'PCReading' }
        $controls.RepairNotice.SetResourceReference([Windows.Controls.Border]::BackgroundProperty, $brush)
    }
    $status = $controls.RepairFeedback
    $status.Text = $Message
    $status.BringIntoView()
}

function Confirm-PCRepairStep([string]$Title, [string]$Message) {
    $choice = [Windows.MessageBox]::Show($script:pcRepairPanel.Window, $Message, $Title, 'YesNo', 'Question', 'No')
    return $choice -eq 'Yes'
}

function Start-PCRepairStep([string]$Mode) {
    $panel = $script:pcRepairPanel
    $controls = $panel.Controls
    if ((Test-PCRepairBusy) -or (& $panel.IsMainBusy)) { return }
    $arguments = @{}
    $cancelFile = $null
    switch ($Mode) {
        'Requirements' {
            $status = 'Consultando a edição, versão, arquitetura e idiomas deste Windows…'
        }
        'Download' {
            $uri = Get-PCRepairFormUri $controls.RepairUri.Text
            $hash = $controls.RepairHash.Text.Trim()
            if ($panel.Source -or !$uri -or $hash -notmatch '\A[0-9a-fA-F]{64}\z') { return }
            $format = [string]$controls.RepairFormat.SelectedItem.Content
            $title = 'Baixar a imagem de reparo?'
            $initialHost = $uri.IdnHost
            if (!$uri.IsDefaultPort) { $initialHost += ":$($uri.Port)" }
            $message = "Endereço inicial: $initialHost. A hospedagem pode redirecionar o download para outro servidor HTTPS. O agente vai salvar a imagem $format no cache local e verificar o SHA-256 informado. O download consome dados e precisa de espaço para a imagem mais 2 GiB livres. Ao final, você poderá escolher uma edição da imagem."
            $cancelFile = Join-Path ([IO.Path]::GetTempPath()) ("PCEhance-cancel-{0:N}.tmp" -f [guid]::NewGuid())
            $arguments = @{ Uri = $uri.AbsoluteUri; Sha256 = $hash; Format = $format; CancelFile = $cancelFile }
            $status = 'Baixando e verificando a imagem. Isso pode levar vários minutos…'
        }
        'CheckHealth' {
            $title = 'Consultar a integridade do Windows?'
            $message = 'O DISM consultará os registros de corrupção da instalação atual. O Windows pode solicitar permissão de administrador. O resultado aparecerá neste painel.'
            $status = 'Aguardando a verificação rápida. Confira a solicitação de elevação do Windows.'
        }
        'ScanHealth' {
            $title = 'Fazer uma verificação completa?'
            $message = 'O DISM examinará o repositório de componentes com permissão de administrador. A verificação pode aumentar o uso de disco e levar vários minutos. O resultado aparecerá neste painel.'
            $status = 'Aguardando a verificação completa. Confira a solicitação de elevação do Windows.'
        }
        'WindowsUpdate' {
            $title = 'Reparar usando a fonte do Windows?'
            $message = 'O DISM poderá obter componentes pelo Windows Update conforme a política deste PC e alterar os arquivos da instalação atual. Salve seu trabalho e mantenha o computador ligado. O Windows solicitará elevação e poderá indicar a necessidade de reiniciar depois.'
            $status = 'Reparo solicitado. Confira a elevação do Windows e acompanhe a atividade neste painel.'
        }
        'Image' {
            $image = $controls.RepairIndex.SelectedItem
            if (!$panel.Source -or !$image -or !$image.Compatible) { return }
            $title = 'Reparar usando a imagem verificada?'
            $message = "Imagem $($panel.Source.Format). $($panel.SourceOrigin)`n$($image.Title)`nSHA-256: $($panel.Source.Sha256)`n`nO DISM usará a cópia local para reparar os componentes do Windows. Salve seu trabalho e mantenha o PC ligado. A operação exige elevação e pode levar vários minutos. Uma reinicialização poderá ser necessária depois."
            $arguments = @{ LiteralPath = $panel.Source.Path; Sha256 = $panel.Source.Sha256; Index = [int]$image.Index }
            $status = 'Revalidando a imagem e solicitando o reparo. Confira a elevação do Windows e acompanhe a atividade neste painel.'
        }
        default { throw 'Operação de manutenção desconhecida.' }
    }
    if ($Mode -ne 'Requirements' -and !(Confirm-PCRepairStep $title $message)) { return }
    try {
        $panel.Job = Start-Job -ErrorAction Stop -ArgumentList $panel.Root,$Mode,$arguments -ScriptBlock {
            param($root, $mode, $parameters)
            $ErrorActionPreference = 'Stop'
            Import-Module (Join-Path $root 'PCEhance.Reparo.psm1')
            if ($mode -eq 'Requirements') {
                Get-PCRepairRequirements
            } elseif ($mode -eq 'Download') {
                Import-Module (Join-Path $root 'PCEhance.Fonte.psm1')
                $source = Save-PCRepairSource @parameters
                # Keep the validated file available for disposal even if enumeration fails.
                $images = @()
                $problem = ''
                if (![IO.File]::Exists($parameters.CancelFile)) {
                    try { $images = @(Get-PCRepairImages -LiteralPath $source.Path) }
                    catch { $problem = $_.Exception.Message }
                }
                [pscustomobject]@{ Source = $source; Images = $images; Problem = $problem }
            } else {
                Invoke-PCWindowsRepair -Mode $mode @parameters
            }
        }
        $panel.Mode = $Mode
        $panel.Started = [Diagnostics.Stopwatch]::StartNew()
        if ($Mode -eq 'Download') { $panel.SourceOrigin = "Endereço inicial: $initialHost" }
        if ($Mode -eq 'Requirements') { $controls.RepairNeeds.Visibility = 'Collapsed' }
        $panel.CancelFile = $cancelFile
        $panel.CancelRequested = $false
        $controls.RepairProgress.IsIndeterminate = $true
        $controls.RepairProgress.Value = 0
        $panel.Timer.Start()
        Set-PCRepairFeedback $status
        Update-PCRepairControls
        & $panel.OnBusyChanged
    } catch {
        Set-PCRepairFeedback "Não foi possível iniciar a operação. $($_.Exception.Message)" $true
    }
}

function Show-PCRepairSource($Result) {
    $panel = $script:pcRepairPanel
    $controls = $panel.Controls
    $panel.Source = $Result.Source
    if (!$panel.Source -or !$panel.Source.Path) { throw 'O download terminou sem uma imagem disponível para inspeção.' }
    $controls.RepairIndex.Items.Clear()
    $controls.RepairUri.Clear()
    $controls.RepairSourceDetails.IsExpanded = $false
    if ($panel.Source.SourceHost) { $panel.SourceOrigin += "`nServidor final: $($panel.Source.SourceHost)" }
    $controls.RepairSourceInfo.Text = "$($panel.SourceOrigin)`nFormato: $($panel.Source.Format)`nSHA-256: $($panel.Source.Sha256)`nCópia local: $($panel.Source.Path)"
    foreach ($image in $Result.Images) {
        $available = [bool]$image.Compatible
        $label = if ($available) { 'compatível' } else { 'indisponível' }
        $displayName = ([string]$image.Name -replace '[\p{C}\s]+',' ').Trim()
        if (!$displayName) { $displayName = 'Edição sem nome' }
        if ($displayName.Length -gt 100) { $displayName = $displayName.Substring(0,100) + '…' }
        $title = "Índice $($image.Index) — $displayName ($label)"
        $languages = @($image.Languages | Select-Object -First 20 | ForEach-Object {
            $language = ([string]$_ -replace '[\p{C}\s]+',' ').Trim()
            if ($language.Length -le 32) { $language }
        })
        $description = "Arquitetura: $($image.Architecture). Versão: $($image.Version). Idiomas: $($languages -join ', '). $($image.Reason)"
        [void]$controls.RepairIndex.Items.Add([pscustomobject]@{
            Title = $title; Index = $image.Index; Compatible = $available; Details = $description
        })
    }
    $controls.RepairIndex.SelectedIndex = -1
    $compatible = @($Result.Images | Where-Object Compatible).Count -gt 0
    if ($Result.Problem) {
        $message = "A imagem foi baixada, mas a leitura das edições falhou. $($Result.Problem)"
    } elseif (!$compatible) {
        $message = 'Nenhuma edição pôde ser confirmada para este PC. Consulte os detalhes das edições ou descarte a cópia e use outra fonte.'
    } else {
        $message = 'Imagem verificada. Escolha uma edição compatível para revisar o reparo.'
    }
    $controls.RepairIndexHint.Text = $message
    Set-PCRepairFeedback $message ([bool]$Result.Problem -or !$compatible)
}

function Request-PCDownloadCancellation {
    $panel = $script:pcRepairPanel
    if (!(Test-PCRepairBusy) -or $panel.Mode -ne 'Download' -or $panel.CancelRequested) { return }
    try {
        # Use CreateNew so a name collision can never overwrite an existing file.
        $marker = [IO.File]::Open($panel.CancelFile, 'CreateNew', 'Write', 'Read')
        $marker.Dispose()
        $panel.CancelRequested = $true
        Set-PCRepairFeedback 'Cancelamento solicitado. Aguardando o servidor liberar a leitura e a remoção da cópia temporária…'
        Update-PCRepairControls
    } catch { Set-PCRepairFeedback 'Não foi possível sinalizar o cancelamento. Verifique o acesso à pasta temporária e tente novamente.' $true }
}

function Complete-PCRepairStep {
    $panel = $script:pcRepairPanel
    $job = $panel.Job
    if (!$job) { return }
    if ($job.State -notin 'Completed','Stopped','Failed') {
        if ($panel.Mode -in 'CheckHealth','ScanHealth','WindowsUpdate','Image' -and $panel.Started) {
            $panel.Controls.RepairFeedback.Text = ('Manutenção em andamento · {0} · aguardando o Windows. A porcentagem não está disponível.' -f $panel.Started.Elapsed.ToString('hh\:mm\:ss'))
        }
        if ($panel.Mode -eq 'Download' -and !$panel.CancelRequested -and $job.ChildJobs.Count) {
            $records = $job.ChildJobs[0].Progress
            if ($records.Count -gt 0) {
                $record = $records[$records.Count - 1]
                if ($record.Activity -eq 'Baixando a imagem do Windows') {
                    $progress = $panel.Controls.RepairProgress
                    $progress.IsIndeterminate = $record.PercentComplete -lt 0
                    if (!$progress.IsIndeterminate) { $progress.Value = $record.PercentComplete }
                    $panel.Controls.RepairFeedback.Text = if ($record.RecordType -eq 'Completed') {
                        'Transferência concluída. Conferindo a imagem e as edições…'
                    } else { "Baixando a imagem. $($record.StatusDescription)" }
                }
            }
        }
        return
    }
    $panel.Timer.Stop()
    try {
        # The tab already renders the worker's progress and warnings.
        $ProgressPreference = 'SilentlyContinue'
        $result = Receive-Job -Job $job -ErrorAction Stop -WarningAction SilentlyContinue
        if ($job.State -ne 'Completed' -or !$result) { throw 'O painel não recebeu o resultado desta operação.' }
        if ($panel.Mode -eq 'Requirements') {
            if (!$result.Edition -or !$result.Architecture -or !$result.Version -or !$result.Languages) { throw 'Os dados necessários para identificar uma imagem compatível estão incompletos.' }
            $needs = $panel.Controls.RepairNeeds
            $needs.Text = "Edição: $($result.Edition)  •  Arquitetura: $($result.Architecture)`nVersão com revisão: $($result.Version)  •  Idiomas instalados: $($result.Languages -join ', ')"
            $needs.Visibility = 'Visible'
            Set-PCRepairFeedback 'Requisitos consultados. Use esses dados ao escolher a imagem e confira os detalhes do índice após o download.'
        } elseif ($panel.Mode -eq 'Download' -and $panel.CancelRequested) {
            # A cancel click can arrive after the last network read.
            $panel.Source = $result.Source
            Clear-PCRepairSource
            Set-PCRepairFeedback 'Download cancelado. Você pode escolher outra imagem.'
        } elseif ($panel.Mode -eq 'Download') {
            Show-PCRepairSource $result
        } else {
            $message = [string]$result.Message
            if (!$message) { throw 'O DISM terminou sem informar um resultado legível.' }
            if ($result.RestartRequired -and $message -notmatch 'reinici') { $message += ' Salve o trabalho e reinicie o Windows quando puder.' }
            $attention = !$result.Success -or $result.RestartRequired -or $result.HealthState -in 'Repairable','NonRepairable'
            Set-PCRepairFeedback $message $attention
        }
    } catch {
        $reason = $_.Exception.Message
        if ($panel.CancelRequested -and $reason -like '*Download cancelado*') {
            Set-PCRepairFeedback 'Download cancelado. Você pode tentar novamente quando quiser.'
        } else { Set-PCRepairFeedback "A operação não foi concluída. $reason" $true }
    } finally {
        foreach ($notice in $job.ChildJobs[0].Warning) {
            if ($notice.Message) { $panel.Controls.RepairFeedback.Text += " $($notice.Message)" }
        }
        if ($panel.CancelRequested) {
            try { [IO.File]::Delete($panel.CancelFile) }
            catch { $panel.Controls.RepairFeedback.Text += ' O marcador de cancelamento permaneceu na pasta temporária.' }
        }
        $panel.CancelFile = $null
        $panel.CancelRequested = $false
        Remove-Job -Job $job -Force
        $panel.Job = $null
        $panel.Mode = ''
        Update-PCRepairControls
        & $panel.OnBusyChanged
    }
}

function Clear-PCRepairSource {
    $panel = $script:pcRepairPanel
    if ($panel.Source) {
        Import-Module (Join-Path $panel.Root 'PCEhance.Fonte.psm1') -ErrorAction Stop
        Remove-PCRepairSource -Path $panel.Source.Path -ErrorAction Stop
        $panel.Source = $null
        $panel.SourceOrigin = ''
        $panel.Controls.RepairSourceInfo.Text = ''
        $panel.Controls.RepairIndex.Items.Clear()
        $panel.Controls.RepairHash.Clear()
    }
}

function Initialize-PCRepairPanel {
    param(
        [Parameter(Mandatory)]$Window,
        [Parameter(Mandatory)]$Tabs,
        [scriptblock]$IsMainBusy = { $false },
        [scriptblock]$OnBusyChanged = {}
    )
    $reader = [System.Xml.XmlReader]::Create((Join-Path $PSScriptRoot 'Reparo.xaml'))
    try { $view = [Windows.Markup.XamlReader]::Load($reader) }
    finally { $reader.Dispose() }
    $controls = @{}
    foreach ($name in 'RepairCheck','RepairScan','RepairWindowsUpdate','RepairOnlineImage','RepairUpdateHint','RepairImageForm','RepairUri','RepairHash','RepairFormat','RepairDownload','RepairDiscard','RepairEditions','RepairIndex','RepairIndexHint','RepairRun','RepairFeedback','RepairProgress','RepairCancelDownload','RepairAcquire','RepairSourceDetails','RepairSourceInfo','RepairRequirements','RepairNeeds','RepairInputHint','RepairNotice') {
        $controls[$name] = $view.FindName($name)
    }
    if ([Windows.Automation.AutomationProperties].GetMethod('SetLiveSetting')) {
        [Windows.Automation.AutomationProperties]::SetLiveSetting($controls.RepairFeedback, 'Polite')
        [Windows.Automation.AutomationProperties]::SetLiveSetting($controls.RepairNeeds, 'Polite')
    }
    $timer = New-Object Windows.Threading.DispatcherTimer
    $timer.Interval = [TimeSpan]::FromMilliseconds(350)
    $script:pcRepairPanel = @{
        Root = $PSScriptRoot; Window = $Window; Controls = $controls; Timer = $timer
        Job = $null; Mode = ''; Source = $null; IsMainBusy = $IsMainBusy; OnBusyChanged = $OnBusyChanged
        CancelFile = $null; CancelRequested = $false; SourceOrigin = ''; Started = $null
    }
    $tab = New-Object Windows.Controls.TabItem
    $tab.Header = 'Reparo do _Windows'
    [Windows.Automation.AutomationProperties]::SetAutomationId($tab, 'RepairTab')
    $tab.Content = $view
    [void]$Tabs.Items.Add($tab)
    $timer.Add_Tick({ Complete-PCRepairStep })
    $controls.RepairCheck.Add_Click({ Start-PCRepairStep 'CheckHealth' })
    $controls.RepairScan.Add_Click({ Start-PCRepairStep 'ScanHealth' })
    $controls.RepairRequirements.Add_Click({ Start-PCRepairStep 'Requirements' })
    $controls.RepairCancelDownload.Add_Click({ Request-PCDownloadCancellation })
    $controls.RepairDownload.Add_Click({ Start-PCRepairStep 'Download' })
    $controls.RepairRun.Add_Click({
        if ($script:pcRepairPanel.Controls.RepairOnlineImage.IsChecked) { Start-PCRepairStep 'Image' }
        else { Start-PCRepairStep 'WindowsUpdate' }
    })
    $controls.RepairWindowsUpdate.Add_Checked({
        $c = $script:pcRepairPanel.Controls
        $c.RepairIndex.SelectedIndex = -1
        Update-PCRepairControls
    })
    $controls.RepairOnlineImage.Add_Checked({ Update-PCRepairControls })
    $controls.RepairUri.Add_TextChanged({ Update-PCRepairControls })
    $controls.RepairHash.Add_TextChanged({ Update-PCRepairControls })
    $controls.RepairIndex.Add_SelectionChanged({
        $c = $script:pcRepairPanel.Controls
        if ($c.RepairIndex.SelectedItem) { $c.RepairIndexHint.Text = $c.RepairIndex.SelectedItem.Details }
        elseif ($c.RepairIndex.Items.Count -gt 0) { $c.RepairIndexHint.Text = 'Selecione uma edição para verificar os detalhes.' }
        Update-PCRepairControls
    })
    $controls.RepairDiscard.Add_Click({
        if (!(Test-PCRepairBusy) -and (Confirm-PCRepairStep 'Descartar a cópia local?' 'Apenas o arquivo temporário baixado pelo agente será removido. Para usá-lo de novo, será preciso repetir o download.')) {
            try { Clear-PCRepairSource; Set-PCRepairFeedback 'Cópia local removida.' }
            catch { Set-PCRepairFeedback "Não foi possível remover a cópia local. $($_.Exception.Message)" $true }
            Update-PCRepairControls
        }
    })
    $Window.Add_Closing({
        param($sender, $eventArgs)
        if (Test-PCRepairBusy) {
            $eventArgs.Cancel = $true
            [void][Windows.MessageBox]::Show($sender, 'Aguarde o término da operação de manutenção antes de fechar o painel.', 'Operação em andamento')
        }
    })
    $Window.Add_Closed({
        $script:pcRepairPanel.Timer.Stop()
        try { Clear-PCRepairSource }
        catch {
            [void][Windows.MessageBox]::Show("A cópia temporária permanece em $($script:pcRepairPanel.Source.Path). $($_.Exception.Message)", 'Limpeza pendente')
        }
    })
    Update-PCRepairControls
}
