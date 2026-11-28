#requires -Version 5.1

function Get-RepairSourceFile {
    param([Parameter(Mandatory)][string]$LiteralPath)
    $item = Get-Item -LiteralPath $LiteralPath -Force -ErrorAction Stop
    if ($item -isnot [IO.FileInfo] -or $item.Extension -notin '.wim','.esd') {
        throw 'Escolha uma imagem de instalação WIM ou ESD.'
    }
    if ($item.FullName -notmatch '^[A-Za-z]:\\[^:"\r\n]+$' -or
        ([IO.DriveInfo]::new($item.Directory.Root.FullName)).DriveType -eq 'Network') {
        throw 'A imagem deve estar em um disco local, em um caminho comum do Windows.'
    }
    if ($item.Attributes -band [IO.FileAttributes]::ReparsePoint) {
        throw 'Escolha o arquivo da imagem diretamente no disco.'
    }
    for ($parent = $item.Directory; $parent; $parent = $parent.Parent) {
        if ($parent.Attributes -band [IO.FileAttributes]::ReparsePoint) {
            throw 'O caminho da imagem passa por uma pasta redirecionada. Use uma pasta local comum.'
        }
    }
    return $item
}

function Get-RepairWimXml {
    param([string]$Path)
    if (-not ('PCEhance.NativeImaging' -as [type])) {
        Add-Type -TypeDefinition @'
using System;
using System.ComponentModel;
using System.IO;
using System.Runtime.InteropServices;

namespace PCEhance {
    public static class NativeImaging {
        [DefaultDllImportSearchPaths(DllImportSearchPath.System32)]
        [DllImport("wimgapi.dll", CharSet=CharSet.Unicode, ExactSpelling=true, SetLastError=true)]
        private static extern IntPtr WIMCreateFile(string path, uint access, uint disposition, uint flags, uint compression, out uint result);

        [DefaultDllImportSearchPaths(DllImportSearchPath.System32)]
        [DllImport("wimgapi.dll", ExactSpelling=true, SetLastError=true)]
        private static extern bool WIMGetImageInformation(IntPtr image, out IntPtr xml, out uint bytes);

        [DefaultDllImportSearchPaths(DllImportSearchPath.System32)]
        [DllImport("wimgapi.dll", ExactSpelling=true)]
        private static extern bool WIMCloseHandle(IntPtr image);

        public static string ReadMetadata(string path) {
            uint result;
            // Query access, OPEN_EXISTING. The ESD flag supports solid/chunked installation media.
            uint flags = String.Equals(Path.GetExtension(path), ".esd", StringComparison.OrdinalIgnoreCase) ? 0x20000000u : 0;
            IntPtr image = WIMCreateFile(path, 0, 3, flags, 0, out result);
            if (image == IntPtr.Zero || image == new IntPtr(-1)) {
                throw new Win32Exception(Marshal.GetLastWin32Error());
            }
            IntPtr xml = IntPtr.Zero;
            try {
                uint bytes;
                if (!WIMGetImageInformation(image, out xml, out bytes)) {
                    throw new Win32Exception(Marshal.GetLastWin32Error());
                }
                if (xml == IntPtr.Zero || bytes < 2 || bytes > 16 * 1024 * 1024 || (bytes % 2) != 0) {
                    throw new InvalidDataException("O catálogo da imagem tem tamanho inválido.");
                }
                return Marshal.PtrToStringUni(xml, checked((int)bytes / 2)).TrimStart('\uFEFF').TrimEnd('\0');
            } finally {
                // WIMGetImageInformation uses LocalAlloc; FreeHGlobal releases that buffer with LocalFree.
                if (xml != IntPtr.Zero) Marshal.FreeHGlobal(xml);
                WIMCloseHandle(image);
            }
        }
    }
}
'@
    }
    try { return [PCEhance.NativeImaging]::ReadMetadata($Path) }
    catch {
        $issue = $_.Exception.GetBaseException()
        if ($issue -is [DllNotFoundException] -or $issue -is [EntryPointNotFoundException]) {
            throw 'A biblioteca de imagens do Windows está indisponível. Você ainda pode revisar o reparo pelo Windows Update.'
        }
        if ($issue -is [ComponentModel.Win32Exception]) {
            throw "O Windows não conseguiu ler o catálogo da imagem (código $($issue.NativeErrorCode)). Confira se o arquivo é uma imagem de instalação WIM ou ESD completa e legível."
        }
        throw
    }
}

