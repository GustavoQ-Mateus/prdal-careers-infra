# Spec v2.3.0 | Repaginação do copiloto, primeira tela do front novo

**Status:** Aprovada em 01/12/2026
**Data:** 01/12/2026
**Depende de:** spec v2.0.0 para os estados de geração em andamento e serviço indisponível, e spec v2.2.0 para os dados das 3 etapas e o relatório de página
**Repositórios:** web e contracts

## Objetivo
O front do PRDAL foi feito antes do padrão de projeto e não tem marca própria. A primeira tela a ser refeita é o copiloto, porque é onde o usuário passa a maior parte do tempo: o chat, a forma como as perguntas e confirmações são apresentadas e os gráficos de score. Esta spec também cria a base visual que as próximas telas vão reaproveitar: marca, tokens de design e componentes.

## Fora do escopo
- As outras telas, como oportunidades, currículos, perfil e conta. Cada uma ganha spec própria e reaproveita a base criada aqui.
- O grafo da demonstração, que é a spec v2.1.0.
- Mudança de regra de negócio do copiloto.

## Itens

### 1. Direção visual antes do código
- Pesquisar referências reais de produtos do nicho, como assistentes de carreira, ferramentas de currículo e copilotos de produtividade, e apresentar **3 direções visuais** ao autor, cada uma com paleta, tipografia, densidade, tratamento do chat e um quadro da tela do copiloto.
- Usar a skill `taste-skill` para a direção e a `impeccable` em modo `shape` para o desenho. A spec registra qual direção foi escolhida e qual skill guiou cada decisão.
- **Nenhum código de tela antes de o autor escolher a direção.**

### 2. Marca e base visual
- Nome PRDAL Careers com logotipo, ícone e favicon próprios, coerentes com a direção escolhida.
- Tokens de design em variáveis CSS para cor, tipografia, espaçamento, raio, sombra e movimento, nos temas claro e escuro, com contraste WCAG 2.2 AA conferido.
- Componentes base reaproveitáveis: botão, campo, área de texto, seleção, cartão, selo, aviso, diálogo, tooltip, esqueleto de carregamento e estado vazio.
- Sem cara de gerado por IA: sem gradiente roxo, glassmorphism decorativo, grade de cards genérica, emoji como ícone ou texto de marketing vazio.

### 2.1 Nada técnico na interface
A interface fala a língua de quem procura emprego, nunca a do sistema. Isso vale para texto, ícone, selo, gráfico, cartão e mensagem de erro, em todas as telas que vierem depois desta.
- **Não aparece para o usuário:** nome de tool, como `gerar_curriculo`, ids de chamada, job, conversa ou correlação, status HTTP, nome de serviço, como ai-service ou worker, nome de fila, tipo de efeito, como leitura e escrita, mensagem crua do servidor, stack trace, JSON, campo com nome de código e ícone que só faz sentido para quem programou.
- **Erro** vira uma frase humana com o que aconteceu, do ponto de vista do usuário, e o que ele pode fazer, com uma ação clara, como tentar de novo. Nada de "clique para ver o erro" mostrando o problema técnico.
- **Andamento** é descrito pelo que importa ao usuário, como "analisando a vaga" ou "montando o seu currículo", e não pelo passo interno do sistema.
- O detalhe técnico continua existindo nos logs e na telemetria, ligado pela correlação, para quem desenvolve investigar.
- Um mapa no código traduz cada código de erro e cada passo interno para o texto do usuário, no arquivo de tradução. Código sem tradução cai numa mensagem genérica amigável e gera um aviso no log, nunca vaza o texto técnico.
- A revisão com a `impeccable` em modo `critique` procura explicitamente qualquer resto técnico na tela.

### 3. Estrutura do código
- Pasta por funcionalidade, `src/features/copiloto/`, com componentes pequenos, um por arquivo.
- O `useCopiloto.ts`, hoje com mais de 800 linhas, é dividido em hooks por responsabilidade: sessão e SSE, estado da conversa, confirmações e operação em andamento.
- Texto de interface em arquivo de tradução, em português do Brasil e inglês, nunca escrito no código.
- Tipos gerados a partir do contrato do `prdal-careers-contracts`.
- Funções puras de dados testadas com Vitest.

