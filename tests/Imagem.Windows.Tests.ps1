#requires -Version 5.1
# Execute com uma conta normal num Windows 10 ou 11 cliente com TEMP em disco local.
# Imagem com um índice e uma pasta vazia, gerada pelo wimlib-imagex 1.14.4:
#   wimlib-imagex capture vazio imagem.wim "PCEhance WIM de teste" --compress=none --check
#   wimlib-imagex verify imagem.wim
# Cada captura gera novos GUID e carimbos de tempo. O hash abaixo identifica esta cópia.
$ErrorActionPreference = 'Stop'
if ($env:OS -ne 'Windows_NT') { throw 'Este teste de integração requer WIMGAPI do Windows.' }

$wimBase64 = @'
TVNXSU0AAADQAAAAAA0BAIAAAAAAAAAAskq17kGPdFERhO+/t/fFQQEAAQABAAAAMgAAAAAAAAJQ
AQAAAAAAADIAAAAAAAAAGgMAAAAAAAKCAQAAAAAAABoDAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA
AAAAAAAAAAAAACAAAAAAAAAAnAQAAAAAAAAgAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA
AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAgAAAAAAAAAaAAAAAAAAAAQAAAA
/////3gAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAH1kX6YXft0BvgBgphd+3QF9ZF+mF37dAQAAAAAA
AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAgAAAAAAA
AALQAAAAAAAAAIAAAAAAAAAAAQABAAAA5nurykpP6pwOx92w4ihkVylU5hb//jwAVwBJAE0APgA8
AEkATQBBAEcARQAgAEkATgBEAEUAWAA9ACIAMQAiAD4APABOAEEATQBFAD4AUABDAEUAaABhAG4A
YwBlACAAVwBJAE0AIABkAGUAIAB0AGUAcwB0AGUAPAAvAE4AQQBNAEUAPgA8AEQASQBSAEMATwBV
AE4AVAA+ADEAPAAvAEQASQBSAEMATwBVAE4AVAA+ADwARgBJAEwARQBDAE8AVQBOAFQAPgAwADwA
LwBGAEkATABFAEMATwBVAE4AVAA+ADwAVABPAFQAQQBMAEIAWQBUAEUAUwA+ADAAPAAvAFQATwBU
AEEATABCAFkAVABFAFMAPgA8AEgAQQBSAEQATABJAE4ASwBCAFkAVABFAFMAPgAwADwALwBIAEEA
UgBEAEwASQBOAEsAQgBZAFQARQBTAD4APABDAFIARQBBAFQASQBPAE4AVABJAE0ARQA+ADwASABJ
AEcASABQAEEAUgBUAD4AMAB4ADAAMQBEAEQANwBFADEANwA8AC8ASABJAEcASABQAEEAUgBUAD4A
PABMAE8AVwBQAEEAUgBUAD4AMAB4AEIAMwA1ADgARAA0ADQANgA8AC8ATABPAFcAUABBAFIAVAA+
ADwALwBDAFIARQBBAFQASQBPAE4AVABJAE0ARQA+ADwATABBAFMAVABNAE8ARABJAEYASQBDAEEA
VABJAE8ATgBUAEkATQBFAD4APABIAEkARwBIAFAAQQBSAFQAPgAwAHgAMAAxAEQARAA3AEUAMQA3
ADwALwBIAEkARwBIAFAAQQBSAFQAPgA8AEwATwBXAFAAQQBSAFQAPgAwAHgAQgAzADUAOABEADcA
OQA4ADwALwBMAE8AVwBQAEEAUgBUAD4APAAvAEwAQQBTAFQATQBPAEQASQBGAEkAQwBBAFQASQBP
AE4AVABJAE0ARQA+ADwALwBJAE0AQQBHAEUAPgA8AFQATwBUAEEATABCAFkAVABFAFMAPgAzADgA
NgA8AC8AVABPAFQAQQBMAEIAWQBUAEUAUwA+ADwALwBXAEkATQA+ACAAAAABAAAAAACgANgavRR6
fegJKwvocG9aeMCBE15V
'@
$expectedSha256 = '4b9d88d48adbb0e96761df8a71a2dd58c789b8079278016b11bb0bce2f1f5bb6'
$root = Split-Path $PSScriptRoot -Parent
Import-Module (Join-Path $root 'PCEhance.Reparo.psm1') -Force
$directory = New-Item -ItemType Directory -Path (Join-Path ([IO.Path]::GetTempPath()) ([guid]::NewGuid()))
try {
    $path = Join-Path $directory.FullName 'amostra.wim'
    [IO.File]::WriteAllBytes($path, [Convert]::FromBase64String($wimBase64))
    if ((Get-FileHash -LiteralPath $path -Algorithm SHA256).Hash -ne $expectedSha256) {
        throw 'O conteúdo da imagem de teste diverge da captura verificada.'
    }
    $images = @(Get-PCRepairImages -LiteralPath $path)
    if ($images.Count -ne 1 -or $images[0].Index -ne 1 -or $images[0].Name -cne 'PCEhance WIM de teste') {
        throw 'A leitura nativa deve retornar o nome e o índice da imagem de teste.'
    }
    if ($images[0].Compatible -or $images[0].Reason -notmatch 'metadados incompletos') {
        throw "O agente deve rejeitar a pasta vazia por falta de metadados do Windows. Resultado: $($images[0].Reason)"
    }
    'OK: WIMGAPI leu a imagem local e o agente rejeitou seu índice como fonte de reparo.'
} finally {
    Remove-Item -LiteralPath $directory.FullName -Recurse -Force
}
