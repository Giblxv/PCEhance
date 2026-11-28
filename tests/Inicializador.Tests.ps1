#requires -Version 5.1
$ErrorActionPreference = 'Stop'
$launcher = Join-Path (Split-Path $PSScriptRoot -Parent) 'Abrir PCEhance.cmd'
$batch = [IO.File]::ReadAllText($launcher) -replace '\^\r?\n\s*', ' '
$line = $batch -split '\r?\n' | Where-Object { $_ -match 'powershell\.exe"' }
if ($line -notmatch ' -Command\s+(?<payload>"[^"]*"(?:\s+"[^"]*")*)$') { throw 'Comando do inicializador não reconhecido.' }
$parts = [regex]::Matches($Matches.payload, '"([^"]*)"') | ForEach-Object { $_.Groups[1].Value }
$startPanel = [scriptblock]::Create(($parts -join ' '))

# Simula os escopos do Windows sem alterar a política da máquina de teste.
function Get-ExecutionPolicy([switch]$List) {
    if (!$List) { return $effective }
    foreach ($scope in 'MachinePolicy','UserPolicy','Process','CurrentUser','LocalMachine') {
        $policy = if ($scope -eq $configuredScope) { $effective } else { 'Undefined' }
        [pscustomobject]@{ Scope = $scope; ExecutionPolicy = $policy }
    }
}
function Set-ExecutionPolicy($Scope, $ExecutionPolicy, [switch]$Force) {
    if ($Scope -ne 'Process' -or $ExecutionPolicy -ne 'RemoteSigned') { throw 'Alteração de política inesperada.' }
    $script:changes++
}
function Test-Startup($effective, $configuredScope, [int]$expectedChanges) {
    $script:changes = 0
    if ((& $startPanel) -ne 'Painel aberto') { throw 'O inicializador não abriu o painel.' }
    if ($changes -ne $expectedChanges) { throw "Política $effective, escopo '$configuredScope': $changes alteração(ões)." }
}

$directory = [IO.Directory]::CreateDirectory((Join-Path ([IO.Path]::GetTempPath()) ("Teste d'usuário & " + [guid]::NewGuid())))
$previousPath = $env:PCEHANCE_PANEL
try {
    $env:PCEHANCE_PANEL = Join-Path $directory.FullName 'Painel.ps1'
    [IO.File]::WriteAllText($env:PCEHANCE_PANEL, "'Painel aberto'")
    Test-Startup 'Restricted' '' 1
    Test-Startup 'RemoteSigned' '' 0
    foreach ($scope in 'MachinePolicy','UserPolicy','Process','CurrentUser','LocalMachine') {
        foreach ($policy in 'Restricted','AllSigned','RemoteSigned') { Test-Startup $policy $scope 0 }
    }
    [IO.File]::WriteAllText($env:PCEHANCE_PANEL, "throw [System.Management.Automation.PSSecurityException]::new('Teste de bloqueio')")
    $effective = 'Restricted'
    $configuredScope = 'MachinePolicy'
    $script:changes = 0
    try { & $startPanel 6>$null; throw 'O inicializador ocultou a falha de segurança.' }
    catch [System.Management.Automation.PSSecurityException] {
        if ($_.Exception.Message -ne 'Teste de bloqueio' -or $changes -ne 0) { throw }
    }
} finally {
    $env:PCEHANCE_PANEL = $previousPath
    $directory.Delete($true)
}
'Inicializador respeitou os escopos de política e comunicou o bloqueio.'
