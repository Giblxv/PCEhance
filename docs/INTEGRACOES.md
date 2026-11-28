# Projetos do GitHub para o PCEhance

O WinGet participa da instalação de redistribuíveis e o WinDirStat pode ser aberto para investigar pouco espaço no disco. Quatro projetos adicionais oferecem diagnósticos especializados. Outros dois serviram de referência para a leitura e os testes de imagens de reparo. A avaliação se baseia na documentação, nas licenças e, no caso do osquery, nos esquemas de dados das revisões vinculadas. A execução dos candidatos em PCs Windows ainda precisa ser validada.

| Projeto | Situação | Pergunta que ajuda a responder | Licença do projeto |
| --- | --- | --- | --- |
| WinGet | Em uso | Como instalar o redistribuível compatível com o aplicativo? | MIT |
| WinDirStat | Abertura opcional da cópia instalada | O que está ocupando meu disco? | GPL-3.0-or-later |
| Libre Hardware Monitor | Candidato | Como as temperaturas e as frequências variam enquanto o PC está lento? | MPL-2.0, com componentes de terceiros |
| osquery | Candidato | Quais atualizações do Windows falharam recentemente? | Apache-2.0 ou GPL-2.0-only |
| CrystalDiskInfo | Candidato | Que sinais de desgaste o próprio disco informa? | MIT |
| PerfView | Candidato para suporte avançado | Qual processo ocupa a CPU durante a lentidão? | MIT |
| ManagedWimgApi | Referência de implementação | Como consultar o catálogo de uma imagem com a API do Windows? | MIT |
| wimlib | Ferramenta de desenvolvimento | Os testes cobrem contêineres WIM, ESD e imagens divididas? | GPL-3.0-or-later, com opção adicional para a biblioteca |

## WinGet

