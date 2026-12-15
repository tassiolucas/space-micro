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
}
HostOs load_host_os() {
    if (nvs_flash_init_partition(kPartition) != ESP_OK) return default_host_os;  // OK if already initialised
    nvs_handle_t h = 0;
    if (nvs_open_from_partition(kPartition, kNamespace, NVS_READONLY, &h) != ESP_OK) return default_host_os;
    uint8_t value = uint8_t(default_host_os);
    const esp_err_t err = nvs_get_u8(h, kKey, &value);
    nvs_close(h);
    if (err != ESP_OK || value > uint8_t(HostOs::Windows)) return default_host_os;
    return HostOs(value);
}
void save_host_os(HostOs os) {
    nvs_handle_t h = 0;
    esp_err_t err = nvs_open_from_partition(kPartition, kNamespace, NVS_READWRITE, &h);
    if (err == ESP_OK) {
        err = nvs_set_u8(h, kKey, uint8_t(os));
        if (err == ESP_OK) err = nvs_commit(h);
        nvs_close(h);
    }
    if (err != ESP_OK) ESP_LOGW("sm", "host OS not saved: %s", esp_err_to_name(err));
}
}
