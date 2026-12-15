// SPDX-License-Identifier: MIT
// Static key map used while the Mac app is NOT connected (plug and play mode), per host OS.
// These are HID usages (table 0x07), not ASCII. Modifiers are the bits of report byte 0.
// Shortcuts were read from Cursor 3.34 (agent mode). Behaviour that depends on state or time
// (model picker, reasoning mode, agent-mode cycling, touch profiles) lives in agent_keymap.hpp.
#pragma once
#include <array>
#include <cstdint>
namespace sm {
enum Mod : uint8_t { Ctrl = 0x01, Shift = 0x02, Opt = 0x04, Cmd = 0x08 };  // Opt = Alt on Windows
struct Chord {
    uint8_t mod = 0, key = 0;
    constexpr bool empty() const { return !mod && !key; }
    constexpr bool operator==(const Chord& o) const { return mod == o.mod && key == o.key; }
};
enum class HostOs : uint8_t { Mac = 0, Windows = 1 };
inline constexpr HostOs default_host_os = HostOs::Mac;
inline constexpr HostOs other(HostOs os) { return os == HostOs::Mac ? HostOs::Windows : HostOs::Mac; }
// "Mod" of the docs: Cmd on Mac, Ctrl on Windows.
inline constexpr uint8_t primary_mod(HostOs os) { return os == HostOs::Mac ? Cmd : Ctrl; }
namespace usage {
inline constexpr uint8_t A = 0x04, L = 0x0F, S = 0x16, N1 = 0x1E;
inline constexpr uint8_t Enter = 0x28, Esc = 0x29, Backspace = 0x2A, Tab = 0x2B, Space = 0x2C, Slash = 0x38;
inline constexpr uint8_t Right = 0x4F, Left = 0x50, Down = 0x51, Up = 0x52;
}
// Key indices = aim::key_ids order: AG00..AG05 (agent keys), ACT06..ACT12.
inline constexpr unsigned kAct06 = 6, kAct09 = 9, kAct12 = 12, kKeyCount = 13;
// Profiles: touch held >= 1.5 s cycles 1 -> 2 -> 3 -> 1. Today every profile uses the Cursor map below;
// a different map per profile is added by branching in profile_key_chord().
inline constexpr uint8_t kProfileCount = 3, kDefaultProfile = 1;
inline constexpr bool valid_profile(unsigned n) { return n >= 1 && n <= kProfileCount; }
inline constexpr uint8_t next_profile(uint8_t n) { return n >= kProfileCount ? uint8_t(1) : uint8_t(n + 1); }
// Base ring colour of the profile blink: 1 white, 2 cyan, 3 magenta.
inline constexpr uint32_t profile_color(uint8_t n) { return n == 2 ? 0x00FFFF : n == 3 ? 0xFF00FF : 0xFFFFFF; }
// AG00..AG05: Mac Ctrl+Opt+Cmd+1..6, Windows Ctrl+Alt+Shift+1..6 (never Win-key combos).
// Bind them in Cursor's keybindings.json (see cursor/keybindings.fallback.json).
inline constexpr Chord agent_chord(HostOs os, unsigned n) {
    return {uint8_t(os == HostOs::Mac ? (Ctrl | Opt | Cmd) : (Ctrl | Opt | Shift)), uint8_t(usage::N1 + n)};
}
// ACT06 (lightning) sends nothing itself: it arms reasoning mode; ACT09 (arrow) sends nothing as a held
// chord either: its click is the Mod+L then Shift+Tab sequence "next agent mode" (agent_keymap.hpp).
inline constexpr Chord key_chord(HostOs os, unsigned index) {
    const uint8_t m = primary_mod(os);
    switch (index) {
        case 0: case 1: case 2: case 3: case 4: case 5: return agent_chord(os, index);
        case 7: return {m, usage::Enter};                       // ACT07 check: accept
        case 8: return {m, usage::Backspace};                   // ACT08 cross: reject
        case 10: return {uint8_t(m | Shift), usage::Space};     // ACT10 mic: voice
        case 11: return {m, usage::L};                          // ACT11 pencil: focus chat input
        case 12: return {0, usage::Enter};                      // ACT12 (Enter key)
        default: return {};
    }
}
// Per-profile key map. All profiles share the Cursor map for now.
inline constexpr Chord profile_key_chord(uint8_t /*profile*/, HostOs os, unsigned index) { return key_chord(os, index); }
inline constexpr Chord model_picker(HostOs os) { return {primary_mod(os), usage::Slash}; }
inline constexpr Chord focus_chat(HostOs os) { return {primary_mod(os), usage::L}; }
inline constexpr Chord cycle_mode = {Shift, usage::Tab};       // ACT09 click, after Mod+L: next agent mode
inline constexpr Chord pick_next = {0, usage::Down};           // knob clockwise in the picker
inline constexpr Chord pick_previous = {0, usage::Up};         // knob counter-clockwise
inline constexpr Chord confirm = {0, usage::Enter};            // knob click, ACT12, picker auto-confirm
// Reasoning mode: cycle-parameter chord.
inline constexpr Chord cycle_parameter(HostOs os) {
    return os == HostOs::Mac ? Chord{uint8_t(Cmd | Shift), usage::Slash} : Chord{uint8_t(Ctrl | Opt), usage::Slash};
}
// Direction: Center, Right, Up, Left, Down
inline constexpr std::array<uint8_t, 5> joystick_keys = {0, usage::Right, usage::Up, usage::Left, usage::Down};
}
