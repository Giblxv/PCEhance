#requires -Version 5.1
# Use -SimularFalhaParcial para testar avisos, busca, repetição e consentimento.
param([switch]$SimularFalhaParcial)
$ErrorActionPreference = 'Stop'
if ($env:OS -ne 'Windows_NT') { throw 'Este teste usa UI Automation do Windows.' }
Add-Type -AssemblyName UIAutomationClient, UIAutomationTypes
$control = [System.Windows.Automation.AutomationElement]
$scope = [System.Windows.Automation.TreeScope]::Descendants
$desktop = $control::RootElement
function Find-Control($Window, $Id) {
    $Window.FindFirst($scope, [System.Windows.Automation.PropertyCondition]::new($control::AutomationIdProperty, $Id))
}
function Find-Text($Window, $Name) {
    $Window.FindFirst($scope, [System.Windows.Automation.PropertyCondition]::new($control::NameProperty, $Name))
}
function Find-TestWindow($Title) {
    $condition = [System.Windows.Automation.AndCondition]::new(
        [System.Windows.Automation.PropertyCondition]::new($control::ProcessIdProperty, $process.Id),
        [System.Windows.Automation.PropertyCondition]::new($control::NameProperty, $Title)
    )
    $element = $desktop.FindFirst([System.Windows.Automation.TreeScope]::Children, $condition)
    if (!$element -and $window) { $element = $window.FindFirst($scope, $condition) }
    $element
}
function Wait-UI([string]$Description, [scriptblock]$Probe, [int]$Seconds = 15) {
    $clock = [Diagnostics.Stopwatch]::StartNew()
    do {
        if ($process.HasExited) { throw "O painel encerrou ($($process.ExitCode)) durante o teste: $Description." }
        try {
            $result = & $Probe
            if ($result) { return $result }
        } catch [System.Windows.Automation.ElementNotAvailableException] {
            # A janela pode atualizar a árvore enquanto o teste procura um controle.
        }
        Start-Sleep -Milliseconds 100
    } while ($clock.Elapsed.TotalSeconds -lt $Seconds)
    throw "Tempo esgotado ($Seconds s): $Description."
}
function Select-Tab($Name) {
    $tabs = Find-Control $window 'Tabs'
    $condition = [System.Windows.Automation.PropertyCondition]::new(
        $control::ControlTypeProperty, [System.Windows.Automation.ControlType]::TabItem
    )
    $tab = $tabs.FindAll($scope, $condition) | Where-Object { $_.Current.Name -like "*$Name*" } | Select-Object -First 1
    if (!$tab) { throw "Aba indisponível: $Name." }
    $tab.GetCurrentPattern([System.Windows.Automation.SelectionItemPattern]::Pattern).Select()
}

function Invoke-TestDialog($Button, [string]$Title, [string]$AnswerId) {
    # UI Automation pode aguardar o fechamento do diálogo modal ao invocar o botão.
    $click = [powershell]::Create()
    try {
        $null = $click.AddScript({
            param($Element)
            $Element.GetCurrentPattern([System.Windows.Automation.InvokePattern]::Pattern).Invoke()
        }).AddArgument($Button)
        $pending = $click.BeginInvoke()
        $dialog = Wait-UI "abrir $Title" { Find-TestWindow $Title }
        # IDYES (6) e IDNO (7) são independentes do idioma do Windows.
        $answer = Wait-UI "encontrar a resposta $AnswerId" { Find-Control $dialog $AnswerId }
        $answer.GetCurrentPattern([System.Windows.Automation.InvokePattern]::Pattern).Invoke()
        $null = Wait-UI "fechar $Title" { $pending.IsCompleted -and !(Find-TestWindow $Title) }
        $null = $click.EndInvoke($pending)
        if ($click.HadErrors) { throw ($click.Streams.Error | Out-String) }
    } finally { $click.Dispose() }
}

