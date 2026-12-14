// SPDX-License-Identifier: MIT
// Identidade USB/BLE do Projeto Keyboard. Um único lugar para trocar nome/VID/PID.
#pragma once
#include "sdkconfig.h"
#include <cstdint>
namespace pk {
#if CONFIG_PK_COMPAT_CODEX_IDENTITY
inline constexpr uint16_t usb_vid = 0x303A, usb_pid = 0x8360;
inline constexpr const char* manufacturer = "CodexMicro";
inline constexpr const char* product = "Project2077";
inline constexpr const char* ble_name = "Codex Micro";
#else
// 0x303A é o VID da Espressif. 0x8362 é um PID de uso pessoal/desenvolvimento,
// diferente do 0x8360 usado pelo firmware de fábrica.
inline constexpr uint16_t usb_vid = 0x303A, usb_pid = 0x8362;
inline constexpr const char* manufacturer = "Projeto Keyboard";
inline constexpr const char* product = "Projeto Keyboard";
inline constexpr const char* ble_name = "Projeto Keyboard";
#endif
inline constexpr const char* firmware_family = "projeto-keyboard";
}
