# Auditoria do editor PPTX

Atualizado em 30 de novembro de 2026. Este documento registra a linha de base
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

Links externos em trechos de texto podem ser inspecionados, inseridos, alterados e
removidos pela interface e pelo comando `text.setHyperlink`. O destino é gravado
como relação externa do slide no PPTX. Links internos importados permanecem
enquanto o trecho não for alterado.

A seleção múltipla permite alinhar por borda ou centro e distribuir objetos nos
dois eixos. A interface e o agente usam os mesmos comandos, com uma única etapa
de undo. A exportação conserva os objetos nativos e altera apenas sua geometria.

O texto de trechos em células de tabelas importadas pode ser alterado sem
reconstruir a tabela. Células vazias podem receber texto. O round-trip de um
PPTX com dois tipos de célula confirma que estilos e preenchimento vizinhos
permanecem nativos.

O painel Inserir e o agente também criam tabelas novas com dimensões e número
de linhas/colunas definidos pelo usuário. Cada célula é um objeto editável da
estrutura `a:tbl`, com preenchimento e bordas nativas. Os testes cobrem criação,
edição de célula, redimensionamento, dois salvamentos e reabertura, além de
inserção em PPTX real sem remover os objetos existentes.
O painel de propriedades e o agente alteram a cor e a opacidade de cada célula.
Em tabelas importadas, o gravador modifica somente o preenchimento local de
`a:tcPr`, conservando texto, margens e XML das células vizinhas.
O painel e o agente também inserem e excluem linhas sem transformar a tabela em
imagem: o projeto registra as operações e o gravador as aplica aos nós `a:tr`
da tabela original. Células mescladas impedem a mudança estrutural até que o
editor implemente a atualização segura da mesclagem.
O mesmo fluxo insere e exclui colunas, atualizando `a:tblGrid` e as células de
cada linha. O projeto mantém a sequência de mudanças estruturais para que
uma tabela editada continue exportável após salvar e reabrir o projeto.
O painel e o agente mesclam uma área retangular de células e separam a célula
principal. O gravador usa `gridSpan`, `rowSpan`, `hMerge` e `vMerge` em cada
`a:tc`, preservando o texto das células cobertas para recuperá-lo ao separar.
O teste reabre a tabela após cada uma das três gravações e confere a grade e
o conteúdo de todas as células.
O painel e o agente formatam cada trecho de texto de uma célula com fonte,
tamanho, cor, negrito, itálico, sublinhado e tachado. O gravador altera o
`a:rPr` correspondente sem reconstruir a tabela nem os trechos vizinhos.

Grupos importados agora mantêm o ID nativo de cada filho e os IDs ancestrais
separados. Texto e geometria dos filhos podem ser gravados no `p:grpSp` sem
desagrupar o PPTX; o gravador converte a posição visual para as coordenadas
locais do grupo. Cópias e duplicações saem do grupo como objetos independentes.
Uma animação importada que aponta para o ID do grupo afeta todos os membros na
apresentação. A interface e o agente agora agrupam objetos ainda sem grupo em
um novo `p:grpSp` e desagrupam grupos simples importados, preservando a posição
após salvar e reabrir. Grupos aninhados, grupos com objetos não reconhecidos e
desagrupamento de grupos com animação nativa ainda exigem tratamento específico.
Um clique e arraste seleciona e move o grupo inteiro; Alt+clique ou o painel
permitem editar um filho. O painel Formatar e `element.setGroupFrame` ajustam
posição e tamanho do grupo como unidade. Para transformações uniformes de
grupos simples importados, o gravador atualiza o `a:xfrm` do `p:grpSp` e
preserva os filhos nativos. Grupos simples importados sem alterações individuais
de geometria também podem ser girados como unidade; o gravador atualiza
`a:xfrm/@rot` no `p:grpSp` nativo. O ciclo foi verificado em PPTX sintético e
real. Rotação de grupos aninhados ou importados com geometria individual já
alterada ainda exige extensão do modelo de transformações de grupo. Grupos
criados no editor agora guardam a rotação
pendente no projeto `.presentation`; ao salvar PPTX, o novo `p:grpSp` recebe
essa rotação e seus filhos têm a geometria local recalculada, preservando a
prévia após reabertura. Excluir um membro que deixa o grupo com apenas um objeto
remove o agrupamento pendente.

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

