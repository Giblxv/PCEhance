# PCEhance 1.1.0-preview

**Prévia portátil:** extraia todo o ZIP e abra `Abrir PCEhance.vbs`. Esta revisão não substitui o MSI instalado e não foi executada no Windows. O botão Salvar diagnóstico exporta localmente o último relatório concluído (JSON), inclusive avisos de consultas parciais. Revise os dados antes de compartilhá-los.

Agente local de diagnóstico e manutenção para Windows 10 e 11. O painel verifica o PC ao abrir. Antes de uma mudança, mostra o motivo, os efeitos esperados e os riscos para você decidir.

## Novidades da prévia Psychedelic

- Paleta neon escura, ícone local e animações de hover, sem loop contínuo; redução de movimento do Windows respeitada ao iniciar.
- Inicializador VBS sem console, mantendo mensagens de erro e políticas de execução. O CMD anterior fica disponível como alternativa de diagnóstico.
- DISM e RSS iniciados com WindowStyle Hidden e UAC preservada. O painel de reparo mostra tempo decorrido, atividade e resultado; não apresenta porcentagem falsa. WinGet permanece visível porque o modo interativo requer consentimento.
- CPU acima de 90% recebe uma orientação contextual, sem encerramento automático de processos.
- O GIF gerado pelo Higgsfield não integra esta prévia: a transferência do arquivo não pôde ser validada.

O MSI mencionado abaixo é o instalador anterior. Ainda não existe um MSI 1.1.0 validado.

## Instalar e abrir no Windows

1. Abra **PCEhance-Setup.msi** e conclua a instalação.
2. No menu **Iniciar**, procure **PCEhance** e abra o painel.
3. Em **Recomendações**, clique em **Revisar ação…** para conferir o motivo e o impacto antes de autorizar.

O instalador coloca o programa em `%LOCALAPPDATA%\Programs\PCEhance` para a conta atual. Para removê-lo, procure **PCEhance** em **Configurações → Aplicativos** e escolha **Desinstalar**. Ajustes que você aplicou ao Windows continuam em vigor após a desinstalação.

Se estiver usando o ZIP portátil, extraia a pasta inteira e abra **Abrir PCEhance.vbs**. O painel usa o Windows PowerShell 5.1 e o WPF do sistema. Se o Windows estiver com o padrão restrito e todos os escopos de política estiverem indefinidos, o inicializador usa `RemoteSigned` somente na sessão do painel. As políticas explícitas do usuário, do computador e da organização são respeitadas. Se houver bloqueio, o inicializador exibe os escopos de política para diagnóstico.

## Escolher uma investigação

| O que está acontecendo? | Onde olhar |
| --- | --- |
| O computador fica lento durante uma tarefa | Em **Componentes**, expanda **O que está usando CPU e memória?** e inicie a medição enquanto o problema ocorre. As listas mostram os processos acessíveis com maior uso de CPU no intervalo e de memória ao final. |
| A unidade do Windows está quase cheia | Abaixo de 10% de espaço livre, **Recomendações** oferece abrir as opções de armazenamento. Se o WinDirStat estiver na pasta padrão de Arquivos de Programas, você também pode abrir o mapa de arquivos. Você escolhe o que excluir. |
| A conexão está lenta | Na aba **Rede**, confira os adaptadores físicos e a velocidade negociada. Em Ethernet compatível, o agente pode oferecer distribuir o processamento de recepção entre CPUs (RSS). Aplicar RSS pode interromper a conexão por alguns instantes. Em Wi-Fi compatível, a outra opção ajusta o modo de energia do plano para a tomada. |
| Um aplicativo acusa falta de uma DLL | Em **Erro de DLL**, selecione a DLL da mensagem. **Identificar pelo .exe…** lê o executável do programa para sugerir sua arquitetura. Você também pode informar a arquitetura indicada pelo fornecedor. **Verificar pacote** consulta o redistribuível Visual C++ v14. |
| Atualizações falham e há suspeita de corrupção do Windows | Em **Reparo do Windows**, use a verificação rápida para consultar falhas registradas ou a completa para examinar o repositório de componentes. O painel mostra o estado informado pela ferramenta da Microsoft. |

