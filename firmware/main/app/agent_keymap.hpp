// SPDX-License-Identifier: MIT
// Plug and play decision logic for Cursor's agent mode: a pure state machine.
// Input events + time go in; chords, persistence requests and feedback come out. No hardware,
// no blocking: delayed sequences are queued and released by tick(), which the main loop calls.
#pragma once
#include "app/fallback_keymap.hpp"
#include <array>
#include <cstdint>
namespace sm {
struct Input {
    enum class Kind : uint8_t { Key, Encoder, KnobPress, Joystick, Touch };
    Kind kind;
    int index;     // Key: 0..12; Encoder: +1 clockwise / -1 counter-clockwise; Joystick: Direction (0 = center)
    bool pressed;  // Encoder: ignored
};
struct Action {
    enum class Kind : uint8_t { Down, Up, Tap, SaveHostOs, EraseBond, SaveProfile };
    Kind kind;
    unsigned source = 0;  // Down/Up: slot that holds the chord (one per physical input)
    Chord chord{};        // Down/Tap
    HostOs os = HostOs::Mac;  // SaveHostOs
    uint8_t profile = kDefaultProfile;  // SaveProfile: the new profile, 1..kProfileCount
};
struct Actions {
    static constexpr unsigned capacity = 16;
    std::array<Action, capacity> items{};
    unsigned count = 0;
    void add(const Action& a) { if (count < capacity) items[count++] = a; }
};
struct Timing {
    static constexpr int64_t picker_arrow_delay_ms = 250;   // after Mod+/ opens the picker
    static constexpr int64_t picker_confirm_idle_ms = 1000; // no detent -> Enter
    static constexpr int64_t reasoning_ms = 3000;           // renewed by each detent
    static constexpr int64_t mode_arrow_delay_ms = 250;     // after Mod+L focuses the chat (arrow key = next mode)
    static constexpr int64_t profile_hold_ms = 1500;        // touch-only hold that advances the profile
    static constexpr int64_t bond_erase_ms = 8000;          // touch-only hold that erases the BLE bond
    static constexpr int64_t profile_blink_ms = 500;        // one blink (250 ms on, 250 ms off) per profile number
    static constexpr int64_t os_flash_ms = 1000;
    static constexpr int64_t min_gap_ms = 20;               // between queued taps
};
class AgentKeymap {
public:
    static constexpr unsigned kKnobSource = 13, kJoySource = 14, kTapSource = 15, kSources = 16;

    explicit AgentKeymap(HostOs os = default_host_os) : os_(os) {}
    HostOs host_os() const { return os_; }
    void set_host_os(HostOs os) { os_ = os; }  // restore from storage; does not emit or flash

    // linked = the Mac app owns the keyboard: only the touch bookkeeping (profile, bond erase) runs.
    void set_linked(bool linked, Actions& out);
    void on_input(const Input& in, int64_t now, Actions& out);
    void tick(int64_t now, Actions& out);

    bool reasoning_armed(int64_t now) const { return reasoning_until_ > now; }
    bool picker_open() const { return picker_open_; }
    bool os_flash_active(int64_t now) const { return now < flash_until_; }

    uint8_t profile() const { return profile_; }
    bool set_profile(unsigned n);  // restore from storage or sm.profile.set; false if out of range. No blink, no action.
    // The base ring blinks `profile` times after a touch-hold switch: lit on the first half of each blink.
    bool profile_blink_active(int64_t now) const { return now >= blink_start_ && now < blink_start_ + profile_ * Timing::profile_blink_ms; }
    bool profile_blink_on(int64_t now) const {
        return profile_blink_active(now) && (now - blink_start_) % Timing::profile_blink_ms < Timing::profile_blink_ms / 2;
    }

private:
    struct Pending { int64_t due; Chord chord; };
    static constexpr unsigned kQueue = 8;

    HostOs os_;
    bool linked_ = false;
    // touch: dirty = another input happened during the hold, which cancels profile switch and bond erase
    bool touch_down_ = false, touch_dirty_ = false, profile_switched_ = false;
    int64_t touch_since_ = 0;
    uint8_t profile_ = kDefaultProfile;
    int64_t blink_start_ = -1'000'000;  // far in the past: no blink at boot
    // knob picker / reasoning
    bool picker_open_ = false;
    int64_t picker_idle_deadline_ = 0, reasoning_until_ = 0, flash_until_ = 0;
    std::array<Pending, kQueue> queue_{};
    unsigned queued_ = 0;
    // keys whose Down was emitted (so a swallowed press never emits a stray Up)
    std::array<bool, kSources> sent_{};

    void press(unsigned source, Chord chord, Actions& out);
    void release(unsigned source, Actions& out);
    void enqueue(int64_t due, Chord chord);
    int64_t next_due(int64_t now, int64_t earliest) const;
    void drain(int64_t now, Actions& out);
    void reset_state(Actions& out);
    void on_key(const Input& in, int64_t now, Actions& out);
    void on_encoder(int direction, int64_t now, Actions& out);
    void on_knob_press(bool pressed, int64_t now, Actions& out);
    void on_joystick(const Input& in, Actions& out);
    void on_touch(bool pressed, int64_t now, Actions& out);
    void check_profile_hold(int64_t now, Actions& out);
};
}
