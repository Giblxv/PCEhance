#requires -Version 5.1
# Execute em uma nova sessão. As funções locais abaixo simulam todos os cmdlets NetAdapter.
$ErrorActionPreference = 'Stop'
$module = Import-Module (Join-Path (Split-Path $PSScriptRoot -Parent) 'PCEhance.Rede.psm1') -Force -PassThru
& $module {
    $script:NetworkProcessorCount = 4
    $guid = [guid]'813cc330-eef2-40b6-9ad6-ba43aaa3bf18'
    $script:nic = [pscustomobject]@{
        Name='Ethernet [filial]* ''$()'; InterfaceDescription='Driver de teste'; InterfaceGuid=$guid
        HardwareInterface=$true; Virtual=$false; InterfaceType=6; NdisPhysicalMedium=14; Status='Up'; LinkSpeed='1 Gbps'
    }
    $script:setting = [pscustomobject]@{
        Name=$nic.Name; InterfaceDescription=$nic.InterfaceDescription; Enabled=$false; NumberOfReceiveQueues=4; MaxProcessors=4
    }
    $script:other = [pscustomobject]@{
        Name='Ethernet f'; InterfaceDescription=$nic.InterfaceDescription; Enabled=$false; NumberOfReceiveQueues=4; MaxProcessors=4
    }
    $script:settings = @($script:other,$script:setting)
    $script:calls = 0
    function Import-PCNetAdapter { }
    function NetAdapter\Get-NetAdapter([switch]$Physical) {
        if (!$Physical -or $args.Count) { throw 'Consulta fora de escopo.' }
        $script:nic
    }
    function NetAdapter\Get-NetAdapterRss { $script:settings }
    function NetAdapter\Enable-NetAdapterRss($InputObject,$Confirm,$ErrorAction) {
        if (![object]::ReferenceEquals($InputObject, $script:setting) -or $Confirm -ne $false -or $args.Count) {
            throw 'Alteração fora de escopo.'
        }
        $script:calls++
        $script:setting.Enabled = $true
    }
    $script:undone = 0
    $script:driverIgnoresDisable = $false
    $script:delays = 0
    function Start-Sleep($Seconds) { $script:delays++ }
    function NetAdapter\Disable-NetAdapterRss($InputObject,$Confirm,$ErrorAction) {
        if (![object]::ReferenceEquals($InputObject,$script:setting) -or $Confirm -ne $false -or $args.Count) {
            throw 'Reversão fora de escopo.'
        }
        $script:undone++
        if (!$script:driverIgnoresDisable) { $script:setting.Enabled = $false }
    }
    if ((Get-Command 'NetAdapter\Disable-NetAdapterRss').Name -cne 'NetAdapter\Disable-NetAdapterRss') { throw 'Simulação de reversão indisponível.' }
    if ((Get-Command 'NetAdapter\Enable-NetAdapterRss').Name -cne 'NetAdapter\Enable-NetAdapterRss') {
        throw 'A simulação de alteração precisa estar ativa para este teste.'
    }
    $report = Get-PCNetworkReport
    $id = "AtivarRSS-$guid"
    if ($report.Facts.Count -ne 2 -or $report.Warnings.Count -ne 0 -or $report.Actions.Id -ne $id -or $report.Actions.Count -ne 1) {
        throw 'Apenas uma ação e as leituras de rede eram esperadas.'
    }
    $action = $report.Actions[0]
    if ($action.Risk -notmatch 'remoto' -or $action.Undo -notmatch 'Disable-NetAdapterRss' -or $action.Undo.Contains($nic.Name)) { throw 'Reversão ou aviso de interrupção inválidos.' }
    foreach ($condition in @(
        @('Virtual',$true), @('HardwareInterface',$false), @('Status','Disconnected'),
        @('InterfaceType',71), @('NdisPhysicalMedium',9), @('InterfaceGuid',[guid]::Empty)
    )) {
        $property = $condition[0]
        $old = $nic.$property
        $nic.$property = $condition[1]
        if ((Get-PCNetworkReport).Actions.Count) { throw "Adaptador inelegível: $property" }
        $nic.$property = $old
    }
    foreach ($condition in @(@('Enabled',$true), @('Enabled',$null), @('Enabled','False'), @('NumberOfReceiveQueues',1), @('NumberOfReceiveQueues','Unknown'), @('MaxProcessors',1))) {
        $property = $condition[0]
        $old = $setting.$property
        $setting.$property = $condition[1]
        if ((Get-PCNetworkReport).Actions.Count) { throw "Configuração RSS inelegível: $property" }
        $setting.$property = $old
    }
    if (& $script:CanSetRss $nic $setting $true 1) { throw 'CPU única não deve gerar proposta de RSS.' }
    $script:settings = @($other)
    if ((Get-PCNetworkReport).Actions.Count) { throw 'O nome de interface foi interpretado como um padrão.' }
    $script:settings = @($setting,$setting)
    if ((Get-PCNetworkReport).Actions.Count) { throw 'Correspondência ambígua de RSS.' }
    $script:settings = @($other,$setting)

    # Exercise the exact scriptblock sent through UAC, with fixed mock commands.
    $nic.Status = 'Down'
    $rc = & $script:ApplyRss $guid $true $script:FindRss $script:CanSetRss 4 -Commit
    if ($rc -ne 31 -or $calls -ne 0) { throw 'Ação obsoleta aplicada.' }
    $nic.Status = 'Up'
    $rc = & $script:ApplyRss $guid $true $script:FindRss $script:CanSetRss 4 -Commit
    if ($rc -ne 0 -or $calls -ne 1 -or $other.Enabled) { throw 'Configuração final incorreta.' }

    $nic.Virtual = $true
    $rc = & $script:ApplyRss $guid $false $script:FindRss $script:CanSetRss 4 -Commit
    if ($rc -ne 31 -or $undone) { throw 'Reversão em adaptador virtual.' }
    $nic.Virtual = $false
    $nic.Status = 'Disconnected'
    $rc = & $script:ApplyRss $guid $false $script:FindRss $script:CanSetRss 4
    if ($rc -ne 0 -or $undone -or !$setting.Enabled) { throw 'A verificação de reversão deve apenas ler o estado.' }
    $rc = & $script:ApplyRss $guid $false $script:FindRss $script:CanSetRss 4 -Commit
    if ($rc -ne 0 -or $undone -ne 1 -or $setting.Enabled) { throw 'O driver não registrou a reversão autorizada.' }
    $rc = & $script:ApplyRss $guid $false $script:FindRss $script:CanSetRss 4 -Commit
    if ($rc -ne 31 -or $undone -ne 1) { throw 'Reversão obsoleta aplicada.' }
    $setting.Enabled = $true
    $script:driverIgnoresDisable = $true
    $rc = & $script:ApplyRss $guid $false $script:FindRss $script:CanSetRss 4 -Commit
    if ($rc -ne 32 -or $delays -ne 5 -or !$setting.Enabled) { throw 'O driver não confirmou a reversão e o agente relatou sucesso.' }
    $script:driverIgnoresDisable = $false
    $nic.Status = 'Up'

    # Inspect the actual launch envelope without creating an elevated process.
    function Get-NetworkSystemDirectory { [IO.Path]::GetTempPath() }
    function Start-Process($FilePath,$ArgumentList,$WorkingDirectory,$Verb,$WindowStyle,[switch]$Wait,[switch]$PassThru,$ErrorAction) {
        if ($Verb -ne 'RunAs' -or $WindowStyle -ne 'Hidden' -or $ArgumentList[-2] -ne '-EncodedCommand' -or !$Wait) { throw 'Inicialização inesperada.' }
        $script:child = [Text.Encoding]::Unicode.GetString([Convert]::FromBase64String($ArgumentList[-1]))
        $dummy = [pscustomobject]@{ ExitCode=0 }
        $dummy | Add-Member ScriptMethod Dispose { }
        $dummy
    }
    $setting.Enabled = $false
    $result = Invoke-PCNetworkAction $id
    if ($result -notmatch 'confirmou' -or !$child.Contains($guid.ToString('D')) -or $child.Contains($nic.Name) -or $child.Contains($nic.InterfaceDescription)) { throw 'Dados não autorizados chegaram à elevação.' }
    $null = [scriptblock]::Create($child)
    $setting.Enabled = $true
    $undoneResult = Undo-PCNetworkAction $id
    if ($undoneResult -notmatch 'desativação' -or !$child.Contains('$false $find $can -Commit') -or $child.Contains($nic.Name)) {
        throw 'Operação de reversão incorreta na elevação.'
    }
    $setting.Enabled = $false
    $script:child = ''
    try { $null = Undo-PCNetworkAction $id; throw 'Reversão indevida.' }
    catch { if ($_.Exception.Message -notmatch 'mudou') { throw } }
    if ($script:child) { throw 'Reversão obsoleta chegou à elevação.' }
    $setting.Enabled = $true
    foreach ($invalid in @($id, ($id + ';invalid'))) {
        $script:child = ''
        try { $null = Invoke-PCNetworkAction $invalid; throw 'Não houve recusa.' }
        catch { if ($_.Exception.Message -notmatch 'mudou|desconhecida') { throw } }
        if ($script:child) { throw 'O processo elevado foi chamado para ação inválida.' }
    }
}
'Verificações simuladas de elegibilidade, confirmação do estado, escopo literal e elevação concluídas.'
