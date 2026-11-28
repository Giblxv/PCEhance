#requires -Version 5.1

function Read-PCProcessSnapshot([switch]$IncludeMemory) {
    foreach ($process in [Diagnostics.Process]::GetProcesses()) {
        try {
            try {
                $processId = $process.Id
                if ($processId -le 0) { continue } # O processo ocioso do Windows usa PID 0.
                $name = $process.ProcessName -replace '[\p{Cc}\p{Cf}]',' '
                if ([string]::IsNullOrWhiteSpace($name)) { continue }
            } catch { continue }

            $startTicks = $null
            $cpuTicks = $null
            $stamp = $null
            $bytes = $null
            try {
                $startTicks = $process.StartTime.ToUniversalTime().Ticks
                $cpuTicks = $process.TotalProcessorTime.Ticks
                $stamp = [Diagnostics.Stopwatch]::GetTimestamp()
            } catch { }
            if ($IncludeMemory) {
                try { $bytes = $process.WorkingSet64 } catch { }
            }
            try { if ($process.HasExited) { continue } } catch { continue }
            if ($null -eq $cpuTicks -and $null -eq $bytes) { continue }
            [pscustomobject]@{
                Id = $processId
                Name = $name
                StartTicks = $startTicks
                CpuTicks = $cpuTicks
                Stamp = $stamp
                Bytes = $bytes
            }
        } finally { $process.Dispose() }
    }
}

function Compare-PCProcessSnapshots($First, $Last, [int]$Processors, [long]$Frequency, [double]$DurationSeconds) {
    $firstById = @{}
    foreach ($row in $First) { $firstById[$row.Id] = $row }
    $cpu = [Collections.Generic.List[object]]::new()
    $memory = [Collections.Generic.List[object]]::new()
    foreach ($row in $Last) {
        if ($null -ne $row.Bytes -and $row.Bytes -ge 0) {
            $memory.Add([pscustomobject]@{ Name = $row.Name; Id = $row.Id; MiB = $row.Bytes / 1MB })
        }
        $previous = $firstById[$row.Id]
        if (!$previous -or !$row.StartTicks -or $previous.StartTicks -ne $row.StartTicks -or $previous.Name -cne $row.Name) { continue }
        if ($null -eq $previous.CpuTicks -or $null -eq $row.CpuTicks -or
            $previous.CpuTicks -lt 0 -or $row.CpuTicks -lt $previous.CpuTicks -or
            $null -eq $previous.Stamp -or $row.Stamp -le $previous.Stamp) { continue }

        # Cada processo tem seu próprio intervalo entre leituras no relógio monotônico.
        $elapsedSeconds = ($row.Stamp - $previous.Stamp) / [double]$Frequency
        $cpuSeconds = ($row.CpuTicks - $previous.CpuTicks) / [double][TimeSpan]::TicksPerSecond
        $percent = 100 * $cpuSeconds / ($elapsedSeconds * $Processors)
        if ($percent -gt 100) { continue }
        $cpu.Add([pscustomobject]@{ Name = $row.Name; Id = $row.Id; Percent = $percent })
    }
    $topCpu = @($cpu | Sort-Object -Property @{Expression='Percent'; Descending=$true}, Id | Select-Object -First 5)
    $topMemory = @($memory | Sort-Object -Property @{Expression='MiB'; Descending=$true}, Id | Select-Object -First 5)
    foreach ($entry in $topCpu) { $entry.Percent = [math]::Round($entry.Percent, 1) }
    foreach ($entry in $topMemory) { $entry.MiB = [math]::Round($entry.MiB, 1) }
    [pscustomobject]@{
        DurationSeconds = [math]::Round($DurationSeconds, 2)
        Cpu = $topCpu
        Memory = $topMemory
    }
}

function Get-PCPerformanceSample {
    [CmdletBinding()]
    param()
    $ErrorActionPreference = 'Stop'
    $processors = [Environment]::ProcessorCount
    if ($env:OS -eq 'Windows_NT') {
        # Em máquinas com vários grupos, o processo do agente pode enxergar só parte das CPUs.
        try {
            $computer = Get-CimInstance Win32_ComputerSystem -Property NumberOfLogicalProcessors
            if ($computer.NumberOfLogicalProcessors -gt 0) { $processors = $computer.NumberOfLogicalProcessors }
        } catch { }
    }

    $clock = [Diagnostics.Stopwatch]::StartNew()
    $first = @(Read-PCProcessSnapshot)
    Start-Sleep -Seconds 3
    $last = @(Read-PCProcessSnapshot -IncludeMemory)
    $clock.Stop()
    Compare-PCProcessSnapshots $first $last $processors ([Diagnostics.Stopwatch]::Frequency) $clock.Elapsed.TotalSeconds
}

Export-ModuleMember -Function Get-PCPerformanceSample
