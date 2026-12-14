# Firmware pronto para gravar — 0.1.0-projeto-keyboard

Compilado com ESP-IDF 5.5.4 (identidade "Projeto Keyboard", 303A:8362). Para gravar, **não precisa do ESP-IDF**:
só Python + `pip install esptool pyserial`. Passo a passo em [../../docs/FLASHING.md](../../docs/FLASHING.md).

| Arquivo | Endereço |
|---|---|
| bootloader/bootloader.bin | 0x0 |
| partition_table/partition-table.bin | 0x8000 |
| ota_data_initial.bin | 0xF000 |
| projeto_keyboard.bin | 0x20000 |
