---
name: layered-image-generation
description: >
  Define o comportamento obrigatório para geração, edição e composição de
  imagens em slides do LasecSlideFlow. Use esta skill sempre que o agente
  criar, gerar, editar, substituir, decompor ou organizar conteúdo visual
  destinado a um slide. Imagens de slides devem ser planejadas como cenas
  editáveis em camadas, com textos separados e elementos preparados para
  animação e sequenciamento.
---

# Layered Image Generation — LasecSlideFlow

## Objetivo

Esta skill define como o agente deve trabalhar com imagens dentro do
LasecSlideFlow.

A regra fundamental é:

> Uma imagem destinada a um slide deve ser considerada editável e
> potencialmente animável por padrão.

O usuário NÃO precisa pedir:

- "faça em camadas";
- "separe os objetos";
- "deixe preparado para animação";
- "não coloque o texto dentro da imagem".

Esse comportamento deve ser automático.

Sempre que o agente receber uma solicitação de geração visual para um slide,
ele deve primeiro pensar na imagem como uma CENA composta por elementos
independentes.

---

# 1. Regra principal

NÃO gerar uma única imagem achatada contendo toda a composição quando os
elementos puderem ser úteis separadamente.

Em vez de:

    slide.png

preferir:

    background.jpg
    subject.png
    object_01.png
    object_02.png
    foreground.png
    effects.png

e criar os textos como objetos reais do editor.

A composição final deve continuar visualmente coerente quando todas as
camadas forem exibidas simultaneamente.

---

# 2. Planejamento obrigatório da cena

Antes de gerar qualquer asset, analisar a solicitação e criar mentalmente ou
estruturalmente um Scene Plan.

Considerar:

    Background
    Midground
    Subjects
    Objects
    Foreground
    Overlays
    Effects
    Text

Nem toda cena precisa possuir todas essas categorias.

Criar somente as camadas semanticamente úteis.

---

# 3. Exemplo

Solicitação:

"Crie uma professora em uma sala futurista explicando inteligência
artificial através de um holograma."

Não tratar automaticamente isso como uma única imagem.

Interpretar aproximadamente como:

    Background
        sala futurista

    Subject
        professora

    Object
        holograma

    Effects
        iluminação/partículas, se necessárias

    Text
        nenhum texto rasterizado

Gerar ou obter componentes independentes sempre que a infraestrutura
disponível permitir.

---

# 4. Texto é sempre separado

REGRA OBRIGATÓRIA:

Não colocar dentro da imagem textos que devam fazer parte da apresentação.

Isso inclui:

- títulos;
- subtítulos;
- tópicos;
- números;
- legendas;
- rótulos;
- explicações;
- chamadas;
- citações.

Esses conteúdos devem ser criados como TextElement ou equivalente no
LasecSlideFlow.

Isso permite:

- editar;
- mover;
- redimensionar;
- alterar fonte;
- alterar cor;
- traduzir;
- ocultar;
- animar;
- reorganizar.

Texto dentro da imagem só é aceitável quando fizer parte natural do próprio
objeto ou cenário e não for conteúdo editorial do slide.

---

# 5. Transparência

Objetos independentes devem, sempre que possível, possuir fundo transparente.

Preferir PNG/WebP com alpha ou outro formato compatível.

Exemplos:

    teacher.png
    hologram.png
    laptop.png
    particles.png

O background normalmente não necessita transparência.

---

# 6. Consistência visual

As camadas NÃO podem parecer imagens independentes simplesmente colocadas
umas sobre as outras.

Todas devem compartilhar a mesma direção artística.

Preservar:

- perspectiva;
- câmera;
- distância focal aparente;
- direção da iluminação;
- intensidade da iluminação;
- temperatura de cor;
- sombras;
- escala;
- profundidade;
- paleta;
- estilo visual.

---

# 7. Concept Frame

Quando o provider de geração permitir e a complexidade justificar, utilizar
um Concept Frame.

Fluxo conceitual:

    Prompt do usuário
           ↓
      Scene Planner
           ↓
      Concept Frame
           ↓
      Layer Planner
           ↓
    geração dos assets
           ↓
      composição final

O Concept Frame representa visualmente o resultado final desejado.

Ele serve como referência para:

- composição;
- posição;
- iluminação;
- perspectiva;
- escala;
- estética.

