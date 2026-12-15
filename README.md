# Space Micro

Firmware próprio + app de barra de menus do macOS para usar o **AI Micro** (clone do Codex Micro, ESP32‑S3, comprado no AliExpress) como painel de controle do **Cursor** no Mac, por **USB ou Bluetooth**.

| Controle | O que faz no Cursor |
|---|---|
| 6 teclas de agente (fileira de cima) | **Toque longo** vincula a tecla à conversa do agente em foco (toque longo de novo na mesma conversa desvincula; o título mostrado é o real, lido do banco do Cursor). **Toque curto** volta para aquela conversa. O LED mostra o status: azul pulsando = rodando, verde pulsando = terminou (não visto), verde fraco = visto, vermelho = erro, branco fraco = parado. |
| Knob (girar) | Percorre a sua lista de modelos (do mais leve ao mais pesado). O anel de LEDs da base mostra o nível. Aplica no Cursor quando você para de girar. |
| Knob (clicar) | Confirmar / Enter. |
| Joystick | **Automático**: com lista/menu/pergunta aberta = setas; senão cima/baixo rola a conversa. Segure o **touch** para forçar setas. |
| ⚡ ✓ ⊗ ↗ 🎤 ✎ ↵ | Ações configuráveis (padrão: nova aba de chat, aceitar tudo, rejeitar tudo, alternar modo, —, focar chat, Enter). |

### Sem o app (plug and play, Cursor 3.34 modo agente)

Sem o app aberto o teclado é um HID comum. **Mod** = Cmd no Mac, Ctrl no Windows. O sistema do computador é uma configuração do teclado (padrão **Mac**, guardada na NVS): **segure o touch e aperte ↵ (ACT12)** para alternar. Nada é enviado ao computador; o anel pisca ~1 s (branco = Mac, azul = Windows).

| Controle | Envia |
|---|---|
| ✓ ACT07 / ⊗ ACT08 | Mod+Enter / Mod+Backspace |
| ↗ ACT09 | Mod+Shift+S (novo chat lateral) |
| 🎤 ACT10 / ✎ ACT11 | Mod+Shift+Space / Mod+L |
| ↵ ACT12 e clique do knob | Enter |
| AG00..AG05 | Mac: Ctrl+Opt+Cmd+1..6. Windows: Ctrl+Alt+Shift+1..6 (ver `cursor/keybindings.fallback.json`) |
| Knob girando | **Seletor de modelo.** O 1º clique manda Mod+/ e, ~250 ms depois, a seta; os seguintes mandam Baixo (horário) / Cima (anti-horário). ~1 s sem girar = Enter automático. Clicar o knob confirma com um único Enter. |
| ⚡ ACT06 + knob | ⚡ não envia nada: arma o **modo raciocínio** por ~3 s (o LED do ⚡ acende; cada clique do knob renova). Cada clique, em qualquer sentido, manda o atalho de ciclar o parâmetro (Windows Ctrl+Alt+/, Mac Cmd+Shift+/). Clicar o knob ou esperar encerra (o clique não envia nada). |
| Touch segurado + knob | 1º clique: Mod+L; depois (~250 ms) e a cada clique: Shift+Tab (cicla os modos do agente). |
| Joystick | Setas |

Segurar o touch por 3 s **sem usar mais nada** apaga o pareamento Bluetooth.

**Sem o app aberto** o teclado continua plug and play: vira um teclado HID comum que manda atalhos do Cursor (ver `firmware/main/app/fallback_keymap.hpp`).

## Estrutura

```
firmware/          ESP-IDF 5.5.4, derivado do AI Micro Basic 0.1.0 (MIT, 虾米实验室)
mac/               App Swift (SwiftUI MenuBarExtra) + SMCore (lógica pura, com testes)
cursor-extension/  Extensão ponte do Cursor (JS puro, sem build) -> .vsix
tools/sm_cli.py    Testa o teclado por HID em Windows/macOS/Linux
docs/              Arquitetura, protocolo, gravação/restauração, hardware
```

## Começando

1. **Teste o firmware sem o Mac (opcional, Windows):** ver [docs/FLASHING.md](docs/FLASHING.md) — faz backup completo da flash antes de gravar. Depois `pip install hidapi` e `python tools/sm_cli.py monitor`.
2. **No Mac (macOS 14+, Xcode 15+):**
   ```bash
   cd cursor-extension && ./package.sh            # gera o .vsix (precisa de Node)
   cd ../mac && swift test                         # testes do SMCore
   SIGN_IDENTITY="Apple Development: …" ./scripts/build-app.sh
   cp -R "build/Space Micro.app" /Applications/ && open "/Applications/Space Micro.app"
   ```
3. No menu do app: **Permitir Acessibilidade**, aceite **Monitoramento de Entrada**, clique **Instalar hooks** e **Instalar extensão**, recarregue a janela do Cursor.
4. Ajuste `~/Library/Application Support/SpaceMicro/config.json` (modelos do knob, ações das teclas) e clique **Recarregar**.

## Estado e próximos passos

Compilado e testado aqui: firmware (ESP-IDF 5.5.4, `-Werror`), testes de host do protocolo, `SMCore` (13 testes) e o pacote da extensão.
**Ainda não validado em hardware/Mac:** ver a lista de verificação em [docs/ARCHITECTURE.md](docs/ARCHITECTURE.md#verificação-no-aparelho).

## Licença

MIT. O firmware deriva do AI Micro Basic 0.1.0 (MIT, © 2026 虾米实验室) — ver `firmware/LICENSE-AI-MICRO-BASIC` e `firmware/THIRD_PARTY_NOTICES.md`. Projeto independente, sem relação com OpenAI, Work Louder, Cursor ou 虾米实验室.
