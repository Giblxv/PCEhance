#requires -Version 5.1
$ErrorActionPreference = 'Stop'
if ($env:OS -ne 'Windows_NT') { throw 'Abra o PCEhance em um computador com Windows.' }
Add-Type -AssemblyName PresentationFramework
$xmlReader = [System.Xml.XmlReader]::Create((Join-Path $PSScriptRoot 'Painel.xaml'))
try { $window = [Windows.Markup.XamlReader]::Load($xmlReader) }
finally { $xmlReader.Dispose() }
# The window Tag tracks the WPF high-contrast resource, including changes while open.
$themeChanged = [System.EventHandler]{
    param($sender, $eventArgs)
    $name = if ($sender.Tag -eq $true) { 'ContrastPalette' } else { 'StandardPalette' }
    $palettes = $sender.Resources.MergedDictionaries
    if ($palettes.Count) { $palettes[0] = $sender.Resources[$name] }
    else { $palettes.Add($sender.Resources[$name]) }
}
$themeChanged.Invoke($window, [EventArgs]::Empty)
# Respect Windows accessibility settings at startup. No idle animation loop.
if (![Windows.SystemParameters]::ClientAreaAnimation -or [Windows.SystemParameters]::HighContrast) {
    $window.Resources[[Windows.Controls.Button]] = $window.Resources['BaseButtonStyle']
}
$iconPath = Join-Path $PSScriptRoot 'PCEhance.ico'
if (Test-Path -LiteralPath $iconPath) {
    $window.Icon = [Windows.Media.Imaging.BitmapFrame]::Create([uri]$iconPath)
}
$themeProperty = [ComponentModel.DependencyPropertyDescriptor]::FromProperty([Windows.FrameworkElement]::TagProperty, [Windows.Window])
$themeProperty.AddValueChanged($window, $themeChanged)
$window.Add_Closed({ $themeProperty.RemoveValueChanged($window, $themeChanged) })
$ui = @{}
foreach ($name in 'Status','Refresh','ExportReport','LastScan','Progress','Tabs','Readings','Summary','SummaryHint','ActionsPanel','Notice','NoticeTitle','NoticeHint','NoticeDetails','WarningsPanel','NetworkTab','NetworkFacts','NetworkHint','NetworkMeasure','NetworkMeasurements','TrafficStatus','NetworkActions','NetworkHistory','NetworkUndo','Retry','FactFilter','FactsPanel','Measure','SampleStatus','SampleCpu','SampleMemory','Dll','Arch','ChooseExe','ArchHint','CheckDll') {
    $ui[$name] = $window.FindName($name)
}
# Older Windows 10 versions have WPF but do not expose UI Automation live regions.
if ([Windows.Automation.AutomationProperties].GetMethod('SetLiveSetting')) {
    foreach ($statusControl in $ui.Status, $ui.ArchHint, $ui.SampleStatus, $ui.TrafficStatus) {
        [Windows.Automation.AutomationProperties]::SetLiveSetting($statusControl, 'Polite')
    }
}
$modulePath = Join-Path $PSScriptRoot 'PCEhance.Core.psm1'
$architectureModule = Join-Path $PSScriptRoot 'PCEhance.Arquitetura.psm1'
. (Join-Path $PSScriptRoot 'Reparo.Painel.ps1')
$architectures = @('x86','x64','arm64')
$manualHint = 'Use a arquitetura indicada pelo fornecedor. Um aplicativo de 32 bits também funciona no Windows de 64 bits.'
$state = @{ Job = $null; Operation = ''; Criteria = @{}; Facts = @(); Fresh = $false; LastAction = ''; BeforeRepairStatus = $null; Changes = [ordered]@{}; Pending = $null; Traffic = @(); Report = $null; ReportTime = $null }
$timer = New-Object Windows.Threading.DispatcherTimer
$timer.Interval = [TimeSpan]::FromMilliseconds(250)
$filterTimer = New-Object Windows.Threading.DispatcherTimer
$filterTimer.Interval = [TimeSpan]::FromMilliseconds(180)

function Add-Text($Parent, [string]$Text, [int]$Size = 14, [bool]$Bold = $false) {
    $block = New-Object Windows.Controls.TextBlock
    $block.Text = $Text
    $block.FontSize = $Size
    if ($Bold) { $block.FontWeight = 'SemiBold' }
    $block.Margin = '0,0,0,5'
    [void]$Parent.Children.Add($block)
}

