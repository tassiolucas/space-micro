// SPDX-License-Identifier: MIT
// Projeto Keyboard — firmware para o AI Micro (Board3, ESP32-S3 N16R8).
// Derivado do AI Micro Basic 0.1.0 (MIT, 虾米实验室); ver LICENSE-AI-MICRO-BASIC.
//
// Dois modos:
//  * LIGADO: o app do Mac manda pk.hello a cada ~1 s. O teclado envia eventos crus
//    (pk.in) pelo canal vendor e o app decide o que fazer no Cursor; o app manda os LEDs.
//  * PLUG AND PLAY: sem heartbeat, as teclas viram atalhos HID (app/fallback_keymap.hpp).
#include "board/board.hpp"
#include "transport/transport.hpp"
#include "protocol/protocol.hpp"
#include "app/pk_protocol.hpp"
#include "app/fallback_keymap.hpp"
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
constexpr const char* TAG = "pk";
aim::Board board;
aim::Protocol base_protocol(PK_VERSION);
pk::PkProtocol pk_protocol;
aim::Framer framers[2];
struct Rx { aim::Link link; uint8_t data[63]; };
struct Tx { aim::Link link; uint8_t report = 6; char json[aim::json_limit + 1]; };
QueueHandle_t rx_queue = nullptr, tx_queue = nullptr;
std::atomic<unsigned> rx_dropped{0}, tx_failed{0};
char base_mac[18];
esp_err_t board_error = ESP_ERR_INVALID_STATE, ble_error = ESP_ERR_INVALID_STATE;
int64_t linked_until = 0;  // só é tocado no loop principal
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

// ---------- Modo plug and play: relatório de teclado padrão (report 1) ----------
// Fontes que podem segurar um acorde: 13 teclas, knob, joystick.
constexpr unsigned kKnobSource = 13, kJoySource = 14, kTapSource = 15, kSources = 16;
std::array<pk::Chord, kSources> held{};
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
void hold(unsigned source, pk::Chord chord, bool down) {
    if (!chord.key && !chord.mod) return;
    held[source] = down ? chord : pk::Chord{};
    send_keyboard();
}
void tap(pk::Chord chord) {
    hold(kTapSource, chord, true);
    hold(kTapSource, chord, false);
}
void release_all() {
    bool any = false;
    for (auto& c : held) { any |= c.key || c.mod; c = {}; }
    if (any) send_keyboard();
}
void fallback(aim::InputEvent e) {
#if CONFIG_PK_FALLBACK_KEYBOARD
    switch (e.kind) {
        case aim::InputKind::Key: hold(unsigned(e.index), pk::key_chords[unsigned(e.index)], e.pressed); break;
        case aim::InputKind::Encoder: tap(e.index > 0 ? pk::encoder_ccw : pk::encoder_cw); break;
        case aim::InputKind::EncoderPress: hold(kKnobSource, pk::encoder_press, e.pressed); break;
        case aim::InputKind::Joystick:
            hold(kJoySource, {0, pk::joystick_keys[std::min(4, std::max(0, e.index))]}, e.pressed);
            break;
        default: break;
    }
#else
    (void)e;
#endif
}

// ---------- Modo ligado: eventos crus para o app ----------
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
        case aim::InputKind::Key: enqueue(link, pk::PkProtocol::key(unsigned(e.index), e.pressed)); break;
        // A base emite +1 no sentido anti-horário (ver protocolo Codex "ENC_CC").
        case aim::InputKind::Encoder: enqueue(link, pk::PkProtocol::encoder(-e.index)); break;
        case aim::InputKind::EncoderPress: enqueue(link, pk::PkProtocol::knob(e.pressed)); break;
        case aim::InputKind::Joystick: enqueue(link, pk::PkProtocol::joystick(direction_name(e.index), e.pressed)); break;
        case aim::InputKind::Touch: enqueue(link, pk::PkProtocol::touch(e.pressed)); break;
        case aim::InputKind::Power: enqueue(link, pk::PkProtocol::power(e.pressed)); break;
    }
}

