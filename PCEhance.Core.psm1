#requires -Version 5.1
Import-Module (Join-Path $PSScriptRoot 'PCEhance.Rede.psm1') -Scope Local
Import-Module (Join-Path $PSScriptRoot 'PCEhance.Wifi.psm1') -Scope Local

$script:Economia = 'a1841308-3541-4fab-bc81-f71556f20b4a'
$script:Equilibrado = '381b4222-f694-41f0-9685-ff5bb260df2e'

function Get-VCRuntime {
    param([string]$View)

    $base = [Microsoft.Win32.RegistryKey]::OpenBaseKey('LocalMachine', $View)
    try {
        foreach ($arch in 'x86', 'x64', 'arm64') {
            $key = $base.OpenSubKey("SOFTWARE\Microsoft\VisualStudio\14.0\VC\Runtimes\$arch")
            if ($key) {
                try {
                    if ($key.GetValue('Installed') -eq 1) {
                        [pscustomobject]@{ Architecture = $arch; Version = $key.GetValue('Version') }
                    }
                } finally { $key.Dispose() }
            }
        }
    } finally { $base.Dispose() }
}

function Get-WinDirStatPath {
    # Read machine-defined Program Files roots in both registry views.
    $views = @('Registry32')
    if ([Environment]::Is64BitOperatingSystem) { $views = @('Registry64','Registry32') }
    foreach ($view in $views) {
        $base = [Microsoft.Win32.RegistryKey]::OpenBaseKey('LocalMachine', $view)
        try {
            $key = $base.OpenSubKey('SOFTWARE\Microsoft\Windows\CurrentVersion')
            if (!$key) { continue }
            try { $root = $key.GetValue('ProgramFilesDir') }
            finally { $key.Dispose() }
        } finally { $base.Dispose() }
        if (!$root) { continue }
        $directory = Get-Item -LiteralPath (Join-Path $root 'WinDirStat') -ErrorAction SilentlyContinue
        if (!$directory -or !$directory.PSIsContainer -or ($directory.Attributes -band [IO.FileAttributes]::ReparsePoint)) { continue }
        $exe = Get-Item -LiteralPath (Join-Path $directory.FullName 'WinDirStat.exe') -ErrorAction SilentlyContinue
        if ($exe -and !$exe.PSIsContainer -and !($exe.Attributes -band [IO.FileAttributes]::ReparsePoint)) {
            return $exe.FullName
        }
    }
}

function Get-PCRuntimeCompatibility {
    param($System, $Processors, [string]$AppArchitecture, [bool]$Is64BitOS)

    $build = 0
    if (!$System -or ![int]::TryParse([string]$System.BuildNumber, [ref]$build)) {
        return 'A compilação deste Windows não foi identificada. Consulte a documentação do aplicativo.'
    }
    if ($build -lt 17763) { return 'A instalação pelo WinGet requer Windows 10 versão 1809 ou posterior.' }
    $types = @($Processors | Where-Object { $null -ne $_.Architecture } | Select-Object -ExpandProperty Architecture -Unique)
    if ($types.Count -ne 1) { return 'A arquitetura nativa deste PC não foi identificada.' }
    $supported = switch ([int]$types[0]) {
        0 { 'x86' }
        9 { 'x86'; if ($Is64BitOS) { 'x64' } }
        12 {
            if ($Is64BitOS) {
                'arm64'
                'x86'
                if ($build -ge 22000) { 'x64' }
            }
        }
    }
    if ($supported -notcontains $AppArchitecture) {
        return "Os dados deste Windows não confirmam suporte a um aplicativo $AppArchitecture. Confira o executável ou a documentação do fornecedor."
    }
}

