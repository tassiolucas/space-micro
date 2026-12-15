# Gravar e restaurar o firmware

> ⚠️ Não use "Restore Factory Settings" nem `erase-flash`. O script abaixo **garante um backup completo verificado dos 16 MB antes** e só escreve bootloader, tabela de partições, `otadata` e o slot `factory`. Os slots OTA com o firmware oficial ficam intactos.

## 1. Preparar (Windows ou Mac)

O firmware já vem compilado em `firmware/dist/`. Para gravar, basta Python 3:

```powershell
pip install esptool pyserial
cd "D:\Projetos\Projeto Keyboard\firmware"
```

Para recompilar depois de mudar o código, use o ESP-IDF 5.5.4 e `python tools/build.py`. Isso gera `build/`, que pode substituir `dist/` nos comandos abaixo.

## 2. Entrar em modo download e ler o MAC

Ligue o teclado por USB **com cabo de dados** (ligado e com o firmware de fábrica).

```powershell
python -m serial.tools.list_ports -v              # descubra a porta (ex.: COM27)
python tools/enter_download.py --port COM27       # reinicia em modo ROM e mostra a nova porta (ex.: COM28)
python -m esptool --chip esp32s3 --port COM28 --before no_reset --after no_reset read_mac
```

Anote o `MAC` exibido.

> Se o `enter_download.py` não achar a porta ROM: desligue o teclado, segure **BOOT** (se a sua placa expuser esse botão) ou use o modo download do site do fabricante. Depois rode o `read_mac`.

## 3. Gravar (com backup automático)

```powershell
python tools/flash.py --port COM28 --expected-mac AA:BB:CC:DD:EE:FF --build-dir dist --backup-dir device-backups
```

O `flash.py` faz, nesta ordem:

1. Confere o MAC.
2. Procura em `--backup-dir` um backup desse MAC com `flash.bin` de exatamente 16 MiB que bate com o `sha256.txt`. Se existir, **não refaz o backup** e informa em qual está se apoiando. Pastas vazias, parciais, com hash divergente ou de outro MAC não contam.
3. Se não existir (ou com `--force-backup`), lê os 16 MB e verifica a leitura bloco a bloco em `device-backups/<data>-<MAC>/flash.bin`. A leitura vai para uma pasta `.partial` que só é renomeada ao terminar; se abortar, nada fica para trás.
4. Só então grava os 4 arquivos (aprox. 650 KB), confere com `verify_flash` e reinicia por watchdog.

**Guarde esse backup**: ele tem a imagem original. A pasta `device-backups/` está no `.gitignore`.

Ao reiniciar, o teclado aparece como **Space Micro**. Sem o app, ele já funciona como teclado plug and play (ex.: ✓ = Cmd+Enter, joystick = setas). Para conferir, abra o serial e envie `STATUS`: deve vir `"version":"0.1.0-space-micro"`. Ou rode `python ../tools/sm_cli.py monitor`.

## 4. Atualizar depois

Com o nosso firmware, o caminho de recuperação continua o mesmo: abrir a porta CDC a **1200 baud** coloca o chip em modo ROM (`enter_download.py`). Então repita o passo 3.

## 5. Voltar ao original

- **Pelo backup (garantido):** entre em modo download e grave a imagem inteira:
  ```bash
  python -m esptool --chip esp32s3 --port COM28 write_flash 0 device-backups/<pasta>/flash.bin
  ```
- **Pelo site do fabricante:** com o nosso firmware rodando, a página de firmware do AI Micro também consegue colocar o chip em ROM pela CDC e instalar a versão oficial.

## Plug and play sem o app

Sem heartbeat do app, o firmware manda os atalhos de `firmware/main/app/fallback_keymap.hpp`. As 6 teclas de agente mandam `Ctrl+Opt+Cmd+1..6` (Mac) ou `Ctrl+Alt+Shift+1..6` (Windows; alterne com touch + ↵). O mapa completo está no README e a lógica em `agent_keymap.hpp`. Para usá-las sem o app, importe `cursor/keybindings.fallback.json` nos atalhos do Cursor e ajuste os comandos.
