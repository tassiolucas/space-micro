// SPDX-License-Identifier: MIT
// Protocolo do Space Micro (sm.*) sobre o mesmo transporte da base AI Micro:
// HID vendor report 6 (63 bytes) com fragmentos [2][len][json...] e JSON-RPC 2.0 enxuto.
// Ver docs/PROTOCOL.md. Sem dependência de hardware: testável no PC.
#pragma once
#include "protocol/protocol.hpp"
#include <cstdint>
#include <functional>
#include <string>
namespace sm {
struct Ring {
    unsigned level = 0, count = 0;  // nível 1..count; 0 = desligado
    uint32_t rgb = 0x8A5CF6;
    int64_t until_ms = 0;           // mostra até este instante e volta ao ambiente
};
struct DeviceInfo {
    std::string firmware, transport;
    int battery = -1;
    int profile = 1;
    bool charging = false;
};
class SmProtocol {
public:
    aim::Lights* lights = nullptr;
    Ring ring{};
    std::function<DeviceInfo()> info;
    std::function<bool(unsigned hz, unsigned ms)> beep;
    std::function<void()> ble_forget;
    // sm.profile.set: applies and saves the profile (already validated to 1..3); false if it could not be applied.
    std::function<bool(unsigned)> set_profile;
    // Chamado em todo sm.hello válido: o app está vivo neste link.
    std::function<void()> heartbeat;
    // Retorna a resposta JSON (vazia para notificação) ou nullopt-like "" + handled=false
    // quando o método não é sm.* (para delegar ao protocolo da base).
    std::string request(const std::string& json, int64_t now_ms, bool& handled);

    static std::string key(unsigned index, bool down);
    static std::string encoder(int clockwise_steps);
    static std::string knob(bool down);
    static std::string joystick(const char* dir, bool down);
    static std::string touch(bool down);
    static std::string power(bool down);
    static std::string profile(unsigned n);  // {"method":"sm.profile","params":{"n":N}} (+ short aliases m/p)
};
}
