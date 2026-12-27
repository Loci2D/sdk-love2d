# Documentação do SDK LÖVE do Loci2D

[English](README.md) · [README do projeto](../README.pt-BR.md)

## Uso do SDK atual

O Bloco 2 usa a v0.6.9 como referência. Para integrar o SDK, consulte o [README](../README.pt-BR.md), o [guia interativo](index.html), o [guia de scripts do servidor](server_scripts.html) e a [referência de API distribuída](../AI_REFERENCE.md). As APIs aceitas da Fase 7 abaixo estão aprovadas para implementação e ainda não foram publicadas na v0.6.9.

## Planejamento da fase 7

Consulte as decisões aceitas [ADR-0004](adr/pt/0004-api-publica-identidade-autoritativa-e-compatibilidade.md) a [ADR-0009](adr/pt/0009-fronteira-de-determinismo-e-reprodutibilidade-do-sdk.md) listadas abaixo para entender as escolhas e suas consequências. O [plano do Bloco 2](specs/phase7-block2-sdk-wan-plan.md) define a ordem das entregas. A [tabela de rastreabilidade](specs/phase7-block2-sdk-wan-plan.md#traceability) leva a cada grupo de requisitos e matriz de aceite. As especificações e o plano estão em inglês.

| Pergunta | Referência técnica |
|---|---|
| Quem controla o jogador, o socket e os prazos? Quando o jogo pode enviar comandos? | [Ciclo de vida da sessão](specs/session-lifecycle-spec.md) |
| Como reaplicar movimentos, trocar modelos e limitar os dados retidos? | [Predição e reconciliação](specs/prediction-reconciliation-spec.md) |
| Como avaliar cenários WAN, recuperação, cobertura e evidências? | [Validação WAN](specs/wan-validation-spec.md) |

Cada especificação define o comportamento técnico aprovado e seus testes. O plano organiza a implementação e o aceite entre projetos. A calibração e a publicação são etapas posteriores.

## Decisões arquiteturais

- [ADR-0001](adr/pt/0001-predicao-no-cliente-e-interpolacao-de-snapshots.md) — Predição local e interpolação de snapshots
- [ADR-0002](adr/pt/0002-resiliencia-a-perda-de-pacotes-e-reconexao-automatica.md) — Resiliência e reconexão automática
- [ADR-0003](adr/pt/0003-confiabilidade-uplink-e-calibracao-horizonte-wifi.md) — Confiabilidade de comandos e recuperação
- [ADR-0004](adr/pt/0004-api-publica-identidade-autoritativa-e-compatibilidade.md) — API pública, identidade local autoritativa e política de compatibilidade *(Aceito — implementação pendente)*
- [ADR-0005](adr/pt/0005-substituicao-de-sessao-em-duas-etapas-e-posse-do-transporte.md) — Substituição de sessão em duas etapas e posse do transporte *(Aceito — implementação pendente)*
- [ADR-0006](adr/pt/0006-maquina-de-estados-de-sessao-sincronizacao-e-notificacoes.md) — Máquina de estados de sessão, sincronização e notificações *(Aceito — implementação pendente)*
- [ADR-0007](adr/pt/0007-identificadores-exatos-reconciliacao-de-movimento-e-modelo-de-predicao.md) — Identificadores exatos, reconciliação de movimento e modelo de predição *(Aceito — implementação pendente)*
- [ADR-0008](adr/pt/0008-validacao-wan-reutilizavel-e-integridade-de-evidencias.md) — Validação WAN reutilizável e integridade de evidências *(Aceito — implementação pendente)*
- [ADR-0009](adr/pt/0009-fronteira-de-determinismo-e-reprodutibilidade-do-sdk.md) — Fronteira de determinismo e contrato de reprodutibilidade do SDK *(Aceito — implementação pendente)*

## Especificações técnicas anteriores

Os documentos aceitos de [compensação de latência](specs/latency-compensation-spec.md) e [resiliência de rede](specs/netcode-resilience-spec.md) explicam o projeto da v0.6.x. As notas de escopo indicam as mudanças aceitas da Fase 7 pendentes de implementação. Até a publicação correspondente, utilize o contrato do SDK distribuído.
