#requires -Version 5.1

function Get-PCExecutableArchitecture {
    [CmdletBinding()]
    param([Parameter(Mandatory)][ValidateNotNullOrEmpty()][string]$LiteralPath)

    $ErrorActionPreference = 'Stop'
    $invalid = 'Cabeçalho de executável inválido ou incompleto. Confira o arquivo selecionado.'
    $uncertain = 'A arquitetura deste aplicativo não pode ser determinada com segurança. Consulte o fornecedor e escolha a arquitetura manualmente.'
    $provider = $null
    $drive = $null
    $path = $ExecutionContext.SessionState.Path.GetUnresolvedProviderPathFromPSPath($LiteralPath, [ref]$provider, [ref]$drive)
    if ($provider.Name -ne 'FileSystem' -or [IO.Path]::GetExtension($path) -ne '.exe' -or $path -match '^[\\/]{2}') {
        throw 'Escolha um arquivo .exe em uma unidade local.'
    }
    if ($env:OS -eq 'Windows_NT' -and ([IO.DriveInfo]::new([IO.Path]::GetPathRoot($path))).DriveType -eq 'Network') {
        throw 'Escolha um arquivo .exe em uma unidade local.'
    }

    $stream = $null
    $reader = $null
    try {
        $stream = [IO.File]::Open($path, 'Open', 'Read', 'Read')
        $reader = [IO.BinaryReader]::new($stream)
        if ($stream.Length -lt 64 -or $reader.ReadUInt16() -ne 0x5a4d) { throw $invalid }
        $stream.Position = 60
        [long]$pe = $reader.ReadUInt32()
        if ($pe -lt 64 -or $pe -gt 1MB -or $pe + 24 -gt $stream.Length) { throw $invalid }
        $stream.Position = $pe
        if ($reader.ReadUInt32() -ne 0x4550) { throw $invalid }
        $machine = $reader.ReadUInt16()
        $sectionCount = $reader.ReadUInt16()
        $stream.Position = $pe + 20
        $optionalSize = $reader.ReadUInt16()
        $flags = $reader.ReadUInt16()
        $optional = $stream.Position
        $sections = $optional + $optionalSize
        $tableEnd = $sections + 40 * $sectionCount
        if ($sectionCount -lt 1 -or $sectionCount -gt 96 -or $optionalSize -gt 4096 -or $tableEnd -gt $stream.Length) { throw $invalid }
        if (!($flags -band 2) -or ($flags -band 0x2000)) { throw 'Escolha o executável principal (.exe) do aplicativo.' }

        $magic = $reader.ReadUInt16()
        switch ($machine) {
            0x14c  { $arch = 'x86' }
            0x8664 { $arch = 'x64' }
            0xaa64 { $arch = 'arm64' }
            default { throw $uncertain }
        }
        $is32 = $arch -eq 'x86'
        $dirStart = if ($is32) { 96 } else { 112 }
        if (($is32 -and $magic -ne 0x10b) -or (!$is32 -and $magic -ne 0x20b) -or $optionalSize -lt $dirStart) { throw $invalid }

        $stream.Position = $optional + 60
        [long]$headerSize = $reader.ReadUInt32()
        if ($headerSize -lt $tableEnd -or $headerSize -gt $stream.Length) { throw $invalid }
        $stream.Position = $optional + $dirStart - 4
        $dirCount = $reader.ReadUInt32()
        if ($dirCount -gt 16 -or $dirStart + $dirCount * 8 -gt $optionalSize) { throw $invalid }
        if ($dirCount -gt 14) {
            $stream.Position = $optional + $dirStart + 14 * 8
            if ($reader.ReadUInt64() -ne 0) { throw "Executável .NET detectado. $uncertain" }
        }

        # Hybrid executables can advertise an ordinary COFF machine type. Inspect
        # the load configuration for CHPE metadata and dynamic relocation data.
        [long]$configRva = 0
        [long]$configSize = 0
        if ($dirCount -gt 10) {
            $stream.Position = $optional + $dirStart + 10 * 8
            $configRva = $reader.ReadUInt32()
            $configSize = $reader.ReadUInt32()
            if (($configRva -eq 0) -ne ($configSize -eq 0)) { throw $invalid }
        }
        $configFileOffset = $null
        $configAvailable = 0
        for ($index = 0; $index -lt $sectionCount; $index++) {
            $stream.Position = $sections + 40 * $index + 8
            [long]$virtualSize = $reader.ReadUInt32()
            [long]$sectionRva = $reader.ReadUInt32()
            [long]$rawSize = $reader.ReadUInt32()
            [long]$rawOffset = $reader.ReadUInt32()
            if ($rawSize -gt 0 -and ($rawOffset -lt $headerSize -or $rawOffset + $rawSize -gt $stream.Length)) { throw $invalid }
            if ($configRva -gt 0 -and $configRva -ge $sectionRva -and $configRva + $configSize -le $sectionRva + [Math]::Min($rawSize, $virtualSize)) {
                if ($null -ne $configFileOffset) { throw $invalid }
                $configFileOffset = $rawOffset + $configRva - $sectionRva
                $configAvailable = [Math]::Min($rawSize, $virtualSize) - ($configRva - $sectionRva)
            }
        }

        if ($configRva) {
            if ($null -eq $configFileOffset -or $configSize -lt 4) { throw $invalid }
            $stream.Position = $configFileOffset
            $declared = $reader.ReadUInt32()
            if ($declared -lt 4 -or $declared -gt $configAvailable) { throw $invalid }
            $pointerSize = if ($is32) { 4 } else { 8 }
            $dynamicPointer = if ($is32) { 120 } else { 192 }
            $dynamicOffset = if ($is32) { 136 } else { 224 }
            foreach ($offset in $dynamicPointer, ($dynamicPointer + $pointerSize), $dynamicOffset) {
                if ($declared -le $offset) { continue }
                $width = if ($offset -eq $dynamicOffset) { 4 } else { $pointerSize }
                if ($declared -lt $offset + $width) { throw $invalid }
                $stream.Position = $configFileOffset + $offset
                $value = if ($width -eq 4) { $reader.ReadUInt32() } else { $reader.ReadUInt64() }
                if ($value -ne 0) { throw $uncertain }
            }
        }
        return $arch
    } catch [System.IO.IOException] {
        throw "Não foi possível ler o executável. Confira o arquivo e as permissões de leitura."
    } catch [System.UnauthorizedAccessException] {
        throw 'Sem permissão para ler este executável.'
    } finally {
        if ($reader) { $reader.Dispose() }
        elseif ($stream) { $stream.Dispose() }
    }
}
Export-ModuleMember -Function Get-PCExecutableArchitecture
