# Parábola — exemplo de slide Flutter Web (WASM)

App Flutter compilado para WebAssembly (dart2wasm + renderer skwasm) que roda
como slide interativo do LasecSlideFlow: offline, em sandbox, no editor, no
modo apresentação e no PowerPoint (modo de edição e apresentação).

O app mostra f(x) = ax² + bx + c com botões para ajustar a, b e c, calcula
raízes e vértice e conversa com o host por `window.lazec`
(`getState`/`setState`, ver `lib/main.dart`). Fora do LasecSlideFlow a ponte
não existe e o app funciona sozinho.

## Compilar e empacotar

Na raiz deste exemplo:

```
flutter build web --wasm --no-web-resources-cdn
```

Na raiz do repositório:

```
dart run tool/pack_dashboard.dart examples/dashboard-flutter/parabola_wasm/build/web -o parabola.lazecdashboard --id parabola-wasm --name "Parábola (Flutter WASM)" --preview examples/dashboard-flutter/parabola_wasm/preview.png
```

`--no-web-resources-cdn` é obrigatório: sem ele o app baixaria o renderer do
Google e não abriria offline (o empacotador recusa esse build). As fontes
Roboto estão em `assets/fonts` pelo mesmo motivo; o Flutter Web não as
encontra sem internet.

O pacote gerado é o fixture `integration_test/fixtures/parabola-wasm.lazecdashboard`.
Detalhes do sandbox e do que o empacotador remove do build:
[docs/dashboard-html-package.md](../../../docs/dashboard-html-package.md#flutter-web-compilado-para-webassembly).
