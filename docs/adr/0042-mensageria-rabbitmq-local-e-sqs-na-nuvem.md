# ADR 0042 | Mensageria com RabbitMQ no ambiente local e SQS na nuvem, atrás da mesma porta

**Status:** Aceita em 01/12/2026
**Data:** 30/11/2026

## Contexto
Hoje a API grava o job no Postgres e publica a mensagem no SQS. Localmente o SQS é emulado pelo ElasticMQ. O worker consome com lease, retentativa limitada e DLQ. A API e o worker já falam com a fila por uma interface `Fila`, com o SQS como única implementação.

O projeto precisa demonstrar mensageria com um broker de mercado, e o RabbitMQ é o mais pedido para esse papel. Na AWS, o RabbitMQ gerenciado pelo Amazon MQ tem custo fixo alto para um projeto pessoal que só sobe para demonstração.

## Decisão
1. **RabbitMQ entra como segundo adaptador da porta `Fila`**, na API e no worker, escolhido pela variável `FILA_MODO`, com os valores `rabbitmq` e `sqs`.
2. **Ambiente local usa RabbitMQ**, com o painel de gestão exposto para demonstração. A nuvem continua com SQS, sem mudança no Terraform.
3. **Topologia no RabbitMQ:**
   - Exchange `prdal.jobs` do tipo `direct`, ligada à fila `prdal.jobs`.
   - Fila `prdal.jobs` do tipo quorum, com `x-delivery-limit` igual ao máximo de tentativas do worker e dead-letter para a exchange `prdal.jobs.dlx`, ligada à fila `prdal.jobs.dlq`.
   - Exchange `prdal.eventos` do tipo `topic`, para eventos de domínio com mais de um consumidor.
4. **Eventos de domínio saem por outbox.** O evento é gravado na tabela `eventos_saida` na mesma transação da mudança de estado, e um publicador no worker envia para a exchange `prdal.eventos` e marca como publicado.
5. **Consumidor idempotente.** Cada mensagem carrega um `mensagemId`, e o consumidor registra os ids já processados para descartar repetição.
6. **Contrato primeiro.** As mensagens e eventos são descritos em AsyncAPI no `prdal-careers-contracts`, antes do código.

## Alternativas descartadas
- **Trocar o SQS pelo RabbitMQ também na nuvem, com Amazon MQ.** Descartada pelo custo fixo.
- **Kafka.** Descartado por ser pesado para o volume do projeto. Fica para os projetos de portfólio que pedem streaming.
- **Manter só o ElasticMQ.** Descartado porque é só um emulador de SQS e não mostra roteamento por exchange, fan-out nem dead-letter exchange.

## Consequências
- O mesmo código roda com RabbitMQ localmente e com SQS na AWS, o que demonstra portas e adaptadores aplicados à mensageria.
- A semântica de visibilidade do SQS não existe no RabbitMQ. No adaptador RabbitMQ, a mensagem fica sem confirmação enquanto o job roda, e a renovação de lease vira operação sem efeito.
- Surge uma tabela nova de outbox e uma de mensagens processadas, por migration nova.
