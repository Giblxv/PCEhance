#requires -Version 5.1
[CmdletBinding()]
param([switch]$Painel)

$ErrorActionPreference = 'Stop'
$windows = $env:OS -eq 'Windows_NT'
if ($Painel -and !$windows) { throw 'Os testes gráficos precisam de uma sessão do Windows.' }

# Cada suíte roda em um novo PowerShell para isolar os módulos e simuladores.
$engine = (Get-Process -Id $PID).Path
$checks = @(
    'Inicializador.Tests.ps1',
    'Arquitetura.Tests.ps1', 'Desempenho.Tests.ps1', 'Motor.Tests.ps1', 'Rede.Tests.ps1', 'Trafego.Tests.ps1', 'Wifi.Tests.ps1',
    'Fonte.Tests.ps1', 'Reparo.Tests.ps1', 'Reparo.Cli.Tests.ps1', 'Reparo.Painel.Tests.ps1'
)
if ($windows) { $checks += 'Imagem.Windows.Tests.ps1' }
function Invoke-Suite([string]$Filename, [string[]]$Options) {
    $path = Join-Path $PSScriptRoot $Filename
    Write-Host "Executando $Filename $Options"
    & $engine -NoLogo -NoProfile -File $path @Options
    if ($LASTEXITCODE -ne 0) { throw "Falha em $Filename (código $LASTEXITCODE)." }
}
foreach ($name in $checks) { Invoke-Suite $name }
if ($Painel) {
    Invoke-Suite 'Painel.Windows.Tests.ps1'
    Invoke-Suite 'Painel.Windows.Tests.ps1' @('-SimularFalhaParcial')
}
Write-Host "$($checks.Count) suítes de diagnóstico e reparo passaram."
if ($Painel) { Write-Host 'Os dois cenários gráficos também passaram.' }
