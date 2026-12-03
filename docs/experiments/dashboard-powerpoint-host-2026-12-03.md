# Validação do host PowerPoint do Laboratório — 2026-12-03

## Escopo

Validar o caminho que parte de um PPTX com o pacote do dashboard em Custom XML, passa pelo complemento COM, inicia o viewer Flutter/WebView2 e conecta o Core instalado do LasecSimul. Esta rodada trata apenas do host PowerPoint e do fixture do Laboratório de Cálculo; não representa uma matriz de compatibilidade do Office.

## Evidências observadas

- O arquivo de ensaio `build/calculus-lab-powerpoint-host.pptx` abriu em modo somente leitura no PowerPoint instalado (Office 16.0). Ele contém um slide marcado para o Laboratório e as partes Custom XML `dashboardPackage` e `presentationMetadata`.
- O complemento COM iniciou o `LasecSlideFlow.exe` com o estado recebido do PPTX. O viewer carregou um runtime `lasecsimul-core` e o probe de compatibilidade do Core retornou `true`.
- Ao iniciar a apresentação, o PowerPoint troca a janela pai de `PPTFrameClass` para `screenClass`. O viewer Flutter permanecia ligado à janela de edição e ficava oculto. A correção em `office-addin/windows-com/QuizSlideHost.cs` procura o viewer também no pai anterior e o reanexa ao pai atual. Na execução observada, o HWND Flutter ficou visível sob `screenClass`, com geometria 1920 × 1080.
- O Core criou uma sessão isolada. O WebView2 completou o carregamento da URL local efêmera; a inspeção DOM retornou `readyState=complete`, título do Laboratório, 198 elementos, 8 SVGs e viewport 1920 × 1080. `takeScreenshot()` devolveu 100.818 bytes. A captura arquivada ao lado deste relatório mostra a HMI do tanque, gráficos, abas e sliders.
- O status inicial da HMI na captura e "Sem dados: execute a simulacao." Isso e esperado antes de executar o processo. A execucao de `flutter test integration_test/dashboard_lab_process_test.dart -d windows` passou com 2 testes: o teste Windows exercita a acao HTML `#tkRun`, aguarda "Executando", altera a vazao pelo slider, observa o encaminhamento ao Core e confirma a atualizacao da tela do tanque. Esse clique ocorre no WebView do runner de integracao, nao na superficie do PowerPoint COM.

## Limites da evidência

`takeScreenshot()` captura a superfície WebView2. Embora o HWND tenha sido observado sob a janela da apresentação com tamanho correto, esta captura não prova por si só que o DWM compôs os pixels do WebView na tela do usuário. As tentativas de captura Win32 com `PrintWindow` produziram uma imagem preta, método que não é confiável para superfícies GPU/DirectComposition; o computador-use também não inicializou nesta sessão. Portanto, o aceite visual final dentro da tela do PowerPoint permanece pendente.

O ensaio usou um deck de teste somente leitura, uma máquina, um Core compatível e a extensão instalada no VS Code. Não prova instalação limpa, descoberta sem a extensão, outros builds do Office, compatibilidade geral de widgets/DPI, Save As nesta rodada, uso sob carga ou publicação de release.

## Resultado e próximo gate

O pacote embutido, o handshake Core, a inicialização do viewer, a navegação de janela entre edição e apresentação e o conteúdo DOM do WebView estão confirmados neste cenário. A correção do parent foi integrada em `bf2ae32` (`fix(powerpoint): reparent dashboard host during slideshow`). A conclusão funcional do host e uma nova release dependem de uma captura/inspeção confiável dos pixels apresentados pelo PowerPoint e de uma execução do controle do Laboratório nessa apresentação. O teste integrado do player continua sendo evidência complementar; não substitui esse aceite COM/Office.

![Conteúdo retornado por WebView2 durante o teste hospedado pelo PowerPoint](dashboard-powerpoint-webview-2026-12-03.png)

## Reteste de captura da tela composta - 2026-12-03

Após a tentativa anterior com `PrintWindow`, o fixture foi aberto novamente no PowerPoint 16.0 via COM e o slideshow iniciou no slide 1. A tentativa de captura pela superfície de desktop (`System.Drawing.Graphics.CopyFromScreen`, tela primária de 1920 × 1080) gerou uma imagem inteiramente preta de 8.167 bytes e lançou `Win32Exception: Identificador inválido`. A imagem temporária foi inspecionada; não contém pixels do Office nem do viewer. O runtime de computer-use também continua falhando antes da inicialização (`failed to write kernel assets`, erro 3).

Este reteste confirma a indisponibilidade de uma captura interativa/composited confiável neste ambiente. Ele não demonstra defeito de renderização do PowerPoint, nem confirma visualmente o viewer. O gate permanece: verificar pixels e clicar no controle `#tkRun` durante a apresentação em uma sessão desktop acessível, então registrar a captura e o resultado do Core.
