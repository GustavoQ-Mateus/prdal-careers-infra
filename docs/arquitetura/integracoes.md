# Integrações do PRDAL Careers

Este documento descreve como os serviços conversam no ambiente `demo` da AWS, definido em `terraform/envs/demo`. Ele vale também para o Compose local, com as diferenças da última seção. Decisões de base: ADR 0041, polyrepo, e ADR 0042, RabbitMQ local e SQS na nuvem. Contratos: OpenAPI de cada serviço e `asyncapi/prdal.yaml` no `prdal-careers-contracts`.

## Visão geral

```mermaid
flowchart LR
  navegador([Navegador])
  subgraph borda[Borda]
    cdn[CloudFront]
    s3web[(S3 do web)]
    alb[ALB]
  end
  subgraph ecs[ECS Fargate, Service Connect]
    api[api, NestJS]
    worker[worker, Node]
    ai[ai-service, FastAPI]
    rmq[[RabbitMQ 4.1]]
  end
  subgraph lambdas[Lambdas]
    passos[passos da geração, imagem do ai-service]
    doc[doc-render, doc-service .NET]
    lembrete[enviar-lembrete]
  end
  sched[EventBridge Scheduler]
  rds[(RDS PostgreSQL com pgvector)]
  s3[(S3 de arquivos)]
  llm{{Claude Sonnet, via OpenRouter}}

  navegador --> cdn
  cdn -- "/*" --> s3web
  cdn -- "/api/*, /rabbitmq/*" --> alb
  alb --> api
  alb -- "/rabbitmq/" --> rmq
  api -- HTTP --> ai
  api -- "publica prdal.jobs" --> rmq
  rmq -- "consome prdal.jobs" --> worker
  worker -- invoke --> passos
  worker -- invoke --> doc
  worker -- agenda --> sched
  sched -- invoke --> lembrete
  ai --> llm
  passos --> llm
  api --> rds
  worker --> rds
  worker --> s3
  api --> s3
  api -- "consome prdal.demo.sinais" --> rmq
  ai -- "publica prdal.demo.sinais" --> rmq
  worker -- "publica prdal.demo.sinais" --> rmq
```

## Chamadas HTTP

| De | Para | Como | Autenticação | Resiliência |
|---|---|---|---|---|
| Navegador | api | CloudFront `/api/*`, ALB com cabeçalho de origem | cookie de sessão `HttpOnly` | rate limiting na api |
| api | ai-service | Service Connect `ai-service:8000` | cabeçalho de token de serviço | timeout, retentativa só no idempotente, circuit breaker, 503 com `Retry-After` |
| worker | passos da geração | `lambda:InvokeFunction` | IAM | lease do job e tentativas do worker |
| worker | doc-render | `lambda:InvokeFunction` | IAM e token de serviço | idem |
| Scheduler | enviar-lembrete | `lambda:InvokeFunction` | IAM | retentativa do Scheduler |
| ai-service e passos | Claude Sonnet | HTTPS via OpenRouter | segredo `ANTHROPIC_API_KEY` | prazo por operação e retentativa com espera |

Toda requisição carrega `x-correlacao-id`. Quem recebe usa o valor que veio ou gera um UUID, registra em todo log como `correlacaoId` e repassa nas chamadas que fizer. O cabeçalho `x-prdal-origem` diz ao serviço chamado quem chamou, para o grafo da demonstração.

## Filas e exchanges

Criadas pelo `scripts/rabbitmq-topologia.py`, que roda como contêiner não essencial da tarefa do RabbitMQ.

| Exchange | Tipo | Fila | Chave | Uso |
|---|---|---|---|---|
| `prdal.jobs` | direct | `prdal.jobs`, quorum, `x-delivery-limit` igual a `WORKER_MAX_TENTATIVAS` | `prdal.jobs` | a api publica jobs, o worker consome |
| `prdal.jobs.dlx` | direct | `prdal.jobs.dlq` | `prdal.jobs.dlq` | job que esgotou as entregas ou terminou em erro |
| `prdal.eventos` | topic | `prdal.eventos.conversa` e `prdal.eventos.webhook`, quorum | `curriculo.gerado` | eventos de domínio que saem pela outbox |
| `prdal.eventos.dlx` | direct | uma DLQ por consumidor | o nome da DLQ | eventos que falharam no consumidor |
| `prdal.demo.sinais` | fanout, não durável | fila exclusiva e temporária da api | | sinais do grafo vivo, só com `DEMO_GRAFO=1` |