function Update-Controls {
    $repairBusy = Test-PCRepairBusy
    $idle = $null -eq $state.Job -and !$repairBusy
    if ($repairBusy -and $null -eq $state.BeforeRepairStatus) {
        $state.BeforeRepairStatus = $ui.Status.Text
        $ui.Status.Text = 'Acompanhe a operação na aba Reparo do Windows.'
    } elseif (!$repairBusy -and $null -ne $state.BeforeRepairStatus) {
        $ui.Status.Text = $state.BeforeRepairStatus
        $state.BeforeRepairStatus = $null
    }
    $ui.Refresh.IsEnabled = $idle
    $ui.ExportReport.IsEnabled = $idle -and $state.Fresh -and $null -ne $state.Report
    $ui.Measure.IsEnabled = $idle
    $ui.NetworkMeasure.IsEnabled = $idle
    $ui.NetworkUndo.IsEnabled = $idle
    $ui.Retry.IsEnabled = $idle
    $ui.ActionsPanel.IsEnabled = $idle -and $state.Fresh
    $ui.NetworkActions.IsEnabled = $ui.ActionsPanel.IsEnabled
    $ui.ChooseExe.IsEnabled = $idle
    $ui.Dll.IsEnabled = $idle
    $ui.Arch.IsEnabled = $idle
    $ui.CheckDll.IsEnabled = $idle -and $ui.Dll.SelectedIndex -ge 0 -and $ui.Arch.SelectedIndex -ge 0
    $ui.Progress.Visibility = if ($state.Job) { 'Visible' } else { 'Hidden' }
    Update-PCRepairControls
}

function Show-Components {
    $ui.FactsPanel.Children.Clear()
    $query = $ui.FactFilter.Text.Trim()
    $facts = $state.Facts
    if ($query) {
        $culture = [System.Globalization.CultureInfo]::GetCultureInfo('pt-BR')
        $options = [System.Globalization.CompareOptions]'IgnoreCase, IgnoreNonSpace'
        $facts = @($facts | Where-Object {
            $description = "$($_.Group) $($_.Label) $($_.Value)"
            $culture.CompareInfo.IndexOf($description, $query, $options) -ge 0
        })
    }
    if (!$facts) {
        $message = if ($query) { 'Nenhum resultado. Tente outro termo ou apague a busca para ver todos os componentes.' }
            else { 'Ainda não há dados disponíveis para exibir.' }
        Add-Text $ui.FactsPanel $message
        return
    }
    foreach ($section in ($facts | Group-Object Group)) {
        Add-Text $ui.FactsPanel $section.Name 18 $true
        foreach ($fact in $section.Group) {
            Add-Text $ui.FactsPanel "$($fact.Label): $($fact.Value)"
        }
        $separator = New-Object Windows.Controls.Separator
        $separator.Margin = '0,6,0,10'
        [void]$ui.FactsPanel.Children.Add($separator)
    }
}

function Show-ProcessSample($Sample) {
    if (!$Sample.PSObject.Properties['DurationSeconds']) { throw 'O Windows não retornou uma medição válida.' }
    $ui.SampleStatus.Text = ('Medição às {0} durante {1:N1} s. A memória residente pode incluir páginas compartilhadas.' -f (Get-Date -Format HH:mm:ss), $Sample.DurationSeconds)
    Add-Text $ui.SampleCpu 'Maior uso de CPU' 16 $true
    foreach ($row in $Sample.Cpu) {
        Add-Text $ui.SampleCpu ('{0} (PID {1}) · {2:N1}%' -f $row.Name, $row.Id, $row.Percent)
    }
    if (!@($Sample.Cpu).Count) { Add-Text $ui.SampleCpu 'Sem atividade mensurável nos processos acessíveis.' }
    Add-Text $ui.SampleMemory 'Memória ao fim da medição' 16 $true
    foreach ($row in $Sample.Memory) {
        Add-Text $ui.SampleMemory ('{0} (PID {1}) · {2:N0} MiB' -f $row.Name, $row.Id, $row.MiB)
    }
    if (!@($Sample.Memory).Count) { Add-Text $ui.SampleMemory 'Leituras de memória indisponíveis.' }
}

