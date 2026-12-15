// SPDX-License-Identifier: MIT
// Shortcuts sent while the Mac app is NOT connected (plug and play mode).
// These are HID usages (table 0x07), not ASCII. Modifiers are the bits of report byte 0.
#pragma once
#include <array>
#include <cstdint>
namespace sm {
enum Mod : uint8_t { Ctrl = 0x01, Shift = 0x02, Opt = 0x04, Cmd = 0x08 };
struct Chord { uint8_t mod = 0, key = 0; };
namespace usage {
inline constexpr uint8_t A = 0x04, L = 0x0F, T = 0x17, N1 = 0x1E;
inline constexpr uint8_t Enter = 0x28, Esc = 0x29, Backspace = 0x2A, Tab = 0x2B, Slash = 0x38;
inline constexpr uint8_t Right = 0x4F, Left = 0x50, Down = 0x51, Up = 0x52;
}
// Order = aim::key_ids: AG00..AG05 (6 agent keys), ACT06..ACT12.
// AG: Ctrl+Opt+Cmd+1..6 are unused chords; bind them in Cursor's keybindings.json
// (see cursor/keybindings.fallback.json) to use the keyboard without the app.
inline constexpr std::array<Chord, 13> key_chords = {{
    {Ctrl | Opt | Cmd, usage::N1 + 0}, {Ctrl | Opt | Cmd, usage::N1 + 1}, {Ctrl | Opt | Cmd, usage::N1 + 2},
    {Ctrl | Opt | Cmd, usage::N1 + 3}, {Ctrl | Opt | Cmd, usage::N1 + 4}, {Ctrl | Opt | Cmd, usage::N1 + 5},
    {Cmd, usage::T},              // ACT06 ⚡  new chat tab
    {Cmd, usage::Enter},          // ACT07 ✓  accept all
    {Cmd, usage::Backspace},      // ACT08 ⊗  reject all
    {Shift, usage::Tab},          // ACT09 ↗  toggle agent mode
    {0, 0},                       // ACT10 🎤 (no shortcut in plug and play mode)
    {Cmd, usage::L},              // ACT11 ✎  focus the chat input
    {0, usage::Esc},              // ACT12 ☺  Esc
}};
inline constexpr Chord encoder_cw = {Cmd, usage::Slash};          // next model
inline constexpr Chord encoder_ccw = {Cmd | Shift, usage::Slash};  // previous model (if bound)
inline constexpr Chord encoder_press = {0, usage::Enter};
inline constexpr Chord encoder_chord(int clockwise_steps) { return clockwise_steps > 0 ? encoder_cw : encoder_ccw; }
// Direction: Center, Right, Up, Left, Down
inline constexpr std::array<uint8_t, 5> joystick_keys = {0, usage::Right, usage::Up, usage::Left, usage::Down};
}
