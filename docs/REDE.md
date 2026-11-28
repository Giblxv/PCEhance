# Entender o diagnóstico de rede

**Velocidade do vínculo** é a taxa de comunicação negociada entre o adaptador do PC e o equipamento ao qual ele está conectado, como um roteador ou switch. Um vínculo Ethernet de 1 Gbit/s pode coexistir com um download de internet de 100 Mbit/s. O plano contratado, o servidor remoto, a rede compartilhada e o sinal de Wi-Fi também afetam a taxa obtida. [Consultar os adaptadores físicos com o Windows](https://github.com/MicrosoftDocs/windows-powershell-docs/blob/17e4dc3c48450c1e7100a3983a5e047a986cc60d/docset/winserver2025-ps/NetAdapter/Get-NetAdapter.md)

**Se a lentidão ocorre no Wi-Fi**, repita a mesma transferência perto do roteador e, se possível, com cabo no mesmo PC. Se apenas o Wi-Fi melhorar com a proximidade, investigue sinal e interferência. Se a conexão por cabo também estiver lenta, experimente o mesmo serviço em outro aparelho. Em um vínculo cabeado abaixo do esperado, confira também as capacidades do cabo, da porta e do adaptador. Essas comparações ajudam a localizar o problema antes de considerar alterações de DNS ou MTU.

## Ver se houve erros durante a lentidão

Na aba **Rede**, clique em **Medir tráfego local** enquanto reproduz a lentidão. O painel mede a atividade observada no adaptador durante alguns segundos usando os contadores do Windows. Compare as duas últimas medições durante a mesma tarefa. A coluna **Erros** soma os erros de envio e recepção no intervalo. **Descartes** soma os descartes nas duas direções. Um traço indica que faltaram dados para calcular aquele valor.

Para consultar os valores acumulados manualmente, escolha a placa usada na transferência. No PowerShell, execute o comando abaixo antes e depois de repetir a tarefa. Os valores são acumulados. Compare o aumento no intervalo e anote quanto tempo passou. Se a placa reiniciar ou um contador diminuir, comece uma nova comparação. [Consulta de estatísticas do adaptador](https://github.com/MicrosoftDocs/windows-powershell-docs/blob/17e4dc3c48450c1e7100a3983a5e047a986cc60d/docset/winserver2025-ps/NetAdapter/Get-NetAdapterStatistics.md)

~~~powershell
Get-NetAdapterStatistics -Name 'Ethernet' | Format-List Name, ReceivedBytes, SentBytes, ReceivedPacketErrors, OutboundPacketErrors, ReceivedDiscardedPackets, OutboundDiscardedPackets
~~~

Substitua `Ethernet` pelo nome exibido para sua placa. O aumento em bytes mostra quanto tráfego local passou em cada direção, incluindo o de outros aplicativos. Para estimar Mbit/s, multiplique a diferença de bytes por 8 e divida pelos segundos decorridos e por 1.000.000. Faça a conta separadamente para recebimento e envio. [Definições dos contadores de interface do Windows](https://github.com/MicrosoftDocs/sdk-api/blob/656e9656bfaef34dd29cd7ee9e1146aec17e924c/sdk-api-src/content/netioapi/ns-netioapi-mib_if_row2.md)

Se **erros** crescerem toda vez que a conexão ficar lenta, repita a transferência com outro cabo ou mais perto do roteador e confira novamente. **Descartes** também podem crescer quando pacotes sem erro são abandonados pela interface. Esses números ajudam a localizar onde investigar. Uma transferência lenta com contadores estáveis ainda pode envolver outro trecho da rede ou o servidor remoto. [Significado de erros e descartes de entrada e saída](https://github.com/MicrosoftDocs/sdk-api/blob/656e9656bfaef34dd29cd7ee9e1146aec17e924c/sdk-api-src/content/netioapi/ns-netioapi-mib_if_row2.md)

## RSS no adaptador Ethernet

RSS permite distribuir o processamento do tráfego recebido por vários processadores. Pode ajudar quando essa tarefa limita a velocidade da placa sob carga. A melhoria depende do hardware, do driver e do tráfego. O Windows consulta as placas compatíveis com `Get-NetAdapterRss`. O campo `Enabled` informa o estado. Se a consulta falhar ou a placa estiver ausente da resposta, o estado é desconhecido. [Como consultar RSS](https://github.com/MicrosoftDocs/windows-powershell-docs/blob/17e4dc3c48450c1e7100a3983a5e047a986cc60d/docset/winserver2025-ps/NetAdapter/Get-NetAdapterRss.md)

Antes de autorizar a ativação, confira o nome da placa e aguarde uma pausa em chamadas, transferências ou sessões remotas. A aplicação da mudança pode reiniciar o adaptador e interromper a conexão. Depois que a rede voltar, repita a mesma transferência para comparar. [Efeito da ativação](https://github.com/MicrosoftDocs/windows-powershell-docs/blob/17e4dc3c48450c1e7100a3983a5e047a986cc60d/docset/winserver2025-ps/NetAdapter/Enable-NetAdapterRss.md)

**Para voltar ao estado anterior**, abra **Ajustes de rede desta sessão** e escolha **Desfazer ajuste…**. Após sua confirmação, o agente verifica a placa pelo identificador original e confere o resultado da reversão. Se preferir usar o terminal, você também pode desativar o RSS na placa alterada. Em um PowerShell como administrador, consulte as placas, informe o nome exato e confira a nova leitura depois que a conexão voltar. A reversão também pode reiniciar a placa. [Comando de reversão](https://github.com/MicrosoftDocs/windows-powershell-docs/blob/17e4dc3c48450c1e7100a3983a5e047a986cc60d/docset/winserver2025-ps/NetAdapter/Disable-NetAdapterRss.md)

~~~powershell
Get-NetAdapterRss | Select-Object Name, Enabled
$nome = Read-Host 'Nome exato da placa alterada'
$placa = @(Get-NetAdapterRss | Where-Object { $_.Name -eq $nome })
if ($placa.Count -eq 1 -and $placa[0].Enabled -eq $true) {
    Disable-NetAdapterRss -InputObject $placa[0] -Confirm
}
Get-NetAdapterRss | Where-Object { $_.Name -eq $nome } | Select-Object Name, Enabled
~~~

## Wi-Fi na tomada

Em PCs com Wi-Fi físico conectado, o agente pode oferecer **Priorizar desempenho do Wi-Fi na tomada**. A opção aparece quando o Windows informa que o PC está ligado à tomada e que o plano ativo usa economia de energia para o adaptador sem fio. O agente grava desempenho máximo apenas para a tomada e confere o valor após a gravação. O valor da bateria é preservado.

A política gravada passa a valer na próxima ativação desse plano. O resultado depende do driver e o consumo de energia pode aumentar. Em **Rede**, expanda **Ajustes de rede desta sessão** e use **Desfazer ajuste…**. O agente confere se o valor no plano original ainda é desempenho máximo antes de restaurar o índice anterior. O comando manual também está disponível. A lista fica disponível até fechar o painel. O mesmo prazo de ativação vale na reversão. [Política de energia na tomada](https://learn.microsoft.com/windows/win32/api/powersetting/nf-powersetting-powerwriteacvalueindex)