$root = Split-Path $PSScriptRoot -Parent
$panel = Join-Path $root 'Painel.ps1'
$fixture = $null
$process = $null
$window = $null
try {
    if ($SimularFalhaParcial) {
        $fixture = New-Item -ItemType Directory -Path (Join-Path ([IO.Path]::GetTempPath()) ([guid]::NewGuid()))
        foreach ($asset in 'Painel.ps1','Painel.xaml','Reparo.Painel.ps1','Reparo.xaml','PCEhance.Arquitetura.psm1','PCEhance.Desempenho.psm1') {
            Copy-Item -LiteralPath (Join-Path $root $asset) -Destination $fixture.FullName
        }
        $panel = Join-Path $fixture.FullName 'Painel.ps1'
        $fixtureModule = Join-Path $fixture.FullName 'PCEhance.Core.psm1'
        $inputFile = Join-Path $fixture.FullName 'relatorio.json'
        $report = @{
            Facts = @(
                @{ Group='Sistema'; Label='Windows'; Value='Exemplo' }
                @{ Group='Desempenho'; Label='Memória'; Value='8 GB' }
            )
            Actions = @(
                @{ Id='AbrirArmazenamento'; Title='Revisar espaço no disco'; Reason='Disco cheio'; Risk='Confira os arquivos.' }
                @{ Id='AtivarRSS-00000000-0000-0000-0000-000000000001'; Title='Testar ajuste de rede'; Reason='Simulação'; Risk='Teste isolado'; Undo='Reversão simulada' }
            )
            Warnings = @('Sensor indisponível durante a primeira consulta.')
        }
        $report | ConvertTo-Json -Depth 4 | Set-Content -LiteralPath $inputFile -Encoding UTF8
        @'
function Get-PCReport {
    Get-Content -Raw -Encoding UTF8 -LiteralPath (Join-Path $PSScriptRoot 'relatorio.json') | ConvertFrom-Json
}
function Invoke-PCAction([string]$Id) {
    if ($Id -ne 'AtivarRSS-00000000-0000-0000-0000-000000000001') { throw 'Ação inesperada no teste.' }
    Set-Content -LiteralPath (Join-Path $PSScriptRoot 'rss.txt') -Value $Id
    'RSS simulado ativado.'
}
'@ | Set-Content -LiteralPath $fixtureModule -Encoding UTF8
        @'
function Undo-PCNetworkAction([string]$Id) {
    $file = Join-Path $PSScriptRoot 'rss.txt'
    if ($Id -ne (Get-Content -LiteralPath $file -ErrorAction Stop)) { throw 'O teste tentou desfazer outro adaptador.' }
    Set-Content -LiteralPath $file -Value 'restaurado'
    'RSS simulado restaurado.'
}
'@ | Set-Content -LiteralPath (Join-Path $fixture.FullName 'PCEhance.Rede.psm1') -Encoding UTF8
        @'
function Get-PCNetworkSample {
    $number = [int](Get-Content -LiteralPath (Join-Path $PSScriptRoot 'leitura.txt') -ErrorAction Stop)
    $row = [pscustomobject]@{ Id=1; Name='Ethernet simulada'; ReceiveMbps=15; SendMbps=3; Errors=$number; Discards=0 }
    [pscustomobject]@{ Rows=@($row); Warnings=@(); DurationSeconds=3.0 }
}
'@ | Set-Content -LiteralPath (Join-Path $fixture.FullName 'PCEhance.Trafego.psm1') -Encoding UTF8
    }

    $engine = Join-Path $env:SystemRoot 'System32\WindowsPowerShell\v1.0\powershell.exe'
    $process = Start-Process $engine -ArgumentList "-NoProfile -STA -File `"$panel`"" -PassThru
    $window = Wait-UI 'abrir a janela do agente' { Find-TestWindow 'PCEhance • Diagnóstico do computador' } 60
    $null = Wait-UI 'concluir o primeiro diagnóstico' {
        $scan = Find-Control $window 'LastScan'
        $refresh = Find-Control $window 'Refresh'
        $scan -and $scan.Current.Name -like 'Última verificação*' -and $refresh -and $refresh.Current.IsEnabled
    } 120

    if ($SimularFalhaParcial) {
        $details = Wait-UI 'mostrar os detalhes do aviso' { Find-Control $window 'NoticeDetails' }
        $expander = $details.GetCurrentPattern([System.Windows.Automation.ExpandCollapsePattern]::Pattern)
        $expander.Expand()
        $null = Wait-UI 'mostrar a causa do aviso' { Find-Text $window $report.Warnings[0] }
        $expander.Collapse()

        $retry = Find-Control $window 'Retry'
        if (!$retry -or !$retry.Current.IsEnabled) { throw 'A opção de repetir está indisponível.' }
        $report.Warnings = @()
        $report | ConvertTo-Json -Depth 4 | Set-Content -LiteralPath $inputFile -Encoding UTF8
        $retry.GetCurrentPattern([System.Windows.Automation.InvokePattern]::Pattern).Invoke()
        $null = Wait-UI 'exibir o relatório recuperado' {
            $retry = Find-Control $window 'Retry'
            (Find-Control $window 'Status').Current.Name -eq 'Verificação concluída.' -and
                (Find-Control $window 'Refresh').Current.IsEnabled -and (!$retry -or $retry.Current.IsOffscreen)
        } 60

        $review = Wait-UI 'encontrar a proposta simulada' { Find-Text $window 'Revisar: Revisar espaço no disco' }
        Invoke-TestDialog $review 'Confirmar mudança' '7'
        Select-Tab 'Componentes'
        $search = Wait-UI 'abrir a busca por componentes' { Find-Control $window 'FactFilter' }
        $value = $search.GetCurrentPattern([System.Windows.Automation.ValuePattern]::Pattern)
        $value.SetValue('memoria')
        $null = Wait-UI 'filtrar com equivalência de acentos' {
            (Find-Text $window 'Memória: 8 GB') -and !(Find-Text $window 'Windows: Exemplo')
        }
        if ((Find-Control $window 'Status').Current.Name -ne 'Verificação concluída.' -or
            !(Find-Control $window 'Refresh').Current.IsEnabled) { throw 'A recusa iniciou uma operação inesperada.' }
        'OK: aviso, repetição, recusa de mudança e busca por componentes.'
    }

    $export = Wait-UI 'habilitar exportação do diagnóstico' {
        $control = Find-Control $window 'ExportReport'
        if ($control -and $control.Current.IsEnabled) { $control }
    }
    if (!$export) { throw 'O diagnóstico concluído deve permitir exportação.' }
    Select-Tab 'Componentes'
    $previousScan = (Find-Control $window 'LastScan').Current.Name
    $section = Wait-UI 'mostrar a seção de medição' { Find-Control $window 'PerformanceSection' }
    $section.GetCurrentPattern([System.Windows.Automation.ExpandCollapsePattern]::Pattern).Expand()
    $measure = Wait-UI 'encontrar o botão de medição' { Find-Control $window 'Measure' }
    $measure.GetCurrentPattern([System.Windows.Automation.InvokePattern]::Pattern).Invoke()
    $null = Wait-UI 'receber a medição de CPU e memória' {
        (Find-Control $window 'SampleStatus').Current.Name -like 'Medição às *' -and
            (Find-Control $window 'Measure').Current.IsEnabled -and
            (Find-Text $window 'Maior uso de CPU') -and (Find-Text $window 'Memória ao fim da medição')
    } 60
    $tabs = Find-Control $window 'Tabs'
    $selected = $tabs.GetCurrentPattern([System.Windows.Automation.SelectionPattern]::Pattern).GetCurrentSelection()
    if ($selected.Count -ne 1 -or $selected[0].Current.Name -notlike '*Componentes*' -or
        (Find-Control $window 'LastScan').Current.Name -cne $previousScan) {
        throw 'A medição mudou a aba selecionada ou substituiu o diagnóstico do computador.'
    }
    if ($SimularFalhaParcial) {
        if ($value.Current.Value -cne 'memoria' -or !(Find-Text $window 'Memória: 8 GB') -or
            (Find-Text $window 'Windows: Exemplo')) { throw 'A medição perdeu o filtro ou o inventário anterior.' }
        $value.SetValue('')
        $null = Wait-UI 'restaurar todos os componentes após medir' { Find-Text $window 'Windows: Exemplo' }
        Select-Tab 'Recomendações'
        $review = Wait-UI 'preservar a proposta após a medição' { Find-Text $window 'Revisar: Revisar espaço no disco' }
        if (!$review.Current.IsEnabled) { throw 'A medição invalidou a recomendação do diagnóstico.' }
    }
    'OK: medição dos processos concluída e diagnóstico preservado.'

    if ($SimularFalhaParcial) {
        $networkTab = Wait-UI 'encontrar a aba de rede' { Find-Control $window 'NetworkTab' }
        $networkTab.GetCurrentPattern([System.Windows.Automation.SelectionItemPattern]::Pattern).Select()
        $measureNetwork = Wait-UI 'encontrar a medição de rede' { Find-Control $window 'NetworkMeasure' }
        $history = Find-Control $window 'NetworkHistory'
        if (($history -and !$history.Current.IsOffscreen) -or (Find-Text $window 'Desfazer ajuste…')) {
            throw 'O painel ofereceu reversão antes de qualquer mudança na rede.'
        }
        foreach ($number in 1,2) {
            Set-Content -LiteralPath (Join-Path $fixture.FullName 'leitura.txt') -Value $number
            $measureNetwork.GetCurrentPattern([System.Windows.Automation.InvokePattern]::Pattern).Invoke()
            $grid = Wait-UI "mostrar $number medição(ões) de tráfego" {
                $table = Find-Control $window 'NetworkMeasurements'
                if ($table -and !$table.Current.IsOffscreen -and $measureNetwork.Current.IsEnabled) {
                    $pattern = $table.GetCurrentPattern([System.Windows.Automation.GridPattern]::Pattern)
                    if ($pattern.Current.RowCount -eq $number) { return $pattern }
                }
            } 60
            # A coluna Erros identifica cada amostra sem depender de hora ou formato decimal.
            for ($row = 0; $row -lt $number; $row++) {
                $cell = $grid.GetItem($row, 4)
                $cellValue = $cell.GetCurrentPattern([System.Windows.Automation.ValuePattern]::Pattern).Current.Value
                if ($cellValue -ne [string]($number - $row)) { throw 'As medições de rede estão incorretas ou fora de ordem.' }
            }
        }
        $change = Wait-UI 'abrir a proposta de rede simulada' { Find-Text $window 'Revisar: Testar ajuste de rede' }
        Invoke-TestDialog $change 'Confirmar mudança' '7'
        if ((Test-Path -LiteralPath (Join-Path $fixture.FullName 'rss.txt')) -or (Find-Text $window 'Desfazer ajuste…')) {
            throw 'Uma ação de rede recusada foi aplicada ou ofereceu reversão.'
        }
        Invoke-TestDialog $change 'Confirmar mudança' '6'
        $history = Wait-UI 'registrar o ajuste simulado confirmado' {
            if ((Find-Control $window 'Status').Current.Name -eq 'RSS simulado ativado.' -and
                (Find-Control $window 'Refresh').Current.IsEnabled) { Find-Control $window 'NetworkHistory' }
        } 60
        $history.GetCurrentPattern([System.Windows.Automation.ExpandCollapsePattern]::Pattern).Expand()
        $undo = Wait-UI 'oferecer reversão após aplicar o ajuste' { Find-Text $window 'Desfazer ajuste…' }
        Invoke-TestDialog $undo 'Confirmar reversão' '6'
        $null = Wait-UI 'registrar a reversão simulada' {
            (Find-Control $window 'Status').Current.Name -eq 'RSS simulado restaurado.' -and
                (Find-Control $window 'Refresh').Current.IsEnabled -and !(Find-Text $window 'Desfazer ajuste…')
        } 60
        if ((Get-Content -LiteralPath (Join-Path $fixture.FullName 'rss.txt')) -ne 'restaurado') { throw 'A reversão não atingiu o adaptador simulado.' }
        'OK: duas medições de rede, recusa, aplicação e reversão no adaptador simulado.'
    }

    Select-Tab 'DLL'
    $check = Wait-UI 'abrir a investigação de DLL' { Find-Control $window 'CheckDll' }
    if ($check.Current.IsEnabled) { throw 'A verificação de DLL deve aguardar o preenchimento dos campos.' }
    'OK: janela aberta, diagnóstico concluído e investigação de DLL exige seleção.'

    $repairTab = Wait-UI 'encontrar a aba de reparo' { Find-Control $window 'RepairTab' }
    $repairTab.GetCurrentPattern([System.Windows.Automation.SelectionItemPattern]::Pattern).Select()
    $imageMode = Wait-UI 'abrir as opções de fonte de reparo' { Find-Control $window 'RepairOnlineImage' }
    $radio = $imageMode.GetCurrentPattern([System.Windows.Automation.SelectionItemPattern]::Pattern)
    $radio.Select()
    $null = Wait-UI 'selecionar o modo de reparo com imagem' { $radio.Current.IsSelected }
    $repair = Wait-UI 'encontrar a ação de reparo' { Find-Control $window 'RepairRun' }
    $index = Find-Control $window 'RepairIndex'
    if ($repair.Current.IsEnabled -or ($index -and $index.Current.IsEnabled -and !$index.Current.IsOffscreen)) {
        throw 'Sem uma imagem verificada e um índice, o reparo com imagem deve estar desabilitado.'
    }
    $uri = Wait-UI 'mostrar o campo de endereço da imagem' { Find-Control $window 'RepairUri' }
    $hash = Find-Control $window 'RepairHash'
    $uri.GetCurrentPattern([System.Windows.Automation.ValuePattern]::Pattern).SetValue('https://example.invalid/instalacao.wim')
    $hash.GetCurrentPattern([System.Windows.Automation.ValuePattern]::Pattern).SetValue(('a' * 64))
    $null = Wait-UI 'validar o endereço e o SHA-256 digitados' { (Find-Control $window 'RepairDownload').Current.IsEnabled }
    if ($repair.Current.IsEnabled) { throw 'Preencher endereço e SHA-256 não basta para autorizar o reparo.' }
    'OK: aba de reparo acessível e operação com imagem bloqueada sem fonte e índice.'
} finally {
    if ($process -and !$process.HasExited) {
        if ($window) {
            try { $window.GetCurrentPattern([System.Windows.Automation.WindowPattern]::Pattern).Close() }
            catch [System.InvalidOperationException] { }
        }
        if (!$process.WaitForExit(5000)) {
            $process.Kill()
            if (!$process.WaitForExit(5000)) { throw 'O processo do teste não encerrou.' }
        }
    }
    if ($process) { $process.Dispose() }
    if ($fixture) { Remove-Item -LiteralPath $fixture.FullName -Recurse -Force }
}
