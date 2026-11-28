#requires -Version 5.1
[CmdletBinding()]
param(
    [switch]$Aplicar,
    [ValidateSet('x86','x64','arm64')][string]$ArquiteturaDoAplicativo,
    [ValidateSet('vcruntime140.dll','vcruntime140_1.dll','msvcp140.dll')][string]$DllAusente
)

$ErrorActionPreference = 'Stop'
Import-Module (Join-Path $PSScriptRoot 'PCEhance.Core.psm1') -Force
$context = @{}
foreach ($name in 'DllAusente','ArquiteturaDoAplicativo') {
    if ($PSBoundParameters.ContainsKey($name)) { $context[$name] = $PSBoundParameters[$name] }
}
$report = Get-PCReport @context
foreach ($fact in $report.Facts) { Write-Host "$($fact.Label): $($fact.Value)" }
foreach ($warning in $report.Warnings) { Write-Warning $warning }
foreach ($action in $report.Actions) {
    Write-Host "`nProposta: $($action.Title)`nMotivo: $($action.Reason)`nImpacto: $($action.Risk)"
    if ($action.Undo) { Write-Host "Como desfazer: $($action.Undo)" }
    if (!$Aplicar) { Write-Host 'Somente diagnóstico.'; continue }
    if ((Read-Host 'Digite SIM para executar esta ação') -ceq 'SIM') {
        Write-Host (Invoke-PCAction -Id $action.Id @context)
    }
}
if (!$DllAusente) {
    Write-Host 'Para avaliar um erro de DLL do Visual C++, consulte o exemplo no README.'
}
