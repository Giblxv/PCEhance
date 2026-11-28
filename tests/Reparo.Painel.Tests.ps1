#requires -Version 5.1
# Testa o controlador da aba com controles em memória e módulos isolados no diretório temporário.
$ErrorActionPreference = 'Stop'
. (Join-Path (Split-Path $PSScriptRoot -Parent) 'Reparo.Painel.ps1')
$fixture = Join-Path ([IO.Path]::GetTempPath()) ("pcehance-repair-panel-{0:N}" -f [guid]::NewGuid())
[void][IO.Directory]::CreateDirectory($fixture)

function New-TestControl {
    $control = [pscustomobject]@{
        Text = ''; Value = 0; Background = $null; IsChecked = $false; IsEnabled = $false; IsIndeterminate = $true
        SelectedItem = $null; SelectedIndex = -1; IsExpanded = $false; Visibility = 'Visible'; Items = [Collections.ArrayList]::new()
    }
    $control | Add-Member ScriptMethod Clear { $this.Text = '' }
    $control | Add-Member ScriptMethod BringIntoView {}
    $control
}

# Replace only the confirmation dialog. Start-Job and its serialization are real.
function Confirm-PCRepairStep([string]$Title, [string]$Message) {
    if (!$Title -or !$Message) { throw 'A decisão precisa de um título e de uma descrição.' }
    $script:confirmations++
    return $script:accept
}

function Wait-TestRepairJob {
    if (!$script:pcRepairPanel.Job) { throw 'O job esperado não foi iniciado.' }
    if (!(Wait-Job -Job $script:pcRepairPanel.Job -Timeout 15)) { throw 'O job de teste excedeu o limite de tempo.' }
    Complete-PCRepairStep
    if (Test-PCRepairBusy) { throw 'O controlador não foi liberado no fim do job.' }
}

