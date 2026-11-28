#requires -Version 5.1

function Get-SourceCacheRoot {
    $local = [Environment]::GetFolderPath([Environment+SpecialFolder]::LocalApplicationData)
    if (![IO.Path]::IsPathRooted($local)) { throw 'O Windows não informou a pasta de dados locais desta conta.' }
    [IO.Path]::Combine($local, 'PCEhance', 'RepairSources')
}

function Assert-CachePath([string]$Path) {
    # Check each existing ancestor before creating, writing or deleting a file.
    $current = [IO.Path]::GetFullPath($Path)
    while ($current) {
        $item = Get-Item -LiteralPath $current -Force -ErrorAction SilentlyContinue
        if ($item -and ($item.Attributes -band [IO.FileAttributes]::ReparsePoint)) {
            throw 'A pasta temporária contém um redirecionamento. A operação foi interrompida.'
        }
        $current = [IO.Path]::GetDirectoryName($current)
    }
}

function ConvertTo-SourceUri([string]$Text) {
    $address = $null
    if (![uri]::TryCreate($Text, [UriKind]::Absolute, [ref]$address) -or
        $address.Scheme -ne 'https' -or !$address.Host -or $address.UserInfo -or
        !$address.IsWellFormedOriginalString()) {
        throw 'Informe um link HTTPS direto para a imagem, sem usuário ou senha no endereço.'
    }
    $address
}

function Assert-SourceNotCancelled([string]$CancelFile) {
    if ($CancelFile -and [IO.File]::Exists($CancelFile)) {
        throw [OperationCanceledException]::new('Download cancelado.')
    }
}

function Wait-SourceTask([Threading.Tasks.Task]$Task, [int]$Seconds, [string]$CancelFile) {
    $watch = [Diagnostics.Stopwatch]::StartNew()
    while (!$Task.IsCompleted) {
        Assert-SourceNotCancelled $CancelFile
        if ($watch.Elapsed.TotalSeconds -ge $Seconds) { throw [TimeoutException]::new('Tempo de espera esgotado.') }
        [void]$Task.Wait(250)
    }
}

function Open-SourceResponse([uri]$Address, [string]$CancelFile) {
    $request = $null
    try {
        $request = [Net.WebRequest]::Create($Address)
        $request.AllowAutoRedirect = $false
        $request.UseDefaultCredentials = $false
        $pending = $request.GetResponseAsync()
        Wait-SourceTask $pending 60 $CancelFile
        [pscustomobject]@{ Request = $request; Response = $pending.GetAwaiter().GetResult() }
    } catch [OperationCanceledException] {
        if ($request) { $request.Abort() }
        throw 'Download cancelado.'
    } catch [TimeoutException] {
        if ($request) { $request.Abort() }
        throw 'A hospedagem levou mais de 60 segundos para responder.'
    } catch {
        $exception = $_.Exception
        while ($exception.InnerException -and $exception -isnot [Net.WebException]) { $exception = $exception.InnerException }
        if ($exception -is [Net.WebException] -and $exception.Response) {
            $status = [int]$exception.Response.StatusCode
            $exception.Response.Dispose()
            throw "A hospedagem recusou o download (HTTP $status). Confira se o link direto ainda é válido."
        }
        throw 'Falha ao acessar a hospedagem por HTTPS. Confira a conexão e o certificado do servidor.'
    }
}

function Get-FinalSourceResponse([uri]$Address, [string]$CancelFile) {
    for ($redirects = 0; $redirects -le 5; $redirects++) {
        Assert-SourceNotCancelled $CancelFile
        $connection = Open-SourceResponse $Address $CancelFile
        $response = $connection.Response
        $status = [int]$response.StatusCode
        if ($status -eq 200) {
            $sourceHost = $Address.IdnHost
            if ($Address.HostNameType -eq 'IPv6') { $sourceHost = '[' + $sourceHost.Trim('[', ']') + ']' }
            if (!$Address.IsDefaultPort) { $sourceHost += ':' + $Address.Port }
            return [pscustomobject]@{ Request = $connection.Request; Response = $response; SourceHost = $sourceHost }
        }
        try {
            if ($status -notin 301,302,303,307,308) { throw "A hospedagem devolveu uma resposta inesperada (HTTP $status)." }
            if ($redirects -eq 5) { throw 'O link excedeu o limite de cinco redirecionamentos.' }
            $location = $response.Headers['Location']
            $next = $null
            if (!$location -or ![uri]::TryCreate($Address, $location, [ref]$next)) {
                throw 'A hospedagem enviou um redirecionamento inválido.'
            }
            $Address = ConvertTo-SourceUri $next.AbsoluteUri
        } finally {
            if ($connection.Request) { $connection.Request.Abort() }
            $response.Dispose()
        }
    }
}

