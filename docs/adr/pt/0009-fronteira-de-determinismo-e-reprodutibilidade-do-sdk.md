# ADR 0009: Fronteira de Determinismo e Contrato de Reprodutibilidade do SDK

[English](../en/0009-client-determinism-boundary-and-reproducibility.md)

## Status

- **Status:** Aceito (Fase 7, Bloco 2 — implementação pendente)
- **Data:** 2026-12-27
- **Emenda:** [ADR 0002](0002-resiliencia-a-perda-de-pacotes-e-reconexao-automatica.md), [ADR 0003](0003-confiabilidade-uplink-e-calibracao-horizonte-wifi.md) (isolamento do RNG do simulador de desenvolvimento e regras de relógio monotônico)
- **Relaciona-se com:** [ADR 0006](0006-maquina-de-estados-de-sessao-sincronizacao-e-notificacoes.md), [ADR 0007](0007-identificadores-exatos-reconciliacao-de-movimento-e-modelo-de-predicao.md), [ADR 0008](0008-validacao-wan-reutilizavel-e-integridade-de-evidencias.md), `loci2d` ADR-0007, `loci2d` ADR-0014

## Contexto

O servidor `loci2d` é estritamente autoritativo e alcança determinismo bit a bit entre plataformas em Rust usando aritmética de ponto fixo (`I16F16`), mapas ordenados (`BTreeMap`) e uma VM Lua em sandbox que remove `pairs` em favor de `dpairs`, exclui `os`, substitui `math.random()` por um PRNG determinístico inicializado pela semente da instância e neutraliza `math.randomseed()`. A predição do SDK cliente executa em Lua 5.1 / LuaJIT padrão e nunca envia posições calculadas de volta para a simulação do servidor nem para os hashes de replay `.loci`.

Contudo, o código `v0.6.9` do SDK apresenta problemas concretos de não-determinismo que afetam a correção no cliente, o isolamento do jogo hospedeiro e a reprodutibilidade de testes: o simulador interno de rede de desenvolvimento chama `math.random()` global (poluindo o PRNG do jogo consumidor); transporte, protocolo e telemetria dependem de `socket.gettime()` (não monotônico) e `os.clock()` (tempo de CPU); e a resolução de colisões de obstáculos, os callbacks de despawn/destruição e várias consultas de entidades iteram mapas não ordenados com `pairs(...)`.

## Decisão

### 1. Três faixas de reprodutibilidade
- **Exatamente reproduzível (determinismo estrito):** Transições da máquina de estados da sessão, validação e roteamento de pacotes, comparações de `uint64`/tick/sequência/época, desempates de prazos e filas de entrega, ordem observável de callbacks e resolução de colisões, e consumo zero de `math.random()` global.
- **Reproduzível dentro de tolerância numérica (IEEE 754 `double`):** Cinemática local contínua, interpolação e suavização visual exponencial (`math.sqrt`, `math.exp`), corrigidas continuamente por snapshots autoritativos do servidor em `I16F16`. A aritmética de ponto fixo **não** é adotada no SDK cliente.
- **Legitimamente dependente do ambiente externo (fronteiras injetáveis):** Chegada real e jitter UDP, `dt` de frame, FPS de telemetria e carimbos de parede gravados em logs ou arquivos exportados. Todas as entradas do ambiente ficam atrás de fronteiras injetáveis para permitir testes controlados sem deriva externa.

