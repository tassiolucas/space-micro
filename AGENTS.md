# Space Micro — contexto para agentes de IA

Este é o arquivo canônico de contexto do projeto, lido por qualquer agente (Cursor, Claude Code, Codex, Copilot, Gemini CLI, Zed etc.). `CLAUDE.md`, `GEMINI.md`, `.github/copilot-instructions.md` e `.cursor/rules/space-micro.mdc` só apontam para cá: **edite somente este arquivo**.

Responda em **português (Brasil)**. O dono é o Tássio, dev Android/iOS. O README.md tem o guia completo de instalação no Mac e de uso; este arquivo tem o contexto, as decisões e as regras de trabalho.

## O que é o projeto

Painel de agentes para o **Cursor no macOS** feito com o teclado **AI Micro** (clone chinês do Codex Micro da OpenAI × Work Louder, comprado no AliExpress, ESP32-S3 N16R8, placa "Board3"), por USB e Bluetooth. Arquitetura: **firmware próprio + app Swift nativo na barra de menus + hooks do Cursor + extensão ponte**. Visão geral e diagrama no [README.md](README.md); decisões técnicas em [docs/ARCHITECTURE.md](docs/ARCHITECTURE.md).

## Estado atual (15/12/2026)

- **Firmware (`firmware/`)**: ESP-IDF **5.5.4**, derivado do **AI Micro Basic 0.1.0** (MIT, do fabricante 虾米实验室 / Xiami Lab); compila com `-Werror`. Binários prontos em `firmware/dist/` (SHA256SUMS conferido pelo `flash.py`). **Gravado no aparelho em 14/12/2026** (MAC `7C:4F:AD:0E:C3:AC`; backup original em `firmware/device-backups/20261214-210131-7C4FAD0EC3AC/`, fora do Git). Testado no Windows com `sm_cli.py monitor`: 13 teclas, clique do knob, joystick e touch OK; sentido do knob conferido. Fallback sem heartbeat (plug and play) ainda não testado no aparelho. Modo plug and play = máquina de estados pura `firmware/main/app/agent_keymap.{hpp,cpp}`.
- **App do Mac (`mac/`)**: Swift Package (macOS 14+): `SMCore` (lógica pura, testada) + `SpaceMicro` (app de barra de menus: IOKit HID, CGEvent, Acessibilidade, socket Unix, leitura somente leitura do `state.vscdb` do Cursor, janela de configuração com 3 perfis). **Compila, é assinado (Apple Development) e roda no Mac** (15/12/2026), instalado em `~/Applications/Space Micro.app` (`/Applications` é bloqueado). Confirmado pelo Tássio: o knob escolhe o modelo no seletor (modo antigo). **Implementado, sem confirmação dele**: perfis por IDE, joystick configurável, ⚡/↗ conforme o perfil, espelhamento de modelo/modo, teclas de agente na janela de agentes, esforço em laço fechado (ver "Problemas em aberto").
- **Extensão ponte (`cursor-extension/`)**: JS puro, versão **0.5.0** (`cycleN`; `classicCycleMode`/`classicFocusChat` para a janela clássica; `setModelParams`; hello com a identidade da janela para o roteamento por cliente). `package.sh` gera o `.vsix` (fora do Git). **Precisa ser regerada e reinstalada** ao mudar.
- **Atalhos (`cursor/`, `ides/`)**: `cursor/keybindings.app.json` (`ctrl+alt+shift+e/m/b/p`, devem estar no `keybindings.json` do Cursor; já estão no do Tássio) e `cursor/keybindings.fallback.json`; presets de VS Code e Zed em `ides/`. A janela de agentes (`isGlass`) usa `glass.*`; a clássica usa `composer.*`/`workbench.*`. `Cmd+Shift+/` e `Cmd+.` não servem (macOS/Cursor interceptam).
- **Ferramentas**: `tools/sm_cli.py` testa o teclado por HID (`pip install hidapi`): `list`, `monitor`, `demo`, `beep`, `status`. `firmware/tools/`: `flash.py`, `enter_download.py`, `build.py`.
- **Docs**: `docs/ARCHITECTURE.md` (inclui o **checklist de verificação no aparelho**), `PROTOCOL.md`, `FLASHING.md`, `HARDWARE.md`, `docs/design/` (janela de configuração).

## Decisões do Tássio (não mudar sem perguntar)

Descrevem o comportamento **atual**. Quando o código e o texto discordam e não dá para saber qual é a intenção, vale o que está em "Divergências em aberto" (perguntar antes de mexer).

