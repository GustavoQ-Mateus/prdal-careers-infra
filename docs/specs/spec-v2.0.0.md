# Spec v2.0.0 | Integrações entre APIs, mensageria com RabbitMQ e estabilidade do fluxo da LLM

**Status:** Aprovada em 01/12/2026
**Data:** 30/11/2026
**Prazo:** demonstração em 01/12/2026 às 22h30
**ADRs:** 0041 e 0042
**Repositórios:** infra, contracts, api, worker, ai-service, doc-service, web

## Objetivo
Deixar o PRDAL pronto para demonstrar integração entre APIs e mensageria, com o fluxo da LLM estável do pedido do currículo até a entrega. É MAJOR porque muda a fonte da verdade do código e acrescenta um contrato de mensageria.

## Fora do escopo
- Qualidade do conteúdo gerado pela LLM. O método do modo pipeline entra numa spec própria depois.
- Front-end novo. Aqui o web só recebe o mínimo para o fluxo não quebrar.
- CI completo, proteção da `main`, OpenTelemetry na API e Problem Details.
- Revisão do AWS Batch e dos executores da nuvem. Nenhuma mudança no Terraform.
- Chamada real ao modelo em teste automatizado.

## Problemas conhecidos que esta spec resolve
1. **Fluxo da LLM quebra com mensagem repetida.** O candidato pede um currículo, o serviço ainda está subindo, ele manda outra mensagem e a conversa se embaralha. A causa exata não foi isolada. A implementação reproduz antes de corrigir.
2. **O ambiente local sobe código antigo**, porque o Compose constrói a partir de `../apps/*`, do monorepo arquivado.
3. **Não existe RabbitMQ**, nem contrato das mensagens, nem eventos de domínio com mais de um consumidor.
4. **Chamadas entre serviços sem retentativa nem circuit breaker**, e sem tratamento para o serviço que ainda não está pronto.
5. **Outros bugs do fluxo ponta a ponta** que o autor percebe no uso e não estão listados. O item 7 trata isso.

## Itens, em ordem de prioridade

### 1. Alicerce mínimo, em cada repositório tocado
- `AGENTS.md` e `CLAUDE.md` a partir de `geracurriculo/curriculos/padrao-projetos/`, com os campos preenchidos, só as linguagens do repositório e a exceção da ADR 0041 sobre o português no código.
- `.claude/settings.json` e `.claude/hooks/` do padrão.
- Branch `feature/integracoes-mensageria` a partir de `origin/main`, com PR para a `main`.

### 2. Ambiente local com os repositórios irmãos e RabbitMQ, no `prdal-careers-infra`
- Todos os `context:` do Compose apontam para `../prdal-careers-<unidade>` por padrão, e cada um aceita uma variável, como `PRDAL_API_DIR`, para apontar para uma worktree.
- Serviço `rabbitmq` com a imagem `rabbitmq` versão 4 com `management`, porta AMQP e painel em `127.0.0.1`, usuário e senha pelo `.env`.
- `FILA_MODO=rabbitmq` como padrão local, mantendo o ElasticMQ disponível para `FILA_MODO=sqs`.
- Um comando sobe tudo e um script cria a topologia da ADR 0042, de forma idempotente.

### 3. Contrato AsyncAPI, no `prdal-careers-contracts`
- `asyncapi/prdal.yaml` em AsyncAPI 3, com o canal de jobs, os eventos `curriculo.gerado`, `curriculo.falhou` e `oportunidade.registrada`, os payloads e os cabeçalhos `mensagemId`, `correlacaoId` e `ocorridoEm`.
- Tipos TypeScript gerados ou escritos a partir do contrato e exportados pelo pacote.

