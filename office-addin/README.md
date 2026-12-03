# LasecFlow no PowerPoint e no Desktop

O MSI instala o suplemento COM e o motor Flutter local. A aba **LasecFlow** aparece no PowerPoint e no editor Desktop. No modo de edição, o Quiz ocupa o retângulo do slide; o restante do editor permanece acessível. Durante a apresentação, a superfície ocupa o slide projetado.

## Fluxo de uso

1. Crie ou abra uma apresentação PPTX.
2. Na aba LasecFlow, use **Inserir Quiz**. O Quiz entra após o slide atual.
3. Use **Gerenciar questões** dentro do slide para adicionar, editar, remover e ordenar as questões do Quiz. **Importar questionário completo** reúne o XML Moodle em um único slide com navegação entre questões. Também é possível importar uma questão isolada ou optar por slides separados.
4. Escolha **Local** para usar questões embutidas e senha compartilhada, ou **Abrir Moodle** para selecionar um curso e questionário remoto.
5. Abra a sessão no próprio slide. O QR Code aponta para o servidor real daquela sessão. Libere e encerre questões nos controles do slide; acompanhe o ranking e corrija respostas dissertativas.
6. Salve o PPTX no editor que estiver usando. As alterações do complemento modificam a apresentação em memória e seguem o fluxo de salvamento do PowerPoint.

## Dados compartilhados

Os dois editores armazenam `{QUIZ}` e `quiz_data=<base64url-json>` no texto alternativo de uma forma. Esse marcador não aparece no slide. O JSON mantém `schemaVersion: 1`, pergunta, alternativas, gabarito, pontos, duração, início do timer, feedback, modo e senha local. Importações preservam `moodleXml` com a questão original e seus recursos embutidos. Campos desconhecidos são mantidos ao editar.

No modo remoto, somente a URL, os IDs de curso e questionário e o título ficam no PPTX. Senhas e tokens Moodle permanecem na memória do processo e precisam ser informados novamente ao abrir outra sessão. Alunos usam suas próprias credenciais; o servidor encaminha as respostas para as tentativas individuais no Moodle.

## Hospedagem nativa

`windows-com/QuizSlideHost.cs` acompanha o slide ativo no STA do Office e inicia o executável instalado com `--quiz-state`, `--quiz-parent` e `--quiz-port`. O runner cria uma janela filha oculta; o suplemento calcula o retângulo do slide antes de exibi-la. Em slides comuns, a janela é ocultada. No encerramento, o suplemento fecha o host que criou.

O host Flutter usa uma porta disponível por sessão para coexistir com o Desktop. O MSI permite o executável na sub-rede local. O arquivo de comunicação fica em uma pasta temporária exclusiva e transporta apenas o estado do slide e as alterações de metadados, sem credenciais Moodle. Falhas do host são registradas em `%LOCALAPPDATA%\LasecSlideFlow\logs\powerpoint-host.log`.

O PowerPoint de 32 ou 64 bits usa a mesma DLL AnyCPU .NET Framework 4.8; o MSI registra ambas as visualizações do registro. A execução dentro do Office e a compatibilidade com escalas DPI diferentes precisam ser verificadas no PowerPoint instalado, além da compilação e do teste de hospedagem nativa.

## Verificação

```powershell
flutter analyze
flutter test
flutter build windows --release
dotnet build office-addin/windows-com/LasecSlideFlow.PowerPointAddin.csproj --configuration Release
dotnet build tool/quiz_host_probe/QuizHostProbe.csproj --configuration Release
```

Copie a DLL compilada para `build/windows/x64/runner/Release/office-addin/com/` e passe esse caminho ao `QuizHostProbe.exe`. O probe verifica janela filha, limites na edição, servidor local, ativação durante a apresentação, retorno de alterações e ocultação em slides comuns. Ele não substitui a validação do carregamento COM pelo Office.

`tool/quiz_host_probe/Test-PowerPointHost.ps1` usa o PowerPoint instalado para verificar os limites durante a edição, a transição para apresentação e a persistência após salvar e reabrir. Ele exige uma instância exclusiva de teste e não usa apresentações existentes.

`test/quiz_pptx_interop_test.dart` verifica o contrato inteiro no PPTX exportado, incluindo XML, anexos, campos adicionais e modo Moodle. Para conferir a troca real entre programas, defina `QUIZ_PPTX_OUTPUT`, execute esse teste e passe o arquivo resultante e seu `.markers.json` para `Test-QuizPptxInterop.ps1`. Depois execute novamente o teste Dart com `QUIZ_PPTX_INPUT` apontando para o arquivo salvo pelo PowerPoint e `QUIZ_EXPECTED_JSON` para os metadados esperados. Todos esses artefatos ficam em `build/fidelity`; não fazem parte da distribuição.

## Tipos de questão

O editor local oferece múltipla escolha, verdadeiro/falso, resposta curta, numérica com tolerância, dissertativa com revisão manual, associação, ordenação, seleção de palavras, arrastar palavras no texto e texto informativo sem resposta. Importações preservam os demais tipos Moodle. Preservar o XML não implica que todos os plugins de terceiros ou scripts Moodle sejam executáveis offline; recursos que dependem do Moodle continuam exigindo conexão e suporte do tipo no motor.

## Variante Office.js

Os manifestos de desenvolvimento continuam disponíveis no repositório, com a aba LasecFlow. Essa variante carrega Office.js pela rede e não é a hospedagem COM offline distribuída no MSI. O manifesto externo não é publicado como instalador separado.

## Dashboard e Laboratório de Cálculo no PowerPoint

O add-in detecta `LazecDashboardPreview` no slide e resolve a atividade e o pacote pelos Custom XML do próprio PPTX. Não exige um arquivo `.lazecdashboard` ao lado da apresentação durante a execução: os bytes são validados pelo SlideFlow e enviados por um estado IPC temporário, removido ao fechar o host. A execução usa o WebView2 distribuído com o SlideFlow e pede confirmação antes de abrir uma sessão vinculada ao Core.

Antes de habilitar **Executar no PowerPoint**, o viewer verifica se há um executável Core local. Enquanto verifica, mantém a ação desabilitada; se não encontrar o runtime, informa como instalar/configurar `LASECSIMUL_CORE_PATH` e oferece nova verificação. A negociação de versão e o handshake continuam sendo validados ao iniciar a sessão, e erros de inicialização são apresentados com uma mensagem amigável e detalhes técnicos.

Tanque, Primeira ordem e Sensor exportam o modelo Core, os subcircuitos incorporados, os canais de séries e os parâmetros autorizados; o provider valida o contrato e executa as atividades no bundle oficial em modo aluno. Funções, Limites e Eixo continuam no perfil offline-interactive.

Validações: Core real passou pelos cenários do Tanque (8), Primeira ordem/Sensor (5) e gravador de séries (3); o fixture de processo gerou 111 amostras e registrou a mudança de vazão no instante correto; o provider Windows executou as três plantas; o WebView2 executou Run e slider do Tanque; e o probe COM confirmou a leitura do Custom XML e o transporte dos bytes do PPTX sem arquivo externo. O aceite visual da confirmação e dos controles em uma apresentação aberta no PowerPoint continua pendente.