function Get-PCRepairRequirements {
    [CmdletBinding()]
    param()
    $ErrorActionPreference = 'Stop'
    if ($env:OS -ne 'Windows_NT') { throw 'A identificação da instalação requer Windows.' }
    try {
        $current = Get-CimInstance Win32_OperatingSystem -ErrorAction Stop
        if (!$current -or $current.ProductType -ne 1) { throw 'O reparo está previsto para o Windows cliente.' }
        $processors = @(Get-CimInstance Win32_Processor -ErrorAction Stop | Select-Object -ExpandProperty Architecture -Unique)
        if ($processors.Count -ne 1) { throw 'Arquitetura do Windows indisponível.' }
        $architectures = @{ '0' = 'x86'; '9' = 'x64'; '12' = 'arm64' }
        $registryView = if ([Environment]::Is64BitOperatingSystem) { 'Registry64' } else { 'Registry32' }
        $base = [Microsoft.Win32.RegistryKey]::OpenBaseKey('LocalMachine', $registryView)
        try {
            $versionKey = $base.OpenSubKey('SOFTWARE\Microsoft\Windows NT\CurrentVersion')
            try {
                $edition = $versionKey.GetValue('EditionID')
                $revision = $versionKey.GetValue('UBR')
            } finally { if ($versionKey) { $versionKey.Dispose() } }
            $languageKey = $base.OpenSubKey('SYSTEM\CurrentControlSet\Control\Nls\Language')
            try {
                $lcid = $languageKey.GetValue('InstallLanguage')
                if (!$lcid) { throw 'Idioma de instalação indisponível.' }
                $baseLanguage = [Globalization.CultureInfo]::GetCultureInfo([Convert]::ToInt32($lcid, 16)).Name
            } finally { if ($languageKey) { $languageKey.Dispose() } }
            $muiKey = $base.OpenSubKey('SYSTEM\CurrentControlSet\Control\MUI\UILanguages')
            try { $languages = @(@($baseLanguage) + $muiKey.GetSubKeyNames() | Sort-Object -Unique) }
            finally { if ($muiKey) { $muiKey.Dispose() } }
        } finally { $base.Dispose() }

        $version = [version]$current.Version
        $arch = $architectures[[string]$processors[0]]
        # A PC with a 64-bit processor can run 32-bit Windows.
        if (![Environment]::Is64BitOperatingSystem -and $arch -eq 'x64') { $arch = 'x86' }
        if ($version.Major -ne 10 -or $version.Build -lt 10240 -or $null -eq $revision -or !$edition -or !$arch -or !$baseLanguage) {
            throw 'Não foi possível identificar esta instalação do Windows 10 ou 11 por completo.'
        }
        [pscustomobject]@{
            Architecture = $arch
            Edition = $edition
            Version = [version]::new($version.Major, $version.Minor, $version.Build, $revision)
            Languages = $languages
        }
    } catch {
        throw "Não foi possível confirmar os requisitos da mídia para este PC. Detalhes da consulta: $($_.Exception.Message)"
    }
}

