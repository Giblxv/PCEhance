#requires -Version 5.1

# Estes dois blocos também são usados pelo processo elevado para revalidar a
# proposta. Nenhum nome de adaptador entra no texto de um comando.
$script:NetworkProcessorCount = [Environment]::ProcessorCount
$script:FindRss = {
    param($Adapter, $Settings)
    if (!$Adapter.Name -or !$Adapter.InterfaceDescription) { return }
    foreach ($setting in $Settings) {
        if ($setting.Name -eq $Adapter.Name -and $setting.InterfaceDescription -eq $Adapter.InterfaceDescription) { $setting }
    }
}

$script:CanSetRss = {
    param($Adapter, $Rss, [bool]$Enable, $ProcessorCount)
    $id = [guid]::Empty
    $kind = $Adapter.InterfaceType
    $medium = $Adapter.NdisPhysicalMedium
    if ($kind -is [enum]) { $kind = [int]$kind }
    if ($medium -is [enum]) { $medium = [int]$medium }
    $physicalEthernet = ($Adapter.HardwareInterface -is [bool] -and $Adapter.HardwareInterface -and
        $Adapter.Virtual -is [bool] -and !$Adapter.Virtual -and [string]$kind -eq '6' -and
        [string]$medium -in '802.3','14' -and
        [guid]::TryParse([string]$Adapter.InterfaceGuid, [ref]$id) -and $id -ne [guid]::Empty)
    if (!$physicalEthernet -or $Rss.Enabled -isnot [bool] -or $Rss.Enabled -eq $Enable) { return $false }
    # A reversão pode ser necessária justamente quando a placa perdeu a conexão.
    if (!$Enable) { return $true }
    [long]$queues = 0
    [long]$maxProcessors = 0
    return ([string]$Adapter.Status -eq 'Up' -and $ProcessorCount -ge 2 -and
        [long]::TryParse([string]$Rss.NumberOfReceiveQueues, [ref]$queues) -and $queues -ge 2 -and
        [long]::TryParse([string]$Rss.MaxProcessors, [ref]$maxProcessors) -and $maxProcessors -ge 2)
}

function Get-NetworkSystemDirectory {
    $windows = [Environment]::GetFolderPath([Environment+SpecialFolder]::Windows)
    $native = if ([Environment]::Is64BitOperatingSystem -and ![Environment]::Is64BitProcess) { 'Sysnative' } else { 'System32' }
    [IO.Path]::Combine($windows, $native)
}

function Import-PCNetAdapter {
    if ($env:OS -ne 'Windows_NT') { throw 'A consulta de rede requer Windows.' }
    $inbox = Join-Path (Get-NetworkSystemDirectory) 'WindowsPowerShell\v1.0\Modules\NetAdapter\NetAdapter.psd1'
    Import-Module -Name $inbox -ErrorAction Stop
}