function Get-SourceFreeBytes([string]$Path) {
    $drive = [IO.DriveInfo]::new([IO.Path]::GetPathRoot($Path))
    $drive.AvailableFreeSpace
}

function Remove-PCRepairSource {
    [CmdletBinding()]
    param([Parameter(Mandatory)][string]$Path)
    $ErrorActionPreference = 'Stop'
    $root = [IO.Path]::GetFullPath((Get-SourceCacheRoot))
    if (![IO.Path]::IsPathRooted($Path)) { throw 'O arquivo está fora da área de imagens temporárias do agente.' }
    $full = [IO.Path]::GetFullPath($Path)
    $directory = [IO.Path]::GetDirectoryName($full)
    $id = [guid]::Empty
    if (!$directory -or [IO.Path]::GetFileName($full) -notin 'install.wim','install.esd' -or
        [IO.Path]::GetDirectoryName($directory) -cne $root -or
        ![guid]::TryParseExact([IO.Path]::GetFileName($directory), 'N', [ref]$id)) {
        throw 'O arquivo está fora da área de imagens temporárias do agente.'
    }
    Assert-CachePath $full
    if ([IO.File]::Exists($full)) {
        try {
            # The exclusive handle prevents deletion while DISM or another reader uses the image.
            $file = [IO.FileStream]::new($full, 'Open', 'Read', 'None', 4096, [IO.FileOptions]::DeleteOnClose)
            $file.Dispose()
        } catch { throw 'O arquivo temporário está em uso ou o acesso foi recusado. Tente removê-lo depois.' }
    }
    if ([IO.Directory]::Exists($directory) -and [IO.Directory]::GetFileSystemEntries($directory).Length -eq 0) {
        [IO.Directory]::Delete($directory, $false)
    }
}

