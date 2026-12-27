# ADR 0006: Máquina de Estados de Sessão, Sincronização e Notificações

[English](../en/0006-session-state-machine-synchronization-and-notifications.md)

## Status

- **Status:** Aceito (Fase 7, Bloco 2 — implementação pendente)
- **Data:** 2026-12-27 (base de decisão: 2026-12-26)
- **Emenda:** [ADR 0002](0002-resiliencia-a-perda-de-pacotes-e-reconexao-automatica.md)
- **Preserva:** [ADR 0003](0003-confiabilidade-uplink-e-calibracao-horizonte-wifi.md)
- **Relaciona-se com:** [ADR 0004](0004-api-publica-identidade-autoritativa-e-compatibilidade.md), [ADR 0005](0005-substituicao-de-sessao-em-duas-etapas-e-posse-do-transporte.md), [ADR 0007](0007-identificadores-exatos-reconciliacao-de-movimento-e-modelo-de-predicao.md), [ADR 0009](0009-fronteira-de-determinismo-e-reprodutibilidade-do-sdk.md)

## Contexto

No SDK `v0.6.9`, a disponibilidade da entidade do jogador controla tentativas repetidas de join, heartbeat e timeouts do watchdog. Assim, perder o primeiro snapshot após um handshake válido parece idêntico a perder a conexão, provocando joins repetidos que atrasam a sincronização. De modo semelhante, tráfego bruto renova a atividade antes da validação do payload, e os callbacks dependem de strings de status `resumed` em vez da intenção da operação.

Em cenários WAN com perda, reordenação e reinício de cliente, o SDK também precisa suspender o controle local inseguro sem perder a observação do mundo, notificar falhas por códigos estáveis em vez de texto livre e permitir que jogos que enviam apenas mudanças de direção detectem interrupções breves recuperadas dentro de um único `update(dt)`.

## Decisão

- **Estados explícitos por conexão:** Rastrear `DISCONNECTED`, `JOIN_PENDING`, `AWAITING_STATE` e `READY` independentemente por conexão. Retornar `nil` de `get_my_entity()` até que um snapshot completo válido contendo o jogador confirmado seja aplicado e qualquer inicialização de sequência exigida termine. Retornar de um atraso no mesmo vínculo nunca gera evento de reconexão.
- **Separar atividade de transporte de progresso do mundo:** Tráfego de controle validado (como respostas `Pong` correlacionadas) mantém o transporte ativo, enquanto apenas a aplicação atômica de um snapshot mais novo aplicável faz o mundo avançar. Nunca repetir admissão apenas por ausência de snapshots ou do jogador local. Aplicar montagem limitada de fragmentos, validar referências de delta com recuperação explícita por keyframe e preservar a última geometria completa de obstáculos durante substituições.
- **Suspensão de controle inseguro:** Quando uma contradição na sequência de movimento é confirmada, suspender o controle local antes de qualquer efeito de gameplay mantendo a observação do mundo e o tráfego de controle elegível ativos. Não emitir parada insegura usando a sequência comprometida.
- **Revisão opaca de entrada para continuidade:** Expor `get_input_revision()`, retornando `nil` sempre que o controle local estiver indisponível (inclusive na recuperação excepcional). Publicar a entidade e uma nova revisão atomicamente ao entrar em `READY` jogável, antes dos callbacks elegíveis. Ler a revisão não a consome, permitindo que jogos orientados a mudança reavaliem entradas mantidas mesmo quando suspensão e recuperação ocorrem na mesma atualização.
- **Prazos monotônicos independentes:** Controlar handshake, silêncio de transporte e sincronização do mundo com prazos finitos separados sobre um único relógio monotônico. Após uma pausa da aplicação, prevalece o menor prazo absoluto aplicável, empates são resolvidos de forma determinística e um pacote processado no vencimento não pode reativar trabalho expirado. Revalidar a posse após retornar de callbacks do jogo. Os limites locais independem das configurações de inatividade e carência do servidor.
- **Notificações determinísticas:** Emitir uma notificação por transição. Preservar rejeição de comando, perda de conexão e `on_reconnected`, e adicionar `on_connection_failed` com códigos terminais estáveis e contexto final sanitizado distinguindo substituições falhas de perda da sessão ativa. Retomada explícita dispara `on_reconnected` apenas com continuidade comprovada; recuperação automática dispara ao restaurar a jogabilidade (mesmo via nova admissão); perda da resposta inicial nunca transforma o primeiro ingresso em reconexão. A recuperação excepcional de sequência mantém finalidade interna própria e só emite `on_reconnected` se sobreviveu à perda real da conexão, indicando recuperação em curso por meio de `retrying`.

## Alternativas Consideradas

- **Derivar o estado de conexão de `my_entity_id ~= nil`:** Rejeitada porque confunde snapshots ausentes com conexões perdidas e provoca repetições desnecessárias de join.
- **Tratar qualquer pacote UDP ou `Pong` como progresso do mundo:** Rejeitada porque um canal de controle ativo poderia mascarar indefinidamente um estado de mundo travado ou ausente.
- **Reenviar automaticamente entradas de gameplay ou analisar erros em texto livre:** Rejeitada porque entradas em cache podem estar obsoletas após uma pausa ou recuperação, e interfaces localizadas não devem depender de mensagens textuais.

## Consequências

- **Positivo:** Confirmação de handshake, atividade de transporte, sincronização do mundo e controle de gameplay ganham fronteiras claras e recuperação limitada.
- **Positivo:** Jogos podem localizar mensagens de falha a partir de códigos estáveis e reamostrar entradas mantidas de forma confiável sem callbacks extras nem envios automáticos indevidos.
- **Negativo / Compromissos:** Jogos que enviam apenas mudanças de direção e ignoram `get_input_revision()` podem perder uma suspensão e recuperação contidas dentro de um único `update(dt)`.
- **Negativo / Compromissos:** Manter prazos separados, buffers de fragmentos e guardas de transição adiciona complexidade de estado interno que exige testes com tempo controlado.

## Referências

- [Especificação de ciclo de vida da sessão — Prazos e capacidade](../../specs/session-lifecycle-spec.md#d3-deadlines-and-capacity)
- [Especificação de ciclo de vida da sessão — Progresso do mundo](../../specs/session-lifecycle-spec.md#r-01-world-progress)
- [Especificação de ciclo de vida da sessão — Revisão de entrada](../../specs/session-lifecycle-spec.md#sl-02-input-revision)
- [Especificação de ciclo de vida da sessão — Notificações e falhas](../../specs/session-lifecycle-spec.md#r-04-notifications-and-failures)
- [Especificação de ciclo de vida da sessão — Precedência de prazos](../../specs/session-lifecycle-spec.md#rf-02-deadline-precedence)
- [Plano de entrega da Fase 7, Bloco 2](../../specs/phase7-block2-sdk-wan-plan.md)