function Show-NetworkSample($Sample) {
    if (!$Sample.PSObject.Properties['Rows']) { throw 'A consulta não retornou dados sobre o tráfego.' }
    $notes = @($Sample.Warnings)
    if (@($Sample.Rows).Count -gt 0) {
        $clock = Get-Date -Format HH:mm:ss
        $rows = foreach ($r in $Sample.Rows) {
            [pscustomobject]@{
                Time = $clock; Name = $r.Name
                Receive = if ($null -eq $r.ReceiveMbps) { '—' } else { '{0:N2}' -f $r.ReceiveMbps }
                Send = if ($null -eq $r.SendMbps) { '—' } else { '{0:N2}' -f $r.SendMbps }
                Errors = if ($null -eq $r.Errors) { '—' } else { $r.Errors }
                Discards = if ($null -eq $r.Discards) { '—' } else { $r.Discards }
            }
        }
        $allRows = @($rows) + @($state.Traffic)
        $ui.NetworkMeasurements.ItemsSource = $allRows
        $ui.NetworkMeasurements.Visibility = 'Visible'
        $state.Traffic = @($rows)
        $status = "Medição das $clock em $('{0:N1}' -f $Sample.DurationSeconds) s. O traço indica contador indisponível."
    } else {
        $status = 'Nenhuma nova leitura válida. Verifique se o adaptador está conectado.'
    }
    $ui.TrafficStatus.Text = (@($status) + $notes) -join ' '
}

function Show-NetworkHistory {
    $ui.NetworkUndo.Children.Clear()
    foreach ($entry in $state.Changes.Values) {
        Add-Text $ui.NetworkUndo "$($entry.Time) • $($entry.Action.Title)" 15 $true
        Add-Text $ui.NetworkUndo $entry.Status
        if ($entry.Reversible) {
            $button = New-Object Windows.Controls.Button
            $button.Content = 'Desfazer ajuste…'
            $button.HorizontalAlignment = 'Left'
            $button.Tag = $entry
            $button.Add_Click({
                param($sender, $eventArgs)
                $entry = $sender.Tag
                $risk = if ($entry.Action.Id -like 'AtivarRSS-*') {
                    'Desativar o RSS pode reiniciar esta placa e interromper a conexão, inclusive uma sessão remota.'
                } else {
                    'O índice anterior será restaurado no plano original para uso na tomada. Terá efeito na próxima ativação desse plano.'
                }
                $answer = [Windows.MessageBox]::Show($window,"$($entry.Action.Title)`n`n$risk`n`nRestaurar o ajuste anterior?",'Confirmar reversão','YesNo','Warning','No')
                if ($answer -eq 'Yes') {
                    $state.Pending = $entry
                    Start-Operation 'Undo' $state.Criteria $entry.Action.Id
                }
            })
            [void]$ui.NetworkUndo.Children.Add($button)
        }
        if (!$entry.Restored) {
            $details = New-Object Windows.Controls.Expander
            $details.Header = 'Comando de reversão manual'
            $details.Content = New-UndoText $entry.Action.Undo
            [void]$ui.NetworkUndo.Children.Add($details)
        }
    }
    $ui.NetworkHistory.Visibility = 'Visible'
}

function Show-OperationError([string]$Detail) {
    if ($state.Operation -eq 'Sample') {
        $ui.SampleStatus.Text = "Não foi possível medir os processos. $Detail"
        $ui.Status.Text = 'Medição interrompida.'
    } elseif ($state.Operation -eq 'Traffic') {
        $ui.TrafficStatus.Text = "Não foi possível medir o tráfego. $Detail"
        $ui.Status.Text = 'Medição de rede interrompida.'
    } else {
        if ($state.Pending) {
            $state.Pending.Status = "Resultado não confirmado. $Detail"
            $state.Pending = $null
            Show-NetworkHistory
        }
        Show-Failure $Detail
    }
}

function Show-Notice([string]$Title, [string]$Hint, $Details) {
    $ui.NoticeTitle.Text = $Title
    $ui.NoticeHint.Text = $Hint
    $ui.NoticeDetails.IsExpanded = $false
    $ui.WarningsPanel.Children.Clear()
    foreach ($detail in $Details) { Add-Text $ui.WarningsPanel $detail }
    $ui.Notice.Visibility = 'Visible'
}

