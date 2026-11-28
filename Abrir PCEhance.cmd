@echo off
setlocal DisableDelayedExpansion
set "PCEHANCE_PANEL=%~dp0Painel.ps1"
"%SystemRoot%\System32\WindowsPowerShell\v1.0\powershell.exe" -NoLogo -NoProfile -STA -Command ^
  "$ErrorActionPreference = 'Stop';" ^
  "$politicas = @(Get-ExecutionPolicy -List | Where-Object { $_.ExecutionPolicy -ne 'Undefined' });" ^
  "if ($politicas.Count -eq 0 -and (Get-ExecutionPolicy) -eq 'Restricted') { Set-ExecutionPolicy -Scope Process -ExecutionPolicy RemoteSigned -Force };" ^
  "try { & $env:PCEHANCE_PANEL } catch [System.Management.Automation.PSSecurityException] { Write-Host 'O Windows bloqueou o painel. Consulte as politicas abaixo com o administrador:'; Get-ExecutionPolicy -List | Out-Host; throw }"
set "PCEHANCE_RESULT=%ERRORLEVEL%"
if not "%PCEHANCE_RESULT%"=="0" (
  echo Nao foi possivel abrir o painel. Confira a mensagem acima.
  pause
)
exit /b %PCEHANCE_RESULT%
