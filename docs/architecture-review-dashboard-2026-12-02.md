# Decisao arquitetural do Dashboard Interactive

Data da revisao: 2 de dezembro de 2026

## Recomendacao

**Manter a autoria exclusivamente no VS Code/LasecSimul e, no SlideFlow, importar, visualizar e executar o dashboard usando uma sessão isolada do Core LasecSimul instalado. A próxima mudança de maior valor é desacoplar a inicialização da estrutura interna da extensão VS Code e fechar a compatibilidade semântica entre pacote e versão real do Core. O protocolo IPC v2 e o campo `coreModelSchemaVersion: 1` já fornecem parte desse contrato; a validação deve evoluir sem trocar o runtime visual ou reescrever o SlideFlow.**

Essa prioridade reduz o risco de incompatibilidade entre versoes e melhora a capacidade de diagnosticar falhas sem mudar o fluxo de autoria que o usuario definiu. A evidência atual sustenta a viabilidade do provider local para um perfil pequeno de widgets. Ainda nao sustenta cobertura ampla, estabilidade entre versoes do Core, nem vantagem de uma reescrita multiplataforma.

## 1. O que aprendemos no projeto

O arquivo de contexto contem 75 partes e descreve uma plataforma ampla: editor Desktop, add-in PowerPoint, API de apresentacao, agentes, Quiz, Python, Dashboard, Presenter/Kiosk, Moodle, seguranca e distribuicao. O trabalho implementado neste tranche e a infraestrutura de atividades/PPTX e, especificamente, a integracao de Dashboard com LasecSimul. Os resultados deste tranche nao provam que as demais partes estejam implementadas ou prontas para producao.

A decisao de produto para Dashboard foi definida pelo usuario: o VS Code com LasecSimul e a unica superficie para criar e editar telas, widgets, bindings, layout, HTML, CSS, JavaScript e assets. O SlideFlow importa um pacote novo exportado pelo LasecSimul, persiste-o no PPTX, exibe o preview, solicita autorizacao e executa. Alteracoes de setpoint afetam apenas a simulacao corrente; nao alteram a definicao do dashboard nem sao salvas no PPTX.

### Evidencia observada

- O pacote `.lazecdashboard` e produzido pelo exporter de producao do LasecSimul 0.0.100 e inclui `VisualDocument`, runtime, preview, snapshot do projeto e modelo Core resolvido.
- O IPC já valida `protocolVersion: 2`; o manifest agora declara `coreModelSchemaVersion: 1`. Pacotes v1 legados sem esse campo são lidos como schema 1; versões desconhecidas são recusadas. Essa versão descreve o JSON resolvido, não a versão do binário/Core.
- O SlideFlow valida pacote/manifest/hash, associa a atividade a um identificador estavel de slide e persiste recurso e metadados por partes OPC/XML customizadas, com preview convencional.
- No Windows, o provider inicia uma sessao Core por dashboard a partir da instalacao local do LasecSimul. O JavaScript do dashboard recebe uma bridge allowlisted; nao recebe pipe, handle de processo ou API nativa. O SlideFlow nao abre o VS Code para editar a tela.
- A repetição nativa com o Core Release e WebView2 iniciou o provider em 182 ms. Em 10 interações locais, o evento do slider até o valor visível no DOM teve p50 de 72 ms e p95 de 78 ms, com 10/10 leituras-alvo observadas. É uma amostra pequena, de uma máquina e de um fixture; não caracteriza um p95 de produto.
- Uma serie com 19 amostras produzidas pelo Core instalado foi reproduzida no bundle real do HMI e no runtime exportado, em intervalo nominal de 100 ms. Ambos terminaram em `8.00 V`, com janela temporal de -30 a 0 s e geometria de tendencia compativel. Isso valida o caminho de apresentacao para display, tendencia e slider; nao mede equivalencia temporal de duas simulacoes independentes, latencia ponta a ponta ou perdas de solver sob carga.
- Um PPTX contendo pacote, metadados e fallback passou por Save As no PowerPoint 16.0 build 20527 e foi reaberto no SlideFlow. Um build do Office nao e uma matriz de compatibilidade.
- Testes atuais aprovados: testes do runtime visual; quatro testes de integração Windows do provider/Core/WebView2; um teste de importação, Save/Reopen, autorização e player. A extensão LasecSimul também gera o fixture usando Core instalado.