Esta lista registra o estado da auditoria inicial. Avanços posteriores estão
descritos logo abaixo; os itens não corrigidos continuam como requisitos.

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

## Avanços desde a auditoria

- O escritor agora cria slides nativos, duplica slides importados com relações
  e notas próprias, reordena e exclui slides pelo manifesto, insere formas e
  imagens, e remove formas excluídas. Um PPTX real foi salvo e reaberto pelo
  parser após criar um slide e duplicar outro. A compatibilidade visual com
  PowerPoint ainda precisa de validação específica.
- Trechos de texto DrawingML não alterados preservam seus nós e estilos
  originais. Agora alterações de tamanho, cor, negrito, itálico, sublinhado,
  tachado e família da fonte, e a edição individual
  de um trecho, atualizam os nós `a:r` existentes sem remover links nem
  propriedades do parágrafo. Esses caminhos passaram por teste sintético com
  hiperlink e por reabertura de PPTX real. A substituição do texto completo
  ainda usa o estilo do primeiro trecho; outras propriedades tipográficas
  avançadas ainda requerem cobertura adicional. O painel e a ferramenta do
  agente aceitam alterações independentes dessas propriedades sem normalizar
  estilos mistos que não foram alterados. A inspeção do agente retorna os índices
  de parágrafos e trechos para permitir edição individual sem adivinhação.
- O runtime passou a ter uma sessão sincronizada e janelas separadas no
  Windows, com seleção automática de monitor secundário. O comportamento em
  dois monitores físicos e durante hotplug ainda não foi validado.
- A janela pública acompanha alterações na topologia das telas: ao perder o
  projetor, retorna para uma área visível do monitor principal; ao reconectar
  um secundário, volta a ele em tela cheia. A decisão de posicionamento tem
  teste com coordenadas negativas, remoção e nova identificação de projetor.
- A troca entre Presenter View e plateia agora é um estado da sessão replicado
  entre janelas. O botão de troca inverte os papéis das duas janelas, e um
  teste de widgets verifica as duas interfaces após a inversão. Encerrar
  pela janela secundária também solicita o fechamento da apresentação na
  janela principal. A janela principal entra em tela cheia quando assume a
  plateia e restaura seu estado anterior ao encerrar.
- O editor permite escolher qual monitor secundário receberá a janela pública;
  a seleção automática continua disponível. A escolha e a recuperação de
  projetor têm testes de posicionamento, mas a operação com telas físicas
  ainda precisa de validação no hardware.
- O tempo de início do slide e os instantes de cada clique agora pertencem à
  sessão sincronizada e atravessam o canal entre janelas. As animações
  progridem a partir do clique real; o teste de sessão verifica o mesmo
  progresso na janela do apresentador e na réplica da plateia.
- O agente interno carrega skills empacotadas e compartilha comandos do editor.
  A skill de imagem em camadas define o contrato, mas geração/segmentação e
  inpainting ainda não são ferramentas executáveis do aplicativo.
- A exportação PPTX pelo editor e pelo agente agora valida o ZIP, a sintaxe XML,
  o manifesto e os relacionamentos dos slides antes de entregar o arquivo.
  Testes cobrem pacote sintético inválido e PPTX real com mídia substituída e
  slides adicionados. Isso detecta erros estruturais comuns; a fidelidade visual
  no PowerPoint ainda exige validação separada.