O cliente da Microsoft acompanha o Instalador de Aplicativo e requer Windows 10 versão 1809 ou posterior, ou Windows 11, nos PCs atendidos pelo agente. O PCEhance usa o cliente já disponível para oferecer um pacote específico depois que o usuário informa a DLL ausente e a arquitetura do aplicativo. A licença MIT cobre o cliente. Cada pacote instalado tem seus próprios termos. [Documentação do cliente](https://github.com/microsoft/winget-cli/blob/79d6f1924963b3faf0360184a585c6db4b5d3492/README.md) · [Licença](https://github.com/microsoft/winget-cli/blob/79d6f1924963b3faf0360184a585c6db4b5d3492/LICENSE)

## WinDirStat

Quando a unidade do Windows está com pouco espaço e o agente encontra o executável nos diretórios de Arquivos de Programas, a interface oferece abrir o WinDirStat após confirmação. O WinDirStat abre como aplicativo independente, exibe arquivos grandes e permite escolher uma pasta para análise. O projeto oferece versões para Windows 10 e 11 em x86, x64 e ARM64, e documenta o pacote `WinDirStat.WinDirStat`. A varredura pode disputar o disco com outros aplicativos. O usuário deve escolher pessoalmente o que excluir, pois apagar um arquivo pode afetar programas ou perder dados. [Recursos, compatibilidade e instalação](https://github.com/windirstat/windirstat/blob/832a63b514a9d8b7f4e61c48e4aff0c134ef3976/README.md) · [Licença](https://github.com/windirstat/windirstat/blob/832a63b514a9d8b7f4e61c48e4aff0c134ef3976/LICENSE.md)

## Libre Hardware Monitor

A biblioteca `LibreHardwareMonitorLib` oferece sensores de temperatura, frequência e rotação de ventoinhas e lista suporte a .NET Framework 4.7.2. Uma integração poderia coletar amostras durante uma tarefa escolhida pelo usuário e exibir os sensores encontrados. A disponibilidade varia conforme o hardware e o privilégio da conta. Quando faltar acesso, a interface deve identificar a leitura indisponível. A distribuição da biblioteca exige avaliar também as licenças dos componentes de terceiros. [Biblioteca, plataformas e privilégios](https://github.com/LibreHardwareMonitor/LibreHardwareMonitor/blob/9e2d677cefff5c614ecc38da88fbc447eb478e2a/README.md) · [Licença](https://github.com/LibreHardwareMonitor/LibreHardwareMonitor/blob/9e2d677cefff5c614ecc38da88fbc447eb478e2a/LICENSE) · [Avisos de terceiros](https://github.com/LibreHardwareMonitor/LibreHardwareMonitor/blob/9e2d677cefff5c614ecc38da88fbc447eb478e2a/THIRD-PARTY-NOTICES.txt)

## osquery

No Windows, o executável `osqueryi` permite consultas locais sob demanda. A tabela `windows_update_history` expõe data, título e resultado das atualizações. Uma futura tela de diagnóstico poderia ler esses campos para explicar falhas recentes e oferecer um atalho ao Windows Update. Essa consulta pode rodar sem instalar o serviço de monitoramento contínuo. Uma falha anterior no histórico requer interpretação, pois uma tentativa posterior pode ter tido sucesso. [Uso no Windows](https://github.com/osquery/osquery/blob/06a576c73a36398c2e751ac9adec6a744bdfa5ee/docs/wiki/installation/install-windows.md) · [Campos disponíveis](https://github.com/osquery/osquery/blob/06a576c73a36398c2e751ac9adec6a744bdfa5ee/specs/windows/windows_update_history.table) · [Licenças](https://github.com/osquery/osquery/blob/06a576c73a36398c2e751ac9adec6a744bdfa5ee/LICENSE)

## CrystalDiskInfo

A leitura S.M.A.R.T. complementaria o estado geral que o agente obtém do Windows. Quando um usuário quisesse investigar um aviso de saúde, o PCEhance poderia abrir o CrystalDiskInfo instalado e orientá-lo a identificar a unidade pelo modelo. O projeto documenta suporte a PATA e SATA e suporte parcial a USB, RAID e NVMe. A interface precisaria mostrar “leitura indisponível” quando o controlador impedisse o acesso. Esses indicadores ajudam a decidir sobre um backup ou uma avaliação técnica. Para distribuir uma cópia, seria necessário conferir também os recursos que o projeto fornece separadamente. [Compatibilidade e recursos](https://github.com/hiyohiyo/CrystalDiskInfo/blob/cabe686f0b09a8d0a777a24b410c0041630010ad/README.md) · [Implementação da leitura](https://github.com/hiyohiyo/CrystalDiskInfo/blob/cabe686f0b09a8d0a777a24b410c0041630010ad/AtaSmart.cpp) · [Licença](https://github.com/hiyohiyo/CrystalDiskInfo/blob/cabe686f0b09a8d0a777a24b410c0041630010ad/LICENSE.txt)

## PerfView

Para investigar uma lentidão que aparece só ao abrir um programa, uma sessão avançada poderia coletar uma amostra de CPU enquanto a pessoa reproduz o problema. O PerfView analisa eventos do Windows (ETW), uso de CPU e memória. A revisão consultada requer Windows 10 ou posterior no desktop e .NET Framework 4.7.2 ou posterior. O projeto informa que o aplicativo carece de compilação nativa ARM64. Antes de gravar seria necessário explicar a duração, o espaço utilizado e o destino do arquivo local. O relatório pode identificar processos e caminhos, e um eventual compartilhamento exigiria uma decisão própria do usuário. [Requisitos e capacidades](https://github.com/microsoft/perfview/blob/ea4e78e0e363a0838c963338619221f3e211ddb5/README.md) · [Guia de coleta](https://github.com/microsoft/perfview/blob/ea4e78e0e363a0838c963338619221f3e211ddb5/src/PerfView/SupportFiles/UsersGuide.htm) · [Licença](https://github.com/microsoft/perfview/blob/ea4e78e0e363a0838c963338619221f3e211ddb5/LICENSE.TXT)

## Imagens de reparo

O projeto **ManagedWimgApi** documenta os tipos, as assinaturas e os sinalizadores usados pela API de imagens do Windows. O agente chama a `wimgapi.dll` instalada pelo sistema para ler as edições da imagem. A consulta preserva o arquivo e dispensa montar uma partição. [Wrapper e assinaturas](https://github.com/jeffkl/ManagedWimgApi/blob/f99b4c6477bae8a0aca134a40aacec57de3811fe/src/Microsoft.Wim/WimgApi.CreateFile.cs) · [Licença](https://github.com/jeffkl/ManagedWimgApi/blob/f99b4c6477bae8a0aca134a40aacec57de3811fe/LICENSE)

O **wimlib-imagex** permitiu gerar e verificar pequenos contêineres de teste e consultar seus índices em Linux. O projeto documenta também os campos que identificam uma parte de imagem dividida. O usuário final recebe apenas os componentes do agente. [Formato do cabeçalho](https://github.com/ebiggers/wimlib/blob/cd5e231c348c255ae5088873b5a66ee0eb96fa07/include/wimlib/header.h) · [Licenças da ferramenta e da biblioteca](https://github.com/ebiggers/wimlib/blob/cd5e231c348c255ae5088873b5a66ee0eb96fa07/COPYING)

## Como escolher o redistribuível Visual C++ v14

O modelo a considerar é o do executável que apresentou a falha. O mesmo PC pode ter aplicativos de arquiteturas diferentes e precisar de mais de um runtime. A tabela se aplica aos aplicativos de desktop Win32 e ao uso de WinGet no Windows 10 a partir da versão 1809 ou no Windows 11. Verifique também os requisitos da versão do pacote e do aplicativo em uso. [Requisitos do WinGet](https://github.com/microsoft/winget-cli/blob/79d6f1924963b3faf0360184a585c6db4b5d3492/README.md) · [Emulação no Windows em ARM](https://github.com/MicrosoftDocs/windows-dev-docs/blob/a3812316d9d6678be4e526ffb4b1c4f3958d956d/landing/arm-docs/apps-on-arm-x86-emulation.md)

| Windows instalado | Aplicativos considerados | ID a consultar na fonte winget |
| --- | --- | --- |
| Windows 10 x86 | x86 | `Microsoft.VCRedist.2015+.x86` |
| Windows 10 ou 11 x64 | x86 ou x64 | Sufixo `.x86` ou `.x64`, conforme o aplicativo |
| Windows 10 ARM64 | x86 ou ARM64 | Sufixo `.x86` ou `.arm64` |
| Windows 11 ARM64 | x86, x64 ou ARM64 | Sufixo `.x86`, `.x64` ou `.arm64` |

Conferimos os três manifestos na versão 14.52.37029.0. Eles indicam instalação para a máquina, elevação pelo próprio instalador, download de domínio da Microsoft, SHA-256 e código de sucesso do instalador 3010 (reinicialização necessária). Esse número é do instalador interno. O cliente WinGet pode apresentar o resultado de outra forma. A nomenclatura “2015+” identifica a família v14. [Manifesto x86](https://github.com/microsoft/winget-pkgs/blob/841b99fd4cc8e54279b1bdcb435e538f647cfff9/manifests/m/Microsoft/VCRedist/2015%2B/x86/14.52.37029.0/Microsoft.VCRedist.2015%2B.x86.installer.yaml) · [Manifesto x64](https://github.com/microsoft/winget-pkgs/blob/841b99fd4cc8e54279b1bdcb435e538f647cfff9/manifests/m/Microsoft/VCRedist/2015%2B/x64/14.52.37029.0/Microsoft.VCRedist.2015%2B.x64.installer.yaml) · [Manifesto ARM64](https://github.com/microsoft/winget-pkgs/blob/841b99fd4cc8e54279b1bdcb435e538f647cfff9/manifests/m/Microsoft/VCRedist/2015%2B/arm64/14.52.37029.0/Microsoft.VCRedist.2015%2B.arm64.installer.yaml)

A chave de máquina `SOFTWARE\Microsoft\VisualStudio\14.0\VC\Runtimes\<arquitetura>` pode trazer `Installed` e `Version`. Em Windows de 64 bits, considere as visões de registro de 32 e 64 bits. Uma consulta sem permissão deixa o diagnóstico inconclusivo. Um registro presente confirma o cadastro daquela instalação. Para avaliar a falha, ainda é preciso saber se a versão atende ao aplicativo e se ele encontra uma cópia íntegra das DLLs ao iniciar. Um programa que traz DLLs na própria pasta pode funcionar mesmo quando não há cadastro global. Aplicativos Desktop Bridge podem exigir o pacote de framework da Microsoft Store. [Implantação do Visual C++](https://learn.microsoft.com/pt-br/cpp/windows/redistributing-visual-cpp-files) · [Dependências do Desktop Bridge](https://github.com/MicrosoftDocs/SupportArticles-docs/blob/50db65e8e5e572fdbe8301c0ec7f976090ca3180/support/developer/visualstudio/cpp/libraries/c-runtime-packages-desktop-bridge.md)

Se a arquitetura do aplicativo for desconhecida, consulte o executável afetado ou seu fornecedor. Se o processo que falhou pertencer a um plug-in ou a um programa auxiliar, confira o processo específico. A instalação pela loja ou por um pacote corporativo também pode exigir reparo no instalador original. Depois da alteração, abra novamente o aplicativo para verificar o sintoma.