function New-UndoText([string]$Command) {
    $rollback = New-Object Windows.Controls.TextBox
    $rollback.IsReadOnly = $true
    $rollback.TextWrapping = 'Wrap'
    $rollback.Text = $Command
    [Windows.Automation.AutomationProperties]::SetName($rollback,'Comando para desfazer')
    return $rollback
}

function Add-ActionCard($Parent, $action) {
    $card = New-Object Windows.Controls.Border
    $card.SetResourceReference([Windows.Controls.Border]::BackgroundProperty, 'PCCard')
    $card.SetResourceReference([Windows.Controls.Border]::BorderBrushProperty, 'PCCardLine')
    $card.BorderThickness = '1'
    $card.CornerRadius = '6'
    $card.Padding = '14'
    $card.Margin = '0,0,0,10'
    $content = New-Object Windows.Controls.StackPanel
    $card.Child = $content
    Add-Text $content $action.Title 17 $true
    Add-Text $content $action.Reason
    Add-Text $content "Impacto: $($action.Risk)"
    if ($action.Undo) {
        $expand = New-Object Windows.Controls.Expander
        $expand.Header = 'Como desfazer'
        $expand.Margin = '0,4,0,2'
        $expand.Content = New-UndoText $action.Undo
        [void]$content.Children.Add($expand)
    }
    $button = New-Object Windows.Controls.Button
    $button.Content = 'Revisar ação…'
    [Windows.Automation.AutomationProperties]::SetName($button,"Revisar: $($action.Title)")
    $button.HorizontalAlignment = 'Left'
    $button.Margin = '0,6,0,0'
    $button.Tag = $action
    $button.Add_Click({
        param($sender, $eventArgs)
        $item = $sender.Tag
        $message = "$($item.Title)`n`n$($item.Reason)`n`nImpacto: $($item.Risk)`n`nAutoriza esta ação?"
        $answer = [Windows.MessageBox]::Show($window, $message, 'Confirmar mudança', 'YesNo', 'Warning', 'No')
        if ($answer -eq 'Yes') {
            if ($item.Undo) {
                $key = $item.Id -replace '^(WifiAC-.+)-[123]$', '$1'
                $entry = @{ Action = $item; Time = (Get-Date -Format HH:mm:ss); Status = 'Aguardando confirmação do Windows.'; Reversible = $false; Restored = $false }
                $state.Changes[$key] = $entry
                $state.Pending = $entry
                Show-NetworkHistory
            }
            Start-Operation 'Action' $state.Criteria $item.Id
        }
    })
    [void]$content.Children.Add($button)
    [void]$Parent.Children.Add($card)
}