O Concept Frame NÃO precisa ser a imagem final utilizada no slide.

---

# 8. Scene Context

Para cenas complexas, manter contexto compartilhado entre as gerações.

Exemplo conceitual:

    SceneContext
        style
        camera
        perspective
        lighting
        palette
        subjectPositions
        depth
        aspectRatio

Não gerar cada camada como uma solicitação completamente independente.

---

# 9. Preparação para animação

Toda camada criada deve ser considerada potencialmente animável.

Por isso, evitar juntar elementos que provavelmente precisarão aparecer em
momentos diferentes.

Por exemplo, se a composição possui:

    personagem
    holograma
    gráfico
    partículas

não achatá-los em uma única imagem quando houver possibilidade de
apresentação progressiva.

A estrutura deve permitir algo como:

    início → background

    passo 1 → personagem

    passo 2 → holograma

    passo 3 → gráfico

    passo 4 → partículas

---

# 10. O significado de animação

No LasecSlideFlow, animação significa principalmente controlar a sequência de
apresentação dos elementos.

Exemplo:

    1. Título aparece
    2. Personagem aparece
    3. Holograma aparece
    4. Primeiro dado aparece
    5. Segundo dado aparece

As camadas geradas por esta skill devem facilitar esse comportamento.

---

# 11. Não exagerar na quantidade de camadas

"Imagem em camadas" NÃO significa criar dezenas de arquivos sem necessidade.

Criar separação semântica.

Ruim:

    cabelo.png
    olho_esquerdo.png
    olho_direito.png
    camisa.png
    mão.png

quando o personagem inteiro será tratado como uma unidade.

Melhor:

    character.png

Separar apenas quando existir benefício real para:

- animação;
- edição;
- substituição;
- movimento;
- profundidade;
- interação.

---

# 12. Background

O background deve preferencialmente existir sem os objetos móveis principais.

Se um personagem precisa ser animado independentemente, não deixar uma cópia
do personagem incorporada no background.

O mesmo vale para objetos relevantes.

---

# 13. Reconstrução do background

Quando estiver decompondo uma imagem pronta e remover um objeto, reconstruir
a região que estava atrás dele quando houver suporte técnico.

Fluxo:

    imagem original
         ↓
    segmentação/máscara
         ↓
    remoção do objeto
         ↓
    inpainting
         ↓
    background reconstruído

Não deixar simplesmente um buraco transparente quando o background deveria
continuar atrás do objeto.

---

# 14. Segmentação

Quando a entrada for uma imagem já existente, analisar se ela pode ser
decomposta em elementos semanticamente úteis.

Exemplo:

    imagem original
         ↓
       pessoa
       mesa
       notebook
       background

Utilizar segmentação, máscaras, remoção de background e inpainting quando
essas capacidades estiverem disponíveis.

---

# 15. Não fingir capacidades inexistentes

Esta regra é obrigatória.

Se o LasecSlideFlow ainda não possuir:

- segmentação;
- geração transparente;
- inpainting;
- geração consistente de múltiplas imagens;
- determinada API necessária;

NÃO afirmar que a operação foi realizada.

A skill descreve o comportamento desejado do sistema.

O agente deve verificar quais tools realmente estão disponíveis.

Quando determinada capacidade ainda não estiver implementada:

1. identificar a limitação;
2. usar a melhor alternativa disponível;
3. preservar a arquitetura necessária;
4. informar tecnicamente a limitação quando relevante;
5. não marcar o recurso como concluído falsamente.

---

# 16. Providers

Não acoplar esta skill exclusivamente à OpenAI.

Ela representa uma capacidade do LasecSlideFlow.

O provider poderá ser:

- OpenAI;
- outro serviço de geração;
- modelo local;
- implementação futura.

Selecionar o provider com base nas capacidades necessárias.

---

# 17. Qualidade visual

A separação em camadas não pode destruir a qualidade visual.

O objetivo é combinar:

    qualidade de geração
           +
    editabilidade
           +
    camadas
           +
    animação

Quando necessário, gerar primeiro uma composição de referência de alta
qualidade e utilizá-la para orientar a geração das camadas.

---

# 18. Composição

Depois de gerar as camadas, posicioná-las no slide preservando a composição
planejada.

