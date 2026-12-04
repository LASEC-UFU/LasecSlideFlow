# Lazec Interactive Dashboard Package — proposta normativa v1

> **Simulação do LasecSimul suspensa nesta versão.** Pacotes no modo
> `lasecsimul-core` (simulação ligada ao Core) não são importados e, em decks
> existentes, mostram só a prévia, no SlideFlow e no PowerPoint. O Core nunca
> é procurado nem iniciado. O bloqueio está em
> `lib/pptx_editor/presentation/domain/lasecsimul_simulation_gate.dart`.
> O trabalho de integração foi preservado na ramificação
> `feature/lasecsimul-powerpoint-simulation`. Pacotes `offline-interactive`
> (HTML/JS/CSS e Flutter Web WASM) continuam suportados; ver
> [dashboard-html-package.md](dashboard-html-package.md). O restante deste
> documento descreve o contrato completo e o estado registrado até a
> suspensão.

## Atualização de integração do Laboratório de Cálculo (3 dez. 2026)

O caminho de atividades de processo foi implementado no pacote e no provider: o PPTX carrega modelo Core, definições de subcircuito, bundle oficial do Laboratório, canais e allowlist de parâmetros. O host instancia o Core instalado quando a apresentação executa a atividade; Run/Pause/Reiniciar e mudanças de parâmetros passam pelo bridge validado, e o runtime entrega deltas de séries ao modo aluno do Laboratório. Pacotes com o contrato `lab-process` inválido são recusados antes de iniciar o Core.

Validações executadas: testes Core reais do Tanque (8), Primeira ordem/Sensor (5) e gravador de séries (3); fixture exportado pelo LasecSimul e reproduzido no Core com 111 amostras e evento de `qIn` em `1.000.000.000 ns`; decoder Flutter aceitou o mesmo ZIP e rejeitou extensão malformada; integração Windows do `DashboardCoreProvider` executou Run/Pause/Reiniciar, recebeu séries, confirmou timestamp do parâmetro e aplicou política stop-required; probe COM do PowerPoint encontrou a atividade no Custom XML e lançou o viewer com os bytes do pacote, sem caminho externo.

Limite que ainda impede declarar o aceite final de PowerPoint: o teste COM abriu o PPTX, iniciou o Core e carregou a HMI no WebView2 hospedado; o HWND Flutter tambem foi observado reanexado a janela de slideshow. A captura da superficie WebView2 nao prova que o compositor do Office apresentou os mesmos pixels na tela. O clique real no controle durante a apresentacao tambem nao foi observado. O fluxo do provider e do Core real, inclusive Run/slider no runner Windows, passou; o aceite final da superficie PowerPoint continua pendente. Consulte `docs/experiments/dashboard-powerpoint-host-2026-12-03.md`.

## Estado PowerPoint / Laboratório de Cálculo (3 dez. 2026)

O add-in COM agora reconhece o preview `LazecDashboardPreview`, resolve a atividade e o pacote pelos Custom XML do PPTX e inicia um processo SlideFlow isolado. A execução valida novamente o ZIP e seu SHA-256, mostra confirmação antes de abrir uma sessão Core e encerra o processo ao sair do slide. O viewer usa o runtime WebView2 e o provider Core já existentes no SlideFlow Desktop.

O exportador do LasecSimul também gera o perfil `calculus-lab-static-v1` para as atividades **Funções, Limites e Eixo**. Ele empacota o bundle oficial do Laboratório, abre em modo aluno, navega pelas atividades e funciona sem Core. O runtime é somente leitura, conforme a regra de edição exclusiva no VS Code.

**Atualizacao:** Tanque, Primeira ordem e Sensor ja podem ser exportados como atividades ligadas ao Core, com as definicoes de subsistema embutidas no pacote. Os cenarios de planta, os deltas de series, os controles e os parametros passaram pela integracao Windows do provider. O teste COM de 3 dez. confirmou carregamento do DOM do Laboratorio e reparenting do viewer no slideshow; faltam captura confiavel dos pixels compostos pelo Office e interacao direta com o controle na apresentacao.

