<p align="center"><img src="docs/assets/logo-mark.svg" width="220" alt="Space Micro"></p>

<h1 align="center">Space Micro</h1>

Firmware próprio + app de barra de menus do macOS + hooks e extensão ponte do Cursor para usar o **AI Micro** como painel de controle do **Cursor** no Mac, por **USB ou Bluetooth**: 6 teclas de agente com LED de status, knob que ajusta o esforço do modelo, joystick, modo do agente e perfis, tudo sincronizado com o que o Cursor realmente tem selecionado. Sem o app, o teclado continua útil como um teclado HID comum (plug and play).

**O aparelho:** AI Micro (clone do Codex Micro, comprado no AliExpress), ESP32-S3 N16R8 (placa "Board3"): 13 teclas (6 de agente + 7 de comando), 1 knob com clique, 1 joystick de 4 direções digitais, 1 sensor de touch e LEDs endereçáveis (6 de agente, 7 de comando e um anel de 8 LEDs na base; ver [docs/HARDWARE.md](docs/HARDWARE.md)). Identidade USB/BLE própria `303A:8362` "Space Micro".

> **Para agentes de IA:** leia [AGENTS.md](AGENTS.md) primeiro (contexto, decisões do dono, regras de segurança da flash, comandos e divergências em aberto). Vale para Cursor, Claude Code, Codex, Copilot, Gemini CLI, Zed etc.