function Get-PCNetworkReport {
    [CmdletBinding()]
    param()
    $ErrorActionPreference = 'Stop'
    $facts = [Collections.Generic.List[object]]::new()
    $actions = [Collections.Generic.List[object]]::new()
    $warnings = [Collections.Generic.List[string]]::new()
    try {
        Import-PCNetAdapter
        $adapters = @(NetAdapter\Get-NetAdapter -Physical)
        $settings = @()
        if ($adapters.Count) {
            try { $settings = @(NetAdapter\Get-NetAdapterRss) }
            catch { $warnings.Add('O Windows não forneceu as configurações RSS. A análise de rede ficou parcial.') }
        } else { $facts.Add([pscustomobject]@{ Group='Rede'; Label='Adaptadores físicos'; Value='Nenhum adaptador físico visível foi encontrado.' }) }
        foreach ($adapter in $adapters) {
            if ($adapter.Virtual -eq $true -or ($adapter.HardwareInterface -is [bool] -and !$adapter.HardwareInterface)) { continue }
            $name = [string]$adapter.Name -replace '[\p{Cc}\p{Cf}]',' '
            $state = switch ([string]$adapter.Status) {
                'Up' { 'Conectado' }
                'Disconnected' { 'Desconectado' }
                'Disabled' { 'Desativado' }
                default { [string]$adapter.Status }
            }
            $facts.Add([pscustomobject]@{ Group='Rede'; Label=$name; Value="$state • velocidade do link informada: $($adapter.LinkSpeed)" })
            $rss = @(& $script:FindRss $adapter $settings)
            $status = 'Sem informação do driver'
            if ($rss.Count -eq 1 -and $rss[0].Enabled -is [bool]) {
                $status = if ($rss[0].Enabled) { 'Ativado' } else { 'Desativado' }
                if ($rss[0].NumberOfReceiveQueues -gt 0) { $status += " • filas de recepção: $($rss[0].NumberOfReceiveQueues)" }
            }
            $facts.Add([pscustomobject]@{ Group='Rede'; Label="Distribuição de recepção (RSS) — $name"; Value=$status })
            if ($rss.Count -ne 1 -or !(& $script:CanSetRss $adapter $rss[0] $true $script:NetworkProcessorCount)) { continue }
            $guid = ([guid]$adapter.InterfaceGuid).ToString('D')
            # The recovery command only interpolates the validated GUID. Select the
            # RSS object by literal comparisons, even when the name contains '*'.
            $undo = '$n = Get-NetAdapter -Physical | Where-Object { [guid]$_.InterfaceGuid -eq [guid]''ADAPTER_GUID'' }; if (@($n).Count -eq 1) { Get-NetAdapterRss | Where-Object { $_.Name -eq $n.Name -and $_.InterfaceDescription -eq $n.InterfaceDescription } | Disable-NetAdapterRss -Confirm }'
            $undo = $undo.Replace('ADAPTER_GUID',$guid)
            $actions.Add([pscustomobject]@{
                Id = "AtivarRSS-$guid"
                Title = "Ativar a distribuição de recepção em $name"
                Reason = 'A Ethernet está conectada e oferece várias filas de recepção. O RSS pode distribuir entre processadores o trabalho de receber tráfego intenso.'
                Risk = 'O Windows pode reiniciar o adaptador e derrubar a conexão, inclusive uma sessão de acesso remoto. Faça a mudança com acesso local. Para desfazer, desative o RSS somente nesta placa.'
                Undo = "# Execute no PowerShell como administrador.`n$undo"
            })
        }
    } catch { $warnings.Add("Não foi possível concluir a consulta aos adaptadores físicos. $($_.Exception.Message)") }
    [pscustomobject]@{ Facts=$facts.ToArray(); Actions=$actions.ToArray(); Warnings=$warnings.ToArray() }
}

$script:ApplyRss = {
    param([guid]$Id, [bool]$Enable, [scriptblock]$FindRss, [scriptblock]$CanSetRss, [int]$ProcessorCount = [Environment]::ProcessorCount, [switch]$Commit)
    $adapters = @(NetAdapter\Get-NetAdapter -Physical | Where-Object { [guid]$_.InterfaceGuid -eq $Id })
    if ($adapters.Count -ne 1) { return 31 }
    $rss = @(& $FindRss $adapters[0] @(NetAdapter\Get-NetAdapterRss))
    if ($rss.Count -ne 1 -or !(& $CanSetRss $adapters[0] $rss[0] $Enable $ProcessorCount)) { return 31 }
    if (!$Commit) { return 0 }
    if ($Enable) {
        $null = NetAdapter\Enable-NetAdapterRss -InputObject $rss[0] -Confirm:$false -ErrorAction Stop
    } else {
        $null = NetAdapter\Disable-NetAdapterRss -InputObject $rss[0] -Confirm:$false -ErrorAction Stop
    }
    # Drivers may briefly disappear or still report their previous state while restarting.
    for ($attempt = 0; $attempt -lt 6; $attempt++) {
        if ($attempt) { Start-Sleep -Seconds 1 }
        try {
            $current = @(NetAdapter\Get-NetAdapter -Physical | Where-Object { [guid]$_.InterfaceGuid -eq $Id })
            if ($current.Count -ne 1) { continue }
            $after = @(& $FindRss $current[0] @(NetAdapter\Get-NetAdapterRss))
            if ($after.Count -eq 1 -and $after[0].Enabled -is [bool] -and $after[0].Enabled -eq $Enable) { return 0 }
        } catch { }
    }
    return 32
}

