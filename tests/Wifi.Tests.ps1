#requires -Version 5.1
$ErrorActionPreference='Stop'
$m = Import-Module (Join-Path (Split-Path $PSScriptRoot -Parent) 'PCEhance.Wifi.psm1') -Force -PassThru
try {
    & $m {
        Initialize-WifiPolicy
        $script:plan = [guid]::NewGuid()
        $script:sample = $null
        $script:writes = 0
        $script:saved = 0
        function Get-WifiPolicySnapshot { $script:sample }
        $script:simulateWrite = $false
        function Save-WifiACValue([guid]$Scheme, [int]$Index) {
            if ($script:simulateWrite) { $script:saved = $Index }
            if ($Scheme -ne $script:plan) { throw 'Plano incorreto.' }
            $script:writes++
        }
        function Read-WifiACValue([guid]$Scheme) {
            if ($Scheme -ne $script:plan) { throw 'Plano inexistente.' }
            $script:saved
        }
        if (Get-PCWifiActions) { throw 'Proposta sem estado confirmado.' }
        foreach ($previous in 1,2,3) {
            $script:sample = [pscustomobject]@{ Scheme=$script:plan; Index=$previous; CurrentLabel="Economia $previous"; TargetLabel="Desempenho máximo" }
            $action = Get-PCWifiActions
            if ($action.Id -ne "WifiAC-$script:plan-$previous" -or !$action.Risk -or !$action.Undo.Contains("12bbebe6-58d6-4636-95bb-3217ef867c1a $previous")) { throw 'Proposta sem reversão exata.' }
            $null = Invoke-PCWifiAction $action.Id
        }
        $script:sample.Index = 1
        try { Invoke-PCWifiAction $action.Id; throw 'Proposta obsoleta foi executada.' }
        catch { if ($_.Exception.Message -notmatch 'mudou') { throw } }
        if ($script:writes -ne 3) { throw 'Quantidade de gravações inesperada.' }
        $script:saved = 2
        try { Invoke-PCWifiAction (Get-PCWifiActions).Id; throw 'Gravação alegada sem confirmação.' }
        catch { if ($_.Exception.Message -notmatch 'não confirmou') { throw } }
        $script:sample = $null # O plano original pode estar inativo.
        $script:simulateWrite = $true
        foreach ($previous in 1,2,3) {
            $script:saved = 0
            $null = Undo-PCWifiAction "WifiAC-$script:plan-$previous"
            if ($script:saved -ne $previous) { throw 'Reversão não restaurou o índice anterior.' }
        }
        $count = $script:writes
        try { Undo-PCWifiAction "WifiAC-$script:plan-1"; throw 'Sobrescreveu configuração posterior.' }
        catch { if ($_.Exception.Message -notmatch 'já mudou') { throw } }
        try { Undo-PCWifiAction "WifiAC-$([guid]::NewGuid())-2"; throw 'Reversão de plano inexistente aceita.' }
        catch { if ($_.Exception.Message -notmatch 'plano original') { throw } }
        if ($script:writes -ne $count) { throw 'Reversão obsoleta tentou gravar.' }
    }
    'OK: elegibilidade, perfis AC, reversão, revalidação do estado e leitura após a alteração simulada.'
} finally { Remove-Module $m }
