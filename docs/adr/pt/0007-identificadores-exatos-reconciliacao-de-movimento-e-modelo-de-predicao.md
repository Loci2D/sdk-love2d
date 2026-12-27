# ADR 0007: Identificadores Exatos, Reconciliação de Movimento e Modelo de Predição

[English](../en/0007-exact-identifiers-movement-reconciliation-and-prediction-model.md)

## Status

- **Status:** Aceito (Fase 7, Bloco 2 — implementação pendente)
- **Data:** 2026-12-27 (base de decisão: 2026-12-26)
- **Emenda:** [ADR 0001](0001-predicao-no-cliente-e-interpolacao-de-snapshots.md)
- **Preserva:** [ADR 0003](0003-confiabilidade-uplink-e-calibracao-horizonte-wifi.md)
- **Relaciona-se com:** [ADR 0004](0004-api-publica-identidade-autoritativa-e-compatibilidade.md), [ADR 0006](0006-maquina-de-estados-de-sessao-sincronizacao-e-notificacoes.md), [ADR 0009](0009-fronteira-de-determinismo-e-reprodutibilidade-do-sdk.md)

## Contexto

No SDK `v0.6.9`, a reconciliação local depende apenas de suavização exponencial de posição, sem rastrear confirmações de movimento. Sob latência, jitter e perda de pacotes WAN, o cliente não sabe quais entradas o servidor já consumiu, e um processo reiniciado pode herdar acidentalmente uma sequência de movimento maior vinda de uma execução anterior.

Além disso, números Lua não representam valores completos `uint64` sem perda de precisão, e reexecutar o callback ao vivo `set_prediction_handler(fn)` em cópias históricas é inseguro porque handlers de jogo podem ler estado mutável ou disparar efeitos colaterais.

## Decisão

### 1. Identificadores exatos e inicialização de sequência de movimento
- **Representação híbrida sem perda de precisão:** Preservar valores `uint64` exatos em codecs, chaves, consultas, callbacks e ordenação. Manter IDs pequenos seguros como números Lua e expor valores maiores como strings decimais canônicas sem vazar prefixos internos do adaptador protobuf.
- **Inicialização segura após reinício:** Em retomada com escopo e continuidade incerta, usar o tick do primeiro `Pong` correlacionado como limite inferior e inicializar a partir do ACK de movimento de um snapshot completo estritamente mais novo contendo o jogador local. Diante de contradições persistentes de ACK futuro de movimento, permitir um único rebind limitado por incidente, reiniciando a sequência apenas após confirmar a mesma sessão em nova época.

### 2. Reconciliação temporal e separação visual
- **Retirada por ACK de movimento:** Retirar envios pendentes de movimento estritamente por confirmações validadas de movimento, inclusive comandos consumidos e recusados pela lógica autoritativa do servidor. ACKs de snapshot e correlação de `Pong` permanecem separados.
- **Separação entre tempo de envio, passo e snapshot:** Rastrear envios reais, intervalos locais simulados e estimativas de instante de snapshot por vínculo usando diferenças exatas de tick e a taxa da sala. Reaplicar o sufixo elegível não confirmado sobre o estado autoritativo antes da suavização; suportar hook opcional `align(state, delta_seconds, context)` no modelo quando um tick do servidor cair entre passos locais. Manter a retenção do histórico independente do horizonte de extrapolação.
- **Física vs. apresentação:** Em modos com reaplicação, aplicar correções físicas autoritativas imediatamente e suavizar apenas o deslocamento visual (`x`/`y` posição apresentada; `vx`/`vy` velocidade física por tick). Descartar o deslocamento visual ao perder continuidade visual.

