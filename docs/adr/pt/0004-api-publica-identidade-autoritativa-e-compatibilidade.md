# ADR 0004: API Pública, Identidade Local Autoritativa e Política de Compatibilidade

[English](../en/0004-public-api-authoritative-identity-and-compatibility.md)

## Status

- **Status:** Aceito (Fase 7, Bloco 2 — implementação pendente)
- **Data:** 2026-12-27 (base de decisão: 2026-12-26)
- **Relaciona-se com:** [ADR 0001](0001-predicao-no-cliente-e-interpolacao-de-snapshots.md), [ADR 0002](0002-resiliencia-a-perda-de-pacotes-e-reconexao-automatica.md), [ADR 0003](0003-confiabilidade-uplink-e-calibracao-horizonte-wifi.md), `loci2d` ADR-0022

## Contexto

O servidor `v0.7.1` retorna `ServerResponse.entity_id` nos handshakes bem-sucedidos de `joined` e `resumed` para que cada cliente identifique seu próprio avatar sem ambiguidade. No SDK `v0.6.9`, o cliente escolhe a primeira entidade cujo nome de exibição coincide com o nome solicitado, permitindo que um homônimo herde o avatar, a câmera, o HUD e a predição local de outro jogador.

Ao mesmo tempo, servidores multi-sala exigem roteamento de sala e códigos de convite opcionais (`access_token`) separados das credenciais opacas de sessão (`session_token`). Como versões distintas do servidor compartilham `SCHEMA_VERSION = 1` e negociações válidas podem resultar em máscara zero ou omitir campos zerados na rede, o cliente não consegue inferir a versão do servidor nem flexibilizar a compatibilidade com segurança a partir de uma única resposta ou timeout.

## Decisão

- **Parâmetros por operação:** Preservar as assinaturas posicionais existentes `connect(host, port, player_name, base_path, tick_rate, session_token)` e `resume(host, port, player_name, session_token, base_path, tick_rate)`, incluindo as posições diferentes do token. Adicionar `connect_with(options)` e `resume_with(options)` para transportar seleção de sala, código de convite e opções de compatibilidade sem alongar as chamadas posicionais. Todos os caminhos capturam parâmetros imutáveis antes do envio e compartilham a mesma lógica de admissão; o retorno booleano síncrono indica apenas o início local, não a prontidão da sessão.
- **Identidade estrita por padrão:** Adotar `strict` como política padrão, na qual apenas um `ServerResponse.entity_id` validado estabelece a posse do jogador local. Selecionar `legacy` exige opção explícita antes do envio e permite correspondência exata por nome único de `PLAYER` apenas quando esse perfil carece de identidade autoritativa. Um homônimo nunca pode herdar a posse, e timeouts, campos ausentes ou erros de esquema nunca podem rebaixar a política.
- **Separação de credenciais e escopo de sala:** Manter convites de admissão (`access_token`) separados dos tokens opacos de sessão (`session_token`), restritos ao destino pretendido. Expor o ID da sala confirmada por meio de `get_room_id()`. Manter `get_session_token()` restrito ao vínculo confirmado ativo (ou à credencial preparada quando desconectado) e limitar `set_session_token(token)` a preparar credenciais para a próxima operação explícita, sem alterar uma sessão ativa nem uma tentativa em andamento.
- **Negociação de capacidades sob controle do SDK:** Manter as máscaras de capacidade internas ao SDK e separar identidade, escopo de transporte e compressão opcional para que uma conexão com escopo mantenha confirmações de movimento e tratamento correlacionado de `Pong` mesmo com máscara de recursos igual a zero.

## Alternativas Consideradas

- **Estender assinaturas posicionais ou sobrecarregar o primeiro argumento:** Rejeitada porque `connect` e `resume` já possuem posições incompatíveis para o token e novos parâmetros opcionais ficariam propensos a erro para os consumidores.
- **Armazenar credenciais ou política de compatibilidade em configuração global:** Rejeitada porque uma tentativa de substituição poderia sobrescrever credenciais ou políticas usadas pela sessão ativa.
- **Detectar automaticamente a versão do servidor ou recorrer silenciosamente ao nome:** Rejeitada porque versões de esquema compartilhadas, valores padrão omitidos no protobuf e timeouts tornam a detecção implícita não confiável e mascarariam incompatibilidades reais de servidor ou descritor.

## Consequências

- **Positivo:** Jogos existentes continuam funcionando sem alterações de assinatura, enquanto novas integrações ganham IDs de sala, convites e identidade inequívoca mesmo com nomes duplicados.
- **Positivo:** A política explícita de compatibilidade evita rebaixamentos silenciosos diante de servidores mal configurados ou descritores protobuf desatualizados.
- **Negativo / Compromissos:** Jogos que se conectam a servidores antigos sem `ServerResponse.entity_id` precisam ativar explicitamente o modo `legacy` antes do envio.

## Referências

- [Especificação de ciclo de vida da sessão — API pública](../../specs/session-lifecycle-spec.md#d1-public-api)
- [Especificação de ciclo de vida da sessão — Perfis de compatibilidade](../../specs/session-lifecycle-spec.md#r-03-compatibility-profiles)
- [Plano de entrega da Fase 7, Bloco 2](../../specs/phase7-block2-sdk-wan-plan.md)
- [`loci2d` ADR-0022 (v0.7.1)](https://github.com/Loci2D/loci2d/blob/v0.7.1/docs/adr/pt/0022-protocolo-unificado-v07-multi-sala-e-sincronizacao-wan.md)
- [`loci2d` plano de handoff do entity ID autoritativo](https://github.com/Loci2D/loci2d/blob/v0.7.1/docs/roadmap-specs/phase7-b2-01-authoritative-entity-id-plan.md#3-client-handoff-for-sdk-block-2)