function ConvertFrom-RepairCatalog {
    param([string]$Xml, $SystemInfo)
    $settings = [Xml.XmlReaderSettings]::new()
    $settings.DtdProcessing = [Xml.DtdProcessing]::Prohibit
    $settings.XmlResolver = $null
    $settings.MaxCharactersInDocument = 8MB
    $inputText = [IO.StringReader]::new($Xml)
    try {
        $reader = [Xml.XmlReader]::Create($inputText, $settings)
        try {
            $document = [Xml.XmlDocument]::new()
            $document.XmlResolver = $null
            $document.Load($reader)
        } finally { $reader.Dispose() }
    } finally { $inputText.Dispose() }

    $entries = $document.SelectNodes('/WIM/IMAGE')
    if (!$entries.Count) { throw 'O catálogo da imagem não contém edições do Windows.' }
    $indices = [Collections.Generic.HashSet[int]]::new()
    $architectures = @{ '0' = 'x86'; '9' = 'x64'; '12' = 'arm64' }
    foreach ($entry in $entries) {
        $index = 0
        if (![int]::TryParse($entry.GetAttribute('INDEX'), [ref]$index) -or $index -lt 1 -or !$indices.Add($index)) {
            throw 'O catálogo da imagem contém um índice inválido ou repetido.'
        }
        $windows = $entry.SelectSingleNode('WINDOWS')
        $name = $entry.SelectSingleNode('NAME').InnerText
        $edition = $architecture = $version = $installationType = $null
        $languages = @()
        if ($windows) {
            $edition = $windows.SelectSingleNode('EDITIONID').InnerText
            $architecture = $architectures[[string]$windows.SelectSingleNode('ARCH').InnerText]
            $installationType = $windows.SelectSingleNode('INSTALLATIONTYPE').InnerText
            $languages = @($windows.SelectNodes('LANGUAGES/LANGUAGE') | ForEach-Object { $_.InnerText } | Where-Object { $_ })
            $versionParts = foreach ($part in 'MAJOR','MINOR','BUILD','SPBUILD') {
                [string]$windows.SelectSingleNode("VERSION/$part").InnerText
            }
            $candidate = $null
            if ([version]::TryParse(($versionParts -join '.'), [ref]$candidate) -and $candidate.Revision -ge 0) { $version = $candidate }
        }
        $reason = if (!$name -or !$edition -or !$architecture -or !$version -or !$installationType -or !$languages.Count) { 'A imagem tem metadados incompletos.' }
            elseif (!$SystemInfo) { 'Os dados necessários para comparar com o Windows atual estão indisponíveis.' }
            elseif ($installationType -ne 'Client' -or $edition -ne $SystemInfo.Edition) { "Esta instalação requer a edição $($SystemInfo.Edition) do Windows cliente." }
            elseif ($architecture -ne $SystemInfo.Architecture) { "Esta instalação requer arquitetura $($SystemInfo.Architecture)." }
            elseif ($version.Major -ne $SystemInfo.Version.Major -or $version.Minor -ne $SystemInfo.Version.Minor -or $version.Build -ne $SystemInfo.Version.Build) { "Esta instalação requer a compilação $($SystemInfo.Version.Build)." }
            elseif ($version.Revision -lt $SystemInfo.Version.Revision) { "A revisão da fonte é anterior à do Windows ($($SystemInfo.Version.Revision))." }
            elseif (@($SystemInfo.Languages | Where-Object { $languages -notcontains $_ }).Count -gt 0) { "A fonte deve incluir os idiomas instalados: $($SystemInfo.Languages -join ', ')." }
            else { '' }
        [pscustomobject]@{
            Index = $index
            Name = $name
            Architecture = $architecture
            Edition = $edition
            Version = [string]$version
            Languages = $languages
            Compatible = !$reason
            Reason = if ($reason) { $reason } else { 'Edição, arquitetura, compilação, revisão e idiomas correspondem aos requisitos.' }
        }
    }
}

function Get-PCRepairImages {
    [CmdletBinding()]
    param([Parameter(Mandatory)][string]$LiteralPath)
    $ErrorActionPreference = 'Stop'
    if ($env:OS -ne 'Windows_NT') { throw 'A leitura de WIM e ESD requer Windows.' }
    $file = Get-RepairSourceFile $LiteralPath
    try { $hostInfo = Get-PCRepairRequirements } catch { $hostInfo = $null }
    $xml = Get-RepairWimXml $file.FullName
    # Finish validating all indices before releasing any actionable entries.
    $entries = @(ConvertFrom-RepairCatalog $xml $hostInfo)
    $entries
}

function Get-RepairDismPath {
    $windows = [Environment]::GetFolderPath([Environment+SpecialFolder]::Windows)
    $directory = if ([Environment]::Is64BitOperatingSystem -and ![Environment]::Is64BitProcess) { 'Sysnative' } else { 'System32' }
    $path = [IO.Path]::Combine($windows, $directory, 'Dism.exe')
    if (![IO.File]::Exists($path)) { throw 'O DISM nativo do Windows está indisponível.' }
    return $path
}

