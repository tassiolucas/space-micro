# Arquitetura

```
┌───────────── AI Micro (ESP32-S3) ─────────────┐        ┌──────────── Mac ─────────────────────────────────────┐
│ 13 teclas · knob · joystick · touch · 24 LEDs │        │ Projeto Keyboard.app (barra de menus, Swift)          │
│                                               │  USB   │  HIDKeyboard ── IOHIDManager (USB e BLE iguais)        │
│ firmware/main/app_main.cpp                    │◀──────▶│  InputInterpreter: toque curto/longo, knob, joystick   │
│  • pk.hello a cada 1 s?  sim → MODO APP       │  BLE   │  SlotManager: 6 slots ↔ abas ↔ conversation_id         │
│      eventos crus (pk.in) pelo report 6       │        │  CursorAX: lê/clica abas (Acessibilidade), lista aberta│
│      LEDs/anel/bipe vindos do app             │        │  KeySynth: atalhos (layout-aware), digitação, rolagem  │
│  • não → MODO PLUG AND PLAY                   │        │  BridgeServer: socket Unix ~/Library/.../bridge.sock    │
│      atalhos HID (report 1)                   │        └───────▲───────────────────────────▲──────────────────┘
└───────────────────────────────────────────────┘                │ exec / listCommands        │ eventos
                                                    ┌────────────┴──────────┐   ┌─────────────┴───────────────┐
                                                    │ Extensão ponte (Cursor)│   │ Hooks ~/.cursor/hooks.json   │
                                                    │ vscode.commands.*      │   │ sessionStart, beforeSubmit-  │
                                                    └────────────────────────┘   │ Prompt, postToolUse, stop... │
                                                                                 └──────────────────────────────┘
```

## Decisões

- **Firmware próprio, mantendo o de fábrica.** Gravamos só o slot `factory` + bootloader/tabela/otadata, depois de um backup completo de 16 MB. Os slots OTA com o firmware oficial não são tocados. Ver [FLASHING.md](FLASHING.md).
- **Identidade própria** (`303A:8362`, "Projeto Keyboard"), para o ChatGPT Desktop/Work Louder Input não disputarem o aparelho. Dá para voltar à identidade Codex com `--compat-codex`.
- **O firmware é "burro" no modo app**: manda eventos crus e o app decide. Assim, mudar o comportamento não exige regravar o firmware.
- **Status dos agentes vem dos hooks do Cursor**, que trazem `conversation_id`. A ligação conversa↔slot é aprendida no primeiro prompt enviado com a aba do slot em foco.
- **Trocar de aba usa Acessibilidade** (o título da aba). O Cursor é Electron, então o app liga `AXManualAccessibility`. As heurísticas de "qual aba é de chat" estão em `CursorAX.tabHints`.
- **Modelo do knob**: o app abre o seletor de modelos (`cmd+opt+/` por padrão), digita o termo de busca e dá Enter. Tudo configurável em `config.json`.
- **Joystick automático**: se o elemento focado (ou um ancestral) é lista/menu/combobox, ou o app tem um menu aberto → setas; senão cima/baixo → rolagem no painel do chat.

## Verificação no aparelho

Itens que só dá para confirmar com o teclado e o Mac na mão:

1. [x] `pk_cli.py monitor`: as 13 teclas, o knob (sentido horário = `+1`), o clique e as 4 direções aparecem certos. Se o knob estiver invertido, use `"invertEncoder": true`.
2. [ ] Sem heartbeat, depois de ~3 s o teclado manda atalhos (ex.: ✓ = Cmd+Enter).
3. [ ] Bluetooth: parear "Projeto Keyboard" no Mac e o app enxerga o canal vendor (o macOS junta as coleções HID num handle só).
4. [ ] **Abas do Cursor**: Diagnóstico → *Exportar árvore de Acessibilidade*. Conferir se as abas de chat aparecem como `TAB` e o texto em `[...]` contém algum `tabHints`. Se não, ajustar `tabHints`.
5. [ ] **Comandos do Cursor**: Diagnóstico → *Listar comandos*. Trocar atalhos frágeis por `{"cursorCommand": "…"}` no `config.json` quando houver um comando melhor.
6. [ ] Seletor de modelo: `cmd+opt+/` abre a busca de modelos na sua versão do Cursor? Os termos em `models[].search` encontram os modelos certos?
7. [ ] Hooks: depois de "Instalar hooks", enviar um prompt deixa o LED do slot azul e o `stop` deixa verde.
