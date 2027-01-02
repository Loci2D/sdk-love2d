# Loci2D — Love2D Client SDK

> 🌐 *Read this in [English](README.md)*

O **Loci2D Love2D SDK** (`loci_client.lua`) é uma camada de abstração em alto nível projetada para permitir que desenvolvedores e estudantes construam jogos multiplayer no framework [LÖVE2D](https://love2d.org/) de forma extremamente simples, sem necessidade de lidar diretamente com sockets UDP, buffers binários de Protocol Buffers ou sincronização de ticks.

---

## Estrutura do SDK

```text
sdk-love2d/
├── loci.lua               # Ponto de entrada principal do módulo (`require("loci")`)
├── loci_client.lua        # Shim de retrocompatibilidade (`require("loci_client")`)
├── loci/                  # Implementação modular do SDK
│   ├── init.lua           # Fachada pública da API e orquestrador
│   ├── entity.lua         # Metatabela Entity, auto-casting de propriedades e queries
│   ├── obstacle.lua       # Metatabela Obstacle, helpers de bounds e queries espaciais
│   ├── network/           # Transporte UDP, schema Protobuf e despacho de protocolos
│   ├── netcode/           # Buffer de snapshots, interpolação, predição e reconciliação
│   └── telemetry/         # Telemetria Zero-GC RFC 3550, RTT, overlay HUD e exportador CSV
├── test_sdk.lua          # Suíte de testes unitários para validar o SDK localmente
├── AI_REFERENCE.md       # Referência compacta de API formatada para LLMs/Agentes de IA
├── lib/
│   ├── game_packets.proto # Definição dos pacotes Protobuf do Loci2D
│   ├── game_packets.pb    # Descritor binário pré-compilado (carregamento ultra-rápido)
│   ├── protoc.lua         # Parser Protobuf puro em Lua (fallback para parsing dinâmico)
│   └── network_stats.lua  # Shim de retrocompatibilidade para telemetria
└── docs/
    ├── index.html         # Guia visual interativo para desenvolvimento no Love2D
    └── server_scripts.html# Guia didático para criação de regras de jogo no servidor
```

---

## Como Funciona a Carga de Protocolo

Os dois formatos exigem o módulo nativo `pb`. O SDK procura primeiro `game_packets.proto` e usa `game_packets.pb` quando o texto está ausente. Informe um diretório em `base_path` para limitar a busca a ele. O descritor selecionado deve atender ao contrato da v0.7.1 mesmo para servidores antigos. Se o schema estiver ausente ou for incompatível, `connect` e `resume` retornam `false` antes de enviar dados ou alterar a sessão atual. Corrija o caminho e tente de novo.

IDs de entidades e obstáculos, chaves de callbacks e ticks de snapshots são números até `9007199254740991` e strings decimais canônicas acima desse limite até `18446744073709551615`. Preserve essas chaves. Converter uma string grande com `tonumber` pode fazer dois IDs diferentes parecerem iguais.

## Admissão e migração

`connect(host, port, player_name, base_path, tick_rate, session_token)` e `resume(host, port, player_name, session_token, base_path, tick_rate)` mantêm a ordem dos argumentos. Tanto `connect_with` quanto `resume_with` aceitam os mesmos campos nomeados, inclusive `base_path`, `tick_rate` e `session_token` opcionais.

```lua
local ok, code = loci.connect_with({
    host = "127.0.0.1", port = 8080, player_name = "Twin",
    room_id = 0, access_token = invite, compatibility = "strict"
})
```

O retorno `true` indica que a operação começou localmente. Durante uma substituição, a sessão anterior continua jogável até a confirmação. Depois, o jogador fica indisponível até um estado completo conter o PLAYER atribuído. Consulte `get_my_entity()` para verificar a prontidão. Trate falhas terminais em `on_connection_failed(code, reason, context)`. Consulte os campos `operation`, `phase`, `session_retained` e `retrying` de `context`. Falhas locais retornam `false, code` de forma síncrona. O LÖVE fornece o relógio monotônico. Nos testes sem LÖVE, injete uma fonte em segundos com `loci._clock = require("loci.clock").new(source)` antes da conexão.

A sala 0 seleciona a sala padrão do servidor. Guarde `get_session_token()` junto com host, porta e sala confirmada por `get_room_id()`, que retorna nil se a sala for desconhecida. `resume` pode reutilizar a credencial ativa nesse destino. `set_session_token(token)` reserva uma credencial para a próxima chamada explícita e nil limpa essa reserva. O getter prioriza a credencial ativa. Mantenha o convite (`access_token`) separado.

O padrão exige a identidade da v0.7.1. Para servidores antigos, selecione `compatibility = "legacy"` antes da conexão. Na ausência de ID, apenas um PLAYER com nome exatamente igual pode assumir a identidade local. Homônimos geram erro. Sem sala e época, o reúso de endereço permanece ambíguo. Conexões estritas anunciam as duas capacidades da v0.7.1 (máscara 3). Conexões em modo legado usam snapshots completos (máscara 0). Na retomada com escopo e sem histórico local confiável de sequência, o SDK espera um Pong correlacionado e um estado completo posterior com o jogador. Sem escopo, uma retomada incerta falha com `sequence_unavailable`.

### Snapshots e obstáculos

O SDK publica um tick após validar o snapshot inteiro e integrar os deltas aplicáveis. Confirma os ticks aplicados mesmo sem entrada do jogador. As listas de entidades e obstáculos seguem a ordem numérica crescente dos IDs. `get_snapshot_buffer()` devolve uma cópia das posições e velocidades autoritativas recentes, em unidades do mundo e unidades por tick. Use `x` e `y` para desenhar.

Um snapshot compacto pode chegar antes dos fragmentos da geometria. O SDK mantém visível a última geometria completa, solicita os dados ausentes e pausa a predição que depende de colisões. Os comandos continuam disponíveis enquanto houver controle do jogador. Só uma revisão vazia completa limpa a geometria versionada. Exceder a capacidade ou esgotar a recuperação encerra a sessão com `obstacle_sync_failed` na fase `obstacles`.

### Movimento e predição

Use `loci.send_move(dx, dy)` para escolher uma direção e `loci.send_move(0, 0)` para parar. O SDK repete a direção a cada 100 ms e envia a parada até três vezes em 500 ms, com intervalo mínimo de 30 ms. Após essa rajada, se um snapshot autoritativo posterior ainda reportar velocidade acima de `0.05` u/tick e a parada não tiver sido confirmada nem recusada, o SDK reconcilia usando `loci.netcode.stop_reconcile_interval` (padrão `0.150` s, ajustado pelo RTT até `0.500` s; `<= 0` ou `false` desabilita). Em vínculos com escopo, `ack_movement_sequence_id` encerra a reconciliação imediatamente para preservar inércia e knockback; vínculos legados sem escopo têm teto de 12 tentativas. Para cada clique, chame `local ok, codigo = loci.send_move_to_position(x, y)` uma vez. Passe coordenadas absolutas do mundo entre −32768 e 2147483647/65536. A conversão para I16F16 arredonda para baixo. O retorno verdadeiro indica aceitação local. A perda do destino pode manter o movimento anterior no servidor. A nova decisão cancela comandos pendentes e repetições anteriores. O ACK confirma consumo mesmo com recusa do Lua.

Desenhe com `x, y` e use `vx, vy` físicos por tick para animação. Os quatro campos `server_*` refletem o mesmo snapshot. A câmera e a suavização visual ficam fora da simulação. Configure o `tick_rate` da sala. Com escopo, a predição padrão reconstrói intervalos elegíveis após cada snapshot aplicado. Falta de histórico, tempo incerto ou geometria incompatível podem suspender a predição com os controles ainda disponíveis. Sem escopo, a correção é posicional.

* `loci.set_movement_policy(function(view, input) return true end)` autoriza movimentos independentemente da predição. Retorne um booleano. Erros e respostas inválidas bloqueiam o comando. Passe nil para retirar a política.
* `loci.set_prediction_handler(fn)` mantém `fn(entity, dx, dy, dt)` apenas na simulação ao vivo. Para replay, migre para `loci.set_prediction_model(model)`. Ambos restauram o padrão com nil. Use `loci.netcode.prediction_enabled = false` para exibir o estado do servidor.
* O modelo exige `version=1` e `simulate(state,input,dt,context)`. Retorne uma nova tabela com exatamente quatro números finitos `x,y,vx,vy`, em unidades do mundo e unidades **por segundo**. Aplique efeitos apenas para o comando correspondente. Em `continue`, preserve a trajetória sem iniciar direção, destino ou parada. Use `predict_destination=true` só se puder reproduzir o movimento. Escolha um `collision_mode` entre `model` (padrão), `sdk` e `none`.
* O callback opcional `capture_context(view,input,dt)` retorna dados simples limitados ou `nil,"unavailable"`. Leia as propriedades e a geometria completa na chamada. Inclua `view.geometry` no contexto para leituras históricas via `:count()` e `:get(i)`. O alinhamento opcional `align(state,delta_seconds,context)` continua a trajetória por até 50 ms e também aceita recusa explícita. A simulação sempre exige cinemática válida. Exceções e resultados cinemáticos inválidos isolam o modelo até novo registro. Use apenas os argumentos fornecidos. Efeitos externos são irreversíveis.

O repositório-fonte inclui exemplos em `examples/slice5/` (`acceleration.lua`, `geometry.lua`, `keyboard.lua`, `click.lua`, `mixed.lua`) e testes dirigidos em `tests/slice5/README.md`.

### Recuperação e controles

A admissão inicial e a retomada explícita permitem cinco tentativas em 4 segundos. Depois que o jogador já pôde jogar, uma perda de transporte dispara `on_connection_lost(reason, context)`. Consulte `context.retrying` para saber se a recuperação está em andamento. A reconexão automática comum admite nove tentativas em 8 segundos a partir da detecção. A confirmação encerra as tentativas e abre uma janela independente de 5 segundos para sincronizar. Pongs podem manter o transporte ativo além dos 4 segundos do watchdog e ainda assim ocorrer `sync_timeout`.

Após 500 ms sem progresso do mundo, o SDK suspende os comandos e tenta parar uma direção ativa se a sequência for segura. O desaparecimento do jogador ou um conflito de sequência confirmado também suspende o controle. O mundo pode continuar visível. Um conflito permite uma transferência limitada para uma nova época. O servidor pode continuar movendo o avatar até receber um comando novo.

`loci.get_input_revision()` retorna `nil` quando `get_my_entity()` está indisponível. A cada retorno ao jogo, o SDK publica um novo valor opaco antes dos callbacks. Compare apenas por igualdade. A leitura não consome o valor. Jogos que enviam apenas mudanças de direção podem perder uma interrupção e recuperação no mesmo `update` se consultarem apenas o jogador.

```lua
-- Preserve ultima_revisao entre quadros. Execute após loci.update(dt).
local revisao = loci.get_input_revision()
if revisao and controles_ativos and (revisao ~= ultima_revisao or direcao_mudou) then
    local dx, dy = ler_direcao_atual() -- inclua (0, 0) ao soltar o controle
    loci.send_move(dx, dy)
    ultima_revisao = revisao
end
```

Combine essa verificação com qualquer solicitação de nova leitura feita por `on_reconnected`. A recuperação no mesmo vínculo pode ser silenciosa. Não repita uma direção salva nem ações pontuais. As instruções dos testes de contrato e UDP de recuperação ficam em `tests/slice3/README.md` no repositório.

---

## Pré-requisitos

Se você já executou o script de verificação na raiz (`./tools/setup_environment.sh`), o Love2D já deve estar pronto. Caso contrário:

1. **LÖVE 11.x+**: Instalado no seu sistema ([love2d.org](https://love2d.org/)).
2. **lua-protobuf (`pb`)**: Módulo binário C/Lua responsável pelo encode/decode binário rápido dos pacotes Protobuf.
   * **Linux:** `sudo luarocks install lua-protobuf` (ou fornecer o arquivo `pb.so` na pasta `lib/`).
   * **Windows:** Colocar `pb.dll` na pasta do jogo ou na pasta `lib/`.
   * **macOS:** `luarocks install lua-protobuf`.

---

## Testando o SDK Localmente

Antes de rodar seu jogo no Love2D, você pode validar a integridade de todas as abstrações (metatabelas de `Entity`, conversão tipada de propriedades, consultas em raio e despacho de eventos) executando:

```bash
lua test_sdk.lua
```

Se o ambiente estiver correto, você verá a mensagem:
```text
All loci_client.lua SDK unit tests passed successfully!
```

---

## Exemplo Rápido de Integração

```lua
-- main.lua
package.path = package.path .. ";./loci2d/?.lua;./?.lua"
local loci = require("loci_client")

function love.load()
    -- Conecta ao servidor autoritativo
    loci.connect("127.0.0.1", 8080, "Player1")

    loci.on_action_cast = function(entity, ability_id, dir_x, dir_y)
        print("Habilidade disparada por entidade:", entity.id)
    end
end

function love.update(dt)
    -- Processa pacotes de rede e interpola entidades
    loci.update(dt)

    -- Envia movimento
    local dx, dy = 0, 0
    if love.keyboard.isDown("w") then dy = -1 end
    if love.keyboard.isDown("s") then dy = 1 end
    if love.keyboard.isDown("a") then dx = -1 end
    if love.keyboard.isDown("d") then dx = 1 end
    loci.send_move(dx, dy)
end

function love.draw()
    for _, entity in ipairs(loci.get_entities()) do
        if entity:is_local_player() then
            love.graphics.setColor(0.3, 0.6, 1.0)
        else
            love.graphics.setColor(0.3, 0.8, 0.4)
        end
        love.graphics.circle("fill", entity.x, entity.y, 16)
    end
    -- Desenha overlay de telemetria se ativo (F3)
    loci.draw()
end

function love.keypressed(key)
    loci.keypressed(key) -- F3: Alterna HUD | F4: Exporta CSV
end

function love.quit()
    loci.quit()
    loci.disconnect("Jogo fechado")
end
```

---

## API de Ações e Mira

- `loci.send_action(ability_id, dir_x, dir_y, [preserve_magnitude])`: Envia uma intenção de conjuração de habilidade. Por padrão, `(dir_x, dir_y)` é normalizado para comprimento unitário (`1.0`). Passe `preserve_magnitude = true` para preservar magnitudes em `(0, 1]` fazendo clamp seguro quando `len > 1.0`.
- `loci.send_action_scaled(ability_id, dir_x, dir_y)`: Atalho equivalente a `loci.send_action(ability_id, dir_x, dir_y, true)`. Preserva a magnitude da mira em `(0, 1]` (limitando `len > 1.0` para `1.0`) para habilidades de área com alcance variável (ex.: mira analógica/touch).
- `loci.send_action_at_position(ability_id, target_world_x, target_world_y)`: Calcula a direção a partir da entidade local até `(target_world_x, target_world_y)` e chama `loci.send_action`.
- `loci.send_action_direction(ability_id, dir_x, dir_y)`: Alias explícito de disparo direcional para `loci.send_action`.

```lua
-- Exemplo: conjurar habilidade de área a 60% do alcance máximo para a direita
loci.send_action_scaled(2, 0.6, 0.0)
```

---

## Telemetria de Rede e Validação Localhost (`tc`/`netem`)

O SDK mede o RTT em ms por Pong correlacionado e desconta uma vez o tempo de processamento do servidor. Confira `loci.get_network_stats().rtt_available`. O buffer circular FIFO do CSV comporta 18.000 registros por padrão (10 min a 30 Hz, alocado sob demanda e configurável via `NetworkStats.new({ max_csv_rows = ... })` ou `loci.network_stats:set_max_csv_rows(n)`) e deixa RTT e jitter em branco quando indisponíveis. Ao atingir o limite, as linhas mais antigas são descartadas e contabilizadas em `csv_dropped`. O jitter usa a variação absoluta do RTT com peso 1/16. A perda estimada compara snapshots aplicados com ticks esperados desde o primeiro, incluindo as duas pontas. Publicações menos frequentes também produzem lacunas. Consulte `correction_error`, `keyframe_recovery_ms`, `geometry_recovery_ms` e `diagnostic` nas estatísticas. Mantenha 50 ms fixos em LAN ou ative `loci.netcode.adaptive_interpolation = true` para 66 a 120 ms.

* **F3**: Alterna a exibição do HUD em tela (`[REDE] Ping: 42ms (min: 35 | max: 85) | Jitter: 8.2ms | Loss: 1.2% | Tick: 30.1 Hz`).
* **F4**: Exporta log bruto para `logs/network_stats_<timestamp>.csv` (preserva o buffer para o restante da partida). Quando houver quedas, recuperações ou falhas terminais, um sidecar sanitizado `<base>_events.csv` é gravado ao lado distinguindo `snapshot_gap_ms` de `recovery_ms` (sem credenciais). Use `loci.export_network_events_csv([filepath])` para exportar o arquivo de eventos explicitamente.
* **Exportação ao Fechar**: Ative `loci.netcode.auto_export_csv_on_quit` antes de `loci.quit()`. Evita gravações duplicadas quando não há novas amostras ou eventos de conexão desde a última exportação bem-sucedida.

### Simulação em Localhost (Linux `tc`/`netem`)

Para validar as métricas em `127.0.0.1`, injete perturbações sintéticas no kernel do Linux:

* **Wi-Fi Estável (40ms latência, ±5ms jitter, 0.5% perda):**
  ```bash
  sudo tc qdisc add dev lo root netem delay 40ms 5ms loss 0.5%
  ```

* **Wi-Fi Congestionado (80ms latência, ±25ms jitter, 5% perda):**
  ```bash
  sudo tc qdisc add dev lo root netem delay 80ms 25ms loss 5%
  ```

* **Rajadas e Reordenação (60ms latência, 25% pacotes fora de ordem):**
  ```bash
  sudo tc qdisc add dev lo root netem delay 60ms 10ms reorder 25% 50%
  ```

* **Restaurar Localhost Normal (remover regras):**
  ```bash
  sudo tc qdisc del dev lo root
  ```

### Simulador Sintético de Rede Integrado

Você também pode simular Wi-Fi instável ou quedas de conexão diretamente pelo SDK (multiplataforma, sem precisar de `tc`):

```lua
-- Simular 60ms +/- 25ms de jitter (com entrega UDP fora de ordem) e 5% de perda
loci.netcode.simulate_latency = 0.060
loci.netcode.simulate_jitter = 0.025
loci.netcode.simulate_packet_loss = 0.05

-- Simular blecaute de 100% para testar connection_timeout e on_connection_lost
loci.netcode.simulate_packet_loss = 1.0
```

Consulte a documentação completa em `docs/index.html` abrindo no seu navegador.