> Para um agente de IA instalando isto num Mac: vá direto para [Instalação no Mac](#instalação-no-mac-passo-a-passo-para-um-agente-de-ia). Cada passo tem o comando exato e uma linha "Como verificar".

## Sumário

1. [Visão geral](#visão-geral) · 2. [Instalação no Mac](#instalação-no-mac-passo-a-passo-para-um-agente-de-ia) · 3. [Uso](#uso) · 4. [Firmware](#firmware) · 5. [Outras IDEs, protocolo e desenvolvimento](#outras-ides-protocolo-e-desenvolvimento) · 6. [Limitações e itens não verificados](#limitações-e-itens-não-verificados) · 7. [Licença e créditos](#licença-e-créditos)

## Visão geral

```
 AI Micro (ESP32-S3)          Mac
 ┌───────────────────┐  USB   ┌────────────────────────────────────────────────┐
 │ firmware/         │◀──────▶│ Space Micro.app (barra de menus, Swift)         │
 │ modo app (sm.hello│  ou    │  HID vendor (report 6) · perfis · LEDs · anel   │
 │ a cada 1 s) ou    │  BLE   │  lê state.vscdb do Cursor (somente leitura)     │
 │ plug and play     │        │  socket Unix bridge.sock                        │
 └───────────────────┘        └───────▲───────────────────────▲─────────────────┘
                                      │ exec / cycleN          │ eventos (status dos agentes)
                          ┌───────────┴──────────┐   ┌─────────┴──────────────┐
                          │ Extensão ponte       │   │ Hooks do Cursor        │
                          │ (dentro do Cursor)   │   │ ~/.cursor/hooks.json   │
                          └──────────────────────┘   └────────────────────────┘
```

- **Modo app:** o app manda `sm.hello` a cada 1 s; o firmware vira "burro" e manda eventos crus (teclas, knob, joystick, touch), e o app decide o que fazer e acende os LEDs. Sem `sm.hello` por ~3 s, o firmware volta ao **modo plug and play** (atalhos HID fixos).
- O app **nunca escreve** no banco do Cursor (`~/Library/Application Support/Cursor/User/globalStorage/state.vscdb`, aberto como somente leitura); só o lê para saber a conversa em foco, o modelo, o modo e o esforço reais.
- Decisões de arquitetura detalhadas: [docs/ARCHITECTURE.md](docs/ARCHITECTURE.md). Contexto e decisões do dono: [CLAUDE.md](CLAUDE.md) (não mudar sem perguntar).

### Mapa do repositório

| Pasta | Conteúdo |
|---|---|
| `firmware/` | ESP-IDF 5.5.4, derivado do AI Micro Basic 0.1.0. `dist/` tem os binários prontos; `tools/` tem `flash.py`, `enter_download.py`, `build.py`. |
| `mac/` | Swift Package (macOS 14+): `SMCore` (lógica pura, com testes) e `SpaceMicro` (app de barra de menus). `scripts/build-app.sh` gera o `.app`. |
| `cursor-extension/` | Extensão ponte do Cursor (JS puro, sem build); `package.sh` gera `space-micro-bridge.vsix` (fora do Git). |
| `cursor/` | Atalhos para colar no `keybindings.json` do Cursor: `keybindings.app.json` (modo app) e `keybindings.fallback.json` (sem app). |
| `ides/` | Presets de atalhos para VS Code e Zed (ver [ides/README.md](ides/README.md)). |
| `tools/sm_cli.py` | Testa o teclado por HID em Windows/macOS/Linux (`list`, `monitor`, `demo`, `beep`, `status`). |
| `docs/` | [ARCHITECTURE](docs/ARCHITECTURE.md), [PROTOCOL](docs/PROTOCOL.md), [FLASHING](docs/FLASHING.md), [HARDWARE](docs/HARDWARE.md), `design/` (janela de configuração). |

## Instalação no Mac (passo a passo para um agente de IA)

Convenções: todos os comandos rodam no Terminal do Mac, a partir da raiz do clone, salvo indicação. O app é de barra de menus (sem ícone no Dock).

### 0. Pré-requisitos

| Item | Requisito | Como verificar |
|---|---|---|
| macOS | 14 (Sonoma) ou superior (`platforms: [.macOS(.v14)]` em `mac/Package.swift`) | `sw_vers -productVersion` |
| Swift | toolchain 5.9+ (Xcode 15+ ou só as Command Line Tools) | `swift --version` e `xcode-select -p` (se faltar: `xcode-select --install`) |
| Cursor | instalado em `/Applications/Cursor.app` (o instalador da extensão usa o CLI em `/Applications/Cursor.app/Contents/Resources/app/bin/cursor`). Versão 3.x com a janela de agentes ("Glass"); o formato do banco foi conferido no Cursor 3.34 | `ls /Applications/Cursor.app/Contents/Resources/app/bin/cursor` |
| Node.js | só para gerar o `.vsix` (`package.sh` usa `npx --yes @vscode/vsce@3`, precisa de rede/npm) | `node --version` |
| Certificado de assinatura | recomendado: "Apple Development" (gratuito pelo Xcode com um Apple ID) | `security find-identity -v -p codesigning` |
| Python 3 | **só** para gravar firmware ou usar `sm_cli.py` (`pip install esptool pyserial hidapi`) | `python3 --version` |
| Teclado | AI Micro com o firmware Space Micro gravado (ver [Firmware](#firmware)) e cabo USB **de dados** | `system_profiler SPUSBDataType \| grep -i -A4 "space micro"` |

Mac corporativo: MDM/Zscaler podem bloquear Acessibilidade, Monitoramento de Entrada, `npm`/`pip` ou a pasta `/Applications`. Se algo falhar sem erro claro, comece por aí.

### 1. Clonar

```bash
git clone https://github.com/tassiolucas/space-micro.git && cd space-micro
```
(repositório privado: precisa de acesso à conta `tassiolucas`.) **Como verificar:** `ls mac/Package.swift cursor-extension/package.json` lista os dois arquivos.

### 2. Compilar e testar

```bash
cd mac && swift build && swift test
```
`swift build` compila `SMCore` e o app `SpaceMicro`; `swift test` roda os testes do `SMCore` (lógica pura). **Como verificar:** ambos terminam sem erro e o `swift test` termina com todos os testes passando.

### 3. Gerar o `.vsix` da extensão ponte

```bash
cd ../cursor-extension && ./package.sh && ls -l space-micro-bridge.vsix
```
**Como verificar:** o arquivo `space-micro-bridge.vsix` existe. Importante: `build-app.sh` só gera o `.vsix` se ele **não existir**; ao atualizar o código da extensão, rode `package.sh` de novo antes do passo 4.

### 4. Gerar o app assinado

Use um certificado real, porque as permissões de Acessibilidade e Monitoramento de Entrada ficam presas à assinatura: com assinatura ad-hoc (o padrão, `SIGN_IDENTITY=-`) o macOS pede as permissões de novo a **cada** build.

```bash
security find-identity -v -p codesigning        # copie o nome, ex.: "Apple Development: Fulano (XXXXXXXXXX)"
cd ../mac
SIGN_IDENTITY="Apple Development: Fulano (XXXXXXXXXX)" ./scripts/build-app.sh
```
Gera `mac/build/Space Micro.app` com o `.vsix` embutido em `Contents/Resources` (assinatura com hardened runtime).

- **Use `build-app.sh`.** `scripts/build-signed.sh` existe, mas tem a identidade pessoal do dono fixa no código (`export SIGN_IDENTITY=...`); só serve na máquina dele. Os entitlements (`mac/SpaceMicro.entitlements`: apple-events, usb, unsigned-executable-memory) são aplicados só por esse script e não são necessários para o fluxo básico.
- `CONFIG=debug` troca o build de `release` para debug.

**Como verificar:** `codesign -dv "build/Space Micro.app" 2>&1 | grep -E "Authority|Identifier"` mostra `Identifier=dev.tassio.spacemicro` e o seu certificado (com `-`, aparece `Signature=adhoc`).

### 5. Instalar e abrir

Instale em `~/Applications` (`/Applications` costuma ser bloqueado em Macs corporativos; funciona nos dois se você tiver permissão):

```bash
pkill -f "Space Micro" || true
mkdir -p ~/Applications && rm -rf ~/Applications/"Space Micro.app"
cp -R "build/Space Micro.app" ~/Applications/
open ~/Applications/"Space Micro.app"
```
**Como verificar:** aparece o ícone do app na barra de menus (sem ícone no Dock). Se o Gatekeeper reclamar de um `.app` copiado de outra máquina: `xattr -dr com.apple.quarantine ~/Applications/"Space Micro.app"`.

### 6. Permissões do macOS

No menu do app: **Permitir Acessibilidade…** e aceite o pedido de **Monitoramento de Entrada**. Caminho manual: **Ajustes do Sistema > Privacidade e Segurança > Acessibilidade** e **… > Monitoramento de Entrada**, ative **Space Micro** nos dois.

- Acessibilidade: o app envia teclas ao Cursor, lê a árvore de acessibilidade como reserva e (para o Cursor, que é Electron) liga `AXManualAccessibility`.
- Monitoramento de Entrada: necessário para o app ler o canal HID do teclado.
- Depois de conceder, **feche e abra o app de novo** se as teclas não responderem.

**Como verificar:** o menu do app deixa de mostrar o aviso de permissão e, com o teclado ligado, as teclas fazem coisas no Cursor.

### 7. Instalar os hooks do Cursor

No menu do app: **Diagnóstico > Instalar hooks**. Isso:

- grava `~/.cursor/hooks/space-micro-hook.sh` (executável; repassa o evento ao `bridge.sock` com `nc -U`, nunca bloqueia nem altera o agente);
- registra o script em `~/.cursor/hooks.json` para `sessionStart`, `beforeSubmitPrompt`, `afterAgentThought`, `preToolUse`, `postToolUse`, `afterFileEdit`, `afterAgentResponse`, `stop` e `sessionEnd`, **sem apagar** hooks seus; antes da primeira alteração guarda `~/.cursor/hooks.json.bak-space-micro`.

**Como verificar:** `grep -c space-micro-hook ~/.cursor/hooks.json` (esperado: 9; uma instalação antiga com 7 aparece como "Instalar hooks" de novo: reinstale) e `test -x ~/.cursor/hooks/space-micro-hook.sh && echo ok`; o item do menu passa a dizer "Reinstalar hooks". Funcional: mandar um prompt a um agente vinculado deixa o LED dele azul pulsando já no envio (enquanto o modelo pensa) e, ao terminar, verde (não confirmado em hardware, ver [limitações](#limitações-e-itens-não-verificados)).

### 8. Instalar a extensão ponte no Cursor

Pelo app: **Diagnóstico > Instalar extensão**. Equivalente manual:

```bash
/Applications/Cursor.app/Contents/Resources/app/bin/cursor --install-extension cursor-extension/space-micro-bridge.vsix --force
```
Depois **recarregue a janela do Cursor** (Command Palette > "Developer: Reload Window"). A extensão (`tassiolucas.space-micro-bridge`, **versão 0.3.0**) liga-se ao `bridge.sock` do app e tenta de novo a cada 3 s.

**Como verificar:**
- A barra de status do Cursor (canto direito) mostra `$(keyboard) SM` quando conectada e `$(debug-disconnect) SM` quando o app não foi achado; clicar tenta reconectar.
- A versão está em Extensions > "Space Micro Bridge" (deve ser 0.3.0; a 0.1.0 não conhece `cycleN` e o esforço cai no caminho de teclas; antes da 0.3.0, ⚡ e ✎ abrem e fecham o chat na janela clássica).
- No app: **Diagnóstico > Qual conversa está em foco?** inclui a linha `Extensão ponte: conectada`.
- Log da extensão: Output do Cursor, canal **Space Micro**.

### 9. Atalhos necessários no Cursor (`keybindings.json`)

O app envia `ctrl+alt+shift+e` (esforço), `+m` (modo), `+b` (barra lateral), `+p` (painel direito), e o Cursor precisa ter esses atalhos ligados aos comandos certos (um conjunto para a janela de agentes, `isGlass`, e outro para a clássica).

- Arquivo no macOS: `~/Library/Application Support/Cursor/User/keybindings.json` (caminho padrão da família VS Code; o `User/` é o mesmo diretório onde fica `globalStorage/state.vscdb`). Também abre por Command Palette > "Preferences: Open Keyboard Shortcuts (JSON)".
- O arquivo é JSON com comentários e um **array** no topo. **Não sobrescreva:** faça backup e **acrescente** as 8 entradas de [`cursor/keybindings.app.json`](cursor/keybindings.app.json) dentro do array existente (antes do `]` final, com vírgula na entrada anterior). Se o arquivo não existir, copie o conteúdo inteiro.
  ```bash
  F=~/Library/Application\ Support/Cursor/User/keybindings.json
  [ -f "$F" ] && cp "$F" "$F.bak-space-micro"
  [ -f "$F" ] || cp cursor/keybindings.app.json "$F"
  ```
- Antes de acrescentar, procure conflitos: `grep -n "ctrl+alt+shift+[embp]" "$F"`.
- Sem o app (plug and play) use [`cursor/keybindings.fallback.json`](cursor/keybindings.fallback.json) no lugar (ou além): `ctrl+alt+cmd+1..6` (Mac) e `ctrl+alt+shift+1..6` (Windows) para as teclas de agente.

**Como verificar:** no Cursor, Command Palette > "Preferences: Open Keyboard Shortcuts", busque `ctrl+alt+shift+e`: deve listar `glass.cycleModelParameter` (com `isGlass`) e `composer.cycleModelParameter`.

### 10. Onde ficam configuração, perfis e estado

| Caminho | O que é |
|---|---|
| `~/Library/Application Support/SpaceMicro/config.json` | modelos do knob, ações extras, tempos (edite em **Diagnóstico > Editar config.json** e use **Recarregar config.json**) |
| `~/Library/Application Support/SpaceMicro/profiles.json` | os 3 perfis (teclas, knob, joystick, IDE, cores); versionado e migrado automaticamente; se ilegível ou de versão nova, volta ao mapa padrão do Cursor |
| `~/Library/Application Support/SpaceMicro/slots.json` | vínculo das 6 teclas de agente com conversas (por id do Cursor) |
| `~/Library/Application Support/SpaceMicro/bridge.sock` | socket Unix do app (hooks e extensão se conectam aqui) |
| `~/.cursor/hooks.json`, `~/.cursor/hooks/space-micro-hook.sh` | hooks instalados no passo 7 |

O app não grava arquivo de log; mensagens aparecem como nota no menu da barra e, para a extensão, no canal de Output "Space Micro" do Cursor.

### 11. Atualizar

```bash
git pull
cd cursor-extension && ./package.sh && cd ../mac     # regera o .vsix (o build-app não o refaz se ele existir)
swift test
SIGN_IDENTITY="..." ./scripts/build-app.sh
pkill -f "Space Micro" || true; rm -rf ~/Applications/"Space Micro.app"; cp -R "build/Space Micro.app" ~/Applications/
open ~/Applications/"Space Micro.app"
```
Depois **Diagnóstico > Instalar extensão**, recarregue a janela do Cursor e reconfira `keybindings.json` se `cursor/keybindings.app.json` mudou. Com o mesmo certificado as permissões do macOS continuam valendo. Mudou o firmware? Ver [Firmware](#firmware).

### 12. Desinstalar

```bash
pkill -f "Space Micro" || true
rm -rf ~/Applications/"Space Micro.app"
/Applications/Cursor.app/Contents/Resources/app/bin/cursor --uninstall-extension tassiolucas.space-micro-bridge
rm -f ~/.cursor/hooks/space-micro-hook.sh        # e remova as entradas "space-micro-hook.sh" de ~/.cursor/hooks.json (ou restaure o .bak-space-micro)
rm -rf ~/Library/Application\ Support/SpaceMicro  # apaga config, perfis e vínculos
tccutil reset Accessibility dev.tassio.spacemicro; tccutil reset ListenEvent dev.tassio.spacemicro
```
Remova também as entradas `ctrl+alt+shift+e/m/b/p` do `keybindings.json` do Cursor.

### Checklist para o agente

- [ ] `sw_vers` >= 14, `swift --version` >= 5.9, Cursor instalado, `node` disponível
- [ ] `swift build && swift test` em `mac/` sem erros
- [ ] `cursor-extension/space-micro-bridge.vsix` gerado
- [ ] `build-app.sh` com `SIGN_IDENTITY` real; `codesign -dv` mostra `dev.tassio.spacemicro` e o certificado
- [ ] App copiado para `~/Applications` e aberto (ícone na barra de menus)
- [ ] Acessibilidade e Monitoramento de Entrada concedidos
- [ ] Hooks instalados (9 entradas em `~/.cursor/hooks.json`)
- [ ] Extensão 0.3.0 instalada, janela do Cursor recarregada, status bar `SM` conectado
- [ ] 8 atalhos `ctrl+alt+shift+e/m/b/p` no `keybindings.json` sem apagar os existentes
- [ ] Teclado conectado (USB ou Bluetooth); teste de [Uso](#uso) (knob, ⚡/modo, tecla de agente)

### Solução de problemas

| Sintoma | Causa provável | O que fazer |
|---|---|---|
| App não acha o teclado | cabo só de carga; firmware não é o Space Micro; Monitoramento de Entrada negado | `system_profiler SPUSBDataType` deve listar "Space Micro" (VID `303A`, PID `8362`); `python3 tools/sm_cli.py list`; conceda Monitoramento de Entrada e reabra o app |
| Bluetooth não conecta | não pareado ou bond antigo | parear "Space Micro" em Ajustes > Bluetooth; para limpar o bond: segure o touch 8 s sem usar mais nada; o canal vendor sobre BLE está **não verificado** |
| Permissões "resetam" a cada build | assinatura ad-hoc (`-`) | assine com `SIGN_IDENTITY` de um certificado Apple Development e use sempre o mesmo |
| Teclas não fazem nada no Cursor | falta Acessibilidade; atalhos `ctrl+alt+shift+*` ausentes no Cursor; Cursor sem foco | conferir passos 6 e 9; reabrir o app |
| Extensão não conecta (`SM` com ícone desconectado) | app fechado, extensão não instalada, janela não recarregada | abrir o app, `--install-extension`, recarregar a janela; clicar no item `SM` |
| `package.sh` ou `build-app.sh` falham ao gerar o `.vsix` | `node`/`npx` ausente ou rede/proxy corporativo bloqueando o npm | instalar Node; liberar `registry.npmjs.org`; gerar o `.vsix` em outra máquina e copiar para `cursor-extension/` |
| Esforço/modo não sincronizam com o Cursor | extensão 0.1.0 (sem `cycleN`); atalhos ausentes; banco ilegível | reinstalar a extensão (passo 8), conferir passo 9; **este é o item em depuração ativa**, ver [limitações](#limitações-e-itens-não-verificados) |
| LED do agente não muda | hooks não instalados ou Cursor não reiniciado | passo 7; reinicie o Cursor; confira o `nc` (vem com o macOS) |
| App fechado e as teclas mudaram de função | é o modo plug and play (~3 s sem `sm.hello`) | esperado; use `cursor/keybindings.fallback.json` (ver [Uso](#sem-o-app-plug-and-play)) |

## Uso

### Com o app (mapa padrão dos perfis)

Mapa padrão do perfil "Cursor" (conforme `mac/Sources/SMCore/Profile.swift`; tudo é editável na janela de configuração). Quando este mapa divergir de textos antigos em `CLAUDE.md` ou `docs/`, vale o código.

| Controle | Ação |
|---|---|
| AG00..AG05 (fileira de cima) | **Toque longo** (~0,6 s) vincula a tecla à conversa do agente em foco (de novo na mesma conversa desvincula); **toque curto** volta para aquela conversa. O título vem do banco do Cursor, e os slots são chaveados pelo id da conversa. |
| Knob (girar) | **Esforço** do modelo em laço fechado: cada clique move um alvo (trava nas pontas, não dá a volta); ao parar de girar (~180 ms) o app manda **um** envio até o alvo e confere no banco do Cursor. Anel e ⚡ acendem na hora na cor do alvo. |
| Knob (clicar) | Enter |
| ⚡ (ACT06) | Próximo modo do agente (ordem de `cycleMode`: Plan, Ask, Multitask, Debug); acende na cor do modo |
| ✓ (ACT07) | Aceitar tudo (Cmd+Enter) |
| ⊗ (ACT08) | Esc se houver menu aberto; senão fecha a aba |
| ↗ (ACT09) | Novo chat lateral (Cmd+Shift+S) |
| 🎤 (ACT10) | Voz (Cmd+Shift+Space) |
| ✎ (ACT11) | Escrever no chat (Cmd+L) |
| ↵ (ACT12) | Enter; com texto selecionado, Add to Chat (Cmd+L); senão Cmd+Enter |
| Joystick | Esquerda/direita: abre/fecha a barra lateral/painel direito. Cima/baixo: modelo anterior/seguinte no seletor ao vivo (padrão do perfil; configurável por direção). Com lista/menu aberto ou **touch segurado**, o joystick manda setas. O joystick não tem clique. |
| Touch segurado ≥ 1,5 s (sem usar mais nada) | Troca o perfil 1 → 2 → 3 → 1; o anel da base pisca N vezes (branco, ciano, magenta). Vale com e sem app. |
| Touch segurado ≥ 8 s (sem usar mais nada) | Apaga o pareamento Bluetooth |

Perfis 1–3: cada um tem nome, mapa de teclas, joystick e a **IDE** que controla (menu "IDE" da janela de configuração; só o Cursor tem controle completo; veja [Outras IDEs](#outras-ides-protocolo-e-desenvolvimento)). O anel não tem cor por perfil: mostra sempre a cor do esforço atual. Com a IDE do perfil fora de foco, o app a traz para a frente antes do atalho.

Com o Cursor aberto e o teclado parado, o app **espelha** o modelo, o modo e o esforço reais da conversa selecionada (lidos do banco): se você trocar pelo mouse, o aparelho acompanha.

### Sem o app (plug and play)

Com o app fechado (ou ~3 s sem heartbeat) o teclado é um HID comum. **Mod** = Cmd no Mac, Ctrl no Windows; o SO é um ajuste guardado no teclado (padrão **Mac**): **segure o touch e aperte ↵ (ACT12)** para alternar (o anel pisca ~1 s: branco = Mac, azul = Windows). Importe [`cursor/keybindings.fallback.json`](cursor/keybindings.fallback.json) no Cursor para as teclas de agente.

| Controle | Envia |
|---|---|
| ✓ / ⊗ | Mod+Enter / Mod+Backspace |
| ↗ | Próximo modo do agente: Mod+L e, ~250 ms depois, Shift+Tab |
| 🎤 / ✎ | Mod+Shift+Space / Mod+L |
| ↵ e clique do knob | Enter |
| AG00..AG05 | Mac: Ctrl+Opt+Cmd+1..6. Windows: Ctrl+Alt+Shift+1..6 |
| Knob girando | Seletor de modelo: o 1º clique manda Mod+/ e, ~250 ms depois, a seta; os seguintes mandam Baixo (horário) / Cima (anti-horário); ~1 s parado = Enter automático |
| ⚡ + knob | ⚡ arma o modo raciocínio por ~3 s; cada clique do knob manda o atalho de ciclar o parâmetro (Windows Ctrl+Alt+/, Mac Cmd+Shift+/) |
| Joystick | Setas |
| Touch ≥ 1,5 s / ≥ 8 s | Troca de perfil / apaga o bond BLE (como acima). Hoje os 3 perfis têm o mesmo mapa. |

### LEDs

| Onde | Significado |
|---|---|
| Teclas de agente (status vindo dos hooks) | azul pulsando = rodando; amarelo pulsando = pergunta do agente; amarelo fixo = plano pronto; verde pulsando devagar = terminou (não visto); verde fraco = visto; vermelho pulsando rápido = erro; branco fraco = parado; apagado = sem conversa vinculada. As cores são editáveis. |
| ⚡ | cor do modo atual (no mapa padrão) ou do esforço (se a tecla for configurada como esforço): rampa azul → verde → amarelo → laranja → vermelho |
| Anel da base | sempre a cor do **esforço** atual (none cinza, minimal ciano, low azul, medium verde, high amarelo, xhigh laranja, max vermelho), com transição suave (~0,3 s) ao trocar de nível; ao trocar de **modo** pisca ~1,5 s na cor do modo (Agent verde, Plan azul, Ask amarelo, Multitask roxo, Debug vermelho). Uma cor fixa por perfil sobrescreve. |
| Demais teclas de comando | apagadas (só acendem se o perfil der cor) |

### Janela de configuração

Menu da barra > **Abrir configuração…**: mapa visual do teclado; clique numa tecla, no knob, joystick, touch ou anel para escolher a função, o atalho próprio e a cor; troca de perfil e de IDE; cores de status dos agentes, dos modos e dos níveis de esforço (por modelo, opcional); salva automaticamente. Design em [docs/design/app-config.md](docs/design/app-config.md).

## Firmware

Os binários já estão compilados em `firmware/dist/` (versão `0.2.0-space-micro`, SHA256SUMS conferido pelo `flash.py`); **não precisa do ESP-IDF** para gravar. Funciona em Windows ou Mac; só Python 3 e `pip install esptool pyserial`. Passo a passo completo e com explicações: [docs/FLASHING.md](docs/FLASHING.md). Resumo:

```bash
cd firmware
python3 -m serial.tools.list_ports -v                 # descubra a porta do aparelho
python3 tools/enter_download.py --port <PORTA>         # reinicia em modo ROM e mostra a nova porta
python3 -m esptool --chip esp32s3 --port <PORTA_ROM> --before no_reset --after no_reset read_mac
python3 tools/flash.py --port <PORTA_ROM> --expected-mac AA:BB:CC:DD:EE:FF --build-dir dist --backup-dir device-backups
```

### Regras de segurança da flash (obrigatórias)

- **Nunca** use `erase_flash` nem "Restore Factory Settings". Grave **só** com `firmware/tools/flash.py`.
- O `flash.py` confere o MAC, garante um **backup verificado dos 16 MB** em `firmware/device-backups/` (fora do Git; **guarde**) e só refaz o backup se não houver um válido desse MAC (ou com `--force-backup`). Depois grava apenas bootloader, tabela de partições, `otadata` e o slot `factory` (0x20000); o firmware oficial em `ota_0`/`ota_1` fica intacto.
- **Confirme a porta e o MAC** com o dono do aparelho antes de gravar. Não grave em outro aparelho sem checar o MAC.
- Para restaurar a imagem original: `python3 -m esptool --chip esp32s3 --port <PORTA_ROM> write_flash 0 device-backups/<pasta>/flash.bin`.

Recompilar o firmware (só se mudar o código): ESP-IDF **5.5.4** e `python tools/build.py` (opção `--compat-codex` volta à identidade `303A:8360`); o resultado em `build/` pode substituir `dist/` no `--build-dir`. Testes de host do firmware em `firmware/tests/`.

## Outras IDEs, protocolo e desenvolvimento

- **Outras IDEs:** [ides/README.md](ides/README.md): VS Code e forks (`ides/vscode.keybindings.json`), Zed (`ides/zed.keymap.json`); fora do Cursor as teclas de agente enviam `ctrl+alt+shift+1..6`.
- **Protocolo** HID vendor (`sm.*`, report 6, USB e BLE): [docs/PROTOCOL.md](docs/PROTOCOL.md). Para depurar o aparelho sem o app: `pip install hidapi && python3 tools/sm_cli.py monitor`.
- **Desenvolvimento:** código sempre em inglês, textos ao usuário em português (Brasil). A lógica fica em `mac/Sources/SMCore` (Swift puro, testável até no Linux: `swift test`); o app em `mac/Sources/SpaceMicro` só faz a cola com IOKit/AppKit/SQLite. No firmware a lógica do plug and play é a máquina de estados `firmware/main/app/agent_keymap.{hpp,cpp}` (testes em `firmware/tests/keymap_test.cpp`). Uma branch e um PR por tarefa, com testes.

## Limitações e itens não verificados

Seja honesto ao reportar estado; o checklist completo está em [docs/ARCHITECTURE.md](docs/ARCHITECTURE.md#verificação-no-aparelho).

- **Sincronização do esforço (knob) com o Cursor está em depuração ativa:** o laço fechado (`EffortController` + `cycleN` da extensão 0.2.0 + verificação no banco) foi implementado, mas o dono relatou oscilação do anel/seletor ao girar o knob. Não presuma que funciona.
- Não confirmados em hardware/Mac: modo (⚡ no mapa padrão) e a ordem exata de `cycleMode`, `glass.togglePanel`, joystick esquerda/direita, espelhamento de modelo/modo, status dos agentes pelos hooks, Bluetooth (canal vendor), troca de IDE e presets de VS Code/Zed, toque longo/curto nas teclas de agente na janela de agentes, e o fallback plug and play (atalhos após ~3 s sem heartbeat).
- Confirmados: knob escolhe/lê modelo no Mac e o seletor com `cmd+/` (conferido), 13 teclas, clique do knob, joystick e touch no Windows (`sm_cli.py monitor`), sentido do knob.
- O formato do `state.vscdb` (esforço, modo, conversas) foi conferido no Cursor 3.34 do **Windows**; no Mac presume-se o mesmo formato. Se o Cursor mudar o esquema, a leitura pode falhar.
- Pendência de firmware: no plug and play (sem app) ↗ ainda é o próximo modo e ⚡ o esforço, o oposto do mapa com app (⚡ = modo, ↗ = chat lateral). Será alinhado depois.
- Passos 8 e 9 e o caminho do `keybindings.json` seguem o comportamento padrão de VS Code/Cursor e o código do instalador; `--install-extension`/`--uninstall-extension` são do CLI da família VS Code (o instalador do app usa `--install-extension ... --force`).

## Licença e créditos

MIT. O firmware deriva do AI Micro Basic 0.1.0 (MIT, © 2026 虾米实验室 / Xiami Lab): ver `firmware/LICENSE-AI-MICRO-BASIC` e `firmware/THIRD_PARTY_NOTICES.md`. Projeto independente, sem relação com OpenAI, Work Louder, Cursor ou 虾米实验室.

Referências da comunidade: docs do fabricante em micro.diyshare.cn (hoje micro.xiami-lab.com); `wallacezzzzz007/Ed.Board` (GPL-3, usado só como referência, **sem copiar código**); `kyungtaek/keyberth` (MIT, estratégia de slot OTA); `imliubo/codex-micro-4-core2` e `A1mAssist/codex-micro-adapter` (protocolo Codex Micro).