function Get-HealthQueryArguments([bool]$FullScan) {
    # Only the two fixed switches below may enter the elevated command. It receives
    # no paths, image names, URIs, credentials or other values from the caller.
    $command = @'
$ErrorActionPreference = 'Stop'
try {
    $env:PSModulePath = [IO.Path]::Combine($PSHOME,'Modules')
    Microsoft.PowerShell.Core\Import-Module ([IO.Path]::Combine($PSHOME,'Modules','Dism','Dism.psd1'))
    $outcome = Dism\Repair-WindowsImage -Online HEALTH_SWITCH -NoRestart
    $code = switch ([string]$outcome.ImageHealthState) {
        'Healthy' { 201 }
        'Repairable' { 202 }
        'NonRepairable' { 203 }
        default { exit 204 }
    }
    if ($outcome.RestartNeeded) { $code += 10 }
    exit $code
} catch { exit 204 }
'@
    $healthSwitch = if ($FullScan) { '-ScanHealth' } else { '-CheckHealth' }
    @('-NoLogo','-NoProfile','-NonInteractive','-Command', ('"' + $command.Replace('HEALTH_SWITCH',$healthSwitch) + '"'))
}

function Read-HealthQueryResult([int]$Code, [bool]$FullScan) {
    # These are reserved return values of our fixed PowerShell command, not DISM error codes.
    $restart = $Code -in 211,212,213
    $stateCode = if ($restart) { $Code - 10 } else { $Code }
    $healthy = if ($FullScan) { 'A varredura terminou. O DISM classificou o repositório de componentes como íntegro.' }
        else { 'O Windows não tem registro de corrupção no repositório de componentes. Para examinar os arquivos, use a verificação completa.' }
    $state = switch ($stateCode) {
        201 { 'Healthy' }
        202 { 'Repairable' }
        203 { 'NonRepairable' }
        default { 'Unknown' }
    }
    $message = switch ($state) {
        'Healthy' { $healthy }
        'Repairable' { 'O Windows identificou corrupção reparável. Você pode revisar as opções de reparo pelo Windows Update ou com uma imagem compatível.' }
        'NonRepairable' { 'O Windows classificou o repositório como irrecuperável pelo DISM. Preserve seus arquivos e consulte as opções de recuperação do Windows.' }
        default { 'O Windows não retornou um diagnóstico de integridade. Consulte %windir%\Logs\DISM\dism.log.' }
    }
    $completed = $state -ne 'Unknown'
    [pscustomobject]@{
        Success = $completed
        RestartRequired = $restart
        Message = $message
        ExitCode = if ($completed) { 0 } else { $Code }
        HealthState = $state
    }
}

