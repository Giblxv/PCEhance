#requires -Version 5.1

# Bits de SupportedStatistics (NDIS_STATISTICS_INFO, ntddndis.h).
$script:TrafficFlags = @{
    ReceivedBytes = 0x0008; SentBytes = 0x0200
    ReceivedPacketErrors = 0x0020; OutboundPacketErrors = 0x0400
    ReceivedDiscardedPackets = 0x0010; OutboundDiscardedPackets = 0x8000
}

function Get-ActiveTrafficAdapters {
    $properties = 'Name','InterfaceGuid','InterfaceDescription','InterfaceIndex','PnPDeviceID'
    Get-CimInstance -Namespace root/StandardCimv2 -ClassName MSFT_NetAdapter -Property $properties -Filter (
        'HardwareInterface = TRUE AND Virtual = FALSE AND InterfaceOperationalStatus = 1'
    ) -ErrorAction Stop
}

function Read-TrafficSnapshot($Warnings) {
    $rows = @{}
    $before = @(Get-ActiveTrafficAdapters)
    $stamp = [Diagnostics.Stopwatch]::GetTimestamp()
    if ($before.Count) {
        $properties = @('Name','InterfaceDescription','SupportedStatistics') + @($script:TrafficFlags.Keys)
        $statErrors = @()
        $stats = @(Get-CimInstance -Namespace root/StandardCimv2 -ClassName MSFT_NetAdapterStatisticsSettingData -Property $properties -ErrorAction SilentlyContinue -ErrorVariable +statErrors)
        if ($statErrors.Count) { $null = $Warnings.Add('O Windows não disponibilizou todos os contadores de rede.') }
        $stamp += [long](([Diagnostics.Stopwatch]::GetTimestamp() - $stamp) / 2)
        $after = @(Get-ActiveTrafficAdapters)

        # A classe de estatísticas identifica a placa por nome e descrição.
        # Confirme a identidade física antes e depois da consulta aos contadores.
        foreach ($adapter in $before) {
            $id = [guid]::Empty
            $name = ([string]$adapter.Name -replace '[\p{Cc}\p{Cf}]',' ').Trim()
            if (!$name -or !$adapter.InterfaceDescription -or !$adapter.InterfaceIndex -or
                ![guid]::TryParse([string]$adapter.InterfaceGuid, [ref]$id) -or $id -eq [guid]::Empty) {
                $null = $Warnings.Add('Uma interface não pôde ser identificada pelo Windows.')
                continue
            }
            $identity = @($after | Where-Object { $_.InterfaceGuid -eq $adapter.InterfaceGuid })
            $counters = @($stats | Where-Object { $_.Name -eq $adapter.Name -and $_.InterfaceDescription -eq $adapter.InterfaceDescription })
            $initial = @($before | Where-Object { $_.InterfaceGuid -eq $adapter.InterfaceGuid })
            if ($initial.Count -ne 1 -or $identity.Count -ne 1 -or $identity[0].Name -ne $adapter.Name -or
                $identity[0].InterfaceIndex -ne $adapter.InterfaceIndex -or $identity[0].PnPDeviceID -ne $adapter.PnPDeviceID -or
                $identity[0].InterfaceDescription -ne $adapter.InterfaceDescription -or $counters.Count -gt 1) {
                $null = $Warnings.Add("O Windows não confirmou a identificação e os contadores de $name.")
                continue
            }
            $values = @{}
            foreach ($field in $script:TrafficFlags.Keys) {
                [uint64]$value = 0
                if ($counters.Count -eq 1 -and ($counters[0].SupportedStatistics -band $script:TrafficFlags[$field]) -and
                    [uint64]::TryParse([string]$counters[0].$field, [ref]$value)) {
                    # Subtrair como decimal evita perda de precisão acima de 2^53.
                    $values[$field] = [decimal]$value
                }
            }
            $rows[$id.ToString('D')] = [pscustomobject]@{
                Name=$name; Index=$adapter.InterfaceIndex; Device=$adapter.PnPDeviceID
                Description=$adapter.InterfaceDescription; Values=$values
            }
        }
    }
    [pscustomobject]@{ Rows=$rows; Stamp=$stamp }
}

function Compare-TrafficSamples($First, $Last, [double]$Seconds, $Warnings) {
    if ($Seconds -le 0) { throw 'O relógio não forneceu um intervalo válido para a medição.' }
    foreach ($id in $First.Keys) {
        $a = $First[$id]
        $b = $Last[$id]
        if (!$b -or $a.Index -ne $b.Index -or $a.Device -ne $b.Device -or $a.Description -ne $b.Description) {
            $null = $Warnings.Add("A placa $($a.Name) mudou ou deixou de estar disponível durante a medição.")
            continue
        }
        $delta = @{}
        $reset = $false
        foreach ($field in $script:TrafficFlags.Keys) {
            if ($a.Values.ContainsKey($field) -and $b.Values.ContainsKey($field)) {
                $delta[$field] = $b.Values[$field] - $a.Values[$field]
                if ($delta[$field] -lt 0) { $reset = $true; break }
            }
        }
        if ($reset) {
            $null = $Warnings.Add("Os contadores de $($b.Name) reiniciaram. Repita a medição.")
            continue
        }
        if ($delta.Count -lt $script:TrafficFlags.Count) {
            $null = $Warnings.Add("Alguns contadores de $($b.Name) estão indisponíveis.")
        }
        [pscustomobject]@{
            Id = $id; Name = $b.Name
            ReceiveMbps = if ($null -ne $delta.ReceivedBytes) { [double]$delta.ReceivedBytes * 8 / 1e6 / $Seconds }
            SendMbps = if ($null -ne $delta.SentBytes) { [double]$delta.SentBytes * 8 / 1e6 / $Seconds }
            Errors = if ($null -ne $delta.ReceivedPacketErrors -and $null -ne $delta.OutboundPacketErrors) {
                $delta.ReceivedPacketErrors + $delta.OutboundPacketErrors
            }
            Discards = if ($null -ne $delta.ReceivedDiscardedPackets -and $null -ne $delta.OutboundDiscardedPackets) {
                $delta.ReceivedDiscardedPackets + $delta.OutboundDiscardedPackets
            }
        }
    }
    foreach ($id in $Last.Keys) {
        if (!$First.ContainsKey($id)) { $null = $Warnings.Add("A placa $($Last[$id].Name) apareceu durante a medição. Repita para obter o intervalo completo.") }
    }
}

function Get-PCNetworkSample {
    [CmdletBinding()]
    param()
    $ErrorActionPreference = 'Stop'
    $warnings = [Collections.Generic.HashSet[string]]::new()
    $rows = @()
    $seconds = 0.0
    try {
        $first = Read-TrafficSnapshot $warnings
        if ($first.Rows.Count) {
            Start-Sleep -Seconds 3
            $last = Read-TrafficSnapshot $warnings
            $seconds = ($last.Stamp - $first.Stamp) / [double][Diagnostics.Stopwatch]::Frequency
            $rows = @(Compare-TrafficSamples $first.Rows $last.Rows $seconds $warnings | Sort-Object Name,Id)
        } elseif (!$warnings.Count) {
            $null = $warnings.Add('Nenhum adaptador de rede físico ativo foi encontrado.')
        }
    } catch { $null = $warnings.Add("Não foi possível concluir a leitura local do tráfego. $($_.Exception.Message)") }
    [pscustomobject]@{ Rows=$rows; Warnings=[string[]]$warnings; DurationSeconds=$seconds }
}

Export-ModuleMember -Function Get-PCNetworkSample