**Estado:** contrato v1 em implementacao, com caminho integrado local verificado. O fixture veio do exportador de producao do LasecSimul e do Core instalado; o SlideFlow importou o pacote, gravou/reabriu o PPTX, pediu aprovacao e abriu o runtime WebView2 ligado ao Core. O teste le 5.00 V no DOM, aciona o slider, confirma 8.00 V e mudanca da polyline, e salva captura da superficie WebView2 com os widgets visiveis. PowerPoint 16.0 build 20527 ja preservou pacote, atividade e fallback no round-trip OPC. O teste COM de 3 dez. tambem carregou a HMI do tanque e confirmou o Core; aceite dos pixels compostos pelo Office, clique real durante a apresentacao, comparacao controlada com a HMI e desempenho em carga continuam pendentes.

**Fronteira de produto:** edição de dashboard ocorre exclusivamente no VS Code/LasecSimul. SlideFlow importa, valida, apresenta e executa; não oferece edição de layout, HTML, CSS, JavaScript ou `VisualDocument`. “Atualizar dashboard” significa exportar nova versão no LasecSimul e substituir o pacote associado no PPTX.

**Implementacao verificada neste repositorio:** a guia Dashboard do editor Desktop oferece importacao de exportacoes do LasecSimul; valida e persiste pacote, atividade e preview no PPTX. A propria guia identifica o SlideFlow como visualizador/executor e orienta que edicoes sejam feitas no VS Code/LasecSimul. `offline-interactive` executa no runtime web local. No Windows, pacotes `lasecsimul-core` usam o provider nativo e o Core instalado, apos confirmacao explicita do apresentador. Para atualizar, exporta-se uma nova versao e importa-se novamente.

## 1. Objetivo e limites

`.lazecdashboard` é um arquivo ZIP de intercâmbio que carrega um `VisualDocument` exportado do LasecSimul, o runtime web do dashboard, seus recursos locais, o modelo da simulação referenciada e uma imagem de preview. A aplicação SlideFlow não incorpora o binário do Core: quando LasecSimul está instalado, um provider local usa o Core instalado para executar o modelo.

O exportador aceita apenas elementos, atividades e bindings cobertos pelo perfil declarado. Um dashboard ligado a sinais ao vivo depende do provider local do LasecSimul. Sem Core instalado e compatível, o SlideFlow mantém o pacote e mostra o fallback estático. O exportador nunca transforma silenciosamente binding vivo em dado estático.

## 2. Estrutura do pacote

```text
<id>.lazecdashboard  (ZIP; sem caminhos absolutos, traversal ou links simbólicos)
├── manifest.json
├── index.html
├── runtime/
│   └── dashboard-runtime.js
├── simulation/
│   ├── model.lsproj         # snapshot do projeto de origem
│   ├── core-model.json     # modelo Core resolvido pelo catalogo na exportacao
├── assets/                 # imagens, fontes e dados locais declarados
├── modules/                # JS/CSS locais, sempre listados no manifest
└── preview.png             # estado inicial, dimensões declaradas
```

O autor pode usar outros nomes internos; cada arquivo distribuído precisa estar listado no manifest. `index.html` é a entrada única. O pacote não deve fazer requisições CDN nem referenciar caminhos fora do ZIP. Dependências de bibliotecas precisam ser copiadas para `modules/` com licença e hash registrados. O exportador inclui somente recursos alcançáveis a partir do documento exportado.

## 3. Manifest v1

