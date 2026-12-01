# Spec v2.2.0 | Alicerce da camada de LLM: modelo, método de geração, RAG completo e avaliação

**Status:** Aprovada em 01/12/2026
**Data:** 01/12/2026
**Depende de:** spec v2.0.0 para o provedor falso, a correlação e os clientes HTTP, e ADR 0040 para a família Claude
**Repositórios:** ai-service, api, doc-service, contracts

## Objetivo
A geração de currículo do PRDAL hoje sai pobre: bullets picados, literais, sem contexto nem escala, e páginas meio vazias. A causa não é só o modelo. A camada de LLM foi crescendo sem alicerce. O prompt de reescrita e o verificador proíbem juntar fatos da mesma experiência, a busca de contexto é só vetorial com um modelo pequeno, e não existe avaliação que diga se uma mudança melhorou ou piorou o resultado.

Esta spec reconstrói a base: uma camada única de acesso ao modelo, o método de geração em 3 etapas com densidade e página cheia, um RAG completo e uma avaliação que mede a qualidade antes e depois. Tudo continua genérico e multiusuário, sem nenhum dado pessoal fixo no motor.

## Fora do escopo
- Interface nova. A tela de geração atual continua, só recebendo os dados novos.
- Fine-tuning.
- Troca de provedor fora da família Claude.

## Itens

### 1. Camada única de acesso ao modelo, no ai-service
- Um módulo só fala com o provedor. Todas as chamadas passam por ele: copiloto, análise, reescrita, score, juiz, resumo de conversa e reranking.
- Modelo `claude-sonnet-5-5` em todas as chamadas, definido só por `AI_MODEL`, conforme a ADR 0040.
- Saída estruturada pelo mecanismo nativo da API, cache de prompt no prefixo estático, timeout por chamada e retentativa com backoff e jitter só em erro transitório.
- Cada chamada registra o id e a versão do prompt, o modelo, os tokens de entrada, de saída e de cache, a duração e o `correlacaoId`.
- **Registro de prompts versionado.** Cada prompt é um arquivo com `id` e `versao`. Mudar o texto exige versão nova, e a avaliação compara versões.
- O provedor falso da v2.0.0 é um provedor desta mesma camada.

### 2. Método de geração em 3 etapas
A geração segue sempre a mesma ordem, e o resultado de cada etapa fica salvo e visível ao usuário.
1. **Análise ATS.** Extrai as keywords da vaga, separa o que o perfil tem forte, fraco e ausente, e calcula o score inicial.
2. **Reescrita.** Escreve título, resumo, bullets e competências com estas regras:
   - Bullets densos e substanciais, com contexto, tecnologias concretas e escala ou impacto quando a fonte tiver. Nunca um bullet genérico de uma linha.
   - Frases corridas, sem rótulo no início do bullet, com verbo de ação.
   - As keywords da vaga sustentadas pelo perfil aparecem com destaque, no mesmo termo da vaga.
   - Ênfase ajustada à vaga sem cortar substância: o histórico real é reorganizado e reformulado, nunca enxugado até ficar raso.
   - Sem travessão e sem texto genérico de RH.
   - Quando o usuário marca um empregador como confidencial, a experiência sai só em alto nível, com papel, linguagens, frameworks e tipo de produto, sem arquitetura, integrações nomeadas, números internos nem clientes.
3. **Score depois da geração.** Recalcula o score e mostra a diferença em relação à etapa 1.

### 3. Verificador rebalanceado
- Continua proibido inventar tecnologia, ferramenta, número, empresa, data, senioridade ou resultado.
- Continua proibido levar um fato de uma experiência para outra.
- **Passa a ser permitido** juntar, reordenar e reformular fatos da mesma experiência numa frase só, desde que a frase não afirme uma causa ou um resultado que a fonte não afirma.
- Termo da vaga equivalente a um termo da fonte é aceito quando o pedido traz a equivalência, como hoje.
- A rejeição de uma frase vem com o motivo, e o reparo tenta reescrever antes de descartar.

### 4. Página única e cheia
- O doc-service ganha uma rota que renderiza e devolve o número de páginas e o preenchimento da última página em porcentagem.
- A geração mede, e se passar de 1 página, corta primeiro palavras órfãs e o resumo, depois os bullets menos relevantes para a vaga, e só então reduz a fonte até o piso legível.
- Se ficar abaixo de 95% de preenchimento, adensa com fatos reais do perfil que ainda não entraram, priorizados pela relevância para a vaga.
- Para quando chegar a 1 página com 95% ou mais, ou quando não houver mais fato real para acrescentar. Nesse caso informa o usuário em vez de inventar.

