#requires -Version 5.1
$ErrorActionPreference = 'Stop'
$module = Import-Module (Join-Path (Split-Path $PSScriptRoot -Parent) 'PCEhance.Desempenho.psm1') -Force -PassThru

& $module {
    function Reading($Id, $CpuTicks, $Stamp, $Bytes, $StartTicks = 333) {
        [pscustomobject]@{ Name = "T$Id"; Id = $Id; StartTicks = $StartTicks; CpuTicks = $CpuTicks; Stamp = $Stamp; Bytes = $Bytes }
    }
    $first = @(foreach ($id in 1..10) { Reading $id 10000000 250 $null })
    $second = @(
        Reading 1 30000000 450 6MB           # 2 s de CPU em 2 s de relógio, duas CPUs.
        Reading 2 25000000 550 $null         # 1,5 s de CPU em 3 s, memória inacessível.
        Reading 3 21000000 450 3MB 444       # Mesmo PID, outra criação.
        Reading 4 20000000 250 2MB           # Relógio não avançou.
        Reading 5 9000000 450 1MB            # Contador regrediu.
        Reading 6 60000000 450 8MB           # O delta excede a capacidade das CPUs.
        Reading 7 $null 450 12MB             # CPU inacessível.
        Reading 11 20000000 450 20MB         # Nasceu durante a coleta.
    )
    $sample = Compare-PCProcessSnapshots $first $second 2 100 3.45
    if ($sample.DurationSeconds -ne 3.45 -or ($sample.Cpu.Id -join ',') -ne '1,2' -or ($sample.Cpu.Percent -join ',') -ne '50,25') {
        throw 'O cálculo deve usar o delta de cada processo vivo, seu próprio intervalo e o número de CPUs.'
    }
    if (($sample.Memory.Id -join ',') -ne '11,7,6,1,3' -or ($sample.Memory.MiB -join ',') -ne '20,12,8,6,3') {
        throw 'A memória deve considerar somente as leituras finais acessíveis e limitar o resultado às cinco maiores.'
    }
    $many = @(foreach ($id in 1..10) { Reading $id (10000000 + 1000000 * $id) 450 $null })
    $ranked = Compare-PCProcessSnapshots $first $many 2 100 2
    if (($ranked.Cpu.Id -join ',') -ne '10,9,8,7,6' -or $ranked.Memory.Count -ne 0) { throw 'Ranking de CPU incorreto.' }
    $empty = Compare-PCProcessSnapshots @() @() 2 100 3
    if ($empty.Memory.Count -ne 0 -or $empty.Cpu.Count -ne 0) { throw 'A lista de leituras vazia deve produzir rankings vazios.' }
}

$real = Get-PCPerformanceSample
if ($real.DurationSeconds -lt 2.9 -or $real.Memory.Count -lt 1 -or $real.Cpu.Count -lt 1 -or $real.Memory.Count -gt 5 -or $real.Cpu.Count -gt 5) {
    throw 'A amostra desta máquina não retornou leituras válidas no intervalo previsto.'
}
foreach ($entry in $real.Cpu) {
    if ($entry.Id -le 0 -or !$entry.Name -or $entry.Percent -lt 0 -or $entry.Percent -gt 100 -or
        ($entry.PSObject.Properties.Name -join ',') -ne 'Name,Id,Percent') { throw 'Leitura de CPU inesperada.' }
}
foreach ($entry in $real.Memory) {
    if ($entry.Id -le 0 -or !$entry.Name -or $entry.MiB -lt 0 -or
        ($entry.PSObject.Properties.Name -join ',') -ne 'Name,Id,MiB') { throw 'Leitura de memória inesperada.' }
}
"Contadores simulados verificados; coleta real de $($real.DurationSeconds) s com $($real.Cpu.Count) leituras de CPU e $($real.Memory.Count) de memória."