A busca em **Componentes** aceita nomes, categorias e valores, inclusive termos sem acento como `memoria`. Se uma consulta falhar, abra **Detalhes da verificação**. **Repetir esta verificação** preserva a DLL e a arquitetura selecionadas.

## Reparar com uma imagem online

1. Abra **Reparo do Windows** e escolha **Imagem online (WIM ou ESD)**. **Ver requisitos deste PC** mostra a edição, a arquitetura, a compilação e os idiomas para orientar a escolha da mídia.
2. Informe o link HTTPS direto da imagem e o SHA-256 esperado para aquele arquivo, obtido da TI ou do fornecedor de confiança. Escolha WIM ou ESD e confirme **Baixar e examinar**.
3. Acompanhe o progresso. Depois da verificação, o painel mostra as edições contidas no arquivo. Selecione um índice compatível e clique em **Revisar reparo…**.
4. Confira a fonte e a edição. Se autorizar a alteração, o Windows poderá solicitar elevação. O DISM repara a instalação atual usando o índice escolhido. Se precisar reiniciar, o painel avisa.

O download e o reparo têm confirmações independentes. A cópia fica no perfil local e pode ser descartada no painel. O encerramento normal também a remove. **Fonte de reparo do Windows (Windows Update)** usa as origens configuradas no sistema e dispensa o link e o hash. [Compatibilidade, espaço em disco e preparação da mídia](docs/REPARO.md)

## Usar o terminal

Na pasta do projeto, abra o Windows PowerShell. Para executar o inventário e listar as recomendações:

~~~powershell
.\PCEhance.ps1
~~~

Para investigar um erro em aplicativo x86 e autorizar correções individualmente:

~~~powershell
.\PCEhance.ps1 -DllAusente msvcp140.dll -ArquiteturaDoAplicativo x86 -Aplicar
~~~

Também são aceitas `vcruntime140.dll` e `vcruntime140_1.dll`. Um aplicativo x86 em Windows x64 usa o pacote x86. O agente confere a compatibilidade do Windows e consulta o registro antes de oferecer instalação pelo WinGet.

Para usar o reparo, escolha um comando conforme sua necessidade:

~~~powershell
.\Reparo.ps1 -Modo Verificar
.\Reparo.ps1 -Modo Examinar
.\Reparo.ps1 -Modo WindowsUpdate
.\Reparo.ps1 -Modo Imagem
~~~

O modo **Imagem** solicita o endereço em uma entrada oculta, além do hash, do formato e do índice. Salve seu trabalho antes de autorizar um reparo.

Para comparar o tráfego, use **Rede → Medir tráfego local** durante uma transferência e repita a medição nas mesmas condições após o ajuste. A tabela mantém as duas leituras mais recentes da sessão. Para restaurar uma alteração de rede confirmada, abra **Ajustes de rede desta sessão → Desfazer ajuste…**. [Como interpretar as leituras e restaurar configurações](docs/REDE.md)

## Pesquisa e testes

A pesquisa compara WinGet, WinDirStat, Libre Hardware Monitor, osquery, CrystalDiskInfo e PerfView, além das referências para imagens ManagedWimgApi e wimlib, por caso de uso, compatibilidade, licença e impacto para o usuário. [Avaliação e referências](docs/INTEGRACOES.md)

Use `.\tests\Executar.ps1` para rodar as verificações automatizadas. Em uma sessão gráfica do Windows, `.\tests\Executar.ps1 -Painel` também exercita a interface. As suítes simulam as alterações do sistema. No Windows, o teste de imagem lê uma pequena WIM de teste pela API nativa.