function Get-PCReport {
    [CmdletBinding()]
    param(
        [ValidateSet('x86','x64','arm64')][string]$ArquiteturaDoAplicativo,
        [ValidateSet('vcruntime140.dll','vcruntime140_1.dll','msvcp140.dll')][string]$DllAusente
    )

    $ErrorActionPreference = 'Stop'
    if ($env:OS -ne 'Windows_NT') { throw 'Este agente requer Windows.' }
    if ([bool]$DllAusente -ne [bool]$ArquiteturaDoAplicativo) {
        throw 'Informe juntos a DLL indicada no erro e a arquitetura do aplicativo.'
    }

    $facts = [System.Collections.Generic.List[object]]::new()
    $actions = [System.Collections.Generic.List[object]]::new()
    $warnings = [System.Collections.Generic.List[string]]::new()
    function Add-Fact($Group, $Label, $Value) {
        $facts.Add([pscustomobject]@{ Group = $Group; Label = $Label; Value = [string]$Value })
    }
    function Add-Action($Id, $Title, $Reason, $Risk) {
        $actions.Add([pscustomobject]@{ Id = $Id; Title = $Title; Reason = $Reason; Risk = $Risk })
    }
    function Read-Source($Name, [scriptblock]$Read) {
        try { & $Read }
        catch { $warnings.Add("Não foi possível consultar $Name. $($_.Exception.Message)") }
    }

    $os = Read-Source 'o Windows' { Get-CimInstance Win32_OperatingSystem -Property Caption,OSArchitecture,BuildNumber,TotalVisibleMemorySize,FreePhysicalMemory -OperationTimeoutSec 15 }
    if ($os) {
        Add-Fact 'Sistema' 'Windows' "$($os.Caption) ($($os.OSArchitecture), build $($os.BuildNumber))"
        if ($os.TotalVisibleMemorySize -gt 0 -and $null -ne $os.FreePhysicalMemory) {
            $percent = 100 * $os.FreePhysicalMemory / $os.TotalVisibleMemorySize
            Add-Fact 'Desempenho' 'Memória disponível' ('{0:N0}% de {1:N1} GiB' -f $percent, ($os.TotalVisibleMemorySize / 1MB))
            if ($percent -lt 10) {
                Add-Fact 'Desempenho' 'Pouca memória livre' 'Durante a lentidão, veja a coluna Memória no Gerenciador de Tarefas para identificar os aplicativos que mais consomem.'
            }
        }
    }

    $processors = @(Read-Source 'o processador' { Get-CimInstance Win32_Processor -Property Name,Architecture,LoadPercentage -OperationTimeoutSec 15 })
    foreach ($cpu in $processors) {
        Add-Fact 'Desempenho' 'Processador' $cpu.Name
        if ($null -ne $cpu.LoadPercentage -and $cpu.LoadPercentage -ge 0 -and $cpu.LoadPercentage -le 100) {
            Add-Fact 'Desempenho' 'Uso do processador agora' "$($cpu.LoadPercentage)%"
            if ($cpu.LoadPercentage -ge 90) { Add-Fact 'Desempenho' 'CPU muito ocupada nesta leitura' 'Uma amostra isolada não comprova um gargalo. Repita a medição durante a lentidão e compare os processos; nenhuma tarefa será encerrada automaticamente.' }
        }
    }
    foreach ($gpu in (Read-Source 'o vídeo' { Get-CimInstance Win32_VideoController -Property Name,DriverVersion -OperationTimeoutSec 15 })) {
        Add-Fact 'Vídeo' 'Adaptador de vídeo' "$($gpu.Name) • driver $($gpu.DriverVersion)"
    }
    foreach ($disk in (Read-Source 'a saúde dos discos' { Get-PhysicalDisk })) {
        Add-Fact 'Armazenamento' $disk.FriendlyName "$($disk.MediaType) • saúde informada pelo Windows: $($disk.HealthStatus)"
    }
    foreach ($disk in (Read-Source 'os volumes locais' { Get-CimInstance Win32_LogicalDisk -Filter 'DriveType=3' -Property DeviceID,Size,FreeSpace -OperationTimeoutSec 15 })) {
        if ($disk.Size -le 0 -or $null -eq $disk.FreeSpace) { continue }
        Add-Fact 'Armazenamento' "Unidade $($disk.DeviceID)" ('{0:N1} GiB livres de {1:N1} GiB' -f ($disk.FreeSpace / 1GB), ($disk.Size / 1GB))
        if ($disk.DeviceID -eq $env:SystemDrive -and $disk.FreeSpace / $disk.Size -lt 0.1) {
            Add-Action 'AbrirArmazenamento' 'Revisar espaço no disco' 'Menos de 10% de espaço livre na unidade do Windows.' 'Você escolherá os arquivos nas configurações de armazenamento. Revise Downloads e Lixeira antes de confirmar qualquer exclusão permanente.'
            $mapaDeDisco = Read-Source 'a instalação do WinDirStat' { Get-WinDirStatPath }
            if ($mapaDeDisco) {
                Add-Action 'AbrirWinDirStat' 'Ver o que ocupa espaço' 'O disco do Windows está quase cheio. O WinDirStat instalado pode mostrar os arquivos e pastas que mais ocupam espaço.' 'Você escolherá a unidade para analisar. A leitura pode deixar o disco mais lento durante a varredura. Excluir arquivos dentro do WinDirStat pode causar perda de dados ou afetar aplicativos.'
            }
        }
    }
    foreach ($item in (Read-Source 'os aplicativos de inicialização' { Get-CimInstance Win32_StartupCommand -Property Name -OperationTimeoutSec 15 })) {
        Add-Fact 'Inicialização' 'Inicia com o Windows' $item.Name
    }

    Read-Source 'o plano de energia' {
        $powercfg = Join-Path ([Environment]::SystemDirectory) 'powercfg.exe'
        $active = & $powercfg /getactivescheme
        if ($LASTEXITCODE -ne 0 -or !$active) { throw 'O Windows não informou o plano ativo.' }
        $active = ($active -join ' ').Trim()
        $planName = $active
        if ($active -match '\((.+)\)\s*$') { $planName = $Matches[1] }
        Add-Fact 'Energia' 'Plano em uso' $planName
        if ($active -match $script:Economia) {
            $plans = & $powercfg /list
            if ($LASTEXITCODE -ne 0) { throw 'A lista de planos está indisponível.' }
            if ($plans -match $script:Equilibrado) {
                Add-Action 'AtivarEquilibrado' 'Usar o plano Equilibrado' 'O plano Economia de energia está ativo e pode limitar o desempenho.' 'O consumo de bateria, a temperatura e o ruído podem aumentar. Para desfazer, selecione Economia de energia nas Opções de Energia do Painel de Controle.'
            }
        }
    }

    try {
        $network = Get-PCNetworkReport
        foreach ($fact in $network.Facts) { $facts.Add($fact) }
        foreach ($action in $network.Actions) { $actions.Add($action) }
        foreach ($warning in $network.Warnings) { $warnings.Add("Rede: $warning") }
    } catch { $warnings.Add("Rede: a consulta dos adaptadores falhou. $($_.Exception.Message)") }

    try {
        foreach ($wifiAction in (Get-PCWifiActions)) { $actions.Add($wifiAction) }
    } catch { $warnings.Add("Rede: não foi possível consultar o modo de energia do Wi-Fi. $($_.Exception.Message)") }

    $views = @('Registry32')
    if ([Environment]::Is64BitOperatingSystem) { $views += 'Registry64' }
    $beforeRegistry = $warnings.Count
    $installed = @(foreach ($view in $views) { Read-Source "o Visual C++ ($view)" { Get-VCRuntime $view } })
    foreach ($runtime in ($installed | Sort-Object Architecture,Version -Unique)) {
        Add-Fact 'Aplicativos' "Visual C++ $($runtime.Architecture)" "Versão $($runtime.Version)"
    }
    if (!$installed.Count -and $warnings.Count -eq $beforeRegistry) {
        Add-Fact 'Aplicativos' 'Visual C++ v14' 'Nenhuma instalação identificada nas chaves de registro consultadas.'
    }
    if ($DllAusente) {
        $compatibility = Get-PCRuntimeCompatibility $os $processors $ArquiteturaDoAplicativo ([Environment]::Is64BitOperatingSystem)
        if ($compatibility) {
            Add-Fact 'Aplicativos' 'Erro de DLL' $compatibility
        } elseif ($installed.Architecture -contains $ArquiteturaDoAplicativo) {
            Add-Fact 'Aplicativos' 'Erro de DLL' 'O componente já está registrado. Confira a versão exigida pelo fornecedor. Para um aplicativo da Microsoft Store, tente a opção Reparar nas configurações do aplicativo.'
        } elseif ($warnings.Count -ne $beforeRegistry) {
            $warnings.Add('A verificação do Visual C++ ficou incompleta. A instalação depende da leitura do registro.')
        } elseif (!(Get-Command winget.exe -CommandType Application -ErrorAction SilentlyContinue)) {
            $warnings.Add('Para instalar o Visual C++, atualize o Instalador de Aplicativo da Microsoft para obter o WinGet.')
        } else {
            Add-Action "InstalarRuntime-$ArquiteturaDoAplicativo" "Instalar Visual C++ ($ArquiteturaDoAplicativo)" "Você informou um erro de $DllAusente e o componente correspondente não foi localizado." 'O WinGet buscará o pacote na fonte winget e abrirá outra janela, onde você poderá revisar os acordos. O instalador altera bibliotecas compartilhadas, pode pedir permissão de administrador e exigir reinicialização. Salve seu trabalho.'
        }
    }
    [pscustomobject]@{ Facts = $facts.ToArray(); Actions = $actions.ToArray(); Warnings = $warnings.ToArray() }
}

