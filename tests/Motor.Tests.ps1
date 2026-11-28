#requires -Version 5.1
# Execute em uma nova sessão de PowerShell. As fontes de inventário são simuladas.
$ErrorActionPreference = 'Stop'
$root = Split-Path $PSScriptRoot -Parent
$module = Import-Module (Join-Path $root 'PCEhance.Core.psm1') -Force -PassThru
$originalOS = $env:OS
$originalDrive = $env:SystemDrive
try {
    $env:OS = 'Windows_NT'
    $env:SystemDrive = 'C:'
    & $module {
        $script:freeSpace = 1GB
        $script:registryDenied = $false
        function Get-CimInstance($ClassName, $Filter, $Property, $OperationTimeoutSec) {
            if ($OperationTimeoutSec -ne 15 -or !$Property) { throw 'A consulta CIM deve selecionar propriedades e definir o tempo limite.' }
            if ($ClassName -eq 'Win32_OperatingSystem') {
                [pscustomobject]@{ BuildNumber = '22631'; Caption = 'Windows'; OSArchitecture = '64 bits' }
            }
            if ($ClassName -eq 'Win32_Processor') { [pscustomobject]@{ Architecture = 9; Name = 'CPU simulada'; LoadPercentage = 95 } }
            if ($ClassName -eq 'Win32_LogicalDisk') {
                [pscustomobject]@{ DeviceID = 'C:'; Size = 100GB; FreeSpace = $script:freeSpace }
            }
        }
        function Get-PhysicalDisk { throw 'Sensor indisponível' }
        function Get-VCRuntime($View) {
            if ($script:registryDenied) { throw 'Acesso negado' }
            [pscustomobject]@{ Architecture = 'x86'; Version = '14.0' }
        }
        $script:winDirStatPath = $null
        $script:started = @()
        function Get-WinDirStatPath { $script:winDirStatPath }
        function Start-Process($FilePath, $ArgumentList, $WorkingDirectory) {
            if ($FilePath -ne $script:winDirStatPath -or $ArgumentList -or $args) {
                throw 'Tentativa inesperada de alterar o sistema.'
            }
            $script:started += $FilePath
        }

        # Emulação x64 em ARM requer Windows 11; hardware x64 também pode ter Windows de 32 bits.
        foreach ($case in @(
            @{ Cpu = 9; Wide = $false; Build = 19045; App = 'x64'; OK = $false },
            @{ Cpu = 9; Wide = $true; Build = 19045; App = 'x86'; OK = $true },
            @{ Cpu = 9; Wide = $true; Build = 19045; App = 'arm64'; OK = $false },
            @{ Cpu = 12; Wide = $true; Build = 19045; App = 'x64'; OK = $false },
            @{ Cpu = 12; Wide = $true; Build = 22631; App = 'x64'; OK = $true },
            @{ Cpu = 12; Wide = $true; Build = 19045; App = 'arm64'; OK = $true },
            @{ Cpu = 9; Wide = $true; Build = 17134; App = 'x86'; OK = $false }
        )) {
            $reason = Get-PCRuntimeCompatibility @{ BuildNumber = $case.Build } ([pscustomobject]@{ Architecture = $case.Cpu }) $case.App $case.Wide
            if ([bool]$reason -eq $case.OK) { throw "Compatibilidade incorreta em $($case.Build) / CPU $($case.Cpu) / app $($case.App)." }
        }
        $request = @{ DllAusente = 'msvcp140.dll'; ArquiteturaDoAplicativo = 'x86' }
        $report = Get-PCReport @request
        if ($report.Facts.Label -notcontains 'CPU muito ocupada nesta leitura') { throw 'O diagnóstico deve contextualizar CPU elevada.' }
        $storage = @($report.Actions | Where-Object Id -eq 'AbrirArmazenamento')
        if ($storage.Count -ne 1 -or !$storage[0].Risk -or !$storage[0].Reason) {
            throw 'Disco cheio deve gerar uma proposta com motivo e risco.'
        }
        if ($report.Actions.Id -contains 'InstalarRuntime-x86') {
            throw 'Runtime identificado foi oferecido para instalação.'
        }
        if (!($report.Warnings -match 'Sensor indisponível') -or !($report.Facts.Label -contains 'Visual C++ x86')) {
            throw 'Falha em um sensor impediu um diagnóstico parcial.'
        }

        if ($report.Actions.Id -contains 'AbrirWinDirStat') { throw 'WinDirStat ausente foi oferecido.' }
        $script:winDirStatPath = 'C:\Program Files\WinDirStat\WinDirStat.exe'
        $withTool = Get-PCReport
        $toolAction = @($withTool.Actions | Where-Object Id -eq 'AbrirWinDirStat')
        if ($toolAction.Count -ne 1 -or !$toolAction[0].Risk -or $script:started.Count -ne 0) {
            throw 'A análise do WinDirStat deve depender de uma escolha informada.'
        }
        $null = Invoke-PCAction -Id AbrirWinDirStat
        if ($script:started.Count -ne 1 -or $script:started[0] -ne $script:winDirStatPath) {
            throw 'WinDirStat deve abrir somente o executável localizado.'
        }
        $script:freeSpace = 50GB
        if ((Get-PCReport).Actions.Id -contains 'AbrirWinDirStat') { throw 'Sugestão de disco cheio sem pouco espaço.' }

        try {
            Invoke-PCAction -Id AbrirArmazenamento
            throw 'Proposta desatualizada foi aceita.'
        } catch {
            if ($_.Exception.Message -notlike '*deixou de estar disponível*') { throw }
        }
        $script:registryDenied = $true
        $partial = Get-PCReport @request
        if (!($partial.Warnings -match 'Acesso negado') -or $partial.Actions.Id -contains 'InstalarRuntime-x86') {
            throw 'O agente tratou um registro ilegível como runtime ausente.'
        }
    }
    'OK: disco cheio, runtime existente, diagnóstico parcial, revalidação, registro inacessível e WinDirStat opcional.'
} finally {
    $env:OS = $originalOS
    $env:SystemDrive = $originalDrive
    Remove-Module $module
}
