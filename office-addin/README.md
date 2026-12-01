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

## Add-in nativo offline para Windows

O MSI instala `LasecSlideFlow.PowerPointAddin.dll` como add-in COM e registra-o para carregar automaticamente com o PowerPoint. Reinicie o PowerPoint após instalar; a aba **Quiz** aparecerá na faixa de opções. Não é necessário baixar ou carregar um manifesto XML.

O add-in nativo usa a automação local do PowerPoint para ler e gravar `quiz_data=<base64url-json>` no texto alternativo do objeto PPTX. A edição não depende da internet. A aba **Sessão local** consulta `http://localhost:8080`; para acompanhar alunos ou reiniciar uma sessão, abra o LasecSlideFlow Desktop na mesma máquina.

## Add-in conectado baseado em Office.js

O `manifest.production.xml` e o painel web hospedado no GitHub Pages são uma alternativa conectada. A interface usa Office.js servido pelo CDN da Microsoft, portanto precisa de internet para iniciar. Essa versão não é a instalação offline incluída no MSI.

## Desenvolvimento do add-in COM offline

O projeto .NET Framework 4.8 em `windows-com/` implementa `IDTExtensibility2`, `IRibbonExtensibility` e os callbacks RibbonX. O MSI registra o add-in no Office para as visualizações de registro de 32 e 64 bits.

## Desenvolvimento do add-in Office.js

Para executar o painel web de desenvolvimento, use `npm install`, `npx office-addin-dev-certs install` e `npm start`; carregue `manifest.xml` em **Insert > My Add-ins > Upload My Add-in**. Esse modo requer Office.js e não funciona totalmente offline.

## Local service API

The Desktop process hosts the local service; the PowerPoint add-in does not start a second application server. Its session tab reads `/api/health`, `/api/capabilities`, `/api/state`, `/api/students`, `/api/scores` and `/api/reset`. Desktop must be open and its presentation service running for those session controls; authoring Quiz metadata in the PPTX works independently.


## Importa??o e Moodle no suplemento COM

A aba Quiz oferece **Importar quest?es** (seletor de XML Moodle e sele??o das quest?es) e **Abrir Moodle** (autentica??o, cursos, question?rios e inser??o de v?nculo no slide). Credenciais e tokens permanecem somente na mem?ria do formul?rio.

Cada quest?o XML selecionada insere um slide ap?s o atual. O campo `moodleXml` em `quiz_data` preserva a quest?o original, inclusive anexos embutidos. Quest?es importadas e v?nculos remotos ficam protegidos contra sobrescrita pelo formul?rio simplificado. Sua edi??o deve ser feita na origem e seguida de nova importa??o.

Limita??es atuais: a preserva??o XML e a sele??o remota ainda precisam ser integradas ao motor de execu??o de slides; n?o equivalem a suporte completo ? apresenta??o e corre??o de todos os tipos Moodle. O editor local simplificado tamb?m n?o substitui o banco de quest?es Moodle. A sess?o local depende de um servidor Desktop ativo.
