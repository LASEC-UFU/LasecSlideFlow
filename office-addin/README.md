# LasecSlideFlow PowerPoint add-in

The add-in and the Desktop editor use the same Quiz fields and the same PPTX metadata. The PowerPoint add-in opens from the **Quiz** ribbon tab; the Desktop editor exposes the same Quiz panel from its **Quiz** ribbon tab.

## Quiz fields

Both editors write these fields inside the selected PowerPoint object's alt-text description:

- Question and four choices
- Correct choice, points, feedback visibility and time limit
- Advanced Quiz options and timer start behavior

The serialized contract is `quiz_data=<base64url-json>` under the existing invisible `{QUIZ}` marker. The schema is:

```json
{
  "schemaVersion": 1,
  "type": "multichoice",
  "question": "Question text",
  "choices": ["A", "B", "C", "D"],
  "correctIndex": 0,
  "points": 1,
  "showFeedback": true,
  "durationSeconds": 30,
  "developerMode": false,
  "startOnFirstResponse": false
}
```

The Quiz stays in the PPTX. There is no separate `.slideflow` quiz archive. The marker is stored in alt text and never drawn on the slide. Both editors preserve the object's existing descriptive alt text outside the marker.

## Installacao de producao no PowerPoint

O painel e servido em HTTPS pelo GitHub Pages do projeto MoodleQuiz. O workflow de deploy do LasecSlideFlow publica os arquivos `taskpane.html`, `taskpane.css`, `taskpane.js`, icones e manifesto de producao nesse site. O painel recebe atualizacoes quando esse deploy termina; depois de instalar o add-in uma vez, nao e necessario reinstalar para cada mudanca no JavaScript/HTML/CSS.

1. Baixe `manifest.production.xml` nos arquivos da release do LasecSlideFlow.
2. No PowerPoint, abra **Inserir > Suplementos > Mais Suplementos > Meus Suplementos > Carregar Meu Suplemento** e selecione o arquivo baixado. Os nomes podem variar conforme a versao do Office.
3. Abra o LasecSlideFlow Desktop para iniciar o servico local e a tela **Quiz** do PowerPoint para abrir o painel.

O manifesto de producao aponta para `https://lasec-ufu.github.io/MoodleQuiz/office-addin/`. Na primeira conexao, o navegador pode solicitar permissao para acessar o servico local; confirme para habilitar a integracao com o Desktop. Alteracoes somente no painel web sao atualizadas pelo Pages. Mudancas no manifesto (permissoes, comandos ou URLs) exigem carregar a nova versao do manifesto novamente ou redistribui-la pelo Microsoft 365.

## Desenvolvimento local no Windows

Requirements: PowerPoint Desktop, Node.js LTS/npm and LasecSlideFlow Desktop.

1. In this directory, run `npm install`.
2. Run `npx office-addin-dev-certs install` to trust the local development certificate.
3. Run `npm start` to host the task pane at `https://localhost:3000`.
4. In PowerPoint, select **Insert > My Add-ins > Upload My Add-in** and choose `manifest.xml`.
5. Open LasecSlideFlow Desktop in presentation mode to start its local service at `http://localhost:8080`.
6. Open the **Quiz** tab in the PowerPoint ribbon and choose the LasecSlideFlow button.

To remove the sideloaded add-in, use **Insert > My Add-ins** in PowerPoint. Validate the manifest with Office Add-in Validator before distribution.

`manifest.xml` is the development manifest and points to `localhost`. Use `manifest.production.xml` for the hosted version above. A custom ribbon tab cannot replace or rename PowerPoint's built-in Developer tab; the Desktop editor uses the same Quiz label in that position.

## Local service API

The Desktop process hosts the local service; the add-in does not start a second application server. It reads `/api/health`, `/api/capabilities`, `/api/state`, `/api/students`, `/api/scores` and `/api/reset`. Desktop must be open and its presentation service running before the add-in can connect.
