# Hardware — AI Micro Board3 (ESP32-S3-WROOM-1-N16R8)

Fonte: `firmware/main/board/pins.hpp` (do AI Micro Basic). Não use em outras revisões de placa.

| Periférico | GPIO / uso |
|---|---|
| Buzzer | 1 (LEDC PWM) |
| Botão de energia | 2 (ativo em nível baixo) |
| 21× WS2812B-2020 | 3 (RMT, GRB): base 0–7, comandos 8–14, agentes 15–20 |
| Bateria | 4 / ADC1_CH3, divisor ×2 (bateria de 2000 mAh) |
| Touch | 7 (baseline na inicialização + 5%; não toque ao ligar) |
| Joystick | X = 10 / ADC1_CH9, Y = 9 / ADC1_CH8 (4 direções digitais) |
| Encoder EC11 | A = 13, B = 12, clique = 11 |
| 74HC165 (teclas) | CP = 14, PL = 21, CE = 47, dados = 48 |
| USB nativo | D− = 19, D+ = 20 (HID + CDC + caminho de recuperação ROM) |
| LEDs indicadores | 40 / 39 / 38 (ativos em nível baixo) |
| Carregando / cheio | 41 / 42 (ativos em nível baixo) |

| Tecla | AG00 | AG01 | AG02 | AG03 | AG04 | AG05 | ACT06 ⚡ | ACT07 ✓ | ACT08 ⊗ | ACT09 ↗ | ACT10 🎤 | ACT11 ✎ | ACT12 ↵ |
|---|---|---|---|---|---|---|---|---|---|---|---|---|---|
| bit 74HC165 | 9 | 15 | 7 | 8 | 11 | 14 | 3 | 4 | 10 | 13 | 6 | 5 | 12 |
| LED | 20 | 19 | 15 | 16 | 17 | 18 | 14 | 13 | 12 | 11 | 8 | 9 | 10 |

Partições (iguais às do fabricante, não mexer): `nvs` 0x9000, `otadata` 0xF000, `factory` 0x20000 (2 MB, **o nosso firmware**), `ota_0` 0x220000 e `ota_1` 0x620000 (firmware oficial), `basic_nvs` 0xC30000 (pareamento BLE do nosso firmware).