### 3. Handlers ao vivo vs. modelo customizado reproduzível
- **Preservar handler legado:** Manter `set_prediction_handler(fn)` restrito a atualizações ao vivo com correção posicional legada.
- **Modelo de predição v1 isolado:** Oferecer `set_prediction_model(model)` para reaplicação determinística com contexto histórico capturado, padronizado em unidades de mundo e velocidades por segundo convertidas na fronteira do SDK. O modelo assume a resolução de colisão por padrão (com delegação opcional ao SDK ou desativação local) e combina-se com `set_movement_policy(fn)` independente, utilizável durante recuperação ou com predição desativada. Rastrear a geração do modelo separadamente da época de protocolo, manter contabilidade de rede entre trocas locais de modelo e isolar a geração em caso de exceção até reativação explícita.
- **Fallback, geometria e segurança de contexto:** Continuar capturando entradas elegíveis e contexto independente da trajetória durante fallback autoritativo para permitir recuperação em movimento contínuo. Validar reconstruções contra revisão de entrada ativa, vínculo, geração do modelo, âncora, histórico e instante alvo antes da publicação. Permitir que `capture_context` reporte indisponibilidade sem isolar o modelo, expor `view.geometry` imutável com escopo compartilhando revisões pelo histórico retido, verificar compatibilidade temporal da geometria entre atualizações de obstáculos e impedir que entradas recusadas retornem à física por reuso de contexto.

### 4. Movimento por destino, rejeições e limites de recursos
- **Envio único por destino:** Adicionar `loci.send_move_to_position(x, y)` com posse exclusiva da decisão de movimento para que paradas redundantes antigas não cancelem um destino novo. Enviar cada destino uma única vez (sem retransmissão automática com nova sequência). Manter navegação autoritativa por padrão; permitir predição no modelo v1 apenas com `predict_destination = true`.
- **Rejeições assíncronas limitadas:** Correlacionar rejeições de gameplay independentemente da retirada por ACK, por idade e quantidade, entregar `on_intent_rejected(reason)` uma única vez, excluir efeitos especulativos recusados e reconstruir a trajetória quando houver evidência suficiente sem sobrescrever decisões mais recentes.
- **Limites independentes de recursos:** Limitar separadamente histórico de movimentos, intervalos simulados, contexto retido e trabalho de reaplicação. Perda de histórico cria lacuna de continuidade e orçamento esgotado permite nova tentativa em atualização elegível posterior; nenhum caso justifica publicação parcial ou desconexão forçada.

## Alternativas Consideradas

- **Converter todos os `uint64` em números Lua ou expor prefixos de codec:** Rejeitada porque ponto flutuante pode fundir identidades distintas e prefixos internos acoplam jogos a uma biblioteca protobuf específica.
- **Reexecutar `set_prediction_handler(fn)` em cópias de entidades:** Rejeitada porque handlers ao vivo podem consultar estado mutável ou causar efeitos colaterais indesejados quando chamados várias vezes.
- **Suavizar coordenadas físicas diretamente:** Rejeitada porque misturar erro visual na simulação corrompe colisões e distorce o erro físico medido.
- **Retransmitir `MoveToPositionIntent` automaticamente em caso de perda:** Rejeitada porque reenviar um destino com nova sequência pode reiniciar rotas no servidor e reexecutar lógica do jogo.

## Consequências

- **Positivo:** Reconciliação precisa por reaplicação de entrada funciona sob latência WAN sem acoplar o SDK à física específica do jogo.
- **Positivo:** Jogos legados preservam o comportamento atual do handler e podem migrar para o modelo reproduzível de forma independente.
- **Negativo / Compromissos:** Consumidores que adotarem reaplicação customizada precisam fornecer física determinística, sem efeitos colaterais, com contexto histórico limitado.
- **Negativo / Compromissos:** Falta de contexto, incerteza temporal de geometria ou esgotamento de orçamento podem levar temporariamente à apresentação autoritativa sem desconectar.

## Referências

- [Especificação de ciclo de vida da sessão — Identificadores exatos](../../specs/session-lifecycle-spec.md#d4-exact-identifiers)
- [Especificação de ciclo de vida da sessão — Inicialização de sequência de movimento](../../specs/session-lifecycle-spec.md#r-02-movement-sequence-initialization)
- [Especificação de predição e reconciliação de movimento](../../specs/prediction-reconciliation-spec.md)
- [Plano de entrega da Fase 7, Bloco 2](../../specs/phase7-block2-sdk-wan-plan.md)