Evidencia detalhada: [baseline exploratoria](experiments/dashboard-runtime-baseline-2026-12-02.md), [comparacao HMI/runtime com amostras do Core](experiments/dashboard-visual-comparison-2026-12-02.md), [serie bruta](experiments/dashboard-core-readout-series-2026-12-02.json) e [especificacao do pacote](lazec-interactive-dashboard-package.md).

### Gargalos e perguntas ainda abertas

1. **Dependência de instalação e compatibilidade:** o provider valida `protocolVersion=2`, exige `hello.serverVersion` não vazio e procura o executável nas pastas de extensões VS Code/VSCodium, além de aceitar caminhos configurados. A versão vem de `PROJECT_VERSION` no CMake do Core (atualmente `0.1.0`). `DashboardCoreCompatibility` agora aceita explicitamente apenas o par protocolo 2/Core 0.1.0, coberto pela integração Windows; versões não registradas falham antes de iniciar a sessão de simulação. A matriz ainda precisa crescer com novas versões depois de cada conformance cross-repo.
2. **Cobertura semantica:** display, trend e slider foram comparados. Gauge, tanque, alarmes, tabelas, multi-channel, bindings secundarios, subcircuitos e embeds do Laboratorio nao estao cobertos pelo perfil atual. Widgets sem implementacao devem falhar explicitamente, nunca virar snapshot apresentado como interacao.
3. **Desempenho:** falta medir cold start repetido, tempo ate primeira amostra, jitter, leituras perdidas, CPU/memoria, efeito de polling em varios dashboards e tamanhos de pacote reais.
4. **Compatibilidade:** falta matriz de Core/LasecSimul, Windows/WebView2, PowerPoint e outros editores OOXML. O provider Core atual e Desktop Windows; nao ha provider de Dashboard para o add-in PowerPoint nem outros sistemas Desktop.
5. **Contrato publico:** manifest e bridge estao em v1. Falta gerar/compartilhar schema tipado e politica clara de compatibilidade/migracao entre exporter e SlideFlow.
6. **Portabilidade e licenca:** o pacote e transportavel dentro do PPTX, mas execucao viva requer Core instalado e compativel. A distribuicao combinada do codigo/runtime do LasecSimul tambem tem limites de licenca; manter a fronteira de pacote e host reduz copia de implementacao, mas uma distribuicao oficial ainda requer revisao de licenca.

### Metricas que devem orientar a decisao

- Equivalencia numerica e de eventos contra o Core/HMI de referencia, com tolerancia definida pelo solver e pelo canal; quantidade e duracao de amostras perdidas.
- Tempo cold start ate primeira leitura, p50/p95/p99 de acao→valor, jitter e throughput em estado estavel.
- CPU/RAM de pico, encerramento de processos/IPC apos fechar, sessoes concorrentes e erros de inicializacao.
- Compatibilidade por versao do pacote, exporter, runtime e Core; taxa de rejeicao correta para capacidades nao suportadas.
- Tamanho incremental do PPTX, tempo de parse/save, preservacao de partes OPC, fallback e atividade apos salvar no PowerPoint.
- Diferenca visual para elementos suportados, incluindo viewport, escala, layout, legibilidade e acessibilidade.
- Seguranca: nenhuma execucao ao abrir/importar/navegar; 100% de recusas a origem, capacidade, binding, caminho e comando fora da allowlist.

Os valores de desempenho atuais sao baseline local, nao meta. Uma meta de regressao deve ser definida depois de varias repeticoes na mesma maquina e baseline direto HMI/Core.

