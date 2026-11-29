# Auditoria do editor PPTX

Atualizado em 29 de novembro de 2026. Este documento registra a linha de base
antes da evolução do editor; não descreve recursos como concluídos se eles não
fazem round-trip para um arquivo PowerPoint.

## Estrutura existente

O editor está separado em camadas úteis e deve ser evoluído a partir delas:

- `parsers/pptx_parser.dart`: abre o ZIP/OOXML, resolve relações, tema,
  layouts/masters, elementos, mídia, notas, transições básicas e passos de
  animação importados;
- `models/pptx_models.dart`: modelo rico de formas, texto, imagens, tabelas,
  gráficos, linhas, efeitos, tema e geometria;
- `render/` e `widgets/slide_renderer.dart`: renderização Flutter dos objetos
  individuais; o slide não é achatado em imagem;
- `presentation/domain/`: documento editável, camadas e cronograma de
  animações;
- `presentation/application/presentation_command_bus.dart`: comandos com
  histórico de undo/redo, seleção e operações atômicas;
- `presentation/ui/`: área de edição, miniaturas, painel de propriedades,
  player e Presenter View;
- `presentation/infrastructure/pptx_document_writer.dart`: atualiza um
  pacote PPTX original, preservando os arquivos que não foram tocados.

## O que está sólido

- Importação/renderização de objetos individuais, incluindo uma parcela ampla
  de DrawingML, tabelas, gráficos, imagens, temas, layouts e masters.
- Seleção, arraste, redimensionamento, rotação, camadas, bloqueio,
  duplicação, exclusão e histórico no modelo interno.
- Inserção interna de texto, retângulo, retângulo arredondado, elipse e
  imagem; edição de texto e propriedades básicas.
- Notas extraídas, painel de apresentação, cronômetro, tela preta, atalhos de
  navegação e animações internas de reprodução.
- O escritor preserva byte a byte as partes OOXML não alteradas e atualiza
  posição, dimensão, rotação, texto e texto alternativo de formas/imagens já
  existentes. O metadado `{QUIZ}` está corretamente no texto alternativo,
  sem aparecer no slide.

## Lacunas críticas verificadas

1. O escritor não cria nem remove partes/relacionamentos OOXML. Assim, novos
   textos, formas, imagens, slides e duplicações não chegam ao PPTX salvo.
2. Formatação detalhada de texto, preenchimento, contorno, recorte de imagem,
   ordem Z e conectores ainda não são gravados de volta em OOXML.
3. Notas, ocultação/reordenação de slides, transições e animações são lidos ou
   usados internamente, mas não têm serialização PPTX ponta a ponta.
4. A importação de animações reduz efeitos do PowerPoint a passos de
   aparecimento; o formato de animação original é preservado somente se o
   slide não for reescrito.
5. `DocumentPlayer` alterna entre plateia e Presenter View na mesma janela.
   Não há controlador de sessão compartilhada, enumeração de monitores nem
   segunda janela nativa do Windows.
6. A edição múltipla, seleção por área, agrupamento, guias, régua, conectores
   ligados e biblioteca completa de formas ainda não estão fechados.

## Arquitetura alvo e ordem segura

1. Criar uma camada OOXML de mutação transacional que mantenha todas as partes
   desconhecidas intactas e gere relações/content-types ao criar recursos.
2. Fazer cada comando persistível atravessar modelo, renderizador e escritor;
   recursos não suportados devem ficar intactos, nunca ser achatados.
3. Ampliar o modelo para IDs OOXML estáveis, relação de mídia, notas,
   transições e propriedades de slide; cobrir com testes de round-trip.
4. Criar `PresentationSession` como estado único para player e presenter,
   depois implementar adaptador Windows de monitores/janelas.
5. Sobre esse núcleo, fechar edição avançada, animações/transições e UX.

## Critério de validação por recurso

Nenhum controle é considerado pronto até passar por: comando → documento →
renderização → gravação PPTX → reabertura pelo parser, preservando as partes
OOXML não relacionadas. Testes devem incluir pelo menos um PPTX real para cada
classe de objeto afetada.
