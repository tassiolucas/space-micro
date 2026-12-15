// SPDX-License-Identifier: MIT
// Space Micro: firmware for the AI Micro (Board3, ESP32-S3 N16R8).
// Derived from AI Micro Basic 0.1.0 (MIT, Xiami Lab); see LICENSE-AI-MICRO-BASIC.
//
// Two modes:
//  * LINKED: the Mac app sends sm.hello every ~1 s. The keyboard sends raw events
//    (sm.in) over the vendor channel, the app decides what to do in Cursor and drives the LEDs.
//  * PLUG AND PLAY: without a heartbeat, keys become HID shortcuts (app/fallback_keymap.hpp).
// Touch held 1.5 s (no other input) cycles the profile in both modes; 8 s erases the BLE bond.
#include "board/board.hpp"
#include "transport/transport.hpp"
#include "protocol/protocol.hpp"
#include "app/sm_protocol.hpp"
#include "app/agent_keymap.hpp"
#include "app/host_os_store.hpp"
#include "app/identity.hpp"
#include "esp_mac.h"
#include "esp_timer.h"
#include "esp_log.h"
#include "freertos/FreeRTOS.h"
#include "freertos/task.h"
#include "freertos/queue.h"
#include "cJSON.h"
#include "sdkconfig.h"
#include <algorithm>
#include <array>
#include <atomic>
#include <cstdio>
#include <cstring>
namespace {
constexpr const char* TAG = "sm";
aim::Board board;
aim::Protocol base_protocol(SM_VERSION);
sm::SmProtocol sm_protocol;
aim::Framer framers[2];
struct Rx { aim::Link link; uint8_t data[63]; };
struct Tx { aim::Link link; uint8_t report = 6; char json[aim::json_limit + 1]; };
QueueHandle_t rx_queue = nullptr, tx_queue = nullptr;
std::atomic<unsigned> rx_dropped{0}, tx_failed{0};
char base_mac[18];
esp_err_t board_error = ESP_ERR_INVALID_STATE, ble_error = ESP_ERR_INVALID_STATE;
int64_t linked_until = 0;  // only touched by the main loop
bool was_linked = false;

int64_t now_ms() { return esp_timer_get_time() / 1000; }
bool linked() { return now_ms() < linked_until; }
aim::Link active_link() { return aim::usb_active() ? aim::Link::Usb : aim::Link::Ble; }

bool receive(aim::Link link, const uint8_t* b, size_t n) {
    if (n != 63) return false;
    Rx msg{};
    msg.link = link;
    std::memcpy(msg.data, b, n);
    if (xQueueSend(rx_queue, &msg, 0) != pdTRUE) { ++rx_dropped; return false; }
    return true;
}
void enqueue(aim::Link link, const std::string& json) {
    if (json.empty() || json.size() > aim::json_limit) return;
    Tx tx{};
    tx.link = link;
    std::memcpy(tx.json, json.c_str(), json.size() + 1);
    if (xQueueSend(tx_queue, &tx, 0) != pdTRUE) ++tx_failed;
}
void transmit(void*) {
    static Tx msg;
    while (true) {
        if (xQueueReceive(tx_queue, &msg, portMAX_DELAY) != pdTRUE) continue;
        auto send = [&](const uint8_t* b, size_t n) {
            bool ok = msg.link == aim::Link::Usb ? aim::usb_report(msg.report, b, n) : aim::ble_report(msg.report, b, n);
            if (msg.link == aim::Link::Ble) vTaskDelay(pdMS_TO_TICKS(8));
            return ok;
        };
        bool ok = msg.report == 1 ? send(reinterpret_cast<const uint8_t*>(msg.json), 8)
                                  : aim::send_fragments(msg.json, send);
        if (!ok) ++tx_failed;
    }
}

// ---------- Plug and play mode: standard keyboard report (report 1) ----------
// Decisions live in sm::AgentKeymap (pure, host-tested); this part only turns its actions into reports.
sm::AgentKeymap keymap;
std::array<sm::Chord, sm::AgentKeymap::kSources> held{};
void send_keyboard() {
    Tx tx{};
    tx.link = active_link();
    tx.report = 1;
    uint8_t mods = 0;
    unsigned pos = 2;
    for (const auto& c : held) {
        mods |= c.mod;
        if (c.key && pos < 8) tx.json[pos++] = char(c.key);
    }
    tx.json[0] = char(mods);
    if (xQueueSend(tx_queue, &tx, 0) != pdTRUE) ++tx_failed;
}
void hold(unsigned source, sm::Chord chord) { held[source] = chord; send_keyboard(); }
void release_all() {
    bool any = false;
    for (auto& c : held) { any |= !c.empty(); c = {}; }
    if (any) send_keyboard();
}
void apply(const sm::Actions& actions) {
    using Kind = sm::Action::Kind;
    for (unsigned i = 0; i < actions.count; ++i) {
        const auto& a = actions.items[i];
        switch (a.kind) {
#if CONFIG_SM_FALLBACK_KEYBOARD
            case Kind::Down: hold(a.source, a.chord); break;
            case Kind::Up: hold(a.source, {}); break;
            case Kind::Tap:
                hold(sm::AgentKeymap::kTapSource, a.chord);
                hold(sm::AgentKeymap::kTapSource, {});
                break;
#else
            case Kind::Down: case Kind::Up: case Kind::Tap: break;
#endif
            case Kind::SaveHostOs: sm::save_host_os(a.os); break;
            case Kind::SaveProfile:
                sm::save_profile(a.profile);
                if (linked()) enqueue(active_link(), sm::SmProtocol::profile(a.profile));
                break;
            case Kind::EraseBond:
                if (ble_error == ESP_OK) { aim::ble_forget(); board.tone(1800, 120); }
                break;
        }
    }
}
bool to_keymap_input(aim::InputEvent e, sm::Input& in) {
    using K = sm::Input::Kind;
    switch (e.kind) {
        case aim::InputKind::Key: in = {K::Key, e.index, e.pressed}; return true;
        case aim::InputKind::Encoder: in = {K::Encoder, e.index, true}; return true;
        case aim::InputKind::EncoderPress: in = {K::KnobPress, 0, e.pressed}; return true;
        case aim::InputKind::Joystick: in = {K::Joystick, e.index, e.pressed}; return true;
        case aim::InputKind::Touch: in = {K::Touch, 0, e.pressed}; return true;
        default: return false;
    }
}

// ---------- Linked mode: raw events for the app ----------
const char* direction_name(int d) {
    switch (aim::Direction(d)) {
        case aim::Direction::Right: return "right";
        case aim::Direction::Up: return "up";
        case aim::Direction::Left: return "left";
        case aim::Direction::Down: return "down";
        default: return "center";
    }
}
void forward(aim::InputEvent e) {
    const auto link = active_link();
    switch (e.kind) {
        case aim::InputKind::Key: enqueue(link, sm::SmProtocol::key(unsigned(e.index), e.pressed)); break;
        case aim::InputKind::Encoder: enqueue(link, sm::SmProtocol::encoder(e.index)); break;
        case aim::InputKind::EncoderPress: enqueue(link, sm::SmProtocol::knob(e.pressed)); break;
        case aim::InputKind::Joystick: enqueue(link, sm::SmProtocol::joystick(direction_name(e.index), e.pressed)); break;
        case aim::InputKind::Touch: enqueue(link, sm::SmProtocol::touch(e.pressed)); break;
        case aim::InputKind::Power: enqueue(link, sm::SmProtocol::power(e.pressed)); break;
    }
}

void input(aim::InputEvent e) {
    char log[128];
    std::snprintf(log, sizeof(log), "INPUT {\"kind\":%d,\"index\":%d,\"pressed\":%s,\"linked\":%s}", int(e.kind), e.index,
                  e.pressed ? "true" : "false", linked() ? "true" : "false");
    aim::usb_line(log);
    // The keymap also tracks touch for the profile switch and the BLE bond erase (touch-only holds),
    // in both modes. While linked, it emits nothing else.
    sm::Input in{};
    if (to_keymap_input(e, in)) {
        sm::Actions actions;
        keymap.on_input(in, now_ms(), actions);
        apply(actions);
    }
    if (linked()) forward(e);
}

std::string status() {
    cJSON* j = cJSON_CreateObject();
    const auto& s = board.snapshot();
    cJSON_AddStringToObject(j, "version", SM_VERSION);
    cJSON_AddStringToObject(j, "firmwareFamily", sm::firmware_family);
    cJSON_AddStringToObject(j, "hardwareRevision", "Board3");
    cJSON_AddNumberToObject(j, "profile", keymap.profile());
    cJSON_AddStringToObject(j, "base_mac", base_mac);
    cJSON_AddBoolToObject(j, "app_linked", linked());
    cJSON_AddStringToObject(j, "active_transport", aim::usb_active() ? "usb" : "ble");
    cJSON_AddBoolToObject(j, "ble_connected", aim::ble_connected());
    cJSON_AddBoolToObject(j, "ble_ready", aim::ble_ready());
    cJSON_AddNumberToObject(j, "ble_bond_count", aim::ble_bonds());
    cJSON_AddBoolToObject(j, "battery_valid", s.battery_valid);
    if (s.battery_valid) cJSON_AddNumberToObject(j, "battery", s.battery_percent);
    cJSON_AddBoolToObject(j, "charging", s.charging);
    cJSON_AddNumberToObject(j, "joystick_x", s.joy_x);
    cJSON_AddNumberToObject(j, "joystick_y", s.joy_y);
    cJSON_AddNumberToObject(j, "touch_raw", s.touch_raw);
    cJSON_AddNumberToObject(j, "touch_baseline", s.touch_baseline);
    cJSON_AddNumberToObject(j, "rx_dropped", rx_dropped);
    cJSON_AddNumberToObject(j, "tx_failed", tx_failed);
    cJSON_AddNumberToObject(j, "protocol_errors", framers[0].errors + framers[1].errors);
    cJSON_AddStringToObject(j, "board_init", esp_err_to_name(board_error));
    cJSON_AddStringToObject(j, "ble_init", esp_err_to_name(ble_error));
    char* encoded = cJSON_PrintUnformatted(j);
    std::string result = encoded ? encoded : "{}";
    cJSON_free(encoded);
    cJSON_Delete(j);
    return result;
}

void handle_message(aim::Link link, const std::string& json, int64_t now) {
    bool handled = false;
    std::string reply = sm_protocol.request(json, now, handled);
    if (!handled) reply = base_protocol.request(json);  // sys.version, device.status, v.oai.*
    enqueue(link, reply);
}

void render(int64_t now) {
    if (!linked()) {
        // Plug and play: everything off; the lightning key lights up below while reasoning mode is armed.
        aim::Lights idle{};
        idle.commands = {0, 0, 0, 0};
        board.render(idle, now);
    } else {
        board.render(base_protocol.lights, now);
    }
    if (!linked()) {
        if (keymap.reasoning_armed(now)) board.pixel(aim::command_pixels[0], 0x0050FF, 0.5f);  // ACT06, blue
        if (keymap.os_flash_active(now))  // Windows = blue, Mac = white, on the base ring
            for (unsigned i = 0; i < 8; ++i)
                board.pixel(i, keymap.host_os() == sm::HostOs::Windows ? 0x0078D4 : 0xFFFFFF, 0.3f);
    }
    if (keymap.profile_blink_active(now))  // the ring blinks N times in the profile colour (linked or not)
        for (unsigned i = 0; i < 8; ++i)
            board.pixel(i, sm::profile_color(keymap.profile()), keymap.profile_blink_on(now) ? 0.3f : 0.0f);
    const auto& r = sm_protocol.ring;
    if (r.count && now < r.until_ms) {
        // The base (8 LEDs) becomes a meter for the model picked with the knob.
        const unsigned lit = std::max(1u, (r.level * 8 + r.count / 2) / r.count);
        for (unsigned i = 0; i < 8; ++i) board.pixel(i, r.rgb, i < lit && r.level ? 0.25f : 0.02f);
    }
    board.indicators(aim::usb_active() ? 7 : aim::ble_connected() ? 1 : uint8_t((now / 500) % 2));
}
}  // namespace

