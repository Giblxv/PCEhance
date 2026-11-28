#requires -Version 5.1
# Fixtures sintéticas com cabeçalhos PE e uma seção de dados, sem código executável.
$ErrorActionPreference = 'Stop'
Import-Module (Join-Path (Split-Path $PSScriptRoot -Parent) 'PCEhance.Arquitetura.psm1') -Force
$directory = [IO.Directory]::CreateDirectory((Join-Path ([IO.Path]::GetTempPath()) ([guid]::NewGuid().ToString('N'))))
$file = Join-Path $directory.FullName 'Aplicativo [teste].exe'

function New-Header([int]$Machine, [bool]$Is32) {
    $bytes = [byte[]]::new(1024)
    $memory = [IO.MemoryStream]::new($bytes)
    $writer = [IO.BinaryWriter]::new($memory)
    try {
        $writer.Write([uint16]0x5a4d)
        $memory.Position = 60
        $writer.Write([uint32]128)
        $memory.Position = 128
        $writer.Write([uint32]0x4550)
        $writer.Write([uint16]$Machine)
        $writer.Write([uint16]1)
        $size = if ($Is32) { 224 } else { 240 }
        $memory.Position = 148
        $writer.Write([uint16]$size)
        $writer.Write([uint16]2)
        $magic = if ($Is32) { 0x10b } else { 0x20b }
        $writer.Write([uint16]$magic)
        $memory.Position = 152 + 60
        $writer.Write([uint32]512)
        $memory.Position = 152 + $size - 16 * 8 - 4
        $writer.Write([uint32]16)
        $memory.Position = 152 + $size + 8
        foreach ($sectionField in 512,4096,512,512) { $writer.Write([uint32]$sectionField) }
        return ,$bytes
    } finally { $writer.Dispose() }
}

function Expect-Rejection([byte[]]$Bytes, [string]$Reason) {
    [IO.File]::WriteAllBytes($file, $Bytes)
    try { $null = Get-PCExecutableArchitecture -LiteralPath $file }
    catch {
        if ($_.Exception.Message -notlike "*$Reason*") { throw }
        return
    }
    throw "O leitor deveria ter recusado o arquivo pelo motivo: $Reason"
}

try {
    foreach ($sample in @(@(0x14c,'x86'), @(0x8664,'x64'), @(0xaa64,'arm64'))) {
        [IO.File]::WriteAllBytes($file, (New-Header $sample[0] ($sample[1] -eq 'x86')))
        if ((Get-PCExecutableArchitecture -LiteralPath $file) -ne $sample[1]) { throw "Arquitetura incorreta para $($sample[1])." }
    }

    $bytes = New-Header 0x14c $true
    $bytes[152 + 96 + 14 * 8 + 1] = 16  # Diretório CLR.
    Expect-Rejection $bytes '.NET'
    Expect-Rejection (New-Header 0xa641 $false) 'manualmente'  # ARM64EC.
    Expect-Rejection (New-Header 0xa64e $false) 'manualmente'  # ARM64X.

    $bytes = New-Header 0x8664 $false
    $directoryEntry = 152 + 112 + 10 * 8
    $bytes[$directoryEntry + 1] = 16  # RVA da configuração = 4096.
    $bytes[$directoryEntry + 4] = 240
    $bytes[512] = 240
    $bytes[512 + 200] = 1  # CHPEMetadataPointer com identificador x64.
    Expect-Rejection $bytes 'manualmente'
    $bytes[512 + 200] = 0
    $bytes[512 + 224] = 8  # Metadados de relocações dinâmicas.
    Expect-Rejection $bytes 'manualmente'

    $bytes = New-Header 0x8664 $false
    Expect-Rejection $bytes[0..100] 'incompleto'
    Expect-Rejection $bytes[0..700] 'incompleto'
    $bytes[63] = 0x7f  # Grande offset do cabeçalho.
    Expect-Rejection $bytes 'incompleto'
    Expect-Rejection (New-Header 0x14c $false) 'incompleto'
    $bytes = New-Header 0x14c $true
    $bytes[151] = 0x20  # Característica IMAGE_FILE_DLL.
    Expect-Rejection $bytes 'executável principal'
    'Arquiteturas nativas identificadas e casos ambíguos, inválidos e truncados recusados.'
} finally {
    [IO.File]::Delete($file)
    $directory.Delete()
}