1. **Arquitetura**: firmware próprio + app Swift nativo na barra de menus + hooks do Cursor + extensão ponte.
2. **6 teclas de agente** (fileira de cima, AG00–AG05): **toque longo** (~0,6 s) vincula a tecla à conversa do agente em foco (toque longo de novo na mesma conversa desvincula); **toque curto** foca a conversa; o LED mostra o status vindo dos hooks. Os slots são chaveados pelo **id da conversa** (`composerId`), nunca pelo título; o título mostrado é o real, lido do banco.
3. **Knob girando = esforço do modelo, observado** (`SMCore/EffortController`): cada clique move um alvo (trava nas pontas, sem dar a volta); parado ~80 ms, o app tenta **seleção direta** do nível final (janela clássica: `setModelParams` da extensão 0.4.0; janela de agentes: seletor do modelo por Acessibilidade; `effortDirectSelect` no config) e, se falhar ou divergir, cicla **um toque por vez** esperando o rótulo do Cursor **mudar** antes do próximo (nunca conta toque confirmado como aplicado). A verdade é o **texto do botão do modelo do compositor lido por Acessibilidade, por eventos** ("Claude Sonnet 5.5 High", achado pela classe CSS do botão); o banco só serve de reserva lenta (baixa confiança) e nunca dirige toques. Depois de 2 toques seguidos sem mudança observada o laço para (parada cega). O anel mostra sempre a cor do esforço (o alvo durante o laço, o observado ao fim) e muda de cor com uma transição suave; as teclas de agente mostram só o status dos agentes (a barra K1–K6 foi removida em 16/12/2026). Esgotado o tempo de confirmação, o app volta a seguir a IDE na hora. Clique do knob = Enter.
4. **Modo do agente**: uma tecla de comando cicla o modo, um passo por clique (`cycleMode`). O touch (mesmo segurado) + knob é o knob normal. O fundo do aparelho assume a cor do modo. No mapa padrão é a tecla ⚡ (ACT06); ↗ (ACT09) é o chat lateral (decisão 12).
5. **Teclas de comando apagadas**; só acendem as que mostram algo (no mapa padrão só o ⚡, na cor do modo; se uma tecla for configurada como esforço, a cor do esforço, azul → vermelho). ✎ foca o chat; ↵ (ACT12) = Enter / Add to Chat com texto selecionado / **Cmd+Enter**; clique do knob = Enter. O app espelha agente/modelo/modo/esforço reais do Cursor na hora (barra do compositor por Acessibilidade, sem atraso perceptível).
6. **Perfis 1–3**: touch segurado ≥ 1,5 s **sem outra entrada** troca 1→2→3→1 no firmware (NVS; o anel pisca N vezes; vale com e sem app). Com o app, o que cada tecla faz vem do perfil ativo (`profiles.json`). Cada perfil controla uma IDE (`Profile.ide`); só o Cursor tem controle completo (VS Code/Zed: só atalhos).
7. **Joystick**: setas sem o app. Com o app, cada direção é configurável por perfil; padrão: esquerda/direita = abre/fecha a barra lateral/painel direito, cima/baixo = modelo anterior/seguinte no seletor ao vivo. Lista/menu/pergunta aberta ou **touch segurado** = setas. O joystick não tem clique.
8. **Sem o app (plug and play)**: ~3 s sem `sm.hello` o teclado vira HID comum. Knob = seletor de modelo (Mod+/ e setas, Enter automático após ~1 s; clique = Enter); ⚡ + knob = ciclar o parâmetro do modelo (janela de ~3 s); ↗ = próximo modo (Mod+L, ~250 ms depois Shift+Tab). O sistema do host (Mac/Windows, padrão Mac) é um ajuste guardado na NVS: touch + ↵ (ACT12) alterna. Mapa completo no README. **O mapa do fallback ainda difere do app: ver "Pendência de firmware" abaixo.**
9. **Touch segurado ≥ 8 s sem outra entrada** apaga o bond BLE (o perfil troca em 1,5 s, antes, no mesmo toque).
10. **Identidade USB/BLE própria `303A:8362` "Space Micro"**, para o ChatGPT Desktop não disputar o aparelho. A flag `--compat-codex` volta para `303A:8360`.
11. O app **nunca escreve** no `state.vscdb` do Cursor (aberto `mode=ro`).

12. **Significado das teclas:** ⚡ = troca de modo do agente (próximo modo); ↗ = chat lateral (Cmd+Shift+S). É o que `Profile.swift` já faz. Textos que digam ⚡ = esforço ou ↗ = modo estão obsoletos.
13. **Apagar o bond BLE = touch segurado ≥ 8 s** (segue o firmware, `bond_erase_ms = 8000`); a troca de perfil em 1,5 s acontece antes, no mesmo toque. A UI diz 8 s.
14. **21 LEDs** (segue o firmware, `pixel_count = 21` em `pins.hpp`): anel 0–7, comandos 8–14, agentes 15–20.
15. **Knob na UI:** girar = esforço do modelo, um nível por clique; clicar = Enter. O texto de `ConfigStrings.knobRotateInfo` reflete isso.