function Invoke-ElevatedRss([guid]$Id, [bool]$Enable) {
    $systemDir = Get-NetworkSystemDirectory
    $exe = [IO.Path]::Combine($systemDir, 'WindowsPowerShell', 'v1.0', 'powershell.exe')
    # Use only fixed code, the trusted Windows module and a canonical GUID in the
    # elevated session. Do not load scripts or modules from the checkout there.
    $child = @'
$ErrorActionPreference = 'Stop'
try {
    $env:PSModulePath = [IO.Path]::Combine($PSHOME, 'Modules')
    Microsoft.PowerShell.Core\Import-Module ([IO.Path]::Combine($PSHOME, 'Modules', 'NetAdapter', 'NetAdapter.psd1'))
    $find = { FIND_RSS }
    $can = { CAN_SET }
    $apply = { APPLY_RSS }
    exit (& $apply ([guid]'TARGET_GUID') REQUEST_STATE $find $can -Commit)
} catch { exit 33 }
'@
    $stateLiteral = if ($Enable) { '$true' } else { '$false' }
    $child = $child.Replace('REQUEST_STATE',$stateLiteral).Replace('FIND_RSS',$script:FindRss.ToString()).Replace('CAN_SET',$script:CanSetRss.ToString()).Replace('APPLY_RSS',$script:ApplyRss.ToString()).Replace('TARGET_GUID',$Id.ToString('D'))
    # UTF-16LE preserves the fixed multiline script through Windows argument parsing.
    $encoded = [Convert]::ToBase64String([Text.Encoding]::Unicode.GetBytes($child))
    $argsList = @('-NoProfile','-NoLogo','-NonInteractive','-EncodedCommand',$encoded)
    $process = Start-Process -FilePath $exe -ArgumentList $argsList -WorkingDirectory $systemDir -Verb RunAs -WindowStyle Hidden -Wait -PassThru -ErrorAction Stop
    try { $process.ExitCode } finally { $process.Dispose() }
}

function Set-PCNetworkAction([string]$Id, [bool]$Enable) {
    $ErrorActionPreference = 'Stop'
    if ($Id -notmatch '\AAtivarRSS-([0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12})\z') {
        throw 'Ação de rede desconhecida.'
    }
    $target = [guid]$Matches[1]
    Import-PCNetAdapter
    $check = & $script:ApplyRss $target $Enable $script:FindRss $script:CanSetRss $script:NetworkProcessorCount
    if ($check -ne 0) { throw 'A configuração de rede mudou ou não pôde ser confirmada. Verifique novamente.' }
    try { $result = Invoke-ElevatedRss $target $Enable }
    catch {
        if ($_.Exception.GetBaseException().NativeErrorCode -eq 1223) { throw 'Permissão do administrador cancelada. O RSS ficou como estava.' }
        throw 'Não foi possível iniciar a alteração de rede com a permissão necessária.'
    }
    switch ($result) {
        0 {
            if ($Enable) { return 'O driver confirmou a ativação do RSS. Confira a conexão de rede.' }
            return 'O driver confirmou a desativação do RSS. Confira a conexão de rede.'
        }
        31 { throw 'O adaptador deixou de atender aos requisitos antes da alteração.' }
        32 { throw 'O Windows recebeu a alteração, mas o driver ainda não confirmou o RSS. Confira a conexão e verifique novamente.' }
        default { throw 'O Windows não concluiu a operação de RSS. Consulte as configurações atuais do adaptador.' }
    }
}

function Invoke-PCNetworkAction {
    [CmdletBinding()]
    param([Parameter(Mandatory)][string]$Id)
    Set-PCNetworkAction $Id $true
}

function Undo-PCNetworkAction {
    [CmdletBinding()]
    param([Parameter(Mandatory)][string]$Id)
    Set-PCNetworkAction $Id $false
}

Export-ModuleMember -Function Get-PCNetworkReport,Invoke-PCNetworkAction,Undo-PCNetworkAction