```json
{
  "format": "lazec-interactive-dashboard",
  "formatVersion": 1,
  "packageId": "uuid",
  "name": "Tanque — experimento",
  "description": "Atividade exportada do Laboratório",
  "authoringTool": { "id": "lasecsimul", "version": "..." },
  "entryPoint": "index.html",
  "canvas": { "width": 1920, "height": 1080 },
  "runtime": { "apiVersion": 1, "minimumSlideFlowVersion": "..." },
  "mode": "lasecsimul-core",
  "capabilities": ["state", "telemetry", "parameters", "simulation-control"],
  "permissions": [],
  "bindings": {
    "parameters": { "speed": { "componentId": "motor-1", "property": "speed", "schema": { "type": "number", "minimum": 0, "maximum": 100 } } },
    "outputs": { "rpm": { "componentId": "motor-1", "property": "rpm" } },
    "capabilities": ["pause", "resume", "reset"]
  },
  "dependencies": [],
  "initialState": {},
  "simulation": {
    "provider": "lasecsimul-core",
    "minimumProtocolVersion": 2,
    "coreModelSchemaVersion": 1,
    "modelPath": "simulation/model.lsproj",
    "modelSha256": "...",
    "coreModelPath": "simulation/core-model.json",
    "coreModelSha256": "...",
    "sessionPolicy": "isolated"
  },
  "files": [
    { "path": "index.html", "mediaType": "text/html", "sha256": "...", "size": 1200 },
    { "path": "runtime/dashboard-runtime.js", "mediaType": "text/javascript", "sha256": "...", "size": 5000 },
    { "path": "preview.png", "mediaType": "image/png", "sha256": "...", "size": 80000 }
  ],
  "source": {
    "documentId": "...",
    "documentSchemaVersion": 1,
    "exportProfile": "static-math-v1"
  }
}
```

`mode` é `lasecsimul-core`, `offline-interactive` ou `preview-only`. `lasecsimul-core` declara provider, versão mínima do protocolo, hash do modelo e política de sessão; não roda se o provider não comprovar compatibilidade. `offline-interactive` é reservado a visualizações sem bindings de simulação. Permissões v1: `network` (escopos de origem explícitos), `persistent-storage` e `dashboard-events`. Ausência significa negação. Código e conteúdo HTML/JS/CSS são sempre tratados como não confiáveis, inclusive se o arquivo vier do autor identificado.

`simulation/model.lsproj` preserva o snapshot de origem. `simulation/core-model.json` e a projecao resolvida pelo catalogo do LasecSimul durante a exportacao: componentes incluem typeId, propriedades efetivas, pinos e IDs estaveis; fios usam endpoints Core; solver e workspace sao explicitos. SlideFlow instancia esse modelo sem carregar o catalogo ou depender do Extension Host do VS Code. O exportador recusa dependencias de ambiente externo nao portaveis (paths locais, toolchains, firmware, FPGA, PLC ou plugins nao autorizados). Os dois modelos sao hasheados separadamente no manifest.

`bindings` é o allowlist normativo usado pelo provider: cada parâmetro nomeado liga a um `componentId`, propriedade Core e schema de tipo/faixa; cada output nomeado permite leitura da propriedade declarada; `capabilities` limita pause/resume/reset/step. O exportador mantém `step` desativado por padrão e só o inclui quando o autor o seleciona. O provider não aceita comandos ou propriedades arbitrárias do JavaScript. `dependencies` enumera nome, versão, licença e hash de cada biblioteca/runtime distribuído no pacote; catálogo instalado e arquivos resolvidos em máquina do autor não substituem essa declaração.

O manifest rejeita chaves duplicadas, versões futuras, IDs inválidos, campos desconhecidos em objetos de segurança, caminhos não normalizados, hashes inconsistentes e referências a arquivos ausentes. Campos de extensão podem existir sob `extensions`, preservados em round-trip e ignorados pelo runtime atual.

## 4. Perfis de exportação do LasecSimul

1. `core-visual-v1`: composição visual e modelo LasecSimul autocontido; o provider inicia uma sessão Core isolada e satisfaz os bindings declarados. A tela só pode manipular variáveis/runtime que o autor expôs no dashboard; não altera a definição visual nem o código.
2. `static-math-v1`: visualização que opera só sobre estado local, sem Core, IPC, filesystem, processo externo ou rede; pode ser interativa offline.
3. `snapshot-v1`: preview do estado inicial, sem runtime executável.