**Atualizacao apos corrigir a amostragem adaptativa (2 dez. 2026):** a repeticao completa no Core Release e WebView2 rodou 20 s a 10 Hz, 20 s a 30 Hz e 60 s a 60 Hz. O Oscope agora grava em `postStep()`, apos o Scheduler aceitar um passo; antes, gravava dentro de `observeSolution()`, que tambem pode rodar em tentativas adaptativas rejeitadas e produzir timestamps especulativos. O runtime aplicou 18.311/18.311, 18.739/18.739 e 53.104/53.104 amostras geradas/recebidas; lacunas inferidas e recuos ficaram em zero em todas as taxas. Todas as amostras recebidas chegaram ao grafico, sem falhas nas requisicoes de output. Escritas do slider tiveram p95/p99 de 11/12, 6/7 e 6/7 ms. Processo agregado atingiu 759/762/692 MiB de working set e consumiu 135/148/159% de um nucleo. O intervalo nominal do fixture foi 100 ms. E uma repeticao em uma maquina e um fixture; representa evidencia de que a correcao resolveu o caso observado, nao ainda um orcamento geral de produto. JSON completo: [`dashboard-runtime-metrics-2026-12-02.json`](experiments/dashboard-runtime-metrics-2026-12-02.json).

## 2. Topologias promissoras e evidencias

| Topologia | Quando e como funciona | Evidencia e comparacao | Aplicacao e limites neste projeto |
|---|---|---|---|
| Provider local isolado, com contrato explicito | SlideFlow valida o pacote e abre um processo/sessao Core por dashboard; WebView so recebe dados e comandos de capabilities declaradas. Funciona offline se Core e pacote estiverem instalados. | Implementado no Windows. No fixture local: startup 186 ms; 10/10 valores-alvo em 10 interacoes; p50/p95 DOM 191/215 ms. Amostras reais do Core reproduzidas em HMI/runtime concordaram para os tres widgets testados. Nao houve comparacao A/B com outra topologia. | Melhor ajuste ao fluxo acordado e menor mudanca. A dependencia de executavel e protocolo internos do VS Code e o maior risco atual. Nao inferir cobertura do catalogo nem estabilidade entre releases.
| Host oficial local distribuido com LasecSimul | LasecSimul fornece um launcher/servico local com versao e API semantica estaveis; SlideFlow solicita uma sessao e troca mensagens JSON limitadas. VS Code pode estar fechado, mas o runtime/Core compativel permanece instalado. | E uma mudanca proposta, nao medida. O processo isolado e a bridge existente fornecem uma base local; nao ha paper que quantifique beneficio para este caso. | Recomendacao como proximo passo. Mantem autoria externa e runtime local/offline; reduz acoplamento a pastas e ABI interna. Custo medio, requer contrato, instalador/versionamento e matriz de compatibilidade.
| Core ou runtime copiado para dentro do SlideFlow | O app leva binarios e/ou reimplementa o runtime de autoria para remover dependencias externas. | Nenhuma medicao local ou fonte comparativa mostra ganho. | Rejeitar por enquanto: aumenta duplicacao, superficie de atualizacao, risco de licenca e divergencia visual. Reconsiderar apenas se uso sem instalacao do LasecSimul for requisito de produto com demanda observada.
| Servico remoto central | O player chama um servico remoto para solver, telemetria e estado partilhado. | Sem prototipo ou dados locais. Literatura de cloud/serverless nao estima latencia de apresentacao local nem custo operacional para nossos utilizadores. | Opcional futuro para colaboracao multiusuario; nao como caminho base, pois requer rede/operacao e enfraquece o uso offline e a portabilidade do PPTX.
| Reescrita completa do runtime/editor em Flutter/WebAssembly/JS | Um novo motor tentaria executar todas as atividades e dashboards em todas as plataformas. | Sem medicao de custo total, fidelidade, interoperabilidade ou regressao. | Nao priorizar: destruiria o editor de autoria ja existente no LasecSimul e criaria paridade com seus widgets, Core, Office, Moodle e agentes sem prova de que a duplicacao e o gargalo principal.