### 5. RAG completo
- **Ingestão.** Os documentos do usuário, que são perfil, notas e currículos antigos, são divididos por seção e por experiência, com sobreposição pequena, e cada trecho leva metadados de tipo, experiência, período e tecnologias citadas.
- **Embeddings.** Troca do `multilingual-e5-small` de 384 dimensões por um modelo multilingue maior, com o `intfloat/multilingual-e5-base` de 768 como padrão. A troca é registrada em ADR, e uma migration nova muda a dimensão da coluna e marca tudo para reindexação.
- **Índice.** Índice HNSW do pgvector na coluna de embedding, e índice de texto completo com `tsvector` em português para a busca por palavra.
- **Busca híbrida.** A consulta roda a busca vetorial e a busca por palavra, e funde as duas listas por Reciprocal Rank Fusion. O filtro por usuário vem sempre antes de qualquer ordenação, e nenhum trecho de outro usuário pode voltar.
- **Reranking.** Os melhores candidatos passam por um reranker multilingue, que pode ser um cross-encoder local ou a própria camada de LLM com um prompt curto. A escolha é registrada em ADR.
- **Uso.** A reescrita e o copiloto recebem os trechos com os ids das fontes, e cada frase gerada continua citando a fonte.
- **Reindexação** em lote pelo batch `reprocessar-keywords` ou por um novo, sem travar a API.

### 6. Avaliação da qualidade
- **Conjunto público e sintético**, no ai-service, com perfis e vagas fictícios cobrindo profissões diferentes, para rodar sem dado real.
- **Conjunto privado de referência**, fora dos repositórios públicos, com vagas reais e os currículos de referência que o autor considera bons. Ele é passado à avaliação por um caminho configurável e nunca é commitado.
- **Métricas de recuperação:** recall@5 e MRR do RAG sobre consultas com resposta conhecida.
- **Métricas de geração:** cobertura das keywords da vaga, densidade média dos bullets, quantidade de fatos sem fonte, que precisa ser zero, preenchimento da página, presença de rótulo no início do bullet e de travessão, e uma nota de um juiz LLM com rubrica fixa comparando com a referência.
- **Linha de base.** Roda primeiro na versão atual e salva o resultado. Cada mudança roda de novo e mostra a diferença.

## Critérios de aceite
- **CA1.** Todas as chamadas ao modelo passam pela camada única, e o log de cada uma traz prompt, versão, modelo, tokens, duração e `correlacaoId`.
- **CA2.** Com `AI_MODEL=claude-sonnet-5-5`, todas as chamadas usam esse modelo, e não existe outro modelo fixo no código.
- **CA3.** Uma geração mostra as 3 etapas em ordem, com o score inicial, o currículo e o score final com a diferença.
- **CA4.** No conjunto de avaliação, nenhum bullet começa com rótulo, nenhum texto tem travessão e o número de fatos sem fonte é zero.
- **CA5.** No conjunto de avaliação, os currículos saem com 1 página e preenchimento de 95% ou mais, salvo quando o perfil não tem fatos suficientes, e então o aviso aparece.
- **CA6.** A densidade média dos bullets e a cobertura de keywords sobem em relação à linha de base, e a nota do juiz contra a referência sobe.
- **CA7.** O RAG usa busca híbrida com RRF e reranking, e o recall@5 e o MRR sobem em relação à linha de base.
- **CA8.** Um teste prova que a busca de um usuário nunca devolve trecho de outro.
- **CA9.** Empregador marcado como confidencial sai só em alto nível, provado por um caso do conjunto sintético.
- **CA10.** Mudar o texto de um prompt sem mudar a versão quebra um teste.

## Impacto em contrato e schema
- OpenAPI do ai-service: a resposta da geração ganha as 3 etapas e o relatório de página.
- OpenAPI do doc-service: rota nova de medição de página.
- Migration nova na API: dimensão nova do embedding, índice HNSW, coluna `tsvector` com índice e marca de reindexação. Campo de empregador confidencial na experiência do perfil.

## Impacto em segurança
- Isolamento por usuário na busca, coberto pelo CA8.
- O conjunto privado de referência nunca entra em repositório público, log nem imagem Docker.
- O conteúdo do perfil continua marcado como dado não confiável dentro do prompt.

## O que observar em produção
- Custo e tokens por geração, com alerta se passar do teto por usuário.
- Taxa de frases rejeitadas pelo verificador e de reparos.
- Gerações que terminam abaixo de 95% de preenchimento.

## Como verificar
- Testes de unidade e de integração rodam com o provedor falso.
- **Chamadas reais ao modelo estão autorizadas só para a avaliação dos CAs 4 a 7**, com o teto de gasto definido pelo autor fora deste documento. Cada rodada registra o custo.
- O resultado da avaliação, antes e depois, vai no relatório da entrega.