- No desktop, o autosave do editor grava pacotes em arquivos no diretório de
  suporte do aplicativo, com versão anterior `.bak` e arquivo temporário `.tmp`.
  Na recuperação, cada candidato é decodificado antes de ser escolhido; a
  leitura de rascunhos antigos em `SharedPreferences` continua disponível.
  A sincronização temporária da janela pública ainda usa `SharedPreferences`.
- O editor e o agente agora inserem linhas, setas simples/duplas e conectores
  retos, angulares ou curvos como `p:cxnSp` nativos, com cor, espessura,
  tracejado e pontas editáveis. Um PPTX real foi salvo, reaberto, teve o
  conector editado e foi salvo novamente. As relações de origem/destino
  `a:stCxn` e `a:endCxn` agora entram no modelo, rascunho e PPTX. O painel e
  `connector.attach` permitem ligar/desligar formas. Para retângulos, formas
  arredondadas e elipses sem rotação, a prévia acompanha movimento e mudança
  de tamanho dos alvos. Geometrias especiais e rotação ainda precisam de
  cálculo completo dos pontos de conexão na prévia.
- Transições simples (`fade`, `wipe`, `push`) e temporização de avanço agora
  atravessam comando, editor, player e OOXML nativo. Um PPTX real passou pelo
  ciclo de gravação e reabertura. Transições desconhecidas continuam intactas
  quando o usuário não as altera; efeitos avançados ainda não são editáveis.
- Alterações de fundo sólido e ocultação de slides também são gravadas como
  propriedades nativas e reabertas pelo parser. Ambas estão no barramento
  compartilhado com o agente e têm controle visual no editor.
- O preenchimento sólido de formas pode ser alterado no painel de propriedades
  ou pelo agente. A mudança atualiza o `spPr` da forma nativa e preserva o texto;
  a reabertura de um PPTX real confirmou a cor. A opacidade do preenchimento
  sólido também pode ser alterada separadamente e é gravada em `a:alpha`;
  trocar a cor depois preserva essa opacidade.
- Gradientes lineares de formas agora podem ser criados e ter ângulo e paradas
  editados pelo painel ou pelo agente. O gravador cria `a:gradFill` nativo e,
  ao editar gradientes importados com a mesma quantidade de paradas, altera os
  nós existentes sem perder atributos adicionais como `a:tileRect`. Um PPTX
  salvo foi reaberto, editado, salvo novamente e reaberto pelo parser; a
  alteração também passou por teste de exportação e reabertura em um PPTX real.
- Sombras externas de formas e imagens agora podem ser adicionadas, alteradas
  e removidas no painel ou pelo agente. O gravador atualiza `a:outerShdw`
  nativo sem remover brilho, bordas suaves e outros efeitos do mesmo objeto;
  atributos desconhecidos do nó de sombra existente são mantidos. A edição
  de imagem passou por exportação e reabertura de um PPTX real, preservando
  os bytes de mídia.
- A opacidade geral de camada ainda não tem representação PPTX verificada. O
  gravador agora rejeita sua exportação quando difere de 1, evitando perda
  silenciosa. O painel oferece apenas os controles persistíveis de opacidade
  da imagem e do preenchimento sólido da forma.
- A área de transferência interna agora oferece copiar, recortar e colar no mesmo slide ou entre slides da apresentação por botões, Ctrl+C/X/V ou agente. Recorte e colagem entram no histórico como operações atômicas; imagens importadas copiadas foram exportadas e reabertas como `p:pic` com a mídia original. A colagem entre slides copia o nó OOXML nativo e remapeia as relações de mídia e outros recursos; imagem e texto formatado foram exportados e reabertos em PPTX real.
- Cada parágrafo agora permite editar espaçamentos, recuos, nível de lista, marcador de caractere e numeração pelo painel ou pelo agente. O escritor atualiza `a:pPr` sem reconstruir runs, hyperlinks ou campos; um PPTX real foi reaberto com essas propriedades. Marcadores de imagem importados são preservados enquanto sua formatação não for substituída; a criação de novos marcadores de imagem ainda não está implementada.
- O painel de texto e o agente agora ajustam alinhamento horizontal e vertical, quebra de linha e margens internas. O escritor altera `a:pPr/@algn` e `a:bodyPr` diretamente, preservando hyperlinks e campos nativos. Um PPTX real foi salvo e reaberto com essas propriedades.
- A orientação do texto dentro da forma também pode ser alterada entre
  horizontal, vertical 90° e vertical 270° pelo painel e por `text.setLayout`.
  A alteração grava `a:bodyPr/@vert` sem girar a forma; a exportação e a
  reabertura foram verificadas em PPTX real.
