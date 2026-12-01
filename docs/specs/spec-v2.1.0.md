# Spec v2.1.0 | Grafo vivo das integrações, para a demonstração

**Status:** Aprovada em 01/12/2026
**Data:** 01/12/2026
**Prazo:** demonstração em 01/12/2026 às 22h30
**Depende de:** spec v2.0.0, porque usa o RabbitMQ, a correlação e os clientes HTTP padronizados dela
**Repositórios:** web, api, worker, ai-service, doc-service, batches e lambda
**Natureza:** recurso só de demonstração, atrás de flag desligada por padrão, removível depois sem afetar o sistema

## Objetivo
Uma tela separada que mostra o PRDAL inteiro como um grafo vivo, com o mesmo controle do grafo do Obsidian. Cada ação do autor no sistema, como logar, mandar uma mensagem no copiloto ou gerar um currículo, acende todos os pontos por onde ela passou: as rotas da API, a LLM, as filas, o worker, os batches, o doc-service e o banco. É o apoio visual da apresentação sobre integração de APIs e mensageria.

## Fora do escopo
- Qualquer uso fora da demonstração. Nada aparece no menu do produto.
- Persistência dos sinais. O que passou some quando a tela fecha.
- Rodar na nuvem.
- **Reaproveitar o `OportunidadesGrafo.tsx`.** Ele tem bugs e não serve de base. A tela é um componente novo e independente.

## Biblioteca
`react-force-graph`, nas variantes 2D e 3D, com versão fixada. Ela já traz o que a demonstração precisa: física de força ao vivo, arrastar nó, zoom, pan, rotação no 3D, desenho customizado do nó e partículas percorrendo as arestas com `emitParticle`. A troca da biblioteca é decisão do implementador só se ele provar que esta não atende, e precisa ser registrada no relatório.

## O que o grafo mostra
Cada serviço é um aglomerado com um nó central maior, um ícone próprio e os sub-nós em volta, ligados ao central.

| Aglomerado | Nó central | Sub-nós |
|---|---|---|
| Navegador | web | login, perfil, oportunidades, copiloto, currículos e download |
| API, NestJS | api | `/auth`, `/perfil`, `/oportunidades`, `/copiloto`, `/curriculos`, `/pipeline-ats`, `/arquivos`, `/jobs` e `/demo` |
| Copiloto | copiloto | turno, cada tool chamada pela LLM, como `registrar_oportunidade`, `analisar_vaga`, `gerar_curriculo` e `status_geracao`, e confirmação |
| ai-service, FastAPI | ai-service | copiloto, classificação, keywords, análise ATS, geração, score, verificação, juiz, RAG e renderização |
| Provedor de LLM | llm | um nó externo, aceso a cada chamada real ou falsa ao modelo |
| doc-service, .NET | doc-service | DOCX e PDF |
| Mensageria, RabbitMQ | rabbitmq | as exchanges `prdal.jobs`, `prdal.eventos`, `prdal.jobs.dlx` e `prdal.demo.sinais`, e as filas `prdal.jobs`, `prdal.jobs.dlq`, `prdal.eventos.conversa` e `prdal.eventos.webhook` |
| Worker | worker | um executor por tipo de job, o publicador da outbox e os consumidores de eventos |
| Batches | batch | `reprocessar-keywords` e `migrar-arquivos-s3` |
| Lambda | lembrete | envio de lembrete |
| Dados | postgres e armazenamento | o banco, aceso nas transações e na outbox, e o armazenamento de arquivos, aceso no upload e no download |

As arestas fixas mostram quem pode falar com quem, em tom apagado. A topologia fica num arquivo estático no web, com os ids de nó usados pelos sinais.

## Como o grafo acende
- **Sinal.** Cada serviço emite um sinal curto a cada passo relevante: `{ id, ocorridoEm, correlacaoId, origem, destino, tipo, rota, status, duracaoMs }`. O `tipo` é `http`, `mensagem`, `llm` ou `interno`, e `origem` e `destino` são ids de nó da topologia.
- **Quem emite:**
  - api: cada requisição recebida, cada chamada ao ai-service e ao doc-service, cada publicação em exchange e cada tool do copiloto.
  - worker: cada mensagem consumida, cada chamada aos serviços e cada evento publicado pela outbox.
  - ai-service: cada rota recebida, cada etapa interna da tabela e cada chamada ao provedor de LLM.
  - doc-service: cada rota recebida.
  - batches e lambda: início, cada chamada externa e fim.
