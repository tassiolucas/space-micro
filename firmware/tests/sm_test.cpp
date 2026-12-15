// SPDX-License-Identifier: MIT
// Host tests for the sm.* protocol and the knob direction (no hardware).
#include "app/sm_protocol.hpp"
#include "board/input_logic.hpp"
#include <cassert>
#include <cstdio>
#include <string>
using sm::SmProtocol;
static bool has(const std::string& s, const char* part) { return s.find(part) != std::string::npos; }

// Feeds one detent of (A<<1)|B samples and checks both consumers of the decoded value.
static void check_knob(const uint8_t (&samples)[4], const char* app_event, int expected_rotation) {
    aim::Encoder encoder;
    int rotation = 0;
    for (auto sample : samples) rotation += encoder.update(sample);
    assert(SmProtocol::encoder(rotation) == app_event);
    assert(rotation == expected_rotation);
}
int main() {
    aim::Lights lights{};
    SmProtocol p;
    p.lights = &lights;
    int beats = 0;
    p.heartbeat = [&] { ++beats; };
    p.info = [] { sm::DeviceInfo d; d.firmware = "test"; d.transport = "usb"; d.battery = 80; return d; };
    bool handled = false;

    auto r = p.request(R"({"method":"sm.hello","id":1,"params":{"app":"0.1"}})", 0, handled);
    assert(handled && beats == 1 && has(r, "\"family\":\"space-micro\"") && has(r, "\"battery\":80"));

    r = p.request(R"({"method":"sm.lights","id":2,"params":{"agents":[{"c":65280,"b":0.5,"e":4},null],"ambient":{"c":255}}})", 0, handled);
    assert(handled && has(r, "\"result\":null"));
    assert(lights.agents[0].rgb == 0x00FF00 && lights.agents[0].effect == 4 && lights.ambient.rgb == 255);

    r = p.request(R"({"method":"sm.lights","id":3,"params":{"agents":[{"e":9}]}})", 0, handled);
    assert(has(r, "-32602") && lights.agents[0].effect == 4);  // invalid input leaves state untouched

    r = p.request(R"({"method":"sm.ring","id":4,"params":{"level":2,"count":4,"ms":500}})", 1000, handled);
    assert(has(r, "\"result\":null") && p.ring.level == 2 && p.ring.count == 4 && p.ring.until_ms == 1500);
    r = p.request(R"({"method":"sm.ring","id":5,"params":{"level":5,"count":4}})", 0, handled);
    assert(has(r, "-32602"));

    // Per-key command lights: `commands` sets all 7, `keys` overrides single keys, null keeps a key as it is.
    r = p.request(R"({"method":"sm.lights","id":20,"params":{"commands":{"c":255,"b":0.3,"e":1}}})", 0, handled);
    assert(has(r, "\"result\":null") && lights.commands.rgb == 255);
    for (bool k : lights.keyed) assert(!k);
    r = p.request(R"({"method":"sm.lights","id":21,"params":{"keys":[{"c":16711680,"b":0.5,"e":1},null,null,{"c":65280,"e":4},null,null,{"b":1}]}})", 0, handled);
    assert(has(r, "\"result\":null"));
    assert(lights.keyed[0] && lights.keys[0].rgb == 0xFF0000 && lights.keys[0].brightness == 0.5f);
    assert(!lights.keyed[1] && !lights.keyed[2] && !lights.keyed[4] && !lights.keyed[5]);
    assert(lights.keyed[3] && lights.keys[3].rgb == 0x00FF00 && lights.keys[3].effect == 4);
    assert(lights.keyed[6] && lights.keys[6].rgb == 255 && lights.keys[6].brightness == 1.0f);  // partial light builds on `commands`
    assert(lights.commands.rgb == 255);  // the group light is untouched
    r = p.request(R"({"method":"sm.lights","id":22,"params":{"keys":[null,{"c":1}]}})", 0, handled);  // short array: rest kept
    assert(has(r, "\"result\":null") && lights.keyed[0] && lights.keys[0].rgb == 0xFF0000 && lights.keyed[1] && lights.keys[1].rgb == 1);
    r = p.request(R"({"method":"sm.lights","id":23,"params":{"keys":[null,null,null,null,null,null,null,null]}})", 0, handled);
    assert(has(r, "-32602"));  // more than 7
    r = p.request(R"({"method":"sm.lights","id":24,"params":{"keys":[{"c":2},{"e":9}]}})", 0, handled);
    assert(has(r, "-32602") && lights.keyed[0] && lights.keys[0].rgb == 0xFF0000);  // invalid input leaves state untouched
    r = p.request(R"({"method":"sm.lights","id":25,"params":{"keys":"red"}})", 0, handled);
    assert(has(r, "-32602"));
    r = p.request(R"({"method":"sm.lights","id":26,"params":{"commands":{"c":4},"keys":[{"c":8}]}})", 0, handled);  // same message: keys win
    assert(lights.commands.rgb == 4 && lights.keyed[0] && lights.keys[0].rgb == 8 && !lights.keyed[1] && !lights.keyed[6]);
    r = p.request(R"({"method":"sm.lights","id":27,"params":{"commands":{"c":5}}})", 0, handled);  // commands alone resets all 7
    for (bool k : lights.keyed) assert(!k);

    // Profiles.
    unsigned saved = 0;
    p.set_profile = [&](unsigned n) { saved = n; return true; };
    r = p.request(R"({"method":"sm.profile.set","id":30,"params":{"n":3}})", 0, handled);
    assert(handled && has(r, "\"result\":null") && saved == 3);
    for (const char* bad : {R"({"n":0})", R"({"n":4})", R"({"n":1.5})", R"({"n":"2"})", R"({})"}) {
        saved = 0;
        r = p.request(std::string(R"({"method":"sm.profile.set","id":31,"params":)") + bad + "}", 0, handled);
        assert(has(r, "-32602") && saved == 0);
    }
    r = p.request(R"({"method":"sm.profile.set","id":32})", 0, handled);
    assert(has(r, "-32602"));
    p.set_profile = [](unsigned) { return false; };
    r = p.request(R"({"method":"sm.profile.set","id":33,"params":{"n":2}})", 0, handled);
    assert(has(r, "error"));
    assert(has(SmProtocol::profile(2), "\"method\":\"sm.profile\",\"params\":{\"n\":2}"));
    assert(has(SmProtocol::profile(2), "\"m\":\"sm.profile\",\"p\":{\"n\":2}"));
    p.info = [] { sm::DeviceInfo d; d.profile = 3; return d; };
    r = p.request(R"({"method":"sm.hello","id":34})", 0, handled);
    assert(has(r, "\"profile\":3"));

    r = p.request(R"({"method":"sm.nope","id":6})", 0, handled);
    assert(handled && has(r, "-32601"));
    r = p.request(R"({"method":"sys.version","id":7})", 0, handled);
    assert(!handled && r.empty());  // delegated to the base protocol
    r = p.request(R"({"method":"sm.hello"})", 0, handled);
    assert(handled && r.empty() && beats == 3);  // notification: no reply

    assert(SmProtocol::key(3, true) == R"({"method":"sm.in","params":{"t":"key","i":3,"d":1}})");
    assert(SmProtocol::encoder(-1) == R"({"method":"sm.in","params":{"t":"enc","v":-1}})");
    assert(SmProtocol::joystick("up", true) == R"({"method":"sm.in","params":{"t":"joy","dir":"up","d":1}})");
    check_knob({1, 0, 2, 3}, R"({"method":"sm.in","params":{"t":"enc","v":1}})", +1);
    check_knob({2, 0, 1, 3}, R"({"method":"sm.in","params":{"t":"enc","v":-1}})", -1);
    std::puts("sm_test OK");
}
