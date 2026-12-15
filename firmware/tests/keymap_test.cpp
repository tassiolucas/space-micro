// SPDX-License-Identifier: MIT
// Host tests for the plug and play key map state machine (no hardware).
#include "app/agent_keymap.hpp"
#include <cassert>
#include <cstdio>
#include <vector>
using namespace sm;
using K = Input::Kind;
using A = Action::Kind;

namespace {
struct Rig {
    AgentKeymap map;
    int64_t now = 1000;
    std::vector<Action> log;
    explicit Rig(HostOs os) : map(os) {}
    void collect(const Actions& a) { for (unsigned i = 0; i < a.count; ++i) log.push_back(a.items[i]); }
    void send(K kind, int index, bool pressed) { Actions a; map.on_input({kind, index, pressed}, now, a); collect(a); }
    void tick() { Actions a; map.tick(now, a); collect(a); }
    void advance(int64_t ms) { now += ms; tick(); }
    void key(unsigned i, bool p) { send(K::Key, int(i), p); }
    void detent(int d) { send(K::Encoder, d, true); }
    void knob(bool p) { send(K::KnobPress, 0, p); }
    void touch(bool p) { send(K::Touch, 0, p); }
    void clear() { log.clear(); }
    int count(A k) const { int n = 0; for (auto& a : log) n += a.kind == k; return n; }
};
bool is(const Action& a, A kind, Chord c) { return a.kind == kind && a.chord == c; }

void test_key_map(HostOs os) {
    const uint8_t m = os == HostOs::Mac ? Cmd : Ctrl;
    const uint8_t ag = os == HostOs::Mac ? (Ctrl | Opt | Cmd) : (Ctrl | Opt | Shift);
    struct Row { unsigned key; Chord chord; };
    const Row rows[] = {
        {0, {ag, usage::N1}}, {1, {ag, usage::N1 + 1}}, {2, {ag, usage::N1 + 2}}, {3, {ag, usage::N1 + 3}},
        {4, {ag, usage::N1 + 4}}, {5, {ag, usage::N1 + 5}},
        {7, {m, usage::Enter}}, {8, {m, usage::Backspace}},
        {10, {uint8_t(m | Shift), usage::Space}}, {11, {m, usage::L}}, {12, {0, usage::Enter}},
    };
    for (const auto& r : rows) {
        Rig rig(os);
        rig.key(r.key, true);
        assert(rig.log.size() == 1 && is(rig.log[0], A::Down, r.chord) && rig.log[0].source == r.key);
        rig.key(r.key, false);
        assert(rig.log.size() == 2 && rig.log[1].kind == A::Up && rig.log[1].source == r.key);
    }
    // ACT06 and ACT09 are sequences, not held chords.
    assert(key_chord(os, kAct06).empty());
    assert(key_chord(os, kAct09).empty());
    // Windows never uses the Win key (GUI bit).
    for (unsigned k = 0; k < kKeyCount; ++k) assert(os == HostOs::Mac || !(key_chord(os, k).mod & Cmd));
}
void test_act06_sends_nothing_and_arms() {
    Rig r(HostOs::Mac);
    r.key(6, true); r.key(6, false);
    assert(r.log.empty() && r.map.reasoning_armed(r.now));
    r.advance(2999); assert(r.map.reasoning_armed(r.now));
    r.advance(1); assert(!r.map.reasoning_armed(r.now));
}
void test_picker(HostOs os) {
    const Chord open = {os == HostOs::Mac ? Cmd : Ctrl, usage::Slash};
    Rig r(os);
    r.detent(+1);
    assert(r.log.size() == 1 && is(r.log[0], A::Tap, open));  // arrow not yet: never blocks
    r.advance(249); assert(r.log.size() == 1);
    r.advance(1); assert(r.log.size() == 2 && is(r.log[1], A::Tap, pick_next));
    r.detent(-1);  // already open: arrow immediately
    assert(r.log.size() == 3 && is(r.log[2], A::Tap, pick_previous));
    r.detent(+1);
    assert(r.log.size() == 4 && is(r.log[3], A::Tap, pick_next));
    r.advance(999); assert(r.log.size() == 4 && r.map.picker_open());
    r.advance(1);  // 1 s without detents: auto-confirm
    assert(r.log.size() == 5 && is(r.log[4], A::Tap, confirm) && !r.map.picker_open());
    r.advance(5000); assert(r.log.size() == 5);
    r.detent(-1);  // a new session opens the picker again, first arrow is Up
    assert(is(r.log[5], A::Tap, open));
    r.advance(250); assert(is(r.log[6], A::Tap, pick_previous));
}
void test_picker_detent_renews_idle() {
    Rig r(HostOs::Mac);
    r.detent(1); r.advance(250);
    r.advance(700); r.detent(1);
    r.advance(999); assert(r.count(A::Tap) == 4 - 1);  // open, arrow, arrow: no Enter yet
    r.advance(1); assert(is(r.log.back(), A::Tap, confirm));
}
void test_picker_click_confirms_once() {
    Rig r(HostOs::Windows);
    r.detent(1); r.advance(250); r.clear();
    r.knob(true);
    assert(r.log.size() == 1 && is(r.log[0], A::Down, confirm) && r.log[0].source == AgentKeymap::kKnobSource);
    r.knob(false);
    assert(r.log.size() == 2 && r.log[1].kind == A::Up);
    r.advance(5000);
    assert(r.log.size() == 2 && !r.map.picker_open());  // no second Enter
}
void test_picker_click_drops_pending_arrow() {
    Rig r(HostOs::Mac);
    r.detent(1); r.advance(100); r.clear();  // arrow still pending (due at 250 ms)
    r.knob(true); r.knob(false);
    r.advance(1000);
    assert(r.count(A::Tap) == 0 && r.count(A::Down) == 1);
}
void test_click_when_closed_is_enter() {
    Rig r(HostOs::Mac);
    r.knob(true); r.knob(false);
    assert(r.log.size() == 2 && is(r.log[0], A::Down, confirm));
}
void test_fast_rotation_keeps_order() {
    Rig r(HostOs::Mac);
    r.detent(1); r.detent(-1); r.detent(1);  // all within the 250 ms window
    r.advance(250); r.advance(20); r.advance(20);
    assert(r.log.size() == 4);
    assert(is(r.log[1], A::Tap, pick_next) && is(r.log[2], A::Tap, pick_previous) && is(r.log[3], A::Tap, pick_next));
}
void test_reasoning(HostOs os) {
    const Chord cyc = os == HostOs::Mac ? Chord{Cmd | Shift, usage::Slash} : Chord{Ctrl | Opt, usage::Slash};
    Rig r(os);
    r.key(6, true); r.key(6, false);
    r.detent(1); r.detent(-1); r.detent(1);
    r.advance(20); r.advance(20);
    assert(r.count(A::Tap) == 3);
    for (auto& a : r.log) assert(is(a, A::Tap, cyc));
    assert(!r.map.picker_open());
    r.advance(2959); assert(r.map.reasoning_armed(r.now));  // renewed by the detents
    r.advance(1); assert(!r.map.reasoning_armed(r.now));
    r.clear(); r.detent(1);  // timed out: back to the picker
    assert(is(r.log[0], A::Tap, model_picker(os)));
}
void test_reasoning_click_ends_and_sends_nothing() {
    Rig r(HostOs::Mac);
    r.key(6, true); r.key(6, false); r.detent(1); r.advance(20); r.clear();
    r.knob(true); r.knob(false);
    assert(r.log.empty() && !r.map.reasoning_armed(r.now));
    r.knob(true);  // next click is a normal Enter
    assert(r.log.size() == 1 && is(r.log[0], A::Down, confirm));
}
void test_arrow_key_cycles_agent_mode(HostOs os) {
    Rig r(os);
    r.key(kAct09, true);
    assert(r.log.size() == 1 && is(r.log[0], A::Tap, focus_chat(os)));  // Mod+L first
    r.key(kAct09, false);
    assert(r.log.size() == 1);  // no stray Up
    r.advance(249); assert(r.log.size() == 1);
    r.advance(1); assert(r.log.size() == 2 && is(r.log[1], A::Tap, cycle_mode));  // then Shift+Tab
    assert(cycle_mode == (Chord{Shift, usage::Tab}));
    r.advance(5000); assert(r.log.size() == 2);
    // each click is a full sequence, in order, without overlapping
    r.clear(); r.key(kAct09, true); r.key(kAct09, false); r.key(kAct09, true); r.key(kAct09, false);
    r.advance(250); r.advance(20);
    assert(r.count(A::Tap) == 4 && is(r.log.back(), A::Tap, cycle_mode));
}
void test_pencil_key_is_still_focus_chat(HostOs os) {
    Rig r(os);
    r.key(11, true);
    assert(r.log.size() == 1 && is(r.log[0], A::Down, focus_chat(os)));
}
void test_touch_knob_no_longer_cycles_mode(HostOs os) {
    Rig r(os);
    r.touch(true);
    r.detent(1);  // behaves as the normal knob: opens the model picker
    assert(r.log.size() == 1 && is(r.log[0], A::Tap, model_picker(os)));
    r.advance(250); assert(is(r.log[1], A::Tap, pick_next));
    r.detent(-1); assert(is(r.log[2], A::Tap, pick_previous));
    for (auto& a : r.log) assert(!is(a, A::Tap, cycle_mode) && !is(a, A::Tap, focus_chat(os)));
    r.advance(1000); assert(is(r.log.back(), A::Tap, confirm));
}
void test_profile_hold_threshold() {
    Rig r(HostOs::Mac);
    assert(r.map.profile() == 1);
    r.touch(true);
    r.advance(1499); assert(r.count(A::SaveProfile) == 0 && r.map.profile() == 1);
    r.advance(1);
    assert(r.count(A::SaveProfile) == 1 && r.log[0].profile == 2 && r.map.profile() == 2);
    r.advance(10000);  // fires once per hold, even through the 8 s mark
    assert(r.count(A::SaveProfile) == 1 && r.map.profile() == 2);
    r.touch(false);
    assert(r.count(A::SaveProfile) == 1);
}
void test_profile_short_touch_does_nothing() {
    Rig r(HostOs::Mac);
    r.touch(true); r.advance(1499); r.touch(false); r.advance(5000);
    assert(r.log.empty() && r.map.profile() == 1);
}
void test_profile_cycles_and_each_hold_advances_once() {
    Rig r(HostOs::Mac);
    const uint8_t expected[] = {2, 3, 1, 2};
    for (uint8_t want : expected) {
        r.touch(true); r.advance(1500); r.touch(false);
        assert(r.log.back().kind == A::SaveProfile && r.log.back().profile == want && r.map.profile() == want);
    }
    assert(r.count(A::SaveProfile) == 4);
}
void test_profile_cancelled_by_other_input() {
    {   Rig r(HostOs::Mac); r.touch(true); r.advance(500); r.detent(1); r.advance(2000); r.touch(false);
        assert(r.count(A::SaveProfile) == 0 && r.map.profile() == 1); }
    {   Rig r(HostOs::Mac); r.touch(true); r.key(7, true); r.key(7, false); r.advance(2000);
        assert(r.count(A::SaveProfile) == 0); }
    {   Rig r(HostOs::Mac); r.touch(true); r.knob(true); r.knob(false); r.advance(2000);
        assert(r.count(A::SaveProfile) == 0); }
    {   Rig r(HostOs::Mac); r.touch(true); r.send(K::Joystick, 1, true); r.advance(2000);
        assert(r.count(A::SaveProfile) == 0); }
    {   Rig r(HostOs::Mac); r.touch(true); r.key(12, true); r.key(12, false); r.advance(2000);  // OS toggle
        assert(r.count(A::SaveProfile) == 0 && r.count(A::SaveHostOs) == 1); }
    {   // input after the switch does not undo it; input before the touch does not count
        Rig r(HostOs::Mac); r.detent(1); r.touch(true); r.advance(1500); r.detent(1); r.touch(false);
        assert(r.count(A::SaveProfile) == 1 && r.map.profile() == 2);
        r.clear(); r.touch(true); r.detent(1); r.touch(false); r.touch(true); r.advance(1500);
        assert(r.count(A::SaveProfile) == 1);  // the dirty flag resets on each touch
    }
}
void test_profile_works_while_linked() {
    Rig r(HostOs::Mac); Actions a; r.map.set_linked(true, a);
    r.touch(true); r.advance(1500);
    assert(r.count(A::SaveProfile) == 1 && r.map.profile() == 2 && r.count(A::Tap) == 0);
    r.touch(false);
    r.clear(); r.touch(true); r.detent(1); r.advance(2000);  // other input cancels it while linked too
    assert(r.count(A::SaveProfile) == 0);
}
void test_set_profile_validates_and_does_not_blink() {
    Rig r(HostOs::Mac);
    assert(r.map.set_profile(3) && r.map.profile() == 3);
    assert(!r.map.set_profile(0) && !r.map.set_profile(4) && r.map.profile() == 3);
    assert(!r.map.profile_blink_active(r.now) && !r.map.profile_blink_active(0));  // no blink at boot or on set
}
void test_profile_blink_shape() {
    Rig r(HostOs::Mac);
    r.map.set_profile(2);
    r.touch(true); r.advance(1500);  // profile 2 -> 3: three blinks
    const int64_t t0 = r.now;
    assert(r.map.profile() == 3 && r.map.profile_blink_active(t0) && r.map.profile_blink_on(t0));
    assert(r.map.profile_blink_on(t0 + 249) && !r.map.profile_blink_on(t0 + 250));
    assert(!r.map.profile_blink_on(t0 + 499) && r.map.profile_blink_on(t0 + 500));
    int rises = 0; bool prev = false;
    for (int64_t t = t0; t < t0 + 3000; ++t) { bool on = r.map.profile_blink_on(t); rises += on && !prev; prev = on; }
    assert(rises == 3);
    assert(r.map.profile_blink_active(t0 + 1499) && !r.map.profile_blink_active(t0 + 1500));
}
void test_profile_colors() {
    assert(profile_color(1) == 0xFFFFFF && profile_color(2) == 0x00FFFF && profile_color(3) == 0xFF00FF);
    assert(valid_profile(1) && valid_profile(3) && !valid_profile(0) && !valid_profile(4));
    assert(next_profile(1) == 2 && next_profile(2) == 3 && next_profile(3) == 1);
    for (uint8_t p = 1; p <= kProfileCount; ++p)  // every profile shares the Cursor map for now
        for (unsigned k = 0; k < kKeyCount; ++k) assert(profile_key_chord(p, HostOs::Mac, k) == key_chord(HostOs::Mac, k));
}
void test_os_toggle() {
    Rig r(HostOs::Mac);
    r.touch(true);
    r.key(12, true);
    assert(r.log.size() == 1 && r.log[0].kind == A::SaveHostOs && r.log[0].os == HostOs::Windows);
    assert(r.map.host_os() == HostOs::Windows && r.map.os_flash_active(r.now));
    r.key(12, false);
    assert(r.log.size() == 1);  // nothing sent on release
    r.advance(999); assert(r.map.os_flash_active(r.now));
    r.advance(1); assert(!r.map.os_flash_active(r.now));
    // touch lifted before ACT12: the release still sends nothing
    r.clear(); r.key(12, true); r.touch(false); r.key(12, false);
    assert(r.count(A::Up) == 0 && r.count(A::SaveHostOs) == 1);  // the toggle itself is never sent
}
void test_os_toggle_back_and_forth() {
    Rig r(HostOs::Mac);
    r.touch(true); r.key(12, true); r.key(12, false);
    r.key(12, true); r.key(12, false);
    assert(r.map.host_os() == HostOs::Mac && r.count(A::SaveHostOs) == 2);
    assert(r.count(A::Down) == 0 && r.count(A::Tap) == 0);  // the host never sees the toggle
    r.touch(false);
    r.key(7, true);  // the new OS applies from now on
    assert(is(r.log.back(), A::Down, key_chord(HostOs::Mac, 7)));
    r.touch(true); r.key(12, true); r.key(12, false); r.touch(false); r.key(7, true);
    assert(is(r.log.back(), A::Down, key_chord(HostOs::Windows, 7)));
}
void test_joystick() {
    Rig r(HostOs::Windows);
    r.send(K::Joystick, 3, true);
    assert(is(r.log[0], A::Down, Chord{0, usage::Left}));
    r.send(K::Joystick, 2, true);  // straight to another direction replaces
    assert(is(r.log[1], A::Down, Chord{0, usage::Up}) && r.log[1].source == r.log[0].source);
    r.send(K::Joystick, 0, false);  // back to center releases
    assert(r.log.back().kind == A::Up);
    r.clear(); r.send(K::Joystick, 0, false); assert(r.log.empty());
}
void test_bond_erase_rule() {
    {   // plain long touch (8 s): erase
        Rig r(HostOs::Mac); r.touch(true); r.advance(8000); r.touch(false);
        assert(r.count(A::EraseBond) == 1);
    }
    {   // the profile switch at 1.5 s comes first in the same hold, and the erase still happens at 8 s
        Rig r(HostOs::Mac); r.touch(true); r.advance(1500);
        assert(r.count(A::SaveProfile) == 1 && r.count(A::EraseBond) == 0);
        r.advance(6500); r.touch(false);
        assert(r.count(A::EraseBond) == 1 && r.count(A::SaveProfile) == 1);
    }
    {   // 3 s used to erase the bond; not anymore
        Rig r(HostOs::Mac); r.touch(true); r.advance(3000); r.touch(false);
        assert(r.count(A::EraseBond) == 0);
    }
    {   // short touch: no
        Rig r(HostOs::Mac); r.touch(true); r.advance(7999); r.touch(false);
        assert(r.count(A::EraseBond) == 0);
    }
    {   // rotation during the hold: no
        Rig r(HostOs::Mac); r.touch(true); r.advance(500); r.detent(1); r.advance(8000); r.touch(false);
        assert(r.count(A::EraseBond) == 0);
    }
    {   // OS toggle during the hold: no
        Rig r(HostOs::Mac); r.touch(true); r.advance(500); r.key(12, true); r.key(12, false); r.advance(8000); r.touch(false);
        assert(r.count(A::EraseBond) == 0);
    }
    {   // any key, knob click or joystick: no
        Rig r(HostOs::Mac); r.touch(true); r.key(7, true); r.key(7, false); r.advance(8000); r.touch(false);
        assert(r.count(A::EraseBond) == 0);
        Rig k(HostOs::Mac); k.touch(true); k.knob(true); k.knob(false); k.advance(8000); k.touch(false);
        assert(k.count(A::EraseBond) == 0);
        Rig j(HostOs::Mac); j.touch(true); j.send(K::Joystick, 1, true); j.advance(8000); j.touch(false);
        assert(j.count(A::EraseBond) == 0);
    }
    {   // input before the touch does not count; the next clean hold erases
        Rig r(HostOs::Mac); r.detent(1); r.touch(true); r.advance(8000); r.touch(false);
        assert(r.count(A::EraseBond) == 1);
        r.clear(); r.touch(true); r.detent(1); r.touch(false); r.touch(true); r.advance(8000); r.touch(false);
        assert(r.count(A::EraseBond) == 1);  // dirty flag resets on each touch
    }
    {   // also while linked (app owns the keyboard)
        Rig r(HostOs::Mac); Actions a; r.map.set_linked(true, a);
        r.touch(true); r.advance(8000); r.touch(false);
        assert(r.count(A::EraseBond) == 1);
        r.clear(); r.touch(true); r.detent(1); r.advance(8000); r.touch(false);
        assert(r.count(A::EraseBond) == 0 && r.count(A::Tap) == 0);
    }
}
void test_linked_resets_and_silences() {
    Rig r(HostOs::Mac);
    r.key(7, true); r.detent(1);
    Actions a; r.map.set_linked(true, a); r.collect(a);
    assert(r.log.back().kind == A::Up && !r.map.picker_open());
    r.clear();
    r.key(7, true); r.knob(true); r.advance(5000);
    assert(r.log.empty());  // linked: the keymap sends nothing
    a = {}; r.map.set_linked(false, a);
    r.advance(5000); assert(r.log.empty());  // the queued arrow was discarded
}
void test_queue_overflow_is_safe() {
    Rig r(HostOs::Mac);
    for (int i = 0; i < 50; ++i) r.detent(1);
    r.advance(10000);
    assert(r.count(A::Tap) <= 12);
}
}  // namespace

int main() {
    for (auto os : {HostOs::Mac, HostOs::Windows}) {
        test_key_map(os); test_picker(os); test_reasoning(os); test_arrow_key_cycles_agent_mode(os);
        test_pencil_key_is_still_focus_chat(os); test_touch_knob_no_longer_cycles_mode(os);
    }
    test_act06_sends_nothing_and_arms(); test_picker_detent_renews_idle(); test_picker_click_confirms_once();
    test_picker_click_drops_pending_arrow(); test_click_when_closed_is_enter(); test_fast_rotation_keeps_order();
    test_reasoning_click_ends_and_sends_nothing(); test_os_toggle(); test_os_toggle_back_and_forth();
    test_profile_hold_threshold(); test_profile_short_touch_does_nothing(); test_profile_cycles_and_each_hold_advances_once();
    test_profile_cancelled_by_other_input(); test_profile_works_while_linked(); test_set_profile_validates_and_does_not_blink();
    test_profile_blink_shape(); test_profile_colors();
    test_joystick(); test_bond_erase_rule(); test_linked_resets_and_silences(); test_queue_overflow_is_safe();
    std::puts("keymap_test: OK");
}