extern "C" void app_main() {
    uint8_t mac[6]{};
    ESP_ERROR_CHECK(esp_read_mac(mac, ESP_MAC_WIFI_STA));
    std::snprintf(base_mac, sizeof(base_mac), "%02X:%02X:%02X:%02X:%02X:%02X", mac[0], mac[1], mac[2], mac[3], mac[4], mac[5]);
    rx_queue = xQueueCreate(64, sizeof(Rx));
    tx_queue = xQueueCreate(16, sizeof(Tx));
    ESP_ERROR_CHECK(rx_queue && tx_queue ? ESP_OK : ESP_ERR_NO_MEM);
    // USB first: keeps the recovery path (CDC 1200 baud -> ROM) always available.
    ESP_ERROR_CHECK(aim::usb_begin(receive));
    board_error = board.begin();
    ble_error = aim::ble_begin(receive);
    ESP_LOGI(TAG, "%s board=%s BLE=%s", SM_VERSION, esp_err_to_name(board_error), esp_err_to_name(ble_error));

    base_protocol.status = status;
    sm_protocol.lights = &base_protocol.lights;
    sm_protocol.heartbeat = [] { linked_until = now_ms() + CONFIG_SM_HEARTBEAT_TIMEOUT_MS; };
    sm_protocol.beep = [](unsigned hz, unsigned ms) { return board.tone(hz, ms); };
    sm_protocol.ble_forget = [] { if (ble_error == ESP_OK) aim::ble_forget(); };
    sm_protocol.set_profile = [](unsigned n) {
        if (!keymap.set_profile(n)) return false;
        sm::save_profile(uint8_t(n));
        return true;
    };
    sm_protocol.info = [] {
        sm::DeviceInfo d;
        d.firmware = SM_VERSION;
        d.transport = aim::usb_active() ? "usb" : "ble";
        const auto& s = board.snapshot();
        if (s.battery_valid) d.battery = s.battery_percent;
        d.charging = s.charging;
        d.profile = keymap.profile();
        return d;
    };
    keymap.set_host_os(sm::load_host_os());
    keymap.set_profile(sm::load_profile());
    ESP_ERROR_CHECK(xTaskCreate(transmit, "sm_tx", 6144, nullptr, 3, nullptr) == pdPASS ? ESP_OK : ESP_ERR_NO_MEM);

    int64_t last_frame = 0, last_status = 0;
    while (true) {
        const int64_t now = now_ms();
        if (aim::usb_download_requested()) aim::enter_download_mode();
        if (ble_error == ESP_OK) aim::ble_enable(!aim::usb_active());  // USB has priority
        if (board_error == ESP_OK) board.poll(now, input);

        Rx rx{};
        while (xQueueReceive(rx_queue, &rx, 0) == pdTRUE) {
            framers[int(rx.link)].feed(rx.data, sizeof(rx.data), now,
                                       [&](const std::string& s) { handle_message(rx.link, s, now); });
        }
        const bool is_linked = linked();
        if (is_linked != was_linked) {
            was_linked = is_linked;
            sm::Actions actions;
            keymap.set_linked(is_linked, actions);  // releases held keys, drops queued taps
            apply(actions);
            release_all();  // never leave a key stuck when switching modes
            if (!is_linked) { base_protocol.lights = {}; sm_protocol.ring = {}; }
            aim::usb_line(is_linked ? "SM linked" : "SM unlinked (plug and play)");
        }

        {
            sm::Actions actions;
            keymap.tick(now, actions);  // delayed taps (fallback only) and the touch-hold profile switch (both modes)
            apply(actions);
        }

        char line[256];
        if (aim::usb_read_line(line, sizeof(line))) {
            if (!std::strcmp(line, "STATUS")) aim::usb_line(("CMSTATE\t" + status()).c_str());
            else if (!std::strcmp(line, "UPDATE_INFO")) aim::usb_line(("CMUPDATE_INFO\t" + status()).c_str());
            else if (!std::strcmp(line, "BOOTLOADER CONFIRM")) aim::enter_download_mode();
            else if (!std::strcmp(line, "BLE_CLEAR CONFIRM") && ble_error == ESP_OK) { aim::ble_forget(); aim::usb_line("OK BLE clear requested"); }
            else aim::usb_line("ERR commands: STATUS UPDATE_INFO BOOTLOADER CONFIRM BLE_CLEAR CONFIRM");
        }
        if (board_error == ESP_OK && now - last_frame >= 33) {
            last_frame = now;
            render(now);
            if (board.show() != ESP_OK) ESP_LOGW(TAG, "LED write failed");
        }
        if (now - last_status >= 1000) {
            last_status = now;
            if (ble_error == ESP_OK && board.snapshot().battery_valid) aim::ble_battery(board.snapshot().battery_percent);
            aim::usb_line(("CMSTATE\t" + status()).c_str());
        }
        vTaskDelay(pdMS_TO_TICKS(1));
    }
}
