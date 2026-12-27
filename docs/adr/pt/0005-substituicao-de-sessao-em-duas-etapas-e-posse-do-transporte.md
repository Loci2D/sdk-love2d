# ADR 0005: Substituição de Sessão em Duas Etapas e Posse do Transporte

[English](../en/0005-two-stage-session-replacement-and-transport-ownership.md)

## Status

- **Status:** Aceito (Fase 7, Bloco 2 — implementação pendente)
- **Data:** 2026-12-27 (base de decisão: 2026-12-26)
- **Emenda:** [ADR 0002](0002-resiliencia-a-perda-de-pacotes-e-reconexao-automatica.md)
- **Relaciona-se com:** [ADR 0004](0004-api-publica-identidade-autoritativa-e-compatibilidade.md), [ADR 0006](0006-maquina-de-estados-de-sessao-sincronizacao-e-notificacoes.md)

## Contexto

No SDK `v0.6.9`, chamar `connect` reinicia o estado do cliente e fecha o socket UDP existente antes que o servidor confirme a nova tentativa. Se a substituição for rejeitada, apontar para uma sala cheia ou errada, ou expirar por timeout, o jogador perde uma sessão ativa saudável.

Ao mesmo tempo, os jogos consomem o SDK por uma única interface de módulo. Substituir uma sessão com segurança exige, portanto, separar uma tentativa em andamento do vínculo ativo confirmado sem obrigar os consumidores a gerenciar múltiplas instâncias jogáveis de cliente.

## Decisão

- **Instância pública única com substituição em duas etapas:** Manter uma única instância pública do SDK gerenciando no máximo um vínculo confirmado (A) e uma tentativa pendente (B), usando no máximo dois sockets UDP.
- **Posse de socket e isolamento por proprietário:** Uma reconexão no mesmo vínculo pode tomar emprestado o socket ativo. Uma admissão independente exige seu próprio socket candidato exclusivo, mesmo quando aponta para o mesmo endpoint. Isolar credenciais, temporizadores, filas, callbacks e gerações locais por proprietário; um socket compartilhado permanece aberto enquanto seu empréstimo válido precisar dele.
- **Promoção atômica na confirmação:** A continua elegível para jogar até B receber uma confirmação de handshake plenamente validada. Nesse instante, a autoridade transfere atomicamente para B e a materialização do mundo para B ocorre em seguida. Uma falha após a promoção nunca restaura A.
- **Continuidade e precedência:** Preservar continuidade comprovada no mesmo endereço e reiniciar estado obsoleto em uma nova época de sessão ou admissão independente. Operações explícitas do usuário têm prioridade sobre tentativas de recuperação automática.

## Alternativas Consideradas

- **Fechar A imediatamente ao iniciar B:** Rejeitada porque uma substituição rejeitada, não autorizada ou expirada destruiria uma sessão ativa jogável.
- **Atrasar a promoção até B concluir a materialização do mundo:** Rejeitada porque exigiria manter dois mundos materializados simultâneos e não permitiria desfazer um rebind já aceito pelo servidor.
- **Expor objetos de cliente multi-instância com sessões jogáveis simultâneas:** Rejeitada porque aumenta o custo de migração para jogos existentes além do necessário para uma substituição segura.

## Consequências

- **Positivo:** Substituições falhas ou rejeitadas mantêm a sessão ativa intacta e jogável enquanto ela permanecer válida remotamente sob seu próprio watchdog (um rebind aceito pelo servidor cuja resposta se perca pode já ter invalidado o endereço antigo remotamente).
- **Positivo:** Integrações existentes baseadas em instância única não precisam de refatoração estrutural para obter substituição segura.
- **Negativo / Compromissos:** O código interno de transporte precisa rastrear sockets, credenciais, temporizadores e gerações por proprietário e verificar a limpeza em substituições, falhas e desconexões.

## Referências

- [Especificação de ciclo de vida da sessão — Posse do transporte](../../specs/session-lifecycle-spec.md#d2-transport-ownership)
- [Especificação de ciclo de vida da sessão — Máquina de estados](../../specs/session-lifecycle-spec.md#session-and-synchronization-model)
- [Plano de entrega da Fase 7, Bloco 2](../../specs/phase7-block2-sdk-wan-plan.md)
