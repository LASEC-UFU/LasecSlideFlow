# Telas HTML/JS como dashboard do LasecSlideFlow

Uma tela feita em HTML, CSS e JavaScript, ou um app Flutter Web compilado
para WebAssembly, pode virar um slide interativo do LasecSlideFlow. Ela é
empacotada como `.lazecdashboard` no modo `offline-interactive` (sem o Core
do LasecSimul), embutida no PPTX e executada no WebView2, offline e em
sandbox. Abrir o deck nunca executa a tela: aparece só a prévia
(`preview.png`).

Exemplos completos:
- HTML/JS/CSS: [`examples/dashboard-html/lancamento-obliquo`](../examples/dashboard-html/lancamento-obliquo);
- Flutter Web (WASM): [`examples/dashboard-flutter/parabola_wasm`](../examples/dashboard-flutter/parabola_wasm).

## 1. Montar a pasta

```
minha-tela/
  index.html     ponto de entrada
  app.js         todo o JavaScript (pode haver vários .js)
  style.css
  preview.png    print da tela, mostrado no slide antes de executar
  img/ fonts/    o que mais a tela usar
```

## 2. Regras (impostas pelo CSP do host)

| Funciona | Não funciona |
|---|---|
| `<script src="app.js">` com arquivo da pasta | `<script>` com código dentro do HTML |
| `addEventListener` no `.js` | `onclick="..."` e outros `on...=` no HTML |
| CSS em arquivo e `style="..."` | Bibliotecas por URL (CDN). Copie o `.js`/`.css` para a pasta |
| Imagens, fontes, áudio/vídeo da pasta e imagens `data:` | `fetch`/XHR/WebSocket, inclusive para arquivos da própria pasta. Coloque dados num `.js` (`const dados = {...}`) |
| Canvas, SVG, animações | `eval`, `new Function`, `setTimeout("texto")` |
| | Workers, WebAssembly (só em build Flutter, ver abaixo), `import()` dinâmico, iframes, formulários, pop-ups, downloads |

Bibliotecas de terceiros (Chart.js, D3 etc.) funcionam se o arquivo estiver
na pasta e a biblioteca não usar `eval`/`new Function`. Verifique a licença.

Limites: até 511 arquivos, 16 MiB por arquivo e 64 MiB no total.

## 3. Ponte com o host (opcional)

Dentro do LasecSlideFlow existe `window.lazec`. Fora dele (abrindo o
`index.html` no navegador para desenvolver) não existe, então teste antes:

```js
if (window.lazec) {
  const estado = await window.lazec.getState();   // objeto da sessão
  await window.lazec.setState({ angulo: 30 });     // até 16 KiB
  await window.lazec.requestFullscreen();
}
```

O estado vale enquanto a tela está aberta; fechar e abrir de novo começa do
zero. `event.emit` exige `--capability dashboard-events` e um host que
trate o evento.

## 4. Empacotar

Não é preciso empacotar à mão: **Inserir projeto web** (no editor e no
add-in do PowerPoint) aceita a pasta do projeto pelo `index.html`, um `.zip`
com o projeto ou um `.lazecdashboard` pronto, e empacota com as mesmas
verificações abaixo. Erros impedem a inserção; avisos pedem confirmação.

O comando abaixo continua disponível para gerar o pacote fora do app:

```
dart run tool/pack_dashboard.dart minha-tela
dart run tool/pack_dashboard.dart minha-tela -o aula3.lazecdashboard --id aula3 --name "Aula 3"
```

O empacotador:
- gera o `manifest.json` com SHA-256, tamanho e tipo de cada arquivo;
- recusa o que certamente não funciona (script inline, `on...=`, CDN,
  `.wasm` fora de build Flutter, extensões desconhecidas, pastas reservadas `simulation/` e
  `modules/`);
- avisa sobre APIs bloqueadas encontradas no `.js` (`fetch`, `eval`,
  workers…), sem recusar. É uma checagem textual, não uma garantia;
- gera uma prévia simples se faltar `preview.png`.

Um `.lazecdashboard` recebido de outra pessoa é conferido pelo mesmo leitor
que o SlideFlow usa ao abrir o slide (manifesto, SHA-256, tamanhos, CSP).

Para gerar o `preview.png` a partir da própria tela (Edge instalado):

```powershell
& "C:\Program Files (x86)\Microsoft\Edge\Application\msedge.exe" --headless=new `
  --hide-scrollbars --window-size=1000,720 --screenshot="$PWD\preview.png" `
  "file:///$($PWD.Path.Replace('\','/'))/index.html"
```

## 5. Usar no slide

