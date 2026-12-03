# Telas HTML/JS como dashboard do LasecSlideFlow

Uma tela feita em HTML, CSS e JavaScript pode virar um slide interativo do
LasecSlideFlow. Ela é empacotada como `.lazecdashboard` no modo
`offline-interactive` (sem o Core do LasecSimul), embutida no PPTX e executada
no WebView2 do Desktop quando o apresentador clica em **Executar**. Abrir o
deck nunca executa a tela: aparece só a prévia (`preview.png`).

Exemplo completo: [`examples/dashboard-html/lancamento-obliquo`](../examples/dashboard-html/lancamento-obliquo).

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
| | Workers, WebAssembly, `import()` dinâmico, iframes, formulários, pop-ups, downloads |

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

```
dart run tool/pack_dashboard.dart minha-tela
dart run tool/pack_dashboard.dart minha-tela -o aula3.lazecdashboard --id aula3 --name "Aula 3"
```

O empacotador:
- gera o `manifest.json` com SHA-256, tamanho e tipo de cada arquivo;
- recusa o que certamente não funciona (script inline, `on...=`, CDN,
  `.wasm`, extensões desconhecidas, pastas reservadas `simulation/` e
  `modules/`);
- avisa sobre APIs bloqueadas encontradas no `.js` (`fetch`, `eval`,
  workers…), sem recusar. É uma checagem textual, não uma garantia;
- gera uma prévia simples se faltar `preview.png`;
- valida o resultado com o mesmo leitor que o SlideFlow usa ao importar.

Para gerar o `preview.png` a partir da própria tela (Edge instalado):

```powershell
& "C:\Program Files (x86)\Microsoft\Edge\Application\msedge.exe" --headless=new `
  --hide-scrollbars --window-size=1000,720 --screenshot="$PWD\preview.png" `
  "file:///$($PWD.Path.Replace('\','/'))/index.html"
```

## 5. Usar no slide

No editor do LasecSlideFlow, selecione o slide e use o botão da faixa de
dashboard **Importar do LasecSimul**: apesar do nome, ele aceita qualquer
`.lazecdashboard`, inclusive os gerados por este empacotador. Ao
salvar, o pacote vai junto no PPTX. Na apresentação, o slide mostra a prévia
e o botão **Executar**.

## O que foi verificado

`test/dashboard_html_packer_test.dart` e
`integration_test/dashboard_html_example_test.dart` (WebView2 real, Windows):

- o exemplo carrega, calcula e desenha (alcance 40,77 m para 45°/20 m/s),
  responde a interação e guarda estado por `window.lazec`;
- código do pacote tem `eval`, `new Function`, `setTimeout("…")`, script
  inline, worker, WebAssembly e `fetch` (externo e local) bloqueados;
- importar no PPTX → salvar → reabrir → **Executar** abre a tela, e fechar
  volta à apresentação.

Não verificado: a tela dentro do PowerPoint (host COM) com um pacote feito à
mão. O host COM usa o mesmo viewer do SlideFlow, mas esse caminho só foi
testado com pacotes exportados pelo LasecSimul.