### 4. Adaptador RabbitMQ da porta `Fila`, na API e no worker
- Biblioteca `amqplib`, com versão fixada.
- API publica jobs na exchange `prdal.jobs` com confirmação do broker, `mensagemId` e mensagem persistente.
- Worker consome com `prefetch` igual à concorrência, confirma ao concluir, devolve com espera na falha temporária e deixa a mensagem ir para a DLQ ao esgotar as tentativas.
- Reconexão automática quando o broker cai, sem derrubar o processo.
- O adaptador SQS continua funcionando sem mudança de comportamento.

### 5. Outbox e eventos com fan-out
- Migration nova na API com a tabela `eventos_saida` e a tabela `mensagens_processadas`.
- O evento é gravado na mesma transação da mudança de estado do job ou da oportunidade.
- Publicador no worker lê os eventos pendentes, publica na exchange `prdal.eventos` e marca como publicados.
- Dois consumidores do mesmo evento `curriculo.gerado`, em filas separadas:
  - **Conversa:** registra a conclusão na conversa do copiloto, para que a próxima mensagem do candidato já saiba que o currículo ficou pronto.
  - **Webhook de saída:** envia um POST assinado com HMAC SHA-256 para a URL configurada pelo usuário, com timeout, retentativa com backoff e jitter e DLQ própria. Este consumidor é desejável e pode ficar para depois da demonstração se o tempo apertar.
- Os dois consumidores são idempotentes pelo `mensagemId`.

### 6. Integrações entre as 3 APIs e fluxo do copiloto estável
As 3 APIs são a `prdal-careers-api` em NestJS, o `prdal-careers-ai-service` em FastAPI e o `prdal-careers-doc-service` em .NET. As integrações entre elas são a API chamando o ai-service e o doc-service, e o worker chamando os dois.
- **Clientes HTTP padronizados** no `AiClient` e no `DocClient` da API e nos clientes do worker: timeout, retentativa só em chamada idempotente com backoff exponencial e jitter, circuit breaker por serviço e autenticação por token de serviço.
- **Correlação ponta a ponta.** O mesmo `correlacaoId` atravessa API, fila, worker, ai-service e doc-service, e aparece nos logs dos três serviços.
- **Testes de contrato** de cada cliente contra o OpenAPI do serviço chamado, que está no `prdal-careers-contracts`. Mudou o contrato sem mudar o cliente, o teste quebra.
- **Prontidão.** Cada serviço chamado tem `/ready`, e quem chama trata o serviço sem prontidão sem quebrar o fluxo.
- **Reproduzir o bug primeiro**, com um teste que manda uma segunda mensagem durante a geração e enquanto o ai-service ainda não está pronto. O teste falha antes da correção.
- `Idempotency-Key` aceito em `POST /copiloto/chat` e na rota que dispara a geração. A mesma chave dentro de 24 horas devolve o mesmo resultado sem repetir o efeito.
- Mensagem nova durante uma geração em andamento não abre outra geração nem descarta a pendência sem registro. O copiloto responde com o andamento da geração.
- `AiClient` com retentativa só em chamada idempotente, backoff exponencial com jitter e circuit breaker. Com o circuito aberto ou o ai-service sem prontidão, a API responde 503 com `Retry-After` e uma mensagem clara ao candidato, sem deixar a conversa em estado inconsistente.
- O ai-service já expõe `/health` e `/ready`. A API passa a consultar a prontidão antes de abrir o turno.
- O ai-service ganha um provedor de modelo falso, ligado só pela variável `AI_PROVEDOR=falso` e desligado por padrão, que devolve respostas determinísticas para teste e para a prova do fluxo sem custo.

### 7. Caça aos bugs do fluxo ponta a ponta
- Rodar o fluxo completo localmente: cadastro, perfil, registrar vaga, análise ATS, confirmação, geração, download e conversa durante cada etapa.
- Registrar cada bug encontrado no relatório com passo, esperado e obtido. Corrigir os que quebram a demonstração. Os demais viram lista para a próxima spec.

