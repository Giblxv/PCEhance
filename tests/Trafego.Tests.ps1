#requires -Version 5.1
# Inventário e contadores simulados; este teste funciona sem interfaces de rede.
$ErrorActionPreference = 'Stop'
$module = Import-Module (Join-Path (Split-Path $PSScriptRoot -Parent) 'PCEhance.Trafego.psm1') -Force -PassThru
& $module {
    $id = '8c387a92-8284-45c2-a813-78fc149f4be9'
    $nic = [pscustomobject]@{
        InterfaceGuid=$id; InterfaceIndex=7; Name='A[*]'; InterfaceDescription='Dispositivo A'; PnPDeviceID='A'
    }
    $alternate = $nic.PSObject.Copy()
    $alternate.InterfaceGuid = '136fa4dc-c6c5-466f-9964-00012ac45bac'
    $script:inventory = @($nic)
    $script:verified = @($nic)
    $script:inventoryReads = 0
    $script:statReads = 0
    $script:sleeps = 0
    $script:counter = [pscustomobject]@{
        Name=$nic.Name; InterfaceDescription=$nic.InterfaceDescription; SupportedStatistics=0x8638
        ReceivedBytes=[uint64]9007199254740993; SentBytes=[uint64]15
        ReceivedPacketErrors=2; OutboundPacketErrors=3; ReceivedDiscardedPackets=7; OutboundDiscardedPackets=11
    }
    function Get-CimInstance($Namespace,$ClassName,$Property,$Filter,$ErrorAction,$ErrorVariable) {
        if ($Namespace -ne 'root/StandardCimv2' -or $args.Count) { throw 'A consulta deve ser local.' }
        if ($ClassName -eq 'MSFT_NetAdapter') {
            if ($Filter -ne 'HardwareInterface = TRUE AND Virtual = FALSE AND InterfaceOperationalStatus = 1') {
                throw 'A consulta deve selecionar somente interfaces físicas ativas.'
            }
            $script:inventoryReads++
            if ($script:inventoryReads % 2) { return $script:inventory } else { return $script:verified }
        }
        if ($ClassName -ne 'MSFT_NetAdapterStatisticsSettingData') { throw 'Consulta inesperada.' }
        $script:statReads++
        $script:counter
    }
    function Start-Sleep([int]$Seconds) {
        if ($Seconds -ne 3) { throw 'Intervalo de espera inesperado.' }
        $script:sleeps++
    }
    $warnings = [Collections.Generic.HashSet[string]]::new()
    $first = Read-TrafficSnapshot $warnings
    $script:counter.ReceivedBytes++
    $script:counter.SentBytes += 250000
    $script:counter.OutboundPacketErrors++
    $script:counter.ReceivedDiscardedPackets += 3
    $last = Read-TrafficSnapshot $warnings
    $rows = @(Compare-TrafficSamples $first.Rows $last.Rows 2.0 $warnings)
    if ($warnings.Count -or $rows.Count -ne 1 -or $rows[0].Id -cne $id -or $rows[0].Name -cne 'A[*]' -or
        $rows[0].ReceiveMbps -ne 0.000004 -or $rows[0].SendMbps -ne 1 -or $rows[0].Errors -ne 1 -or $rows[0].Discards -ne 3) {
        throw 'Falha na identidade, nas taxas decimais ou nas somas de erros e descartes.'
    }

    $script:counter.SupportedStatistics = 0x8238  # Sem o bit de erros de transmissão
    $script:counter.SentBytes = $null
    $partial = Read-TrafficSnapshot $warnings
    $row = Compare-TrafficSamples $first.Rows $partial.Rows 2.0 $warnings
    if (!$warnings.Count -or $null -ne $row.Errors -or $null -ne $row.SendMbps -or $row.Discards -ne 3 -or $row.ReceiveMbps -ne 0.000004) {
        throw 'Contadores ausentes ou não suportados devem afetar apenas a métrica que depende deles.'
    }

    $script:counter.ReceivedBytes = 0
    $reset = Read-TrafficSnapshot $warnings
    if (@(Compare-TrafficSamples $first.Rows $reset.Rows 2.0 $warnings).Count -or !($warnings -match 'reiniciaram')) {
        throw 'O intervalo que atravessa um reset deve ser recusado.'
    }
    $script:verified = @($alternate)
    if ((Read-TrafficSnapshot $warnings).Rows.Count) { throw 'Uma placa trocada durante a leitura foi aceita.' }
    $script:inventory = @($alternate)
    $other = Read-TrafficSnapshot $warnings
    if (@(Compare-TrafficSamples $first.Rows $other.Rows 2.0 $warnings).Count) { throw 'Nome reutilizado por uma nova placa.' }

    $otherId = $alternate.InterfaceGuid
    $mixedFirst = @{ $id = $first.Rows[$id]; $otherId = $other.Rows[$otherId] }
    $mixedLast = @{ $id = $reset.Rows[$id]; $otherId = $other.Rows[$otherId] }
    $retained = @(Compare-TrafficSamples $mixedFirst $mixedLast 2.0 $warnings)
    if ($retained.Count -ne 1 -or $retained[0].Id -ne $otherId) {
        throw 'Um reset em outra interface não deve apagar a placa com leitura válida.'
    }
    $script:verified = @($nic,$nic)
    $script:inventory = @($nic)
    if ((Read-TrafficSnapshot $warnings).Rows.Count) { throw 'A associação ambígua de GUID deve ser recusada.' }
    $script:inventory = $script:verified = @($nic)
    $script:counter.SupportedStatistics = 0x8638
    $script:counter.SentBytes = 0
    $result = Get-PCNetworkSample
    if ($result.Rows.Count -ne 1 -or $result.Warnings.Count -or $result.DurationSeconds -le 0 -or
        $result.Rows[0].SendMbps -ne 0 -or $script:sleeps -ne 1) { throw 'A medição completa deve preservar zeros conhecidos.' }
    $script:inventory = $script:verified = @()
    $result = Get-PCNetworkSample
    if ($result.Rows.Count -or !$result.Warnings.Count -or $script:sleeps -ne 1) { throw 'Inventário vazio deve ser informado.' }
}
'OK: taxas de tráfego, identidade física, precisão de 64 bits, reset, contadores parciais e inventário vazio.'
