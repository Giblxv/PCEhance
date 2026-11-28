#requires -Version 5.1
# Exercita o script de entrada real com adaptadores de DISM, rede e console simulados.
$ErrorActionPreference = 'Stop'
$root = Split-Path $PSScriptRoot -Parent
$fixture = [IO.Directory]::CreateDirectory((Join-Path ([IO.Path]::GetTempPath()) ([guid]::NewGuid().ToString('N'))))
$cli = Join-Path $fixture.FullName 'Reparo.ps1'
$sourceModule = Join-Path $fixture.FullName 'PCEhance.Fonte.psm1'
$repairModule = Join-Path $fixture.FullName 'PCEhance.Reparo.psm1'
$originalOS = $env:OS
# Funções dos módulos de fixture compartilham somente este estado de teste.
$global:PCRepairCliFixture = @{ Calls = @(); Compatible = $true; Fail = $false; Locked = $false }
$request = @{ Modo = 'Imagem'; Uri = 'https://fonte.example/install.wim?token=PRIVATE-FIXTURE'; Sha256 = ('a' * 64); Formato = 'WIM' }
function Read-Host($Prompt) {
    if (!$answers.Count) { throw "Pergunta inesperada: $Prompt" }
    $answers.Dequeue()
}
function Test-Scenario([hashtable]$Params, [string[]]$Inputs, [string]$Calls, [string]$ExpectedError = '', [string]$ExpectedOutput = '') {
    $answers = [Collections.Generic.Queue[string]]::new()
    foreach ($answer in $Inputs) { $answers.Enqueue($answer) }
    $global:PCRepairCliFixture.Calls = @()
    $message = ''
    $lines = [Collections.Generic.List[string]]::new()
    try { & $cli @Params 6>&1 3>&1 | ForEach-Object { $lines.Add([string]$_) } }
    catch { $message = $_.Exception.Message }
    $output = $lines -join [Environment]::NewLine
    if ($ExpectedOutput -and !$output.Contains($ExpectedOutput)) { throw "Mensagem esperada: $ExpectedOutput" }
    if ($Params.Modo -eq 'Imagem' -and !$output.Contains('Endereço inicial: fonte.example')) { throw 'Origem inicial ausente.' }
    if ($Calls -like '*download*' -and !$output.Contains('Servidor que entregou a imagem: cdn.example')) { throw 'Servidor efetivo ausente.' }
    if (($output + $message) -like '*PRIVATE-FIXTURE*') { throw 'A CLI revelou o token da URL.' }
    if ($ExpectedError -and !$message.Contains($ExpectedError)) { throw "Erro esperado: $ExpectedError; recebido: $message" }
    if (!$ExpectedError -and $message) { throw $message }
    $actual = $global:PCRepairCliFixture.Calls -join ','
    if ($actual -cne $Calls -or $answers.Count) { throw "Sequência inesperada: '$actual' (esperada '$Calls')." }
}

try {
    Copy-Item -LiteralPath (Join-Path $root 'Reparo.ps1') -Destination $cli
    [IO.File]::WriteAllText($sourceModule, @'
function Save-PCRepairSource($Uri,$Sha256,$Format) {
    $global:PCRepairCliFixture.Calls += 'download'
    [pscustomobject]@{ Path = 'test.wim'; SourceHost = 'cdn.example' }
}
function Remove-PCRepairSource($Path) {
    if ($Path -ne 'test.wim') { throw 'Cleanup atingiu caminho alheio.' }
    $global:PCRepairCliFixture.Calls += 'cleanup'
    if ($global:PCRepairCliFixture.Locked) { throw 'Imagem bloqueada.' }
}
'@)
    [IO.File]::WriteAllText($repairModule, @'
function Get-PCRepairImages($LiteralPath) {
    $global:PCRepairCliFixture.Calls += 'inspect'
    [pscustomobject]@{ Index = 1; Name = 'Fixture'; Compatible = $global:PCRepairCliFixture.Compatible }
    [pscustomobject]@{ Index = 2; Name = 'Incompatível'; Compatible = $false }
}
function Invoke-PCWindowsRepair($Mode,$LiteralPath,$Index,$Sha256) {
    if ($Mode -eq 'Image' -and ($LiteralPath -ne 'test.wim' -or $Index -ne 1 -or $Sha256 -cne ('a' * 64))) {
        throw 'O reparo recebeu uma fonte ou um índice diferente do autorizado.'
    }
    $global:PCRepairCliFixture.Calls += $Mode
    $message = if ($Mode -eq 'CheckHealth') { 'Estado registrado: reparável.' } elseif ($Mode -eq 'ScanHealth') { 'Varredura concluída: íntegro.' } else { 'DISM simulado' }
    [pscustomobject]@{ Success = !$global:PCRepairCliFixture.Fail; Message = $message; ExitCode = 5; RestartRequired = $false }
}
'@)
    $env:OS = 'Windows_NT'
    Test-Scenario $request @('') ''
    Test-Scenario $request @('SIM','') 'download,inspect,cleanup'
    Test-Scenario $request @('SIM','1','') 'download,inspect,cleanup'
    Test-Scenario $request @('SIM','2') 'download,inspect,cleanup' 'índice escolhido'
    Test-Scenario $request @('SIM','1','SIM') 'download,inspect,Image,cleanup'
    $global:PCRepairCliFixture.Locked = $true
    Test-Scenario $request @('SIM','1','SIM') 'download,inspect,Image,cleanup' '' 'cópia temporária em test.wim'
    $global:PCRepairCliFixture.Fail = $true
    Test-Scenario $request @('SIM','1','SIM') 'download,inspect,Image,cleanup' 'DISM simulado' 'cópia temporária em test.wim'
    $global:PCRepairCliFixture.Locked = $false
    Test-Scenario $request @('SIM','1','SIM') 'download,inspect,Image,cleanup' 'DISM simulado'
    $global:PCRepairCliFixture.Fail = $false
    $global:PCRepairCliFixture.Compatible = $false
    Test-Scenario $request @('SIM') 'download,inspect,cleanup' 'Nenhum índice compatível'
    Test-Scenario @{ Modo = 'WindowsUpdate' } @('') ''
    Test-Scenario @{ Modo = 'WindowsUpdate' } @('SIM') 'WindowsUpdate'
    Test-Scenario @{ Modo = 'Verificar' } @() 'CheckHealth' '' 'Estado registrado: reparável.'
    Test-Scenario @{ Modo = 'Examinar' } @() 'ScanHealth' '' 'Varredura concluída: íntegro.'
    'A CLI separou download, seleção e reparo e limpou a fonte simulada após sucesso, cancelamento e falha.'
} finally {
    $env:OS = $originalOS
    Remove-Variable -Name PCRepairCliFixture -Scope Global
    foreach ($created in $cli,$sourceModule,$repairModule) { [IO.File]::Delete($created) }
    $fixture.Delete()
}