function Invoke-PCWindowsRepair {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)][ValidateSet('CheckHealth','ScanHealth','WindowsUpdate','Image')][string]$Mode,
        [string]$LiteralPath,
        [ValidateRange(1,2147483647)][int]$Index,
        [ValidatePattern('\A[0-9a-fA-F]{64}\z')][string]$Sha256
    )
    $ErrorActionPreference = 'Stop'
    if ($env:OS -ne 'Windows_NT') { throw 'O reparo requer Windows.' }
    $dism = Get-RepairDismPath
    $systemDirectory = [IO.Path]::GetDirectoryName($dism)
    $executable = $dism
    $query = $Mode -in 'CheckHealth','ScanHealth'
    $arguments = @('/Online','/Cleanup-Image','/NoRestart')
    $lock = $null
    try {
        if ($Mode -eq 'Image') {
            if (!$LiteralPath -or !$Index -or !$Sha256) { throw 'Informe a imagem, o índice e o SHA-256 publicado pelo fornecedor.' }
            $file = Get-RepairSourceFile $LiteralPath
            # Keep the verified file open for reading throughout inspection, UAC and DISM.
            $lock = [IO.File]::Open($file.FullName, 'Open', 'Read', 'Read')
            $digest = (Get-FileHash -InputStream $lock -Algorithm SHA256).Hash
            if ($digest -ne $Sha256) { throw 'O SHA-256 da imagem difere do esperado. O reparo foi interrompido.' }
            $selection = @(Get-PCRepairImages -LiteralPath $file.FullName | Where-Object Index -eq $Index)
            if ($selection.Count -ne 1) { throw 'O índice selecionado não existe na imagem.' }
            if (!$selection[0].Compatible) { throw "O índice selecionado é incompatível. $($selection[0].Reason)" }
            $format = $file.Extension.Substring(1).ToLowerInvariant()
            $arguments += @('/RestoreHealth', ('"/Source:{0}:{1}:{2}"' -f $format,$file.FullName,$Index), '/LimitAccess')
        } else {
            if ($PSBoundParameters.ContainsKey('LiteralPath') -or $PSBoundParameters.ContainsKey('Index') -or $PSBoundParameters.ContainsKey('Sha256')) {
                throw 'Os parâmetros de uma imagem só podem ser usados no modo Image.'
            }
            if ($query) {
                $executable = [IO.Path]::Combine($systemDirectory, 'WindowsPowerShell', 'v1.0', 'powershell.exe')
                $arguments = Get-HealthQueryArguments ($Mode -eq 'ScanHealth')
            } else { $arguments += '/RestoreHealth' }
        }
        try {
            $process = Start-Process -FilePath $executable -Verb RunAs -ArgumentList $arguments -WorkingDirectory ([IO.Path]::GetDirectoryName($systemDirectory)) -WindowStyle Hidden -Wait -PassThru
            try {
                $code = $process.ExitCode
                if ($null -eq $code) { throw 'O Windows não informou o código final da operação. Consulte %windir%\Logs\DISM\dism.log antes de tentar novamente.' }
            } finally { if ($process) { $process.Dispose() } }
        } catch {
            $exception = $_.Exception
            $cancelled = $false
            # Some Windows PowerShell versions retain the translated Win32 error text
            # without its type. Compare with the message from this OS in the current locale.
            $cancelMessage = [ComponentModel.Win32Exception]::new(1223).Message
            while ($exception -and !$cancelled) {
                $cancelled = ($exception -is [ComponentModel.Win32Exception] -and $exception.NativeErrorCode -eq 1223) -or
                    ($exception -is [InvalidOperationException] -and $exception.Message.Contains($cancelMessage))
                $exception = $exception.InnerException
            }
            if (!$cancelled) { throw }
            $code = 1223
        }
    } finally { if ($lock) { $lock.Dispose() } }
    if ($query -and $code -ne 1223) { return Read-HealthQueryResult $code ($Mode -eq 'ScanHealth') }
    $log = '%windir%\Logs\DISM\dism.log'
    $message = switch ($code) {
        0 { 'O DISM concluiu o reparo do repositório de componentes do Windows.' }
        3010 { 'O DISM concluiu a operação e informou que é necessário reiniciar. Salve seu trabalho antes de reiniciar o computador.' }
        1223 { 'A operação foi cancelada na confirmação do Windows.' }
        default {
            $hex = ([int]$code).ToString('X8')
            $advice = switch ($hex) {
                '800F081F' { 'O DISM não encontrou os componentes necessários na fonte.' }
                '800F0906' { 'O DISM não conseguiu baixar os componentes necessários.' }
                '800F0954' { 'Confira com o administrador a política de fontes de reparo do Windows.' }
                '800F0823' { 'O Windows informou que precisa de uma pilha de manutenção mais recente. Confira as atualizações do sistema com o administrador.' }
                '80070070' { 'O espaço no disco foi insuficiente para o reparo.' }
                '00000070' { 'O espaço no disco foi insuficiente para o reparo.' }
                '800700AA' { 'O Windows informou que o recurso está ocupado. Aguarde o término de outra manutenção em andamento antes de repetir.' }
                default { 'O DISM não concluiu a operação.' }
            }
            "$advice Código 0x$hex. Consulte $log."
        }
    }
    [pscustomobject]@{ Success = $code -in 0,3010; RestartRequired = $code -eq 3010; Message = $message; ExitCode = $code; HealthState = $null }
}

Export-ModuleMember -Function Get-PCRepairImages,Get-PCRepairRequirements,Invoke-PCWindowsRepair