function Show-Report($Report) {
    $ui.ActionsPanel.Children.Clear()
    $ui.Notice.Visibility = 'Collapsed'
    $ui.Readings.Children.Clear()
    $labels = @('Memória disponível', "Unidade $env:SystemDrive", 'Plano em uso')
    foreach ($label in $labels) {
        $reading = $Report.Facts | Where-Object Label -eq $label | Select-Object -First 1
        if (!$reading) { continue }
        $tile = New-Object Windows.Controls.Border
        $tile.Padding = '12,8'
        $tile.Margin = '0,0,8,6'
        $tile.SetResourceReference([Windows.Controls.Border]::BackgroundProperty, 'PCReading')
        $tile.CornerRadius = '4'
        $lines = New-Object Windows.Controls.StackPanel
        Add-Text $lines $reading.Label 13
        Add-Text $lines $reading.Value 15 $true
        $tile.Child = $lines
        [void]$ui.Readings.Children.Add($tile)
    }
    $count = @($Report.Actions).Count
    $ui.Summary.Text = switch ($count) {
        0 { 'Nenhuma mudança sugerida' }
        1 { 'Uma opção para revisar' }
        default { "$count opções para revisar" }
    }
    $ui.SummaryHint.Text = if ($count) { 'Leia o motivo e o impacto antes de decidir.' }
        else { 'Nenhuma ação aplicável foi identificada nas verificações concluídas.' }
    if ($state.Criteria.ContainsKey('DllAusente')) {
        foreach ($fact in $Report.Facts) {
            if ($fact.Label -eq 'Erro de DLL') {
                Add-Text $ui.ActionsPanel "Resultado para $($state.Criteria.DllAusente)" 17 $true
                Add-Text $ui.ActionsPanel $fact.Value
            }
        }
    }
    if (@($Report.Warnings).Count -gt 0) {
        if ($count -eq 0) { $ui.Summary.Text = 'Verificação parcial' }
        $hint = if ($Report.Warnings.Count -eq 1) { 'Há um aviso. Abra os detalhes para saber qual consulta precisa de atenção.' }
            else { "Há $($Report.Warnings.Count) avisos. Abra os detalhes para identificar as consultas afetadas." }
        Show-Notice 'Algumas verificações precisam de atenção' $hint $Report.Warnings
    }
    foreach ($action in $Report.Actions) { Add-ActionCard $ui.ActionsPanel $action }
    $ui.NetworkFacts.Children.Clear()
    $ui.NetworkActions.Children.Clear()
    foreach ($reading in $Report.Facts) {
        if ($reading.Group -eq 'Rede') { Add-Text $ui.NetworkFacts "$($reading.Label): $($reading.Value)" }
    }
    $netWarnings = @($Report.Warnings | Where-Object { $_ -like 'Rede:*' })
    foreach ($warning in $netWarnings) { Add-Text $ui.NetworkFacts $warning }
    $networkActions = @($Report.Actions | Where-Object { $_.Id -like 'AtivarRSS-*' -or $_.Id -like 'WifiAC-*' })
    $ui.NetworkHint.Text = if ($networkActions.Count) { 'Ajustes disponíveis para revisão' }
        elseif ($netWarnings.Count) { 'Os dados disponíveis não indicam um ajuste aplicável.' }
        else { 'Nenhum ajuste de rede indicado pelos critérios desta verificação.' }
    foreach ($action in $networkActions) { Add-ActionCard $ui.NetworkActions $action }
    $state.Facts = $Report.Facts
    $state.Report = $Report
    $state.ReportTime = [DateTimeOffset]::Now
    Show-Components
    $ui.LastScan.Text = "Última verificação às $(Get-Date -Format HH:mm:ss)"
    $state.Fresh = $true
}

function Show-Failure([string]$detail) {
    $state.Fresh = $false
    $ui.Status.Text = 'Operação interrompida. Você pode verificar novamente.'
    $ui.LastScan.Text = 'Novo diagnóstico pendente.'
    $ui.NetworkFacts.Children.Clear()
    $ui.NetworkActions.Children.Clear()
    $ui.NetworkHint.Text = 'O diagnóstico foi interrompido. Use Verificar novamente.'
    $ui.Summary.Text = 'É preciso verificar novamente'
    $ui.SummaryHint.Text = 'Repita o diagnóstico para obter recomendações atuais.'
    $state.Facts = @()
    $state.Report = $null
    $state.ReportTime = $null
    $ui.Readings.Children.Clear()
    $ui.ActionsPanel.Children.Clear()
    Show-Notice 'Operação interrompida' 'Consulte os detalhes ou tente ler os dados novamente.' @($detail)
    Show-Components
    $ui.Tabs.SelectedIndex = 0
}

