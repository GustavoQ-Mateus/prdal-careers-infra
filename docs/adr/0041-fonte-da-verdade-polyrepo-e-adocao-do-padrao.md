# ADR 0041 | Fonte da verdade no polyrepo e adoção do padrão de projeto

**Status:** Aceita em 01/12/2026
**Data:** 30/11/2026

## Contexto
O PRDAL Careers nasceu no monorepo `prdal-careers`, com as ADRs 0001 a 0040 e as specs até a v1.9.9 em `prdal-careers/docs`. Em outubro ele foi dividido em repositórios próprios. O monorepo parou em 06/10, e os repositórios do polyrepo seguiram recebendo correções até 03/11. Hoje o código dos dois diverge, e o Docker Compose da infra ainda constrói as imagens a partir de `../apps/*`, que é o layout do monorepo.

O projeto também foi feito antes do padrão de projeto do autor, então não tem `AGENTS.md`, hooks, documentação por repositório nem proteção da `main`.

## Decisão
1. **Os repositórios `prdal-careers-*` são a fonte da verdade do código.** O monorepo `prdal-careers` fica arquivado como histórico e não recebe mais mudança.
2. **A documentação técnica passa a morar em `prdal-careers-infra/docs`**, que já é a visão geral do projeto. Lá ficam ADRs, specs, contratos e arquitetura. Material de orquestração do desenvolvimento, como handoffs, prompts de fatia e relatórios, fica fora dos repositórios públicos. A numeração continua a partir desta ADR. As ADRs 0001 a 0040 e as specs até a v1.9.9 continuam válidas e são consultadas no monorepo arquivado.
3. **O Docker Compose local passa a construir a partir dos repositórios irmãos**, como `../prdal-careers-api`, com todos clonados na mesma pasta.
4. **Adoção do padrão de projeto em etapas.** Agora entram `AGENTS.md`, `CLAUDE.md` e os hooks do padrão em cada repositório tocado por uma spec. A proteção da `main` e o CI completo, com lint, CodeQL, gitleaks e teste de arquitetura, ficam para o fim da reestruturação.
5. **Exceção ao padrão: o código continua em português** até uma refatoração completa futura, que terá ADR própria. Código novo segue a nomenclatura em português já presente no módulo.

## Alternativas descartadas
- Voltar a desenvolver no monorepo e sincronizar com o `sincronizar.ps1`. Descartada porque o código mais novo está no polyrepo e a sincronização sobrescreveria as correções de novembro.
- Renomear o código para inglês agora. Descartada pelo tamanho da mudança e pela falta de tempo.

## Consequências
- Quem desenvolve clona todos os `prdal-careers-*` na mesma pasta para o Compose funcionar.
- O `sincronizar.ps1` deixa de ser usado.
- O desenvolvimento usa worktrees por repositório. Por isso os caminhos de build do Compose aceitam variável de ambiente, para apontar para uma worktree em vez do checkout principal.
- Cada repositório ganha as regras do padrão aos poucos, conforme as specs passam por ele.
