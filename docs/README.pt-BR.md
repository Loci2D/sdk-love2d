# Documentação do SDK LÖVE do Loci2D

[English](README.md) · [README do projeto](../README.pt-BR.md)

## Uso do SDK atual

O Bloco 2 usa a v0.6.9 como referência. Para integrar o SDK, consulte o [README](../README.pt-BR.md), o [guia interativo](index.html), o [guia de scripts do servidor](server_scripts.html) e a [referência de API distribuída](../AI_REFERENCE.md). As APIs propostas abaixo aguardam aprovação e implementação.

## Planejamento da fase 7

Consulte a [ADR-0004](adr/pt/0004-identidade-local-sessao-e-sincronizacao-wan.md) para entender as escolhas e suas consequências. O [plano do Bloco 2](specs/phase7-block2-sdk-wan-plan.md) define a ordem das entregas. A [tabela de rastreabilidade](specs/phase7-block2-sdk-wan-plan.md#traceability) leva a cada grupo de requisitos e matriz de aceite. As especificações e o plano estão em inglês.

| Pergunta | Referência técnica |
|---|---|
| Quem controla o jogador, o socket e os prazos? Quando o jogo pode enviar comandos? | [Ciclo de vida da sessão](specs/session-lifecycle-spec.md) |
| Como reaplicar movimentos, trocar modelos e limitar os dados retidos? | [Predição e reconciliação](specs/prediction-reconciliation-spec.md) |
| Como avaliar cenários WAN, recuperação, cobertura e evidências? | [Validação WAN](specs/wan-validation-spec.md) |

Cada especificação define o comportamento técnico proposto e seus testes. O plano organiza a implementação e o aceite entre projetos. A calibração e a publicação são etapas posteriores.

## Decisões arquiteturais

- [ADR-0001](adr/pt/0001-predicao-no-cliente-e-interpolacao-de-snapshots.md) — Predição local e interpolação de snapshots
- [ADR-0002](adr/pt/0002-resiliencia-a-perda-de-pacotes-e-reconexao-automatica.md) — Resiliência e reconexão automática
- [ADR-0003](adr/pt/0003-confiabilidade-uplink-e-calibracao-horizonte-wifi.md) — Confiabilidade de comandos e recuperação
- [ADR-0004](adr/pt/0004-identidade-local-sessao-e-sincronizacao-wan.md) — Identidade local, ciclo de sessão e sincronização WAN

## Especificações técnicas anteriores

Os documentos aceitos de [compensação de latência](specs/latency-compensation-spec.md) e [resiliência de rede](specs/netcode-resilience-spec.md) explicam o projeto da v0.6.x. As notas de escopo indicam as mudanças propostas. Até a publicação correspondente, utilize o contrato do SDK distribuído.
