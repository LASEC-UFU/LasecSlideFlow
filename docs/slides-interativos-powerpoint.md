# Slides interativos no PowerPoint e no LasecSlideFlow

Quatro tipos de conteúdo interativo são **slides**: Quiz, Python, projeto web
(HTML/JS/CSS) e Flutter Web compilado para WebAssembly. Cada slide tem **uma
Activity** guardada no próprio PPTX (Custom XML `urn:lazec:presentation-metadata:v1`;
pacotes web em `urn:lazec:dashboard-package:v1`) e uma **prévia nativa**
(imagem) que qualquer visualizador mostra. A mesma Activity é usada no modo
de edição, na apresentação e no modo do apresentador: não existem versões
separadas para cada modo.

A simulação do LasecSimul (pacotes `lasecsimul-core`) está suspensa nesta
versão: ver [lazec-interactive-dashboard-package.md](lazec-interactive-dashboard-package.md).

## Inserir

| Onde | Quiz | Python | Projeto web / Flutter WASM |
|---|---|---|---|
| LasecSlideFlow, aba **LasecFlow** | **Inserir Quiz** | **Inserir Python** | **Inserir projeto web** (`.lazecdashboard`) |
| PowerPoint, aba **LasecFlow** (add-in) | **Inserir Quiz** | **Inserir Python** | **Inserir projeto web** |

Cada botão cria um slide novo depois do atual. Para empacotar um projeto
web ou Flutter, ver [dashboard-html-package.md](dashboard-html-package.md).

## No PowerPoint

O add-in não executa nada dentro do processo do PowerPoint. Ao selecionar um
slide interativo, ele abre um processo isolado do LasecSlideFlow, coloca a
janela desse processo exatamente sobre a área do slide e a fecha ao sair do
slide.

- **Modo de edição** (modo normal): a janela cobre o slide no painel de
  edição e é interativa.
  - Quiz: painel com QR, questão, tempo e controles (Gerenciar questões,
    Importar XML, Senha dos alunos, Local/Moodle).
    Em **Importar XML → Colar questão** (ou **Colar questão** em
    Gerenciar questões) dá para colar o texto da questão em vez de abrir um
    arquivo: XML do Moodle (`<quiz>` ou só uma `<question>`) ou o JSON da
    questão que as páginas do Moodle trazem (`type`, `html` e `choices` com
    `h` e `ok`; os outros campos são ignorados). Aceita uma questão, uma
    lista `[...]` ou `{"questions": [...]}`, nos tipos `multichoice` e
    `truefalse`. O diálogo tem **Inserir modelo** e mostra o erro antes de
    criar. Na faixa de opções, **LasecFlow → Importar questões** tem as duas
    formas: **Arquivo XML do Moodle…** e **Colar XML ou JSON…** (as mesmas
    regras; já traz o texto da área de transferência e cria o slide de Quiz).
  - Python: editor de código, **Executar** e saída.
  - Projeto web e Flutter: a tela rodando.
- **Apresentação**: a mesma Activity, agora na janela de apresentação, em
  tela cheia.
- Um slide comum não tem janela por cima.

Prévia nativa do Quiz: o slide guarda uma imagem (texto alternativo
`LazecQuizPreview`) com a pergunta e as alternativas, sem marcar a correta,
igual à que o LasecSlideFlow gera. É o que o PowerPoint mostra nas
miniaturas, num computador sem o add-in e enquanto o viewer não abre. O
add-in a recria ao inserir o Quiz, ao salvar no editor e quando a pergunta
muda no viewer. Um slide de Quiz feito antes da prévia (caixa de texto
"Novo Quiz") ganha a imagem na primeira vez em que é selecionado no modo de
edição, a única alteração que o add-in faz sozinho no arquivo.

Python no PowerPoint:

- editar o código no slide grava a Activity no PPTX (o arquivo continua
  sendo a única fonte) e atualiza a prévia nativa;