No editor do LasecSlideFlow, aba **LasecFlow** → grupo **Slides
interativos** → **Inserir projeto web**: escolha o `index.html`, o `.zip` ou o
`.lazecdashboard` e um slide novo é criado com a tela. Para pôr a tela num slide já existente, use **Importar
pacote web** na aba Dashboard. Ao salvar, o pacote vai junto no PPTX. Na
apresentação, o slide mostra a prévia e o botão **Executar**.

No PowerPoint (add-in LasecSlideFlow), aba **LasecFlow** → **Inserir projeto
web** aceita os mesmos arquivos, empacota com o `LasecSlideFlow.exe`
(`--pack-dashboard`, sem janela), cria o slide com a prévia nativa e guarda o
pacote no PPTX. Ao
selecionar o slide, no modo de edição ou na apresentação, a tela roda sobre a
área do slide, no viewer isolado do LasecSlideFlow. Ver
[slides-interativos-powerpoint.md](slides-interativos-powerpoint.md).

## Flutter Web compilado para WebAssembly

O LasecSlideFlow importa o **app compilado**, não o código-fonte:

```
flutter build web --wasm --no-web-resources-cdn
dart run tool/pack_dashboard.dart build/web -o app.lazecdashboard --id app --name "Meu app" --preview preview.png
```

O empacotador reconhece o build pelo `flutter_bootstrap.js` (ou use
`--flutter`). Ele recusa build sem `main.dart.wasm`, `main.dart.mjs`,
`canvaskit/skwasm.js`/`.wasm` ou que use a CDN do Google para o renderer
(falta `--no-web-resources-cdn`). E ajusta o build ao host:

- remove o service worker (bloqueado), o `manifest.json` PWA e o
  `version.json`; tira `<base href>` e `<link rel="manifest">` do
  `index.html`;
- remove o que o WebView2 (Chromium com WasmGC) nunca carrega: o fallback
  dart2js (`main.dart.js` + CanvasKit), `skwasm_heavy`, `wimp` e os
  `.symbols`. `--flutter-keep-all` mantém tudo (pacote maior);
- grava `"sandbox": "webassembly"` no manifest.

O exemplo Parábola tem 2,7 MB empacotado (16 MB sem a poda).

Fontes: sem internet o Flutter Web não baixa a Roboto. Declare as fontes em
`pubspec.yaml` (o exemplo usa `assets/fonts`) com a licença delas.

### Sandbox `webassembly`

Só pacotes `offline-interactive` podem declarar esse perfil, e só eles
aceitam `.wasm`. Em relação ao perfil `strict` (HTML), o CSP libera apenas o
necessário para o Flutter:

| Diretiva | `strict` | `webassembly` |
|---|---|---|
| `script-src` | `'self'` | `'self' 'wasm-unsafe-eval'` (compilar WASM; `eval`/`new Function` continuam bloqueados) |
| `connect-src` | `'none'` | `'self'` (baixar os próprios assets do pacote) |
| `img-src` | `'self' data:` | `'self' data: blob:` |
| `worker-src` | `'none'` | `'none'` |

Workers continuam bloqueados e a página não é isolada por origem (sem
COOP/COEP). Assim o Flutter usa o renderer skwasm de uma thread, que não
precisa de worker. O skwasm multithread cria um worker a partir de uma URL
`blob:`, e permitir isso abriria o sandbox sem ganho para um slide. O
servidor continua sendo o loopback com caminho de token: só os arquivos do
pacote são acessíveis. Internet, outras portas locais, arquivos do disco,
WebSocket, workers (inclusive `blob:`), service worker, câmera, localização
e área de transferência seguem bloqueados.

## O que foi verificado

Testes automatizados:

- `test/dashboard_html_packer_test.dart` e `test/dashboard_flutter_packer_test.dart`:
  empacotamento HTML e Flutter (poda do build, recusa de CDN/build
  incompleto/`.wasm` fora do Flutter), perfil de sandbox e CSP;
- `integration_test/dashboard_html_example_test.dart` (WebView2, Windows): o
  exemplo HTML calcula, desenha e guarda estado por `window.lazec`; `eval`,
  `new Function`, script inline, worker, WebAssembly e `fetch` bloqueados;
  importar no PPTX → salvar → reabrir → **Executar**;
- `integration_test/dashboard_flutter_wasm_test.dart` (WebView2, Windows): o
  app Parábola roda em dart2wasm, **pinta** (captura da WebView com conteúdo),
  responde a cliques e à ponte; o sandbox WASM bloqueia `eval`, script
  inline, internet, outra porta local, arquivo local, WebSocket, worker,
  worker `blob:`, service worker, câmera, localização e área de
  transferência; o pacote sobrevive a importar → salvar → reabrir; um deck
  salvo pelo PowerPoint roda o slide Flutter no player do SlideFlow.

No PowerPoint (modo de edição e apresentação) ver
[slides-interativos-powerpoint.md](slides-interativos-powerpoint.md).