try {
    @'
function Save-PCRepairSource($Uri, $Sha256, $Format, $CancelFile) {
    if ($Uri -ne 'https://example.invalid/fixture.wim') { throw 'URI da simulação inesperada.' }
    if ([IO.File]::Exists($CancelFile)) { throw 'Download cancelado.' }
    $hold = Join-Path $PSScriptRoot 'em-transferencia'
    if ([IO.File]::Exists($hold)) {
        Write-Progress -Activity 'Baixando a imagem do Windows' -Status '4 MiB recebidos de 8 MiB' -PercentComplete 50
        while ([IO.File]::Exists($hold)) {
            if ([IO.File]::Exists($CancelFile)) { throw 'Download cancelado.' }
            Start-Sleep -Milliseconds 100
        }
    }
    $path = Join-Path $PSScriptRoot 'install.wim'
    [IO.File]::WriteAllText($path, 'fixture')
    [pscustomobject]@{ Path = $path; Directory = $PSScriptRoot; SourceHost = 'cdn.example.invalid'; Format = $Format; Sha256 = $Sha256 }
}
function Remove-PCRepairSource($Path) {
    if ($Path -ne (Join-Path $PSScriptRoot 'install.wim')) { throw 'Caminho de teste inesperado.' }
    [IO.File]::Delete($Path)
}
Export-ModuleMember -Function Save-PCRepairSource,Remove-PCRepairSource
'@ | Set-Content -LiteralPath (Join-Path $fixture 'PCEhance.Fonte.psm1') -Encoding UTF8
    @'
function Get-PCRepairRequirements {
    [pscustomobject]@{ Edition='Professional'; Architecture='x64'; Version=[version]'10.0.19045.5000'; Languages=@('pt-BR') }
}
function Get-PCRepairImages($LiteralPath) {
    foreach ($index in 1,2) {
        [pscustomobject]@{
            Index=$index; Name="Edição $index"; Architecture='x64'; Version='10.0'; Languages=@('pt-BR')
            Compatible=($index -eq 2); Reason='Metadados de teste.'
        }
    }
}
function Invoke-PCWindowsRepair($Mode, $LiteralPath, $Index, $Sha256) {
    if ($Mode -ne 'Image' -or $Index -ne 2 -or $Sha256 -ne ('a' * 64) -or ![IO.File]::Exists($LiteralPath)) {
        throw 'Os parâmetros da edição selecionada não chegaram ao worker.'
    }
    [pscustomobject]@{ Success=$true; RestartRequired=$true; Message='Resultado simulado.'; ExitCode=3010 }
}
Export-ModuleMember -Function Get-PCRepairImages,Invoke-PCWindowsRepair,Get-PCRepairRequirements
'@ | Set-Content -LiteralPath (Join-Path $fixture 'PCEhance.Reparo.psm1') -Encoding UTF8

    $controls = @{}
    foreach ($name in 'RepairCheck','RepairScan','RepairWindowsUpdate','RepairOnlineImage','RepairUpdateHint','RepairImageForm','RepairUri','RepairHash','RepairFormat','RepairDownload','RepairDiscard','RepairEditions','RepairIndex','RepairIndexHint','RepairRun','RepairFeedback','RepairProgress','RepairCancelDownload','RepairAcquire','RepairSourceDetails','RepairSourceInfo','RepairRequirements','RepairNeeds','RepairInputHint','RepairNotice') {
        $controls[$name] = New-TestControl
    }
    $timer = New-Object PSObject
    $timer | Add-Member ScriptMethod Start {}
    $timer | Add-Member ScriptMethod Stop {}
    $script:mainBusy = $false
    $script:confirmations = 0
    $script:accept = $false
    $script:pcRepairPanel = @{
        Root = $fixture; Controls = $controls; Timer = $timer; Source = $null; Job = $null
        Mode = ''; IsMainBusy = { $script:mainBusy }; OnBusyChanged = {}
        CancelFile = $null; CancelRequested = $false
    }
    $controls.RepairOnlineImage.IsChecked = $true
    $controls.RepairFormat.SelectedItem = [pscustomobject]@{ Content = 'WIM' }
    $controls.RepairHash.Text = 'a' * 64
    foreach ($bad in 'http://example.invalid/i.wim','https://a:b@example.invalid/i.wim','texto') {
        $controls.RepairUri.Text = $bad
        Update-PCRepairControls
        if ($controls.RepairDownload.IsEnabled -or $controls.RepairInputHint.Text -notlike '*HTTPS*') { throw 'Endereço inválido precisa de uma orientação antes do download.' }
    }
    Start-PCRepairStep 'Requirements'
    Wait-TestRepairJob
    if ($script:confirmations -ne 0 -or $controls.RepairNeeds.Text -notlike '*Professional*x64*10.0.19045.5000*pt-BR*') {
        throw 'A consulta local precisa mostrar edição, arquitetura, revisão e idiomas antes do download.'
    }
    $controls.RepairUri.Text = 'https://example.invalid/fixture.wim'
    Update-PCRepairControls
    if (!$controls.RepairDownload.IsEnabled -or $controls.RepairRun.IsEnabled) { throw 'Os dados do download habilitaram o reparo prematuramente.' }
    Start-PCRepairStep 'Download'
    if ($script:confirmations -ne 1 -or (Test-PCRepairBusy)) { throw 'Recusar a confirmação iniciou um job.' }
    $script:accept = $true
    $script:mainBusy = $true
    Start-PCRepairStep 'Download'
    if ($script:confirmations -ne 1 -or (Test-PCRepairBusy)) { throw 'Uma operação concorrente foi permitida.' }
    $script:mainBusy = $false
    $hold = Join-Path $fixture 'em-transferencia'
    [IO.File]::WriteAllText($hold, '')
    Start-PCRepairStep 'Download'
    $limit = [datetime]::UtcNow.AddSeconds(15)
    do {
        Start-Sleep -Milliseconds 100
        Complete-PCRepairStep
        $shown = $controls.RepairFeedback.Text -like '*4 MiB recebidos*' -and $controls.RepairProgress.Value -eq 50
    } until ($shown -or [datetime]::UtcNow -gt $limit)
    if (!$shown) { throw 'O progresso da transferência não apareceu no painel.' }
    Request-PCDownloadCancellation
    Wait-TestRepairJob
    if ($script:pcRepairPanel.Source -or $controls.RepairFeedback.Text -notlike 'Download cancelado*') {
        throw 'Cancelar durante a transferência precisa encerrar o job e exibir o resultado.'
    }
    [IO.File]::Delete($hold)
    Start-PCRepairStep 'Download'
    Wait-TestRepairJob
    if ($controls.RepairSourceInfo.Text -notlike '*Endereço inicial: example.invalid*Servidor final: cdn.example.invalid*') {
        throw 'Os endereços inicial e final precisam identificar o redirecionamento.'
    }
    if ($controls.RepairIndex.Items.Count -ne 2 -or $controls.RepairRun.IsEnabled) {
        throw 'Uma imagem verificada deve aguardar a escolha explícita de edição.'
    }
    $controls.RepairIndex.SelectedItem = $controls.RepairIndex.Items[0]
    Update-PCRepairControls
    if ($controls.RepairRun.IsEnabled) { throw 'Uma edição incompatível habilitou o reparo.' }
    $controls.RepairIndex.SelectedItem = $controls.RepairIndex.Items[1]
    Update-PCRepairControls
    if (!$controls.RepairRun.IsEnabled) { throw 'A edição compatível ficou indisponível.' }
    Start-PCRepairStep 'Image'
    Wait-TestRepairJob
    if ($controls.RepairFeedback.Text -notlike '*Resultado simulado*reinicie*') { throw 'O resultado e o pedido de reinício precisam ficar visíveis.' }
    Clear-PCRepairSource
    # Cover cancellation after the download has completed but before the UI accepts the result.
    $controls.RepairUri.Text = 'https://example.invalid/fixture.wim'
    $controls.RepairHash.Text = 'a' * 64
    Start-PCRepairStep 'Download'
    if (!(Wait-Job -Job $script:pcRepairPanel.Job -Timeout 15)) { throw 'Tempo excedido no cenário de cancelamento.' }
    Request-PCDownloadCancellation
    $marker = $script:pcRepairPanel.CancelFile
    if (![IO.File]::Exists($marker)) { throw 'O marcador de cancelamento não foi criado.' }
    Wait-TestRepairJob
    if ($script:pcRepairPanel.Source -or [IO.File]::Exists($marker) -or [IO.File]::Exists((Join-Path $fixture 'install.wim'))) {
        throw 'Uma fonte cancelada ou seu marcador permaneceu em uso.'
    }
    'OK: requisitos locais, endereços, consentimento, exclusão mútua, escolha de índice, job de reparo simulado, progresso do download e cancelamento durante e após a transferência.'
} finally {
    if ($script:pcRepairPanel -and $script:pcRepairPanel.Job) { Remove-Job $script:pcRepairPanel.Job -Force }
    $loaded = Get-Module -Name PCEhance.Fonte | Where-Object ModuleBase -eq $fixture
    if ($loaded) { Remove-Module $loaded }
    Remove-Item -LiteralPath $fixture -Recurse -Force
}
