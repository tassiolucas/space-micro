# Space Micro — contexto para o Claude Code

Responda em **português (Brasil)**. O dono é o Tássio, dev Android/iOS. Ele quer usar o teclado **AI Micro** (clone chinês do Codex Micro da OpenAI × Work Louder, comprado no AliExpress, ESP32‑S3 N16R8, placa "Board3") como painel de agentes do **Cursor no macOS**, por USB e Bluetooth.

## Estado atual (14/12/2026)

- `firmware/` — ESP-IDF **5.5.4**, derivado do **AI Micro Basic 0.1.0** (MIT, do fabricante 虾米实验室 / Xiami Lab). Compila com `-Werror`. Binários prontos em `firmware/dist/` (SHA256SUMS conferido). **Gravado no aparelho em 14/12/2026** (MAC `7C:4F:AD:0E:C3:AC`; backup original em `firmware/device-backups/20261214-210131-7C4FAD0EC3AC/`). Testado no Windows com `sm_cli.py monitor`: 13 teclas, clique do knob, joystick e touch OK; sentido do knob corrigido (`d767bce`) e conferido no aparelho. Fallback sem heartbeat ainda não testado.
- `mac/` — Swift Package: `SMCore` (lógica pura, 13 testes passando no Linux) + `SpaceMicro` (app de barra de menus: IOKit HID, CGEvent, Acessibilidade, socket Unix). **O app nunca foi compilado no macOS**: espere pequenos ajustes de API no primeiro `swift build`.
- `cursor-extension/` — extensão ponte em JS puro. `package.sh` gera o `.vsix` (o `.vsix` está fora do Git).
- `tools/sm_cli.py` — testa o teclado por HID (`pip install hidapi`): `list`, `monitor`, `demo`, `beep`, `status`.
- Docs: `docs/ARCHITECTURE.md` (inclui o **checklist de verificação no aparelho**), `docs/PROTOCOL.md`, `docs/FLASHING.md`, `docs/HARDWARE.md`.

## Decisões do Tássio (não mudar sem perguntar)

1. Arquitetura: **firmware próprio + app Swift nativo na barra de menus + hooks do Cursor + extensão ponte**.
2. **6 teclas de agente** (fileira de cima, AG00–AG05): **toque longo** vincula a tecla à aba de chat em foco (toque longo de novo na mesma aba desvincula); **toque curto** foca a aba; o LED mostra o status vindo dos hooks.
3. **Knob girando** controla o **seletor de modelo do Cursor** (sem app: Mod+/ e setas, Enter automático após ~1 s; clique = Enter). **⚡ + knob** = modo raciocínio (cicla o parâmetro); **touch + knob** = modos do agente (Mod+L, depois Shift+Tab); **↗** = novo chat lateral (Mod+Shift+S). O sistema do host (Mac/Windows) é um ajuste guardado: touch + ↵ (ACT12) alterna. A lista de modelos com anel de LEDs é só do modo ligado ao app.
4. **Joystick**: setas sem o app. Com o app: automático (lista/menu/pergunta aberta = setas; senão cima/baixo rola o chat); segurar o touch força setas. O joystick não tem clique. Touch segurado ≥ 3 s **sem outra entrada** apaga o bond BLE.
5. Identidade USB/BLE própria `303A:8362` "Space Micro", para o ChatGPT Desktop não disputar o aparelho. A flag `--compat-codex` volta para `303A:8360`.

## Regras de segurança da flash

- **Nunca** `erase_flash` nem "Restore Factory Settings". Gravar só com `firmware/tools/flash.py`. Ele confere o MAC, garante um **backup verificado dos 16 MB** em `firmware/device-backups/` (gitignored, **guardar**): só refaz se não houver um válido desse MAC (ou com `--force-backup`) e grava apenas bootloader, tabela de partições, `otadata` e `factory` (0x20000). O firmware oficial em `ota_0`/`ota_1` fica intacto.
- Para restaurar: `python -m esptool --chip esp32s3 --port COMx write_flash 0 device-backups/<pasta>/flash.bin`.
- Confirme a porta e o MAC com o Tássio antes de gravar.

## Próximos passos

1. **No Windows (agora):** gravar o firmware seguindo `docs/FLASHING.md` (Python + `pip install esptool pyserial`; não precisa do ESP-IDF). Depois `python tools/sm_cli.py monitor` e itens 1–2 do checklist em `docs/ARCHITECTURE.md`: sentido do knob, as 13 teclas, joystick e o fallback de atalhos ~3 s sem heartbeat.
2. **No Mac da empresa:** primeiro o plug and play (sem app). Depois `cd mac && swift build`, corrigir erros, `scripts/build-app.sh` (assinar com o certificado Apple Development dele para as permissões não resetarem), instalar hooks e extensão, e rodar os itens 3–7 do checklist (BLE, árvore de Acessibilidade, comandos do Cursor, seletor de modelo, hooks). Atenção: MDM/Zscaler do Mac corporativo podem bloquear Acessibilidade, Monitoramento de Entrada ou o `pip`/`npm`.
3. Ideia futura discutida: Wi‑Fi do ESP32‑S3 em modo AP **sob demanda** (portal de configuração / OTA). Hoje está desligado.

## Referências

- Docs do fabricante: micro.diyshare.cn (hoje micro.xiami-lab.com). Código-fonte base: `downloads/ai-micro-basic/0.1.0/ai-micro-basic-0.1.0-source.zip` (sha256 `fe5c2d52…854d825b`).
- Projetos da comunidade usados como referência: `wallacezzzzz007/Ed.Board` (GPL-3 — **não copiar código**), `kyungtaek/keyberth` (MIT, estratégia de slot OTA), `imliubo/codex-micro-4-core2` e `A1mAssist/codex-micro-adapter` (protocolo Codex Micro).
- GitHub: repo privado `tassiolucas/space-micro` (criado em 14/12/2026).