- A seleção múltipla pode ser feita com Shift/Ctrl+clique ou por área de arraste no canvas. O movimento dos objetos desbloqueados preserva as distâncias entre eles, mantém os bloqueados no lugar e entra no histórico como uma única operação. O agente usa `element.selectMany` e `element.moveSelection` sobre o mesmo barramento.
- O recorte de imagens agora pode ser ajustado por quatro porcentagens no
  painel ou por `image.setCrop` ao agente. O gravador atualiza `a:srcRect`
  sem mudar os bytes da mídia; a reabertura de um PPTX real confirmou os
  quatro lados do recorte.
- Transparência e contorno de imagens agora podem ser alterados no painel ou por `image.setAlpha` e `image.setBorder` pelo agente. A exportação grava `a:alphaModFix` e `a:ln` no objeto de imagem; a reabertura de um PPTX real confirmou os valores sem alterar os bytes da mídia.
- A substituição de imagem pelo painel ou por `image.replace` cria uma nova
  parte de mídia e relação para a forma escolhida. Um PPTX real foi reaberto
  com os novos bytes, preservando o ID da forma e seu recorte.
- Cor e espessura do contorno também podem ser alteradas no painel ou pelo
  agente. A mutação preserva traço e pontas de seta existentes no OOXML; um
  PPTX real foi reaberto com os valores editados.
- A inserção de formas aceita o catálogo DrawingML já disponível no motor,
  exposto por busca na interface e por `shape.listPresets` ao agente. O escritor
  conserva o nome da geometria predefinida ao criar a forma nativa.
- Camadas ocultas agora são mantidas no modelo após importar o PPTX e gravadas
  por `cNvPr/@hidden`, permitindo ocultar, reabrir, mostrar e salvar de novo.
- O agente pode obter os bytes do PPTX editado por `export.pptx` quando existe
  um PPTX de origem; para apresentações sem origem PPTX, a exportação nativa
  continua em `.presentation`.
- O parser preserva no modelo efeito, alvo, duração e atraso de animações
  simples reconhecidas em `p:timing`. O escritor acrescenta nós nativos para
  `appear`, `disappear`, `fadeIn` e `fadeOut` acionados por clique, sem
  reconstruir a árvore importada. Um PPTX real com animações passou pelos
  testes de acréscimo, edição de atraso e remoção. Efeitos importados com
  `animEffect` também permitem alterar duração e alvo. Grupos simples de
  clique agora podem ser reordenados no PPTX sem reconstruir seus efeitos.
  A remoção do último efeito de um grupo composto também preserva os efeitos
  anteriores. A remoção de outros efeitos do grupo, a reordenação de grupos
  compostos e a mudança de efeito/gatilho ainda não têm serialização PPTX
  completa.
- O painel de animações permite arrastar a alça de cada efeito para alterar
  sua ordem; a mesma operação passa por `animation.reorder`, disponível ao
  agente, e pelo histórico de undo/redo.
- As ferramentas de inspeção do agente agora retornam fundo, ocultação,
  transição, preenchimento e texto alternativo, permitindo verificar as
  propriedades que os novos comandos editam.
- Permanecem em aberto a serialização nativa completa de animações, propriedades
  avançadas de objetos e a cobertura completa das ações da UI pelo agente.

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
