# Roteiro da demonstração ao vivo

A demonstração roda no ambiente `demo` da AWS, já de pé pelo `terraform/envs/demo/subir.ps1` com `-Completa` e `DEMO_GRAFO=1`. Os nomes de cluster e serviço vêm do Terraform. Todo comando usa `--profile prdal-terraform --region us-east-1`. Os comandos abaixo estão em PowerShell e não usam id de conta, e-mail nem segredo.

## Antes de começar

```powershell
$perfil = @('--profile', 'prdal-terraform', '--region', 'us-east-1')
$url = terraform -chdir=terraform/envs/demo output -raw url_demo
aws ecs describe-services --cluster prdal-demo --services prdal-demo-api prdal-demo-worker prdal-demo-ai-service prdal-demo-rabbitmq @perfil --query 'services[].[serviceName,runningCount]' --output table
```

Confira que cada serviço mostra `runningCount` 1. Tenha à mão o usuário e a senha do painel, que estão no Secrets Manager, na saída `rabbitmq_painel_segredos`. Leia a senha no próprio terminal e não a projete.

## 1. Sistema e grafo lado a lado

- **Comando:** nenhum.
- **Clicar:** abra duas janelas do navegador. Na da esquerda, `$url`. Na da direita, `$url/demo/integracoes`.
- **A plateia vê:** à direita, o grafo com os aglomerados web, api, ai-service, rabbitmq, worker, doc-service, postgres e armazenamento, cada um com o estado de prontidão.

## 2. Painel do RabbitMQ

- **Comando:** nenhum.
- **Clicar:** abra uma terceira aba em `$url/rabbitmq/` e entre com o usuário e a senha do painel. Abra **Exchanges** e depois **Queues and Streams**.
- **A plateia vê:** as exchanges `prdal.jobs`, `prdal.jobs.dlx`, `prdal.eventos`, `prdal.eventos.dlx` e `prdal.demo.sinais`, e as filas `prdal.jobs`, `prdal.jobs.dlq`, `prdal.eventos.conversa` e `prdal.eventos.webhook`. A fila `prdal.jobs` tem 1 consumidor, que é o worker.

## 3. Login, vaga, análise e geração

- **Comando:** nenhum.
- **Clicar:**
  1. Na janela da esquerda, entre com a conta de demonstração.
  2. Registre uma vaga colando a descrição.
  3. Rode a análise ATS e confirme.
  4. Peça a geração do currículo pelo copiloto ou pelo botão da vaga.
- **A plateia vê:**
  - no grafo, a partícula sai de `web` para `api` e da api para `ai-service` na análise;
  - na geração, vai da api para `rabbitmq:exchange:prdal.jobs`, depois para `rabbitmq:fila:prdal.jobs` e chega ao `worker`;
  - o worker acende os passos do ai-service, o `llm` com a contagem de tokens, o `doc-service` e o `armazenamento`;
  - no painel, a aba **Overview** da fila `prdal.jobs` mostra a taxa de publicação e de entrega subindo e voltando a zero;
  - no fim, o currículo pronto para baixar.

## 4. Evento da outbox

Este passo depende da fatia da outbox, spec v2.0.0, item 5, estar na `main` e publicada. Se ela não estiver, pule e diga que as filas de eventos já existem e ficam vazias.

- **Comando:** nenhum.
- **Clicar:** no painel, abra a fila `prdal.eventos.conversa` e depois a `prdal.eventos.webhook`.
- **A plateia vê:**
  - no grafo, o `worker:outbox` publica em `rabbitmq:exchange:prdal.eventos`, e a partícula se divide para as duas filas;
  - no painel, as duas filas recebem 1 mensagem `curriculo.gerado` e a entregam;
  - na conversa do copiloto, a próxima mensagem já sabe que o currículo ficou pronto.

## 5. Circuit breaker com o ai-service fora

```powershell
aws ecs update-service --cluster prdal-demo --service prdal-demo-ai-service --desired-count 0 @perfil
aws ecs wait services-stable --cluster prdal-demo --services prdal-demo-ai-service @perfil
```

- **Clicar:** mande uma mensagem ao copiloto duas ou três vezes.
- **A plateia vê:**
  - o nó `ai-service` fica como `fora` no grafo;
  - a aresta da api para ele ganha o cadeado de circuito aberto;
  - o copiloto responde com uma mensagem clara de indisponibilidade, sem quebrar a conversa. A api responde 503 com `Retry-After`.

Para voltar:

```powershell
aws ecs update-service --cluster prdal-demo --service prdal-demo-ai-service --desired-count 1 @perfil
aws ecs wait services-stable --cluster prdal-demo --services prdal-demo-ai-service @perfil
```

- **A plateia vê:** o nó volta a `pronto` e o cadeado passa a meio aberto e depois a fechado na mensagem seguinte. A subida do ai-service leva de um a dois minutos por causa do modelo de embeddings. Fale do circuito enquanto espera.

## 6. Mensagem indo para a DLQ

A mensagem cai na `prdal.jobs.dlq` quando o job esgota as entregas da fila quorum (`x-delivery-limit`) ou quando o worker recebe a mensagem de um job já em `ERRO`.

- **Comando:** nenhum.
- **Clicar:**
  1. No painel, abra a exchange `prdal.jobs` e use **Publish message** com a routing key `prdal.jobs`.
  2. Use o cabeçalho `mensagemId` com qualquer UUID e o corpo `{"jobId":"<id de um job em ERRO>","tipo":"gerar_curriculo"}`.
  3. O id sai da tela de andamento ou do log do worker de uma geração que falhou.
- **A plateia vê:**
  - no grafo, a partícula vai de `rabbitmq:fila:prdal.jobs` ao `worker` e volta como `dlq` para `rabbitmq:fila:prdal.jobs.dlq`;
  - no painel, a fila `prdal.jobs.dlq` passa a ter 1 mensagem;
  - em **Get messages**, a mensagem aparece com o corpo e os cabeçalhos originais.

Ensaie este passo antes, porque ele precisa de um job em `ERRO`. Se não houver nenhum, mostre a configuração da fila `prdal.jobs` no painel, com `x-delivery-limit` e `x-dead-letter-exchange`, e explique o caminho.

## Depois da demonstração

```powershell
.\terraform\envs\demo\destruir.ps1 -Ambiente demo -EmailOrcamento '<email>' -Executar
```

O script faz o snapshot e a cópia dos dados antes de destruir. Nada fica rodando.
