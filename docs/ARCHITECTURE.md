# Arquitetura

```
┌───────────── AI Micro (ESP32-S3) ─────────────┐        ┌──────────── Mac ─────────────────────────────────────┐
│ 13 teclas · knob · joystick · touch · 24 LEDs │        │ Space Micro.app (barra de menus, Swift)          │
│                                               │  USB   │  HIDKeyboard ── IOHIDManager (USB e BLE iguais)        │
│ firmware/main/app_main.cpp                    │◀──────▶│  InputInterpreter: toque curto/longo, knob, joystick   │
│  • sm.hello a cada 1 s?  sim → MODO APP       │  BLE   │  SlotManager: 6 slots ↔ conversas (composerId)         │
│      eventos crus (sm.in) pelo report 6       │        │  CursorStore: lê state.vscdb (read-only); CursorAX     │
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
- **Identidade própria** (`303A:8362`, "Space Micro"), para o ChatGPT Desktop/Work Louder Input não disputarem o aparelho. Dá para voltar à identidade Codex com `--compat-codex`.
- **O firmware é "burro" no modo app**: manda eventos crus e o app decide. Assim, mudar o comportamento não exige regravar o firmware.
- **Os slots são chaveados pelo id da conversa (`composerId`), nunca pelo título.** O Cursor 3.x tem uma janela de agentes cuja lista de conversas não aparece como `AXTab` na Acessibilidade, então o app lê o banco do próprio Cursor: `~/Library/Application Support/Cursor/User/globalStorage/state.vscdb` (SQLite em WAL, aberto **somente leitura** com `mode=ro`, `query_only` e timeout curto; nunca escreve). O módulo puro `SMCore/Conversations.swift` interpreta as linhas (testado sem SQLite); `CursorStore.swift` só lê o banco.
  - Título = `name` em `composerHeaders` (reserva: `composerData:<id>` em `cursorDiskKV`), atualizado a cada ~2 s. "Sem título" só se estiver realmente vazio.
  - **Toque longo** resolve a conversa em foco nesta ordem (`FocusResolver`): (1) `cursor/glass.selectedAgent` em `ItemTable` se bater com um `composerId` (id `bc-…` de agente na nuvem sem cabeçalho local é aceito como está); (2) `conversation_id` de um hook dos últimos 10 s; (3) o cabeçalho mais recente, não arquivado e não subagente; (4) título da aba pela Acessibilidade (último recurso; vira id se um único cabeçalho tiver esse nome). O mesmo toque longo na mesma conversa desvincula.
  - **Toque curto** foca a conversa: comando `composer.openComposerFromNotification {composerId}` pela extensão ponte, depois `composer.openComposer`, depois Acessibilidade pelo título.
  - O status dos agentes vem dos hooks (`conversation_id`), casado direto com o id do slot. `slots.json` versão 2; o formato antigo (por título) é migrado: slots sem id nem título são descartados e os que só têm título viram id quando um único cabeçalho tem esse nome.
  - Diagnóstico → *Qual conversa está em foco?* mostra e copia id, título, fonte e o que cada fonte respondeu.
- **Acessibilidade ficou só como reserva** (foco por título e `listIsOpen`/rolagem do joystick). O Cursor é Electron, então o app liga `AXManualAccessibility`; as heurísticas de "qual aba é de chat" estão em `CursorAX.tabHints`.
- **Modelo do knob**: o app abre o seletor de modelos (`cmd+opt+/` por padrão), digita o termo de busca e dá Enter. Tudo configurável em `config.json`.
- **Joystick automático**: se o elemento focado (ou um ancestral) é lista/menu/combobox, ou o app tem um menu aberto → setas; senão cima/baixo → rolagem no painel do chat.

## Modo plug and play (sem o app)

A lógica fica numa máquina de estados pura, `firmware/main/app/agent_keymap.{hpp,cpp}`: entram eventos de entrada e o tempo (`on_input`, `tick`), saem ações (`Down`/`Up`/`Tap`, `SaveHostOs`, `EraseBond`). Sequências com atraso (Mod+/ e a seta 250 ms depois, Enter automático após 1 s sem girar, janela de 3 s do modo raciocínio) são agendadas na própria máquina e liberadas pelo `tick()`; o laço principal nunca bloqueia. `app_main.cpp` só converte eventos/ações e liga o LED do ⚡ e o anel. Os atalhos estáticos por SO estão em `app/fallback_keymap.hpp`; o SO (Mac/Windows, padrão Mac) é guardado na NVS (`app/host_os_store.cpp`, partição `basic_nvs`, namespace `sm`). A regra do bond: ≥ 3 s de touch **sem nenhuma outra entrada** durante o toque. Testes: `firmware/tests/keymap_test.cpp`. Mapa completo no [README](../README.md).

Fora do escopo desta etapa (modo ligado ao app, `mac/`): o `InputInterpreter` ainda usa a lista de modelos própria, o atalho `cmd+opt+/` e a lógica de touch/⚡ antiga. Para alinhar seria preciso: o knob dirigir o seletor do Cursor (Mod+/, setas, Enter por tempo parado) em vez da lista; tratar ⚡ como armador do modo raciocínio; touch + knob = Mod+L e Shift+Tab; ↗ = Cmd+Shift+S; configuração do SO do host (Mod = Ctrl no Windows); e ACT12 como Enter.

## Verificação no aparelho

Itens que só dá para confirmar com o teclado e o Mac na mão:

1. [x] `sm_cli.py monitor`: as 13 teclas, o knob (sentido horário = `+1`), o clique e as 4 direções aparecem certos. Se o knob estiver invertido, use `"invertEncoder": true`.
2. [ ] Sem heartbeat, depois de ~3 s o teclado manda atalhos (ex.: ✓ = Cmd+Enter no Mac, Ctrl+Enter no Windows). Conferir também: seletor de modelo pelo knob, ⚡ + knob, touch + knob, touch + ↵ alterna o SO (anel pisca), e touch ≥ 3 s só apaga o bond quando nada mais foi usado.
3. [ ] Bluetooth: parear "Space Micro" no Mac e o app enxerga o canal vendor (o macOS junta as coleções HID num handle só).
4. [ ] **Conversas do Cursor (janela de agentes)**: abrir uma conversa e usar Diagnóstico → *Qual conversa está em foco?*. Conferir: (a) a fonte é "agente selecionado (state.vscdb)" e o título é o da conversa; (b) trocar de conversa e repetir muda o id; (c) com um agente rodando, o "hook recente" aparece com o **mesmo id** (confirma que `conversation_id` = `composerId`); (d) toque longo numa tecla mostra o título real e toque curto volta para a conversa (nota na barra de menus diz se foi pela extensão ou pela Acessibilidade). Se (a) falhar (id ausente/desatualizado), anotar o texto do diagnóstico. *Exportar árvore de Acessibilidade* só importa se o foco cair na reserva por título.
5. [ ] **Comandos do Cursor**: Diagnóstico → *Listar comandos*. Trocar atalhos frágeis por `{"cursorCommand": "…"}` no `config.json` quando houver um comando melhor.
6. [ ] Seletor de modelo: `cmd+opt+/` abre a busca de modelos na sua versão do Cursor? Os termos em `models[].search` encontram os modelos certos?
7. [ ] Hooks: depois de "Instalar hooks", enviar um prompt deixa o LED do slot azul e o `stop` deixa verde.
