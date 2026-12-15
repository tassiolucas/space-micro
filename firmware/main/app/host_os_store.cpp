// SPDX-License-Identifier: MIT
#include "app/host_os_store.hpp"
#include "esp_log.h"
#include "nvs.h"
#include "nvs_flash.h"
namespace sm {
namespace {
constexpr const char* kPartition = "basic_nvs";  // same dedicated partition as the BLE bonds
constexpr const char* kNamespace = "sm";
constexpr const char* kKey = "host_os";
constexpr const char* kProfileKey = "profile";
bool read_u8(const char* key, uint8_t& value) {
    if (nvs_flash_init_partition(kPartition) != ESP_OK) return false;  // OK if already initialised
    nvs_handle_t h = 0;
    if (nvs_open_from_partition(kPartition, kNamespace, NVS_READONLY, &h) != ESP_OK) return false;
    const esp_err_t err = nvs_get_u8(h, key, &value);
    nvs_close(h);
    return err == ESP_OK;
}
void write_u8(const char* key, uint8_t value, const char* what) {
    nvs_handle_t h = 0;
    esp_err_t err = nvs_open_from_partition(kPartition, kNamespace, NVS_READWRITE, &h);
    if (err == ESP_OK) {
        err = nvs_set_u8(h, key, value);
        if (err == ESP_OK) err = nvs_commit(h);
        nvs_close(h);
    }
    if (err != ESP_OK) ESP_LOGW("sm", "%s not saved: %s", what, esp_err_to_name(err));
}
}
HostOs load_host_os() {
    uint8_t value = uint8_t(default_host_os);
    if (!read_u8(kKey, value) || value > uint8_t(HostOs::Windows)) return default_host_os;
    return HostOs(value);
}
void save_host_os(HostOs os) { write_u8(kKey, uint8_t(os), "host OS"); }
uint8_t load_profile() {
    uint8_t value = kDefaultProfile;
    if (!read_u8(kProfileKey, value) || !valid_profile(value)) return kDefaultProfile;
    return value;
}
void save_profile(uint8_t profile) { write_u8(kProfileKey, profile, "profile"); }
}