O exportador percorre as páginas/elementos de `VisualDocument`, resolve recursos e identifica dependências de `graphics.math.*`. Elementos desconhecidos ou bindings não mapeados produzem erro com os IDs dos elementos; não devem ser removidos sem aviso. `graphics.math.activity` e elementos que conversam com `LabEmbedHost`/`ProcessExperiment` não são automaticamente portáveis: o perfil estático só os aceita após transformação explícita, semanticamente equivalente e coberta por testes do lado LasecSimul.

## 5. Segurança e runtime web

- Validar ZIP antes de extração: rejeitar traversal após normalização, nomes duplicados (case-insensitive para compatibilidade Windows), symlinks, arquivos especiais, compressão suspeita, total descomprimido acima de 64 MiB, mais de 512 arquivos, arquivo individual acima de 16 MiB e razão de expansão acima de 100:1.
- Verificar SHA-256, tamanho e tipo de cada arquivo listado. Rejeitar arquivos não listados, exceto `manifest.json`.
- Executar em `iframe` sandbox sem `allow-same-origin`, sem acesso a `window.parent` além do canal de mensagens explicitamente entregue, sem permissão automática de pop-up, download, câmera, microfone, clipboard ou navegação superior.
- CSP base: `default-src 'none'`; `script-src` só recursos locais da instância; `style-src` só recursos locais (nonce quando inline for inevitável); `img-src` local e `data:` quando validado; `font-src` local; `connect-src 'none'` por padrão; `object-src 'none'`; `base-uri 'none'`; `form-action 'none'`; `frame-src 'none'`.
- Proibir `eval`, `new Function`, workers externos, `import()` de URL, WASM, service workers e `blob:` executável no perfil v1. O importador faz checagens estáticas como defesa adicional, sem prometer que análise estática torna JS seguro.
- Bridge usa `MessageChannel` criado pelo host, versão de protocolo, nonce de sessão, schema allowlist, limite de 64 KiB por mensagem e rate limit. Nunca expõe APIs Dart/.NET/COM, filesystem, processos, credenciais ou objeto global do host.
- Estado de apresentação pertence ao `PresentationSession`; estado local efêmero do dashboard não pode ser confundido com definição persistida. Persistência do estado do dashboard só ocorre via capability explícita aprovada pelo host.
- Conteúdo remoto exige permissão por origem, confirmação explícita e estado online; fica indisponível em kiosk por padrão. Dashboard importado não executa no momento em que PPTX abre. Ativação é ação explícita do apresentador.

## 6. Bridge JavaScript v1

Mensagens têm `{ protocol: "lazec-dashboard", version: 1, sessionId, requestId, type, payload }`. O host implementa apenas capabilities declaradas e autorizadas:

- `getState()` / evento `stateChanged` — ler estado inicial/estado de apresentação sanitizado.
- `setState(partial)` — atualizar estado limitado ao namespace do pacote; não grava automaticamente no PPTX.
- `emit(name, data)` — emitir evento nomeado sem executar comandos arbitrários no host.
- `getParameters()` / `setParameter(name, value)` ? leitura e escrita somente nas bindings declaradas, com schema de valor; o Core valida a propriedade final.
- `requestFullscreen()` / `exitFullscreen()` — solicitação mediada pelo apresentador/host.
- `getTelemetry()` ? consulta somente outputs declarados; `simulation.start()` / `pause()` / `reset()` / `step()` ? apenas para a sessao Core isolada e sujeita a cada capability do manifest.

Todas as funções podem ser recusadas por política. O bridge não oferece API para executar Python, acessar Moodle, chamar agentes ou controlar o Office. Eventos não autorizados são descartados e registrados sem payload sensível.

