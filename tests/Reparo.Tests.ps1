#requires -Version 5.1
# Os testes usam um catálogo XML e um executor simulados. Nenhum DISM será iniciado.
$ErrorActionPreference = 'Stop'
$module = Import-Module (Join-Path (Split-Path $PSScriptRoot -Parent) 'PCEhance.Reparo.psm1') -PassThru -Force
$originalOS = $env:OS
$directory = [IO.Directory]::CreateDirectory((Join-Path ([IO.Path]::GetTempPath()) ("PCEhance dados de teste " + [guid]::NewGuid().ToString('N'))))
$path = Join-Path $directory.FullName 'origem [pro].wim'
try {
    [IO.File]::WriteAllText($path, 'Apenas dados inertes para verificar o hash.')
    $expected = (Get-FileHash -LiteralPath $path).Hash
    $env:OS = 'Windows_NT'
    & $module {
        param($path,$expected)
        function Assert($condition,$message) { if (!$condition) { throw $message } }
        function Must-Fail([scriptblock]$Run,[string]$Pattern) {
            try { $null = & $Run; throw 'Era esperada uma falha de validação.' }
            catch { if ($_.Exception.Message -notmatch $Pattern) { throw } }
        }
        $info = [pscustomobject]@{ Architecture = 'x64'; Edition = 'Professional'; Version = [version]'10.0.26100.20'; Languages = @('pt-BR','en-US') }
        $xml = @'
<WIM><IMAGE INDEX="1"><NAME>Windows Pro</NAME><WINDOWS>
<ARCH>9</ARCH><EDITIONID>Professional</EDITIONID><INSTALLATIONTYPE>Client</INSTALLATIONTYPE>
<VERSION><MAJOR>10</MAJOR><MINOR>0</MINOR><BUILD>26100</BUILD><SPBUILD>25</SPBUILD></VERSION>
<LANGUAGES><LANGUAGE>pt-BR</LANGUAGE><LANGUAGE>en-US</LANGUAGE><DEFAULT>pt-BR</DEFAULT></LANGUAGES>
</WINDOWS></IMAGE><IMAGE INDEX="2"><NAME>Windows Home</NAME><WINDOWS><EDITIONID>Core</EDITIONID></WINDOWS></IMAGE></WIM>
'@
        $report = @(ConvertFrom-RepairCatalog $xml $info)
        Assert ($report.Count -eq 2 -and $report[0].Compatible -and !$report[1].Compatible) 'Falha ao classificar imagens de um catálogo com duas edições.'
        Assert ($report[0].Version -eq '10.0.26100.25' -and $report[0].Architecture -eq 'x64' -and $report[0].Languages.Count -eq 2) 'Dados do catálogo alterados.'
        foreach ($pair in @(
            @('Professional','Enterprise'), @('<ARCH>9','<ARCH>12'), @('26100','26000'),
            @('<SPBUILD>25','<SPBUILD>10'), @('pt-BR','ja-JP'), @('Client','Server'), @('<SPBUILD>25','<SPBUILD>x')
        )) {
            $other = @(ConvertFrom-RepairCatalog ($xml.Replace($pair[0],$pair[1])) $info)
            Assert (!$other[0].Compatible -and $other[0].Reason) 'Uma incompatibilidade passou despercebida.'
        }
        Assert (!(@(ConvertFrom-RepairCatalog $xml $null)[0].Compatible)) 'Um Windows desconhecido foi aceito.'
        Must-Fail { ConvertFrom-RepairCatalog ($xml.Replace('INDEX="2"','INDEX="1"')) $info } 'índice'
        Must-Fail { ConvertFrom-RepairCatalog ('<!DOCTYPE WIM [<!ENTITY text "x">]>' + $xml) $info } 'DTD'
        Must-Fail { ConvertFrom-RepairCatalog '<WIM/>' $info } 'edições'

        $mockDism = [IO.Path]::Combine([IO.Path]::GetDirectoryName($path),'System32','Dism.exe')
        $mockPowerShell = [IO.Path]::Combine([IO.Path]::GetDirectoryName($mockDism),'WindowsPowerShell','v1.0','powershell.exe')
        function Get-RepairDismPath { $mockDism }
        function Get-RepairSourceFile($LiteralPath) { Get-Item -LiteralPath $LiteralPath -ErrorAction Stop }
        function Get-PCRepairRequirements { $info }
        function Get-RepairWimXml($Path) { $xml }
        $script:launches = 0
        $script:code = 0
        $script:cancel = ''
        function Start-Process($FilePath,$Verb,$ArgumentList,$WorkingDirectory,$WindowStyle,[switch]$Wait,[switch]$PassThru) {
            Assert ($Verb -eq 'RunAs' -and $WindowStyle -eq 'Hidden' -and $Wait -and $PassThru) 'A manutenção deve manter UAC e aguardar o resultado.'
            if ($FilePath -eq $mockDism) {
                Assert ($ArgumentList -contains '/NoRestart' -and $ArgumentList -contains '/Online' -and $ArgumentList -contains '/Cleanup-Image') 'Faltou uma opção de controle do DISM.'
            } else {
                Assert ($FilePath -ceq $mockPowerShell -and $ArgumentList.Count -eq 5) 'Executável de diagnóstico inesperado.'
                Assert ($ArgumentList -contains '-NoProfile' -and $ArgumentList -contains '-NonInteractive' -and $ArgumentList -contains '-Command') 'O diagnóstico deve carregar somente o comando do sistema.'
                Assert ($ArgumentList[-1] -notmatch 'RestoreHealth|ExecutionPolicy|EncodedCommand' -and $ArgumentList[-1] -match 'Dism\\Repair-WindowsImage -Online -(CheckHealth|ScanHealth) -NoRestart') 'O diagnóstico recebeu uma operação mutável ou uma política inesperada.'
            }
            $script:launches++
            $script:arguments = $ArgumentList
            if ($script:cancel -eq 'Native') { throw [ComponentModel.Win32Exception]::new(1223) }
            if ($script:cancel -eq 'Wrapped') {
                $message = [ComponentModel.Win32Exception]::new(1223).Message
                throw [InvalidOperationException]::new("StartProcess: $message")
            }
            $mock = [pscustomobject]@{ ExitCode = $script:code }
            Add-Member -InputObject $mock -MemberType ScriptMethod -Name Dispose -Value {}
            $mock
        }
        $parsed = @(Get-PCRepairImages -LiteralPath $path)
        Assert ($parsed.Count -eq 2 -and $parsed[0].Compatible) 'Consulta pública de metadados inválida.'
        $result = Invoke-PCWindowsRepair -Mode Image -LiteralPath $path -Index 1 -Sha256 $expected
        Assert ($result.Success -and !$result.RestartRequired -and $script:arguments -contains '/LimitAccess') 'O reparo pela imagem deve excluir fontes externas.'
        Assert ($script:arguments -ccontains ('"/Source:wim:{0}:1"' -f $path)) 'O caminho com espaços ou colchetes não foi preservado como um único argumento.'
        $esd = [IO.Path]::ChangeExtension($path,'esd')
        [IO.File]::Copy($path,$esd)
        try {
            $null = Invoke-PCWindowsRepair -Mode Image -LiteralPath $esd -Index 1 -Sha256 $expected
            Assert ($script:arguments -ccontains ('"/Source:esd:{0}:1"' -f $esd)) 'A fonte ESD perdeu seu tipo.'
        } finally { [IO.File]::Delete($esd) }
        $before = $script:launches
        Must-Fail { Invoke-PCWindowsRepair -Mode Image -LiteralPath $path -Index 2 -Sha256 $expected } 'incompatível'
        Must-Fail { Invoke-PCWindowsRepair -Mode Image -LiteralPath $path -Index 3 -Sha256 $expected } 'índice'
        Must-Fail { Invoke-PCWindowsRepair -Mode Image -LiteralPath $path -Index 1 -Sha256 ('A' * 64) } 'SHA-256'
        Must-Fail { Invoke-PCWindowsRepair -Mode Image -LiteralPath $path -Index 1 } 'SHA-256'
        Must-Fail { Invoke-PCWindowsRepair -Mode CheckHealth -LiteralPath $path } 'só podem'
        Assert ($script:launches -eq $before) 'Uma falha de validação elevou o DISM.'
        foreach ($mode in 'CheckHealth','ScanHealth') {
            foreach ($pair in @(@(201,'Healthy'), @(202,'Repairable'), @(203,'NonRepairable'), @(204,'Unknown'))) {
                $script:code = $pair[0]
                $result = Invoke-PCWindowsRepair -Mode $mode
                Assert ($result.HealthState -eq $pair[1] -and $script:arguments[-1].Contains("-$mode ")) 'Diagnóstico não apresentou o estado do Windows.'
                Assert ($result.Success -eq ($pair[0] -ne 204)) 'Um diagnóstico incompleto foi apresentado como válido.'
            }
        }
        $script:code = 212
        $result = Invoke-PCWindowsRepair -Mode ScanHealth
        Assert ($result.RestartRequired -and $result.HealthState -eq 'Repairable') 'O diagnóstico perdeu o estado ou a necessidade de reiniciar.'
        $script:code = 0
        $result = Invoke-PCWindowsRepair -Mode WindowsUpdate
        Assert ($result.Success -and $script:arguments -contains '/RestoreHealth' -and $script:arguments -notcontains '/LimitAccess' -and $script:arguments.Count -eq 4) 'Opções inesperadas no reparo pelas fontes configuradas.'
        $script:code = 3010
        $result = Invoke-PCWindowsRepair -Mode WindowsUpdate
        Assert ($result.Success -and $result.RestartRequired) 'Pedido de reinicialização foi perdido.'
        $script:code = -2146498529 # 0x800F081F
        $result = Invoke-PCWindowsRepair -Mode WindowsUpdate
        Assert (!$result.Success -and $result.Message -match '800F081F') 'Código de fonte ausente foi perdido.'
        $script:code = 112
        $result = Invoke-PCWindowsRepair -Mode WindowsUpdate
        Assert (!$result.Success -and $result.Message -match 'espaço no disco') 'Falta de espaço deve ter orientação específica.'
        foreach ($style in 'Native','Wrapped') {
            $script:cancel = $style
            $result = Invoke-PCWindowsRepair -Mode WindowsUpdate
            Assert (!$result.Success -and $result.ExitCode -eq 1223) 'O cancelamento da UAC deveria encerrar a operação.'
        }
    } $path $expected
    'OK: catálogo multi-índice, compatibilidade, DTD, controles de fonte, SHA-256, argumentos DISM, cancelamento e reinicialização.'
} finally {
    $env:OS = $originalOS
    if ([IO.File]::Exists($path)) { [IO.File]::Delete($path) }
    $directory.Delete()
    Remove-Module $module
}