void input(aim::InputEvent e) {
    char log[128];
    std::snprintf(log, sizeof(log), "INPUT {\"kind\":%d,\"index\":%d,\"pressed\":%s,\"linked\":%s}", int(e.kind), e.index,
                  e.pressed ? "true" : "false", linked() ? "true" : "false");
    aim::usb_line(log);
    // Toque longo (>=3 s) no sensor apaga o pareamento BLE, como na base.
    static int64_t touch_start = 0;
    if (e.kind == aim::InputKind::Touch) {
        if (e.pressed) touch_start = now_ms();
        else if (touch_start && now_ms() - touch_start >= 3000 && ble_error == ESP_OK) {
            aim::ble_forget();
            board.tone(1800, 120);
        }
    }
    if (linked()) forward(e);
    else fallback(e);
}

std::string status() {
    cJSON* j = cJSON_CreateObject();
    const auto& s = board.snapshot();
    cJSON_AddStringToObject(j, "version", PK_VERSION);
    cJSON_AddStringToObject(j, "firmwareFamily", pk::firmware_family);
    cJSON_AddStringToObject(j, "hardwareRevision", "Board3");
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
    std::string reply = pk_protocol.request(json, now, handled);
    if (!handled) reply = base_protocol.request(json);  // sys.version, device.status, v.oai.*
    enqueue(link, reply);
}

void render(int64_t now) {
    if (!linked()) {
        // Plug and play: anel apagado, teclas de comando em branco fraco = "estou vivo".
        aim::Lights idle{};
        idle.commands = {0xFFFFFF, 0.04f, 0.5f, 1};
        board.render(idle, now);
    } else {
        board.render(base_protocol.lights, now);
    }
    const auto& r = pk_protocol.ring;
    if (r.count && now < r.until_ms) {
        // Base (8 LEDs) vira um medidor do modelo escolhido no knob.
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
    // USB primeiro: mantém o caminho de recuperação (CDC 1200 baud -> ROM) sempre disponível.
    ESP_ERROR_CHECK(aim::usb_begin(receive));
    board_error = board.begin();
    ble_error = aim::ble_begin(receive);
    ESP_LOGI(TAG, "%s board=%s BLE=%s", PK_VERSION, esp_err_to_name(board_error), esp_err_to_name(ble_error));

    base_protocol.status = status;
    pk_protocol.lights = &base_protocol.lights;
    pk_protocol.heartbeat = [] { linked_until = now_ms() + CONFIG_PK_HEARTBEAT_TIMEOUT_MS; };
    pk_protocol.beep = [](unsigned hz, unsigned ms) { return board.tone(hz, ms); };
    pk_protocol.ble_forget = [] { if (ble_error == ESP_OK) aim::ble_forget(); };
    pk_protocol.info = [] {
        pk::DeviceInfo d;
        d.firmware = PK_VERSION;
        d.transport = aim::usb_active() ? "usb" : "ble";
        const auto& s = board.snapshot();
        if (s.battery_valid) d.battery = s.battery_percent;
        d.charging = s.charging;
        return d;
    };
    ESP_ERROR_CHECK(xTaskCreate(transmit, "pk_tx", 6144, nullptr, 3, nullptr) == pdPASS ? ESP_OK : ESP_ERR_NO_MEM);

    int64_t last_frame = 0, last_status = 0;
    while (true) {
        const int64_t now = now_ms();
        if (aim::usb_download_requested()) aim::enter_download_mode();
        if (ble_error == ESP_OK) aim::ble_enable(!aim::usb_active());  // USB tem prioridade
        if (board_error == ESP_OK) board.poll(now, input);

        Rx rx{};
        while (xQueueReceive(rx_queue, &rx, 0) == pdTRUE) {
            framers[int(rx.link)].feed(rx.data, sizeof(rx.data), now,
                                       [&](const std::string& s) { handle_message(rx.link, s, now); });
        }
        const bool is_linked = linked();
        if (is_linked != was_linked) {
            was_linked = is_linked;
            release_all();  // nunca deixar tecla "presa" ao trocar de modo
            if (!is_linked) { base_protocol.lights = {}; pk_protocol.ring = {}; }
            aim::usb_line(is_linked ? "PK linked" : "PK unlinked (plug and play)");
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