Toda mensagem leva `mensagemId`, `correlacaoId` e `ocorridoEm`. Jobs e eventos são persistentes. Sinais são transientes, com TTL de 10 s, e nunca carregam conteúdo de currículo nem dado pessoal. O SQS continua criado e volta a ser usado com `FILA_MODO=sqs`.

## Caminho de uma geração de currículo

```mermaid
sequenceDiagram
  autonumber
  actor C as Candidato
  participant CDN as CloudFront
  participant ALB as ALB
  participant API as api
  participant DB as PostgreSQL
  participant MQ as RabbitMQ
  participant W as worker
  participant P as passos do ai-service
  participant LLM as Claude Sonnet
  participant D as doc-render
  participant S3 as S3

  C->>CDN: clica em gerar currículo
  CDN->>ALB: POST /api/... com x-correlacao-id
  ALB->>API: repassa
  API->>DB: grava o job PENDENTE na mesma transação
  API->>MQ: publica {jobId, tipo} em prdal.jobs, com confirmação do broker
  API-->>C: 202 com o job
  MQ->>W: entrega a mensagem da fila prdal.jobs
  W->>DB: obtém o lease do job
  W->>P: invoca rascunho, verificação e reparo
  P->>LLM: chamadas ao modelo
  W->>D: invoca a renderização do PDF e do DOCX
  W->>S3: grava os arquivos e o pacote
  W->>DB: conclui o job e grava curriculo.gerado na outbox
  W->>MQ: publicador da outbox envia curriculo.gerado a prdal.eventos
  MQ->>W: filas prdal.eventos.conversa e prdal.eventos.webhook
  C->>API: acompanha o andamento e baixa o arquivo por URL assinada
```

Se o job falha, o worker devolve a mensagem para nova entrega. Ao passar de `x-delivery-limit`, ou com o job já em `ERRO`, a mensagem segue pela `prdal.jobs.dlx` até a `prdal.jobs.dlq`, e o candidato vê a falha com uma mensagem clara.

A outbox e os consumidores de `prdal.eventos` vêm da fatia da spec v2.0.0, item 5. Enquanto essa fatia não estiver na `main`, as filas de eventos existem e ficam vazias.

## Grafo vivo da demonstração

Com `DEMO_GRAFO=1`, a api, o worker, o ai-service, os batches e a lambda publicam sinais em `prdal.demo.sinais`. A api consome por uma fila exclusiva e repassa ao navegador por SSE em `GET /demo/sinais`. A tela fica em `/demo/integracoes`. Os ids de nó são os de `prdal-careers-web/src/demo/topologia.ts`.

Na AWS, só os serviços do ECS alcançam o RabbitMQ pelo Service Connect. As Lambdas, ou seja, os passos da geração, o doc-render e o lembrete, não alcançam. Por isso:
- o nó do doc-service acende pelo sinal que o worker emite ao invocá-lo;
- o nó do ai-service acende pelas chamadas da api ao serviço no ECS e pelo sinal que o worker emite ao invocar os passos;
- o nó do lembrete acende pelo sinal do worker ao agendar ou invocar.

## Diferenças no Compose local

- O doc-service e o ai-service rodam como contêineres e publicam os próprios sinais, porque recebem `RABBITMQ_URL`.
- O worker chama o ai-service e o doc-service por HTTP, e não por Lambda, com `EXECUTOR_MODO` e `DOCUMENTOS_MODO` no padrão local.
- O ElasticMQ substitui o SQS quando `FILA_MODO=sqs`.
- O painel do RabbitMQ fica em `http://127.0.0.1:15672`.