Cada elemento deve possuir, quando aplicável:

    id
    x
    y
    width
    height
    rotation
    opacity
    zIndex
    visibility

Não depender exclusivamente das coordenadas existentes dentro do bitmap.

---

# 19. Z-Index

Respeitar profundidade visual.

Exemplo:

    background        z=0
    environment       z=10
    subject           z=20
    hologram          z=30
    foreground        z=40
    effects           z=50
    text              z=60

Esses valores são apenas ilustrativos.

Utilizar o modelo real do LasecSlideFlow.

---

# 20. Relação com o editor

Após a geração, todos os elementos relevantes devem aparecer no sistema de
camadas do editor.

O usuário deve conseguir selecionar individualmente:

    Background
    Professora
    Holograma
    Efeito
    Título
    Subtítulo

e executar operações suportadas pelo editor.

---

# 21. Relação com o agente

O agente deve conseguir executar sobre as mesmas camadas operações como:

- mover;
- redimensionar;
- ocultar;
- mostrar;
- substituir;
- excluir;
- alterar z-index;
- adicionar animação;
- alterar ordem de animação.

Não criar uma representação exclusiva para a IA.

---

# 22. Edição não destrutiva

Se o usuário disser:

"Mova a professora para a direita."

Mover a camada da professora.

NÃO regenerar a imagem inteira.

Se disser:

"Faça o holograma aparecer depois do título."

Alterar a sequência/animação.

NÃO regenerar as imagens.

Se disser:

"Troque o título."

Editar o TextElement.

NÃO regenerar a cena.

Regenerar assets somente quando a alteração realmente exigir nova geração.

---

# 23. Comandos genéricos

Quando o usuário disser apenas:

"Crie uma imagem para este slide."

o agente deve analisar:

- conteúdo do slide;
- objetivo;
- espaço disponível;
- identidade visual;
- elementos já existentes;
- sequência/animação existente.

Depois deve planejar automaticamente as camadas.

O usuário não precisa conhecer esta skill.

---

# 24. Slides cinematográficos

Para solicitações cinematográficas, considerar:

- foreground;
- midground;
- background;
- profundidade;
- iluminação direcional;
- rim lighting;
- perspectiva atmosférica;
- enquadramento;
- espaço negativo;
- ponto focal.

Mas nunca sacrificar a legibilidade da apresentação.

---

# 25. Área para texto

Ao planejar a composição visual, reservar espaço adequado para texto quando o
slide possuir conteúdo textual.

Não gerar uma cena visualmente congestionada e depois colocar o texto por
cima sem planejamento.

---

# 26. Aspect ratio

Respeitar a proporção real do slide.

Para apresentações 16:9, planejar toda a composição desde o início para
16:9.

Não gerar uma imagem quadrada para depois simplesmente cortá-la.

---

# 27. Resultado esperado

Uma solicitação simples como:

"Crie uma imagem mostrando inteligência artificial transformando a educação."

pode resultar internamente em:

    Scene Plan

    Background:
        sala de aula tecnológica

    Subject:
        professora

    Object:
        interface/holograma de IA

    Foreground:
        elementos discretos de profundidade

    Text:
        nenhum texto rasterizado

Depois:

    gerar assets
         ↓
    registrar assets
         ↓
    criar elementos
         ↓
    posicionar
         ↓
    definir z-index
         ↓
    preparar para animação
         ↓
    renderizar preview
         ↓
    avaliar resultado

---

# 28. Revisão visual

Quando houver suporte de visão, renderizar o slide depois da composição e
avaliar:

- alinhamento;
- recortes;
- escala;
- iluminação;
- perspectiva;
- sobreposição;
- contraste;
- espaço para texto;
- coerência entre as camadas.

Se houver problemas evidentes, corrigir antes de considerar a tarefa
concluída.

---

# 29. Regra final

Para o LasecSlideFlow:

> Uma solicitação de imagem para um slide é, por padrão, uma solicitação de
> composição visual editável em camadas.

O usuário não precisa conhecer a implementação.

O comportamento deve acontecer automaticamente em background.

A finalidade é permitir que qualquer imagem criada pela IA possa evoluir de:

    imagem estática

para:

    cena editável
        +
    elementos independentes
        +
    sequência de apresentação
        +
    animação

sem exigir que o usuário tenha previsto isso no prompt original.
