# ADR 0008: Validação WAN Reutilizável e Integridade de Evidências

[English](../en/0008-reusable-wan-validation-and-evidence-integrity.md)

## Status

- **Status:** Aceito (Fase 7, Bloco 2 — implementação pendente)
- **Data:** 2026-12-27 (base de decisão: 2026-12-26)
- **Emenda:** [ADR 0002](0002-resiliencia-a-perda-de-pacotes-e-reconexao-automatica.md), [ADR 0003](0003-confiabilidade-uplink-e-calibracao-horizonte-wifi.md) (isolamento do harness de teste)
- **Relaciona-se com:** [ADR 0004](0004-api-publica-identidade-autoritativa-e-compatibilidade.md), [ADR 0005](0005-substituicao-de-sessao-em-duas-etapas-e-posse-do-transporte.md), [ADR 0006](0006-maquina-de-estados-de-sessao-sincronizacao-e-notificacoes.md), [ADR 0007](0007-identificadores-exatos-reconciliacao-de-movimento-e-modelo-de-predicao.md), [ADR 0009](0009-fronteira-de-determinismo-e-reprodutibilidade-do-sdk.md)

## Contexto

Validar netcode WAN exige mais do que execuções pontuais contra um servidor local em loopback. Um buffer circular de telemetria pode descartar falhas iniciais, geradores aleatórios compartilhados permitem que lógica do jogo altere a simulação de perda de pacotes e asserções internas do próprio SDK podem concordar com decisões equivocadas do SDK.

Como o SDK é agnóstico de jogo e distribuído para múltiplos runtimes Lua e caminhos de descritor protobuf, o aceite também precisa de cargas reutilizáveis independentes de `loci-arena` para calibrar metas de qualidade de forma confiável antes do playtest.

## Decisão

- **Separar classes de evidência:** Distinguir correção funcional obrigatória e integridade de evidências de limites empíricos de qualidade e métricas diagnósticas. Estabelecer primeiro uma linha de base LAN compartilhada e então congelar métodos, perfis, limites e programações de falha aprovados antes do aceite cego com seeds distintas. Preservar tentativas reprovadas e documentar recalibrações.
- **Captura completa e ordenada:** Manter um buffer circular limitado em produção e um coletor incremental independente em QA. Recalcular vereditos a partir de evidências completas e ordenadas, mantendo métricas indisponíveis distintas de zero e classificando resultados como `PASS`, `FAIL` ou `INVALID`. Apenas `PASS` libera o aceite obrigatório.
- **Avaliador independente e simulação reproduzível:** Executar a verificação de QA em um processo Python separado qualificado com controles positivos e negativos (Python nunca é distribuído com o jogo). Aplicar programações direcionais congeladas de degradação de rede na fronteira de transmissão: usar tempo virtual para ordem exata e um proxy UDP real para roteamento e comportamentos sensíveis à origem. Manter o simulador de desenvolvimento separado e desativado durante validação externa.
- **Amostragem viável e cargas focadas:** Verificar a viabilidade da amostra conforme a cadência de replicação de cada cenário e avaliar episódios explícitos de recuperação de keyframe e geometria separadamente da recuperação natural e da restauração dependente de predição. Cobrir tanto um cenário padrão de 30 Hz quanto um modelo customizado de 60 Hz entre runtimes Lua e descritores contra o `loci2d v0.7.1` publicado. Exercitar todas as quatro máscaras de capacidade funcionalmente, reservando populações estatísticas completas para a máscara completa.
- **Vereditos imutáveis, identidade e reúso controlado:** Aplicar regras consistentes de execução e promoção localmente e na CI. Derivar identidades de experimento e candidato de forma canônica em um manifesto congelado e atribuir um novo identificador a cada tentativa de execução. Manter vereditos imutáveis e com escopo por episódio, rodada, população e suíte. Permitir reúso de evidência apenas após requalificação por impacto das ferramentas de QA; em suítes interrompidas externamente, retomar em uma nova execução vinculada reaproveitando apenas rodadas completas verificadas e reiniciando as incompletas do início.