### 4. O chat
- Layout com a conversa no centro, contexto da vaga sempre visível e, em tela larga, um painel lateral com o andamento do método.
- Mensagens do usuário e do agente com hierarquia clara, resposta em streaming com cursor, indicador de que o agente está pensando e markdown bem tipografado.
- Histórico de conversas da vaga, com retomar e começar nova.
- **Compositor:** área de texto que cresce, atalhos de teclado, sugestões de próximo passo e envio bloqueado com explicação quando há geração em andamento. A mensagem digitada nunca se perde, nem com erro nem com serviço indisponível.
- Estados de carregando, vazio, erro e sucesso desenhados para cada parte.

### 5. Perguntas, confirmações e formulários
- As confirmações do agente, como "posso seguir para a reescrita?", viram cartões de decisão claros, com o que vai acontecer, o que o usuário pode ajustar e os botões de confirmar e recusar.
- Os argumentos editáveis viram um formulário de verdade, com rótulo, ajuda, validação e erro por campo, em vez de pares de chave e valor.
- As entregas, como mensagem ao recrutador e respostas de formulário de candidatura, aparecem prontas para copiar, com o destino e o aviso quando houver.
- Os cartões de erro explicam o que aconteceu e o que fazer, com ação de tentar de novo.

### 6. O método em 3 etapas e os gráficos
- O andamento mostra as 3 etapas com os nomes do método, **Análise ATS**, **Reescrita otimizada** e **Score pós-geração**, cada uma com o estado de pendente, em andamento, concluída ou com erro. Nenhum rótulo genérico inventado.
- **Análise ATS:** score inicial e a lista de keywords da vaga separadas em fortes, fracas e ausentes, legível de relance.
- **Score pós-geração:** score final, a diferença em relação ao inicial e a cobertura de keywords antes e depois.
- **Página:** número de páginas e preenchimento, vindos da v2.2.0.
- Os gráficos seguem a skill `dataviz`: forma certa para cada dado, paleta acessível nos dois temas, rótulos diretos e sem decoração. O radial e o gráfico de score atuais são substituídos.
- Prévia do currículo gerado dentro do chat, com abrir em tela cheia e baixar em DOCX e PDF.

### 7. Acabamento
- Microinterações e movimento com propósito, guiados pelas skills `emil-design-eng` e `animate`, respeitando `prefers-reduced-motion`.
- Teste com dados extremos pela skill `break-ui`: vaga com título enorme, conversa longa, lista de keywords vazia e enorme, texto em inglês e erro em cada etapa.
- Celular pela skill `mobile-native`: área segura, teclado sem cobrir o compositor e toque confortável.
- Revisão final com a `impeccable` em modo `critique` e `polish`.

## Critérios de aceite
- **CA1.** O autor escolheu uma das 3 direções, e a escolha está registrada nesta spec antes do primeiro commit de tela.
- **CA2.** Marca, tokens e componentes base existem e são usados pela tela do copiloto, sem cor ou espaçamento solto no código.
- **CA3.** Todos os textos da tela vêm do arquivo de tradução, e trocar para inglês traduz a tela inteira.
- **CA4.** O `useCopiloto.ts` deixou de existir como arquivo único, e nenhum componente da funcionalidade passa de cerca de 200 linhas.
- **CA5.** Uma conversa completa, do registro da vaga até o download do currículo, funciona na tela nova sem regressão em relação à atual.
- **CA6.** Confirmações e argumentos editáveis aparecem como cartões de decisão e formulários com validação.
- **CA7.** As 3 etapas aparecem com os nomes do método e os gráficos novos mostram score inicial, keywords por grupo, score final com a diferença e o preenchimento da página.
- **CA8.** Com geração em andamento ou serviço indisponível, o compositor explica o motivo e a mensagem digitada não se perde.
- **CA9.** Navegação por teclado completa, foco visível, contraste AA e leitor de tela anunciando as mensagens novas.
- **CA11.** Nenhum texto, ícone ou selo técnico aparece na tela, inclusive nos erros de cada etapa e com o serviço fora do ar. Um teste percorre os textos renderizados dos estados de erro e falha se encontrar nome de tool, id, status HTTP, nome de serviço ou mensagem sem tradução.
- **CA10.** A tela foi vista pelo autor nos temas claro e escuro, em tela larga e no celular, com os dados extremos da `break-ui`.

## Impacto em contrato e schema
- Nenhuma rota nova. A tela consome os eventos do copiloto, as respostas da v2.0.0 e os dados das 3 etapas da v2.2.0.

## Como verificar
Os implementadores não têm navegador, então a prova visual dos CAs 5 a 10 é do autor. A entrega termina com os serviços reiniciados, os dados de teste limpos, o cache do navegador e do service worker limpos e o passo a passo do que o autor deve conferir em cada tema e em cada tamanho de tela.
