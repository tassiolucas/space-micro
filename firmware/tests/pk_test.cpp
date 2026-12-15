// SPDX-License-Identifier: MIT
// Host tests for the pk.* protocol and the knob direction (no hardware).
#include "app/fallback_keymap.hpp"
#include "app/pk_protocol.hpp"
#include "board/input_logic.hpp"
#include <cassert>
#include <cstdio>
#include <string>
using pk::PkProtocol;
static bool has(const std::string& s, const char* part) { return s.find(part) != std::string::npos; }

// Feeds one detent of (A<<1)|B samples and checks both consumers of the decoded value.
static void check_knob(const uint8_t (&samples)[4], const char* app_event, pk::Chord fallback) {
    aim::Encoder encoder;
    int rotation = 0;
    for (auto sample : samples) rotation += encoder.update(sample);
    assert(PkProtocol::encoder(rotation) == app_event);
    const auto chord = pk::encoder_chord(rotation);
    assert(chord.mod == fallback.mod && chord.key == fallback.key);
}
int main() {
    aim::Lights lights{};
    PkProtocol p;
    p.lights = &lights;
    int beats = 0;
    p.heartbeat = [&] { ++beats; };
    p.info = [] { pk::DeviceInfo d; d.firmware = "test"; d.transport = "usb"; d.battery = 80; return d; };
    bool handled = false;

    auto r = p.request(R"({"method":"pk.hello","id":1,"params":{"app":"0.1"}})", 0, handled);
    assert(handled && beats == 1 && has(r, "\"family\":\"projeto-keyboard\"") && has(r, "\"battery\":80"));

    r = p.request(R"({"method":"pk.lights","id":2,"params":{"agents":[{"c":65280,"b":0.5,"e":4},null],"ambient":{"c":255}}})", 0, handled);
    assert(handled && has(r, "\"result\":null"));
    assert(lights.agents[0].rgb == 0x00FF00 && lights.agents[0].effect == 4 && lights.ambient.rgb == 255);

    r = p.request(R"({"method":"pk.lights","id":3,"params":{"agents":[{"e":9}]}})", 0, handled);
    assert(has(r, "-32602") && lights.agents[0].effect == 4);  // invalid input leaves state untouched

    r = p.request(R"({"method":"pk.ring","id":4,"params":{"level":2,"count":4,"ms":500}})", 1000, handled);
    assert(has(r, "\"result\":null") && p.ring.level == 2 && p.ring.count == 4 && p.ring.until_ms == 1500);
    r = p.request(R"({"method":"pk.ring","id":5,"params":{"level":5,"count":4}})", 0, handled);
    assert(has(r, "-32602"));

    r = p.request(R"({"method":"pk.nope","id":6})", 0, handled);
    assert(handled && has(r, "-32601"));
    r = p.request(R"({"method":"sys.version","id":7})", 0, handled);
    assert(!handled && r.empty());  // delegated to the base protocol
    r = p.request(R"({"method":"pk.hello"})", 0, handled);
    assert(handled && r.empty() && beats == 2);  // notification: no reply

    assert(PkProtocol::key(3, true) == R"({"method":"pk.in","params":{"t":"key","i":3,"d":1}})");
    assert(PkProtocol::encoder(-1) == R"({"method":"pk.in","params":{"t":"enc","v":-1}})");
    assert(PkProtocol::joystick("up", true) == R"({"method":"pk.in","params":{"t":"joy","dir":"up","d":1}})");
    check_knob({1, 0, 2, 3}, R"({"method":"pk.in","params":{"t":"enc","v":1}})", pk::encoder_cw);
    check_knob({2, 0, 1, 3}, R"({"method":"pk.in","params":{"t":"enc","v":-1}})", pk::encoder_ccw);
    std::puts("pk_test OK");
}
