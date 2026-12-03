# Comparação visual HMI e Dashboard

## Ensaio com leituras do Core

O fixture foi exportado pelo LasecSimul 0.0.100 usando o Core instalado. Uma execução nativa do Core coletou 19 valores da variável de tensão: leitura inicial, mudança para 8 V e a sequência de setpoints 6, 7, 8, 9, 10 e 8 V. O intervalo de coleta foi 100 ms. Os valores e a origem estão em [dashboard-core-readout-series-2026-12-02.json](dashboard-core-readout-series-2026-12-02.json).

O bundle Webview real do HMI e o JavaScript de produção exportado foram abertos em Chromium no mesmo viewport (1582 × 783) e receberam a mesma série, com o mesmo período. Os limites visuais de widgets definiram os recortes, para comparar os elementos sem confundir diferenças de escala do editor e do player. Relatório completo: [dashboard-visual-comparison-real-core-2026-12-02.json](dashboard-visual-comparison-real-core-2026-12-02.json).

Nesta repetição, o runtime do pacote preservou o SVG autoral do ComboBox e sobrepôs um controle HTML transparente para manter interação por mouse/teclado; a alteração do valor atualiza o texto SVG e segue pelo bridge tipado. O screenshot HMI ainda mostra `0.00`, enquanto o runtime mostra `Amarelo`, que é o enum inicial do Core. Isso expõe uma divergência real entre a apresentação numérica do componente na referência estática e o estado enum executado no runtime; os outros widgets do fixture não devem ser usados para inferir fidelidade do ComboBox.

Os dois renderizadores terminaram em `8,00 V`; no DOM, o valor é `8.00 V`. Ambos mostram janela temporal de −30 a 0 s, limites de escala compatíveis e a mesma sequência de amostras no traçado. O teste confirma que valores reais produzidos pelo Core podem ser reproduzidos pelo HMI e pelo runtime exportado para os três elementos deste fixture: display, trend e slider. Ele não executa duas simulações em paralelo nem compara pixels com uma métrica perceptual automatizada.

| HMI do LasecSimul | Runtime do pacote exportado |
|---|---|
| ![Captura HMI](dashboard-hmi-reference-2026-12-02.png) | ![Captura do runtime](dashboard-runtime-reference-2026-12-02.png) |

O fallback `preview.png` preserva valores padrão de estilo e usa marcador sem telemetria (`-.-- V`) em vez de inventar um zero. A captura após PowerPoint Save As mostra o preview sem executar o Dashboard: ![Fallback do PPTX](dashboard-powerpoint-fallback-2026-12-02.png). O PNG original está em [dashboard-package-preview-2026-12-02.png](dashboard-package-preview-2026-12-02.png).

O player mantém a proporção do canvas ao redimensionar a janela e escala os controles sobrepostos junto com ele. O rótulo HTML redundante do input foi retirado da tela; seu nome permanece como `aria-label`.

## Limites e próximos critérios

A série foi coletada pelo provider nativo numa execução e reproduzida nos dois renderizadores. Isto verifica transformação/apresentação com frames reais, mas não mede latência de ponta a ponta, jitter, perdas sob carga ou equivalência de dinâmica temporal entre duas execuções independentes. Os resultados cobrem apenas este fixture e estes três elementos. Reinspeção do exportador atual confirmou que o `input[type=range]` é invisível e que o estado do slider move o indicador SVG autoral; as capturas deste fixture mostram geometria compatível. A comparação registrada não usa métrica perceptual automatizada, então isso não demonstra equivalência pixel a pixel para todos os tamanhos e estados. A divergência do ComboBox descrita acima continua aberta; outros widgets e bindings ainda não têm equivalência demonstrada.

Próximos ensaios: medir latência slider→valor p50/p95 e amostras perdidas sob carga; repetir em taxas/janelas diferentes; adicionar ao menos dois indicadores; validar versões suportadas do Core e do Office. Avançar o perfil visual só com equivalência numérica dentro da tolerância do solver, leituras estáveis e ausência de escrita não autorizada. Se o catálogo/Core não oferecer contrato estável ou famílias prioritárias divergirem, solicitar um host/endpoint público do LasecSimul antes de ampliar o acoplamento interno.

## Reprodução

Na pasta `C:\SourceCode\LasecSimul\extension`:

```powershell
npm run test:dashboard:fixture
node scripts/render-dashboard-hmi-reference.cjs C:\SourceCode\LasecSlideFlow\integration_test\fixtures\lasecsimul-core-dashboard.lazecdashboard C:\SourceCode\LasecSlideFlow\build\lasecsimul-hmi-reference.png C:\SourceCode\LasecSlideFlow\build\dashboard-core-readout-series.json
```

O ensaio de integração Windows `integration_test/dashboard_core_native_test.dart` gera a série real. O script de renderização produz screenshots e relatório no diretório `build` do SlideFlow.

## Verificações realizadas

- TypeScript: compilação do bundle de extensão e testes do runtime visual (7 testes aprovados), incluindo ComboBox autoral/interativo.
- Exporter LasecSimul: fixture regenerado pelo Core Release com `coreModelSchemaVersion: 1` (28.401 bytes).
- Leitor de pacote SlideFlow: 22 testes aprovados, incluindo rejeição de schema desconhecido e compatibilidade com pacote legado sem o campo.
- Flutter Windows: integração Core/provider/WebView2 4/4 contra o Core Release atual, incluindo Slider, ComboBox, bridge, gráfico e soak de amostras.
- Flutter Windows: importação, save/reopen do PPTX, aprovação explícita e abertura do Dashboard (1/1).
- PowerPoint 16.0 build 20527: Save As e recuperação do pacote, atividade e imagem fallback pelo SlideFlow.

Na repetição com o pacote que declara `coreModelSchemaVersion: 1`, PowerPoint 16.0 build 20527 preservou pacote, atividade e fallback. O PPTX de entrada tinha 73.791 bytes e o salvo pelo Office 83.799 bytes; a diferença inclui a regravação normal do Office e não mede isoladamente o custo dos custom XML parts.
