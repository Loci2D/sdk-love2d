# ADR 0004 — Identidade local, sessão e sincronização WAN

**Proposta para discussão · Fase 7, Bloco 2 · 26/12/2026**

[English](../en/0004-local-identity-session-and-wan-sync.md) · [Plano e critérios K1–K8](../../specs/phase7-block2-sdk-wan-plan.md)

## Contexto e alcance

A [v0.7.1 do servidor](https://github.com/Loci2D/loci2d/releases/tag/v0.7.1) fornece `ServerResponse.entity_id` em `joined` e `resumed`. No SDK em `abffc6a`, [a busca pelo primeiro nome igual](../../../loci/init.lua#L478-L485) pode selecionar o avatar de outro jogador. [O transporte](../../../loci/network/transport.lua#L125-L167) usa a ausência do avatar para repetir o join. Assim, perder o primeiro snapshot após uma confirmação válida pode renovar o handshake e atrasar ainda mais a sincronização.

A [ADR-0022](https://github.com/Loci2D/loci2d/blob/v0.7.1/docs/adr/pt/0022-protocolo-unificado-v07-multi-sala-e-sincronizacao-wan.md) e o [plano B2-01, §§3–4](https://github.com/Loci2D/loci2d/blob/v0.7.1/docs/roadmap-specs/phase7-b2-01-authoritative-entity-id-plan.md#3-client-handoff-for-sdk-block-2) fixam o contrato. Esta proposta organiza as responsabilidades do SDK. Estende a [ADR-0001](0001-predicao-no-cliente-e-interpolacao-de-snapshots.md) na reconciliação e a [ADR-0002](0002-resiliencia-a-perda-de-pacotes-e-reconexao-automatica.md) nos temporizadores. Preserva a [ADR-0003](0003-confiabilidade-uplink-e-calibracao-horizonte-wifi.md) para retransmissão, parada e disponibilidade do jogador no callback. A integração do Arena pertence ao Bloco 3.

> **Estado da revisão.** As cinco decisões D1–D5 foram aprovadas individualmente. As revisões de R-01 a R-08, de RF-01 a RF-02, de SL-01 a SL-05, de SLC-01 a SLC-03, de PR-01 a PR-06, de PRC-01 a PRC-03, de PRCC-01 a PRCC-02 e de WAN-01 a WAN-04 foram incorporadas. A aprovação formal desta ADR e do plano de implementação está pendente. A referência continua sendo o SDK v0.6.9. As APIs descritas aqui são propostas.

## Como ler esta decisão

Esta ADR registra as escolhas arquiteturais e suas consequências. As especificações técnicas vinculadas definem as regras exatas, os limites iniciais e as matrizes de aceite de cada domínio. O [plano do Bloco 2](../../specs/phase7-block2-sdk-wan-plan.md#traceability) relaciona cada grupo de requisitos às entregas e aos testes. O [índice documental](../../README.pt-BR.md) distingue as propostas do SDK publicado.

## D1 — API pública e compatibilidade

**Parâmetros por operação.** Preservar `connect(host, port, player_name, base_path, tick_rate, session_token)` e `resume(host, port, player_name, session_token, base_path, tick_rate)`, inclusive as diferentes posições do token. Adicionar `connect_with(options)` e `resume_with(options)`. Todos os caminhos capturam parâmetros imutáveis da operação antes do envio e compartilham a lógica de admissão. O primeiro resultado booleano indica o início local. O jogo só pode começar após confirmação assíncrona e aplicação de um estado completo utilizável.

A tabela de opções permite acrescentar sala e convite sem alongar as assinaturas posicionais nem atribuir dois significados ao primeiro argumento. Guardar credenciais em configuração global permitiria que uma tentativa de substituição alterasse os dados usados pela sessão ativa.

Adotar `strict` como padrão. O servidor define a identidade por `ServerResponse.entity_id`. O jogo pode selecionar explicitamente `legacy` antes do envio. A resolução por nome exige um único jogador com o nome exato e só se aplica quando esse perfil carece de identidade autoritativa. Um homônimo não pode herdar o vínculo. Timeouts, campos ausentes e erros de esquema não podem flexibilizar a política do jogo.

A versão do servidor não pode ser deduzida com segurança da resposta. Versões distintas compartilham `SCHEMA_VERSION = 1`, uma negociação válida pode resultar em máscara zero e o protobuf pode omitir um ACK de movimento igual a zero. Uma resposta incompleta ou um timeout tampouco comprova que o servidor é antigo.

Separar o convite de admissão da credencial opaca de sessão. Restringir cada credencial ao destino pretendido. Expor a sala confirmada por `get_room_id()`. O SDK controla a negociação de capacidades. Separar identidade, escopo de transporte e compressão opcional permite que uma conexão com escopo mantenha ACK de movimento e Pong mesmo com máscara zero.

Consultar [chamadas públicas](../../specs/session-lifecycle-spec.md#d1-public-api) e [classificação dos perfis](../../specs/session-lifecycle-spec.md#r-03-compatibility-profiles).

## D2 — Substituição e propriedade do transporte

**Substituição em duas etapas.** Manter uma única instância pública com um vínculo confirmado A e uma tentativa pendente B, usando no máximo dois sockets. Uma reentrada no mesmo vínculo pode tomar emprestado o socket ativo. Uma admissão independente precisa de um candidato exclusivo, mesmo no mesmo destino. Isolar credenciais, temporizadores, filas, callbacks e gerações locais.

Manter a instância pública reduz o custo de migração dos jogos. Separar internamente a tentativa do vínculo confirmado basta para substituir uma sessão com segurança. Expor clientes instanciáveis com várias sessões jogáveis simultâneas exigiria uma decisão própria.

A continua jogável enquanto elegível até B receber uma confirmação plenamente validada. Transferir a autoridade atomicamente nesse instante. Materializar o mundo do novo jogador em seguida. Fechar A no início destruiria uma sessão utilizável se a substituição fosse rejeitada. Esperar até B ficar jogável exigiria dois mundos e não permitiria desfazer um rebind já aceito pelo servidor.

Preservar continuidade comprovada no mesmo endereço e reiniciar o estado obsoleto em nova época ou admissão independente. Uma falha após a promoção não restaura o vínculo anterior. Uma operação explícita do usuário tem prioridade sobre a recuperação automática. O socket compartilhado deve permanecer disponível enquanto a tentativa válida precisar dele.

Consultar [propriedade do transporte](../../specs/session-lifecycle-spec.md#d2-transport-ownership) e [máquina de estados](../../specs/session-lifecycle-spec.md#session-and-synchronization-model).

## D3 — Sincronização, recuperação e notificações

**Confirmação e prontidão distintas.** Usar os estados `DISCONNECTED`, `JOIN_PENDING`, `AWAITING_STATE` e `READY` por conexão. Usar apenas `my_entity_id` confundiria a ausência de um snapshot com a perda da conexão. Uma sessão confirmada pode trocar mensagens de controle enquanto o jogador permanece indisponível. Retornar `nil` em `get_my_entity()` até aplicar o estado com o jogador correto e concluir a inicialização de sequência quando necessária. Recuperar o progresso no mesmo vínculo não gera evento de reconexão.

**Controle do jogador.** A sessão pode continuar em `READY` e receber um mundo atualizado enquanto a sequência de movimento está comprometida. Ao confirmar a contradição, [suspender o controle local](../../specs/session-lifecycle-spec.md#slc-02-gameplay-availability) antes de qualquer efeito de gameplay. Manter a observação do mundo e o tráfego de controle elegível. O SDK não pode enviar uma parada segura nessa sequência, e a troca de época por si só não garante que o avatar tenha parado no servidor. Essa restrição independe da espera por snapshots e dispensa outro estado ou prazo.

**Continuidade da entrada.** Um jogo que só envia mudanças de direção pode não perceber que o SDK interrompeu o movimento e recuperou o jogador na mesma chamada de `update(dt)`. A última direção pode ter mudado durante a espera. Expor uma [revisão local opaca](../../specs/session-lifecycle-spec.md#sl-02-input-revision) por `get_input_revision()`. Enquanto o controle estiver indisponível, `get_my_entity()` e `get_input_revision()` retornam `nil`, inclusive durante a recuperação excepcional. Publicar o jogador e uma nova revisão juntos ao liberar o controle em `READY`, antes dos callbacks elegíveis. A leitura preserva o valor para outros observadores. Assim, o jogo pode reavaliar a entrada contínua no seu próprio ciclo, sem outro callback nem reenvio automático de comandos antigos.

Separar a atividade validada do transporte do progresso do mundo. Só a aplicação atômica de um novo snapshot válido faz o mundo avançar. Pongs podem sustentar a conexão enquanto a recuperação do mundo expira. Nunca repetir a admissão apenas pela ausência do jogador ou de um snapshot. Limitar a montagem de fragmentos, aplicar deltas apenas sobre uma referência utilizável e conservar a última geometria completa durante a substituição.

Usar prazos finitos independentes e um relógio monotônico comum. Após uma pausa, prevalece o menor prazo absoluto aplicável. Resolver empates exatos no vínculo pela tabela do RF-02. Um pacote processado no vencimento não pode reativar trabalho expirado. Resolver operações independentes separadamente e publicar o estado resultante antes dos callbacks elegíveis. Revalidar a propriedade após o retorno do código do jogo.

Cada prazo limita uma espera diferente, como obter confirmação, detectar silêncio ou recuperar o mundo. O SDK pode iniciar as tentativas com intervalos crescentes e limitados antes de conhecer o RTT. Prazos adaptativos exigem calibração WAN. Os limites locais independem dos tempos de inatividade e carência configurados pelo operador, que o protocolo não negocia.

Emitir uma notificação por transição. Preservar rejeição de comando, perda de conexão e `on_reconnected`. Adicionar `on_connection_failed` com códigos terminais estáveis e contexto sanitizado. Uma retomada explícita exige continuidade comprovada para notificar reconexão. A recuperação automática pode restaurar a jogabilidade por nova admissão. A perda da resposta inicial não transforma o primeiro ingresso em reconexão.

Uma contradição na sequência de movimento pode suspender o controle mesmo com o transporte ativo. A [recuperação excepcional](../../specs/session-lifecycle-spec.md#slc-03-exceptional-recovery-notifications) tem finalidade interna própria (`SEQUENCE_RECOVERY`). Ao devolver o controle, o SDK publica uma nova revisão de entrada. Só emite `on_reconnected` se essa tentativa sobreviveu à perda real da conexão anterior. Nesse caso, `auto_reconnect` identifica a recuperação no contexto público sem abrir outra janela de tentativas. O campo `retrying` informa se ainda há recuperação em curso na entrega da notificação.

Códigos estáveis permitem ao jogo localizar as mensagens sem interpretar texto livre. O contexto no último argumento dos callbacks de perda e falha distingue uma substituição malsucedida da perda da sessão ativa. Handlers Lua com assinaturas mais curtas podem ignorá-lo.

Consultar [prazos e capacidade](../../specs/session-lifecycle-spec.md#d3-deadlines-and-capacity), [progresso do mundo](../../specs/session-lifecycle-spec.md#r-01-world-progress), [callbacks](../../specs/session-lifecycle-spec.md#r-04-notifications-and-failures) e [precedência temporal](../../specs/session-lifecycle-spec.md#rf-02-deadline-precedence).

## D4 — Identificadores exatos e reconciliação de movimento

**Representação híbrida sem perda de precisão.** Preservar valores `uint64` exatos na codificação, nas chaves, consultas, callbacks e ordenação. Manter identificadores pequenos seguros como números e expor os maiores como strings decimais canônicas. Converter tudo para número Lua poderia fundir identidades distintas. Expor o prefixo interno do adaptador protobuf acoplaria os jogos a uma biblioteca específica.

Um processo reiniciado pode herdar uma sequência de movimento que nunca enviou. Um contador persistido pode estar desatualizado após uma falha. Exigir troca de endereço dependeria de credencial válida e confirmação de uma nova época. Na retomada com escopo e continuidade incerta, o primeiro Pong correlacionado fixa um limite inferior de tick. A inicialização única usa o ACK de movimento de um snapshot completo e aplicável com o jogador correto e tick estritamente maior. A ordem de chegada por UDP não garante essa relação. Como um movimento do processo anterior ainda pode chegar depois do Pong, uma [contradição persistente do ACK](../../specs/session-lifecycle-spec.md#sl-03-persistent-movement-ack-contradictions) permite uma única tentativa limitada de rebind por incidente, com reinício da sequência condicionado à confirmação da mesma sessão em nova época.

Em operação normal, somente ACKs de movimento validados retiram envios pendentes reais, inclusive comandos consumidos e recusados pela Lua. ACK de snapshot e correlação de Pong têm finalidades próprias.

Preservar a frequência de simulação local. Associar o comando aos intervalos realmente simulados e reaplicar a sequência posterior elegível sobre o estado autoritativo antes da suavização. Reenvios redundantes não acrescentam deslocamento. Uma sequência confirmada não permite inventar tempo simulado. Sessões sem escopo mantêm correção posicional sem fila dependente de ACK.

O ACK confirma o consumo de um movimento, inclusive quando o Lua recusa seu efeito. Uma direção mantida pode atravessar vários passos locais. Por isso, a [reconciliação temporal](../../specs/prediction-reconciliation-spec.md#pr-01-temporal-reconciliation) separa os envios, os intervalos simulados e a estimativa do instante de cada snapshot por vínculo. Usar diferenças exatas de ticks e a taxa da sala evita acumular o arredondamento de `WorldState.timestamp`. Escolher a primeira fronteira local igual ou posterior ao instante estimado preserva os passos originais. Continuar a partir do estado autoritativo sem repetir o comando consumido. Se o modelo não conseguir alinhar os estados ao mesmo instante, manter a apresentação autoritativa e medir a indisponibilidade. Calibrar a estimativa antes do aceite WAN.

Mesmo com taxas estáveis, o tick do servidor pode cair entre dois passos locais. O [alinhamento temporal](../../specs/prediction-reconciliation-spec.md#prc-01-temporal-alignment) reserva ao SDK a escolha da fronteira e ao modelo a evolução física até ela. O modelo v1 pode oferecer `align(state, delta_seconds, context)` para esse trecho, sem alterar `simulate` nem repetir a entrada. Na fronteira exata, a função é dispensável. Se o trecho for necessário e o modelo não puder reproduzi-lo com o contexto histórico, manter a apresentação autoritativa. Cada chamada consome uma integração do orçamento de reaplicação. O tempo indisponível reduz a cobertura WAN durante os períodos elegíveis.

O horizonte de predição limita por quanto tempo o SDK extrapola o movimento. Reter o histórico por mais tempo permite interpretar ACKs tardios mesmo depois de suspender a extrapolação.

Preservar `set_prediction_handler(fn)` nas atualizações normais. Um handler pode consultar um mundo mutável ou disparar efeitos, portanto executá-lo novamente sobre uma cópia da entidade seria inseguro. Oferecer `set_prediction_model(model)` para simulação isolada e reproduzível com contexto capturado. O consumidor define a física do jogo. O SDK controla elegibilidade de rede, ACKs, histórico e publicação.

O [contrato de predição v1](../../specs/prediction-reconciliation-spec.md#pr-04-custom-prediction-model-contract) padroniza `x`, `y`, `vx` e `vy` em unidades de mundo e velocidades por segundo. O SDK converte as velocidades por tick na fronteira do modelo para preservar os consumidores existentes. O jogo fornece o contexto histórico e controla a integração e a velocidade. A resolução de colisões pertence ao modelo por padrão e pode ser delegada ao SDK ou desativada localmente. Registrar a autorização de movimento separadamente com `loci.set_movement_policy(fn)` permite aplicar as mesmas restrições quando a predição estiver desativada ou em recuperação.

Separar a geração do modelo da operação e da época de protocolo. Preservar o histórico de rede nas trocas locais. Retomar quando a faixa de sequências afetada estiver coberta e o histórico posterior permanecer íntegro. Exigir uma fila vazia poderia suspender a predição indefinidamente durante movimento contínuo. Uma exceção do modelo isola a geração defeituosa até reativação explícita.

Durante a [recuperação autoritativa](../../specs/prediction-reconciliation-spec.md#pr-02-history-during-authoritative-fallback), separar captura, integração e publicação. Enquanto o controle estiver disponível, preservar os comandos, os passos locais e o contexto independente da trajetória. Calcular os efeitos físicos a partir do estado autoritativo e do contexto histórico na reconstrução. Só a perda efetiva de dados necessários amplia a lacuna. Assim, novos movimentos íntegros permitem recuperar a predição mesmo com entrada contínua. Cada impedimento precisa ser resolvido antes de publicar o resultado.

O controle pode ser suspenso e restaurado na mesma atualização, com o mesmo vínculo e modelo. Para [validar uma reconstrução](../../specs/prediction-reconciliation-spec.md#pr-03-reconstruction-validity), reutilizar a revisão interna de entrada do SL-02 junto com o vínculo e seu responsável, a geração do modelo, o estado autoritativo de origem, o histórico necessário e o instante de comparação. Revalidar após chamadas ao jogo e antes da publicação. Se o trabalho perder a validade, descartar o resultado, preservar os dados ainda elegíveis e contabilizar o processamento já realizado. Uma nova tentativa parte do estado autoritativo aplicável.

A [separação entre física e apresentação](../../specs/prediction-reconciliation-spec.md#pr-05-physical-state-and-visual-smoothing) refina a [ADR 0001](0001-predicao-no-cliente-e-interpolacao-de-snapshots.md). Preservar a posição e a velocidade do mesmo snapshot autoritativo no histórico. Nos modos com reaplicação, corrigir a simulação imediatamente e suavizar apenas o deslocamento visual. Assim, a suavização não altera a próxima colisão nem o erro físico medido. Manter `x` e `y` como posição apresentada e `vx` e `vy` como velocidade física por tick. Descartar o deslocamento ao perder a continuidade visual e preservar o comportamento do handler legado.

Oferecer [movimento por destino](../../specs/prediction-reconciliation-spec.md#pr-06-destination-movement) com `loci.send_move_to_position(x, y)`. A decisão vigente controla os próximos envios para que uma parada redundante antiga não cancele um destino novo. Enviar cada destino uma única vez, pois repetir a solicitação com nova sequência pode reiniciar a rota e executar novamente a lógica do jogo. A perda do datagrama pode deixar o movimento anterior ativo no servidor. O ACK compartilhado confirma consumo, sem garantir aceitação ou chegada. Manter a navegação autoritativa por padrão e permitir predição no modelo v1 somente com `predict_destination = true` e contexto reproduzível.

Uma [rejeição de movimento](../../specs/prediction-reconciliation-spec.md#prc-02-asynchronous-gameplay-rejection) pode chegar antes ou depois do snapshot que cobre o envio. Manter a correlação por tempo e quantidade limitados, independentemente da retirada pelo ACK, para entregar `on_intent_rejected(reason)` uma única vez enquanto houver comprovação. Excluir os efeitos especulativos atribuíveis ao envio recusado e reconstruir a trajetória a partir do estado autoritativo quando houver dados suficientes. Caso contrário, manter a apresentação autoritativa. A decisão vigente continua controlando os próximos envios. Assim, uma recusa atrasada não cancela uma direção nova nem provoca reenvio de destino.

O [contexto histórico](../../specs/prediction-reconciliation-spec.md#prc-03-historical-context-and-geometry) precisa reproduzir as condições do intervalo original. Permitir que `capture_context` devolva `nil, "unavailable"` sem isolar o modelo. Se faltar um dado necessário que não foi preservado, registrar a lacuna. Se apenas o acesso ao dado preservado estiver suspenso, aguardar sua recuperação. O SDK mantém a geometria imutável e oferece ao modelo v1 uma referência opaca em `view.geometry`, com leitura limitada aos callbacks autorizados. Compartilhar cada versão até a última referência evita copiar o mapa a cada passo. Contabilizar cada referência no contexto individual e cada recurso compartilhado uma vez no orçamento agregado do vínculo.

A chegada de um bloco de obstáculos pode decorrer de uma retransmissão. Para verificar a [compatibilidade temporal da geometria](../../specs/prediction-reconciliation-spec.md#prcc-01-temporal-geometry-compatibility), partir da versão do snapshot aplicado e avaliar cada trecho que depende dela, inclusive o alinhamento e os valores derivados do terreno. Atravessar uma mudança de versão exige evidência autoritativa que situe a transição em uma fronteira já registrada. Se houver dúvida, manter a apresentação autoritativa e preservar o histórico íntegro. Uma nova referência compatível pode permitir a retomada com o mesmo ACK. Medir separadamente a conclusão da montagem e a retomada da predição evita ocultar indisponibilidade após a reparação.

Uma aceleração calculada a partir de um comando recusado pode reaparecer mesmo quando o SDK exclui a entrada. Na [reutilização do contexto](../../specs/prediction-reconciliation-spec.md#prcc-02-context-reuse-after-input-changes), permitir que `capture_context` use a entrada original para selecionar dados externos. O SDK determina a entrada elegível de cada intervalo. O modelo aplica os efeitos correspondentes em `simulate` e preserva o movimento autoritativo em `align` sem iniciar outro comando. Como o SDK desconhece a semântica dos campos do jogo, verificar a equivalência física entre a recusa e a ausência do efeito recusado. Manter o retorno cinemático obrigatório em `simulate`.

Limitar de forma independente o histórico de movimentos, os intervalos, os contextos retidos e o trabalho de reaplicação. Perder dados necessários cria uma lacuna de continuidade. Esgotar o processamento com histórico íntegro permite tentar novamente em uma atualização elegível posterior. Nenhum dos casos justifica publicação parcial ou reconexão forçada.

Consultar [identificadores exatos](../../specs/session-lifecycle-spec.md#d4-exact-identifiers), [reinício do processo](../../specs/session-lifecycle-spec.md#r-02-movement-sequence-initialization) e [predição, orçamentos e ciclo de vida do modelo](../../specs/prediction-reconciliation-spec.md).

## D5 — Aceite WAN reutilizável

**Critérios por tipo de evidência.** Separar a correção funcional e a integridade obrigatória das evidências dos limites empíricos de qualidade e das medições diagnósticas. Estabelecer a referência LAN em cargas comparáveis. Congelar métodos, perfis, limites e programação de falhas aprovados antes do aceite cego com seeds distintas. Preservar tentativas reprovadas e documentar a recalibração.

Manter um buffer circular limitado em produção e um coletor incremental independente para QA. Uma exportação circular pode omitir falhas iniciais. Recalcular os resultados a partir de evidências completas e ordenadas, preservando métricas indisponíveis e distinguindo `PASS`, `FAIL` e `INVALID`. Apenas `PASS` libera o aceite obrigatório.

Os quatro artefatos podem concordar mesmo quando o SDK toma uma decisão errada. Na [avaliação independente](../../specs/wan-validation-spec.md#wan-01-independent-evaluation), usar um processo Python separado em QA para reconstruir cada contrato observável a partir de entradas congeladas e observações independentes. Manter referências pequenas e independentes da lógica de decisão do SDK. O executor supervisor verifica a conclusão e qualifica o avaliador com controles positivos e negativos. O jogo distribuído dispensa Python.

Quando o jogo e o simulador compartilham um gerador aleatório, chamadas do jogo podem mudar as condições de rede. Uma fila local também pode descartar trabalho antes da transmissão. Para [testes WAN reproduzíveis](../../specs/wan-validation-spec.md#wan-02-reproducible-network-simulation), congelar programações independentes por direção e aplicar falhas a cada datagrama aceito pelo transporte. Usar tempo virtual para controlar a ordem exata e um proxy UDP para verificar o roteamento real. Preservar o tráfego em trânsito durante trocas de sessão. Manter o simulador de desenvolvimento separado e desativar sua degradação durante a validação externa.

Medir o erro anterior à suavização em unidades de mundo junto com a cobertura de predição elegível. Avaliar separadamente recuperação controlada, RTT de transporte, tetos de recursos e desempenho diagnóstico sob estresse. Exercitar os dois runtimes Lua e ambos os descritores. Exigir integração UDP real com o SDK extraído e o servidor publicado, incluindo RoomManager.

Um mínimo fixo de amostras pode ser inalcançável com replicação mais lenta e ainda ocultar medições ausentes com replicação mais rápida. [Verificar a viabilidade antes do aceite](../../specs/wan-validation-spec.md#wan-03-sampling-and-eligibility). Preservar os mínimos de referência e congelar limites próprios para os demais cenários. Exigir todas as comparações que a referência independente classifica como obrigatórias e avaliar separadamente o tempo de predição ativa. Registrar a disponibilidade de commits por perfil para diagnóstico.

O cliente pode se recuperar de uma perda antes de precisar solicitar reparo. [Verificar o efeito previsto da falha](../../specs/wan-validation-spec.md#wan-04-controlled-recovery-episodes) de forma independente e reservar populações separadas para reparos explícitos de keyframe e de geometria. Manter controles específicos para recuperação natural e falha com prazo limitado. Exigir sucesso dentro dos prazos em todos os episódios recuperáveis antes de aceitar os percentis de latência. Medir a retomada da predição dependente separadamente da recuperação autoritativa.

Uma sessão pode passar nos testes funcionais e ainda apresentar correções perceptíveis. Suspender a predição nos trechos difíceis pode melhorar artificialmente os percentis de erro. A cobertura revela essa perda de serviço, e a escala e a física de cada jogo orientam a calibração dos limites.

Manter executor, simulador, coletor e avaliador independentes do Arena. Um segundo cenário genérico de movimento exercita outra física e escala. Cada jogo pode calibrar suas metas de qualidade preservando as garantias funcionais comuns.

Consultar [grupos de aceite](../../specs/wan-validation-spec.md#d5-wan-acceptance), [integridade das evidências](../../specs/wan-validation-spec.md#r-05-evidence-integrity) e [regras de medição](../../specs/wan-validation-spec.md#r-06-measurement-protocol).

## Consequências e escopo

- **Compatibilidade.** Jogos podem manter as chamadas existentes. Servidores que exigem o perfil legado precisam de seleção explícita pelo jogo.
- **Manutenção.** O SDK precisa controlar gerações, temporizadores, montagens de fragmentos e históricos por proprietário. Os testes devem verificar a liberação desses recursos em substituições, falhas e desconexões.
- **Continuidade.** Perda de histórico necessário, esgotamento do orçamento de reaplicação ou troca para um modelo incompatível podem exigir o uso temporário do estado autoritativo sem desconectar a sessão.
- **Responsabilidade do jogo.** Jogos que enviam apenas mudanças de direção precisam observar a revisão para detectar uma interrupção inteiramente contida em uma atualização. A reaplicação personalizada exige física determinística com contexto reproduzível e limitado. O handler anterior continua restrito à simulação ao vivo, com correção posicional. O jogo pode migrar o modelo separadamente.

A compatibilidade de rede segue o contrato publicado do servidor. A reaplicação local de comandos preserva o servidor e o formato `.loci`.

O [escopo da revisão](../../specs/phase7-block2-sdk-wan-plan.md#review-boundary) mantém implementação, calibração e release pendentes. A migração do Arena, as rodadas nos dois mapas, a verificação dos replays e o playtest remoto pertencem ao Bloco 3.