As operações de estado acima são estado de execução (por exemplo, parâmetros de simulação/seleções da sessão) e nunca edição do dashboard. O bundle e a definição visual são imutáveis no SlideFlow; não há editor embutido, gravação de fonte ou operação de salvar sobre HTML/CSS/JS. A versão atualizada é exportada no VS Code/LasecSimul e reimportada como novo pacote.

### WebView2 do Desktop Windows

`DashboardRuntimeView` usa `flutter_inappwebview` com a implementação WebView2 para a camada HTML/CSS/JS. Cada sessão inicia um servidor efêmero em `127.0.0.1`, com token aleatório no caminho; o servidor responde apenas por GET/HEAD de arquivos declarados no pacote validado e não grava o ZIP no disco. Cabeçalhos CSP e de isolamento limitam scripts e imagens aos recursos locais (mais imagens `data:`), permitem CSS local e estilos inline e bloqueiam conexões, frames, workers, forms, objetos, downloads e permissões do navegador. A política WebView cancela navegação fora da origem/token da sessão e não abre janelas. O bridge JavaScript aceita somente mensagens v1 de tamanho limitado e métodos enumerados; cada operação de provider verifica a capability declarada. Ao fechar a sessão, o servidor de conteúdo é encerrado. O Desktop verifica a presença do WebView2 Runtime antes de iniciar; sem ele, mostra a preview e a razão. A implementação usa `flutter_inappwebview` 6.1.5 / WebView2; as APIs documentam interceptação de navegação por `shouldOverrideUrlLoading` e a implementação Windows registra suporte. [Documentação do pacote e plataformas](https://pub.dev/packages/flutter_inappwebview), [API de controle de navegação](https://inappwebview.dev/docs/webview/in-app-webview/).

### Integracao com o Core instalado do LasecSimul

O caminho implementado no SlideFlow Desktop Windows e:

```text
Dashboard HTML isolado
    -> bridge JavaScript v1 com capabilities
SlideFlow DashboardRuntimeView / provider Dart
    -> MethodChannel lazec_slide_flow/dashboard_core
Runner C++ Windows: cria o processo e transporta NDJSON
    -> named pipe aleatorio e exclusivo da sessao
Core instalado dentro da extensao LasecSimul
```

O provider procura a extensao LasecSimul nas pastas padrao do VS Code/VSCodium, confere publisher e nome no `package.json`, escolhe a versao instalada mais nova e inicia o Core com o diretorio de trabalho da propria pasta. O VS Code pode permanecer fechado. Cada dashboard tem um processo Core proprio; o SlideFlow nunca acessa o Core usado pelo editor do LasecSimul. Antes de iniciar, o apresentador confirma a execucao. A confirmacao avisa quando o modelo inclui `python.programmable`. Ao fechar, o SlideFlow envia `shutdown`, fecha o pipe e encerra o processo se ele ainda estiver ativo.

O modelo `simulation/core-model.json` e montado pelas operacoes `setSimulationConfig`, `setModelWorkspace`, `addComponent`, `connectWire` e `start`. O manifest declara `coreModelSchemaVersion: 1`; pacotes v1 antigos sem o campo sao lidos como schema 1 e versoes futuras desconhecidas sao recusadas. O provider verifica o handshake NDJSON `protocolVersion: 2`. `parameters.set` pode alterar apenas a propriedade e componente nomeados no manifest; `telemetry.get` le somente outputs declarados; pause/resume/reset/step dependem da capability individual. HTML nunca recebe o pipe nem pode enviar comandos Core arbitrarios.

O adaptador C++ do runner implementa abertura do processo, conexao ao named pipe, troca NDJSON com buffer de linhas e encerramento. `integration_test/dashboard_core_native_test.dart` consome o pacote gerado pelo fluxo de producao do LasecSimul (`buildDashboardVisualRuntime` -> `projectDashboardModel` -> `exportDashboardPackage`) usando catalogo real e Core instalado. O teste inicia o provider, observa 5 V, aciona o slider, observa 8 V no Core e no DOM, confirma a polyline, captura a superficie WebView2 e verifica que uma propriedade fora da allowlist e recusada. `integration_test/dashboard_pptx_player_test.dart` percorre importacao, gravacao OPC, reabertura, aprovacao explicita, abertura no `DocumentPlayer` e retorno ao player. A medicao exploratoria atual registra provider/Core em 186 ms, p50/p95 de 191/215 ms em dez atualizacoes visiveis e nenhuma atualizacao alvo perdida. A captura precisa ser comparada com a HMI em estado equivalente; o teste nao mede amostras perdidas pelo solver.

Limites do perfil portatil atual: o exportador recusa `subcircuitRef` genérico porque definições `.lssubcircuit` fora do perfil do Laboratório ainda não são materializadas e registradas no Core isolado. FPGA/PLC, firmware e runtimes especiais também exigem artefatos e políticas ainda não empacotados. Esses casos devem falhar antes da execução em vez de omitir componentes. O host PowerPoint COM já executa os perfis estático e de processo do Laboratório pelo viewer isolado do SlideFlow; isso não significa suporte a dashboards arbitrários nem aceite visual final dos controles dentro do PowerPoint.

O `CoreClient` do LasecSimul continua pertencendo ao Extension Host e nao e uma API publica estavel. O provider Dart implementa o subconjunto NDJSON de que precisa e valida uma matriz explícita: protocolo 2 com Core 0.1.0. Essa é a única combinação aprovada pelos testes cross-repo atuais; qualquer outra versão é recusada até executar conformance e adicioná-la a `DashboardCoreCompatibility`. Evoluir para uma API pública e versionada do host continua pendente. No LasecSimul, outputs de telemetria em cada refresh usam `getComponentStates` em uma chamada Core em lote; a medição do custo e da latência fora do fixture e em Core adicionais continua pendente.

Para regenerar o fixture cruzado em checkouts lado a lado, execute `npm run test:dashboard:fixture` em `LasecSimul/extension` com o LasecSimul instalado no VS Code. O script consulta `getPropertySchemas` no Core instalado, usa o catálogo localizado no checkout e grava o pacote no diretório de integração do SlideFlow. Se os repositórios estiverem em outros caminhos, passe o diretório destino ao script. O VS Code não precisa estar aberto.

No Windows, o SlideFlow primeiro aceita `LASECSIMUL_CORE_PATH` apontando diretamente para `lasecsimul-core.exe`; se o arquivo configurado não existir, tenta a descoberta automática nas instalações do VS Code, VS Code Insiders, VSCodium e VS Code OSS. `LASECSIMUL_EXTENSION_PATH` continua aceitando a pasta raiz da extensão. Esses overrides são opcionais e não são gravados no PPTX. A compatibilidade de execução continua vinculada ao protocolo declarado no pacote e negociado no handshake do Core.

**Estado do exportador no LasecSimul:** existe o comando `LasecSimul: Export Dashboard to Lazec Slide Flow`. Ele escolhe uma Tela HMI do projeto aberto e grava um `.lazecdashboard` com snapshot do grafo, modelo Core resolvido, runtime isolado e preview PNG. O runtime gera uma vista somente leitura, navega entre as páginas e encaminha controles HMI configurados como `actionTarget`/`actionProperty` por bindings de parâmetros com schema e limites aplicados no host. Propriedades string enumeradas são renderizadas como ComboBox, com valores e rótulos do catálogo LasecSimul e validação no provider. A sessão mantém valores transitórios em memória e Reset restaura os valores do pacote. O runtime não empacota o bundle do editor e não fornece edição de HTML/CSS/JS no SlideFlow.

**Limite funcional atual:** o renderer preserva simbolos SVG do catalogo e a previa estatica inicial. Bindings primarios escalares, multicanais `channelHistory` e bitmask sao outputs tipados que o provider valida e decodifica pelo `getComponentStates`. O runtime consulta telemetria a cada 33 ms (alvo de 30 Hz) e atualiza readout, barra indicadora e tendencia. No soak Windows, a tendencia redesenhou a cerca de 27–30 Hz, com no maximo uma consulta simultanea. Esse fluxo entrega snapshots do valor atual e coalesce atualizacoes intermediarias; ainda nao conta amostras internas geradas/evictadas pelo solver. A medicao de 16 ms causou acess violations no Core instalado e no plugin WebView2 sob carga, por isso essa frequencia foi rejeitada. A comparacao visual quantitativa com a HMI de origem em varios DPI e widgets, a taxa de perda de amostras do solver e orcamentos de CPU/memoria em hardware de release seguem em aberto. O runtime projeta simbolos para uma vista somente leitura, nao reproduz toda a semantica/estetica de gauges, tanques e lampadas; bindings secundarios B/C, embeds do Laboratorio, subcircuitos e dependencias especiais continuam recusados. Evidencias: `docs/experiments/dashboard-functional-status-2026-12-02.md` e `docs/experiments/dashboard-runtime-baseline-2026-12-02.json`.

## 7. Relação com o PPTX / OPC

O PPTX grava a metadata e cada `.lazecdashboard` como custom XML data parts OPC padrão (`customXml/itemN.xml`) associados à parte Presentation pelo relationship padrão `.../relationships/customXml`. O envelope XML do dashboard guarda `packageId`, SHA-256 e o arquivo `.lazecdashboard` em base64; `itemPropsN.xml` registra a identidade GUID e o schema URI. A metadata do deck permanece JSON versionado dentro de um envelope XML e associa o hash/packageId à atividade. Essa forma evita relationships privadas que o PowerPoint removia e foi aberta/salva com Microsoft PowerPoint 16.0 build 20527; depois do Save As, o parser recuperou pacote, atividade e fallback.

A codificação base64 aumenta em aproximadamente um terço o tamanho do payload antes da compressão OPC e implica reempacotar o XML customizado na gravação. Medir crescimento e tempo de abertura/gravação em dashboards grandes faz parte da matriz antes de declarar compatibilidade geral. O leitor também mantém suporte aos decks antigos com as partes `ppt/lazec/` e relações Lazec específicas, migrando-as ao formato custom XML quando SlideFlow salva.

O fallback convencional é uma imagem PNG inserida como imagem comum do slide, com tamanho/posição que o próprio autor possa editar. A imagem não é uma relação de conteúdo executável. SlideFlow abre o pacote interativo somente via activity metadata e ação explícita. Se Office remover partes customizadas ao salvar, a imagem permanece visível e o add-in oferece recuperação apenas quando metadata/pacote passam a validação.

`slideId` é identidade estável do modelo SlideFlow, nunca índice visual. Mover mantém o ID; duplicar cria novo `slideId` e novo `activityId`. Pacotes imutáveis podem compartilhar mesmo `packageId`/hash em dois slides. Recursos repetidos são deduplicados por hash.

## 8. Importação, preview e atualização

Importação é transacional: validar tudo em memória, validar compatibilidade de runtime e licenças declaradas, preparar preview, associar atividade ao slide, depois gravar o PPTX. Qualquer falha cancela toda a importação. Atualização substitui o pacote pelo `packageId` referenciado por uma nova exportação aprovada pelo autor no VS Code/LasecSimul; mantém preview anterior até novo preview validado. Hash inconsistente nunca vira fallback silencioso para pacote diferente.

PowerPoint sem add-in ou Core compat?vel usa a imagem convencional do slide. O adapter COM l? a atividade e o pacote do Custom XML incorporado, valida o hash e inicia o viewer isolado; o PowerPoint n?o depende de `.lazecdashboard` externo. A aceita??o local confirmou o cart?o de consentimento e o in?cio do Core, mas o viewer permaneceu sem conte?do vis?vel no ensaio do PowerPoint 16.0. A remo??o do fullscreen nativo n?o corrigiu a renderiza??o; a falha continua aberta.

## 9. Limites conhecidos da auditoria atual

### Estado vigente do Laborat?rio no PowerPoint (3 dez. 2026)

Esta atualiza??o substitui, para o perfil do Laborat?rio de C?lculo, os trechos hist?ricos que dizem que o PowerPoint ainda n?o tem host ou que embeds do Laborat?rio s?o recusados. O COM Add-in resolve atividade, packageId e SHA-256 nos Custom XML do PPTX, envia os bytes embutidos ao viewer isolado do SlideFlow e n?o usa arquivo `.lazecdashboard` externo. Tanque, Primeira ordem e Sensor s?o executados pelo Core instalado, com defini??es/subsistemas embutidos no pacote, canais de s?rie e par?metros allowlisted. Fun??es, Limites e Eixo permanecem no bundle offline oficial. Isso n?o amplia o suporte a qualquer embed arbitr?rio, subcircuito gen?rico ou depend?ncia especial.

O teste Windows do provider/Core e do WebView2 validou Run, altera??o de par?metro e s?ries no runtime Dashboard do Desktop. No PowerPoint 16.0, o COM leu os bytes embutidos, mostrou o consentimento e iniciou o Core instalado. Ao clicar em ?Executar no PowerPoint?, o cart?o desapareceu e a ?rea do viewer ficou apenas com o fundo escuro, sem tela de carregamento, mensagem de erro ou conte?do do WebView vis?vel. A vers?o 2.2.37 instalada reproduz o problema mesmo sem a solicita??o de fullscreen nativo. A sess?o Core permaneceu ativa; a origem exata da falha visual ainda n?o foi isolada. A integra??o PowerPoint segue sem aceite at? exibir o Lab, permitir intera??o e comprovar mudan?a de sa?da no slide.

O LasecSimul persiste `VisualDocument` no `.lsproj` e já oferece exportação de telas HMI para `.lazecdashboard`. A fronteira de autoria é deliberada: o SlideFlow é um cliente de visualização e execução; não cria nem altera telas, bindings, HTML, CSS ou JavaScript. Toda mudança de definição é feita no VS Code/LasecSimul, exportada como uma nova versão e então importada/substituída no PPTX. O SlideFlow pode alterar estado de execução por bindings autorizados (por exemplo, setpoints), sem gravar essas alterações na definição do dashboard.

Parte do Laboratório roda num bundle JS AMD inline de aproximadamente 365 KB, mas `LabEmbedHost`, `ProcessExperiment`, `TelemetryHub` e acesso ao Core nativo continuam no Extension Host/Core. O perfil `core-visual-v1` inclui o modelo e usa o Core instalado por meio do provider dedicado; o VS Code pode estar fechado durante a apresentação. `static-math-v1` é o modo de contingência sem simulação. Snapshot nunca pode ser apresentado como interação real. O perfil atual exporta bindings escalares e canais únicos, com leitura dinâmica, indicador, tendência em janela temporal e controles autorizados. A comparação controlada validou `graphics.value_display`, `graphics.math.trend` e slider; não demonstra paridade dos demais widgets. Bindings secundários, `vectorHistory`, atividades embutidas do Laboratório de Cálculo e dependências especiais continuam fora do perfil e devem ser rejeitados com erro explícito até receberem suporte.

**Contêiner do PowerPoint:** o `.pptx` é o artefato persistente e autossuficiente. A importação pode usar um `.lazecdashboard` como formato de intercâmbio, mas o escritor grava o ZIP completo no Custom XML do próprio PPTX junto da referência da atividade; o add-in obtém esses bytes desse Custom XML e os passa ao processo SlideFlow por um arquivo JSON IPC temporário e privado. Não é criado nem exigido um arquivo `.lazecdashboard` ao lado da apresentação durante a execução. O estado IPC temporário é removido quando o add-in fecha.
