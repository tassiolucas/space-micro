# Gravar e restaurar o firmware

> ⚠️ Não use "Restore Factory Settings" nem `erase-flash`. O script abaixo **faz backup completo dos 16 MB antes** e só escreve bootloader, tabela de partições, `otadata` e o slot `factory`. Os slots OTA com o firmware oficial ficam intactos.

## 1. Preparar (Windows, macOS ou Linux)

Instale o **ESP-IDF 5.5.4** ([guia da Espressif](https://docs.espressif.com/projects/esp-idf/en/v5.5.4/esp32s3/get-started/index.html)) e ative o ambiente (`export.ps1` / `. export.sh`).

```bash
cd firmware
python tools/build.py                 # gera build/projeto_keyboard.bin
python tests/run.py                   # testes de host (precisa de g++)
```

## 2. Descobrir porta e MAC

Com o firmware de fábrica, ligue o teclado por USB **com cabo de dados**.
1. Liste as portas: `python -m serial.tools.list_ports -v`
2. Abra o terminal serial a 115200 (`python -m serial.tools.miniterm COM27 115200`), envie `STATUS` e anote o `base_mac`. Feche o terminal.

> Se o firmware de fábrica não responder a `STATUS`, use `esptool --port COMx read_mac` com o teclado em modo download.

## 3. Entrar em modo download e gravar

```bash
python tools/enter_download.py --port COM27          # mostra a nova porta ROM (ex.: COM28)
python tools/flash.py --port COM28 --expected-mac AA:BB:CC:DD:EE:FF \
    --build-dir build --backup-dir device-backups
```

O `flash.py` confere o MAC, lê e verifica os 16 MB em `device-backups/<data>-<MAC>/flash.bin` e só então grava. **Guarde esse backup**: ele tem seus pareamentos e a imagem original. `device-backups/` está no `.gitignore`.

Ao reiniciar, envie `STATUS` pelo serial: `version` deve ser `0.1.0-projeto-keyboard` e `firmwareFamily` deve ser `projeto-keyboard`.

## 4. Atualizar depois

Com o nosso firmware, o caminho de recuperação continua o mesmo: abrir a porta CDC a **1200 baud** coloca o chip em modo ROM (`enter_download.py`). Então repita o passo 3.

## 5. Voltar ao original

- **Pelo backup (garantido):** entre em modo download e grave a imagem inteira:
  ```bash
  python -m esptool --chip esp32s3 --port COM28 write_flash 0 device-backups/<pasta>/flash.bin
  ```
- **Pelo site do fabricante:** com o nosso firmware rodando, a página de firmware do AI Micro também consegue colocar o chip em ROM pela CDC e instalar a versão oficial.

## Plug and play sem o app

Sem heartbeat do app, o firmware manda os atalhos de `firmware/main/app/fallback_keymap.hpp`. As 6 teclas de agente mandam `Ctrl+Opt+Cmd+1..6`. Para usá-las sem o app, importe `cursor/keybindings.fallback.json` nos atalhos do Cursor e ajuste os comandos.