- **Transporte, que também é mensageria.** Os sinais vão para a exchange `prdal.demo.sinais`, do tipo `fanout`, não durável, com mensagens não persistentes e TTL curto. A api consome por uma fila exclusiva e temporária e repassa ao navegador por SSE em `GET /demo/sinais`.
- **Profundidade das filas.** A api consulta a API de gestão do RabbitMQ a cada 2 segundos e manda o tamanho de cada fila junto do SSE.
- **Flag.** Tudo só existe com `DEMO_GRAFO=1`. Desligado, nenhum serviço emite, `/demo/sinais` responde 404 e a tela não é registrada no web. A emissão nunca bloqueia nem derruba a requisição real. Se o RabbitMQ falhar, o sinal é descartado.

## A tela
Rota `/demo/integracoes` no web, fora do menu, em tela cheia e com fundo escuro.

**Controle igual ao do Obsidian**
- Arrastar qualquer nó, com os vizinhos reagindo pela física. Ao soltar, o nó volta a flutuar, ou fica fixo se o autor marcar a opção.
- Zoom pela roda do mouse, pan arrastando o fundo e duplo clique para centralizar.
- Alternar entre 2D e 3D. No 3D, arrastar o fundo gira o grafo.
- Passar o mouse sobre um nó destaca o nó e os vizinhos e apaga o resto, com um balão com nome, serviço e últimos sinais.
- Painel de forças como o do Obsidian, com controles deslizantes para força de centro, repulsão, força das arestas e distância das arestas, e opção de mostrar ou esconder os rótulos.

**Iluminação**
- A cada sinal, a origem acende, uma partícula percorre a aresta até o destino e o destino acende.
- **Tempo aceso configurável na tela, com padrão de 10 segundos.** O brilho vai apagando de forma suave até o fim desse tempo.
- **Cor por tipo:** uma cor para HTTP, outra para mensagem, outra para LLM e outra para passo interno. Erro com status 500 ou mais, circuito aberto e mensagem na DLQ acendem em vermelho.
- **Filas:** o tamanho do nó de cada fila acompanha a profundidade, e a DLQ fica vermelha quando tem mensagem.

**Ícones**
- Cada aglomerado e cada sub-nó tem um ícone desenhado dentro da bolinha, do `lucide-react`, que o web já usa.
- O ícone anima enquanto o nó está aceso: a engrenagem do worker gira, a LLM pulsa, o envelope da fila se move e o banco pisca.
- Emoji pode complementar os rótulos. A regra do padrão contra emoji como ícone não se aplica a esta tela, por ser só de demonstração.

**Estado vivo de cada serviço, além das chamadas**
O grafo mostra o sistema inteiro, não só as APIs. Cada nó central tem um selo de estado com ícone animado:
- **Subindo:** ícone de carregamento girando e anel pulsando, enquanto o `/ready` do serviço não responde 200. Cobre a subida dos contêineres, a partida a frio do worker e dos batches e o carregamento do modelo de embeddings no ai-service.
- **Pronto:** selo verde com um check que aparece uma vez e fica discreto.
- **Degradado:** selo amarelo quando o serviço responde, mas uma dependência dele está fora ou o circuito está meio aberto.
- **Fora:** nó acinzentado com ícone de desligado, quando o serviço não responde ou o contêiner parou.
- **Circuito aberto:** cadeado vermelho na aresta entre quem chama e o serviço protegido, até o circuito fechar.

O estado vem da api, que consulta `/health` e `/ready` de cada serviço, a API de gestão do RabbitMQ e o estado dos próprios circuitos, a cada 2 segundos, e manda junto do SSE. Sem acesso ao socket do Docker, para não abrir brecha de segurança. Serviço que não responde aparece como fora. Os batches e a lambda, que não ficam no ar, aparecem como adormecidos e acordam com o ícone de carregamento quando são disparados.

