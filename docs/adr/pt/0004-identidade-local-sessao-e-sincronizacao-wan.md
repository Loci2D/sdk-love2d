# ADR 0004 — Identidade local, sessão e sincronização WAN

**Proposta para discussão · Fase 7, Bloco 2 · 26/12/2026**

[English](../en/0004-local-identity-session-and-wan-sync.md) · [Plano e critérios K1–K8](../../specs/phase7-block2-sdk-wan-plan.md)

## Contexto e alcance

A [v0.7.1 do servidor](https://github.com/Loci2D/loci2d/releases/tag/v0.7.1) fornece `ServerResponse.entity_id` em `joined` e `resumed`. No SDK em `abffc6a`, [a busca pelo primeiro nome igual](../../../loci/init.lua#L478-L485) pode selecionar o avatar de outro jogador. [O transporte](../../../loci/network/transport.lua#L125-L167) usa a ausência do avatar para repetir o join. Assim, perder o primeiro snapshot após uma confirmação válida pode renovar o handshake e atrasar ainda mais a sincronização.

A [ADR-0022](https://github.com/Loci2D/loci2d/blob/v0.7.1/docs/adr/pt/0022-protocolo-unificado-v07-multi-sala-e-sincronizacao-wan.md) e o [plano B2-01, §§3–4](https://github.com/Loci2D/loci2d/blob/v0.7.1/docs/roadmap-specs/phase7-b2-01-authoritative-entity-id-plan.md#3-client-handoff-for-sdk-block-2) fixam o contrato. Esta proposta organiza as responsabilidades do SDK. Estende a [ADR-0001](0001-predicao-no-cliente-e-interpolacao-de-snapshots.md) na reconciliação e a [ADR-0002](0002-resiliencia-a-perda-de-pacotes-e-reconexao-automatica.md) nos temporizadores. Preserva a [ADR-0003](0003-confiabilidade-uplink-e-calibracao-horizonte-wifi.md) para retransmissão, parada e disponibilidade do jogador no callback. A integração do Arena pertence ao Bloco 3.

## Decisão 1 aprovada — API pública e compatibilidade

**Opção B e política 2.** O SDK mantém as assinaturas posicionais e oferece funções por tabela. O padrão é estrito nas quatro entradas. Uma chamada existente continua válida em Lua, mas o novo SDK exige opção explícita para servidores sem identidade autoritativa. A decisão aprova o contrato abaixo.

1. **Uma única operação interna.** Preservar `connect(host, port, player_name, base_path, tick_rate, session_token)` e `resume(host, port, player_name, session_token, base_path, tick_rate)`. Adicionar `connect_with(options)` e `resume_with(options)`. Normalizar as quatro entradas antes do mesmo fluxo de admissão e retomada, sem duplicar a lógica de handshake.
2. **Configuração por operação.** A tabela aceita `host`, `port`, `player_name`, `base_path`, `tick_rate`, `room_id`, `access_token`, `session_token` e `compatibility`. Validar e copiar os valores antes de enviar. A escolha vale para todos os reenvios da operação. Alterações posteriores na tabela do jogo não afetam uma tentativa em andamento. O padrão de nova admissão é o alias `0`. Na retomada de um vínculo conhecido, usar sua sala resolvida.
3. **Destino e credenciais.** `access_token` é o convite de admissão. `session_token` é a credencial opaca de continuidade. Não trocar seus papéis, registrar segredos ou herdá-los implicitamente entre servidores, portas ou salas. `get_room_id()` é uma consulta somente leitura da sala efetivamente confirmada, com `nil` sem sala conhecida. Uma tentativa não substitui o valor confirmado. O Arena deverá guardar o token de sessão junto a host, porta e sala resolvida, inclusive após entrada pelo alias.
4. **Resultado local.** Nas quatro funções, o primeiro retorno booleano informa se foi possível iniciar a operação. `false` pode vir acompanhado de um segundo retorno com código local. `true` ainda exige confirmação assíncrona e estado completo para jogar.
5. **Falha assíncrona.** Adotar `on_connection_failed(code, reason, context)` para falhas terminais, com os nove códigos e o contexto opcional do R-04. Preservar os callbacks existentes e distinguir rejeição de gameplay, perda de transporte e falha da tentativa.
6. **Compatibilidade deliberada.** `compatibility = "strict"` exige identidade autoritativa. `"legacy"` é uma opção explícita, inicialmente com capacidades zero. Não mudar de política por timeout, campo ausente ou falha de carregamento do schema. As regras de identificação abaixo valem para ambas as APIs.
7. **Capacidades sob controle do SDK.** O jogo escolhe a política. O SDK anuncia apenas recursos já validados, sem expor a máscara como parâmetro público. No modo moderno completo, habilitar obstáculos versionados e deltas. É possível testar a identidade estrita com máscara zero.
8. **Migração verificável.** Executar a [matriz da decisão 1](../../specs/phase7-block2-sdk-wan-plan.md#decision-1-acceptance-matrix) com as duas formas de chamada e o pacote distribuído. Documentar a migração dos consumidores v0.6.x e a incompatibilidade explícita com servidores antigos no modo padrão.

A tabela por operação evita novos argumentos posicionais e configuração global de credenciais. Funções distintas preservam a forma de chamada existente sem sobrecarregar o primeiro argumento. Uma resposta incompleta jamais seleciona a compatibilidade automaticamente.

## Decisão 2 aprovada — Substituição de sessão e transporte UDP

**Opção B e B.1.** Manter o singleton público e separar a sessão ativa A da tentativa B. O SDK transfere a autoridade local para B quando valida integralmente o handshake. O primeiro estado completo determina quando B pode jogar. Aguardar esse estado para trocar de sessão exigiria dois mundos e ainda não garantiria reversão de um rebind remoto.

| Operação | Transporte |
|---|---|
| Primeira conexão | Abrir um socket para a tentativa. |
| Reenvio da mesma tentativa | Manter o socket e a finalidade. Usar sequência distinta. |
| Reentrada intencional na sessão ativa | Reutilizar o socket saudável do mesmo vínculo. |
| Recuperação desse vínculo após perda | Reutilizar quando viável ou fazer rebind controlado se for necessário mudar de socket. |
| Outra sala, servidor ou porta, ou nova admissão independente na mesma sala | Usar socket candidato exclusivo. Respeitar convite e capacidade, sem pressupor que a vaga de A já foi liberada. |

Comparar destino, sala resolvida, vínculo e finalidade. Mesmo IP e porta não demonstram continuidade. Na [v0.7.1](https://github.com/Loci2D/loci2d/blob/v0.7.1/src/world/instance.rs#L1275-L1390), um join pelo mesmo endereço pode retomar a sessão existente. Um token ativo em outro endereço pode transferi-la antes da chegada da resposta. Um timeout local não prova que A continua válida no servidor.

1. **Limites.** Permitir uma sessão pública, uma tentativa pendente e no máximo dois sockets. Uma nova tentativa substitui a pendente anterior de forma controlada. Liberar os recursos exclusivos da tentativa anterior antes de abrir outro candidato.
2. **Geração interna.** Associar operação, transporte, sequências, timers, filas simuladas de entrada e saída, credenciais e callbacks à geração correspondente. Invalidar trabalho obsoleto. Continuar verificando os campos do protocolo, inclusive em socket compartilhado. A geração é local.
3. **Propriedade.** Uma tentativa pode tomar emprestado o socket de A ou possuir o seu. Rejeição, timeout e cancelamento liberam somente recursos do candidato. A confirmação mantém o socket compartilhado ou transfere a propriedade do exclusivo. Se A expirar e B ainda precisar do socket emprestado, aplicar RF-02.4 antes do fechamento. Um `disconnect()` explícito invalida ambas as operações e fecha cada socket uma vez.
4. **Progresso independente.** Enquanto B aguarda confirmação, A mantém os getters, estado, heartbeat, watchdog, ACKs, predição, reconciliação e comandos elegíveis. Dar tempo de processamento limitado e justo a cada transporte. Tráfego de B não renova A. A perda real de A é um evento separado. A preparação do schema de B não pode alterar o descritor em uso por A.
5. **Troca atômica.** Validar B antes de publicar conjuntamente transporte, destino, sala, época, identidade, credencial, política e estado. Retirar a tentativa, aplicar as regras de continuidade abaixo e entrar em `AWAITING_STATE`. Não expor combinações de A e B aos getters ou callbacks. Se a sincronização falhar, recuperar B dentro dos limites ou encerrá-la, sem restauração automática de A.
6. **Encerramento da anterior.** Para vínculos independentes, guardar o escopo anterior e tentar enviar um único `DisconnectIntent` por A antes de fechar seu socket, sem bloquear a troca. Nunca desconectar o próprio vínculo retomado ou transferido, nem enviar encerramento especulativo de uma tentativa sem confirmação.
7. **Reentrada e prioridade.** A ação explícita do jogo prevalece sobre recuperação automática anterior. Após chamar código do consumidor, conferir novamente geração, transporte e autoridade antes de continuar. Uma falha de A não pode iniciar recuperação automática que substitua uma tentativa explícita B.
8. **Evidência.** Cobrir os 14 casos da [matriz de substituição](../../specs/phase7-block2-sdk-wan-plan.md#decision-2-acceptance-matrix) com tempo e entrega controlados. Repetir em UDP real os casos que dependem do endereço de origem e do comportamento do servidor.

## Decisão 3 aprovada — Prazos, retransmissões e memória

**Opção B · B2-03.** Separar os prazos de admissão, transporte, sincronização e reparo. Estes são os valores iniciais aprovados para o MVP. A decisão 5 define como medir e calibrar esses valores. Os prazos locais independem do timeout e da carência configurados pelo operador do servidor.

| Operação | Prazo | Máximo de envios, incluindo o primeiro |
|---|---:|---:|
| Admissão inicial | 4 s | 5 |
| Retomada explícita | 4 s | 5 |
| Reconexão automática após detectar perda | 8 s | 9 |
| Sincronização a cada entrada em `AWAITING_STATE` | 5 s | — |
| Watchdog desde a confirmação ou última atividade válida | 4 s | — |
| Reparo de keyframe | 5 s | 6 |
| Reparo de obstáculos | 5 s | 6 |
| Montagem de um snapshot desde o primeiro fragmento | 500 ms | — |

| Tráfego periódico | Valor inicial |
|---|---:|
| Heartbeat com deltas | 150 ms |
| Intervalo máximo de ACK em repouso com atualizações regulares | 200 ms |
| Heartbeat legado | 400 ms |
| Intervalo mínimo entre pedidos do mesmo reparo | 250 ms |
| Keepalive de movimento preservado | 100 ms |
| Horizonte de predição preservado | 500 ms |

| Recurso | Teto |
|---|---:|
| Sockets simultâneos no SDK | 2 |
| Ticks em montagem simultânea | 2 |
| Fragmentos por tick | 64 |
| Payload lógico por tick | 72.192 bytes |
| Versões de obstáculos em montagem | 1 |
| Chunks por versão em montagem | 256 |
| Payload pendente de obstáculos | 300 KiB |
| Pings aguardando correlação | 32 |

Os limites de snapshots seguem o contrato do servidor. Os tetos de obstáculos e pings são locais ao SDK. Medir também a memória real das tabelas e dos objetos Lua. A geometria completa em uso fica separada da montagem pendente.

1. **Relógio.** Usar tempo monotônico injetável e a fronteira estrita de processamento do RF-02. Após pausa, avaliar os prazos absolutos já vencidos antes de reagendar, sem rajada de envios atrasados.
2. **Tentativas.** Enviar imediatamente, depois aguardar 250 ms, 500 ms e então 1 s entre envios de admissão ou retomada, inclusive automática. Parar ao atingir qualquer limite, sem enviar no vencimento. Preservar a finalidade, trocar a sequência por envio e cancelar os reenvios na confirmação ou rejeição terminal.
3. **Transporte.** Iniciar heartbeat e watchdog na confirmação. Somente tráfego válido do vínculo correspondente renova atividade. Manter os relógios de A e B independentes conforme a decisão 2.
4. **Sincronização.** Pongs, montagens parciais e estados sem o jogador não prorrogam a espera. Suspender gameplay e retransmissões de movimento. Distinguir perda de transporte de `sync_timeout` pelo primeiro prazo aplicável e pelo desempate do RF-02. Não reabrir indefinidamente a recuperação automática nem emitir novo join por falta de estado.
5. **Keyframes.** Sem referência utilizável, solicitar `request_keyframe = true` de imediato. Espaçar os pedidos seguintes com backoff, respeitar os dois limites do reparo e parar ao recuperar. ACK zero sozinho preserva a referência do servidor. O reparo não estende o prazo de sincronização.
6. **Obstáculos.** Recuperar a versão ausente ou as partes faltantes em pedidos que caibam nos datagramas. Respeitar limites próprios de tempo, tráfego e memória. Preservar a última geometria completa e sinalizar esgotamento ou excesso de capacidade sem publicar dados parciais.
7. **Trabalho por atualização.** Limitar pacotes, bytes e filas pendentes, inclusive simuladas. Garantir progresso dos dois sockets, dos temporizadores e dos ACKs. Descartar trabalho de gerações encerradas.
8. **Evidência e migração.** Executar a [matriz temporal](../../specs/phase7-block2-sdk-wan-plan.md#decision-3-acceptance-matrix) nos limites e sob perda, reordenação e pausas. Medir envios e picos de memória. No Bloco 3, migrar o Arena do cancelamento aos 6 s para falha assíncrona e disponibilidade do jogador, com proteção de 10 s na conexão inicial. Admissão e sincronização consecutivas podem consumir até 9 s.

## Decisão 4 aprovada — Identificadores e reconciliação de movimento

**4.1 · Opção B.** Usar representação híbrida exata. Na API pública, expor cada identificador como `number` entre `0` e `2^53 − 1` e como string decimal canônica entre `2^53` e `2^64 − 1`. Aplicar a mesma regra às chaves, entidades, getters e callbacks. Isso preserva o uso numérico atual para IDs pequenos. O prefixo `#` pertence ao adaptador protobuf.

**4.2 · Opção B.** Manter até **256 movimentos pendentes** por vínculo, com idade máxima de **2 s**. Preservar o horizonte de predição de **500 ms** e a suavização residual da ADR-0001. A retenção permite interpretar confirmações tardias mesmo quando a extrapolação já parou. Após perda de continuidade, exigir estado autoritativo e ACK coerente antes de reativar a predição.

1. **Adaptador exato.** Centralizar validação, normalização, igualdade, ordenação numérica, incremento e codificação de `uint64`. Rejeitar números Lua inseguros, frações, valores negativos e estouro. Validar a faixa decimal antes de converter. Normalizar cada valor para uma única chave. Evitar `tonumber` sobre valores grandes, ordenação lexicográfica simples e incremento com perda de precisão.
2. **Protobuf isolado.** Usar `int64_as_string` no contexto do SDK nos caminhos `.proto` e `.pb`. A biblioteca pode devolver `number` até `2^32 − 1` e texto com `#` acima disso. Adaptar nos dois sentidos, usando o prefixo para codificar texto grande com exatidão. Preservar o contexto de A durante B e as opções de outros consumidores.
3. **Cobertura.** Tratar IDs de entidade e sala, sequências, ticks, referências de delta, timestamps, ACKs e correlação de Pong. Manter `session_epoch` e versões de obstáculos como `uint32`, com as regras próprias de comparação de cada campo.
4. **ACK de movimento.** Somente `ack_movement_sequence_id` de um snapshot válido aplicado atomicamente pode retirar movimentos. Exigir concordância dos fragmentos. Manter separados o ACK de snapshot, a resposta de admissão e a telemetria.
5. **Continuidade.** Aceitar avanço somente no vínculo, sala e época atuais, até o movimento efetivamente enviado. ACK repetido é idempotente. ACK regressivo, futuro ou fora de escopo não altera o histórico. Preservar a sequência e a continuidade no rejoin ativo pelo mesmo endereço. Reiniciar histórico, ACKs e lacunas na retomada em carência, rebind ou nova admissão.
6. **Reaplicação.** Associar `MoveIntent` e `MoveToPositionIntent` aos intervalos realmente simulados. Partir da posição autoritativa, retirar movimentos cobertos pelo ACK, inclusive recusados pela Lua, e reaplicar apenas intervalos posteriores elegíveis nas modalidades que admitem reaplicação conforme o R-07. Keepalives e paradas redundantes da ADR-0003 não multiplicam deslocamento. Suavizar somente o erro residual.
7. **Perda de continuidade.** Se a inclusão exceder 256 entradas ou a idade exceder 2 s, registrar a maior sequência descartada ainda sem confirmação. Atualizar esse limite em descartes posteriores. Suspender predição, preservar a sessão e apresentar o estado autoritativo. Exigir ACK que cubra toda a lacuna em um estado aplicável e histórico posterior íntegro. Um keyframe isolado não prova consumo de comandos. Evitar reconexão por saturação.
8. **Evidência.** Executar a [matriz de precisão e reconciliação](../../specs/phase7-block2-sdk-wan-plan.md#decision-4-acceptance-matrix) no Lua 5.1 e LuaJIT com ambos os descritores. Medir ocupação, idade, correções e tempo sem predição. No Bloco 3, auditar conversões numéricas de IDs e chaves persistidas pelo Arena.

## Decisão 5 aprovada — Aceite e calibração WAN

**Opção B.** A correção funcional e os limites contratuais valem desde o início. Os valores empíricos abaixo são pontos de partida aprovados para calibração. Congelar critérios, metodologia e limites antes do aceite final, com evidência e aprovação para qualquer mudança. A [matriz do Bloco 2](../../specs/phase7-block2-sdk-wan-plan.md#decision-5-acceptance-matrix) define a entrega.

**G1 · Correção funcional.** Exigir 100% de aprovação na suíte existente e em K1–K8. Tolerância zero para identificação incorreta, mistura de salas ou épocas, publicação parcial de snapshots, regressão de tick ou ACK, callbacks indevidos ou duplicados, reaplicação de movimentos consumidos, exposição de credenciais, erros de execução e violações dos limites das decisões 2–4.

**G2 · Rede e G3 · Reconciliação.** O RTT é de ida e volta. Dividir o atraso nominal igualmente entre os sentidos. Aplicar jitter, perda e reordenação por direção. Registrar o RTT observado. O estresse inclui rajadas de perda e interrupções controladas de 6,2 s.

| Perfil | RTT (ms) | Jitter (ms) | Perda | Reordenação | P95 (world_units) | P99 (world_units) | Máximo (world_units) | Correções abruptas indevidas |
|---|---:|---:|---:|---:|---:|---:|---:|---:|
| Controle LAN | 0 | 0 | 0% | 0% | ≤ 2 | ≤ 4 | ≤ 10 | 0 |
| WAN leve | 80 | ±5 | 1% | 1% | ≤ 4 | ≤ 8 | ≤ 20 | 0 |
| WAN nominal | 100 | ±15 | 3% | 2% | ≤ 6 | ≤ 12 | ≤ 30 | 0 |
| WAN adversa | 120 | ±25 | 5% | 5% | ≤ 9 | ≤ 18 | ≤ 45 | 0 |
| Estresse | 180 | ±45 | 12% | 5% | Diagnóstico | Diagnóstico | Diagnóstico | Diagnóstico |

No cenário de referência com movimento convencional a 3 unidades de mundo por tick e 30 Hz, medir a distância entre a previsão anterior e a posição autoritativa com reaplicação dos intervalos elegíveis no mesmo instante, antes da suavização. Separar teleporte, respawn, knockback e outros deslocamentos impostos. No estresse, manter obrigatórias a correção funcional e a recuperação.

**G4 · Recuperação e telemetria.** Exigir erro absoluto de RTT ≤ 1 ms com relógio simulado determinístico e zero amostras de fontes indevidas. Avaliar UDP real separadamente. Com deltas e atualizações regulares, limitar o intervalo de ACK em repouso a 200 ms. Manter interpolação adaptativa WAN entre 66 e 120 ms. Após perda isolada, buscar P95 ≤ 1 s para keyframe e ≤ 1,5 s para obstáculos. Respeitar os 5 s de cada reparo da decisão 3. Exigir recuperação completa em 100% dos casos recuperáveis controlados, falha limitada na indisponibilidade persistente e nenhum crescimento indefinido de filas ou históricos.

**G5 · Execução.** Repetições e duração simulada por perfil e configuração.

| Suíte | Repetições | Duração por execução | Uso |
|---|---:|---:|---|
| Smoke | 3 | 30 s | CI de desenvolvimento |
| Completa | 20 | 120 s | Obrigatória para merge da implementação |
| Estendida | 50 | 300 s | Calibração e preparação da release |

1. **Referência LAN.** Comparar a v0.6.9 e a candidata em cenários compatíveis. Registrar comportamento e custo.
2. **Método.** Fixar fórmulas, unidades, coleta, aquecimento, denominadores e exclusões justificadas. Avaliar percentis por cenário e execução.
3. **Reprodução.** Registrar seeds e a programação efetiva de falhas por direção, incluindo duplicação e rajadas. Reproduzir em Lua 5.1 e LuaJIT.
4. **Calibração.** Separar seeds de calibração e aceite. Aprovar e congelar alterações antes de avaliar o conjunto final.
5. **Distribuição.** Verificar pacote extraído, ambos os descritores, servidor publicado v0.7.1, UDP real e RoomManager.
6. **Recursos.** Medir memória Lua, filas, montagens, inputs, sockets e tempo por atualização. Calibrar os limites iniciais de pacotes e bytes do R-06 sob saturação prolongada.
7. **Evidência.** Entregar os quatro artefatos do R-05 em Markdown, JSON e CSV com versões, commits, parâmetros, seeds, percentis e falhas, sem credenciais.
8. **Escopo.** O aceite habilita a integração ao Arena. A Rodada 3 nos dois mapas, a verificação de replays e o playtest remoto pertencem ao Bloco 3.

## Revisão consolidada R-01 — Progresso dos snapshots após `READY`

**Opção B aprovada.** Reutilizar os quatro estados. O motivo privado de `AWAITING_STATE` é independente da finalidade da operação e não cria API pública.

| Motivo | Entrada |
|---|---|
| `INITIAL_SYNC` | Confirmação da admissão ou retomada, inclusive automática. |
| `PLAYER_MISSING` | Um estado válido aplicado após `READY` já não contém o jogador confirmado. |
| `STATE_STALLED` | A sessão em `READY` atinge o limite de tempo sem progresso do mundo. |

1. **Progresso por vínculo.** Usar o relógio monotônico do último snapshot novo, válido e aplicado atomicamente, inclusive delta utilizável. Pongs, respostas, chunks de obstáculos, fragmentos incompletos, duplicatas e ticks antigos não o renovam. Separar esse relógio da atividade do transporte.
2. **Espera limitada.** Preservar o vínculo e manter o ID do jogador privado durante a espera, com `get_my_entity() == nil`. Suspender predição, comandos de jogo e retransmissões. Continuar heartbeat, ACK do último tick aplicável e controle de recuperação. Nunca repetir join apenas por falta de progresso.
3. **Escalonamento.** A 30 Hz, entrar em `AWAITING_STATE` por `STATE_STALLED` aos **500 ms** sem progresso. Com deltas habilitados e referência ainda utilizável, pedir keyframe se a interrupção atingir **1 s desde o último estado aplicado**. Sem referência utilizável, pedir imediatamente conforme D3.5. Sem essa capacidade, aguardar snapshot completo sob o mesmo prazo. Calibrar os limiares para a frequência efetiva da sala.
4. **Prazos absolutos.** Manter os 5 s desde a entrada em espera, os 4 s de silêncio do transporte e o orçamento independente de reparo de 6 envios em até 5 s, com backoff e intervalo mínimo de 250 ms. Uma mudança de motivo ou pedido adicional não reinicia prazos nem contadores. Esgotar envios impede novos pedidos. Observar o primeiro prazo aplicável a vencer, inclusive após pausa, sem rajadas. Se a sincronização prevalecer conforme o RF-02, encerrar o vínculo com `sync_timeout`.
5. **Continuidade.** Preservar sala, época, token, identidade confirmada, proteção contra ticks antigos, referência ainda válida e histórico elegível. Voltar a `READY` somente com estado novo aplicado e o jogador correto. Aceitar delta cumulativo válido ou keyframe. Cancelar reparos atendidos. Manter a predição suspensa se persistir lacuna da decisão 4.
6. **Parada antes da espera.** Somente na transição por `STATE_STALLED`, invalidar movimentos antigos ainda enfileirados e, com vínculo válido e direção ativa, tentar uma parada direcional com sequência nova antes de sair de `READY`. Contabilizar o envio no histórico. A entrega é de melhor esforço. Não enviar redundâncias na espera nem restaurar direção obsoleta. O consumidor deve ressincronizar a entrada atual quando necessário. Respeitar a semântica própria do movimento por destino.
7. **Eventos e prioridade.** Recuperar o mesmo vínculo não dispara `on_reconnected`. Se o transporte expirar primeiro ou prevalecer em empate exato conforme o RF-02, encerrar o prazo anterior e aplicar a recuperação automática elegível, preservando a prioridade de uma tentativa explícita. Comunicar falha terminal uma única vez. Aplicar a matriz de callbacks do R-04.
8. **Evidência.** Executar a [matriz R-01 do SDK](../../specs/phase7-block2-sdk-wan-plan.md#sdk-review-r-01-acceptance-matrix). Medir tempo sem progresso e em espera, pedidos e paradas efetivamente enviados, callbacks e retorno da jogabilidade.

## Revisão consolidada R-02 — Sequência de movimento após reinício

**Opção B e B.2 aprovadas.** Na [v0.7.1](https://github.com/Loci2D/loci2d/blob/v0.7.1/tests/move_sequence_ordering_test.rs#L535-L595), a reentrada ativa pelo mesmo endereço preserva a sequência inclusive sem token, quando admitida. Um processo novo pode desconhecer essa sequência. Inicializar o contador dentro de `AWAITING_STATE` usando o ACK de um estado posterior a um Pong correlacionado. Preservar as quatro fases, os motivos de espera do R-01 e a API existentes. Dispensar persistência do contador e alterações no servidor.

1. **Contadores distintos.** Separar o maior número já alocado para qualquer intent, o último movimento efetivamente enviado neste contexto e o último ACK de movimento confirmado. Guardar a referência herdada separadamente dos movimentos locais. Não fabricar comandos, confirmações de envios locais ou histórico do processo anterior.
2. **Elegibilidade.** Armar uma única inicialização por vínculo moderno com `resumed` validado e sem referência local confiável. Incluir reinício, reentrada sem token e retry após perda da primeira resposta quando houver incerteza. Preservar `INITIAL`, `EXPLICIT_RESUME` ou `AUTO_RECONNECT` e suas regras de callback. Um `joined` fresco segue o fluxo normal. Preservar o contador conhecido na mesma época e no reparo R-01. Havendo troca de época comprovada, limpar o histórico específico e seguir o reset normal. O caso sem suporte a ACK pertence ao R-03.
3. **Referência temporal fixa.** Após a confirmação, enviar Ping novo. Validar origem, vínculo, sala, época, sequência e timestamp ecoados. Fixar o `server_tick` do primeiro Pong elegível, inclusive zero. Pongs posteriores não deslocam o limite. Exigir estado completo, aplicável, com o jogador correto e tick **estritamente maior** que essa referência. Só o ACK do snapshot aplicado atomicamente fornece a sequência de movimento.
4. **Aritmética exata.** Antes do próximo envio, estabelecer o contador como o maior entre o valor já alocado e o ACK autoritativo. Aceitar ACK zero conforme o protocolo. Incrementar com o adaptador da decisão 4. Ao esgotar `uint64`, impedir envio sem sucessor válido e sinalizar a falha sem voltar a zero.
5. **Publicação.** Manter controle e heartbeat durante a espera. Bloquear gameplay, retransmissões, predição, exposição do jogador e callbacks de retomada até concluir a inicialização. Publicar o estado e o contador antes de `READY` e dos callbacks elegíveis. Manter o watchdog de 4 s de silêncio. Um Pong válido renova a atividade de transporte. Nem ele nem um estado intermediário prorrogam os 5 s de sincronização.
6. **Fechamento da exceção.** Consumir a autorização uma única vez. A exceção ajusta somente a alocação inicial. Na operação normal continuam valendo D4.4 e D4.5, inclusive contra ACK futuro, regressivo, duplicado ou de outro vínculo. Invalidar trabalho pendente em cancelamento, substituição ou mudança de época.
7. **Inconsistência tardia.** Um movimento antigo ainda pode chegar ao servidor após a referência temporal. Diante de evidência persistente em estados válidos e sucessivos, suspender movimentos incompatíveis e sinalizar a inconsistência. Permitir recuperação excepcional limitada por rebind com credencial válida e nova época confirmada quando viável. Preservar a prioridade de uma tentativa explícita, os limites das decisões 2 e 3 e a proteção contra ciclos. Sem recuperação segura, comunicar falha observável. ACK isolado não autoriza realinhar o contador em operação normal.
8. **Evidência.** Executar a [matriz R-02 do SDK](../../specs/phase7-block2-sdk-wan-plan.md#sdk-review-r-02-acceptance-matrix), incluindo UDP real para reuso de endereço, rebind e carência. Verificar o primeiro movimento efetivamente consumido, a contagem de callbacks e o estado consultável dentro deles.

## Revisão consolidada R-03 — Compatibilidade e reconciliação

**Opção B e política B.2 aprovadas.** Separar a identificação do jogador da disponibilidade de ACK de movimento. Os protocolos de referência usam `SCHEMA_VERSION = 1`. A máscara do cliente controla os recursos opcionais de sincronização. Nenhum desses valores identifica sozinho a geração do servidor.

| Sala e época | ID | `strict` | `legacy` |
|---|---|---|---|
| Ambas positivas | Positivo | `SCOPED_ID` | `SCOPED_ID` |
| Ambas positivas | Ausente ou zero | `incompatible_server` | `SCOPED_NAME` |
| Ambas zero ou omitidas | Ausente ou zero | `incompatible_server` | `LEGACY_UNSCOPED`, se o destino permitir |
| Apenas uma positiva | Qualquer | Descartar | Descartar |
| Ambas zero ou omitidas | Positivo | Descartar | Descartar |

A tabela vale somente para sucessos `joined` e `resumed` correlacionados. Validar primeiro origem, operação, sequência, categoria, token não vazio e concordância entre envelopes. Exigir correspondência da sala explícita em sucesso com escopo. Uma resposta sem escopo jamais satisfaz sala explícita, convite ou continuidade que exija escopo conhecido. Manter separadas as regras de rejeição.

1. **Política pública.** Preservar `strict` como padrão e `legacy` como opção explícita. Os três perfis são privados por vínculo. Em `SCOPED_ID`, exigir o ID confirmado. Nos demais, vincular pelo nome exato e único entre jogadores de um estado completo, conforme D1.6. Não transferir a identidade a um homônimo.
2. **Classificação.** Fixar o perfil no handshake validado. ACK zero ou ausente, falta de Pong, timeout ou snapshot posterior não alteram a escolha. Rejeitar contradições de escopo moderno sem tentar interpretá-las como legado.
3. **Capacidades.** Anunciar máscara zero nas operações `legacy`, inclusive com ID positivo. Usar deltas, pedidos de keyframe e obstáculos versionados somente com a capacidade correspondente habilitada. Ambos os perfis com escopo dispõem de ACK de movimento e Pong mesmo com máscara zero.
4. **Reconciliação.** Compartilhar predição e suavização da ADR-0001 e confiabilidade de movimento da ADR-0003. Aplicar histórico e retirada por ACK da decisão 4 somente em `SCOPED_NAME` e `SCOPED_ID`. Restringir a reaplicação nesses perfis às modalidades previstas no R-07. Em `LEGACY_UNSCOPED`, corrigir diretamente pela posição autoritativa sem acumular fila dependente de ACK.
5. **Continuidade demonstrável.** Aplicar o R-01 nos três perfis conforme as capacidades. Reservar a inicialização R-02/B.2 aos perfis com escopo. Sem escopo, aceitar `joined` fresco e preservar um contador local confiável em reentrada conhecida. Em `resumed` sem histórico confiável, inclusive após perda do primeiro sucesso, permitir tentativa limitada de rebind com credencial válida. Trocar de socket ou receber `resumed` sem época não comprova reset. Se a continuidade segura permanecer indeterminada, falhar explicitamente antes de `READY`, sem callback de retomada. Usar `sequence_unavailable` conforme o R-04.
6. **Isolamento.** Desconhecendo a sala, retornar `nil` em `get_room_id()`. Isolar destinos, sockets, credenciais, gerações e filas. Sem época no protocolo, o SDK não consegue distinguir com certeza datagramas antigos entregues ao mesmo endereço reutilizado. Nunca transportar estado antigo com base apenas nesse endereço.
7. **Telemetria.** Sem Pong, registrar RTT de transporte e jitter derivado como indisponíveis e excluir essas amostras do aceite quantitativo WAN. Manter separados latência de admissão, intervalo e frequência de snapshots, lacunas de ticks e estimativa de perda por snapshots. Nunca atribuir RTT por coincidência de sequências.
8. **Evidência.** Executar a [matriz R-03 do SDK](../../specs/phase7-block2-sdk-wan-plan.md#sdk-review-r-03-acceptance-matrix) com formatos congelados e servidores representativos das três gerações. Verificar a operação prolongada, a troca de perfil entre conexões e a ausência de degradação indevida.

## Revisão consolidada R-04 — Falhas assíncronas e callbacks

**Opções B e B.2 aprovadas.** O contrato amplia D1.5. O jogo pode ignorar o último argumento adicional de contexto. Manter as assinaturas anteriores para rejeição de gameplay e recuperação.

| Callback | Responsabilidade |
|---|---|
| `on_intent_rejected(reason)` | Rejeição de uma intenção de gameplay da sessão atual. Preservar o vínculo. |
| `on_connection_lost(reason, context)` | Perda de transporte de um vínculo anteriormente utilizável. Informar se haverá tentativa automática. |
| `on_reconnected(entity_id)` | Restauração elegível em `READY` com jogador e propriedades já consultáveis, conforme a finalidade original. |
| `on_connection_failed(code, reason, context)` | Falha terminal da operação, recuperação ou sessão identificada pelo contexto. |

Entregar uma tabela independente por notificação de perda ou falha. Consumidores que recebem apenas os argumentos anteriores continuam funcionando.

| Campo | Contrato |
|---|---|
| `operation` | `initial`, `explicit_resume`, `auto_reconnect` ou `session`. Usar a finalidade original da operação ou `session` para evento do vínculo em uso. Na perda que inicia recuperação automática, usar `auto_reconnect`. |
| `phase` | `admission`, `synchronization`, `transport`, `movement` ou `obstacles`. |
| `session_retained` | Booleano. Uma sessão confirmada permanece após a transição, mesmo se estiver em espera. Uma tentativa pendente por si só não conta. |
| `retrying` | Booleano. Indica recuperação automática da perda comunicada. Sempre falso em falha terminal. |

| Código terminal | Fase | Condição |
|---|---|---|
| `incompatible_server` | `admission` | Sucesso correlacionado incompatível com a política solicitada. |
| `join_rejected` | `admission` | Rejeição explícita da tentativa correlacionada. |
| `join_timeout` | `admission` | Admissão ou retomada esgotada sem resposta conclusiva. |
| `sync_timeout` | `synchronization` | Esgotamento da sincronização inicial ou da recuperação do mundo, inclusive R-01. |
| `ambiguous_identity` | `synchronization` | Vários jogadores elegíveis na resolução por nome. |
| `transport_timeout` | `transport` | Perda terminal de transporte durante a espera por uma primeira materialização utilizável da operação. |
| `server_disconnect` | `transport` | `Disconnect:` válido do servidor para o vínculo atual. |
| `sequence_unavailable` | `movement` | Impossibilidade de estabelecer ou continuar uma sequência segura, inclusive R-02 e R-03. |
| `obstacle_sync_failed` | `obstacles` | Capacidade comprovadamente excedida ou recuperação da geometria esgotada. |

1. **Classificação única.** Centralizar causa, escopo, operação, transição e notificação. Erro local de inicialização retorna `false` com código local, sem callback. Cancelamento explícito, substituição de tentativa e respostas obsoletas são silenciosos.
2. **Causas estáveis.** Selecionar a política por categoria validada e código estável. Preservar a causa específica ao esgotar a recuperação automática. Usar `reason` sanitizado para apresentação e permitir localização pelo consumidor.
3. **Contexto compatível.** Passar os quatro campos por valor em tabela nova, sem segredos ou referências internas. Confirmar que mutações pelo consumidor não afetam a sessão nem eventos posteriores.
4. **Uma notificação por transição.** Antes do primeiro `READY`, expiração do transporte gera apenas falha terminal. Em vínculo anteriormente utilizável, emitir perda uma vez. Se a recuperação automática for desabilitada ou impedida por tentativa explícita, informar `retrying = false` e encerrar essa perda sem outra falha simultânea. Uma tentativa automática subsequente pode terminar com recuperação elegível ou falha própria. Seguir o RF-02 em transições independentes simultâneas.
5. **Ordem e reentrada.** Consumir a permissão de notificar, atualizar getters, encerrar timers e concluir transferências ou liberações antes de chamar o jogo. Proteger callbacks com `pcall` e revalidar geração e propriedade ao retornar, inclusive após erro.
6. **Isolamento.** Falha de B antes da troca preserva A se ainda válida. Perda de A durante B explícita preserva B sem iniciar recuperação concorrente. Após a troca, falha de B não restaura A. Calcular o contexto pelo estado efetivo.
7. **Diagnóstico e encerramento.** `error:` válido registra diagnóstico e preserva o último estado consistente. O R-01 limita a falta de progresso. Reparo no mesmo vínculo e saturação do histórico não disparam eventos de reconexão. Durante reparo de obstáculos, manter a última geometria completa e suspender a predição dependente dela. Em falha terminal de geometria ou `Disconnect:` válido, encerrar o vínculo afetado. Sanitizar mensagens, logs, CSV e artefatos.
8. **Evidência.** Aplicar a [matriz R-04 do SDK](../../specs/phase7-block2-sdk-wan-plan.md#sdk-review-r-04-acceptance-matrix) com callbacks ausentes, reentrantes e com erro. Verificar compatibilidade com os handlers atuais do Arena e reservar sua migração para o Bloco 3.

## Revisão consolidada R-05 — Integridade da telemetria de QA

**Opções B e B.1 aprovadas.** Preservar o histórico circular de produção e coletar a execução headless inteira por gravação incremental. Usar um arquivo contínuo por série, sem segmentos numerados. A exportação manual do histórico recente não comprova a integridade da execução. A correção do falso sucesso de escrita no exportador existente faz parte deste item.

| Parâmetro | Valor inicial |
|---|---:|
| Histórico circular de produção | 7.200 registros |
| Máximo de registros por lote de QA | 256 |
| Máximo de bytes serializados por lote | 256 KiB |
| Intervalo máximo de descarregamento | 1 s simulado |
| Perdas, duplicações pelo coletor ou falhas silenciosas de escrita | 0 |

Reservar um diretório exclusivo por execução. O conjunto final contém quatro artefatos.

| Arquivo | Conteúdo |
|---|---|
| `summary.md` | Perfil, versões, commits, seed, resultado, critérios, percentis, máximos e integridade. |
| `results.json` | Versão do formato, configuração efetiva, contagens, métricas agregadas, conclusão, veredito e causas. |
| `telemetry.csv` | Tempo monotônico, tick, RTT e jitter válidos, correção, histórico, interpolação, disponibilidade de predição e ocupação das filas. |
| `events.csv` | Admissão, retomada, transições, descartes, reparos de keyframe e obstáculos, perda de sincronização, callbacks e falhas. |

1. **Produção.** Preservar buffer, HUD, F4, exportação configurável e API. Verificar erros de escrita e fechamento em todos os caminhos aplicáveis. Nunca anunciar sucesso quando a gravação falhar.
2. **Coleta independente.** Injetar o coletor opcional da suíte nos pontos reais de instrumentação do SDK. Manter a execução normal sem dependência de disco e sem ampliar a API pública.
3. **Lotes limitados.** Descarregar ao atingir o primeiro limite de registros, bytes ou tempo e ao finalizar, inclusive lote incompleto. Respeitar o teto antes de incluir uma linha. Impedir crescimento ilimitado e sobrescrita silenciosa.
4. **Populações distintas.** Separar datagramas recebidos, snapshots aplicados atomicamente, Pongs correlacionados, reconciliações e eventos de recuperação. Usar sequências próprias da coleta, independentes de ticks. Preservar duplicatas reais da rede como observações distintas.
5. **Integridade.** Usar arquivos temporários com sufixo `.partial`. Verificar abertura, escrita, descarga, fechamento, releitura e publicação. Conferir registros produzidos, gravados e relidos por série, incluindo lacunas e duplicações. Só considerar o conjunto concluído após validação integral.
6. **Veredito.** `PASS` exige evidência íntegra e critérios satisfeitos. `FAIL` requer evidência íntegra de reprovação. `INVALID` identifica evidência insuficiente, interrompida, incompleta ou inconsistente. Ambos os últimos bloqueiam o aceite obrigatório e devem chegar à CI. Preservar dados parciais para diagnóstico, inclusive quando for impossível gravar o veredito.
7. **Medição.** Separar tempo simulado, processamento real e custo de coleta e escrita. Calcular estatísticas sobre a série completa sem reter todas as linhas em memória durante a simulação. Preservar `uint64` exato, distinguir indisponibilidade de zero conforme R-03 e sanitizar todas as saídas.
8. **Evidência.** Executar a [matriz R-05 do SDK](../../specs/phase7-block2-sdk-wan-plan.md#sdk-review-r-05-acceptance-matrix) nos limites, com falhas de armazenamento e interrupção. Recalcular os resultados publicados a partir dos registros relidos e verificar isolamento entre seeds.

## Revisão consolidada R-06 — Metodologia de aceite e QA reutilizável

**Opção B.** Fixar as regras de medição, verificações de integridade, evidências mínimas e garantias funcionais para cada cenário aplicável. Calibrar os limites iniciais de G3, cobertura, recuperação e recursos com a carga de referência do SDK. Correção visual e cobertura em estresse, desempenho do host e tempos de UDP real são diagnósticos. G1, recuperação limitada e integração via UDP real continuam obrigatórios.

**Protocolo de medição**

1. **Correção.** Coletar uma amostra por novo snapshot atômico elegível, comparando posições no mesmo instante da simulação. Calcular `E_world = hypot(x_pred − x_reconciled, y_pred − y_reconciled)` após a reconciliação de D4 conforme a modalidade do R-07, antes da suavização ou limitação visual. Classificar movimentos impostos antecipadamente e em separado. Nunca excluir uma amostra por sua magnitude.
2. **Estatística.** Ordenar em ordem crescente e usar o posto mais próximo `X[ceil(p × N)]`, com índices a partir de 1, sem arredondamento intermediário. Publicar P50, P95, P99, máximo, contagens e exclusões por causa. Avaliar correção, cobertura e correções abruptas indevidas por execução. Verificar individualmente cada invariante funcional, tolerância de RTT e prazo de reparo aplicável. Nunca tirar média de percentis ou mascarar uma seed reprovada.
3. **Janela.** Iniciar o movimento no primeiro estado utilizável. Incluir 5 s de aquecimento em cada duração abaixo. Excluir esse período apenas das estatísticas de qualidade do movimento. Coletar evidências e verificar correção funcional e capacidade desde o início. Cronometrar admissão e reconexão desde a chamada. Evidência obrigatória insuficiente gera `INVALID`. Preservar qualquer falha comprovada.
4. **Cobertura.** Dividir o tempo simulado com predição ativa nos intervalos elegíveis pelo tempo elegível determinado de forma independente e multiplicar por 100. Só exclusões independentes podem reduzir o denominador. Contar pausas inesperadas, saturação, falta de estado e lacunas de recuperação como indisponibilidade. Registrar durações e motivos. Exigir pelo menos 99%, 98%, 95% e 90% nas execuções de referência em LAN, WAN leve, nominal e adversa, respectivamente. Denominador obrigatório vazio invalida a medição. Cenários intencionalmente sem predição indicam indisponibilidade da métrica.
5. **Recuperação.** Registrar `t_fault`, `t_detected`, primeiro `t_request` quando aplicável, `t_link_restored` e `t_recovered` ou falha. Informar atrasos de detecção e primeiro pedido desde a falha, duração total e recuperação desde a volta da entrega. Em perda isolada, a entrega volta no instante do descarte. Agrupar apenas episódios independentes do mesmo tipo de reparo, cenário, perfil e configuração na mesma suíte. Preservar cada execução. Exigir estado atômico utilizável ou geometria esperada completa. Aplicar o P95 de G4 nas suítes completa e estendida. A volta da entrega não reinicia o limite de 5 s ou seis envios por reparo.
6. **Rede.** Aplicar a reordenação explícita de G2 além do jitter. Versionar a programação e as ocorrências observadas por direção, incluindo atraso, ordem, perda, duplicação e rajadas. Reproduzir os mesmos eventos nos dois runtimes independentemente do gerador aleatório local. Conferir cada Pong simulado válido com tolerância de 1 ms contra tempos independentes de envio, entrega e processamento, descontando `server_hold_us` uma vez. Exigir correlação válida também em UDP real.
7. **Configurações.** Cruzar Lua 5.1 e LuaJIT com `.proto` e `.pb` nas suítes smoke e completa. Na estendida, exigir ao menos Lua 5.1 com `.proto` e LuaJIT com `.pb` para calibração e release. Incluir as demais combinações afetadas por mudanças de runtime ou carregador. Exercitar UDP real separadamente com SDK extraído e servidor v0.7.1 publicado em sala única e RoomManager.
8. **Capacidade.** Compartilhar os limites abaixo por instância do SDK, com atendimento justo aos dois sockets. Manter os tetos de D3 e D4. Sob fragmentação, rajadas de obstáculos, saturação e pausas, medir memória Lua, tempo por atualização, ocupação, latência adicional e progresso de heartbeat e watchdog. Contar descartes internos separadamente das perdas injetadas.

| Suíte | Janela após aquecimento | Ticks nominais a 30 Hz | Mínimo de amostras convencionais por execução | Mínimo de episódios por tipo de reparo e perfil/configuração aplicável | Execuções principais / tempo simulado |
|---|---:|---:|---:|---|---|
| Smoke | 25 s | 750 | 300 | 3 (P95 diagnóstico) | 60 / 30 min |
| Completa | 115 s | 3.450 | 1.000 | 100 | 400 / 13 h 20 min |
| Estendida | 295 s | 8.850 | 3.000 | 250 | 500 / 41 h 40 min no mínimo |

| Orçamento inicial de D3.7 | Datagramas | Payload |
|---|---:|---:|
| Recepção por atualização | 256 | 512 KiB |
| Fila simulada de entrada | 1.024 | 2 MiB |
| Fila simulada de saída | 256 | 512 KiB |

**Diretrizes de generalização**

| Regra | Limite de responsabilidade |
|---|---|
| GEN1 | Fornecer cenário autônomo do SDK com movimento direcional, curvas, paradas e obstáculos estáticos a 30 Hz e 3 unidades de mundo por tick. |
| GEN2 | Configurar frequência, velocidade, escala, duração, movimento, falhas e tolerâncias por cenário. |
| GEN3 | Preservar o erro absoluto. Quando aplicável, apresentar também `E_ticks = E_world / v_ref` e `E_ms = 1000 × E_ticks / tick_rate` usando velocidade de referência positiva do cenário em unidades de mundo por tick. Nunca usar velocidade instantânea. Caso contrário, marcar ambos como indisponíveis. |
| GEN4 | Preservar os invariantes do SDK entre jogos. Cada jogo calibra suas tolerâncias empíricas. |
| GEN5 | Determinar elegibilidade pelo cenário ou por callback independente. Evitar dependência de propriedades como `stunned_until` no avaliador. |
| GEN6 | Separar executor, simulador, coletor e avaliador dos scripts de cenário. A configuração de QA dispensa nova API de jogo. |
| GEN7 | Demonstrar reutilização com um segundo cenário genérico que varie frequência, escala e dinâmica de movimento com a mesma infraestrutura. |
| GEN8 | Manter a dependência em um único sentido. O Arena consome o SDK no Bloco 3. O aceite do SDK independe do repositório, mapas, recursos e scripts do Arena. |

Versionar e aprovar método, cenários, seeds, programação de falhas, orçamentos e limites antes do aceite cego. Separar seeds de calibração e aceite. Preservar tentativas reprovadas, justificar e aprovar mudanças antes de nova avaliação. Um avaliador independente deve reproduzir métricas e vereditos a partir dos quatro artefatos do R-05. Aplicar a [matriz R-06 do SDK](../../specs/phase7-block2-sdk-wan-plan.md#sdk-review-r-06-acceptance-matrix).

## Revisão consolidada R-07 — Predição customizada e reaplicação por ACK

**Opção B, variante B.2.** Estender o contrato de predição da [ADR-0001](0001-predicao-no-cliente-e-interpolacao-de-snapshots.md) com um modelo público opcional e separado. O SDK administra sequências, ACKs, histórico, elegibilidade, vínculo e suavização. O jogo pode fornecer a física e os dados específicos da simulação. Esta reaplicação local dispensa mudanças no servidor v0.7.1, no protocolo e nos replays `.loci`.

| Modalidade | Atualização normal | Reconciliação em `SCOPED_ID` e `SCOPED_NAME` |
|---|---|---|
| Padrão | Cinemática do SDK | Reaplicar os intervalos elegíveis com o mesmo modelo. |
| `set_prediction_handler(fn)` | Callback existente sobre a entidade local | Corrigir a posição pela ADR-0001. Nunca repetir o callback nem substituir sua física pela padrão. |
| `set_prediction_model(model)` | Modelo customizado sobre estado isolado | Reaplicar com o mesmo modelo e o contexto preservado de cada intervalo. |
| Predição desabilitada | Apresentação baseada no servidor | Sem integração ou reaplicação de inputs locais. |

A modalidade de predição é independente do perfil de transporte. Nos perfis com escopo, manter a validação e retirada por ACK e os limites de histórico de D4 mesmo com o handler antigo. Em `LEGACY_UNSCOPED`, preservar a correção posicional do R-03 em todas as modalidades, sem histórico dependente de ACK. Só a modalidade ativa pode integrar um intervalo. Aplicar o RF-01 à seleção, troca e isolamento de falhas.

1. **Compatibilidade.** Preservar `loci.set_prediction_handler(fn)`, a chamada `fn(entity, dx, dy, dt)`, sua ordem na atualização normal e o retorno ao padrão com `nil`. Documentar as garantias por modalidade. A migração do Arena para a nova API pertence ao Bloco 3.
2. **Simulação.** O contrato de `loci.set_prediction_model(model)` separa `capture_context` da operação `simulate(state, input, dt, context)`, que devolve um novo estado cinemático. Usar a mesma função em execução normal e reaplicação. Entradas iguais devem produzir o mesmo resultado, sem rede, eventos, audiovisual, relógio atual, aleatoriedade não controlada, leituras globais mutáveis ou alterações externas.
3. **Contexto.** Capturar uma vez por intervalo simulado o `dt` efetivo, direção ou destino, velocidade, restrições, parâmetros físicos e geometria aplicáveis. Isolar os dados de mutações posteriores. Uma referência versionada exige acesso à versão original. Evitar cópias do mundo inteiro e consultas ao mundo atual durante a reaplicação.
4. **Responsabilidades.** Conservar no padrão e no caminho de compatibilidade as convenções de morte, paralisia, atordoamento, dash e velocidade. Permitir ao modelo definir suas restrições, velocidade imediata e política de colisão. Respeitar a mesma elegibilidade de movimento nos reenvios. O SDK sempre impõe prontidão, escopo, geração, sincronização, horizonte e integridade do histórico.
5. **Integração única.** Partir do estado autoritativo aplicado e reconstruir uma vez por reconciliação apenas os intervalos posteriores elegíveis de D4, em ordem. Retirar inclusive movimentos consumidos e recusados pela Lua. Keepalives, reenvios e paradas redundantes não acrescentam tempo. Definir um único responsável por cada resolução de colisão. Suavizar só o erro residual, depois da reconstrução.
6. **Degradação.** Se faltar contexto indispensável, descartar a reconstrução incompleta, registrar a causa, suspender a predição afetada e apresentar o estado autoritativo sem encerrar a sessão. Aplicar D4.7 à lacuna. Exigir estado aplicável, ACK que cubra a lacuna e histórico posterior íntegro antes da retomada. Um keyframe isolado é insuficiente.
7. **Recursos.** Manter por vínculo 256 movimentos pendentes, idade máxima de 2 s e horizonte de predição de 500 ms. Limitar também quantidade de intervalos, memória retida pelos contextos e trabalho de reaplicação. Um movimento contínuo pode gerar muitos intervalos. Aplicar os tetos independentes do R-08 e distinguir perda de dados de esgotamento temporário do orçamento de processamento. Calibrar no R-06 antes do aceite.
8. **Evidência.** Executar a [matriz R-07 do SDK](../../specs/phase7-block2-sdk-wan-plan.md#sdk-review-r-07-acceptance-matrix) nos dois runtimes e com ambos os descritores. Usar o segundo cenário genérico do R-06 com aceleração e desaceleração. Separar nas evidências a modalidade, a cobertura, o custo e as causas de indisponibilidade.

## Revisão consolidada R-08 — Limites do histórico e custo de reaplicação

**Opção B.** Preservar a frequência local do jogo e limitar separadamente os dados retidos e o trabalho por atualização. Aplicar os tetos abaixo à reaplicação habilitada pelo R-07. São valores iniciais para calibração pelo R-06. Continuam valendo os 256 movimentos por vínculo, a retenção de 2 s e o horizonte de predição de 500 ms de D4.

| Recurso | Teto inicial inclusivo | Escopo |
|---|---:|---|
| Intervalos retidos | 512 | Por vínculo |
| Dados de um contexto | 4 KiB | Por contexto |
| Dados históricos de contextos | 256 KiB | Por vínculo |
| Integrações de reaplicação | 1.024 | Por chamada de `loci.update(dt)`, somando todas as reconstruções |

A 240 atualizações/s, 2 s de simulação contínua geram 480 intervalos. Com 512 intervalos ocupados, o orçamento total permite em média 512 bytes por intervalo com contexto próprio. O teto por atualização comporta duas reconstruções de 512 passos. Esses cálculos explicam os valores de partida. O custo real depende do modelo, das referências retidas e do runtime.

1. **Limites independentes.** Contabilizar movimentos, idade, intervalos, bytes individuais e acumulados e trabalho de reaplicação separadamente. Reservar capacidade antes de ultrapassar qualquer teto. Somar os passos já executados mesmo em reconstruções abandonadas. Nem um novo snapshot nem a troca de geração do RF-01 renovam o orçamento na mesma atualização.
2. **Granularidade.** Preservar a ordem e o `dt` efetivo de cada intervalo. Não agregar automaticamente intervalos nem impor passo fixo no MVP. Mesmo com direção constante, integrar aceleração em dois passos pode produzir posição diferente de um passo com a duração total.
3. **Contexto contabilizável.** Admitir somente dados isolados de tamanho verificável. Recusar entidades vivas, cópias do mundo, referências mutáveis, funções, closures, ciclos e estruturas sem custo verificável. Para recursos imutáveis versionados, controlar retenção, custo e liberação até a última referência. Medir o heap Lua separadamente dos dados contabilizados.
4. **Causas distintas.** Se perder um intervalo necessário, aplicar D4.7 e R-07.6 à lacuna. Recusar e diagnosticar contexto inválido ou excessivo. Se faltar apenas orçamento computacional, apresentar o estado autoritativo e preservar o histórico íntegro. Permitir nova tentativa na próxima atualização elegível sem exigir avanço artificial do ACK. A indisponibilidade de dados obrigatórios continua sujeita à regra de lacuna.
5. **Publicação atômica.** Reconstruir em estado isolado. Publicar apenas o resultado completo ou o estado autoritativo aplicável. Descartar qualquer resultado parcial. Suavizar somente o erro residual previsto no R-07. A falta de orçamento local não invalida um snapshot autoritativo aceito nem seu ACK.
6. **Progresso.** Preservar heartbeat, ACK de snapshots, watchdog, reparos de keyframes e obstáculos e atendimento justo da conexão candidata. Manter os prazos de D3 e R-01 e os orçamentos de R-06.7. A degradação local por si só não altera a sessão nem dispara callbacks de reconexão.
7. **Medição.** Nos quatro artefatos do R-05, registrar picos de movimentos, intervalos e bytes retidos, idade máxima, passos por atualização, tempo de reconciliação, esgotamentos por recurso e duração da degradação por causa. Preservar picos mesmo se a ocupação cair antes do fim da atualização. Incluir a indisponibilidade no cálculo de cobertura do R-06. Uma nova tentativa sobre o mesmo snapshot não cria outra amostra de correção. O teto de chamadas não garante tempo máximo de CPU.
8. **Calibração.** Executar a [matriz R-08 do SDK](../../specs/phase7-block2-sdk-wan-plan.md#sdk-review-r-08-acceptance-matrix) a 30, 60, 120, 144 e 240 Hz e com frequência variável. Verificar cada fronteira abaixo, no teto e acima dele, recuperação e liberação dos recursos. Aprovar e congelar os limites conforme o R-06 antes do aceite cego.

## Revisão final RF-01 — Ciclo de vida do modelo de predição

**Opção B, variante B.2 e política B.** Trocar o modelo durante a partida é permitido. O SDK isola gerações incompatíveis, preserva o histórico de rede e usa o estado autoritativo quando a reconstrução local deixa de ser segura. Mudanças frequentes de comportamento, como alternar entre caminhar e dirigir, podem usar um modelo estável com o modo registrado no contexto de cada intervalo.

1. **Geração privada.** Marcar cada intervalo reaplicável com a geração de predição local, independente da geração de operação e de `session_epoch`. Avançá-la em troca efetiva de configuração, inclusive ao desabilitar ou reabilitar `prediction_enabled`. Mudanças de direção, velocidade ou comportamento representadas no contexto mantêm a geração. Nunca publicar trabalho obsoleto.
2. **Seleção exclusiva.** `set_prediction_handler(fn)` seleciona o handler legado e `set_prediction_model(model)` seleciona o modelo reaplicável. `nil` restaura a seleção padrão. Enquanto a predição estiver desabilitada, nenhuma seleção integra inputs. Validar antes de substituir e capturar as referências das funções sem depender de mutações posteriores na tabela do jogo. Repetir uma configuração saudável equivalente é idempotente. Recusar registro inválido preservando a seleção anterior.
3. **Continuidade de rede.** Liberar contextos incompatíveis e preservar movimentos enviados, alocador, ACKs e lacunas do vínculo. A troca local mantém identidade, credenciais, referência de snapshots, watchdog e regras de envio. Não inicia reconexão nem produz eventos de sessão. Manter a correção posicional do handler legado.
4. **Retomada por sequência.** Nos perfis com escopo, conservar em D4.7 a maior sequência ainda pendente cuja reconstrução foi comprometida, inclusive após trocas sucessivas. Registrar o histórico posterior elegível sem publicar predição incompatível. Para reaplicar, exigir estado autoritativo aplicável, ACK cobrindo a lacuna, sufixo íntegro, modelo saudável e elegibilidade normal. Com referência segura e sem lacuna, dispensar avanço artificial do ACK. Em `LEGACY_UNSCOPED`, usar novo estado autoritativo aplicável quando for preciso restabelecer a referência, sem esperar ACK de movimento.
5. **Isolamento de falhas.** Proteger `capture_context` e `simulate` com `pcall` e validar saídas antes de publicar. Exceção ou estado cinemático inválido isola a geração defeituosa, interrompe novas chamadas automáticas e exige registro explícito válido para reativação, mesmo com as mesmas funções. Revalidar a continuidade antes de prever. Contexto inválido ou excessivo, geometria indisponível e falta de orçamento seguem R-07 e R-08. Preservar o contrato legado sem prometer desfazer efeitos externos.
6. **Transição atômica.** Efetivar trocas em ponto seguro. Após executar código do consumidor e antes da publicação, reconferir configuração, geração, vínculo e autoridade. Descartar resultados parciais ou obsoletos sem duplicar colisões ou restaurar sessão anterior. Liberar referências sem uso e conservar o teto de 1.024 integrações na mesma atualização.
7. **Observabilidade.** Registrar geração, modalidade, motivos e contagens de trocas, maior sequência afetada, falhas de captura e simulação, isolamento, tempo sob estado autoritativo e recuperações. Usar diagnósticos limitados e sanitizados do SDK e os quatro artefatos do R-05. Omitir contextos brutos e credenciais. Manter os códigos de conexão do R-04.
8. **Evidência.** Executar os 18 casos da [matriz RF-01](../../specs/phase7-block2-sdk-wan-plan.md#sdk-review-rf-01-acceptance-matrix) com os cenários genéricos do R-06, cobrindo perfis, falhas, reentrância e pressão simultânea de rede e predição. Verificar publicação, chamadas, ACKs, uso de recursos, cobertura e liberação por vínculo.

## Revisão final RF-02 — Precedência de prazos simultâneos

**Opção B, variante B.2 e política B.** Resolver por prazo absoluto e por escopo com validade estrita `now < deadline`. Aplicar a tabela somente a empates exatos que disputem a mesma transição do mesmo vínculo. Uma operação de admissão tem prazo próprio. Preservar as durações de D3 e as categorias do R-04.

| Prioridade | Prazo | Efeito quando selecionado |
|---|---|---|
| 1 | Watchdog de transporte | Antes do primeiro `READY`, falhar com `transport_timeout`. Em vínculo já jogável, emitir `on_connection_lost` e avaliar a recuperação permitida. |
| 2 | Sincronização do mundo | Encerrar o vínculo com `sync_timeout`. |
| 3 | Reparo de obstáculos | Encerrar o vínculo com `obstacle_sync_failed`. |
| 4 | Reparo de keyframe | Aplicar D3.5 e R-01 sem prorrogar a sincronização ou criar outro código terminal. |
| 5 | Montagem de fragmentos | Descartar a montagem incompleta e avaliar o reparo aplicável. |

1. **Relógio comum.** Usar a mesma fonte monotônica injetável e representação consistente para todos os prazos. Comparar valores sem arredondamento intermediário. Separar entrega programada de processamento efetivo pelo SDK.
2. **Cronologia.** Avaliar primeiro o menor prazo absoluto vencido e ainda aplicável, inclusive após uma pausa. Prazos observados na mesma atualização podem ter vencido em instantes distintos. Revalidar os demais após cada transição. Evitar rajadas de envios atrasados.
3. **Desempate local.** Aplicar a precedência acima apenas em igualdade de instantes. Registrar causas concorrentes e emitir uma única notificação pela transição quando cabível. Se a ação for interna e o vínculo continuar válido, processar os demais eventos ainda aplicáveis.
4. **Operações independentes.** Em empate entre a sessão A e a tentativa explícita B, considerar B pendente ao decidir sobre recuperação de A. Resolver A e depois B. A expiração simultânea de B não reativa a recuperação automática de A. Se B continuar válida e usar o socket de A, preservar ou transferir a propriedade antes da limpeza, com fechamento único pelo último proprietário.
5. **Fronteira estrita.** A partir do vencimento, processar a expiração antes de qualquer efeito tardio sobre o escopo afetado. Impedir retry na expiração, confirmação de tentativa vencida, renovação do vínculo por heartbeat tardio e conclusão de montagem expirada. Aplicar o instante de processamento mesmo a datagramas já enfileirados.
6. **Publicação e reentrância.** Consolidar as transições simultâneas independentes, getters, timers e recursos antes dos callbacks. Notificar A antes de B quando ambos forem elegíveis. Após cada callback, inclusive se lançar erro, revalidar geração, propriedade e elegibilidade dos eventos restantes. Respeitar mudanças de configuração do RF-01.
7. **Diagnóstico.** Registrar por escopo tipo, início, prazo absoluto, instante e atraso de processamento, causas coincidentes, causa selecionada, transição e callback emitido ou suprimido. Preservar evidências sanitizadas pelo R-05 e permitir recomputar a ordem pelo R-06.
8. **Evidência.** Executar os 16 casos da [matriz RF-02](../../specs/phase7-block2-sdk-wan-plan.md#sdk-review-rf-02-acceptance-matrix) com relógio controlado. Conferir os pacotes efetivos, estado público, contexto e ordem dos callbacks, propriedade dos sockets e progresso sob carga.

## Modelo de sessão e sincronização

### 1. Separar tentativa, sessão confirmada e jogador disponível

Manter as assinaturas de `connect`, `resume`, `get_my_entity` e `on_reconnected`. Preservar a finalidade da operação, o destino, a sala, a credencial original e o vínculo conhecido antes de limpar qualquer estado. Distinguir uma tentativa de substituição da sessão ativa. A falha da tentativa por si só preserva o contexto local de A, sujeito ao seu próprio watchdog e à validade remota.

| Estado por conexão | Tráfego permitido | Visão do jogador local |
|---|---|---|
| `DISCONNECTED` | Nenhum envio automático | Indisponível |
| `JOIN_PENDING` | Join e tentativas limitadas da operação atual | Indisponível para a nova conexão |
| `AWAITING_STATE` | Heartbeat, ACK e recuperação do estado, sem repetir join | ID privado, `get_my_entity() == nil` |
| `READY` | Controle e comandos de jogo | `PLAYER` confirmado e atualizado |

Uma resposta válida encerra as tentativas de join e confirma atomicamente o servidor, o perfil, o token opaco e os campos disponíveis de sala, época e ID. Nos perfis por nome, resolver a identidade no estado completo conforme o R-03. Entrar em `READY` após aplicar um estado completo com esse `PLAYER` e concluir a inicialização de sequência do R-02 quando exigida. Publicar a entidade antes de prever, reconciliar ou notificar o jogo. Se desaparecer, suspender também os reenvios de movimento e voltar a `AWAITING_STATE` com o vínculo preservado. O retorno desse jogador por si só não rearma o callback. Um nome omitido em delta não indica desaparecimento.

### 2. Validar antes de alterar estado

- Associar cada envio a uma sequência distinta, à conexão e ao destino. Validar origem, tipo e igualdade de sequência, sala e época nos dois envelopes da resposta. Só a tentativa corrente pode consumir uma confirmação ou rejeição sem vínculo. Descartar respostas atrasadas, contraditórias ou já consumidas sem efeitos sobre timers, credenciais, RTT ou callbacks.
- Em uma confirmação moderna, exigir sala e época positivas e token não vazio. No modo estrito, exigir também ID positivo. Sala explícita precisa coincidir. Resolver o alias 0 uma vez e usar a sala resolvida nas retomadas. Nunca deduzir identidade do token, nome, ACK ou ordem de alocação.
- Uma rejeição `rejected:` sem vínculo usa sala e época 0/0, ID zero e token vazio, inclusive se o pedido indicou sala explícita. Encerrar só a tentativa correspondente. Erros e rejeições vinculados exigem a sessão atual, ID zero e token vazio. Um tick coincidente não autoriza encerrar outra tentativa. Distinguir silêncio de rejeição. Não inferir a causa do timeout nem interpretar o texto livre do motivo.
- Escolher a política antes do envio. Em modo estrito, falhar por incompatibilidade ao receber sucesso legado correlacionado sem identidade. Lua considera zero verdadeiro. Tratar ID ausente e zero explicitamente. Só o modo legado solicitado pode usar um nome exato e único entre jogadores de um estado completo, nos limites do servidor antigo. Nenhum candidato mantém a espera limitada, vários geram ambiguidade. Um ID positivo sempre prevalece. Nunca aceitar escopo moderno divergente como legado.

### 3. Recuperar sem transferir estado indevido

| Evento | Tratamento |
|---|---|
| Reentrada ativa no mesmo endereço | Preservar ID, época, sequência de movimento e proteção contra ticks antigos. Reiniciar a referência dos deltas e descartar montagens parciais. |
| Retomada na carência ou troca de endereço | Preservar avatar e credencial quando houver continuidade. Reiniciar a época, ACKs, histórico de comandos e montagens. |
| Nova admissão ou sala reciclada | Descartar estado antigo, inclusive filas atrasadas e predição. Um número de ID reutilizado não prova continuidade. |

O propósito original sobrevive aos reenvios. As contagens a seguir referem-se exclusivamente a `on_reconnected`. `INITIAL`, inclusive `resume` sem token disponível, gera zero callbacks, mesmo que a primeira resposta se perca e o retry retorne `resumed`. `EXPLICIT_RESUME` inclui `connect` com token e só gera um evento se houver continuidade confirmada com o token solicitado, destino, sala e ID conhecido compatíveis. Uma admissão substituta gera zero. `AUTO_RECONNECT` exige uma conexão anterior utilizável e gera um evento ao recuperar a jogabilidade, inclusive após nova admissão aceita. Em qualquer caso elegível, consumir o evento antes de chamar o jogo, após atualizar as propriedades. Testar duplicação, erro e reentrada no callback.

### 4. Aplicar o mundo de forma atômica

- Descartar snapshots e fragmentos da tentativa antes da confirmação. Depois, filtrar sala e época e rejeitar ticks antigos ou repetidos antes de alterar a visão do jogo. Diferenciar primeiro tick zero de um zero tardio. Separar o último tick aplicado da referência confirmada por ACK.
- Com deltas, remontar até dois ticks simultâneos, no máximo 64 fragmentos e 72.192 bytes lógicos por tick, em datagramas de até 1.200 bytes. Conferir escopo, tick, ACK, contagem, índices e conteúdo de duplicatas antes de publicar. Nada parcial avança ACK ou gera eventos.
- O snapshot lista as entidades ativas. Mesclar nomes, propriedades e globais omitidos no delta sobre uma referência válida da mesma sessão. Um keyframe substitui o estado dinâmico. Sem referência utilizável, descartar o delta e solicitar `request_keyframe` com tentativas limitadas. ACK zero sozinho não limpa a referência do servidor.
- Com obstáculos versionados, manter a última geometria completa até concluir a nova versão. Comparar versões com aritmética modular de 32 bits, recuperar partes ausentes e aceitar a limpeza explícita. A ausência de geometria no snapshot compacto é normal.

### 5. Separar os relógios e as confirmações

Iniciar heartbeat e watchdog ao confirmar a sessão. Apenas tráfego válido da sessão atual renova atividade. Com deltas, comunicar o maior tick aplicado da referência atual a cada 150–200 ms mesmo em repouso. Manter um prazo de sincronização independente em `AWAITING_STATE`. Pongs não o renovam. Encerrar tentativas esgotadas e impedir ciclos infinitos.

Nos perfis com escopo, usar `ack_movement_sequence_id` do estado aplicado para retirar comandos consumidos, inclusive recusados pela Lua. Seguir o R-07 para escolher entre correção posicional e reaplicação de entradas posteriores elegíveis sobre o estado autoritativo. Aplicar a suavização da ADR-0001 ao erro residual. Medir RTT de transporte só por Pong correlacionado, descontando `server_hold_us` e informando `client_rtt_us` no ping seguinte. Separar latência de admissão, perdas e jitter. Nunca registrar convites ou tokens.

## Alternativas e consequências

Vincular pelo primeiro nome falha com homônimos. Usar apenas `my_entity_id` para controlar a conexão confunde demora do mundo com perda da sessão. A separação proposta exige estado privado e limites explícitos de memória e tempo. Permite manter a sessão durante a recuperação e expor ao jogo somente estados completos. As cinco decisões estão aprovadas individualmente. A ADR e o [plano](../../specs/phase7-block2-sdk-wan-plan.md#review-boundary) seguem em revisão consolidada. Este rascunho não autoriza implementação.