### 2. Regras concretas de engenharia
- **Isolamento de aleatoriedade:** Caminhos principais de execução do SDK nunca chamam `math.random()` nem `math.randomseed()` globais. Qualquer simulador opcional de rede de desenvolvimento usa uma instância isolada e seedável de PRNG e permanece desativado durante validação externa de QA.
- **Separação de relógios:** Separar três relógios: (a) um relógio monotônico injetável (`love.timer.getTime()` sob LÖVE, fonte injetada em execuções headless/testes) para prazos, watchdogs e RTT — eliminando `socket.gettime()` e `os.clock()` da temporização de protocolo e telemetria; (b) tempo simulado (`dt` e ticks do servidor) para predição e reconciliação; e (c) relógio de parede estritamente para metadados externos de log/arquivo, nunca decisões de protocolo.
- **Ordenação canônica:** Toda operação com efeitos colaterais observáveis — resolução de colisão com obstáculos estáticos, callbacks de despawn e propriedades de entidades/obstáculos, listas de consulta de entidades, filas de entrega e desempates simultâneos de prazo — usa ordenação determinística canônica (por ID de entidade/obstáculo/sequência ou ordem de inserção). A ordenação de IDs `uint64` híbridos (`number` e `string` decimal canônica) deve usar um único comparador numérico em vez do operador `<` cru do Lua.
- **Representação numérica e tolerâncias:** Utilizar IEEE 754 `double` do Lua 5.1 / LuaJIT (inteiros exatos de 53 bits, sem perda para `I16F16`) para matemática contínua, mantendo identificadores `uint64` sem perda conforme a [ADR 0007](0007-identificadores-exatos-reconciliacao-de-movimento-e-modelo-de-predicao.md). Decisões discretas exigem igualdade exata; posições contínuas e deslocamentos visuais aceitam tolerâncias explícitas (`epsilon`) entre plataformas e runtimes.
- **Contrato de extensibilidade:** Cada callback fornecido pelo jogo deve depender apenas dos argumentos autorizados pelo seu contrato: `capture_context(view, input, dt)` lê a visão autorizada da chamada, a entrada original e a duração do passo para produzir contexto histórico limitado; `simulate(state, input, dt, context)` e o opcional `align(state, delta_seconds, context)` evoluem a cinemática apenas a partir do estado físico intermediário, da entrada, da duração do passo e do contexto capturado; e `set_movement_policy(fn)` (`fn(view, input)`) avalia a autorização ao vivo do comando usando a visão atual autorizada e a entrada corrente, sem participar da reaplicação histórica. Nenhum desses callbacks pode depender de `math.random()` global, relógios externos, `pairs(...)` não ordenado, estado mutável externo do mundo ou efeitos colaterais indevidos. Handlers legados ao vivo (`set_prediction_handler`) permanecem isentos e não reaplicáveis.
- **Verificação leve em CI:** Proteger essa fronteira com verificações automatizadas direcionadas em Lua 5.1 e LuaJIT: (a) confirmar que o estado global de `math.random()` permanece intacto após operações do SDK, e (b) reaplicar traços idênticos com relógio virtual exigindo igualdade exata em transições discretas, callbacks e ordem de colisão, além de tolerância `epsilon` limitada em posições contínuas.

## Alternativas Consideradas

- **Portar ponto fixo (`I16F16`) e sandbox Lua restrito para o SDK cliente:** Rejeitada porque a predição local não afeta a autoridade do servidor nem os hashes `.loci`, enquanto ponto fixo em Lua adiciona complexidade e atrito desnecessários para os jogos consumidores.
- **Deixar ordenação, relógios e RNG do simulador sem regra no cliente:** Rejeitada porque relógios de parede não monotônicos (`socket.gettime()`), tempo de CPU (`os.clock()`), chamadas a `math.random()` global e colisões com `pairs()` já geram bugs latentes e testes WAN instáveis.
- **Dividir cada regra em micro-ADRs ou em uma quarta especificação extensa:** Rejeitada porque as três faixas de reprodutibilidade e seis regras formam um único contrato transversal mais claro em uma única ADR concisa.

## Consequências

- **Positivo:** O estado global de `math.random()` dos jogos consumidores nunca é poluído pelo SDK; prazos tornam-se imunes a saltos de relógio/NTP; resolução de colisões, callbacks e testes tornam-se repetíveis em Lua 5.1 e LuaJIT.
- **Positivo:** A separação clara do determinismo em ponto fixo do servidor evita complexidade desnecessária no cliente preservando a autoridade do servidor.
- **Negativo / Compromissos:** Ordenar coleções antes de callbacks ou colisões adiciona pequeno custo `O(N log N)` na reconstrução de caches; os pontos existentes da `v0.6.9` que usam `socket.gettime()`, `os.clock()`, `math.random()` global e `pairs()` precisam ser migrados durante a implementação da Fase 7.

## Referências

- [ADR 0006 — Máquina de estados de sessão, sincronização e notificações](0006-maquina-de-estados-de-sessao-sincronizacao-e-notificacoes.md)
- [ADR 0007 — Identificadores exatos, reconciliação de movimento e modelo de predição](0007-identificadores-exatos-reconciliacao-de-movimento-e-modelo-de-predicao.md)
- [ADR 0008 — Validação WAN reutilizável e integridade de evidências](0008-validacao-wan-reutilizavel-e-integridade-de-evidencias.md)
- [Plano de entrega da Fase 7, Bloco 2](../../specs/phase7-block2-sdk-wan-plan.md)
- [`loci2d` ADR-0007 — Simulação determinística e ponto fixo](https://github.com/Loci2D/loci2d/blob/v0.7.1/docs/adr/pt/0007-simulacao-deterministica-e-ponto-fixo.md)
- [`loci2d` ADR-0014 — Scripting embutido Lua e command buffer](https://github.com/Loci2D/loci2d/blob/v0.7.1/docs/adr/pt/0014-scripting-embutido-lua-e-command-buffer.md)
