// SPDX-License-Identifier: MIT
#include "app/agent_keymap.hpp"
#include <algorithm>
namespace sm {
void AgentKeymap::press(unsigned source, Chord chord, Actions& out) {
    if (chord.empty()) return;
    sent_[source] = true;
    out.add({Action::Kind::Down, source, chord, os_});
}
void AgentKeymap::release(unsigned source, Actions& out) {
    if (!sent_[source]) return;
    sent_[source] = false;
    out.add({Action::Kind::Up, source, {}, os_});
}
void AgentKeymap::enqueue(int64_t due, Chord chord) {
    if (queued_ < kQueue) queue_[queued_++] = {due, chord};  // overflow drops the newest detent
}
// A queued tap never overtakes an earlier one.
int64_t AgentKeymap::next_due(int64_t now, int64_t earliest) const {
    int64_t due = std::max(now, earliest);
    if (queued_) due = std::max(due, queue_[queued_ - 1].due + Timing::min_gap_ms);
    return due;
}
void AgentKeymap::reset_state(Actions& out) {
    for (unsigned s = 0; s < kSources; ++s) release(s, out);
    queued_ = 0;
    picker_open_ = false;
    reasoning_until_ = 0;
}
void AgentKeymap::set_linked(bool linked, Actions& out) {
    if (linked == linked_) return;
    linked_ = linked;
    reset_state(out);  // never leave a key stuck or a sequence half-sent when the mode switches
}

void AgentKeymap::on_input(const Input& in, int64_t now, Actions& out) {
    if (in.kind == Input::Kind::Touch) { on_touch(in.pressed, now, out); return; }
    // Any other input while touch is held cancels the profile and bond-erase gestures.
    if (touch_down_) touch_dirty_ = true;
    if (linked_) return;
    switch (in.kind) {
        case Input::Kind::Key: on_key(in, now, out); break;
        case Input::Kind::Encoder: on_encoder(in.index, now, out); drain(now, out); break;
        case Input::Kind::KnobPress: on_knob_press(in.pressed, now, out); break;
        case Input::Kind::Joystick: on_joystick(in, out); break;
        default: break;
    }
}

void AgentKeymap::on_touch(bool pressed, int64_t now, Actions& out) {
    if (pressed) {
        touch_down_ = true;
        touch_dirty_ = false;
        profile_switched_ = false;
        touch_since_ = now;
        return;
    }
    if (touch_down_ && !touch_dirty_ && now - touch_since_ >= Timing::bond_erase_ms)
        out.add({Action::Kind::EraseBond});
    touch_down_ = false;
}

bool AgentKeymap::set_profile(unsigned n) {
    if (!valid_profile(n)) return false;
    profile_ = uint8_t(n);
    return true;
}
// Fires once per hold, at the threshold (called from tick, so it works while linked too).
void AgentKeymap::check_profile_hold(int64_t now, Actions& out) {
    if (!touch_down_ || touch_dirty_ || profile_switched_ || now - touch_since_ < Timing::profile_hold_ms) return;
    profile_switched_ = true;
    profile_ = next_profile(profile_);
    blink_start_ = now;
    Action a{Action::Kind::SaveProfile};
    a.profile = profile_;
    out.add(a);
}

void AgentKeymap::on_key(const Input& in, int64_t now, Actions& out) {
    if (in.index < 0 || unsigned(in.index) >= kKeyCount) return;
    const unsigned key = unsigned(in.index);
    if (!in.pressed) { release(key, out); return; }
    if (key == kAct06) { reasoning_until_ = now + Timing::reasoning_ms; return; }
    if (key == kAct12 && touch_down_) {  // touch + Enter key: toggle the host OS, send nothing
        os_ = other(os_);
        flash_until_ = now + Timing::os_flash_ms;
        out.add({Action::Kind::SaveHostOs, 0, {}, os_});
        return;
    }
    if (key == kAct09) {  // arrow click: next agent mode = focus the chat, then Shift+Tab once it has focus
        out.add({Action::Kind::Tap, kTapSource, focus_chat(os_), os_});
        enqueue(next_due(now, now + Timing::mode_arrow_delay_ms), cycle_mode);
        return;
    }
    press(key, profile_key_chord(profile_, os_, key), out);
}

void AgentKeymap::on_encoder(int direction, int64_t now, Actions& out) {
    if (direction == 0) return;
    const bool clockwise = direction > 0;
    if (reasoning_armed(now)) {  // either direction cycles the parameter, and renews the window
        reasoning_until_ = now + Timing::reasoning_ms;
        enqueue(next_due(now, now), cycle_parameter(os_));
        return;
    }
    const Chord arrow = clockwise ? pick_next : pick_previous;
    if (!picker_open_) {
        picker_open_ = true;
        out.add({Action::Kind::Tap, kTapSource, model_picker(os_), os_});
        enqueue(next_due(now, now + Timing::picker_arrow_delay_ms), arrow);
    } else {
        enqueue(next_due(now, now), arrow);
    }
    picker_idle_deadline_ = now + Timing::picker_confirm_idle_ms;
}

void AgentKeymap::on_knob_press(bool pressed, int64_t now, Actions& out) {
    if (!pressed) { release(kKnobSource, out); return; }  // no-op if the press was swallowed
    if (reasoning_armed(now)) {  // click ends reasoning mode and sends nothing
        reasoning_until_ = 0;
        return;
    }
    if (picker_open_) {  // the click confirms: arrows still pending are dropped, no second Enter
        queued_ = 0;
        picker_open_ = false;
    }
    press(kKnobSource, confirm, out);
}

void AgentKeymap::on_joystick(const Input& in, Actions& out) {
    if (in.pressed && in.index > 0 && in.index < int(joystick_keys.size()))
        press(kJoySource, {0, joystick_keys[unsigned(in.index)]}, out);  // replaces a held direction
    else
        release(kJoySource, out);  // center, or a direction released
}

void AgentKeymap::drain(int64_t now, Actions& out) {
    unsigned kept = 0;
    for (unsigned i = 0; i < queued_; ++i) {
        if (queue_[i].due <= now && kept == i) {  // in order: stop at the first one not yet due
            out.add({Action::Kind::Tap, kTapSource, queue_[i].chord, os_});
            ++kept;
        } else {
            break;
        }
    }
    if (kept) {
        std::copy(queue_.begin() + kept, queue_.begin() + queued_, queue_.begin());
        queued_ -= kept;
    }
}
void AgentKeymap::tick(int64_t now, Actions& out) {
    check_profile_hold(now, out);
    if (linked_) return;
    drain(now, out);
    if (picker_open_ && queued_ == 0 && now >= picker_idle_deadline_) {
        picker_open_ = false;
        out.add({Action::Kind::Tap, kTapSource, confirm, os_});
    }
    if (reasoning_until_ && now >= reasoning_until_) reasoning_until_ = 0;
}
}