- **Executar** sempre pede confirmação e mostra o Python usado, o tempo
  limite e o limite de memória. O código roda no Python instalado no
  computador, num processo separado, nunca no PowerPoint;
- abrir o deck nunca executa código nem instala dependências;
- o painel **Saída** tem as mesmas ferramentas do código (A-, A+, copiar,
  expandir) e, quando a execução gera gráficos, zoom +, zoom - e resetar;
- sair do slide e voltar reabre o viewer com o código atual da Activity,
  inclusive o que foi digitado menos de meio segundo antes de trocar de
  slide.

Notas do Quiz local: o botão **Exportar notas (CSV)** (ícone de download,
ao lado de Ver Ranking no painel do Quiz) salva `Nome,Nota,Acertos,Respondidas`
de cada aluno, em ordem alfabética. Alunos cadastrados que não responderam
saem com nota 0. A nota é a soma dos pontos ganhos. O arquivo é UTF-8 e
separado por vírgulas; no Excel em português, abra por **Dados → De
Texto/CSV** se tudo cair numa coluna só.

### Questões do Moodle no Quiz

Questões importadas de XML do Moodle são corrigidas como no Moodle
(`question/type/*`), conferido por `test/moodle_conformance_test.dart` com
uma questão de cada tipo (`test/fixtures/moodle_all_types.xml`) e por
`test/moodle_more_types_test.dart` (`test/fixtures/moodle_more_types.xml`:
arrastar sobre imagem, marcadores, unidades, subconjunto de ordenação,
feedback). A tela do aluno segue o app Moodle (moodleapp): mesmos controles
por tipo, mesmos textos ("Resposta:", "Limpar minha escolha", "Toque para
selecionar e depois toque para soltar.") e o mesmo feedback depois de
responder:

| Tipo | Correção | Na tela do aluno |
|---|---|---|
| Múltipla escolha, uma resposta | fração da alternativa escolhida, inclusive negativa | numeração do XML (a., A., 1., i., I. ou nenhuma), embaralhada se `shuffleanswers` |
| Múltipla escolha, várias respostas | soma das marcadas, limitada a 0..1 | caixas de seleção |
| Verdadeiro/Falso | fração da escolhida | **Verdadeiro** e **Falso**, nessa ordem |
| Resposta curta | primeira resposta que casa, na ordem do XML, com `*` curinga e maiúsculas conforme `usecase` | campo de texto |
| Numérica | tolerância; vírgula ou ponto; unidades com multiplicador e penalidade de unidade | campo "Resposta:"; unidade digitada junto ou escolhida à parte em botões de opção ou menu (`showunits`), antes ou depois do número (`unitsleft`) |
| Calculada / calculada simples | fórmula com o 1º item do conjunto de dados; tolerância relativa, nominal ou geométrica | enunciado com os valores substituídos, inclusive `{=...}` |
| Calculada de múltipla escolha | como múltipla escolha | alternativas com as fórmulas calculadas |
| Associação | parte igual por item | itens embaralhados; respostas sem repetição, em ordem alfabética, distratores incluídos |
| Selecionar palavras faltantes | parte igual por lacuna; palavras iguais no mesmo grupo valem igual | menu em cada lacuna, só com o grupo da lacuna |
| Arrastar e soltar no texto | idem | fichas numa caixa abaixo do texto; toque numa ficha e depois na lacuna (ou arraste); cores por grupo; uma ficha sai da caixa quando todas as suas cópias foram usadas, salvo se for "infinita"; tocar na caixa com uma ficha da lacuna selecionada a devolve |
| Arrastar e soltar sobre imagem | parte igual por zona com a ficha certa | imagem de fundo com as zonas; fichas de texto ou imagem, do tamanho da maior do grupo; toque na ficha e depois na zona (ou arraste) |
| Marcadores | cada zona (círculo, retângulo, polígono) conta uma vez; dividido pelo maior entre zonas e marcadores postos, como no Moodle | toque no marcador e depois no ponto da imagem; um marcador posto pode ser movido ou devolvido; respeita a quantidade e "infinito" |
| Ordenação | os 8 tipos de correção do plugin (posição absoluta, relativa ao próximo, subconjunto mais longo etc.); subconjunto aleatório ou contíguo (`selecttype`, `selectcount`) | itens embaralhados, nunca já na ordem certa; numeração do XML; arrastar pela alça ou usar as setas; a ordem mostrada já é a resposta |
| Cloze (exportado como `type="cloze"`) | peso de cada parte | campos dentro da frase: MULTICHOICE como menu, MULTICHOICE_V/_H como botões de opção, MULTIRESPONSE/_H como caixas; variantes `_S` embaralhadas |
| Dissertação | nota 0 até o professor corrigir | campo longo |
| Descrição | sem resposta | só o texto, sem botão de enviar |

As notas têm até 7 casas decimais, como no Moodle, e podem ser negativas
numa questão; a tela mostra vírgula decimal e o CSV usa ponto.

Depois de responder, o aluno vê "Correto!", "Parcialmente correto" ou
"Incorreto", o feedback da alternativa ou resposta escolhida (múltipla
escolha, resposta curta, numérica, cada parte do cloze) e o feedback
combinado da questão. Quem corrige é o computador do professor: o aparelho
do aluno recebe só o que é preciso para mostrar a questão (`display`), nunca
as respostas, as zonas dos marcadores ou o feedback (`grading`).

Projetos web e Flutter rodam offline, no sandbox descrito em
[dashboard-html-package.md](dashboard-html-package.md): sem internet, sem
outras portas locais, sem arquivos do disco e sem dispositivos.

## Verificação

`tool/quiz_host_probe/Test-PowerPointInteractiveSlides.ps1` automatiza o
PowerPoint real (feche o PowerPoint antes):

```powershell
powershell -ExecutionPolicy Bypass -File tool\quiz_host_probe\Test-PowerPointInteractiveSlides.ps1 `
  -AddinDll office-addin\windows-com\bin\Release\net48\LasecSlideFlow.PowerPointAddin.dll `
  -SlideFlowExecutable build\windows\x64\runner\Release\LasecSlideFlow.exe `
  -HtmlPackage lancamento.lazecdashboard `
  -FlutterPackage integration_test\fixtures\parabola-wasm.lazecdashboard `
  -OutputDirectory saida -Interact -ConfirmAt "0.651;0.657"
```

O probe:

1. insere Quiz, Python, HTML e Flutter pelos mesmos métodos dos botões da
   faixa e confere as Activities e os pacotes no PPTX;
2. em cada slide, no modo de edição e na apresentação, confere que o viewer
   isolado está vivo, dentro de uma janela do PowerPoint e sobre a área do
   slide, e salva uma captura;
3. confere que um slide comum fica sem viewer, a prévia nativa do Quiz e,
   trocando de slide pelo painel de miniaturas (como se faz com o mouse),
   que cada viewer aparece sobre o slide; acrescenta um Quiz antigo (caixa
   de texto) e confere que ele ganha a prévia e o viewer;
4. grava uma edição de código Python vinda do viewer e confere a Activity no
   PPTX, a prévia substituída e o código novo na apresentação;
5. com `-Interact`, clica de verdade no modo de edição: Executar →
   confirmação → **Executar agora** no Python, `+` três vezes no Flutter e,
   no HTML, **Lançar** e depois o controle de ângulo. Só clica se o ponto
   pertencer ao viewer (outra janela por cima faria o clique cair nela);
6. com `-ShowCycles N`, abre a apresentação N vezes, chega ao Quiz vindo de
   um slide comum, de um slide web e de trás para frente, sai com Esc e
   confere o Quiz sobre o slide a cada vez, inclusive no modo de edição
   depois de sair;
7. salva o deck. O deck salvo é o fixture
   `integration_test/fixtures/powerpoint-interactive-slides.pptx`, aberto
   por `test/powerpoint_authored_deck_test.dart` (Activities, código editado,
   pacotes, salvar de novo no SlideFlow) e pelo último teste de
   `integration_test/dashboard_flutter_wasm_test.dart` (o slide Flutter roda
   no player do SlideFlow).

Se o add-in LasecSlideFlow já estiver instalado, o probe o desconecta só
durante a sessão de teste, para não haver dois hosts sobre o mesmo slide, e
o reconecta no fim.

Resultado em 3 dez. 2026, PowerPoint 16.0 build 20527, Windows 11, monitor
com escala de 125% e apresentação em um segundo monitor:

- todas as verificações passaram, nos dois modos;
- capturas mostram os quatro conteúdos sobre o slide;
- no modo de edição, o Python executou `factorial` depois da confirmação
  (Python 3.12.5);
- no modo de edição, o ângulo do HTML foi para 19° e a trajetória mudou.

Em 4 dez. 2026, mesma máquina:

- cliques reais no modo de edição: 3 de 3 no Flutter (c de −3 para 0) e
  2 de 2 no HTML (Lançar, depois ângulo 19°);
- `-ShowCycles 3`: o Quiz apareceu sobre o slide nas 9 chegadas durante a
  apresentação e de volta no modo de edição depois de cada Esc.

Mais tarde em 4 dez. 2026, com a correção abaixo: todas as verificações
passaram, incluindo 8 trocas de slide pelas miniaturas, o Quiz antigo,
`-Interact` e `-ShowCycles 2`.

O probe precisa de um terminal como Administrador quando o add-in foi
instalado para todos os usuários: só um administrador consegue desconectá-lo.

### Viewer escondido ao trocar de slide pelas miniaturas (corrigido)

Com o painel de miniaturas ativo, o PowerPoint recusa
`PointsToScreenPixelsX/Y` ("Illegal value"). O add-in então usa a última
medição do slide para o mesmo layout da janela. A chave desse layout lia o
zoom por `Pane.View`, que não existe; a exceção fazia a chave ser sempre
nula, e o viewer ficava escondido em todo slide interativo escolhido pelas
miniaturas. O zoom saiu da chave: ele é mudado no painel do slide, onde cada
atualização mede de novo. Falhas ao montar a chave agora vão para
`%LOCALAPPDATA%\LasecSlideFlow\logs\powerpoint-host.log`.

### Clique perdido em slides web (corrigido)

Antes de 4 dez. 2026, num slide HTML ou Flutter WASM, um clique em cada
dois se perdia depois do primeiro. O viewer é uma janela filha do
PowerPoint, mas o foco do teclado fica dentro do WebView2, que é outro
processo. No clique seguinte o Windows perguntava ao PowerPoint, via
`WM_MOUSEACTIVATE`, o que fazer, e o PowerPoint ativava a própria janela e
descartava o clique. O viewer agora responde sozinho (`MA_ACTIVATE`,
[windows/runner/flutter_window.cpp](../windows/runner/flutter_window.cpp)).
Com a variável `LASEC_SLIDE_FLOW_DASHBOARD_DIAGNOSTICS` apontando para um
arquivo, o viewer registra os eventos de ponteiro nativos e os eventos de
entrada e foco da página.

O add-in instalado pelo MSI precisa ser atualizado para ter estas
correções: versões anteriores do add-in continuam carregando o viewer
antigo.

## Limitações conhecidas

- **Firewall do Windows.** Na primeira vez que um executável do
  LasecSlideFlow abre um Quiz, o Windows pergunta se ele pode usar a rede. É
  o servidor local do Quiz, que os alunos acessam pelo QR. Os slides web
  usam apenas `127.0.0.1`.
- Não verificado: exportação para PDF/vídeo e impressão. A janela
  interativa é de outro processo e não faz parte do arquivo, então o
  esperado é que saia a prévia nativa do slide.