function Start-Operation($Operation, [hashtable]$Criteria, [string]$Id = '') {
    if ($null -ne $state.Job -or (Test-PCRepairBusy)) { return }
    $state.Operation = $Operation
    if ($Operation -eq 'Traffic') {
        $ui.TrafficStatus.Text = 'Lendo os contadores dos adaptadores…'
    } elseif ($Operation -eq 'Sample') {
        $ui.SampleCpu.Children.Clear()
        $ui.SampleMemory.Children.Clear()
        $ui.SampleStatus.Text = 'Medindo o uso durante alguns segundos…'
    } else {
        $state.Fresh = $false
        $state.Criteria = $Criteria
        if ($ui.Tabs.SelectedItem -ne $ui.NetworkTab) { $ui.Tabs.SelectedIndex = 0 }
    }
    try {
        $state.Job = Start-Job -ErrorAction Stop -ArgumentList $modulePath,$Operation,$Criteria,$Id -ScriptBlock {
            param($module, $operation, $criteria, $id)
            $ErrorActionPreference = 'Stop'
            if ($operation -eq 'Traffic') {
                Import-Module (Join-Path (Split-Path -Parent $module) 'PCEhance.Trafego.psm1')
                Get-PCNetworkSample
                return
            }
            if ($operation -eq 'Undo') {
                $root = Split-Path -Parent $module
                if ($id -like 'AtivarRSS-*') {
                    Import-Module (Join-Path $root 'PCEhance.Rede.psm1')
                    Undo-PCNetworkAction -Id $id
                } elseif ($id -like 'WifiAC-*') {
                    Import-Module (Join-Path $root 'PCEhance.Wifi.psm1')
                    Undo-PCWifiAction -Id $id
                } else { throw 'Ajuste de rede desconhecido.' }
                return
            }
            if ($operation -eq 'Sample') {
                Import-Module (Join-Path (Split-Path -Parent $module) 'PCEhance.Desempenho.psm1')
                Get-PCPerformanceSample
                return
            }
            Import-Module -Name $module
            if ($operation -eq 'Action') { Invoke-PCAction -Id $id @criteria }
            else { Get-PCReport @criteria }
        }
        $ui.Status.Text = if ($Operation -eq 'Action') { 'Executando a ação autorizada…' }
            elseif ($Operation -eq 'Traffic') { 'Medindo tráfego local…' }
            elseif ($Operation -eq 'Undo') { 'Restaurando o ajuste de rede…' }
            elseif ($Operation -eq 'Sample') { 'Medindo CPU e memória dos processos…' }
            else { 'Verificando o computador…' }
        $timer.Start()
    } catch { Show-OperationError $_.Exception.Message }
    Update-Controls
}

