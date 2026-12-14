// SPDX-License-Identifier: MIT
// Atalhos enviados quando o app do Mac NÃO está ligado (modo plug and play).
// São usages HID (tabela 0x07), não ASCII. Modificadores: bits do byte 0 do report.
#pragma once
#include <array>
#include <cstdint>
namespace pk {
enum Mod : uint8_t { Ctrl = 0x01, Shift = 0x02, Opt = 0x04, Cmd = 0x08 };
struct Chord { uint8_t mod = 0, key = 0; };
namespace usage {
inline constexpr uint8_t A = 0x04, L = 0x0F, T = 0x17, N1 = 0x1E;
inline constexpr uint8_t Enter = 0x28, Esc = 0x29, Backspace = 0x2A, Tab = 0x2B, Slash = 0x38;
inline constexpr uint8_t Right = 0x4F, Left = 0x50, Down = 0x51, Up = 0x52;
}
// Ordem = aim::key_ids: AG00..AG05 (6 teclas de agente), ACT06..ACT12.
// AG: Ctrl+Opt+Cmd+1..6 — combinações livres; ligue-as no Cursor em keybindings.json
// (ver cursor/keybindings.fallback.json) se quiser usar o teclado sem o app.
inline constexpr std::array<Chord, 13> key_chords = {{
    {Ctrl | Opt | Cmd, usage::N1 + 0}, {Ctrl | Opt | Cmd, usage::N1 + 1}, {Ctrl | Opt | Cmd, usage::N1 + 2},
    {Ctrl | Opt | Cmd, usage::N1 + 3}, {Ctrl | Opt | Cmd, usage::N1 + 4}, {Ctrl | Opt | Cmd, usage::N1 + 5},
    {Cmd, usage::T},              // ACT06 ⚡  nova aba de chat
    {Cmd, usage::Enter},          // ACT07 ✓  aceitar tudo
    {Cmd, usage::Backspace},      // ACT08 ⊗  rejeitar tudo
    {Shift, usage::Tab},          // ACT09 ↗  alternar modo do agente
    {0, 0},                       // ACT10 🎤 (sem atalho no modo plug and play)
    {Cmd, usage::L},              // ACT11 ✎  focar o campo do chat
    {0, usage::Esc},              // ACT12 ☺  Esc
}};
inline constexpr Chord encoder_cw = {Cmd, usage::Slash};          // próximo modelo
inline constexpr Chord encoder_ccw = {Cmd | Shift, usage::Slash};  // modelo anterior (se existir)
inline constexpr Chord encoder_press = {0, usage::Enter};
// Direction: Center, Right, Up, Left, Down
inline constexpr std::array<uint8_t, 5> joystick_keys = {0, usage::Right, usage::Up, usage::Left, usage::Down};
}