**Pendência de firmware (fallback sem app):** o firmware ainda tem ↗ = próximo modo (Mod+L e depois Shift+Tab) e ⚡ = esforço/raciocínio (janela de ~3 s), o oposto da decisão 12. Com o app o mapa é o da decisão 12. A alinhar depois, em tarefa própria de firmware: ⚡ = próximo modo, ↗ = chat lateral (Mod+Shift+S). Até lá, README e ARCHITECTURE descrevem o fallback como ele é hoje.

Histórico (só contexto): em 14/12 o knob escolhia o modelo e ⚡ + knob o esforço (janela de 3 s). Em 15/12 o knob passou a ser o esforço em laço fechado, o seletor de modelo passou ao joystick (cima/baixo), e o touch + knob deixou de trocar modo. As notas antigas do CLAUDE.md descrevendo "⚡ abre janela de 3 s" e "knob = modelo" estão obsoletas.

## Divergências em aberto

Nenhuma no momento. As antigas foram resolvidas pelo Tássio (itens 12 a 15 de "Decisões do Tássio"). Se achar texto que contradiga uma decisão, o texto está errado: corrija-o. Contagens de testes não são citadas em lugar nenhum (mudam toda semana); rode `swift test` para ver o número real.

## Regras de segurança da flash

- **Nunca** `erase_flash` nem "Restore Factory Settings". Gravar só com `firmware/tools/flash.py`. Ele confere o MAC, garante um **backup verificado dos 16 MB** em `firmware/device-backups/` (gitignored, **guardar**): só refaz se não houver um válido desse MAC (ou com `--force-backup`) e grava apenas bootloader, tabela de partições, `otadata` e `factory` (0x20000). O firmware oficial em `ota_0`/`ota_1` fica intacto.
- Para restaurar: `python -m esptool --chip esp32s3 --port COMx write_flash 0 device-backups/<pasta>/flash.bin`.
- Confirme a porta e o MAC com o Tássio antes de gravar.

## Build, teste e execução

Mac (macOS 14+, Swift 5.9+; o `SMCore` testa até no Linux):

```bash
cd mac && swift build && swift test                       # compila e testa o SMCore
cd cursor-extension && ./package.sh                       # gera space-micro-bridge.vsix (precisa de Node/npx)
cd mac && SIGN_IDENTITY="Apple Development: …" ./scripts/build-app.sh   # gera mac/build/Space Micro.app
```
`build-app.sh` só embute o `.vsix` se ele existir e não o regera: rode `package.sh` antes. Use certificado real (assinatura ad-hoc faz o macOS pedir as permissões a cada build). Não use `scripts/build-signed.sh` (identidade pessoal fixa no código). Instalar: copiar para `~/Applications` e abrir; menu do app: Permitir Acessibilidade, Monitoramento de Entrada, Diagnóstico > Instalar hooks e Instalar extensão, recarregar a janela do Cursor.

Firmware (só gravar, sem ESP-IDF; Python 3 + `pip install esptool pyserial`; passo a passo em [docs/FLASHING.md](docs/FLASHING.md)):

```bash
cd firmware
python3 tools/enter_download.py --port <PORTA>
python3 tools/flash.py --port <PORTA_ROM> --expected-mac AA:BB:CC:DD:EE:FF --build-dir dist --backup-dir device-backups
```
Recompilar o firmware exige ESP-IDF 5.5.4 e `python tools/build.py` (`--compat-codex` volta a identidade `303A:8360`). Testes de host: `python firmware/tests/run.py --idf-path <IDF_PATH>` (C++17 + cJSON do ESP-IDF); `firmware/tests/tools_test.py` cobre as ferramentas.

Teste do aparelho sem o app: `pip install hidapi && python tools/sm_cli.py monitor` (também `list`, `demo`, `beep`, `status`). Sem `sm.hello`, o teclado volta ao plug and play em ~3 s.

## Instalar em um Mac