$timer.Add_Tick({
    $job = $state.Job
    if (!$job -or $job.State -notin 'Completed','Failed','Stopped') { return }
    $timer.Stop()
    try {
        $result = Receive-Job -Job $job -ErrorAction Stop
        if ($job.State -ne 'Completed') { throw 'O diagnóstico ou a ação foi interrompido pelo Windows.' }
        if ($state.Operation -in 'Action','Undo') {
            if ($result -isnot [string] -or [string]::IsNullOrWhiteSpace($result)) {
                throw 'O Windows não retornou uma confirmação da operação.'
            }
            $state.LastAction = $result
            if ($state.Pending) {
                $state.Pending.Status = $state.LastAction
                $state.Pending.Reversible = $state.Operation -eq 'Action'
                $state.Pending.Restored = $state.Operation -eq 'Undo'
                $state.Pending = $null
                Show-NetworkHistory
            }
        } elseif ($state.Operation -eq 'Traffic') {
            Show-NetworkSample $result
            $ui.Status.Text = 'Consulta de tráfego concluída.'
        } elseif ($state.Operation -eq 'Sample') {
            Show-ProcessSample $result
            $ui.Status.Text = 'Medição de CPU e memória concluída.'
        } else {
            if (!$result -or !$result.PSObject.Properties['Actions']) { throw 'O diagnóstico não retornou um relatório válido.' }
            Show-Report $result
            $ui.Status.Text = if ($state.LastAction) { $state.LastAction } elseif (@($result.Warnings).Count -gt 0) { 'Verificação concluída com avisos.' } else { 'Verificação concluída.' }
            $state.LastAction = ''
        }
    } catch { Show-OperationError $_.Exception.Message; $state.Operation = ''; $state.LastAction = '' }
    finally {
        Remove-Job -Job $job -Force
        $state.Job = $null
        Update-Controls
    }
    if ($state.Operation -in 'Action','Undo') { Start-Operation 'Scan' $state.Criteria }
})
foreach ($file in 'msvcp140.dll','vcruntime140.dll','vcruntime140_1.dll') { [void]$ui.Dll.Items.Add($file) }
foreach ($architecture in '32 bits (x86)','64 bits (x64)','ARM64') { [void]$ui.Arch.Items.Add($architecture) }
$ui.Dll.Add_SelectionChanged({ Update-Controls })
$ui.ArchHint.Text = $manualHint
$ui.Arch.Add_SelectionChanged({ $ui.ArchHint.Text = $manualHint; Update-Controls })
$ui.ChooseExe.Add_Click({
    $picker = New-Object Microsoft.Win32.OpenFileDialog
    $picker.Title = 'Selecione o programa que mostrou o erro'
    $picker.Filter = 'Aplicativo do Windows (*.exe)|*.exe'
    if ($picker.ShowDialog($window) -ne $true) { return }
    try {
        Import-Module $architectureModule
        $architecture = Get-PCExecutableArchitecture -LiteralPath $picker.FileName
        $index = [array]::IndexOf($architectures, $architecture)
        if ($index -lt 0) { throw 'Consulte a arquitetura na documentação do aplicativo.' }
        $ui.Arch.SelectedIndex = $index
        $ui.ArchHint.Text = "Arquitetura identificada em $([IO.Path]::GetFileName($picker.FileName)): $architecture."
    } catch {
        $ui.Arch.SelectedIndex = -1
        $ui.ArchHint.Text = $_.Exception.Message
    }
    Update-Controls
})
$ui.Retry.Add_Click({ Start-Operation 'Scan' $state.Criteria })
$filterTimer.Add_Tick({ $filterTimer.Stop(); Show-Components })
$ui.FactFilter.Add_TextChanged({ $filterTimer.Stop(); $filterTimer.Start() })
$ui.ExportReport.Add_Click({
    if (!$state.Fresh -or !$state.Report -or $state.Job -or (Test-PCRepairBusy)) { return }
    $picker = New-Object Microsoft.Win32.SaveFileDialog
    $picker.Title = 'Salvar diagnóstico local (pode conter detalhes do seu PC)'
    $picker.Filter = 'Relatório JSON (*.json)|*.json'
    $picker.DefaultExt = '.json'
    $picker.AddExtension = $true
    $picker.OverwritePrompt = $true
    $picker.FileName = 'PCEhance-' + (Get-Date -Format 'yyyyMMdd-HHmmss') + '.json'
    if ($picker.ShowDialog($window) -ne $true) { return }
    try {
        $report = $state.Report
        $payload = [ordered]@{
            SchemaVersion = 1
            ProgramVersion = '1.1.0-preview'
            CapturedAt = $state.ReportTime.ToString('o')
            Partial = @($report.Warnings).Count -gt 0
            Facts = @($report.Facts | Select-Object Group,Label,Value)
            Recommendations = @($report.Actions | Select-Object Id,Title,Reason,Risk,Undo)
            Warnings = @($report.Warnings | ForEach-Object { [string]$_ })
        }
        $json = $payload | ConvertTo-Json -Depth 6
        [IO.File]::WriteAllText($picker.FileName, $json, [Text.UTF8Encoding]::new($true))
        $ui.Status.Text = 'Diagnóstico salvo localmente.'
    } catch {
        [void][Windows.MessageBox]::Show($window, $_.Exception.Message, 'Não foi possível salvar o diagnóstico', 'OK', 'Warning')
    }
})
$ui.NetworkMeasure.Add_Click({ Start-Operation 'Traffic' @{} })
$ui.Measure.Add_Click({ Start-Operation 'Sample' @{} })
$ui.Refresh.Add_Click({ Start-Operation 'Scan' @{} })
$ui.CheckDll.Add_Click({
    Start-Operation 'Scan' @{ DllAusente = [string]$ui.Dll.SelectedItem; ArquiteturaDoAplicativo = $architectures[$ui.Arch.SelectedIndex] }
})
Initialize-PCRepairPanel -Window $window -Tabs $ui.Tabs -IsMainBusy { $null -ne $state.Job } -OnBusyChanged { Update-Controls }
$window.Add_ContentRendered({ if (!$state.Operation) { Start-Operation 'Scan' @{} } })
$window.Add_Closing({
    param($sender, $eventArgs)
    if ($state.Job -and $state.Operation -in 'Action','Undo') {
        $eventArgs.Cancel = $true
        [void][Windows.MessageBox]::Show($window,'Aguarde o término da ação. Se houver um instalador aberto, conclua ou cancele por ele.','Ação em andamento')
    }
})
try { [void]$window.ShowDialog() }
finally {
    $timer.Stop()
    $filterTimer.Stop()
    if ($state.Job) { Remove-Job -Job $state.Job -Force }
}