function Save-PCRepairSource {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)][string]$Uri,
        [Parameter(Mandatory)][string]$Sha256,
        [Parameter(Mandatory)][ValidateSet('WIM','ESD')][string]$Format,
        [string]$CancelFile
    )
    $ErrorActionPreference = 'Stop'
    Assert-SourceNotCancelled $CancelFile
    $address = ConvertTo-SourceUri $Uri
    $expected = $Sha256.Trim()
    if ($expected -notmatch '\A[0-9a-fA-F]{64}\z') { throw 'O SHA-256 da imagem precisa ter 64 caracteres hexadecimais.' }

    $root = Get-SourceCacheRoot
    $directory = [IO.Path]::Combine($root, [guid]::NewGuid().ToString('N'))
    $path = [IO.Path]::Combine($directory, ('install.' + $Format.ToLowerInvariant()))
    Assert-CachePath $directory
    $limit = 32GB
    $reserve = 2GB
    $complete = $false
    $createdDirectory = $false
    $createdFile = $false
    $activity = 'Baixando a imagem do Windows'
    $connection = $null
    $response = $null
    $inputStream = $null
    $outputStream = $null
    $hash = $null
    try {
        Write-Progress -Activity $activity -Status 'Aguardando a hospedagem…' -PercentComplete -1
        $connection = Get-FinalSourceResponse $address $CancelFile
        $response = $connection.Response
        Assert-SourceNotCancelled $CancelFile
        $length = [long]$response.ContentLength
        if ($length -gt $limit) { throw 'A imagem excede o limite de download de 32 GiB.' }
        $remaining = Get-SourceFreeBytes $root
        if ($remaining -lt $reserve + [math]::Max([long]0, $length)) {
            throw 'Espaço insuficiente na unidade do perfil. Reserve o tamanho da imagem e mais 2 GiB livres para o download.'
        }
        if ([IO.Directory]::Exists($directory)) { throw 'A pasta temporária já existe. Repita o download.' }
        $null = [IO.Directory]::CreateDirectory($directory)
        $createdDirectory = $true
        Assert-CachePath $path
        $outputStream = [IO.File]::Open($path, 'CreateNew', 'Write', 'None')
        $createdFile = $true
        $hash = [Security.Cryptography.SHA256]::Create()
        try { $inputStream = $response.GetResponseStream() }
        catch { throw 'O servidor interrompeu o download antes do conteúdo da imagem.' }
        $buffer = [byte[]]::new(1MB)
        $header = [byte[]]::new(44)
        $total = [long]0
        $checkedAt = [long]0
        $progressWatch = [Diagnostics.Stopwatch]::StartNew()
        $sentProgress = $false
        while ($true) {
            Assert-SourceNotCancelled $CancelFile
            try {
                $pending = $inputStream.ReadAsync($buffer, 0, $buffer.Length)
                if (!$pending.IsCompleted) { Wait-SourceTask $pending 90 $CancelFile }
                $read = $pending.GetAwaiter().GetResult()
            } catch [OperationCanceledException] { throw 'Download cancelado.' }
            catch [TimeoutException] { throw 'O servidor passou 90 segundos sem enviar novos dados.' }
            catch { throw 'O download da imagem foi interrompido. Verifique a conexão e tente novamente.' }
            if ($read -eq 0) { break }
            if ($total -lt $header.Length) {
                $copied = [int][math]::Min($header.Length - $total, $read)
                [Array]::Copy($buffer, 0, $header, [int]$total, $copied)
                if ($total + $copied -ge 8 -and [BitConverter]::ToString($header, 0, 8) -ne '4D-53-57-49-4D-00-00-00') {
                    throw 'O arquivo recebido não tem o cabeçalho de uma imagem WIM ou ESD.'
                }
                # On-disk WIM header: part_number (0x28), total_parts (0x2A), little-endian.
                if ($total + $copied -eq $header.Length -and
                    ([BitConverter]::ToUInt16($header, 40) -ne 1 -or [BitConverter]::ToUInt16($header, 42) -ne 1)) {
                    throw 'Forneça uma imagem completa em um único arquivo WIM ou ESD. Partes de um conjunto SWM não servem como fonte individual.'
                }
            }
            $total += $read
            if ($total -gt $limit -or ($length -ge 0 -and $total -gt $length)) {
                throw 'O download excedeu o tamanho anunciado ou o limite de 32 GiB.'
            }
            # Recheck space while streaming, including responses without Content-Length.
            if ($total - $checkedAt -ge 32MB -or $remaining -lt $reserve + $read) {
                $remaining = Get-SourceFreeBytes $root
                $checkedAt = $total
            }
            if ($remaining -lt $reserve + $read) { throw 'O download foi interrompido para preservar 2 GiB livres na unidade do perfil.' }
            $outputStream.Write($buffer, 0, $read)
            $remaining -= $read
            $null = $hash.TransformBlock($buffer, 0, $read, $buffer, 0)
            if (!$sentProgress -or $progressWatch.Elapsed.TotalSeconds -ge 1) {
                $status = '{0:N1} MiB recebidos' -f ($total / 1MB)
                $percent = -1
                if ($length -gt 0) {
                    $status += ' de {0:N1} MiB' -f ($length / 1MB)
                    $percent = [int][math]::Floor(100 * $total / $length)
                }
                Write-Progress -Activity $activity -Status $status -PercentComplete $percent
                $progressWatch.Restart()
                $sentProgress = $true
            }
        }
        Assert-SourceNotCancelled $CancelFile
        if ($length -ge 0 -and $total -ne $length) { throw 'O tamanho recebido difere do tamanho informado pelo servidor.' }
        $null = $hash.TransformFinalBlock([byte[]]::new(0), 0, 0)
        $actual = [BitConverter]::ToString($hash.Hash).Replace('-', '')
        if ($actual -ne $expected) { throw 'O SHA-256 recebido difere do valor informado. A imagem foi rejeitada.' }
        $headerSize = [BitConverter]::ToUInt32($header, 8)
        if ($total -lt $header.Length -or $headerSize -lt $header.Length -or $headerSize -gt $total) {
            throw 'O cabeçalho da imagem WIM ou ESD está incompleto ou é inválido.'
        }
        $outputStream.Dispose()
        $outputStream = $null
        $complete = $true
        [pscustomobject]@{ Path = $path; Directory = $directory; Format = $Format.ToUpperInvariant(); Sha256 = $actual; SourceHost = $connection.SourceHost }
    } finally {
        # On .NET Framework, abort an outstanding asynchronous read before disposing its stream.
        if (!$complete -and $connection -and $connection.Request) { $connection.Request.Abort() }
        foreach ($resource in @($hash, $outputStream, $inputStream, $response)) {
            if ($null -ne $resource) {
                try { $resource.Dispose() } catch { Write-Warning 'Falha ao fechar um recurso de download.' }
            }
        }
        if ($createdDirectory -and !$complete) {
            try {
                if ($createdFile) { Remove-PCRepairSource -Path $path }
                elseif ([IO.Directory]::GetFileSystemEntries($directory).Length -eq 0) {
                    [IO.Directory]::Delete($directory, $false)
                }
            } catch { Write-Warning 'A pasta temporária não pôde ser limpa após a interrupção do download.' }
        }
        Write-Progress -Activity $activity -Completed
    }
}
Export-ModuleMember -Function Save-PCRepairSource, Remove-PCRepairSource