Passo a passo com comando e "Como verificar" em cada etapa: [README.md, seção "Instalação no Mac"](README.md#instalação-no-mac-passo-a-passo-para-um-agente-de-ia) (pré-requisitos, build assinado, hooks, extensão, `keybindings.json`, atualizar, desinstalar, solução de problemas). Mac corporativo: MDM/Zscaler podem bloquear Acessibilidade, Monitoramento de Entrada, `npm`/`pip` ou `/Applications`.

## Convenções de código

- **Código, comentários, commits, títulos de PR e nomes de teste em inglês.** Texto exibido ao usuário em **pt-BR**, nos arquivos de strings (`mac/Sources/SMCore/ConfigStrings.swift` e afins), nunca hardcoded em Views.
- **Lógica pura em `SMCore`** com XCTests (`mac/Tests/SMCoreTests`); `mac/Sources/SpaceMicro` só faz a cola com IOKit/AppKit/SQLite, e as Views são finas (sem regra de negócio).
- **Firmware**: lógica pura em `agent_keymap` e `fallback_keymap`, com testes de host em `firmware/tests/`; `app_main.cpp` só converte eventos e liga LEDs.
- Toda tarefa sai com testes. Uma branch e um PR por tarefa. Não ampliar escopo; achados fora da tarefa viram sugestão.
- Mudou o protocolo `sm.*`? Atualize `docs/PROTOCOL.md` e os testes do firmware e do SMCore.
- Não copie código de `wallacezzzzz007/Ed.Board` (GPL-3).

## O que só o dono consegue verificar

- O aparelho físico (teclas, knob, joystick, touch, LEDs, anel, Bluetooth) e o checklist de [docs/ARCHITECTURE.md](docs/ARCHITECTURE.md#verificação-no-aparelho).
- Permissões do macOS (Acessibilidade, Monitoramento de Entrada) e a identidade de assinatura Apple Development dele.
- O Mac corporativo: MDM/Zscaler podem bloquear permissões, `pip`/`npm` ou `/Applications`.
- O comportamento do Cursor no Mac dele (o formato do `state.vscdb` foi conferido no Cursor 3.34 do Windows).
- Confirmar a porta e o MAC antes de qualquer gravação de firmware.

Entregue itens que dependem disso como "precisa de verificação humana", com roteiro.

## Problemas em aberto

- **Sincronização do esforço pelo knob (reescrita em 15/12/2026, ainda sem teste no Mac).** O problema de campo era um deslocamento persistente de +2 níveis entre o app e o Cursor (toque confirmado ≠ toque efetivo, e o banco confirmava o valor errado) e a rolagem visível pelos níveis. Agora: leitura do rótulo por Acessibilidade como verdade, laço um-toque-e-observa e seleção direta (ver decisão 3 e `docs/ARCHITECTURE.md`, "Esforço"). **Não verificado:** role/texto exatos do botão e dos itens do seletor na janela de agentes (a busca é tolerante e registra o que achou no log: Diagnóstico → Copiar log do esforço), e se `setModelParams` na janela clássica troca o chat sem efeitos colaterais. Se o AX não achar o botão, o app cai no banco e o menu Diagnóstico avisa.
- **Sincronia ao vivo (branch `feat/live-mirror`, 16/12/2026, sem teste no Mac).** Problema medido: o app só enxergava modelo/modo pelo banco (gravado a cada ~30 s), então modo mudado no Cursor levava 19 s e modelo 30 s para aparecer, o esforço pelo knob começava 1,3–2,5 s depois, e o popup do modelo ficava aberto. Agora: observador de Acessibilidade na barra do compositor (eventos + sondagem só dos elementos em cache), leitura barata do agente selecionado a ~10 Hz, rota B reescrita (menus por `AXPress`, fecha sempre, desliga sozinha após 2 falhas), parada cega no laço de toques, roteamento da ponte por janela. Ver `docs/ARCHITECTURE.md`, "Sincronia ao vivo". **Não verificado:** classe/role/aria-label do botão e do chip, notificações de AX com o Cursor em segundo plano, latências reais. Se o AX não achar a barra, o app cai no banco lento e o menu Diagnóstico mostra "banco (lento)".
- Não confirmados em hardware/Mac: ordem de `cycleMode`, `glass.togglePanel`, joystick esquerda/direita, espelhamento modelo/modo, status por hooks, Bluetooth (canal vendor), troca de IDE e presets de VS Code/Zed, toque longo/curto das teclas de agente na janela de agentes, e o fallback plug and play.
- Ideia futura: Wi-Fi do ESP32-S3 em modo AP **sob demanda** (portal de configuração / OTA). Hoje está desligado.

## Referências

- Docs do fabricante: micro.diyshare.cn (hoje micro.xiami-lab.com). Código-fonte base: `downloads/ai-micro-basic/0.1.0/ai-micro-basic-0.1.0-source.zip` (sha256 `fe5c2d52…854d825b`).
- Projetos da comunidade como referência: `wallacezzzzz007/Ed.Board` (GPL-3, **não copiar código**), `kyungtaek/keyberth` (MIT, estratégia de slot OTA), `imliubo/codex-micro-4-core2` e `A1mAssist/codex-micro-adapter` (protocolo Codex Micro).
- GitHub: repo privado `tassiolucas/space-micro` (criado em 14/12/2026).
