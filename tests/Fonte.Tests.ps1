#requires -Version 5.1
# Simulate HTTP responses. These tests never contact a server.
$ErrorActionPreference = 'Stop'
$module = Import-Module (Join-Path (Split-Path $PSScriptRoot -Parent) 'PCEhance.Fonte.psm1') -Force -PassThru
$temp = [IO.Path]::Combine([IO.Path]::GetTempPath(), [guid]::NewGuid().ToString('N'))
$null = [IO.Directory]::CreateDirectory($temp)
try {
    & $module {
        param($TempDirectory)
        $script:testRoot = Join-Path $TempDirectory 'RepairSources'
        $script:available = 50GB
        $script:requests = 0
        $script:responses = [Collections.Queue]::new()
        function Get-SourceCacheRoot { $script:testRoot }
        function Get-SourceFreeBytes([string]$Path) { $script:available }
        function Open-SourceResponse([uri]$Address) {
            if ($Address.Scheme -ne 'https' -or $Address.UserInfo) { throw 'O teste recebeu uma URI insegura.' }
            $script:requests++
            [pscustomobject]@{ Request = $null; Response = $script:responses.Dequeue() }
        }
        function Add-Response($Body, [int]$Code = 200, [long]$Length = $Body.Length, [string]$Location = '') {
            $response = [pscustomobject]@{
                StatusCode = $Code; Headers = @{ Location = $Location }; ContentLength = $Length
                Bytes = [byte[]]$Body; Disposed = $false
            }
            $response | Add-Member -MemberType ScriptMethod -Name Dispose -Value { $this.Disposed = $true }
            $response | Add-Member -MemberType ScriptMethod -Name GetResponseStream -Value { [IO.MemoryStream]::new($this.Bytes) }
            $script:responses.Enqueue($response)
            $response
        }
        function Get-Digest([byte[]]$Bytes) {
            $hash = [Security.Cryptography.SHA256]::Create()
            try { [BitConverter]::ToString($hash.ComputeHash($Bytes)).Replace('-', '') }
            finally { $hash.Dispose() }
        }
        function Assert-Error([scriptblock]$Operation, [string]$Pattern) {
            try { & $Operation }
            catch {
                if ($_.Exception.Message -notlike $Pattern -or $_.Exception.Message -like '*TOKEN_PRIVADO*') { throw }
                return
            }
            throw "Faltou a falha esperada no cenário $Pattern."
        }

        $fixture = [byte[]]::new(208)
        [Text.Encoding]::ASCII.GetBytes('MSWIM').CopyTo($fixture, 0)
        $fixture[8] = 208
        $fixture[40] = 1
        $fixture[42] = 1
        $digest = Get-Digest $fixture
        $inputUri = 'https://imagens.example.invalid/source?signature=TOKEN_PRIVADO'
        $options = @{ Uri = $inputUri; Format = 'esd'; Sha256 = $digest.ToLowerInvariant() }

        Assert-Error { Save-PCRepairSource -Uri 'http://example.invalid/?k=TOKEN_PRIVADO' -Sha256 $digest -Format WIM } '*HTTPS*'
        Assert-Error { Save-PCRepairSource -Uri 'https://user:TOKEN_PRIVADO@example.invalid' -Sha256 $digest -Format WIM } '*HTTPS*'
        Assert-Error { Save-PCRepairSource -Uri $inputUri -Sha256 '0' -Format ESD } '*64 caracteres*'
        if ($script:requests -ne 0) { throw 'Endereço ou checksum inválido chegou à rede.' }

        $cancel = Join-Path $TempDirectory 'cancel'
        [IO.File]::WriteAllText($cancel, '')
        Assert-Error { Save-PCRepairSource @options -CancelFile $cancel } '*cancelado*'
        if ($script:requests -ne 0) { throw 'Download previamente cancelado acessou a rede.' }
        [IO.File]::Delete($cancel)
        $script:testCancel = $cancel
        $toCancel = Add-Response $fixture
        $toCancel | Add-Member -Force -MemberType ScriptMethod -Name GetResponseStream -Value {
            [IO.File]::WriteAllText($script:testCancel, '')
            [IO.MemoryStream]::new($this.Bytes)
        }
        Assert-Error { Save-PCRepairSource @options -CancelFile $cancel } '*cancelado*'
        if (!$toCancel.Disposed -or [IO.Directory]::GetFileSystemEntries($script:testRoot).Length -ne 0) {
            throw 'O cancelamento deveria fechar a conexão e remover a imagem parcial.'
        }
        [IO.File]::Delete($cancel)

        $redirect = Add-Response @() -Code 302 -Location 'https://cdn.example.invalid:8443/download?signature=TOKEN_PRIVADO'
        $ok = Add-Response $fixture -Length -1
        $source = Save-PCRepairSource @options
        if ($source.SourceHost -cne 'cdn.example.invalid:8443' -or $source.Format -ne 'ESD' -or $source.Sha256 -cne $digest -or
            [IO.Path]::GetFileName($source.Path) -cne 'install.esd' -or !$redirect.Disposed -or !$ok.Disposed -or
            (Get-Digest ([IO.File]::ReadAllBytes($source.Path))) -cne $digest) { throw 'Falhou o download íntegro via HTTPS.' }
        $reader = [IO.File]::Open($source.Path, 'Open', 'Read', 'Read')
        try {
            Assert-Error { Remove-PCRepairSource $source.Path } '*em uso*'
            if (![IO.File]::Exists($source.Path)) { throw 'Uma imagem em uso foi removida.' }
        } finally { $reader.Dispose() }
        $extra = [IO.Path]::Combine($source.Directory, 'manter.txt')
        [IO.File]::WriteAllText($extra, 'arquivo vizinho')
        Remove-PCRepairSource $source.Path
        if ([IO.File]::Exists($source.Path) -or ![IO.File]::Exists($extra)) { throw 'A limpeza precisa preservar arquivos vizinhos.' }
        [IO.File]::Delete($extra)
        Remove-PCRepairSource $source.Path
        if ([IO.Directory]::Exists($source.Directory)) { throw 'A pasta vazia deveria ter sido removida.' }
        Remove-PCRepairSource $source.Path

        $null = Add-Response $fixture -Code 302 -Location 'http://example.invalid/final?token=TOKEN_PRIVADO'
        Assert-Error { Save-PCRepairSource @options } '*HTTPS*'
        $null = Add-Response $fixture -Code 307 -Location 'https://user:TOKEN_PRIVADO@example.invalid/final'
        Assert-Error { Save-PCRepairSource @options } '*HTTPS*'
        1..6 | ForEach-Object { $null = Add-Response @() -Code 302 -Location '/outra' }
        Assert-Error { Save-PCRepairSource @options } '*cinco redirecionamentos*'
        $null = Add-Response @() -Code 206
        Assert-Error { Save-PCRepairSource @options } '*HTTP 206*'
        $null = Add-Response $fixture -Length 33GB
        Assert-Error { Save-PCRepairSource @options } '*limite*'
        $null = Add-Response $fixture -Length ($fixture.Length + 1)
        Assert-Error { Save-PCRepairSource @options } '*tamanho recebido*'
        $null = Add-Response $fixture -Length 9
        Assert-Error { Save-PCRepairSource @options } '*excedeu*'

        $script:available = 2GB + 5
        $null = Add-Response $fixture
        Assert-Error { Save-PCRepairSource @options } '*Espaço insuficiente*'
        $null = Add-Response $fixture -Length -1
        Assert-Error { Save-PCRepairSource @options } '*preservar*'
        $script:available = 50GB
        $damaged = $fixture.Clone()
        $damaged[207] = 19
        $null = Add-Response $damaged
        Assert-Error { Save-PCRepairSource @options } '*SHA-256 recebido*'
        $split = $fixture.Clone()
        $split[42] = 2
        $null = Add-Response $split
        Assert-Error { Save-PCRepairSource -Uri $inputUri -Sha256 (Get-Digest $split) -Format WIM } '*SWM*'
        $html = [Text.Encoding]::ASCII.GetBytes('<!DOCTYPE html>')
        $null = Add-Response $html
        Assert-Error { Save-PCRepairSource -Uri $inputUri -Sha256 (Get-Digest $html) -Format WIM } '*cabeçalho*'

        $outside = [IO.Path]::Combine($TempDirectory, 'install.wim')
        [IO.File]::WriteAllBytes($outside, $fixture)
        Assert-Error { Remove-PCRepairSource -Path $outside } '*fora da área*'
        $link = [IO.Path]::Combine($script:testRoot, [guid]::NewGuid().ToString('N'))
        if ($env:OS -eq 'Windows_NT') {
            $null = New-Item -ItemType Junction -Path $link -Value $TempDirectory
        } else {
            $null = [IO.Directory]::CreateSymbolicLink($link, $TempDirectory)
        }
        try { Assert-Error { Remove-PCRepairSource ([IO.Path]::Combine($link, 'install.wim')) } '*redirecionamento*' }
        finally { [IO.Directory]::Delete($link, $false) }
        if (![IO.File]::Exists($outside) -or [IO.Directory]::GetFileSystemEntries($script:testRoot).Length -ne 0) {
            throw 'Restos de download encontrados ou arquivo externo removido.'
        }
    } $temp
    'OK: HTTPS e redirecionamentos, limites, espaço livre, integridade, formato, cancelamento e limpeza de imagens temporárias.'
} finally {
    Remove-Module $module
    [IO.Directory]::Delete($temp, $true)
}
