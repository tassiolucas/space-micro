# Protocolo sm.* (versão 1)

## Transporte

O mesmo do AI Micro Basic: coleção HID vendor (usage page `0xFF00`, usage `0x01`), **report ID 6**, 63 bytes de entrada e 63 de saída, por USB e por BLE (HID over GATT).

Cada report: `[0x02][len 1..61][len bytes]`. Uma mensagem JSON termina em `\n` e pode ocupar vários reports. Limite: 4096 bytes. No macOS/Windows o buffer enviado leva o report ID na frente (`[6] + 63 bytes`).

## App → teclado

| Método | params | Efeito |
|---|---|---|
| `sm.hello` | `{"app":"0.1.0"}` | **Heartbeat.** Liga o modo app por 3 s (`CONFIG_SM_HEARTBEAT_TIMEOUT_MS`). Resposta: `{family, firmware, protocol, transport, keys, battery?, charging, profile}` |
| `sm.lights` | `{"agents":[L\|null ×≤6], "ambient":L, "commands":L, "keys":[L\|null ×≤7]}` | LEDs. `L = {"c":0xRRGGBB, "b":0..1, "e":0..6, "s":0..1}` (efeitos: 0 off, 1 sólido, 2 cobra, 3 arco-íris, 4 respiração, 5 gradiente, 6 respiração suave). `null` mantém a luz atual. `commands` acende as 7 teclas de comando; `keys` (ordem ACT06..ACT12, ACT06 = ⚡) sobrescreve uma tecla cada, e `null` mantém a luz atual daquela tecla (um `L` parcial parte da luz de `commands`). Na mesma mensagem, `commands` vale primeiro e `keys` por cima; um `commands` sozinho volta as 7 ao mesmo valor. Todos os campos são opcionais: o app manda `{"ambient":L}` sozinho nos passos da transição de cor do anel. |
| `sm.ring` | `{"level":1..n, "count":n, "c":rgb, "ms":1500}` | Anel da base (8 LEDs) como medidor por `ms` (0 = fixo). |
| `sm.profile.set` | `{"n":1..3}` | Define e grava o perfil (sem piscar o anel). Resposta `result:null`; `n` inválido → erro `-32602`. |
| `sm.beep` | `{"hz":100..10000, "ms":0..2000}` | Bipe. |
| `sm.ble_forget` | — | Apaga o pareamento BLE. |
| `sys.version`, `device.status` | — | Herdados da base. O resultado de `device.status` ganhou `"profile":N`. |

Mensagens com `id` recebem `{"id":…,"result":…}` ou `{"id":…,"error":{"code","message"}}`. Sem `id`, nada volta.

## Teclado → app (só no modo app)

`{"method":"sm.in","params":{…}}`

| `t` | Campos | Observação |
|---|---|---|
| `key` | `i` 0..12, `d` 1/0 | 0–5 = agentes (AG00..AG05), 6–12 = ⚡ ✓ ⊗ ↗ 🎤 ✎ ↵ |
| `enc` | `v` ±1 | positivo = horário |
| `knob` | `d` | clique do knob |
| `joy` | `dir` up/down/left/right/center, `d` | 4 direções digitais |
| `touch` | `d` | no firmware, toque segurado sem outra entrada: ≥1,5 s troca o perfil (evento `sm.profile`) e ≥8 s apaga o pareamento BLE |
| `power` | `d` | botão de energia |

### Perfil

Ao trocar de perfil pelo touch (segurado ≥1,5 s sem outra entrada, no máximo uma vez por toque), o firmware grava o perfil na NVS (namespace `sm`, chave `profile`, 1..3, padrão 1), pisca o anel da base N vezes (1 branco, 2 ciano, 3 magenta) e, se o app estiver ligado, manda:

`{"method":"sm.profile","params":{"n":2}}` (o mesmo envelope de `sm.in`; o firmware também inclui os apelidos curtos `"m":"sm.profile","p":{"n":2}`, então o app pode ler qualquer um dos dois).

`sm.profile.set` e o perfil guardado não geram evento; o app lê o perfil atual em `sm.hello`/`device.status`.

## Ponte local (app ↔ Cursor)

Socket Unix `~/Library/Application Support/SpaceMicro/bridge.sock` (permissão 0600), uma linha JSON por mensagem.

- Hooks: `{"type":"hook","event":"stop","data":{…payload do hook do Cursor…}}`
- Extensão → app: `{"type":"hello","client":"cursor-extension","version":"0.1.0","workspace":[…]}` e `{"type":"result","id":n,"ok":true,…}`
- App → extensão: `{"type":"exec","id":n,"command":"…","args":[]}` e `{"type":"listCommands","id":n,"filter":"regex"}`
