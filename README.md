# Projeto Keyboard

Firmware próprio + app de barra de menus do macOS para usar o **AI Micro** (clone do Codex Micro, ESP32‑S3, comprado no AliExpress) como painel de controle do **Cursor** no Mac, por **USB ou Bluetooth**.

| Controle | O que faz no Cursor |
|---|---|
| 6 teclas de agente (fileira de cima) | **Toque longo** vincula a tecla à aba de chat em foco (toque longo de novo na mesma aba desvincula). **Toque curto** volta para aquela aba. O LED mostra o status: azul pulsando = rodando, verde pulsando = terminou (não visto), verde fraco = visto, vermelho = erro, branco fraco = parado. |
| Knob (girar) | Percorre a sua lista de modelos (do mais leve ao mais pesado). O anel de LEDs da base mostra o nível. Aplica no Cursor quando você para de girar. |
| Knob (clicar) | Confirmar / Enter. |
| Joystick | **Automático**: com lista/menu/pergunta aberta = setas; senão cima/baixo rola a conversa. Segure o **touch** para forçar setas. |
| ⚡ ✓ ⊗ ↗ 🎤 ✎ ☺ | Ações configuráveis (padrão: nova aba de chat, aceitar tudo, rejeitar tudo, alternar modo, —, focar chat, Esc). |

**Sem o app aberto** o teclado continua plug and play: vira um teclado HID comum que manda atalhos do Cursor (ver `firmware/main/app/fallback_keymap.hpp`).

## Estrutura

```
firmware/          ESP-IDF 5.5.4, derivado do AI Micro Basic 0.1.0 (MIT, 虾米实验室)
mac/               App Swift (SwiftUI MenuBarExtra) + PKCore (lógica pura, com testes)
cursor-extension/  Extensão ponte do Cursor (JS puro, sem build) -> .vsix
tools/pk_cli.py    Testa o teclado por HID em Windows/macOS/Linux
docs/              Arquitetura, protocolo, gravação/restauração, hardware
```

## Começando

1. **Teste o firmware sem o Mac (opcional, Windows):** ver [docs/FLASHING.md](docs/FLASHING.md) — faz backup completo da flash antes de gravar. Depois `pip install hidapi` e `python tools/pk_cli.py monitor`.
2. **No Mac (macOS 14+, Xcode 15+):**
   ```bash
   cd cursor-extension && ./package.sh            # gera o .vsix (precisa de Node)
   cd ../mac && swift test                         # testes do PKCore
   SIGN_IDENTITY="Apple Development: …" ./scripts/build-app.sh
   cp -R "build/Projeto Keyboard.app" /Applications/ && open "/Applications/Projeto Keyboard.app"
   ```
3. No menu do app: **Permitir Acessibilidade**, aceite **Monitoramento de Entrada**, clique **Instalar hooks** e **Instalar extensão**, recarregue a janela do Cursor.
4. Ajuste `~/Library/Application Support/ProjetoKeyboard/config.json` (modelos do knob, ações das teclas) e clique **Recarregar**.

## Estado e próximos passos

Compilado e testado aqui: firmware (ESP-IDF 5.5.4, `-Werror`), testes de host do protocolo, `PKCore` (13 testes) e o pacote da extensão.
**Ainda não validado em hardware/Mac:** ver a lista de verificação em [docs/ARCHITECTURE.md](docs/ARCHITECTURE.md#verificação-no-aparelho).

## Licença

MIT. O firmware deriva do AI Micro Basic 0.1.0 (MIT, © 2026 虾米实验室) — ver `firmware/LICENSE-AI-MICRO-BASIC` e `firmware/THIRD_PARTY_NOTICES.md`. Projeto independente, sem relação com OpenAI, Work Louder, Cursor ou 虾米实验室.