function Invoke-PCAction {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)][ValidateScript({
            $_ -in 'AbrirArmazenamento','AbrirWinDirStat','AtivarEquilibrado','InstalarRuntime-x86','InstalarRuntime-x64','InstalarRuntime-arm64' -or
                $_ -match '^AtivarRSS-[0-9a-f]{8}(-[0-9a-f]{4}){3}-[0-9a-f]{12}$' -or
                $_ -match '^WifiAC-[0-9a-f]{8}(-[0-9a-f]{4}){3}-[0-9a-f]{12}-[123]$'
        })][string]$Id,
        [ValidateSet('x86','x64','arm64')][string]$ArquiteturaDoAplicativo,
        [ValidateSet('vcruntime140.dll','vcruntime140_1.dll','msvcp140.dll')][string]$DllAusente
    )
    $ErrorActionPreference = 'Stop'
    $context = @{}
    foreach ($name in 'DllAusente','ArquiteturaDoAplicativo') {
        if ($PSBoundParameters.ContainsKey($name)) { $context[$name] = $PSBoundParameters[$name] }
    }
    if ($Id -like 'AtivarRSS-*') { return Invoke-PCNetworkAction -Id $Id }
    if ($Id -like 'WifiAC-*') { return Invoke-PCWifiAction -Id $Id }
    $fresh = Get-PCReport @context
    if ($fresh.Actions.Id -notcontains $Id) {
        throw 'Esta sugestão deixou de estar disponível. Faça uma nova verificação para consultar os dados atuais.'
    }
    switch ($Id) {
        'AbrirArmazenamento' {
            Start-Process 'ms-settings:storagesense'
            return 'Configurações de armazenamento abertas. A escolha dos arquivos será feita no Windows.'
        }
        'AbrirWinDirStat' {
            $executable = Get-WinDirStatPath
            if (!$executable) { throw 'O WinDirStat já não está disponível no local de instalação.' }
            Start-Process -FilePath $executable -WorkingDirectory (Split-Path -Parent $executable)
            return 'WinDirStat aberto. Escolha a unidade do Windows para ver o que ocupa espaço.'
        }
        'AtivarEquilibrado' {
            $powercfg = Join-Path ([Environment]::SystemDirectory) 'powercfg.exe'
            $null = & $powercfg /setactive $script:Equilibrado
            if ($LASTEXITCODE -ne 0) { throw 'O Windows recusou a troca de plano. Verifique as permissões da sua conta.' }
            $active = & $powercfg /getactivescheme
            if ($LASTEXITCODE -ne 0 -or !($active -match $script:Equilibrado)) { throw 'Não foi possível confirmar a ativação do plano Equilibrado.' }
            return 'Plano Equilibrado ativado.'
        }
        default {
            $winget = Get-Command winget.exe -CommandType Application | Select-Object -First 1
            $packageId = "Microsoft.VCRedist.2015+.$ArquiteturaDoAplicativo"
            $arguments = @('install','--id',$packageId,'--exact','--source','winget','--interactive')
            $process = Start-Process -FilePath $winget.Source -ArgumentList $arguments -WindowStyle Normal -PassThru -Wait
            try { $status = ([int]$process.ExitCode).ToString('X8') }
            finally { $process.Dispose() }
            switch ($status) {
                '00000000' { }
                '00000BC2' { return 'Instalação concluída. Reinicie o PC quando puder e teste o aplicativo.' }
                '8A150109' { return 'O WinGet solicitou uma reinicialização para concluir a instalação. Salve o trabalho antes de reiniciar.' }
                '8A15010A' { return 'O WinGet precisa de uma reinicialização antes de instalar. Salve o trabalho e verifique o pacote depois de reiniciar.' }
                default { throw "A instalação não foi concluída. O WinGet retornou o código 0x$status." }
            }
            return 'WinGet concluiu a instalação. Abra novamente o aplicativo que apresentou o erro.'
        }
    }
}

Export-ModuleMember -Function Get-PCReport,Invoke-PCAction