### 8. Material da apresentação, no `prdal-careers-infra/docs`
- `docs/arquitetura/integracoes.md` com o diagrama dos serviços, das chamadas HTTP, das filas e das exchanges, e o caminho de uma geração de currículo do clique à entrega.
- Roteiro curto da demonstração ao vivo: subir o ambiente, abrir o painel do RabbitMQ, gerar um currículo, mostrar a mensagem passando, derrubar o ai-service para mostrar o circuit breaker e mostrar uma mensagem indo para a DLQ.

## Critérios de aceite
- **CA1.** `docker compose up` no `prdal-careers-infra` sobe todos os serviços a partir dos repositórios irmãos, e o painel do RabbitMQ abre no navegador.
- **CA2.** O script de topologia cria as exchanges e filas da ADR 0042 e pode rodar duas vezes sem erro.
- **CA3.** O AsyncAPI valida no `@asyncapi/cli` e descreve todos os canais e eventos do item 3.
- **CA4.** Com `FILA_MODO=rabbitmq`, uma geração de currículo vai do pedido à entrega passando pela fila `prdal.jobs`, visível no painel.
- **CA5.** Com `FILA_MODO=sqs` e o ElasticMQ, o mesmo fluxo continua funcionando.
- **CA6.** Um job que falha em todas as tentativas termina na `prdal.jobs.dlq`, e o job fica com estado de falha e mensagem clara ao candidato.
- **CA7.** A mesma mensagem entregue duas vezes ao consumidor é processada uma vez só, provado por teste de integração contra o RabbitMQ real.
- **CA8.** Ao concluir uma geração, o evento `curriculo.gerado` sai pela outbox e chega às duas filas de consumidores. Se o webhook ficar para depois, chega pelo menos à fila da conversa.
- **CA9.** O teste que reproduz o bug da segunda mensagem passa depois da correção, e a conversa termina coerente, sem geração duplicada nem pendência perdida.
- **CA10.** Repetir a mesma requisição com a mesma `Idempotency-Key` não repete o efeito e devolve o mesmo resultado.
- **CA11.** Com o ai-service ou o doc-service parado, quem chama responde 503 com `Retry-After` e mensagem clara, o circuito daquele serviço abre e, quando ele volta, fecha sozinho.
- **CA14.** Os testes de contrato dos clientes da API e do worker passam contra o OpenAPI do ai-service e do doc-service.
- **CA15.** Uma geração de currículo deixa o mesmo `correlacaoId` nos logs da API, do worker, do ai-service e do doc-service.
- **CA12.** O fluxo ponta a ponta do item 7 roda sem erro do começo ao fim, com evidência em print ou log, nos temas claro e escuro.
- **CA13.** O documento de integrações e o roteiro da demonstração existem e batem com o que roda.

## Impacto em contrato e schema
- Novo `asyncapi/prdal.yaml` no `prdal-careers-contracts`.
- OpenAPI da API ganha o cabeçalho `Idempotency-Key` nas rotas do item 6 e a resposta 503.
- Migration nova na API com `eventos_saida` e `mensagens_processadas`, e a tabela de chaves de idempotência se a implementação não reaproveitar outra.

## Impacto em segurança
- Credenciais do RabbitMQ só pelo `.env`, nunca no repositório.
- Segredo do webhook por usuário, nunca em log, e assinatura HMAC conferível pelo receptor.
- Painel do RabbitMQ preso a `127.0.0.1`.

## O que observar em produção
- Tamanho da `prdal.jobs.dlq` e das DLQs dos consumidores.
- Eventos pendentes na outbox há mais de um minuto.
- Circuito aberto entre a API e o ai-service.

## Como verificar
Cada repositório roda os próprios testes. O fluxo real dos CAs 4, 9, 11 e 12 roda num projeto Compose isolado com `-p`, sem tocar no banco e nos volumes do autor e sem chamada real ao modelo. Para o fluxo da LLM, usa o provedor falso do item 6. A demonstração ao professor usa o modelo real, rodada pelo autor.