**Ciclo de vida do trabalho**
- Cada job aparece como uma bolinha pequena e temporária, presa ao executor do worker, com o estado animado: na fila com relógio, em execução com engrenagem girando e barra de progresso pelas etapas, concluído com check e falha com alerta. Some depois do tempo aceso.
- Na LLM, enquanto o modelo responde em streaming, a aresta até o nó llm mostra partículas contínuas, e o nó mostra a contagem de tokens subindo.
- Cada etapa do método ATS, que são análise, reescrita e score, aparece em sequência no aglomerado do ai-service, numerada, para a plateia acompanhar a ordem.

**Painel de números no topo**
Requisições por segundo, mensagens em trânsito, jobs em execução, chamadas à LLM e tokens da sessão, latência média por serviço e quantos circuitos estão abertos. Cada número anima ao mudar.

**Trilha**
- Um painel lateral lista os sinais mais recentes, com ícone, origem, destino, rota, status e duração.
- Clicar num `correlacaoId` destaca o caminho inteiro daquela operação e apaga o resto. Com isso o autor mostra uma geração de currículo do clique até o PDF.
- Botões de pausar, limpar e repetir o último caminho em câmera lenta.

**Acessibilidade:** segue `prefers-reduced-motion`. Com movimento reduzido, os nós mudam de cor sem partícula e sem ícone animado.

## Critérios de aceite
- **CA1.** Com `DEMO_GRAFO=1`, a tela `/demo/integracoes` mostra todos os aglomerados e sub-nós da tabela, com as arestas fixas apagadas.
- **CA2.** Arrastar, zoom, pan, rotação no 3D, destaque ao passar o mouse e o painel de forças funcionam como descrito.
- **CA3.** Um login acende web, api `/auth` e postgres, e eles ficam acesos pelo tempo configurado, com 10 segundos por padrão.
- **CA4.** Uma mensagem no copiloto acende web, api `/copiloto`, turno, as tools chamadas, ai-service copiloto e llm, e volta, em menos de 1 segundo depois de cada passo real.
- **CA5.** Uma geração de currículo acende a publicação em `prdal.jobs`, o consumo pelo worker, as etapas do ai-service, a llm, o doc-service, o armazenamento e o evento `curriculo.gerado` saindo pela outbox para as filas dos consumidores.
- **CA6.** Rodar um batch localmente acende o nó do batch e as chamadas que ele faz.
- **CA7.** Um job forçado a falhar acende em vermelho e mostra a `prdal.jobs.dlq` crescendo.
- **CA8.** Com o ai-service parado, a chamada acende em vermelho e o circuito aberto aparece no nó.
- **CA9.** Clicar num `correlacaoId` isola o caminho daquela operação, e repetir em câmera lenta funciona.
- **CA10.** Os ícones animam só enquanto o nó está aceso.
- **CA11.** Com `DEMO_GRAFO` desligado, nenhum serviço emite sinal, `/demo/sinais` responde 404 e a rota da tela não existe.
- **CA12.** Derrubar o RabbitMQ não quebra nenhuma requisição real do sistema.
- **CA13.** Ao subir a stack com a tela aberta, cada serviço aparece com o ícone de carregamento e passa para pronto quando o `/ready` responde 200. Parar um contêiner deixa o nó como fora em até 4 segundos.
- **CA14.** Uma geração mostra a bolinha do job passando de na fila para em execução, com as etapas em sequência, e terminando em concluído.
- **CA15.** O painel de números do topo acompanha o uso real durante o ensaio.

## Impacto em contrato e schema
- O AsyncAPI ganha o canal `prdal.demo.sinais` com o payload do sinal, marcado como demonstração.
- Sem mudança de banco.

## Impacto em segurança
- `/demo/sinais` exige sessão autenticada e só existe com a flag.
- O sinal não carrega conteúdo de mensagem, currículo nem dado pessoal. Só ids, rota, status e duração.

## Como verificar
Os CAs 1 a 10 e 13 a 15 são provados pelo autor na tela, durante o ensaio, com a stack local. Os implementadores entregam os serviços reiniciados, os dados de teste limpos e o passo a passo do ensaio. Os CAs 11 e 12 têm teste automatizado. A tela pode ser construída cedo com um gerador de sinais simulados, ligado só no modo de desenvolvimento, e conectada aos sinais reais quando os emissores estiverem prontos.

## Remoção depois da apresentação
Apagar a rota e a tela do web, a rota `/demo/sinais`, os emissores atrás da flag e o canal no AsyncAPI, numa spec PATCH.
