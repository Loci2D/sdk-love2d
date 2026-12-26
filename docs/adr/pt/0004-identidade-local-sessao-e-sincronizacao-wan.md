# ADR 0004 — Identidade local, sessão e sincronização WAN

**Proposta para discussão · Fase 7, Bloco 2 · 26/12/2026**

[English](../en/0004-local-identity-session-and-wan-sync.md) · [Plano e critérios K1–K8](../../specs/phase7-block2-sdk-wan-plan.md)

## Contexto e alcance

A [v0.7.1 do servidor](https://github.com/Loci2D/loci2d/releases/tag/v0.7.1) fornece `ServerResponse.entity_id` em `joined` e `resumed`. No SDK em `abffc6a`, [a busca pelo primeiro nome igual](../../../loci/init.lua#L478-L485) pode selecionar o avatar de outro jogador. [O transporte](../../../loci/network/transport.lua#L125-L167) usa a ausência do avatar para repetir o join. Assim, perder o primeiro snapshot após uma confirmação válida pode renovar o handshake e atrasar ainda mais a sincronização.

A [ADR-0022](https://github.com/Loci2D/loci2d/blob/v0.7.1/docs/adr/pt/0022-protocolo-unificado-v07-multi-sala-e-sincronizacao-wan.md) e o [plano B2-01, §§3–4](https://github.com/Loci2D/loci2d/blob/v0.7.1/docs/roadmap-specs/phase7-b2-01-authoritative-entity-id-plan.md#3-client-handoff-for-sdk-block-2) fixam o contrato. Esta proposta organiza as responsabilidades do SDK. Estende a [ADR-0001](0001-predicao-no-cliente-e-interpolacao-de-snapshots.md) na reconciliação e a [ADR-0002](0002-resiliencia-a-perda-de-pacotes-e-reconexao-automatica.md) nos temporizadores. Preserva a [ADR-0003](0003-confiabilidade-uplink-e-calibracao-horizonte-wifi.md) para retransmissão, parada e disponibilidade do jogador no callback. A integração do Arena pertence ao Bloco 3.

> **Estado da revisão.** As cinco decisões D1–D5 foram aprovadas individualmente. As revisões de R-01 a R-08 e de RF-01 a RF-02 foram incorporadas. A aprovação formal desta ADR e do plano de implementação está pendente. A referência continua sendo o SDK v0.6.9. As APIs descritas aqui são propostas.

## Como ler esta decisão

Esta ADR registra as escolhas arquiteturais e suas consequências. As especificações técnicas vinculadas definem as regras exatas, os limites iniciais e as matrizes de aceite de cada domínio. O [plano do Bloco 2](../../specs/phase7-block2-sdk-wan-plan.md#traceability) relaciona cada grupo de requisitos às entregas e aos testes. O [índice documental](../../README.pt-BR.md) distingue as propostas do SDK publicado.

## D1 — API pública e compatibilidade

**Opção B e política 2.** Preservar `connect(host, port, player_name, base_path, tick_rate, session_token)` e `resume(host, port, player_name, session_token, base_path, tick_rate)`, inclusive as diferentes posições do token. Adicionar `connect_with(options)` e `resume_with(options)`. Todos os caminhos capturam parâmetros imutáveis da operação antes do envio e compartilham a lógica de admissão. O primeiro resultado booleano indica o início local. O jogo só pode começar após confirmação assíncrona e aplicação de um estado completo utilizável.

Adotar `strict` como padrão. O servidor define a identidade por `ServerResponse.entity_id`. O jogo pode selecionar explicitamente `legacy` antes do envio. A resolução por nome exige um único jogador com o nome exato e só se aplica quando esse perfil carece de identidade autoritativa. Um homônimo não pode herdar o vínculo. Timeouts, campos ausentes e erros de esquema não podem flexibilizar a política do jogo.

Separar o convite de admissão da credencial opaca de sessão. Restringir cada credencial ao destino pretendido. Expor a sala confirmada por `get_room_id()`. O SDK controla a negociação de capacidades. Separar identidade, escopo de transporte e compressão opcional permite que uma conexão com escopo mantenha ACK de movimento e Pong mesmo com máscara zero.

Consultar [chamadas públicas](../../specs/session-lifecycle-spec.md#d1-public-api) e [classificação dos perfis](../../specs/session-lifecycle-spec.md#r-03-compatibility-profiles).

## D2 — Substituição e propriedade do transporte

**Opção B, variante B.1.** Manter uma única instância pública. Admitir um vínculo confirmado A e uma tentativa pendente B com até dois sockets. Uma reentrada no mesmo vínculo pode tomar emprestado o socket ativo. Uma admissão independente precisa de um candidato exclusivo, mesmo no mesmo destino. Isolar credenciais, temporizadores, filas, callbacks e gerações locais.

A continua jogável enquanto elegível até B receber uma confirmação plenamente validada. Transferir a autoridade atomicamente nesse instante. Materializar o mundo do novo jogador em seguida. Fechar A no início destruiria uma sessão utilizável se a substituição fosse rejeitada. Esperar até B ficar jogável exigiria dois mundos e não permitiria desfazer um rebind já aceito pelo servidor.

Preservar continuidade comprovada no mesmo endereço e reiniciar o estado obsoleto em nova época ou admissão independente. Uma falha após a promoção não restaura o vínculo anterior. Uma operação explícita do usuário tem prioridade sobre a recuperação automática. O socket compartilhado deve permanecer disponível enquanto a tentativa válida precisar dele.

Consultar [propriedade do transporte](../../specs/session-lifecycle-spec.md#d2-transport-ownership) e [máquina de estados](../../specs/session-lifecycle-spec.md#session-and-synchronization-model).

## D3 — Sincronização, recuperação e notificações

**Opção B.** Distinguir `DISCONNECTED`, `JOIN_PENDING`, `AWAITING_STATE` e `READY` por conexão. Usar apenas `my_entity_id` confundiria a ausência de um snapshot com a perda da conexão. Uma sessão confirmada pode trocar mensagens de controle enquanto o jogador permanece indisponível. Retornar `nil` em `get_my_entity()` até aplicar o estado com o jogador correto e concluir a inicialização de sequência quando necessária. Recuperar o progresso no mesmo vínculo não gera evento de reconexão.

Separar a atividade validada do transporte do progresso do mundo. Só a aplicação atômica de um novo snapshot válido faz o mundo avançar. Pongs podem sustentar a conexão enquanto a recuperação do mundo expira. Nunca repetir a admissão apenas pela ausência do jogador ou de um snapshot. Limitar a montagem de fragmentos, aplicar deltas apenas sobre uma referência utilizável e conservar a última geometria completa durante a substituição.

Usar prazos finitos independentes e um relógio monotônico comum. Após uma pausa, prevalece o menor prazo absoluto aplicável. Resolver empates exatos no vínculo pela tabela do RF-02. Um pacote processado no vencimento não pode reativar trabalho expirado. Resolver operações independentes separadamente e publicar o estado resultante antes dos callbacks elegíveis. Revalidar a propriedade após o retorno do código do jogo.

Emitir uma notificação por transição. Preservar rejeição de comando, perda de conexão e `on_reconnected`. Adicionar `on_connection_failed` com códigos terminais estáveis e contexto sanitizado. Uma retomada explícita exige continuidade comprovada para notificar reconexão. A recuperação automática pode restaurar a jogabilidade por nova admissão. A perda da resposta inicial não transforma o primeiro ingresso em reconexão.

Consultar [prazos e capacidade](../../specs/session-lifecycle-spec.md#d3-deadlines-and-capacity), [progresso do mundo](../../specs/session-lifecycle-spec.md#r-01-world-progress), [callbacks](../../specs/session-lifecycle-spec.md#r-04-notifications-and-failures) e [precedência temporal](../../specs/session-lifecycle-spec.md#rf-02-deadline-precedence).

## D4 — Identificadores exatos e reconciliação de movimento

**Opção B para as duas decisões.** Preservar valores `uint64` exatos na codificação, nas chaves, consultas, callbacks e ordenação. Manter identificadores pequenos seguros como números e expor os maiores como strings decimais canônicas. Converter tudo para número Lua poderia fundir identidades distintas. Expor o prefixo interno do adaptador protobuf acoplaria os jogos a uma biblioteca específica.

Um processo reiniciado pode herdar uma sequência de movimento que nunca enviou. Em retomada com escopo e continuidade incerta, usar um Pong correlacionado para fixar a referência temporal. Um snapshot posterior aplicado fornece o ACK de movimento para inicialização única. Em operação normal, somente ACKs de movimento validados retiram envios pendentes reais, inclusive comandos consumidos e recusados pela Lua. ACK de snapshot e correlação de Pong têm finalidades próprias.

Preservar a frequência de simulação local. Associar o comando aos intervalos realmente simulados e reaplicar a sequência posterior elegível sobre o estado autoritativo antes da suavização. Reenvios redundantes não acrescentam deslocamento. Uma sequência confirmada não permite inventar tempo simulado. Sessões sem escopo mantêm correção posicional sem fila dependente de ACK.

Preservar `set_prediction_handler(fn)` nas atualizações normais. Um handler pode consultar um mundo mutável ou disparar efeitos, portanto executá-lo novamente sobre uma cópia da entidade seria inseguro. Oferecer `set_prediction_model(model)` para simulação isolada e reproduzível com contexto capturado. O consumidor define a física do jogo. O SDK controla elegibilidade de rede, ACKs, histórico e publicação.

Separar a geração do modelo da operação e da época de protocolo. Preservar o histórico de rede nas trocas locais. Retomar quando a faixa de sequências afetada estiver coberta e o histórico posterior permanecer íntegro. Exigir uma fila vazia poderia suspender a predição indefinidamente durante movimento contínuo. Uma exceção do modelo isola a geração defeituosa até reativação explícita.

Limitar de forma independente o histórico de movimentos, os intervalos, os contextos retidos e o trabalho de reaplicação. Perder dados necessários cria uma lacuna de continuidade. Esgotar o processamento com histórico íntegro permite tentar novamente em uma atualização elegível posterior. Nenhum dos casos justifica publicação parcial ou reconexão forçada.

Consultar [identificadores exatos](../../specs/session-lifecycle-spec.md#d4-exact-identifiers), [reinício do processo](../../specs/session-lifecycle-spec.md#r-02-movement-sequence-initialization) e [predição, orçamentos e ciclo de vida do modelo](../../specs/prediction-reconciliation-spec.md).

## D5 — Aceite WAN reutilizável

**Opção B.** Separar a correção funcional e a integridade obrigatória das evidências dos limites empíricos de qualidade e das medições diagnósticas. Estabelecer a referência LAN em cargas comparáveis. Congelar métodos, perfis, limites e programação de falhas aprovados antes do aceite cego com seeds distintas. Preservar tentativas reprovadas e documentar a recalibração.

Manter um buffer circular limitado em produção e um coletor incremental independente para QA. Uma exportação circular pode omitir falhas iniciais. Recalcular os resultados a partir de evidências completas e ordenadas, preservando métricas indisponíveis e distinguindo `PASS`, `FAIL` e `INVALID`. Apenas `PASS` libera o aceite obrigatório.

Medir o erro anterior à suavização em unidades de mundo junto com a cobertura de predição elegível. Avaliar separadamente recuperação controlada, RTT de transporte, tetos de recursos e desempenho diagnóstico sob estresse. Exercitar os dois runtimes Lua e ambos os descritores. Exigir integração UDP real com o SDK extraído e o servidor publicado, incluindo RoomManager.

Manter executor, simulador, coletor e avaliador independentes do Arena. Um segundo cenário genérico de movimento exercita outra física e escala. Cada jogo pode calibrar suas metas de qualidade preservando as garantias funcionais comuns.

Consultar [grupos de aceite](../../specs/wan-validation-spec.md#d5-wan-acceptance), [integridade das evidências](../../specs/wan-validation-spec.md#r-05-evidence-integrity) e [regras de medição](../../specs/wan-validation-spec.md#r-06-measurement-protocol).

## Consequências e escopo

Consumidores de servidores antigos precisam optar pela compatibilidade explicitamente. O SDK mantém mais estado privado e precisa liberá-lo em substituições, falhas e desconexões. Jogos podem preservar as chamadas existentes e migrar a predição personalizada de forma independente. A compatibilidade de rede segue o contrato publicado do servidor. A reaplicação local de comandos preserva o servidor e o formato `.loci`.

O [escopo da revisão](../../specs/phase7-block2-sdk-wan-plan.md#review-boundary) mantém implementação, calibração e release pendentes. A migração do Arena, as rodadas nos dois mapas, a verificação dos replays e o playtest remoto pertencem ao Bloco 3.
