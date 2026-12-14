# Protocolo pk.* (versão 1)

## Transporte

O mesmo do AI Micro Basic: coleção HID vendor (usage page `0xFF00`, usage `0x01`), **report ID 6**, 63 bytes de entrada e 63 de saída, por USB e por BLE (HID over GATT).

Cada report: `[0x02][len 1..61][len bytes]`. Uma mensagem JSON termina em `\n` e pode ocupar vários reports. Limite: 4096 bytes. No macOS/Windows o buffer enviado leva o report ID na frente (`[6] + 63 bytes`).

## App → teclado

| Método | params | Efeito |
|---|---|---|
| `pk.hello` | `{"app":"0.1.0"}` | **Heartbeat.** Liga o modo app por 3 s (`CONFIG_PK_HEARTBEAT_TIMEOUT_MS`). Resposta: `{family, firmware, protocol, transport, keys, battery?, charging}` |
| `pk.lights` | `{"agents":[L\|null ×≤6], "ambient":L, "commands":L}` | LEDs. `L = {"c":0xRRGGBB, "b":0..1, "e":0..6, "s":0..1}` (efeitos: 0 off, 1 sólido, 2 cobra, 3 arco-íris, 4 respiração, 5 gradiente, 6 respiração suave). `null` mantém a luz atual. |
| `pk.ring` | `{"level":1..n, "count":n, "c":rgb, "ms":1500}` | Anel da base (8 LEDs) como medidor por `ms` (0 = fixo). |
| `pk.beep` | `{"hz":100..10000, "ms":0..2000}` | Bipe. |
| `pk.ble_forget` | — | Apaga o pareamento BLE. |
| `sys.version`, `device.status` | — | Herdados da base. |

Mensagens com `id` recebem `{"id":…,"result":…}` ou `{"id":…,"error":{"code","message"}}`. Sem `id`, nada volta.

## Teclado → app (só no modo app)

`{"method":"pk.in","params":{…}}`

| `t` | Campos | Observação |
|---|---|---|
| `key` | `i` 0..12, `d` 1/0 | 0–5 = agentes (AG00..AG05), 6–12 = ⚡ ✓ ⊗ ↗ 🎤 ✎ ☺ |
| `enc` | `v` ±1 | positivo = horário (conferir no aparelho) |
| `knob` | `d` | clique do knob |
| `joy` | `dir` up/down/left/right/center, `d` | 4 direções digitais |
| `touch` | `d` | toque longo ≥3 s também apaga o pareamento BLE no firmware |
| `power` | `d` | botão de energia |

## Ponte local (app ↔ Cursor)

Socket Unix `~/Library/Application Support/ProjetoKeyboard/bridge.sock` (permissão 0600), uma linha JSON por mensagem.

- Hooks: `{"type":"hook","event":"stop","data":{…payload do hook do Cursor…}}`
- Extensão → app: `{"type":"hello","client":"cursor-extension","version":"0.1.0","workspace":[…]}` e `{"type":"result","id":n,"ok":true,…}`
- App → extensão: `{"type":"exec","id":n,"command":"…","args":[]}` e `{"type":"listCommands","id":n,"filter":"regex"}`