### O que a literatura contribui — e o que nao permite concluir

- Santana et al., **Bug Analysis in Jupyter Notebook Projects** (TOSEM 2024), mineraram 14.740 commits de 105 repositorios, analisaram 30.416 posts do Stack Overflow e entrevistaram 19 profissionais; tambem aplicaram pesquisa com 91 cientistas de dados. O estudo identifica bugs de ambiente/configuracao, versao e implantacao como desafios. Ele nao mede taxa de reexecucao de 863.878 notebooks e nao compara runtimes. Essa evidencia apoia testar instalacao, versao e diagnostico, mas nao a escolha de Pyodide ou de um host especifico. [Artigo primario](https://doi.org/10.1145/3641539).
- Mietchen et al., **Computational reproducibility of Jupyter notebooks from biomedical publications** (GigaScience 2024), encontraram 27.271 notebooks de 2.660 repositorios; 15.817 Python notebooks com dependencias declaradas foram tentados, 10.388 tiveram todas as dependencias instaladas, e 1.203 executaram sem erro; 879 produziram resultados iguais aos reportados e 324 diferiram. O corpus e de notebooks ligados a artigos biomedicos, nao de paines didaticos. Apoia incluir versoes, dependencias e verificacao de execucao nos pacotes executaveis, sem prever nossa taxa de sucesso. [Artigo primario](https://doi.org/10.1093/gigascience/giad113).
- Agache et al., **Firecracker** (USENIX NSDI 2020), comparam hipervisores para workloads serverless multi-tenant e reportam inicializacao da VM aproximadamente na faixa de 155–170 ms no setup avaliado, com modo pre-configurado mais rapido. Esse contexto busca isolamento forte de workloads nao confiaveis em infraestrutura cloud. Ele nao prova que o SlideFlow precise de microVM nem estima custo de um processo Core separado no Windows. [Artigo primario e dados](https://www.usenix.org/conference/nsdi20/presentation/agache).
- Microsoft descreve o modelo de processos do WebView2: processos renderer e browser sao distintos e o agrupamento pode mudar com recursos, origem e user-data folder. Isso sustenta nao tratar WebView como fronteira suficiente para o processo solver nem presumir isolamento um-para-um; a sessao Core e controlada pelo host nativo. Documentacao de plataforma, nao estudo comparativo. [Process model](https://learn.microsoft.com/en-us/microsoft-edge/webview2/concepts/process-model).

Nenhum desses trabalhos compara estas topologias com LasecSimul/SlideFlow. Beneficio, custo de manutencao e latencia do host oficial continuam hipotese de engenharia a validar no produto.

**Correcao bibliografica:** uma versao anterior deste documento atribuia a Santana et al. a estatistica de que 24,11% de 863.878 execucoes de notebooks terminaram sem erro. Essa estatistica pertence a outro estudo de reprodutibilidade em notebooks GitHub e nao ao artigo TOSEM citado. Foi removida desta comparacao para nao misturar datasets e perguntas de pesquisa.

## 3. Opcoes de mudanca para o SlideFlow

| Opcao | Mecanismo para o gargalo | Qualidade da evidencia e impacto esperado | Custo e riscos |
|---|---|---|---|
| Incremental: endurecer o contrato atual | Versao explicita de Core/protocolo, handshake de capacidades, erros de incompatibilidade, schemas gerados e testes de conformance por exporter/runtime. | Alta evidencia de que o fluxo atual funciona para o perfil pequeno; impacto de estabilidade e cobertura e esperado, ainda nao medido. | Baixo/medio. Risco de API ainda refletir detalhes internos e exigir adaptacao por release.
| Estrutural: host oficial do Core | Launcher local versionado separa caminho interno da extensao de VS Code e gerencia inicio, sessao e encerramento. | Boa justificativa arquitetural pela dependencia interna observada; ganho numerico nao medido. Potencial alto para instalacao e suporte. | Medio. Exige coordenacao dos dois repositorios, pacote/distribuicao, compatibilidade e revisao de licenca.
| Combinacao incremental + host oficial | Primeiro definir e testar protocolo no provider atual; depois mover o mesmo contrato para host apoiado pelo LasecSimul, preservando importer, PPTX, WebView e bridge. | Maior probabilidade de entregar sem reescrita; preserva evidencias atuais e isola o risco da mudanca. | Medio. Contrato pode consolidar premissas erradas se nao incluir perfis e erros explicitos.
| Disruptiva: runtime unico substituto | Recriar widgets, solver, interacao e atividade em runtime multiplataforma. | Evidencia insuficiente; nenhuma medicao de paridade ou custo de ciclo de vida. | Muito alto, risco de regressao e divergencia funcional/legal; nao justificado hoje.
| Remota: solver como servico | Resolver interoperabilidade/escala por API central. | Nenhuma evidencia de demanda ou teste de latencia/rede. | Alto custo de operacao, disponibilidade e seguranca; desnecessario para primeiro caso offline.

## 4. Decisao e menor experimento para a proxima mudanca

**Próximo passo: desacoplar a descoberta do executável e expandir a matriz somente com evidência.** O contrato IPC já anuncia versão e o provider recusa combinações desconhecidas; a matriz inicial protocolo 2/Core 0.1.0 está implementada. O problema restante é a dependência do provider das pastas internas da extensão VS Code. Não há evidência de que o WebView, o PPTX ou o solver precisem ser substituídos.

### Arquitetura proposta

```text
VS Code + LasecSimul (autor/editor)
       | exporta .lazecdashboard imutavel
       v
SlideFlow: importa -> valida -> guarda no PPTX -> pede autorizacao
       |
       +-- preview.png se sem Core/sem perfil compativel
       |
       +-- bridge tipada, sem acesso nativo pelo JS
               |
        provider de sessao versionado
               |
        processo Core instalado e isolado
```

O manifesto declara formato e versoes min/max do runtime/Core, modelo resolvido, arquivos/hashes, elementos e capabilities usados. O launcher responde com versao, capacidades e erros tipados; SlideFlow recusa perfil incompatível antes de executar. Um dashboard nao pode carregar no player uma definicao editavel. Ao atualizar, o autor exporta uma nova versao no VS Code/LasecSimul e substitui o pacote; estado de interacao e descartado no fechamento.

### Experimento minimo

1. Fixar o fixture atual e coletar baseline do provider/Core: 30 inicializações frias e 30 sequências de 100 alterações autorizadas do slider, em máquina Windows registrada, com versões de LasecSimul/Core, WebView2, resolução e intervalo.
2. Estender o handshake atual, que já verifica `protocolVersion`, para anunciar versão de build real do Core e capacidades semânticas. O manifest já declara `coreModelSchemaVersion`; adicionar a faixa suportada de Core/runtime e recusar combinações desconhecidas antes de iniciar a simulação.
3. Executar o mesmo fixture com VS Code fechado após a instalação. Verificar as mesmas amostras numéricas no Core e DOM; medir primeira leitura, p50/p95/p99, jitter, perdas, CPU/RAM e cleanup. Comparar o provider atual com o caminho que consome o contrato publicado.
4. Casos negativos: versão desconhecida, capability ausente, binding fora da allowlist, hash/modelo inválido, timeout e fechamento durante execução. Nenhum deve abrir uma sessão utilizável, alterar pacote/PPTX ou deixar processo/pipe vivo.
5. Confirmar que importar, salvar, reabrir e aprovar a execução preserva packageId/hash, atividade, preview e dados do PPTX. A edição permanece indisponível no SlideFlow.

**Avancar para um host oficial** se o contrato passar todos os casos negativos, a equivalencia numerica respeitar tolerancia do solver, nao houver amostras perdidas em carga nominal e o p95 nao piorar mais de 20% sobre o provider atual nas mesmas condicoes. O limite de 20% e um gate inicial de engenharia, nao um resultado de pesquisa; se a variacao entre repeticoes do baseline for grande, primeiro aumentar amostra e substituir por intervalo de confianca. **Ajustar** se equivalencia passar e a degradacao puder ser atribuida a handshake/IPC com correcao delimitada. **Abandonar o caminho local reconstruido** se Core/API nao puderem expor uma sessao reproduzivel ou se widgets-alvo divergirem; preservar preview e requerer endpoint/host suportado oficialmente.

Apos o gate do contrato, testar ao menos duas outras familias prioritarias e duas versoes suportadas do Core. Antes de investir num host distribuivel, provar que o contrato suporta sessao/cleanup, que a politica de licenca permite a fronteira de distribuicao e que o instalador consegue versionar/atualizar o host sem exigir editor aberto.

**Incerteza que mais pesa:** se o Core instalado tera uma interface estavel e distribuivel fora dos detalhes internos da extensao VS Code, mantendo semantica suficiente para widgets e bindings prioritarios. Eu mudaria a recomendacao para um host oficial hospedado diretamente pelo LasecSimul se duas familias prioritarias divergirem com os mesmos frames, se o Core deixar de poder ser iniciado com VS Code fechado, ou se uma atualizacao compativel da extensao quebrar a inicializacao do SlideFlow. Eu reduziria o investimento no provider se a demanda real exigir que SlideFlow rode sem LasecSimul instalado; isso mudaria o requisito de produto e justificaria avaliar runtime compartilhado.

## Escopo que permanece fora desta decisao

A visao de 75 partes do projeto inclui metas para Quiz, Python, agentes, Presenter/Kiosk, Moodle, comunicacao e add-in PowerPoint. Esta decisao nao afirma que elas estejam completas. As evidencias do Dashboard nao comprovam isolamento Python, API de agentes entre hosts, runtime PowerPoint, seguranca Moodle ou compatibilidade universal OOXML. Cada uma requer auditoria, experimento e criterio proprio. O primeiro passo, neste escopo, e finalizar o contrato de runtime Dashboard e o perfil de compatibilidade.

## Atualização da prioridade: Laboratório no PowerPoint (3 dez. 2026)

O foco atual é colocar o Laboratório de Cálculo funcionando no PowerPoint. Funções, Limites e Eixo usam o bundle oficial em modo offline. Tanque, Primeira ordem e Sensor agora incluem suas plantas incorporadas, canais de séries e parâmetros permitidos no pacote; o provider isolado aciona o Core instalado sem depender do VS Code em execução. Edição continua exclusiva no VS Code.

Validações: Core real passou pelos cenários do Tanque (8), Primeira ordem/Sensor (5) e gravação de séries (3); o pacote de processo foi exportado e reproduzido no Core (111 amostras e evento de parâmetro); o provider Windows executou as três plantas; o WebView2 executou Run/slider do Tanque; e o add-in COM leu o Custom XML e enviou os bytes do PPTX sem arquivo externo.

O botão de consentimento agora cabe em uma viewport de 320×180 e passou no teste de widget; a captura do probe COM confirmou o botão inteiro visível no slide. O probe também confirmou inicialização do viewer e transporte dos bytes do PPTX. Ainda não há aceite do clique nem dos controles no PowerPoint: o agente de automação não pode ativar a janela porque o PowerPoint tem nível de integridade Windows superior. O processo de teste foi fechado. Os testes Windows anteriores validaram Run, slider e comunicação WebView2/Core no harness de integração do SlideFlow, mas não substituem esse clique de superfície. Não declarar esse gate como aprovado até executar a confirmação em uma janela controlável.