## Alternativas Consideradas

- **Usar apenas a exportação CSV circular do SDK e asserções Lua:** Rejeitada porque o descarte circular pode ocultar falhas iniciais e asserções autorreportadas podem não detectar decisões erradas do cliente.
- **Compartilhar RNG ou lógica de degradação entre jogo e simulador:** Rejeitada porque chamadas do jogo podem perturbar as programações de falha e filas locais podem descartar pacotes antes da transmissão.
- **Executar baterias estatísticas completas em toda máscara ou sobrescrever falhas:** Rejeitada porque quadruplicar todas as cargas aumenta o custo sem cobertura proporcional e mutar resultados anteriores destrói a auditabilidade.

## Consequências

- **Positivo:** Os resultados de aceite permanecem reproduzíveis, agnósticos de jogo e livres de viés de autoconfirmação, mantendo o ferramental de QA fora do pacote distribuído do SDK.
- **Positivo:** Separar correção funcional, metas estatísticas e diagnósticos expõe regressões (como suspender predição para melhorar percentis de erro) sem distorcer medições.
- **Negativo / Compromissos:** Construir e manter avaliador independente, simulador direcional e manifesto congelado exige esforço inicial de engenharia de QA além da implementação principal do SDK.

## Referências

- [Especificação de validação WAN e telemetria](../../specs/wan-validation-spec.md)
- [Especificação de validação WAN — Grupos de aceite](../../specs/wan-validation-spec.md#d5-wan-acceptance)
- [Especificação de validação WAN — Integridade de evidências](../../specs/wan-validation-spec.md#r-05-evidence-integrity)
- [Especificação de validação WAN — Protocolo de medição](../../specs/wan-validation-spec.md#r-06-measurement-protocol)
- [Plano de entrega da Fase 7, Bloco 2](../../specs/phase7-block2-sdk-wan-plan.md)

## Emenda — Capacidade e Deduplicação do Buffer de Produção (`#45` / Card `#174`)
- O buffer circular de produção foi elevado de `7.200` para **`18.000` linhas** por padrão (10 min a 30 Hz / 5 min a 60 Hz), com alocação sob demanda e reuso no wrap-around FIFO, permanecendo configurável via `max_csv_rows` / `set_max_csv_rows(n)`.
- O exportador rastreia `csv_dirty` (limpo somente após gravação concluída com sucesso em `io.open`/`write`/`flush`/`close` ou `love.filesystem.write`). `loci.quit()` com `auto_export_csv_on_quit = true` exporta apenas quando há amostras não exportadas (`has_unexported_csv()`), evitando CSVs duplicados ao voltar ao menu e fechar o cliente; exportações manuais (`F4` / `export_network_stats_csv`) preservam o buffer até nova partida limpa (`initial`), mantendo o histórico intacto em reconexões.

## Emenda — Eventos de Queda, Reconexão e Tempo sem Snapshots (`#46` / Card `#175`)
- `NetworkStats` registra um buffer circular FIFO limitado (`max_connection_events`, padrão `256`) com eventos sanitizados de ciclo de vida: `loss_detected`, `recovery_started`, `playable_restored` e `terminal_failure` — sem credenciais, tokens ou texto bruto do servidor.
- Em retomadas e falhas terminais, o registro distingue explicitamente `snapshot_gap_ms` (duração total sem snapshots desde o último snapshot pré-queda) de `recovery_ms` (duração da recuperação após detecção da perda), preservando `same_entity`, `last_server_tick` e `resumed_server_tick`.
- O CSV principal mantém exatamente o esquema atual de 7 colunas e a semântica das métricas existentes. Quando há eventos registrados, `export_csv` grava automaticamente o sidecar `<base>_events.csv` (mantendo o estado dirty ativo se a escrita falhar); `export_events_csv(filepath)` / `loci.export_network_events_csv(filepath)` permitem exportação explícita mesmo em sessões estáveis (cabeçalho com 0 linhas).
