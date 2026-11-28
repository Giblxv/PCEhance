#requires -Version 5.1
[CmdletBinding()]
param(
    [Parameter(Mandatory)][ValidateSet('Verificar','Examinar','WindowsUpdate','Imagem')][string]$Modo,
    [string]$Uri,
    [string]$Sha256,
    [ValidateSet('WIM','ESD')][string]$Formato
)

$ErrorActionPreference = 'Stop'
if ($env:OS -ne 'Windows_NT') { throw 'Abra este utilitário no Windows.' }
Import-Module (Join-Path $PSScriptRoot 'PCEhance.Reparo.psm1')

function Confirmar([string]$Pergunta) {
    return ((Read-Host "$Pergunta Digite SIM para autorizar ou pressione Enter para cancelar") -ceq 'SIM')
}

function Exibir-Resultado($Resultado) {
    if (!$Resultado.Success) {
        throw "$($Resultado.Message) (código $($Resultado.ExitCode))"
    }
    Write-Host $Resultado.Message
    if ($Resultado.RestartRequired) { Write-Host 'Salve o trabalho e reinicie o Windows quando puder.' }
}

function Descrever-Imagem($Imagem) {
    $details = "Índice $($Imagem.Index) — $($Imagem.Name) | $($Imagem.Edition) | $($Imagem.Architecture) | $($Imagem.Version) | $($Imagem.Languages -join ', ')"
    # A imagem fornece os textos. Mantenha cada entrada em uma linha do terminal.
    $details -replace '[\p{Cc}\p{Cf}]',' '
}

if ($Modo -ne 'Imagem') {
    if ($PSBoundParameters.ContainsKey('Uri') -or $PSBoundParameters.ContainsKey('Sha256') -or $PSBoundParameters.ContainsKey('Formato')) {
        throw 'Use os parâmetros de fonte somente com -Modo Imagem.'
    }
    $modeMap = @{ Verificar = 'CheckHealth'; Examinar = 'ScanHealth'; WindowsUpdate = 'WindowsUpdate' }
    if ($Modo -eq 'WindowsUpdate') {
        Write-Host 'O DISM vai reparar o repositório de componentes do Windows. Pode baixar arquivos pelo Windows Update, usar disco e rede e exigir reinicialização. Salve seu trabalho.'
        if (!(Confirmar 'Iniciar o reparo?')) { Write-Host 'Reparo cancelado.'; return }
    } elseif ($Modo -eq 'Examinar') {
        Write-Host 'O DISM vai examinar o repositório de componentes do Windows. A leitura pode demorar vários minutos.'
    } else {
        Write-Host 'O DISM vai verificar se há corrupção já registrada no repositório de componentes do Windows.'
    }
    Exibir-Resultado (Invoke-PCWindowsRepair -Mode $modeMap[$Modo])
    return
}

Import-Module (Join-Path $PSScriptRoot 'PCEhance.Fonte.psm1')
Write-Host 'Use uma imagem WIM ou ESD de procedência conhecida e o SHA-256 obtido de uma referência confiável.'
if (!$Uri) {
    $secret = Read-Host 'Cole o link HTTPS direto (oculto). Deixe vazio para cancelar' -AsSecureString
    try {
        if (!$secret.Length) { Write-Host 'Download cancelado.'; return }
        $Uri = [Net.NetworkCredential]::new('', $secret).Password
    } finally { if ($secret) { $secret.Dispose() } }
}
$address = $null
if (![uri]::TryCreate($Uri, [UriKind]::Absolute, [ref]$address) -or $address.Scheme -ne 'https' -or !$address.Host -or $address.UserInfo) {
    throw 'Informe um link HTTPS direto, sem usuário nem senha no endereço.'
}
if (!$Sha256) { $Sha256 = Read-Host 'SHA-256 da imagem (deixe vazio para cancelar)' }
if (!$Sha256) { Write-Host 'Download cancelado.'; return }
$Sha256 = $Sha256.Trim()
if ($Sha256 -notmatch '\A[0-9a-fA-F]{64}\z') { throw 'O SHA-256 deve conter 64 caracteres hexadecimais.' }
$sourceFormat = $Formato
if (!$sourceFormat) { $sourceFormat = Read-Host 'Formato da imagem (WIM ou ESD, deixe vazio para cancelar)' }
if (!$sourceFormat) { Write-Host 'Download cancelado.'; return }
if ($sourceFormat -notin 'WIM','ESD') { throw 'Escolha WIM ou ESD como formato da imagem.' }

Write-Host "Endereço inicial: $($address.DnsSafeHost). O servidor pode redirecionar o download para outro endereço HTTPS. A imagem $sourceFormat pode ocupar vários GiB de rede e armazenamento. A cópia é temporária e será conferida pelo SHA-256."
if (!(Confirmar 'Baixar a imagem para esta sessão?')) { Write-Host 'Download cancelado.'; return }

$source = $null
try {
    $source = Save-PCRepairSource -Uri $Uri -Sha256 $Sha256 -Format $sourceFormat
    if ($source.SourceHost) { Write-Host "Servidor que entregou a imagem: $($source.SourceHost)." }
    $images = @(Get-PCRepairImages -LiteralPath $source.Path)
    foreach ($image in $images) {
        Write-Host (Descrever-Imagem $image)
        if ($image.Compatible -is [bool] -and $image.Compatible) { Write-Host '  Compatível com este Windows.' }
        else { Write-Host ('  Indisponível. ' + ([string]$image.Reason -replace '[\p{Cc}\p{Cf}]',' ')) }
    }
    $eligible = @($images | Where-Object { $_.Compatible -is [bool] -and $_.Compatible })
    if (!$eligible.Count) { throw 'Nenhum índice compatível com este Windows foi encontrado.' }
    $choice = Read-Host 'Digite o índice compatível desejado ou pressione Enter para cancelar'
    if (!$choice) { Write-Host 'Reparo cancelado.'; return }
    $index = 0
    if (![int]::TryParse($choice,[ref]$index) -or $index -lt 1) { throw 'Índice inválido. Escolha um número da lista.' }
    $selected = @($eligible | Where-Object Index -eq $index)
    if ($selected.Count -ne 1) { throw 'O índice escolhido não está disponível para o reparo deste Windows.' }

    Write-Host (Descrever-Imagem $selected[0])
    Write-Host 'O DISM vai usar esse índice para substituir componentes danificados do Windows. O reparo pode demorar, solicitar elevação e exigir reinicialização. Salve seu trabalho.'
    if (!(Confirmar 'Reparar o Windows com esta imagem?')) { Write-Host 'Reparo cancelado.'; return }
    Exibir-Resultado (Invoke-PCWindowsRepair -Mode Image -LiteralPath $source.Path -Index $index -Sha256 $Sha256)
} finally {
    if ($source) {
        try { Remove-PCRepairSource -Path $source.Path }
        catch {
            Write-Warning -WarningAction Continue "Falha ao limpar o cache da imagem. Quando o arquivo estiver livre, exclua somente a cópia temporária em $($source.Path)."
        }
    }
}
