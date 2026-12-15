// SPDX-License-Identifier: MIT
#include "sm_protocol.hpp"
#include "app/fallback_keymap.hpp"
#include "cJSON.h"
#include <cmath>
#include <cstring>
#include <memory>
namespace sm {
namespace {
using Json = std::unique_ptr<cJSON, decltype(&cJSON_Delete)>;
std::string encode(const cJSON* j) {
    char* p = cJSON_PrintUnformatted(j);
    if (!p) return {};
    std::string s(p);
    cJSON_free(p);
    return s;
}
bool number(const cJSON* j, double lo, double hi) {
    return cJSON_IsNumber(j) && std::isfinite(j->valuedouble) && j->valuedouble >= lo && j->valuedouble <= hi;
}
bool integer(const cJSON* j, double lo, double hi) {
    return number(j, lo, hi) && std::floor(j->valuedouble) == j->valuedouble;
}
// Mesmo formato curto da base: {"c":0xRRGGBB,"b":0..1,"s":0..1,"e":0..6}
bool parse_light(const cJSON* o, aim::Light& l) {
    if (!cJSON_IsObject(o)) return false;
    const cJSON* v = cJSON_GetObjectItemCaseSensitive(o, "c");
    if (v) { if (!integer(v, 0, 0xFFFFFF)) return false; l.rgb = uint32_t(v->valuedouble); }
    v = cJSON_GetObjectItemCaseSensitive(o, "b");
    if (v) { if (!number(v, 0, 1)) return false; l.brightness = float(v->valuedouble); }
    v = cJSON_GetObjectItemCaseSensitive(o, "s");
    if (v) { if (!number(v, 0, 1)) return false; l.speed = float(v->valuedouble); }
    v = cJSON_GetObjectItemCaseSensitive(o, "e");
    if (v) { if (!integer(v, 0, 6)) return false; l.effect = uint8_t(v->valueint); }
    return true;
}
std::string notification(cJSON* params) {
    Json j(cJSON_CreateObject(), cJSON_Delete);
    cJSON_AddStringToObject(j.get(), "method", "sm.in");
    cJSON_AddItemToObject(j.get(), "params", params);
    return encode(j.get());
}
std::string event(const char* type, bool down) {
    cJSON* p = cJSON_CreateObject();
    cJSON_AddStringToObject(p, "t", type);
    cJSON_AddNumberToObject(p, "d", down ? 1 : 0);
    return notification(p);
}
}  // namespace

std::string SmProtocol::key(unsigned index, bool down) {
    cJSON* p = cJSON_CreateObject();
    cJSON_AddStringToObject(p, "t", "key");
    cJSON_AddNumberToObject(p, "i", index);
    cJSON_AddNumberToObject(p, "d", down ? 1 : 0);
    return notification(p);
}
std::string SmProtocol::encoder(int cw) {
    cJSON* p = cJSON_CreateObject();
    cJSON_AddStringToObject(p, "t", "enc");
    cJSON_AddNumberToObject(p, "v", cw);
    return notification(p);
}
std::string SmProtocol::knob(bool d) { return event("knob", d); }
std::string SmProtocol::touch(bool d) { return event("touch", d); }
std::string SmProtocol::power(bool d) { return event("power", d); }
std::string SmProtocol::profile(unsigned n) {
    // "method"/"params" match the sm.in events; "m"/"p" are the short aliases of the same message.
    Json j(cJSON_CreateObject(), cJSON_Delete);
    cJSON_AddStringToObject(j.get(), "method", "sm.profile");
    cJSON* params = cJSON_AddObjectToObject(j.get(), "params");
    cJSON_AddNumberToObject(params, "n", n);
    cJSON_AddStringToObject(j.get(), "m", "sm.profile");
    cJSON* p = cJSON_AddObjectToObject(j.get(), "p");
    cJSON_AddNumberToObject(p, "n", n);
    return encode(j.get());
}
std::string SmProtocol::joystick(const char* dir, bool down) {
    cJSON* p = cJSON_CreateObject();
    cJSON_AddStringToObject(p, "t", "joy");
    cJSON_AddStringToObject(p, "dir", dir);
    cJSON_AddNumberToObject(p, "d", down ? 1 : 0);
    return notification(p);
}

std::string SmProtocol::request(const std::string& text, int64_t now, bool& handled) {
    handled = false;
    Json in(cJSON_ParseWithLength(text.c_str(), text.size()), cJSON_Delete);
    if (!in || !cJSON_IsObject(in.get())) return {};
    const cJSON* m = cJSON_GetObjectItemCaseSensitive(in.get(), "method");
    if (!cJSON_IsString(m) || std::strncmp(m->valuestring, "sm.", 3) != 0) return {};
    handled = true;
    const cJSON* id = cJSON_GetObjectItemCaseSensitive(in.get(), "id");
    const cJSON* p = cJSON_GetObjectItemCaseSensitive(in.get(), "params");
    Json reply(cJSON_CreateObject(), cJSON_Delete);
    auto finish = [&](cJSON* result) {
        if (!id) { if (result) cJSON_Delete(result); return std::string{}; }
        cJSON_AddItemToObject(reply.get(), "id", cJSON_Duplicate(id, true));
        cJSON_AddItemToObject(reply.get(), "result", result ? result : cJSON_CreateNull());
        return encode(reply.get());
    };
    auto error = [&](int code, const char* msg) {
        if (!id) return std::string{};
        cJSON_AddItemToObject(reply.get(), "id", cJSON_Duplicate(id, true));
        cJSON* e = cJSON_AddObjectToObject(reply.get(), "error");
        cJSON_AddNumberToObject(e, "code", code);
        cJSON_AddStringToObject(e, "message", msg);
        return encode(reply.get());
    };
    const char* method = m->valuestring;

    if (!std::strcmp(method, "sm.hello")) {
        if (heartbeat) heartbeat();
        cJSON* r = cJSON_CreateObject();
        DeviceInfo d = info ? info() : DeviceInfo{};
        cJSON_AddStringToObject(r, "family", "space-micro");
        cJSON_AddStringToObject(r, "firmware", d.firmware.c_str());
        cJSON_AddNumberToObject(r, "protocol", 1);
        cJSON_AddStringToObject(r, "transport", d.transport.c_str());
        cJSON_AddNumberToObject(r, "keys", 13);
        if (d.battery >= 0) cJSON_AddNumberToObject(r, "battery", d.battery);
        cJSON_AddBoolToObject(r, "charging", d.charging);
        cJSON_AddNumberToObject(r, "profile", d.profile);
        return finish(r);
    }
    if (!std::strcmp(method, "sm.lights")) {
        if (!lights || !cJSON_IsObject(p)) return error(-32602, "Expected object");
        aim::Lights next = *lights;
        const cJSON* agents = cJSON_GetObjectItemCaseSensitive(p, "agents");
        if (agents) {
            if (!cJSON_IsArray(agents) || cJSON_GetArraySize(agents) > 6) return error(-32602, "agents: up to 6");
            int i = 0;
            const cJSON* a = nullptr;
            cJSON_ArrayForEach(a, agents) {
                if (!cJSON_IsNull(a) && !parse_light(a, next.agents[i])) return error(-32602, "bad agent light");
                ++i;
            }
        }
        const cJSON* v = cJSON_GetObjectItemCaseSensitive(p, "ambient");
        if (v && !parse_light(v, next.ambient)) return error(-32602, "bad ambient");
        v = cJSON_GetObjectItemCaseSensitive(p, "commands");
        if (v) {
            if (!parse_light(v, next.commands)) return error(-32602, "bad commands");
            next.keyed.fill(false);  // `commands` sets all 7 keys; `keys` below then overrides single ones
        }
        v = cJSON_GetObjectItemCaseSensitive(p, "keys");
        if (v) {
            if (!cJSON_IsArray(v) || size_t(cJSON_GetArraySize(v)) > aim::command_key_count) return error(-32602, "keys: up to 7");
            size_t i = 0;
            const cJSON* k = nullptr;
            cJSON_ArrayForEach(k, v) {
                if (!cJSON_IsNull(k)) {  // null keeps that key as it is
                    if (!next.keyed[i]) next.keys[i] = next.commands;  // a partial light builds on the key's current look
                    if (!parse_light(k, next.keys[i])) return error(-32602, "bad key light");
                    next.keyed[i] = true;
                }
                ++i;
            }
        }
        *lights = next;
        return finish(nullptr);
    }
    if (!std::strcmp(method, "sm.ring")) {
        if (!cJSON_IsObject(p)) return error(-32602, "Expected object");
        const cJSON* level = cJSON_GetObjectItemCaseSensitive(p, "level");
        const cJSON* count = cJSON_GetObjectItemCaseSensitive(p, "count");
        const cJSON* c = cJSON_GetObjectItemCaseSensitive(p, "c");
        const cJSON* ms = cJSON_GetObjectItemCaseSensitive(p, "ms");
        if (!integer(level, 0, 64) || !integer(count, 1, 64) || level->valueint > count->valueint)
            return error(-32602, "level/count");
        ring.level = unsigned(level->valueint);
        ring.count = unsigned(count->valueint);
        if (c) { if (!integer(c, 0, 0xFFFFFF)) return error(-32602, "c"); ring.rgb = uint32_t(c->valuedouble); }
        int duration = 1500;
        if (ms) { if (!integer(ms, 0, 60000)) return error(-32602, "ms"); duration = ms->valueint; }
        ring.until_ms = duration ? now + duration : INT64_MAX;
        return finish(nullptr);
    }
    if (!std::strcmp(method, "sm.beep")) {
        const cJSON* hz = cJSON_GetObjectItemCaseSensitive(p, "hz");
        const cJSON* ms = cJSON_GetObjectItemCaseSensitive(p, "ms");
        if (!integer(hz, 100, 10000) || !integer(ms, 0, 2000)) return error(-32602, "hz/ms");
        bool ok = beep && beep(unsigned(hz->valueint), unsigned(ms->valueint));
        return ok ? finish(nullptr) : error(-32000, "beep failed");
    }
    if (!std::strcmp(method, "sm.profile.set")) {
        const cJSON* n = cJSON_IsObject(p) ? cJSON_GetObjectItemCaseSensitive(p, "n") : nullptr;
        if (!integer(n, 1, kProfileCount)) return error(-32602, "n: 1..3");
        if (!set_profile || !set_profile(unsigned(n->valueint))) return error(-32000, "profile not set");
        return finish(nullptr);
    }
    if (!std::strcmp(method, "sm.ble_forget")) {
        if (ble_forget) ble_forget();
        return finish(nullptr);
    }
    return error(-32601, "Method not found");
}
}  // namespace sm
